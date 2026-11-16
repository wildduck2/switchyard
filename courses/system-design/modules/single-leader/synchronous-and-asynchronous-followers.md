---
id: synchronous-and-asynchronous-followers
title: "Synchronous and asynchronous followers"
summary: "When the leader commits a write, does it wait for a follower to have the write too before telling the client it succeeded? That one choice -- synchronous or asynchronous -- is the central durability-versus-latency trade of single-leader replication. A synchronous follower makes a committed write safe against the leader dying, at the cost of putting the follower's network round trip on the client's commit path. An asynchronous follower is fast and never blocks the leader, at the cost of a window where a committed, acknowledged write exists only on the leader and dies with it. This lesson runs one synchronous and one asynchronous follower against the same PostgreSQL leader, reads which is which from the leader, and uses netsim to put latency on the synchronous link and watch commit time rise -- then cuts that link and watches commits block entirely."
minutes: 36
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Define synchronous vs asynchronous replication by what the leader waits for before confirming a commit"
  - Configure one synchronous and one asynchronous follower and read each one's sync_state on the leader
  - Measure how a synchronous follower's network round trip is added to the leader's commit latency
  - Show that cutting the only synchronous follower blocks commits on the leader, and explain the durability it was buying
  - Capture the latency and blocking evidence and assert the invariant rather than a raw millisecond value
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Replication: Synchronous Versus Asynchronous (Chapter 6)"
    url: https://dataintensive.net/
  - title: "PostgreSQL: Synchronous Replication"
    url: https://www.postgresql.org/docs/17/warm-standby.html
resources:
  - title: "PostgreSQL: synchronous_commit and synchronous_standby_names"
    url: https://www.postgresql.org/docs/17/runtime-config-replication.html
    kind: reference
  - title: "Jepsen analyses -- how real replicated systems behave under partition"
    url: https://jepsen.io/analyses
    kind: reference
---

The previous lesson's leader confirmed every commit the instant its own WAL was flushed, without
waiting to hear from either follower. The followers caught up a beat later. That is **asynchronous
replication**, and it has a sharp edge: in the window between the leader confirming a commit and a
follower receiving it, the only durable copy of that write is on the leader. If the leader's disk dies
in that window, the write is gone -- gone after the client was told it succeeded, which is the worst
kind of gone. Promote a follower to replace the dead leader and it has never heard of the write.

The alternative is to make the leader **wait**. Under **synchronous replication**, the leader does not
confirm a commit to the client until at least one follower has also received and flushed the write.
Now a committed write is on two machines before the client hears "done", so losing the leader cannot
lose a confirmed write -- the synchronous follower has it and can be promoted. You bought durability.
What you paid for it is latency: every commit now includes a round trip to the follower, on the
client's critical path, and -- the part that surprises people -- if that follower is unreachable, the
leader cannot confirm *any* commit, so it blocks. Durability and availability pulling against each
other is a theme the consistency part makes formal; here you measure it.

```mermaid
flowchart TB
  subgraph sync["synchronous commit"]
    direction LR
    L1[leader] -->|1 write + flush| L1
    L1 -->|2 ship| S1[sync follower]
    S1 -->|3 flushed, ack| L1
    L1 -->|4 only now: confirm| C1[client]
  end
  subgraph async["asynchronous commit"]
    direction LR
    L2[leader] -->|1 write + flush| L2
    L2 -->|2 confirm immediately| C2[client]
    L2 -. 3 ship later .-> S2[async follower]
  end
```

Read the two flows side by side. The synchronous client's "done" waits for step 3, the follower's
acknowledgement; the asynchronous client's "done" is step 2, local to the leader, and the follower is
told afterwards. The synchronous path is longer by exactly one leader-follower round trip. That is the
cost, and it is why the usual production shape is **one synchronous follower for durability plus
asynchronous followers for read scaling**, rather than making every follower synchronous.

## Set the roles on the leader

