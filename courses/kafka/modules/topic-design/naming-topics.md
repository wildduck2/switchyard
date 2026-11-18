---
id: naming-topics
title: Naming topics
summary: "A topic cannot be renamed, so its name is a decision you live with. This lesson goes past the character rules to the conventions teams use (domain, entity, event; organization, team, dataset), why a cluster refuses a name that differs from another only by '.' and '_', the names Kafka and its tools reserve, what never belongs in a name, and whether environments get their own clusters or a prefix."
minutes: 30
objectives:
  - Choose a hierarchical naming convention such as `<domain>.<entity>.<event>` or `<organization>.<team>.<dataset>.<event>`, and say what each part is for
  - See the controller refuse a name that collides with another after `.` becomes `_`, and refuse names that are too long or use other characters
  - Recognise the names Kafka, Connect, Streams and MirrorMaker 2 create for themselves, and the names MirrorMaker 2 skips by default
  - Keep things that change (consumers, teams that may move, versions without a plan) out of names, and decide between a cluster per environment and an environment prefix
sources:
  - title: "Multi-tenancy: creating user spaces (namespaces)"
    url: https://kafka.apache.org/44/operations/multi-tenancy/
  - title: "Basic Kafka operations: adding and removing topics"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "Topic.java (name rules and collisions)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4/clients/src/main/java/org/apache/kafka/common/internals/Topic.java
  - title: "ReplicationControlManager.java (the controller's collision check)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4/metadata/src/main/java/org/apache/kafka/controller/ReplicationControlManager.java
  - title: "Geo-replication: remote topic names and topics.exclude"
    url: https://kafka.apache.org/44/operations/geo-replication-cross-cluster-data-mirroring/
  - title: "Kafka Streams: managing streams application topics"
    url: https://kafka.apache.org/44/streams/developer-guide/manage-topics/
  - title: "Authorization and ACLs: prefixed resource patterns"
    url: https://kafka.apache.org/44/security/authorization-and-acls/
---

## A name you cannot change

[[first-steps]] gave the rules a name must follow: at most 249 characters, ASCII letters, digits, `.`, `_` and `-`, and a warning when a name has a `.` or a `_`. This lesson is about choosing the name, which matters more than it looks, because Kafka has no rename. A topic's name is in every producer's and consumer's configuration, in ACLs, in schema registry subjects (`orders-value`), in dashboards and in MirrorMaker's copies. Moving to a new name means a new topic, a copy of the data or a cut-over, and changing every one of those places.

