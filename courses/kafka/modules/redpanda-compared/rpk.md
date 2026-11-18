---
id: rpk
title: rpk, one tool for everything
summary: "Where Kafka has forty-odd shell scripts, Redpanda has rpk: one Go binary that creates, describes, produces to and consumes from topics, manages groups, sets cluster-wide configuration through the admin API, and keeps profiles for several clusters, Kafka ones included. Use each part, learn how to make rpk's consumer stop, and see how centrally managed cluster properties differ from Kafka's per-broker files."
minutes: 40
objectives:
  - Create, describe, alter and delete topics with rpk topic, and read its tables
  - Produce keyed records with rpk topic produce and its format string, and consume them with rpk topic consume, -o, -n, -f and a group, so that it always stops
  - List, describe and seek groups with rpk group, and match each command to kafka-consumer-groups.sh
  - Read and set cluster properties with rpk cluster config get, set and status, and explain how they differ from Kafka's server.properties and dynamic broker configs
  - Point rpk at another cluster with -X and with a profile, including at Apache Kafka, and remove the profile again
sources:
  - title: "Redpanda: rpk topic consume (vendor documentation)"
    url: https://docs.redpanda.com/current/reference/rpk/rpk-topic/rpk-topic-consume/
  - title: "Redpanda: rpk topic produce (vendor documentation)"
    url: https://docs.redpanda.com/current/reference/rpk/rpk-topic/rpk-topic-produce/
  - title: "Redpanda: configure cluster properties (vendor documentation)"
    url: https://docs.redpanda.com/current/manage/cluster-maintenance/cluster-property-configuration/
  - title: "Redpanda: rpk profile create (vendor documentation)"
    url: https://docs.redpanda.com/current/reference/rpk/rpk-profile/rpk-profile-create/
  - title: "Redpanda: quick start (vendor documentation)"
    url: https://docs.redpanda.com/current/get-started/quick-start/
  - title: "Redpanda: rpk (vendor documentation)"
    url: https://docs.redpanda.com/current/get-started/rpk/
  - title: "Kafka 4.4: dynamic broker configs"
    url: https://kafka.apache.org/44/configuration/broker-configs/
resources:
  - title: "franz-go"
    url: https://github.com/twmb/franz-go
    kind: tool
    note: The Go Kafka client rpk is built on; its partitioner and group behaviour are what rpk's produce and consume do.
  - title: "Redpanda: cluster properties reference (vendor documentation)"
    url: https://docs.redpanda.com/current/reference/properties/cluster-properties/
    kind: reference
    note: Every property rpk cluster config can set, with its default, type and whether it needs a restart.
---

## One binary instead of forty scripts

Apache Kafka ships a script per job: `kafka-topics.sh`, `kafka-console-producer.sh`, `kafka-console-consumer.sh`, `kafka-consumer-groups.sh`, `kafka-configs.sh` and the rest, each a JVM that starts, does one thing and exits. Redpanda ships **`rpk`**, one Go binary built on the franz-go client, with subcommands:

| rpk | Kafka's tool | Talks over |
| --- | --- | --- |
| `rpk topic create / list / describe / alter-config / delete` | `kafka-topics.sh`, `kafka-configs.sh --entity-type topics` | Kafka protocol |
| `rpk topic produce`, `rpk topic consume` | the console producer and consumer, kcat | Kafka protocol |
| `rpk group list / describe / seek / delete` | `kafka-consumer-groups.sh` | Kafka protocol |
| `rpk cluster info` | `kafka-cluster.sh cluster-id`, `kafka-metadata-quorum.sh` | Kafka protocol |
| `rpk cluster config get / set / status`, `rpk cluster health`, `rpk cluster license` | `kafka-configs.sh --entity-type brokers`, JMX | admin API (HTTP) |
| `rpk redpanda start / mode / tune`, `rpk iotune` | `kafka-server-start.sh`, nothing for tuning | the local machine |
| `rpk profile` | none: `--command-config` files | rpk's own config |

The commands that use the Kafka protocol work against any Kafka cluster; the admin API ones only against Redpanda. Every command takes `-h` for its help, and `-X` to override where it goes, which the end of this lesson uses.