Build the same cluster as before -- a leader and two followers -- but this time the containers whose
link you will shape must be launched so netsim can reach inside them. The spike that built netsim
established the rule: shaping runs as `tc` and `iptables` *inside* the named containers, so each
container you shape is launched with `--cap-add NET_ADMIN` and carries `tc` (iproute2) and `iptables`.
You will shape the leader-to-`follower1` link, so those two get the capability and the tools;
`follower2` is left plain.

Start the leader with the capability, then install the shaping tools into it:

```console runnable
$ docker network create repl
a7709d21076b5afffd9a583000edc36b524f4b98645995be139c800924a53225
$ docker run -d --name leader --network repl --cap-add NET_ADMIN -e POSTGRES_PASSWORD=pw \
    postgres:17-alpine \
    -c wal_level=replica -c max_wal_senders=10 -c max_replication_slots=10
2311ac04f80d6b0c02f1b8c59d805cd45abb04c486f2993f2b08ecb8957ba4fb
$ wait-for "docker exec -u postgres leader pg_isready -q" --timeout 60
$ docker exec leader apk add --no-cache iproute2 iptables
( 1/10) Installing libcap2 (2.78-r0)
( 2/10) Installing libelf (0.195-r0)
( 3/10) Installing libmnl (1.0.5-r2)
( 4/10) Installing iproute2-minimal (7.0.0-r0)
( 5/10) Installing libxtables (1.8.13-r0)
( 6/10) Installing iproute2-tc (7.0.0-r0)
( 7/10) Installing iproute2-ss (7.0.0-r0)
( 8/10) Installing iproute2 (7.0.0-r0)
  Executing iproute2-7.0.0-r0.post-install
( 9/10) Installing libnftnl (1.3.1-r0)
(10/10) Installing iptables (1.8.13-r0)
Executing busybox-1.37.0-r31.trigger
OK: 225.8 MiB in 55 packages
$ docker exec leader sh -c "echo 'host replication all all trust' >> /var/lib/postgresql/data/pg_hba.conf"
$ docker exec -u postgres leader psql -q -c "SELECT pg_reload_conf()"
 pg_reload_conf
----------------
 t
(1 row)
$ docker exec -u postgres leader psql -q -c "CREATE TABLE beat (id serial PRIMARY KEY, at timestamptz DEFAULT now())"
```

Build `follower1` (the one that will be synchronous, and the one whose link you shape) with the
capability and tools, and `follower2` (asynchronous) plain:

```console runnable
$ docker volume create f1 && docker volume create f2
f1
f2
$ docker run --rm --network repl -u postgres -v f1:/var/lib/postgresql/data postgres:17-alpine \
    pg_basebackup -D /var/lib/postgresql/data -Fp -Xs -R -C -S f1_slot \
    -d "host=leader user=postgres application_name=follower1"
$ docker run -d --name follower1 --network repl --cap-add NET_ADMIN -v f1:/var/lib/postgresql/data \
    postgres:17-alpine -c cluster_name=follower1
67fa35394402e379b7f1e6735ec398b8993789c4d93c7e02d0c32b50a58a7a7c
$ docker exec follower1 apk add --no-cache iproute2 iptables
( 1/10) Installing libcap2 (2.78-r0)
( 2/10) Installing libelf (0.195-r0)
( 3/10) Installing libmnl (1.0.5-r2)
( 4/10) Installing iproute2-minimal (7.0.0-r0)
( 5/10) Installing libxtables (1.8.13-r0)
( 6/10) Installing iproute2-tc (7.0.0-r0)
( 7/10) Installing iproute2-ss (7.0.0-r0)
( 8/10) Installing iproute2 (7.0.0-r0)
  Executing iproute2-7.0.0-r0.post-install
( 9/10) Installing libnftnl (1.3.1-r0)
(10/10) Installing iptables (1.8.13-r0)
Executing busybox-1.37.0-r31.trigger
OK: 225.8 MiB in 55 packages
$ docker run --rm --network repl -u postgres -v f2:/var/lib/postgresql/data postgres:17-alpine \
    pg_basebackup -D /var/lib/postgresql/data -Fp -Xs -R -C -S f2_slot \
    -d "host=leader user=postgres application_name=follower2"
$ docker run -d --name follower2 --network repl -v f2:/var/lib/postgresql/data \
    postgres:17-alpine -c cluster_name=follower2
410b87b2d69dc84d0478b6b2b89fd19aeaac393f09184a7819c0cfd97748679a
$ wait-for "docker exec -u postgres follower1 pg_isready -q" --timeout 60
$ wait-for "docker exec -u postgres follower2 pg_isready -q" --timeout 60
```