The operations guide says it plainly: since topics cannot be renamed, define "logical spaces, based on an hierarchical topic naming structure" ([multi-tenancy](https://kafka.apache.org/44/operations/multi-tenancy/)).

## Conventions

Kafka itself enforces nothing beyond the characters and the length. A **convention** is a pattern your organization agrees on and checks before a topic is created. The guide gives two:

| Grouped by | Pattern | Example |
| --- | --- | --- |
| team | `<organization>.<team>.<dataset>.<event-name>` | `acme.infosec.telemetry.logins` |
| project | `<project>.<product>.<event-name>` | `mobility.payments.suspicious` |

A third, common in event-driven systems, is **`<domain>.<entity>.<event>`**: `shop.orders.created`, `shop.orders.cancelled`, `shop.customers.address-changed`. The parts, from broad to narrow:

- **The domain** (or organization, or project): who owns the data. It is the part ACLs and quotas usually hang on.
- **The entity or dataset**: what the records are about. Records about one entity usually share a key and often a topic; the fourth lesson asks whether `created` and `cancelled` should even be separate topics.
- **The event or kind**: what happened, or for a table-like topic what it holds (`shop.customers.profile`).

Some teams add a kind at the front (`event.`, `cdc.`, `log.`, `cmd.`), so a reader knows what to expect from a topic without opening it. Whatever you pick, choose one separator for the hierarchy and one for words inside a part. This course's suggestion, and the commonest: `.` between parts, `-` inside a part, lowercase throughout, and never `_`.

### Why the hierarchy pays

A flat list of 800 topics is unreadable; a hierarchy is greppable:

```console runnable
$ for t in shop.orders.created shop.orders.cancelled shop.payments.captured shop.customers.profile; do kafka-topics.sh --bootstrap-server localhost:9092 --create --topic $t --partitions 1 2>/dev/null; done
WARNING: Due to limitations in metric names, topics with a period ('.') or underscore ('_') could collide. To avoid issues it is best to use either, but not both.
Created topic shop.orders.created.
WARNING: Due to limitations in metric names, topics with a period ('.') or underscore ('_') could collide. To avoid issues it is best to use either, but not both.
Created topic shop.orders.cancelled.
WARNING: Due to limitations in metric names, topics with a period ('.') or underscore ('_') could collide. To avoid issues it is best to use either, but not both.
Created topic shop.payments.captured.
WARNING: Due to limitations in metric names, topics with a period ('.') or underscore ('_') could collide. To avoid issues it is best to use either, but not both.
Created topic shop.customers.profile.

$ kafka-topics.sh --bootstrap-server localhost:9092 --list | grep '^shop\.orders\.'
shop.orders.cancelled
shop.orders.created
```

The `for` loop creates four topics; `2>/dev/null` keeps any client log lines off the screen. Each `--create` prints the tool's warning about `.` and `_` before `Created topic`, because the names have dots; the next section explains it. The warning survives `2>/dev/null` because the tool prints it on stdout, like `Created topic`. `grep '^shop\.orders\.'` picks one branch of the tree; the `\.` matches a literal dot.

The same prefix is what the security tools act on. An ACL can name a **prefixed resource pattern**, so one rule covers every topic that starts with a string: the docs' example lets a user produce to every topic starting with `Test-` with `--topic Test- --resource-pattern-type prefixed` ([ACLs](https://kafka.apache.org/44/security/authorization-and-acls/)). The multi-tenancy guide suggests exactly that for naming: "Use prefix ACLs (cf. KIP-290) to enforce a common prefix for topic names", so that "team A may only be permitted to create topics whose names start with `payments.teamA.`". [[security]] sets ACLs up; the lab's node runs without an authorizer.

## '.' and '_' collide

Some metric systems replace the periods in a topic name with underscores, so `shop.orders.created` and `shop_orders_created` would report under one name. `kafka-topics.sh` warns about any name with either character:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic shop_orders_created
WARNING: Due to limitations in metric names, topics with a period ('.') or underscore ('_') could collide. To avoid issues it is best to use either, but not both.
Error while executing topic command : Topic 'shop_orders_created' collides with existing topic: shop.orders.created
[2026-11-14 19:24:31,848] ERROR org.apache.kafka.common.errors.InvalidTopicException: Topic 'shop_orders_created' collides with existing topic: shop.orders.created
 (org.apache.kafka.tools.TopicCommand)
```

The warning is the tool's, printed for every name with a `.` or `_`, before anything is sent. The refusal is the controller's, and it is more than a warning. The controller keeps a map from each name with `.` replaced by `_` to the topics that have it, and rejects a new topic whose normalized name is already taken. The source explains why: "some per-topic metrics do replace periods with underscores, and would therefore be ambiguous otherwise" ([ReplicationControlManager](https://raw.githubusercontent.com/apache/kafka/4.4/metadata/src/main/java/org/apache/kafka/controller/ReplicationControlManager.java)). The `ERROR` line is the same message logged by the tool, with the exception's class: `InvalidTopicException` came back from the cluster. It carries no stack trace, since errors that come back from the cluster have none, and the last line, `(org.apache.kafka.tools.TopicCommand)`, is the name of the class that logged it, pushed onto a line of its own by the line break at the end of the message.

So mixing is not only untidy, it makes some names impossible: with dots in use, the underscore twin of any existing topic is refused. The cure is the rule above, one of the two, never both. A cluster upgraded from an old version may still hold a colliding pair created before the check existed; the comment calls them "grandfathered in".

## The other refusals

The rest of the rules are in `Topic.validate` ([Topic.java](https://raw.githubusercontent.com/apache/kafka/4.4/clients/src/main/java/org/apache/kafka/common/internals/Topic.java)), which the controller runs on every new name:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic 'shop orders' 2>/dev/null
Error while executing topic command : Topic name is invalid: 'shop orders' contains one or more characters other than ASCII alphanumerics, '.', '_' and '-'

$ long=$(printf '%0250d' 0 | tr 0 a); echo ${#long}
250

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic "$long" 2>/dev/null | grep -o 'longer than the max allowed length [0-9]*'
longer than the max allowed length 249

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic "${long%a}" 2>/dev/null | cut -c1-30
Created topic aaaaaaaaaaaaaaaa

$ kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic "${long%a}"
```

`2>/dev/null` removes the tool's `ERROR` log line, which goes to stderr like every log line, and leaves the `Error while executing topic command` line, which is on stdout. The delete prints nothing when it works.

- **`'shop orders'`**: a space is not allowed. Neither are `/`, `:`, `@` or anything outside ASCII. The names `.` and `..` on their own, and the empty name, are refused too.
- **`printf '%0250d' 0 | tr 0 a`** prints 250 zeros and turns them into `a`s; `${#long}` is the length of the variable. 250 is refused, with the limit in the message.
- **`${long%a}`** is `$long` with one trailing `a` removed: 249 characters, which works. The limit comes from the directory names: "topic names cannot be longer than 249 characters", so that the name, a dash and a partition number up to 99,999 fit in a 255-character directory name ([basic operations](https://kafka.apache.org/44/operations/basic-kafka-operations/)).

A good convention keeps names far below that: long names are tedious in every tool, and Connect, Streams and MirrorMaker build longer names from yours.

## Names that are taken

Kafka and its tools create topics too, and their names follow patterns worth not imitating:

| Who | Topics | Pattern |
| --- | --- | --- |
| The cluster | `__consumer_offsets`, `__transaction_state`, `__share_group_state`; the metadata log `__cluster_metadata` | two underscores in front |
| Kafka Connect | `connect-configs`, `connect-offsets`, `connect-status` (the names in its sample configs and in `klab`) | whatever the worker's `*.storage.topic` settings say |
| Kafka Streams | `<application.id>-<operatorName>-<suffix>`, such as `wordcount-counts-store-changelog` for a store named `counts-store`, and `...-repartition` topics | the application id in front |
| MirrorMaker 2 | `us-west.orders` for `orders` copied from the cluster aliased `us-west` | `{source}.{topic}`, separator set by `replication.policy.separator` |
| Schema registries | `_schemas` (Confluent's default, and Redpanda's) | the registry's own setting |

`Topic.isInternal` knows three names, the first three in the table (not `__cluster_metadata`, which no topic listing shows); `kafka-topics.sh --list --exclude-internal` hides those. The double underscore is a convention for the rest: nothing stops you creating `__mine`, but anyone reading the list will assume Kafka owns it, and MirrorMaker 2 will not copy it.

That last point is a real trap. MirrorMaker 2's default `topics.exclude` is `.*[\-\.]internal, .*\.replica, __.*` ([geo-replication](https://kafka.apache.org/44/operations/geo-replication-cross-cluster-data-mirroring/)): a topic named `shop.orders.internal` or `billing-internal` is silently left out of every mirror. Keep `internal` and `replica` as last parts for topics that really should stay home.

See the cluster's own topics appear:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic shop.orders.created --group namer --from-beginning --timeout-ms 5000 2>/dev/null

$ kafka-topics.sh --bootstrap-server localhost:9092 --list
__consumer_offsets
shop.customers.profile
shop.orders.cancelled
shop.orders.created
shop.payments.captured

$ kafka-topics.sh --bootstrap-server localhost:9092 --list --exclude-internal
shop.customers.profile
shop.orders.cancelled
shop.orders.created
shop.payments.captured
```

The consumer read nothing, since the topic is empty, and gave up after 5 seconds; joining a group made the broker create `__consumer_offsets`. The 249-character topic is gone from the list, and `shop_orders_created` was never made. Everything the console consumer says about itself goes to stderr, dropped here: its banner about the KIP-848 rebalance protocol (the console consumer still uses the classic one by default, and [[rebalancing]] explains both), the `TimeoutException` it logs when `--timeout-ms` runs out, and `Processed a total of 0 messages`.

## What not to put in a name

The guide's rule is the one to remember: leave out anything "likely to change over time", and its example is "the name of the intended consumer" ([multi-tenancy](https://kafka.apache.org/44/operations/multi-tenancy/)). In practice:

- **Consumers.** `orders-for-billing` stops being true when the warehouse starts reading it. A topic describes what is in it, not who reads it.
- **Services and hosts.** `checkout-service-v2-events` breaks when the service is renamed or split. The owning domain lasts longer than any one service.
- **Teams, if they reorganize.** A team prefix is handy for ACLs, but teams merge and split. Prefer the business domain where you can; the guide's own team pattern is for organizations where teams are stable.
- **Partition counts, replication factors, retention.** `orders-12p` lies the day someone adds partitions. Configs are visible with `--describe`.
- **Versions without a plan.** A version suffix (`shop.orders.created.v2`) is honest when it marks a real break, a new incompatible schema or a new partition count that moved keys, and the old topic is going away. Adding one by habit gives `v1` topics nobody dares to delete. Compatible schema changes belong in the registry, not the name ([[serialization-and-schemas]]).
- **Dates and other changing values.** `logs-2026-11` makes a topic per month; Kafka's retention already expires old data inside one topic.

## Environments: clusters or prefixes

Where do `dev`, `staging` and `prod` go? Two answers:

| | A cluster per environment | One cluster, a prefix per environment |
| --- | --- | --- |
| Names | the same in every environment: `shop.orders.created` | `prod.shop.orders.created`, `staging.shop.orders.created` |
| Configuration | only `bootstrap.servers` changes between environments | every topic name in every client changes |
| Isolation | a test load cannot fill production's disks or quotas | shared brokers, disks and controller; needs quotas and ACLs to keep staging out of prod |
| Cost | more clusters to run | fewer |
| Typical use | production and anything that tests it | developer and feature-branch environments on one shared cluster |

Production should be its own cluster: an environment prefix turns a typo into a write to production, and a runaway test into a production outage. A prefix is a reasonable way to share one non-production cluster among many developers, with prefixed ACLs keeping each prefix to its owner. MirrorMaker 2 adds its own prefix when it copies (`us-west.shop.orders.created`), which is one more reason for names to start with the domain, not with something that differs per cluster.

## Checking names before they exist

A convention nobody checks drifts in a month. The lightest check is a review: topic definitions live in a repository and topics are created from it, the "topics as code" of the last lesson. The multi-tenancy guide adds the ways the cluster itself can enforce one:

1. Prefixed ACLs, so a team can only create names under its prefix.
2. A **`CreateTopicPolicy`**, a Java class named by the setting `create.topic.policy.class.name`, that sees every create request and can refuse a name that does not match a pattern. It runs on the controller.
3. Deny `CREATE` on the cluster to normal users with an ACL, and "rely on an external process to create topics on behalf of users", such as the repository's pipeline.

And turning off `auto.create.topics.enable`, so a misspelled name in a producer does not create a topic: "Note that you should not rely solely on this option." The last lesson does that on the lab's node.

```mistakes
- **Mixing `.` and `_`.** Some names become impossible: the controller refuses any name whose `_` twin, or `.` twin, exists.
- **Naming a topic after its consumer.** The next consumer makes the name wrong, and there is no rename.
- **Ending a name in `.internal` or `-internal` and expecting it mirrored.** MirrorMaker 2 excludes those by default, and anything starting with `__`.
- **Using `__` for your own topics.** Readers and tools take them for Kafka's.
- **An environment prefix on production.** Give production its own cluster; keep prefixes for shared non-production clusters.
- **A convention without a check.** Enforce it with prefixed ACLs, a central creation path or a `CreateTopicPolicy`.
```

## Practice

```quiz
id: nt-collide
question: A cluster has a topic `billing.invoices`. What happens when someone creates `billing_invoices`?
options:
  - It is created, with a warning
  - text: The controller refuses it, because with '.' replaced by '_' the names are the same
    correct: true
  - It replaces `billing.invoices`
  - It is created and the two topics share their partitions
explain: The tool warns for any name with '.' or '_'; the controller refuses a normalized collision with InvalidTopicException.
```

```quiz
id: nt-length
question: Why can a topic name have at most 249 characters?
options:
  - Kafka's protocol limits strings to 249 bytes
  - text: Each partition is a directory named topic-partition, and a directory name is limited to 255 characters
    correct: true
  - The metadata log limits record sizes
  - It is a convention, not a rule
explain: The name, a dash and a partition number must fit in 255 characters.
```

```quiz
id: nt-consumer
question: Which of these is the best topic name for order events in the shop domain?
options:
  - orders-for-billing-team
  - checkout-service-v3-output
  - shop.orders.created.12-partitions
  - text: shop.orders.created
    correct: true
explain: It says who owns the data and what it is; consumers, services and configs change.
```

```quiz
id: nt-mm2
question: MirrorMaker 2 runs with its default topic filters. Which topic is not copied?
options:
  - shop.orders.created
  - text: shop.orders.internal
    correct: true
  - shop.orders.cancelled
  - payments
explain: The default topics.exclude has .*[\-\.]internal, .*\.replica and __.*.
```

```quiz
id: nt-env
question: Why do most teams give production its own cluster rather than a `prod.` prefix?
options:
  - Kafka cannot have more than one prefix per cluster
  - text: Shared brokers let test traffic and typos reach production, and every client's topic names would change per environment
    correct: true
  - Prefixes break murmur2 partitioning
  - Production topics need longer names
explain: With a cluster per environment only bootstrap.servers changes, and test load cannot fill production's disks.
```

```task
id: nt-create
title: Follow the convention
goal: |
  The shop uses `<domain>.<entity>.<event>`, lowercase, `.` between parts and `-` inside a part. Create the topics for these events in the `shop` domain, one partition each: an order was shipped, and a customer's address changed. Then try to create `shop_orders_shipped` and see it refused.
setup: |
  @include shared/reset.sh
  reset_topic shop.orders.shipped
  reset_topic shop.customers.address-changed
  reset_topic shop_orders_shipped
hints:
  - "The entity is plural, as in `shop.orders.created`: `shop.orders.shipped`."
  - "Two words inside one part get a dash: `address-changed`."
checks:
  - name: shop.orders.shipped exists
    run: kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -cx 'shop\.orders\.shipped'
    expect: "1"
    within: 20
  - name: shop.customers.address-changed exists
    run: kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -cx 'shop\.customers\.address-changed'
    expect: "1"
  - name: the underscore twin was refused
    run: kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -c '_orders_shipped'
    expect: "0"
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic shop.orders.shipped --partitions 1
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic shop.customers.address-changed --partitions 1
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic shop_orders_shipped --partitions 1
```

```task
id: nt-cleanup
title: Clean up the names
goal: |
  The `shop` topics were created before anyone checked names. The rule is: exactly three parts separated by `.`, each part made of lowercase letters, digits and `-`. Delete every topic whose name starts with `shop` or `Shop` (in any case) that breaks the rule, and keep the ones that follow it.
setup: |
  @include shared/reset.sh
  for t in $($kbin/kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -i '^shop'); do
    reset_topic "$t"
  done
  for t in shop.orders.created shop.orders.cancelled shop.carts.item-added Shop.Orders.Shipped shop_payments_failed shop.payments shop.orders.created.for-billing; do
    make_topic "$t" 1
  done
hints:
  - "`kafka-topics.sh --bootstrap-server localhost:9092 --list | grep -i '^shop'` shows them all."
  - "`grep -vE '^[a-z0-9-]+\\.[a-z0-9-]+\\.[a-z0-9-]+$'` keeps the lines that break the rule."
  - "Four break it: an uppercase name, an underscore name, a two-part name and a four-part name."
checks:
  - name: only the three good names are left
    run: kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -i '^shop' | sort
    expect: |
      shop.carts.item-added
      shop.orders.cancelled
      shop.orders.created
    within: 30
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic Shop.Orders.Shipped
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic shop_payments_failed
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic shop.payments
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic shop.orders.created.for-billing
```