## Topics

```console runnable
$ rpk topic create metrics -p 3 -r 1
TOPIC    STATUS
metrics  OK
```

- **`-p 3`**: three partitions. **`-r 1`**: replication factor 1, the only one a single broker can hold. Without them, rpk takes the cluster defaults (`default_topic_partitions`, `default_topic_replications`), both 1 here.
- **`STATUS OK`**: one row per topic created. A topic that exists already shows `TOPIC_ALREADY_EXISTS: The topic has already been created.` in this column, and rpk exits with an error; it has no `--if-not-exists`.

Describe it. `rpk topic describe` prints a summary, the configs and the partitions; `-p` asks for the partitions alone:

```console runnable
$ rpk topic describe metrics -p
PARTITION  LEADER  EPOCH  REPLICAS  LOG-START-OFFSET  HIGH-WATERMARK
0          0       1      [0]       0                 0
1          0       1      [0]       0                 0
2          0       1      [0]       0                 0
```

- **`LEADER 0`**: broker 0 leads each partition, its Raft group's leader.
- **`EPOCH`**: the leader epoch, which Kafka also has; in Redpanda it is the Raft term. It goes up with each election, and a new topic shows `1` on every partition: one election each.
- **`REPLICAS [0]`**: the broker ids holding a copy. There is no ISR column: with Raft there is no in-sync set to report, only replicas, and whether a majority of them is caught up ([[replication-and-isr]]; the fourth lesson).
- **`LOG-START-OFFSET`**, **`HIGH-WATERMARK`**: the first and the next offset of each partition, what `kafka-get-offsets.sh --time earliest` and `--time latest` print.

## Producing

`rpk topic produce` reads stdin, one record per line by default. `-f` sets how each line is parsed, with the same `%` verbs consume uses for printing: `%k` the key, `%v` the value, `%p` a partition. Here a key, a space, and a value:

```console runnable
$ printf 'cpu 0.71\nmem 0.42\ndisk 0.13\ncpu 0.68\n' | rpk topic produce metrics -f '%k %v\n' -o '%k partition %p offset %o\n' | sort
cpu partition 0 offset 0
cpu partition 0 offset 2
disk partition 0 offset 1
mem partition 2 offset 0
```

- **`-o '%k partition %p offset %o\n'`**: what rpk prints for each record once the broker has acknowledged it, with the same verbs: the key, the partition and the offset. Without `-o`, rpk prints `Produced to partition P at offset O with timestamp T.`, which has no key. (On `rpk topic consume`, below, `-o` is another flag: the offset to start from.)
- **`sort`**: rpk prints the lines as each partition's batch is acknowledged, so their order can change between runs; sorted, it does not.

The partitions read straight off the output: both `cpu` records went to partition 0, at offsets 0 and 2, `disk` to partition 0 between them, at offset 1, and `mem` to partition 2. Partition 1 got nothing. rpk's client hashes keys with **murmur2**, the hash Kafka's Java client uses, so a key lands on the same partition from rpk as from the console producer. The next lesson shows that the partition is the client's choice, not the broker's, and that not every client makes the same one.

Other flags worth knowing: `-k KEY` gives every line the same key; `-H key:value` adds a header (repeatable); `-p N` forces a partition; `--acks` sets acks (`-1` all, the default, `1` or `0`); `-Z` makes an empty value a tombstone ([[compaction-and-tables]]); `-z` picks a compression codec.

## Consuming, and making it stop

`rpk topic consume` has no `--timeout-ms`. Two things make it stop:

- **`-n N`**: "Quit after consuming this number of records". If fewer than N ever arrive, it waits for ever.
- **`-o` with an end**: `-o :end` reads from the start "until the current end" and exits; `-o 2:4` a range of offsets; `-o @-1m:end` a minute back up to now. `-o start` and `-o end` alone set only where to start, and it keeps waiting.

So every consume in this module either reads up to `:end`, or has `-n` and `timeout`, the coreutils command that kills a program after a number of seconds, as a hard stop. Read everything, with a format:

```console runnable
$ rpk topic consume metrics -o :end -f '%p %o %k %v\n' | sort
0 0 cpu 0.71
0 1 disk 0.13
0 2 cpu 0.68
2 0 mem 0.42
```