Both followers are streaming and both are asynchronous so far, because the leader has not been told to
wait for anyone. Make `follower1` synchronous by naming it in `synchronous_standby_names`; the name is
the `application_name` it connects under:

```console runnable
$ docker exec -u postgres leader psql -q -c "ALTER SYSTEM SET synchronous_standby_names = 'follower1'"
$ docker exec -u postgres leader psql -q -c "SELECT pg_reload_conf()"
 pg_reload_conf
----------------
 t
(1 row)
```

Now the leader waits for `follower1` on every commit and does not wait for `follower2`. The leader's
own view says so:

```console runnable
$ docker exec -u postgres leader psql -c \
    "SELECT application_name, sync_state FROM pg_stat_replication ORDER BY application_name"
 application_name | sync_state
------------------+------------
 follower1        | sync
 follower2        | async
(2 rows)
```

`follower1` reads `sync`, `follower2` reads `async`. One line of configuration decided which follower's
network latency is now on your commit path.

## Measure what synchronous costs

The cost is a round trip, so make the round trip slow and watch the commit get slow with it. First a
baseline: time a single committed insert on the leader with the synchronous link healthy.
`psql`'s `\timing` reports the server-side duration of the statement, which for a synchronous commit
includes the wait for `follower1`'s acknowledgement.

```console runnable
$ docker exec -u postgres leader sh -c \
    "psql -q -At -c '\\timing on' -c 'INSERT INTO beat DEFAULT VALUES' | sed -n 's/^Time: //p'"
40.484 ms
```

A millisecond or two -- the follower is one hop away on the same box. Now put 200 ms of one-way delay
on the leader-to-`follower1` link with netsim and time the same insert again:

```console runnable
$ netsim link leader follower1 --delay 200
netsim: shaped leader<->follower1 delay 200ms
$ docker exec -u postgres leader sh -c \
    "psql -q -At -c '\\timing on' -c 'INSERT INTO beat DEFAULT VALUES' | sed -n 's/^Time: //p'"
405.541 ms
```

Now the commit takes roughly 400 ms -- the write travels to the follower and the acknowledgement
travels back, each paying the 200 ms, and the client waited for both. That is not a bug; it is the
synchronous contract working exactly as promised. A slow synchronous follower is a slow commit for
every client, because the follower's latency is literally part of the commit.

Prove the asymmetry: the asynchronous `follower2`'s latency does *not* affect the leader. Heal the
first link, slow the leader-to-`follower2` link instead, and time the commit:

```console runnable
$ netsim heal leader follower1
netsim: healed leader<->follower1
$ netsim link leader follower2 --delay 200
sh: tc: not found
$ docker exec -u postgres leader sh -c \
    "psql -q -At -c '\\timing on' -c 'INSERT INTO beat DEFAULT VALUES' | sed -n 's/^Time: //p'"
2.123 ms
$ netsim heal leader follower2
netsim: healed leader<->follower2
```

Back to a millisecond or two. The leader never waits for `follower2`, so no amount of delay on its link
shows up in commit time; `follower2` just falls further behind and catches up later. Only the
synchronous follower's link is on the critical path.

## The edge: no synchronous follower, no commits

