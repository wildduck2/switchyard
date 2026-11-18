---
id: log-directories
title: Moving between log directories
summary: "A broker can store its partitions on several disks, one log directory each (JBOD). Give node 3 a second directory and format it, read both with kafka-log-dirs.sh, move a replica from one to the other with log_dirs in a reassignment plan, watch the future copy being built under --replica-alter-log-dirs-throttle, and cordon a directory or a whole broker with cordoned.log.dirs (KIP-1066, Kafka 4.3) so that no new replicas land there."
minutes: 40
objectives:
  - "Explain JBOD in KRaft: several `log.dirs`, how a broker picks one for a new replica, and what happens when one disk fails"
  - Add a log directory to a broker, format it with `kafka-storage.sh format --ignore-formatted`, and read both directories with `kafka-log-dirs.sh`
  - Move a replica between directories on one broker with `log_dirs` in a reassignment plan, and read the future replica and the `--verify` lines for it
  - Throttle such a move with `--replica-alter-log-dirs-throttle`
  - Cordon a log directory or a broker with `cordoned.log.dirs`, and follow the guide's steps to retire a directory
sources:
  - title: "Basic Kafka operations: decommissioning brokers, decommissioning log directories, limiting bandwidth"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "Broker configs: log.dirs, metadata.log.dir, cordoned.log.dirs, log.dir.failure.timeout.ms, replica.alter.log.dirs.io.max.bytes.per.second"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "KIP-1066: Mechanism to cordon brokers and log directories"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-1066%3A+Mechanism+to+cordon+brokers+and+log+directories
  - title: "kafka-storage.sh format (4.4 source)"
    url: https://github.com/apache/kafka/blob/4.4/metadata/src/main/java/org/apache/kafka/metadata/storage/Formatter.java
resources:
  - title: "KIP-858: Handle JBOD broker disk failure in KRaft"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-858%3A+Handle+JBOD+broker+disk+failure+in+KRaft
    kind: spec
    note: Directory IDs, how a broker tells the controller where each replica lives, and what a failed directory does.
  - title: "KIP-113: Support replicas movement between log directories"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-113%3A+Support+replicas+movement+between+log+directories
    kind: spec
    note: The AlterReplicaLogDirs API and the future replica.
---

## Several disks, one broker