- **`-o :end`**: from each partition's start to its high watermark at the moment the command starts, then exit.
- **`-f '%p %o %k %v\n'`**: partition, offset, key, value. `%t` is the topic, `%d` the timestamp, `%h` starts a header spec, `%x` and `%y` the producer id and epoch; `%v{hex}` and other modifiers change how a field is printed.
- **`sort`**: rpk reads the partitions in parallel, so their records interleave in no fixed order. Within a partition the order is the log's.

Without `-f`, rpk prints each record as JSON, the default format:

```console runnable
$ rpk topic consume metrics -p 2 -o :end
{
  "topic": "metrics",
  "key": "mem",
  "value": "0.42",
  "timestamp": 1794788951943,
  "partition": 2,
  "offset": 0
}
```

`-p 2` reads only partition 2. The fields are the topic, key, value, timestamp, partition and offset; the record has no headers, so there is no `headers` field. The JSON is what a script would parse with `jq`.

## Groups

Consume as the group `dash`. A group stops being "start to end" (its committed offsets decide where it starts), so this read uses `-n` with `timeout`:

```console runnable
$ timeout 20 rpk topic consume metrics -g dash -o start -n 4 -f '%k %v\n' | sort
cpu 0.68
cpu 0.71
disk 0.13
mem 0.42
```

- **`-g dash`**: join the group `dash`; partitions are assigned by the group, so `-p` cannot be combined with it.
- **`-o start`**: where to begin when the group has no committed offset, Kafka's `auto.offset.reset=earliest`.
- **`-n 4`**: stop after four; rpk commits what it read as it leaves.
- **`timeout 20`**: the hard stop if fewer than four ever came; it would end rpk with exit status 124.

```console runnable
$ rpk group list
BROKER  GROUP  STATE
0       dash   Empty

$ rpk group describe dash
GROUP                  dash
COORDINATOR-NODE       0
COORDINATOR-PARTITION  __consumer_offsets/9
STATE                  Empty
BALANCER               
MEMBERS                0
TOTAL-LAG              0

TOPIC    PARTITION  CURRENT-OFFSET  LOG-START-OFFSET  LOG-END-OFFSET  LAG   MEMBER-ID  CLIENT-ID  HOST
metrics  0          3               0                 3               0                           
metrics  1          -               0                 0               -                           
metrics  2          1               0                 1               0                           
```

`rpk group list` prints one line per group: the broker that coordinates it, its name and its state. `rpk group describe` prints a summary, then a row per partition:

- **`STATE Empty`**: no members now, offsets kept, as in Kafka's `kafka-consumer-groups.sh --describe`. **`MEMBERS 0`** says the same.
- **`COORDINATOR-NODE 0`**, **`COORDINATOR-PARTITION __consumer_offsets/9`**: the broker that coordinates the group, the leader of the `__consumer_offsets` partition the group id hashes onto, Kafka's design ([[consumer-groups]]). The hash and the partition count are Redpanda's own, so the same group id need not land on the same partition number on Kafka.
- **`BALANCER`**: the assignor the members used, empty with no members.
- **`TOTAL-LAG 0`**: the lag of every partition, added up.
- **`CURRENT-OFFSET`**, **`LOG-END-OFFSET`**, **`LAG`**: the committed offset, the high watermark and the difference, the same three columns Kafka's tool prints. **`LOG-START-OFFSET`** is the first offset still in the partition. `MEMBER-ID`, `CLIENT-ID` and `HOST` name the member that owns each partition, blank with none.
- **Partition 1** holds no records, and `dash` never committed an offset there, so its committed offset and lag are `-`.

Kafka's own tool reads the same group from Redpanda, because it is the same protocol:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:19092 --describe --group dash 2>/dev/null