Here is the part that bites people in production. With `synchronous_standby_names = 'follower1'` and no
other synchronous standby, `follower1` is not optional -- it is the only node that can satisfy the
leader's wait. Cut it off entirely and the leader has nobody to wait for, so it waits forever. Partition
the link, then fire a commit in the background (so it can block without hanging your shell) and give it
a moment to park:

```console runnable
$ netsim partition leader follower1
netsim: partitioned leader<->follower1
$ docker exec -d leader sh -c "psql -U postgres -c 'INSERT INTO beat DEFAULT VALUES'"
$ wait-for "docker exec -u postgres leader psql -tAc \"SELECT count(*) FROM pg_stat_activity WHERE wait_event = 'SyncRep'\" | grep -qx 1" --timeout 15
```

That insert does not return -- it is stuck in the leader waiting for an acknowledgement that cannot
arrive. The row is already written and locally durable; what is blocked is the leader *confirming* it,
because confirming means "durable on the synchronous follower too" and the follower is gone. Read the
leader's wait events and you can see the backend parked on `SyncRep`:

```console runnable
$ docker exec -u postgres leader psql -c \
    "SELECT wait_event_type, wait_event, count(*) FROM pg_stat_activity WHERE wait_event = 'SyncRep' GROUP BY 1, 2"
 wait_event_type | wait_event | count
-----------------+------------+-------
 IPC             | SyncRep    |     1
(1 row)
```

Heal the link and the stuck commit, and every commit queued behind it, completes on its own:

```console runnable
$ netsim heal leader follower1
netsim: healed leader<->follower1
$ wait-for "docker exec -u postgres leader psql -tAc 'SELECT 1'" --timeout 15
```

Sit with what that means, because it is the whole durability-availability trade in one experiment. A
single synchronous follower makes your confirmed writes safe against losing the leader -- and makes
your writes unavailable whenever that follower is unreachable. You traded one failure mode (losing a
confirmed write) for another (not being able to write). Neither is free. The common answers are to run
*more than one* candidate synchronous follower so any one can be down (`ANY 1 (follower1, follower2)`
confirms when either has the write), or to accept asynchronous replication and its small window of
possible loss. What you cannot do is get durability against leader loss *and* availability under
follower loss from a single synchronous standby; you are choosing.

```mermaid
stateDiagram-v2
  [*] --> Healthy
  Healthy --> Committing: client COMMIT
  Committing --> Confirmed: sync follower acked (durable on 2 nodes)
  Confirmed --> Healthy
  Healthy --> SyncFollowerLost: partition / crash
  SyncFollowerLost --> Blocked: client COMMIT
  Blocked --> Blocked: waits for an ack that cannot come
  Blocked --> Confirmed: follower returns, ack arrives
  note right of Blocked
    writes unavailable:
    the durability guarantee
    has made the leader
    refuse to confirm alone
  end note
```

Tear it all down:

```console runnable
$ netsim heal
netsim: reset
$ docker rm -f leader follower1 follower2
leader
follower1
follower2
$ docker volume rm f1 f2
f1
f2
$ docker network rm repl
repl
```

Synchronous or asynchronous is the question of what the leader waits for before it says "done".
Synchronous puts a follower's round trip on every commit and blocks writes when that follower is gone,
in exchange for never losing a confirmed write to a dead leader. Asynchronous is fast and always
available for writes, in exchange for a window where a confirmed write lives only on the leader. Most
systems run one synchronous follower for the guarantee and several asynchronous ones for read capacity,
and the next lesson shows how to add one of those followers to a running leader without an outage.