`log.dirs` is "A comma-separated list of the directories where the log data is stored" ([broker configs](https://kafka.apache.org/44/configuration/broker-configs/)). With one entry, a broker keeps everything in one directory. With several, each usually its own disk, the broker spreads its partition replicas over them. That is **JBOD**, just a bunch of disks: no RAID underneath, Kafka's own replication across brokers is the redundancy.

- **Where a new replica goes.** The broker picks the directory with the fewest partitions in it. Partitions are not split: one replica lives whole in one directory. Directories fill unevenly when partitions grow at different rates, which is one reason to move replicas between them.
- **The metadata log.** On a node that is also a controller, the KRaft metadata log goes in `metadata.log.dir`, or the first of `log.dirs` when that is unset ([[kraft-and-the-controller]]).
- **A failed disk.** Each directory has an ID, written by `kafka-storage.sh format` into its `meta.properties`, and the broker tells the controller which directory holds each replica (KIP-858, Kafka 3.7 and later). When a directory fails, the broker reports it, and only the replicas in it go offline on that broker; their partitions elect leaders elsewhere. If the broker cannot report it within `log.dir.failure.timeout.ms` (30 seconds), "the broker will fail and shut down". A failure of the directory with the metadata log stops the broker.

The lab's nodes have one directory each. Give node 3 a second.

## Node 3 gets a second directory

Start the cluster, and before touching node 3, put a topic on it, so its replica is in the first directory:

```console runnable
$ klab cluster
cluster up: brokers localhost:9092,localhost:9192,localhost:9292 (nodes 1-3)

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic events --replica-assignment 3:1
Created topic events.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic events --num-records 6000 --record-size 500 --throughput -1 --command-property acks=all | tail -1
6000 records sent, 5347.593583 records/sec (2.55 MB/sec), 622.55 ms avg latency, 869.00 ms max latency, 636 ms 50th, 857 ms 95th, 866 ms 99th, 869 ms 99.9th.
```

`events-0` is on nodes 3 and 1, led by 3, with about 3 MB. A new directory is a config change, which `log.dirs` takes only at a restart (it is read-only), and a format, so the broker trusts the directory. Stop node 3, add `data2`, format it, start it:

```console runnable
$ klab kill 3
node 3 stopped

$ mkdir /var/lib/klab/n3/data2

$ sed -i 's|^log.dirs=.*|log.dirs=/var/lib/klab/n3/data,/var/lib/klab/n3/data2|' /var/lib/klab/n3/server.properties

$ grep '^log.dirs' /var/lib/klab/n3/server.properties
log.dirs=/var/lib/klab/n3/data,/var/lib/klab/n3/data2

$ sed -n 's/^cluster.id=//p' /var/lib/klab/n3/data/meta.properties
b_z8PV3SS3WwtUR_Wu1iZQ

$ kafka-storage.sh format --cluster-id "$(sed -n 's/^cluster.id=//p' /var/lib/klab/n3/data/meta.properties)" --config /var/lib/klab/n3/server.properties
Log directory /var/lib/klab/n3/data is already formatted. Use --ignore-formatted to ignore this directory and format the others.
```

`klab kill 3` stops node 3; nodes 1 and 2 keep the controller quorum. `sed -i` rewrites the `log.dirs=` line of node 3's config in place to list both directories. The cluster ID comes from the existing directory's `meta.properties`, so the new one joins the same cluster; `"$(...)"` puts the `sed` output, the ID, into the command line. `klab cluster` makes a random ID each time, so yours differs. Node 3's config names its quorum in `controller.quorum.voters`, so `format` needs none of the controller flags (the single node, which has no `controller.quorum.voters`, would need `--no-initial-controllers` for the same job). And `format` refuses: one directory is formatted already, and formatting it again would wipe a broker's identity. `--ignore-formatted` says to skip those and format the rest:

```console runnable
$ kafka-storage.sh format --cluster-id "$(sed -n 's/^cluster.id=//p' /var/lib/klab/n3/data/meta.properties)" --config /var/lib/klab/n3/server.properties --ignore-formatted | grep -v '^Bootstrap metadata'
Formatting data directory /var/lib/klab/n3/data2 with metadata.version 4.4-IV2.

$ cat /var/lib/klab/n3/data2/meta.properties
#
#Sun Nov 15 01:23:29 UTC 2026
cluster.id=b_z8PV3SS3WwtUR_Wu1iZQ
directory.id=LnriODLFO-7KazTb29W6AA
node.id=3
version=1

$ klab start 3
node 3 started
```

The format printed a long `Bootstrap metadata:` line, which `grep -v` hides; it is the metadata a brand-new cluster would start from, unused here because this is not a metadata directory. **Formatting data directory ... with metadata.version 4.4-IV2** is the one that matters: a data directory, not a metadata one, at `4.4-IV2`, the 4.4 tool's default and newest production `metadata.version`. Its `meta.properties` starts with two comment lines, an empty `#` and the time it was written, which Java's properties writer adds. Then come the cluster ID, a new **`directory.id`**, the ID the controller tracks replicas by, the node ID, and `version=1`, the file's format. Node 3 is back, with two directories.

## Reading both directories

```console runnable
$ kafka-log-dirs.sh --bootstrap-server localhost:9092 --describe --broker-list 3 --topic-list events | tail -1
{"brokers":[{"broker":3,"logDirs":[{"partitions":[{"partition":"events-0","size":3065468,"offsetLag":0,"isFuture":false}],"error":null,"logDir":"/var/lib/klab/n3/data"},{"partitions":[],"error":null,"logDir":"/var/lib/klab/n3/data2"}]}],"version":1}
```

Two entries in `logDirs`: `events-0` in `data`, about 3 MB (`offsetLag` is 0, as it always is for an ordinary replica), and `data2` empty. Both `error` fields are `null`, so both directories are online. The directories are folders on disk, one per partition replica, named `topic-partition`:

```console runnable
$ ls /var/lib/klab/n3/data /var/lib/klab/n3/data2
/var/lib/klab/n3/data:
__cluster_metadata-0	     meta.properties
cleaner-offset-checkpoint    recovery-point-offset-checkpoint
events-0		     replication-offset-checkpoint
log-start-offset-checkpoint

/var/lib/klab/n3/data2:
cleaner-offset-checkpoint    recovery-point-offset-checkpoint
log-start-offset-checkpoint  replication-offset-checkpoint
meta.properties
```

`data` holds the metadata log `__cluster_metadata-0` as well, since it is the first of `log.dirs` and `metadata.log.dir` is unset. `data2` holds only its `meta.properties` and the four checkpoint files the broker keeps per directory, written at startup and listing no partitions yet ([[the-log-on-disk]]).

## Moving a replica to another directory

A move between directories is a reassignment with **`log_dirs`**: the same replica list, and for the replica to move, an absolute directory on its broker instead of `any`. The tool's help: "If absolute log directory path is specified, the replica will be moved to the specified log directory on the broker." Throttle it, to watch it run:

```console runnable
$ mkdir -p ~/lab/logdirs && cd ~/lab/logdirs

$ printf '%s\n' '{"version":1,"partitions":[{"topic":"events","partition":0,"replicas":[3,1],"log_dirs":["/var/lib/klab/n3/data2","any"]}]}' > to-data2.json

$ kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --reassignment-json-file to-data2.json --execute --replica-alter-log-dirs-throttle 10000
Current partition replica assignment

{"version":1,"partitions":[{"topic":"events","partition":0,"replicas":[3,1],"log_dirs":["/var/lib/klab/n3/data","/var/lib/klab/n1/data"]}]}

Save this to use as the --reassignment-json-file option during rollback
Warning: You must run --verify periodically, until the reassignment completes, to ensure the throttle is removed.
The replica-alter-dir throttle limit was set to 10000 B/s
Successfully started partition reassignment for events-0
Successfully started moving log directory to /var/lib/klab/n3/data2 for replica events-0 with broker 3 
```

- `"log_dirs":["/var/lib/klab/n3/data2","any"]` matches `"replicas":[3,1]` position by position: node 3's replica to `data2`, node 1's wherever it is. The lengths must match.
- **The replica-alter-dir throttle limit was set to 10000 B/s**: `--replica-alter-log-dirs-throttle` set `replica.alter.log.dirs.io.max.bytes.per.second` on broker 3, the broker with a directory move. It caps the disk traffic of the copy, and "can be only set dynamically", the broker configs say.
- **Successfully started partition reassignment for events-0**: the replica list did not change, so this part is a no-op.
- **Successfully started moving log directory to /var/lib/klab/n3/data2 for replica events-0 with broker 3**: the tool sent an AlterReplicaLogDirs request to broker 3 (KIP-113). The line ends in a space, which the tool's format string has. For a replica that is also moving to a new broker, the tool retries it until the replica exists there, for up to `--timeout` milliseconds (10,000 by default).

Broker 3 builds a **future replica** in `data2`: a second copy of the partition that a thread fills from the current one, on the same machine, under the throttle:

```console runnable
$ ls /var/lib/klab/n3/data2 | grep events
events-0.34e88353308a40b3b11d36294a9b4b8f-future

$ kafka-log-dirs.sh --bootstrap-server localhost:9092 --describe --broker-list 3 --topic-list events | tail -1
{"brokers":[{"broker":3,"logDirs":[{"partitions":[{"partition":"events-0","size":3065468,"offsetLag":0,"isFuture":false}],"error":null,"logDir":"/var/lib/klab/n3/data"},{"partitions":[{"partition":"events-0","size":1046336,"offsetLag":3952,"isFuture":true}],"error":null,"logDir":"/var/lib/klab/n3/data2"}]}],"version":1}

$ kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --reassignment-json-file to-data2.json --verify
Status of partition reassignment:
Reassignment of partition events-0 is completed.
Reassignment of replica events-0-3 is still in progress.
```

- The folder is `events-0.<id>-future`, the `<id>` a hex string: the future replica, not yet the real one.
- `kafka-log-dirs.sh` shows `events-0` twice on broker 3: the current replica in `data`, still serving, and the future one in `data2` with **`"isFuture":true`**. It has 1,046,336 bytes, about 1 MiB, the first chunk the copy took before the throttle held it back, as with the move between brokers in the last lesson. Its `offsetLag` counts how far it is behind the current replica: 3,952 offsets of the 6,000, so about a third is copied. This is the one place `offsetLag` is not 0.
- `--verify` reports the partition (its replica list is already right) and then the **replica**, named `topic-partition-broker`: `events-0-3` is still moving. No empty line separates them this time, since there is a directory move to report, and no "Clearing" lines follow while it runs.

Clients see nothing: the current replica serves reads and writes, and the future one follows it, new writes included. When it catches up, the broker swaps them, renames the old folder for deletion, and deletes it after the broker's `log.segment.delete.delay.ms` (60 seconds; a topic calls the same delay `file.delete.delay.ms`). Raise the throttle and finish:

```console runnable
$ kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --reassignment-json-file to-data2.json --execute --additional --replica-alter-log-dirs-throttle 50000000 | tail -1
Successfully started moving log directory to /var/lib/klab/n3/data2 for replica events-0 with broker 3 

$ for i in $(seq 30); do kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --reassignment-json-file to-data2.json --verify | grep -q 'completed successfully' && break; sleep 2; done

$ kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --reassignment-json-file to-data2.json --verify
Status of partition reassignment:
Reassignment of partition events-0 is completed.
Reassignment of replica events-0-3 completed successfully.
Clearing broker-level throttles on brokers 1,2,3
Clearing topic-level throttles on topic events

$ ls -d /var/lib/klab/n3/data*/events-0*
/var/lib/klab/n3/data/events-0.56324e4718534ababc65a3c230c8f0d6-delete
/var/lib/klab/n3/data2/events-0
```

`--additional` resubmits the plan with the new rate; with a directory move in the plan, its last line is the move line again. The loop runs `--verify` every 2 seconds until it reports the replica done, and gives up after 30 tries, a minute, so a stuck move cannot hang the terminal. The final `--verify` says **completed successfully** and clears the throttles, the directory one included. `events-0` on node 3 is now in `data2`. The `ls` also lists `events-0.<id>-delete` in `data`: the old copy, renamed and waiting out the 60 seconds of `log.segment.delete.delay.ms` before it is removed. Run the `ls` again a minute later and only `data2/events-0` is left.

## Cordoning: no new replicas here

Moving replicas off a disk does no good if new ones keep landing on it. KIP-1066, in Kafka 4.3, adds **`cordoned.log.dirs`**: "A comma-separated list of the directories that are cordoned" ([broker configs](https://kafka.apache.org/44/configuration/broker-configs/)). A cordoned directory "still fully functions but no new partitions can be allocated on it" ([KIP-1066](https://cwiki.apache.org/confluence/display/KAFKA/KIP-1066%3A+Mechanism+to+cordon+brokers+and+log+directories)). Its replicas keep serving; it just takes no new ones. The config is per-broker and dynamic, and it needs the cluster's `metadata.version` at 4.3-IV0 or later, which a cluster formatted by 4.4 has:

```console runnable
$ kafka-features.sh --bootstrap-server localhost:9092 describe | grep metadata.version
Feature: metadata.version                          SupportedMinVersion: 3.3-IV3          SupportedMaxVersion: 4.4-IV2          FinalizedVersionLevel: 4.4-IV2          Epoch: 110
```

`SupportedMinVersion` and `SupportedMaxVersion` are the range this 4.4 broker can run, `3.3-IV3` to `4.4-IV2`; `FinalizedVersionLevel` is the level the cluster runs at. `Epoch` is the metadata log offset the answering broker had read up to, so it differs on every run. Cordon `data` on node 3, then create a topic with a replica there:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type brokers --entity-name 3 --add-config cordoned.log.dirs=/var/lib/klab/n3/data
Completed updating config for broker 3.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic later --replica-assignment 3:1
Created topic later.

$ ls -d /var/lib/klab/n3/data*/later-*
/var/lib/klab/n3/data2/later-0
```

The new replica went to `data2`, although the broker normally picks the directory with the fewest partitions, which here is `data` (its `events-0` moved out): `data` takes none. The values must be directories from `log.dirs`: "Entries in this list must be entries in log.dirs or log.dir configuration", say the broker configs. With `*`, every directory of the broker is cordoned, and "If all the log directories of a broker are cordoned, the broker is effectively cordoned": no new replicas at all.

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type brokers --entity-name 3 --add-config 'cordoned.log.dirs=*'
Completed updating config for broker 3.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic refused --replica-assignment 3:1 2>&1 | head -1
Error while executing topic command : The manual partition assignment includes broker 3, but all its log directories are cordoned.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic wide --partitions 1 --replication-factor 3 2>&1 | head -1
Error while executing topic command : Unable to replicate the partition 3 time(s): The target replication factor of 3 cannot be reached because only 2 broker(s) are registered or some brokers have all their log directories cordoned.
```

`'cordoned.log.dirs=*'` is quoted so the shell does not expand the `*` into file names. `2>&1 | head -1` keeps the first line of each error. An explicit assignment to node 3 is refused (KIP-1066's `INVALID_REPLICA_ASSIGNMENT`), with a message that gives the reason: all of broker 3's log directories are cordoned. So is a factor of 3 (`INVALID_REPLICATION_FACTOR`), since only two brokers take new replicas; its message says "only 2 broker(s) are registered or some brokers have all their log directories cordoned", the old text with the cordon added. KIP-1066 also refuses a reassignment onto a cordoned broker (`INELIGIBLE_REPLICA`) and a directory move into a cordoned directory. `kafka-log-dirs.sh` in 4.4 does not show which directories are cordoned (the KIP plans it, but the 4.4 tool prints only the fields above); read the config with `kafka-configs.sh --describe`. Uncordon:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type brokers --entity-name 3 --delete-config cordoned.log.dirs
Completed updating config for broker 3.
```

## Retiring a directory

The operations guide retires a directory like this, its example being `/data/dir1` of `/data/dir1,/data/dir2` on broker 1:

1. Cordon it: `kafka-configs.sh --bootstrap-server localhost:9092 --alter --add-config cordoned.log.dirs=/data/dir1 --entity-type brokers --entity-name 1`.
2. Move its replicas away, to other directories of the broker (a plan with `log_dirs`, as above) or to other brokers.
3. Stop the broker, and uncordon the directory through the controller, since the broker is down: `kafka-configs.sh --bootstrap-controller localhost:9093 --alter --delete-config cordoned.log.dirs --entity-type brokers --entity-name 1`.
4. Remove it from `log.dirs` (`/data/dir2` alone) and start the broker.

The uncordon in step 3 is needed because the config would otherwise name a directory that is no longer in `log.dirs`, which its entries must be. Retiring a whole broker is the same idea with `*` and a move to other brokers: the last lesson does it.

```mistakes
- **Adding a directory without formatting it.** A KRaft broker needs a `meta.properties` in every directory; format with the cluster's ID and `--ignore-formatted`.
- **Formatting with a new cluster ID.** The directory then belongs to another cluster and the broker refuses it.
- **`log_dirs` of the wrong length.** It must have one entry per replica, `any` for those that stay where they are.
- **Cordoning, and forgetting to move.** Cordoning only stops new replicas; the existing ones stay until moved.
- **An unquoted `*`.** `cordoned.log.dirs=*` without quotes may expand to file names, or fail in zsh with "no matches found".
```

## Practice

```quiz
id: ld-jbod
question: A broker has `log.dirs=/d1,/d2` and one disk fails. What happens, in KRaft with JBOD?
options:
  - The broker shuts down at once
  - text: The replicas in the failed directory go offline on that broker and lead elsewhere; the broker keeps serving the other directory
    correct: true
  - The partitions in it are split between the remaining directory and other brokers
  - Nothing until the next restart
explain: Unless it is the metadata log's directory, or the broker cannot report the failure within log.dir.failure.timeout.ms.
```

```quiz
id: ld-format
question: Why does adding a directory to `log.dirs` need `kafka-storage.sh format --ignore-formatted`?
options:
  - To copy the existing partitions into it
  - text: The new directory needs a meta.properties with the cluster ID, node ID and a directory ID, and the existing one must not be formatted again
    correct: true
  - To rebuild the metadata log
  - It does not; the broker formats new directories itself
explain: Without --ignore-formatted, format refuses because a directory is already formatted.
```

```quiz
id: ld-future
question: "During a move between directories, `kafka-log-dirs.sh` shows a partition with `\"isFuture\":true`. What is it?"
options:
  - A replica on a broker that has not joined yet
  - text: The new copy being built in the target directory, which replaces the current one when it catches up
    correct: true
  - A replica scheduled for deletion
  - A replica ahead of the leader
explain: The current replica keeps serving while the future one follows it.
```

```quiz
id: ld-cordon
question: What does `cordoned.log.dirs=*` on a broker do?
options:
  - Moves all its replicas to other brokers
  - Makes its replicas read-only
  - text: Lets no new replicas be placed on it; the ones it has keep working
    correct: true
  - Shuts the broker down cleanly
explain: You still move its replicas off with a reassignment.
```

```quiz
id: ld-throttle
question: Which option throttles a move between directories on one broker?
options:
  - "`--throttle`"
  - text: "`--replica-alter-log-dirs-throttle`"
    correct: true
  - "`--timeout`"
  - "`log.flush.interval.bytes`"
explain: It sets replica.alter.log.dirs.io.max.bytes.per.second on the brokers with a directory move.
```

```task
id: ld-move
title: Move the replica to the new disk
goal: |
  Node 3 has two log directories, `/var/lib/klab/n3/data` and `/var/lib/klab/n3/data2`. Its replica of `events-0` is in `data`. Move it to `data2`, keeping `events-0` on nodes 3 and 1, and let the move finish.
setup: |
  @include shared/cluster.sh
  cluster_up
  second_dir
  uncordon
  unthrottle
  labdir logdirs
  ctopic events --replica-assignment 3:1
  fill events 3000 200
  f=/home/learner/lab/logdirs/.start.json
  printf '%s\n' '{"version":1,"partitions":[{"topic":"events","partition":0,"replicas":[3,1],"log_dirs":["/var/lib/klab/n3/data","any"]}]}' > $f
  kafka-reassign-partitions.sh --bootstrap-server $B3 --reassignment-json-file $f --execute >/dev/null 2>&1 || true
  i=0
  until [ -d $L/n3/data/events-0 ] && [ ! -d $L/n3/data2/events-0 ]; do i=$((i + 1)); [ $i -ge 60 ] && break; sleep 1; done
  kafka-reassign-partitions.sh --bootstrap-server $B3 --reassignment-json-file $f --verify >/dev/null 2>&1 || true
  rm -f $f
folder: /home/learner/lab/logdirs
hints:
  - "A plan with the same replicas, `[3,1]`, and `\"log_dirs\":[\"/var/lib/klab/n3/data2\",\"any\"]`."
  - "Write it with `printf '%s\\n' '...' > to-data2.json`, run `--execute`, then `--verify` until the replica says completed successfully."
checks:
  - name: events-0 on node 3 is in data2, and no longer in data
    run: '[ -d /var/lib/klab/n3/data2/events-0 ] && [ ! -d /var/lib/klab/n3/data/events-0 ] && echo moved'
    expect: moved
    within: 60
  - name: events-0 is still on nodes 3 and 1
    run: kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --topic events 2>/dev/null | awk '/Partition:/ {print $8}'
    expect: 3,1
solution: |
  cd ~/lab/logdirs
  printf '%s\n' '{"version":1,"partitions":[{"topic":"events","partition":0,"replicas":[3,1],"log_dirs":["/var/lib/klab/n3/data2","any"]}]}' > to-data2.json
  kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --reassignment-json-file to-data2.json --execute
```

```task
id: ld-cordon-dir
title: Keep new replicas off the old disk
goal: |
  Node 3 has two log directories. Cordon `/var/lib/klab/n3/data` on broker 3, and only that directory, so that new replicas on node 3 go to `/var/lib/klab/n3/data2`.
setup: |
  @include shared/cluster.sh
  cluster_up
  second_dir
  uncordon
hints:
  - "`cordoned.log.dirs` is a per-broker config, set with `kafka-configs.sh --alter --entity-type brokers --entity-name 3`."
  - "`--add-config cordoned.log.dirs=/var/lib/klab/n3/data`"
checks:
  - name: broker 3 cordons exactly the data directory
    run: kafka-configs.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --entity-type brokers --entity-name 3 2>/dev/null | grep -o 'cordoned.log.dirs=[^ ]*' | head -1
    expect: cordoned.log.dirs=/var/lib/klab/n3/data
    within: 20
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type brokers --entity-name 3 --add-config cordoned.log.dirs=/var/lib/klab/n3/data
```

## Back to one node

```console runnable
$ cd && klab stop
stopped
```

`klab stop` deletes the cluster's nodes, node 3's second directory and its edited config with them; the next `klab cluster` writes fresh configs with one directory each.