GROUP           TOPIC           PARTITION  CURRENT-OFFSET  LOG-END-OFFSET  LAG             CONSUMER-ID     HOST            CLIENT-ID
dash            metrics         0          3               3               0               -               -               -
dash            metrics         2          1               1               0               -               -               -
```

The same committed offsets and lag, in Kafka's layout: no `LOG-START-OFFSET` column, `-` for the member columns, and no row for partition 1, because Kafka's tool lists only the partitions where the group has an offset. The blank line first is part of how the tool prints its table. `2>/dev/null` drops what it writes to stderr, here the note that the group has no active members.

Move the group back to the start, the job of `--reset-offsets --to-earliest --execute`:

```console runnable
$ rpk group seek dash --to start
TOPIC    PARTITION  PRIOR-OFFSET  CURRENT-OFFSET
metrics  0          3             0
metrics  1          -1            0
metrics  2          1             0
```

One row per partition, partition 1 included: its `PRIOR-OFFSET` of `-1` is the protocol's value for "no committed offset", and the group now has offset 0 there like everywhere else. `--to` also takes `end` or a timestamp, and `--to-group OTHER` copies another group's offsets. As in Kafka, it works only while the group has no members ([[consumer-groups]]). `rpk group delete dash` would remove it.

## Cluster properties, set once for the whole cluster

Kafka keeps most settings in each broker's `server.properties`, read at start. A subset can be changed live with `kafka-configs.sh --entity-type brokers`, per broker or as a cluster-wide default, and those dynamic values are stored in the metadata log. Everything else needs a file edit on every broker and a rolling restart, and nothing stops two brokers' files disagreeing.

Redpanda turns that round. **Cluster properties** are "stored internally and automatically replicated across all nodes", in the controller log, and set through the admin API; `redpanda.yaml` keeps only broker properties, and "If `redpanda.yaml` contains cluster properties, Redpanda ignores them". One value, the same on every broker. Read one:

```console runnable
$ rpk cluster config get auto_create_topics_enabled
false

$ rpk cluster config get log_retention_ms
604800000
```

- **`auto_create_topics_enabled false`**: Redpanda does not create a topic because a client wrote to it. Kafka's `auto.create.topics.enable` defaults to `true` ([[topic-design]]).
- **`log_retention_ms 604800000`**: seven days, the cluster default a topic's `retention.ms` overrides, the same default as Kafka's `log.retention.hours=168`.

Change one and look at the result:

```console runnable
$ rpk cluster config set auto_create_topics_enabled true
Successfully updated configuration. New configuration version is 3.

$ rpk cluster config status
NODE  CONFIG-VERSION  NEEDS-RESTART  INVALID  UNKNOWN
0     3               false          []       []
```

- **`New configuration version is 3`**: every change bumps the cluster's config version. It is 3, not 1, on a node that has just been reset, because the cluster recorded two configuration changes of its own as it formed, before this first `set`. The number counts changes, not your commands.
- **`CONFIG-VERSION`**: the version each broker has applied. A broker that lags shows an older one.
- **`NEEDS-RESTART`**: some properties take effect only after a restart; this column says when a broker is waiting for one. `auto_create_topics_enabled` applies at once.
- **`INVALID`**, **`UNKNOWN`**: properties a broker rejected or does not know, as can happen with a newer property during a rolling upgrade.

Put it back, so the rest of the module runs with the default:

```console runnable
$ rpk cluster config set auto_create_topics_enabled false
Successfully updated configuration. New configuration version is 4.
```

Version 4: putting a value back is a change like any other.

`rpk cluster config edit` opens all properties in an editor (not something to type into this lab's terminal), `export` and `import` move them between clusters as YAML.

Topic properties work as in Kafka, under Kafka's names:

```console runnable
$ rpk topic alter-config metrics --set retention.ms=7200000
TOPIC    STATUS
metrics  OK

$ rpk topic describe metrics -c | grep -E '^(KEY|cleanup.policy|retention.ms) '
KEY                                   VALUE          SOURCE
cleanup.policy                        delete         DEFAULT_CONFIG
retention.ms                          7200000        DYNAMIC_TOPIC_CONFIG
```

**`SOURCE`** is the source field of Kafka's DescribeConfigs response: `DYNAMIC_TOPIC_CONFIG` set on this topic, `DEFAULT_CONFIG` inherited. `--delete KEY` removes an override.

## Pointing rpk somewhere else

rpk finds its cluster in this order, as far as its help describes it: the `-X` flags on the command line; the current profile in `~/.config/rpk/rpk.yaml`; the `rpk` section of `redpanda.yaml` (in the current directory, then `/etc/redpanda/`). This lab has no `rpk.yaml`, so the third applies.

`-X` overrides for one command. rpk's Kafka-protocol commands work against Apache Kafka too:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic from-kafka --partitions 2
Created topic from-kafka.

$ rpk -X brokers=localhost:9092 topic list
NAME        PARTITIONS  REPLICAS
from-kafka  2           1
```