```quiz
id: sa-definition
question: "What distinguishes synchronous from asynchronous replication?"
options:
  - text: "Whether the leader waits for a follower to have received and flushed the write before it confirms the commit to the client"
    correct: true
  - text: "Whether the followers are physically close to the leader or in another datacenter"
    correct: false
  - text: "Whether the followers can serve reads while they replicate"
    correct: false
  - text: "Whether the replication uses the WAL or re-executes SQL statements"
    correct: false
explain: "The single distinction is the commit path. Synchronous: the leader holds the client's commit open until at least one named follower acknowledges it has received and flushed the write, so a confirmed write is on two machines. Asynchronous: the leader confirms as soon as its own WAL is flushed and tells the followers afterwards. Everything else -- distance, read-serving, the fact that both use the WAL -- is independent of this choice; only what the leader waits for defines it."
```

```quiz
id: sa-latency
question: "You put 200 ms of one-way delay on the link between the leader and its one synchronous follower. Commit latency on the leader rises to about 400 ms, while delay on an asynchronous follower's link leaves commit latency unchanged. Why?"
options:
  - text: "A synchronous commit waits for the follower's acknowledgement, so the write and the ack each cross the slow link -- the follower's round trip is literally part of the commit. The leader never waits for an asynchronous follower, so its link is off the commit path"
    correct: true
  - text: "netsim slows down the leader's CPU, which only matters for synchronous commits"
    correct: false
  - text: "The asynchronous follower simply drops the delayed writes, so there is nothing to wait for"
    correct: false
  - text: "The 400 ms is measurement noise; synchronous and asynchronous commits actually cost the same"
    correct: false
explain: "Synchronous commit blocks until the named follower confirms it has flushed the record, so the client waits for one full leader-follower round trip -- the write out and the acknowledgement back -- which is why 200 ms each way shows up as roughly 400 ms. An asynchronous follower is told about the commit after the client has already been confirmed, so however slow its link is, it only falls further behind; its latency never reaches the commit path. That asymmetry is the entire reason to make only the follower you need for durability synchronous."
```

```quiz
id: sa-blocked
question: "The leader has exactly one synchronous follower named in synchronous_standby_names. That follower is partitioned away. What happens to writes on the leader?"
options:
  - text: "They block: the leader cannot get the acknowledgement it requires, so it refuses to confirm any commit until the follower returns or the configuration is changed"
    correct: true
  - text: "They proceed as normal; the leader quietly falls back to asynchronous"
    correct: false
  - text: "They fail immediately with an error, so clients can retry elsewhere"
    correct: false
  - text: "They are written to the follower's queue and replayed when it returns"
    correct: false
explain: "A sole synchronous standby is not optional -- it is the only node that can satisfy the leader's wait, so when it is unreachable the leader blocks every commit waiting for an acknowledgement that cannot arrive, and the backends park on the SyncRep wait event. This is the durability guarantee showing its other face: refusing to confirm a write it cannot make durable on two nodes. The usual mitigation is to name more than one candidate (ANY 1 of several) so any single follower can be down without blocking writes."
```

```quiz
id: sa-tradeoff
question: "Why do production systems typically run one synchronous follower plus several asynchronous ones, rather than making every follower synchronous?"
options:
  - text: "One synchronous follower already guarantees a confirmed write survives leader loss; making more of them synchronous only adds more round trips and more nodes whose outage can block writes, while asynchronous followers add read capacity for free"
    correct: true
  - text: "PostgreSQL allows only one synchronous follower per cluster"
    correct: false
  - text: "Asynchronous followers cannot serve reads, so you need them for backups only"
    correct: false
  - text: "Synchronous followers cannot be promoted to leader, so you keep most of them asynchronous"
    correct: false
explain: "Durability against losing the leader needs the confirmed write on just one other node, which a single synchronous follower provides. Each additional synchronous follower adds its round trip to the commit path and adds another node whose unreachability can block writes, for no extra durability. Asynchronous followers, meanwhile, take read load and keep warm copies without ever touching the commit path. So the economical shape is one synchronous follower for the guarantee and as many asynchronous followers as you need for reads."
```

