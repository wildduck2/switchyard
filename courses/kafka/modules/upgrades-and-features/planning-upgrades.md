---
id: planning-upgrades
title: Planning upgrades, and how others do it
summary: "Kafka ships three releases a year and fixes the last three; patch releases are the ones to take quickly, minor releases the ones to plan, and the next major, 5.0, is already announced through its deprecations. Read release notes and KIPs for what matters to you, use 4.3.2's data-loss fixes as the example of a patch worth taking, audit a config for settings a release removed or deprecates, and compare how RabbitMQ, NATS, Pulsar, Redpanda and the managed services upgrade."
minutes: 40
objectives:
  - Describe Kafka's release cadence, its support window and what a patch, minor and major release may contain
  - Read a release's notes and KIPs for the changes that matter to a given cluster
  - Explain why 4.3.2 is a patch worth taking quickly
  - Name the deprecations in 4.3 and 4.4 heading for 5.0 (streams-scala, KIP-1274's classic protocol plan, broker.id, kafka-broker-api-versions.sh) and what to do about each
  - Script a config audit for removed and deprecated settings
  - Compare upgrades in RabbitMQ (feature flags, blue-green), NATS (lame-duck mode), Pulsar, Redpanda (maintenance mode, finalization) and managed services
sources:
  - title: "Time Based Release Plan"
    url: https://cwiki.apache.org/confluence/display/KAFKA/Time+Based+Release+Plan
  - title: "Apache Kafka downloads"
    url: https://kafka.apache.org/community/downloads/
  - title: "Kafka 4.3.2 release notes"
    url: https://downloads.apache.org/kafka/4.3.2/RELEASE_NOTES.html
  - title: "Upgrading to 4.4.0"
    url: https://kafka.apache.org/44/getting-started/upgrade/
  - title: "KIP-1274: Deprecate and remove support for the classic rebalance protocol in KafkaConsumer"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-1274:+Deprecate+and+remove+support+for+Classic+rebalance+protocol+in+KafkaConsumer
  - title: "RabbitMQ: feature flags"
    url: https://www.rabbitmq.com/docs/feature-flags
  - title: "RabbitMQ: upgrading"
    url: https://www.rabbitmq.com/docs/upgrade
  - title: "NATS: rolling upgrades"
    url: https://docs.nats.io/learn/deployment/rolling-upgrades
  - title: "NATS: upgrading to 2.12"
    url: https://docs.nats.io/release-notes/upgrade-to-2.12
  - title: "Pulsar: upgrade"
    url: https://pulsar.apache.org/docs/next/administration-upgrade/
  - title: "Redpanda: rolling upgrade"
    url: https://docs.redpanda.com/current/upgrade/rolling-upgrade/
  - title: "Amazon MSK: upgrade the Apache Kafka version"
    url: https://docs.aws.amazon.com/msk/latest/developerguide/version-upgrades.html
  - title: "Confluent Cloud upgrade policy (vendor)"
    url: https://docs.confluent.io/cloud/current/release-notes/upgrade-policy.html
---

## The cadence

Kafka's release plan: "The goal is to have 3 releases a year", one about every four months ([release plan](https://cwiki.apache.org/confluence/display/KAFKA/Time+Based+Release+Plan)). The recent line shows it: 4.0 in March 2025, 4.2 in February 2026, 4.3 in May 2026, 4.4 in October 2026. A version is `major.minor.patch`:

- **Patch** (4.3.1 to 4.3.2): bug fixes, no new features, no format changes. Patch releases go to the **last three** release lines: "We will also attempt, as a community to do bugfix releases as needed for the last 3 releases." The downloads page lists 4.4, 4.3 and 4.2 as the supported releases now; 4.1 and 4.0 get no more fixes ([downloads](https://kafka.apache.org/community/downloads/)).
- **Minor** (4.3 to 4.4): new features and KIPs, new metadata versions, deprecations. Rolling upgrades are tested "from each release in the past year (i.e. last 3 releases) to the latest version".
- **Major** (4.x to 5.0): the plan names when the first number moves: a change of message format; broken compatibility, such as removing deprecated public methods "after a reasonable period, and typically wait 1 year after deprecation"; a major version change in a project Kafka depends on, or dropping an old Java or Scala version; or something "totally amazing" worth a milestone. 4.0 dropped ZooKeeper and Java 8 and the oldest protocol versions.

So a cluster that upgrades once a year stays inside the tested window; one that skips two years falls out of it and should read every release's notes on the way, as the last lessons did.

## Reading the notes

Each release has three places to read:

1. **The upgrade guide's "Notable changes"** for that release, on `kafka.apache.org/44/getting-started/upgrade/`: what behaves differently, what is deprecated, which metadata version a feature needs. This is the operator's list.
2. **The release notes**, `RELEASE_NOTES.html` next to the download: every JIRA fixed, by type (bugs, improvements, new features).
3. **The KIPs** each item links: why it changed, the compatibility section, and the plan for later releases.

For each line ask one question: does this cluster use that? A share-group fix matters only if you run share groups; a change to OAUTHBEARER startup matters only if you authenticate with it.

### A patch worth taking: 4.3.2

4.3.2 (October 2026) lists 52 bug fixes ([4.3.2 notes](https://downloads.apache.org/kafka/4.3.2/RELEASE_NOTES.html)). Two say "data loss":

- **KAFKA-20732**: "Data loss: tiered size-retention deletes in-retention data from both tiers after leader election when highestOffsetInRemoteStorage is unset (-1)". A cluster with tiered storage and size-based retention could delete data it should have kept, locally and remotely; the 4.3.2 upgrade notes call it "a critical tiered storage bug".
- **KAFKA-20979**: "Potential data loss caused by time index truncation".

Others fix security issues in bundled libraries (several jackson-databind CVEs, lz4-java, Log4j 2.25.5, Jetty) and crashes in Streams and the consumer. For a 4.3 cluster with tiered storage ([[retention-and-tiered-storage]]) that is a patch to take soon: no new features, no metadata change, a rolling restart and done, with nothing to finalize. A patch is the cheapest upgrade there is; staying on `x.y.0` for a year is a choice to keep its bugs.

## Heading for 5.0

Deprecations are how a minor release warns about the next major. The ones in 4.3 and 4.4 an operator should act on:

| Deprecated | Since | What to do |
| --- | --- | --- |
| `kafka-streams-scala` | 4.3 | move Streams code to the Java DSL; it goes in 5.0 |
| the classic consumer protocol (KIP-1274) | 4.3 info message | test `group.protocol=consumer`; 5.0 makes it the default, 6.0 removes classic from `KafkaConsumer` |
| `broker.id` (KIP-1232) | 4.4 | write `node.id`; `broker.id` goes in 5.0 |
| `kafka-broker-api-versions.sh` (KIP-1220) | 4.4 | use `kafka-cluster.sh api-versions`; the script goes "in the next major release" |
| `group.coordinator.rebalance.protocols` (KIP-1237) | 4.3 | stop setting it; from 5.0 every protocol is on and the feature versions alone decide |
| `ClientQuotaCallback.updateClusterMetadata` (KIP-1200) | 4.4 | custom quota plugins drop it before 5.0 |
| group coordinator Yammer metrics (KIP-1301) | 4.4 | move dashboards to the Kafka metrics that replace them |

KIP-1274 is the one every learner of this course has seen. Phase 1, in 4.3, adds an informational message when a consumer uses the classic protocol, and the console consumer, which still uses classic by default, prints it:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic notes --partitions 1 --replication-factor 1
Created topic notes.

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic notes --timeout-ms 3000 2>&1 | grep -m1 KIP-848
The consumer rebalance protocol (KIP-848) is production-ready! Set group.protocol=consumer to try it out. See https://kafka.apache.org/documentation/#consumer_rebalance_protocol
```

Phase 2, in 5.0, switches the default to the consumer protocol and turns the message into a deprecation warning for anyone who sets `classic` explicitly; phase 3, in 6.0, removes classic from `KafkaConsumer`. The broker keeps the classic protocol, which Connect and other group users rely on ([KIP-1274](https://cwiki.apache.org/confluence/display/KAFKA/KIP-1274:+Deprecate+and+remove+support+for+Classic+rebalance+protocol+in+KafkaConsumer)). An application that depends on classic behaviour, such as a custom client-side assignor, has until 5.0 to move ([[rebalancing]]).

## Auditing a config

Before a minor or major upgrade, scan every node's config for what the target release no longer reads or will stop reading. A small script does it; here is one for the settings this module and [[kraft-and-the-controller]] named:

```sh runnable
mkdir -p ~/lab/plan
cat > ~/lab/plan/audit.sh <<'EOF'
#!/bin/sh
# audit.sh FILE: print each setting in FILE that 4.x removed or 4.4 deprecates, in file order
grep -v '^[[:space:]]*#' "$1" \
  | sed -n 's/^[[:space:]]*\([^=[:space:]]*\)[[:space:]]*=.*/\1/p' \
  | grep -E -x 'broker\.id|zookeeper\..*|inter\.broker\.protocol\.version|broker\.id\.generation\.enable|reserved\.broker\.max\.id|control\.plane\.listener\.name|controlled\.shutdown\.(max\.retries|retry\.backoff\.ms)|leader\.imbalance\.per\.broker\.percentage|password\.encoder\..*|group\.coordinator\.rebalance\.protocols'
EOF
chmod +x ~/lab/plan/audit.sh
```

- `grep -v '^[[:space:]]*#'` drops comment lines, so a commented-out setting is not reported.
- `sed -n 's/.../\1/p'` keeps each `key=value` line's key, spaces around it allowed, and prints nothing for other lines.
- `grep -E -x` keeps the keys that match one of the names in full (`-x`); `zookeeper\..*` and `password\.encoder\..*` match whole families.

Try it on an old config:

```sh runnable
cat > ~/lab/plan/old.properties <<'EOF'
broker.id=3
log.dirs=/data/kafka
zookeeper.connect=192.0.2.10:2181
inter.broker.protocol.version=3.6
# controlled.shutdown.max.retries=5
num.network.threads=8
EOF
```

```console runnable
$ ~/lab/plan/audit.sh ~/lab/plan/old.properties
broker.id
zookeeper.connect
inter.broker.protocol.version

$ ~/lab/plan/audit.sh /etc/kafka/server.properties; echo "exit $?"
exit 1
```

The commented line is skipped. The lab's own config has none of them, and the script's last `grep` exits 1 when it matches nothing, which a wrapper can read as "clean". The node itself warns about some of this at start, in its log:

```console runnable
$ grep -h -i -m3 deprecat /var/log/kafka/server.log*
```

Nothing, as expected from a clean config. A deprecated setting the release still reads logs a warning when the node starts: 4.4 writes `The 'broker.id' configuration is deprecated and will be removed in Apache Kafka 5.0. Please use 'node.id' instead.` A setting the release no longer knows, such as `zookeeper.connect` on 4.x, gets no line at all: the broker ignores it without a word. So the log catches deprecations after each node of a roll starts, beside the last lesson's health gate, and only the audit catches what was removed.

```mistakes
- **Staying on x.y.0.** Patch releases carry the data-loss and security fixes, with nothing to finalize.
- **Skipping several minor releases without reading each one's notes.** Every change in between applies.
- **Waiting for 5.0 to handle a deprecation.** The release that removes it is the one you cannot roll back from easily.
- **Treating the KIP-848 message as noise.** It is phase 1 of a plan that changes the default in 5.0.
- **Auditing with a plain grep for a key.** Comments and similar names give false hits; match whole keys on uncommented lines.
```

## How others do it

Every system with a cluster solves the same problem: nodes on two versions at once, and new behaviour held back until all can handle it.

**RabbitMQ** has **feature flags**, which "allow for rolling upgrades of cluster members without shutting down the entire cluster" ([feature flags](https://www.rabbitmq.com/docs/feature-flags)). `rabbitmqctl list_feature_flags` shows each as enabled, disabled or unsupported, and `rabbitmqctl enable_feature_flag all` turns on every stable one after the last node is upgraded. Two rules differ from Kafka's: an enabled flag "cannot be disabled", and flags graduate to required, so before a rolling upgrade all stable flags of the current version must be on, or the upgrade "may fail". Rolling upgrades go only between supported series (3.13, 4.0 and 4.1 go to 4.2 first, then on). For the drain step RabbitMQ has a command, `rabbitmq-upgrade drain`, which puts the node in maintenance mode: it moves quorum queue leaders off the node and closes its clients. `rabbitmq-diagnostics check_if_node_is_quorum_critical` exits with an error when stopping the node would leave a quorum queue or stream without its quorum: the job of this module's health gate ([upgrade](https://www.rabbitmq.com/docs/upgrade)). Going back is not on offer: "RabbitMQ does not officially support downgrades", and once the new flags are on a rollback is "impossible". For the safest path it documents **blue-green**: a new cluster beside the old, messages moved with federation or Shovel, applications switched over, so going back is switching back. (The lab's RabbitMQ add-on is 4.0.5; `drain` and the flags commands exist there too.)

**NATS** stops a server in **lame-duck mode**: SIGUSR2 (or `nats-server --signal ldm=PID`) makes it stop accepting connections, hand over its Raft leaderships, and close clients gradually over `lame_duck_duration` (2 minutes by default) after `lame_duck_grace_period` (10 s). The rule for JetStream clusters: "upgrade the non-leaders first, and the meta-leader last", and check each stream's replicas are current before the next node ([NATS](https://docs.nats.io/learn/deployment/rolling-upgrades)): this module's leader-last order and gate. NATS has no cluster-wide feature levels to finalize. Its release notes allow downgrades within limits: since 2.12 a server that finds a stream or consumer using newer features puts it in "an unsupported/offline mode", and the 2.12 notes say "only downgrade to v2.11.9 or higher" ([NATS 2.12](https://docs.nats.io/release-notes/upgrade-to-2.12)).

**Pulsar** upgrades by layer: "upgrade bookies first, and then upgrade brokers, proxies, and your clients", the metadata store before them if it needs it. Bookie autorecovery is turned off during the upgrade, and each layer starts with a **canary**, a few nodes on the new version, a bookie first in read-only mode ([Pulsar](https://pulsar.apache.org/docs/next/administration-upgrade/)). Brokers hold no data, so rolling them is a matter of handing over topic bundles; the storage layer is where the care goes, as Kafka's brokers are.

**Redpanda** is closest to Kafka. Each broker goes into **maintenance mode**, `rpk cluster maintenance enable <node-id> --wait`, which drains its leaderships; `rpk cluster health --watch --exit-when-healthy` waits until the cluster is healthy without it; then the broker is upgraded and restarted and taken out again with `rpk cluster maintenance disable <node-id>`, before the next. "New features are enabled only after upgrading all brokers in the cluster", and by default the upgrade finalizes on its own when the last broker runs the new version; 26.2 adds deferred finalization, an Enterprise feature, for a soak period. Rules Kafka does not have: "You can upgrade only one feature release at a time", and "Downgrades are possible only between patch releases of the same feature release". A rollback to the old version works only while at least one broker still runs it and the cluster has not restarted, or, with deferred finalization, until you finalize ([Redpanda, vendor docs for its own product](https://docs.redpanda.com/current/upgrade/rolling-upgrade/)).

**Managed services** run the roll for you. Amazon MSK upgrades a cluster's Kafka version as an operation you start and watch (`aws kafka update-cluster-kafka-version`), with steps `UPDATE_APACHE_KAFKA_BINARIES` and `FINALIZE_UPDATE`, and "version downgrades aren't supported"; it does not update your clients ([MSK](https://docs.aws.amazon.com/msk/latest/developerguide/version-upgrades.html)). Confluent Cloud rolls its clusters at its own discretion, and its upgrade policy rates the impact of a roll as "Minimal: standard Kafka state changes that clients handle gracefully, for example leader elections" ([Confluent Cloud upgrade policy, vendor](https://docs.confluent.io/cloud/current/release-notes/upgrade-policy.html)). A fully serverless streaming service goes one step further: there is no broker version to see at all, only the client SDKs to keep current.

| System | Drain a node | Gate between nodes | New behaviour turned on | Going back |
| --- | --- | --- | --- | --- |
| Kafka | controlled shutdown on SIGTERM | your script: URP, ISR, fencing, quorum lag | `kafka-features.sh upgrade`, by you, per feature or release | before finalizing; some metadata versions and features after |
| RabbitMQ | `rabbitmq-upgrade drain` | `check_if_node_is_quorum_critical` | `enable_feature_flag`, by you | downgrades unsupported, impossible once new flags are on; blue-green to switch back |
| NATS | lame-duck mode (SIGUSR2) | stream replicas current | no cluster-wide levels | downgrade to a supported older release; streams using newer features go offline |
| Pulsar | broker bundle handover; bookie read-only canary | your checks per layer | per release | keep the old binaries and data; storage format changes do not undo |
| Redpanda | `rpk cluster maintenance enable` | `rpk cluster health` | on its own when all brokers upgrade (deferrable in Enterprise) | while one broker still runs the old version, or until you finalize when deferred |
| MSK / Confluent Cloud | the provider | the provider | the provider | MSK: no downgrades |

**When you would pick it:** Kafka's model, with explicit finalization, suits teams that want a soak period on the new software and the control to choose when the format changes; Redpanda's automatic finalization suits teams that want fewer steps and accept one release at a time; RabbitMQ's blue-green is the choice when a rollback must stay possible after the switch, at the cost of a second cluster; and a managed service is the choice when nobody on the team should be running rolling restarts at all.

## Practice

```quiz
id: pu-cadence
question: How many Kafka releases a year does the release plan aim for, and which lines get patch releases?
options:
  - One a year, every line for two years
  - text: Three a year; patch releases for the last three lines
    correct: true
  - Monthly; only the latest line
  - Two a year; the last two lines
explain: Rolling upgrades are tested from the last three releases too.
```

```quiz
id: pu-patch
question: Why is 4.3.2 worth taking quickly on a 4.3 cluster with tiered storage?
options:
  - It adds share groups
  - text: It fixes data loss in tiered size-based retention after a leader election, with no metadata change to finalize
    correct: true
  - It raises metadata.version
  - It is required for 4.4
explain: KAFKA-20732; a patch is a rolling restart and nothing else.
```

```quiz
id: pu-1274
question: What does KIP-1274 plan for the classic consumer protocol in KafkaConsumer?
options:
  - Removal in 4.4
  - text: An info message in 4.3, the consumer protocol as default in 5.0, removal from KafkaConsumer in 6.0
    correct: true
  - Removal from the broker in 5.0
  - Nothing; it is permanent
explain: The broker keeps classic groups, which Connect and others use.
```

```quiz
id: pu-rabbit
question: Which is true of every RabbitMQ feature flag but not of most Kafka features?
options:
  - They are enabled after every node is upgraded
  - text: An enabled flag can never be disabled
    correct: true
  - They are listed with a command
  - They gate new behaviour during a rolling upgrade
explain: Kafka lets you lower most features and some metadata versions; only kraft.version never goes down.
```

```quiz
id: pu-redpanda
question: How does Redpanda's finalization differ from Kafka's by default?
options:
  - It needs a command per feature
  - text: It finalizes on its own once every broker runs the new version
    correct: true
  - It never finalizes
  - It finalizes before the first broker restarts
explain: Deferred finalization is an Enterprise option from 26.2.
```

```quiz
id: pu-nats
question: In which order does NATS say to upgrade a JetStream cluster?
options:
  - The meta-leader first
  - text: The non-leaders first, the meta-leader last
    correct: true
  - All at once
  - By server name
explain: The same reason this module restarts the KRaft quorum leader last.
```

```task
id: pu-audit
title: Audit a config
goal: |
  Write an executable script `/home/learner/lab/plan/audit.sh` that takes a properties file as its argument and prints, one per line and in the order they appear, the keys of its uncommented settings that are any of: `broker.id`, any `zookeeper.*`, `inter.broker.protocol.version`, `broker.id.generation.enable`, `reserved.broker.max.id`, `control.plane.listener.name`, `controlled.shutdown.max.retries`, `controlled.shutdown.retry.backoff.ms`, `leader.imbalance.per.broker.percentage`, any `password.encoder.*`, `group.coordinator.rebalance.protocols`. It prints nothing else. The check runs it on a config of its own.
setup: mkdir -p /home/learner/lab/plan && rm -f /home/learner/lab/plan/audit.sh
folder: /home/learner/lab/plan
hints:
  - "Drop comments with `grep -v '^[[:space:]]*#'`, keep keys with `sed -n 's/^[[:space:]]*\\([^=[:space:]]*\\)[[:space:]]*=.*/\\1/p'`."
  - "`grep -E -x 'broker\\.id|zookeeper\\..*|...'` keeps whole keys only, so `broker.id.generation.enable` needs its own alternative."
checks:
  - name: audit.sh is executable
    run: "[ -x /home/learner/lab/plan/audit.sh ] && echo executable || echo missing"
    expect: executable
  - name: it reports the removed and deprecated keys, in order, and nothing else
    run: |
      f=/tmp/audit-check.$$
      printf '%s\n' 'node.id=1' 'broker.id=1' 'log.dirs=/data/kafka' 'zookeeper.connect=192.0.2.10:2181' 'zookeeper.session.timeout.ms=18000' '# inter.broker.protocol.version=3.5' 'inter.broker.protocol.version = 3.6' 'broker.rack=a' 'leader.imbalance.per.broker.percentage=10' 'group.coordinator.rebalance.protocols=classic,consumer' > $f
      /home/learner/lab/plan/audit.sh $f 2>&1
      rm -f $f
    expect: |
      broker.id
      zookeeper.connect
      zookeeper.session.timeout.ms
      inter.broker.protocol.version
      leader.imbalance.per.broker.percentage
      group.coordinator.rebalance.protocols
  - name: it prints nothing for the lab's clean config
    run: /home/learner/lab/plan/audit.sh /etc/kafka/server.properties 2>&1 | wc -l
    expect: "0"
solution: |
  cat > ~/lab/plan/audit.sh <<'EOF'
  #!/bin/sh
  grep -v '^[[:space:]]*#' "$1" \
    | sed -n 's/^[[:space:]]*\([^=[:space:]]*\)[[:space:]]*=.*/\1/p' \
    | grep -E -x 'broker\.id|zookeeper\..*|inter\.broker\.protocol\.version|broker\.id\.generation\.enable|reserved\.broker\.max\.id|control\.plane\.listener\.name|controlled\.shutdown\.(max\.retries|retry\.backoff\.ms)|leader\.imbalance\.per\.broker\.percentage|password\.encoder\..*|group\.coordinator\.rebalance\.protocols'
  EOF
  chmod +x ~/lab/plan/audit.sh
```