`-X brokers=localhost:9092` points the Kafka protocol at the Kafka node; `-X list` prints every key `-X` accepts (`tls.enabled`, `user`, `pass`, `sasl.mechanism`, `admin.hosts` and more).

A **profile** saves such settings under a name and makes them current:

```console runnable
$ rpk profile create kafka -s brokers=localhost:9092 -d "the Apache Kafka node"
Created and switched to new profile "kafka".

$ rpk cluster info -b
ID    HOST       PORT
1*    localhost  9092

$ rpk profile list
NAME    DESCRIPTION
kafka*  the Apache Kafka node
```

- **`-s brokers=localhost:9092`**: a setting, by its `-X` name. **`-d`**: the description `rpk profile list` shows. `create` also makes the new profile the current one, as its message says.
- **`rpk cluster info -b`**: only the brokers section: now Kafka's node 1, at `localhost`, the host the Kafka node advertises, and marked `*` as the controller Kafka reports in its Metadata answer.
- **`kafka*`**: the current profile.

An admin API command has nothing to talk to on Kafka, which has no such API; `rpk cluster health` against this profile fails to connect. Profiles are how one terminal works with several clusters: `rpk profile use NAME` switches, `--profile NAME` picks one for one command.

The profile lives in `~/.config/rpk/rpk.yaml`, outside `~/lab`, so delete it now, or every later `rpk` command would go to Kafka:

```console runnable
$ rpk profile delete kafka
Deleted profile "kafka".
This was the selected profile; rpk will use defaults until a new profile is selected.

$ rpk cluster info -b
ID    HOST       PORT
0*    127.0.0.1  19092
```

The second line of the delete message says no profile is selected now, so rpk goes back to its defaults: the `rpk` section of `/etc/redpanda/redpanda.yaml`. Back on Redpanda's broker 0, at the `127.0.0.1` that file names.

## Clean up

```console runnable
$ rpk group delete dash
GROUP  STATUS
dash   OK

$ rpk topic delete metrics
TOPIC    STATUS
metrics  OK

$ kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic from-kafka
```

`rpk group delete` and `rpk topic delete` print a row per name with `OK`; `kafka-topics.sh --delete` prints nothing when it succeeds.

```mistakes
- **rpk topic consume with -n and no end or timeout.** It has no --timeout-ms; if fewer records arrive it waits for ever. Read to -o :end, or wrap it in timeout.
- **Expecting -o end to stop at the end.** It only says where to start; -o :end is "up to the current end".
- **Putting cluster properties in redpanda.yaml.** Redpanda ignores them there; set them with rpk cluster config set.
- **Leaving a profile pointed at another cluster.** Every later rpk command goes there; rpk profile list shows the current one with a star.
- **Expecting rpk cluster commands to work against Kafka.** Commands on the admin API (health, config, license) exist only on Redpanda; the Kafka-protocol ones work on both.
```

## Practice

```quiz
id: rpk-stop
question: Which rpk consume is sure to return on its own, however many records the topic holds?
options:
  - "`rpk topic consume t -n 10`"
  - "`rpk topic consume t -o end`"
  - text: "`rpk topic consume t -o :end`"
    correct: true
  - "`rpk topic consume t -o start`"
explain: ":end reads up to the current end and exits; -n waits until N records came; start and end only set the starting point."
```

```quiz
id: rpk-murmur
question: rpk and the Java console producer both send the key `cpu` to a 3-partition topic. Do they choose the same partition?
options:
  - text: Yes; both hash keys with murmur2 the way Kafka's Java client does
    correct: true
  - No; the broker decides and each broker chooses differently
  - Only if the topic is compacted
  - Only on Redpanda
explain: The partition is the client's choice. The next lesson shows a client that hashes differently.
```