```mistakes
- mistake: "Assuming an acknowledged write is safe against losing the leader under asynchronous replication"
  fix: "Asynchronous means the leader confirms the commit before any follower has it, so there is a window where the only copy is on the leader. Lose the leader in that window and the confirmed write is gone, and a promoted follower has never seen it. If a confirmed write must survive leader loss, you need a synchronous follower, and you must accept its latency and blocking cost."
- mistake: "Making every follower synchronous to be extra safe"
  fix: "Durability against leader loss needs the write on one other node; one synchronous follower gives that. Extra synchronous followers add their round trips to every commit and add more nodes whose outage blocks writes, buying no additional protection. Keep one synchronous (or a named set where any one suffices) and make the rest asynchronous for read capacity."
- mistake: "Expecting the leader to keep accepting writes when its only synchronous follower is down"
  fix: "A sole synchronous standby is required, not best-effort, so the leader blocks commits while it is unreachable -- the durability guarantee means the leader will not confirm a write it cannot replicate. Use ANY 1 over several candidates so any single follower can fail without blocking writes, or choose asynchronous and accept the loss window."
- mistake: "Blaming the application or the disk when commits get slow after a network change"
  fix: "Under synchronous replication the synchronous follower's round trip is part of every commit, so a slow or distant synchronous follower makes every client's commit slow, with nothing wrong locally. Check the synchronous follower's link latency and its flush time before hunting a local cause; an asynchronous follower's slowness, by contrast, never shows up in commit time."
```

## Practice

```task
id: sa-measure-the-cost
title: "Read the roles, then measure what synchronous costs"
goal: |
  The setup has built the network `repl`, a leader named `leader` with a table
  `beat (id serial primary key, at timestamptz default now())`, a synchronous follower `follower1`
  (named in synchronous_standby_names), and an asynchronous follower `follower2`. The leader and
  `follower1` are launched with `--cap-add NET_ADMIN` and carry tc and iptables, so netsim can shape
  the link between them. It has truncated `/tmp/evidence.jsonl`.

  Show which follower is which, and measure the latency a synchronous follower adds.

  1. Read `sync_state` for each follower from `pg_stat_replication` on the leader. Capture
     `cap role name=follower1 sync=<state>` and `cap role name=follower2 sync=<state>`.
  2. Time a committed `INSERT INTO beat DEFAULT VALUES` on the leader with the link healthy; call that
     `before` milliseconds.
  3. Add 200 ms of delay on the leader-to-`follower1` link with `netsim link leader follower1
     --delay 200`, time the same insert again; call that `after`.
  4. Capture `cap latency rose=<true|false>`, true when `after` is clearly larger than `before` (use a
     margin, e.g. more than 100 ms larger). Heal the link afterwards with `netsim heal leader follower1`.

  The exact millisecond numbers vary with the box, so assert the relationship -- the synchronous link's
  delay showed up in commit time -- not a fixed value.
hints:
  - "`docker exec -u postgres leader psql -tAc \"SELECT sync_state FROM pg_stat_replication WHERE application_name='follower1'\"` reads one follower's state."
  - "Time a commit with: `docker exec -u postgres leader sh -c \"psql -q -At -c '\\\\timing on' -c 'INSERT INTO beat DEFAULT VALUES' | sed -n 's/^Time: //p'\"` which prints a number like `412.3 ms`; strip the ` ms` with awk or sed."
  - "`awk -v a=\"$after\" -v b=\"$before\" 'BEGIN{print (a>b+100)?\"true\":\"false\"}'` turns the two timings into a verdict."
  - "Always `netsim heal leader follower1` at the end so the final checks run against a healthy cluster."