```quiz
id: rpk-central
question: How are Redpanda cluster properties stored?
options:
  - In each broker's redpanda.yaml, which must match
  - text: In the controller log, replicated to every broker, and set through the admin API with rpk cluster config
    correct: true
  - In ZooKeeper
  - In a topic configuration
explain: redpanda.yaml holds broker properties only; Kafka's dynamic cluster-wide configs are the nearest equivalent.
```

```quiz
id: rpk-restart
question: After rpk cluster config set, which column of rpk cluster config status tells you a broker must be restarted?
options:
  - CONFIG-VERSION
  - text: NEEDS-RESTART
    correct: true
  - INVALID
  - UNKNOWN
explain: CONFIG-VERSION is the version applied; INVALID and UNKNOWN list rejected or unknown properties.
```

```quiz
id: rpk-seek
question: Which Kafka command does `rpk group seek dash --to start` correspond to?
options:
  - "`kafka-consumer-groups.sh --delete --group dash`"
  - text: "`kafka-consumer-groups.sh --reset-offsets --group dash --all-topics --to-earliest --execute`"
    correct: true
  - "`kafka-console-consumer.sh --group dash --from-beginning`"
  - "`kafka-configs.sh --alter --entity-type groups`"
explain: Both move committed offsets, and both only while the group has no members.
```

```command
id: rpk-cmd-create
question: Create the topic `events` on Redpanda with 6 partitions and replication factor 1, with rpk.
accept:
  - rpk topic create events -p 6 -r 1
  - rpk topic create events -r 1 -p 6
  - rpk topic create events --partitions 6 --replicas 1
pattern: '^rpk topic create events( (-p|--partitions) 6| (-r|--replicas) 1){2}$'
placeholder: rpk topic create …
```

```task
id: rpk-readings
title: Readings, a group and a retention override with rpk
goal: |
  Using only `rpk`, on Redpanda:

  1. Create the topic `readings` with 3 partitions and `retention.ms` set to `3600000`.
  2. Produce these six records, each a key and a value separated by a space: `s1 20.5`, `s2 19.0`, `s3 22.1`, `s1 20.7`, `s2 19.2`, `s3 22.4`.
  3. Read all six as the group `dash`, so that its total lag is 0.
setup: |
  @include shared/rp.sh
  rp_ready
  rpk profile delete kafka >/dev/null 2>&1 || true
  stop_clients
  drop_groups dash
  rpk topic delete readings >/dev/null 2>&1 || true
hints:
  - "`rpk topic create readings -p 3 -c retention.ms=3600000` sets a config at creation; `rpk topic alter-config` would do it afterwards."
  - "`printf 's1 20.5\\ns2 19.0\\n...' | rpk topic produce readings -f '%k %v\\n'`"
  - "`timeout 30 rpk topic consume readings -g dash -o start -n 6` stops after six records, or after 30 seconds."
checks:
  - name: readings has 3 partitions
    run: kafka-get-offsets.sh --bootstrap-server localhost:19092 --topic readings 2>/dev/null | grep -c '^readings:'
    expect: "3"
    within: 20
  - name: retention.ms is set on the topic
    run: rpk topic describe readings -c 2>/dev/null | awk '$1 == "retention.ms" {print $2, $3}'
    expect: 3600000 DYNAMIC_TOPIC_CONFIG
  - name: the topic holds the six records with their keys
    run: rpk topic consume readings -o :end -f '%k %v\n' 2>/dev/null | sort
    expect: |
      s1 20.5
      s1 20.7
      s2 19.0
      s2 19.2
      s3 22.1
      s3 22.4
  - name: dash has committed all six
    run: "rpk group describe dash 2>/dev/null | awk '$1 == \"readings\" {s += $3} END {print s}'"
    expect: "6"
    within: 30
solution: |
  rpk topic create readings -p 3 -c retention.ms=3600000
  printf 's1 20.5\ns2 19.0\ns3 22.1\ns1 20.7\ns2 19.2\ns3 22.4\n' | rpk topic produce readings -f '%k %v\n'
  timeout 30 rpk topic consume readings -g dash -o start -n 6
```