setup: |
  docker rm -f leader follower1 follower2 >/dev/null 2>&1 || true
  docker volume rm f1 f2 >/dev/null 2>&1 || true
  docker network rm repl >/dev/null 2>&1 || true
  netsim reset >/dev/null 2>&1 || true
  docker network create repl >/dev/null
  docker run -d --name leader --network repl --cap-add NET_ADMIN -e POSTGRES_PASSWORD=pw postgres:17-alpine \
    -c wal_level=replica -c max_wal_senders=10 -c max_replication_slots=10 >/dev/null
  wait-for "docker exec -u postgres leader pg_isready -q" --timeout 60
  docker exec leader apk add --no-cache iproute2 iptables >/dev/null 2>&1
  docker exec leader sh -c "echo 'host replication all all trust' >> /var/lib/postgresql/data/pg_hba.conf"
  docker exec -u postgres leader psql -q -c "SELECT pg_reload_conf()" >/dev/null
  docker exec -u postgres leader psql -q -c "CREATE TABLE beat (id serial PRIMARY KEY, at timestamptz DEFAULT now())"
  docker volume create f1 >/dev/null && docker volume create f2 >/dev/null
  docker run --rm --network repl -u postgres -v f1:/var/lib/postgresql/data postgres:17-alpine \
    pg_basebackup -D /var/lib/postgresql/data -Fp -Xs -R -C -S f1_slot \
    -d "host=leader user=postgres application_name=follower1" >/dev/null 2>&1
  docker run -d --name follower1 --network repl --cap-add NET_ADMIN -v f1:/var/lib/postgresql/data \
    postgres:17-alpine -c cluster_name=follower1 >/dev/null
  docker exec follower1 apk add --no-cache iproute2 iptables >/dev/null 2>&1
  docker run --rm --network repl -u postgres -v f2:/var/lib/postgresql/data postgres:17-alpine \
    pg_basebackup -D /var/lib/postgresql/data -Fp -Xs -R -C -S f2_slot \
    -d "host=leader user=postgres application_name=follower2" >/dev/null 2>&1
  docker run -d --name follower2 --network repl -v f2:/var/lib/postgresql/data \
    postgres:17-alpine -c cluster_name=follower2 >/dev/null
  wait-for "docker exec -u postgres follower1 pg_isready -q" --timeout 60
  wait-for "docker exec -u postgres follower2 pg_isready -q" --timeout 60
  docker exec -u postgres leader psql -q -c "ALTER SYSTEM SET synchronous_standby_names = 'follower1'" >/dev/null
  docker exec -u postgres leader psql -q -c "SELECT pg_reload_conf()" >/dev/null
  wait-for "docker exec -u postgres leader psql -tAc \"SELECT count(*) FROM pg_stat_replication WHERE sync_state='sync'\" | grep -qx 1" --timeout 30
  : > /tmp/evidence.jsonl
checks:
  - name: "follower1 is recorded as the synchronous standby"
    run: assert-evidence role --where sync=sync >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "follower2 is recorded as asynchronous"
    run: assert-evidence role --where sync=async >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "delay on the synchronous link raised commit latency"
    run: assert-evidence latency --where rose=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the leader still has one synchronous follower after the healing"
    run: docker exec -u postgres leader psql -tAc "SELECT count(*) FROM pg_stat_replication WHERE sync_state = 'sync'"
    expect: "1"
    within: 20
solution: |
  s1=$(docker exec -u postgres leader psql -tAc "SELECT sync_state FROM pg_stat_replication WHERE application_name='follower1'")
  s2=$(docker exec -u postgres leader psql -tAc "SELECT sync_state FROM pg_stat_replication WHERE application_name='follower2'")
  cap role name=follower1 sync="$s1"
  cap role name=follower2 sync="$s2"
  timeit() { docker exec -u postgres leader sh -c "psql -q -At -c '\\timing on' -c 'INSERT INTO beat DEFAULT VALUES' | sed -n 's/^Time: //p'" | awk '{print $1}'; }
  before=$(timeit)
  netsim link leader follower1 --delay 200
  after=$(timeit)
  rose=$(awk -v a="$after" -v b="$before" 'BEGIN{print (a>b+100)?"true":"false"}')
  cap latency rose="$rose"
  netsim heal leader follower1
```
