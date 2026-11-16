---
id: vitess-topology
title: "The Vitess topology"
summary: "You have outgrown one MySQL, and sharding your application by hand means teaching every query which box to talk to. Vitess puts that knowledge in one place and lets the application keep speaking plain MySQL. This lesson stands up a whole Vitess cluster in one container, names its moving parts -- the topology service, the tablets that wrap each mysqld, and the vtgate proxy the application connects to -- and reads the keyspace and shards straight out of the running cluster so the words stop being abstract."
minutes: 30
objectives:
  - "Name the parts of a Vitess cluster -- topology service, vttablet, mysqld, vtgate, vtctld -- and what each one owns"
  - "Explain the difference between a keyspace, a shard, and a tablet, and why the application never names a shard"
  - "Stand up a self-contained Vitess cluster over MySQL and connect to it as if it were one database"
  - "Read the keyspace and its shards out of the running cluster with SHOW statements against vtgate"
  - "Say where the authoritative sharding metadata lives and who reads it on the request path"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Sharding (Chapter 7)"
    url: https://dataintensive.net/
resources:
  - title: "Vitess -- What is Vitess (architecture and components)"
    url: https://vitess.io/docs/overview/whatisvitess/
    kind: docs
  - title: "Vitess -- vttestserver, a single-container cluster for experiments"
    url: https://vitess.io/docs/reference/programs/vttestserver/
    kind: docs
  - title: "Scaling MySQL at YouTube with Vitess"
    url: https://vitess.io/docs/overview/history/
    kind: article
---

One MySQL is a wonderful thing right up to the day it is not. You hit the ceiling of a single box --
the writes will not fit on one disk, or the working set will not fit in one buffer pool -- and the
only way forward is to spread the data across several machines. The moment you do that by hand, every
part of your application has to learn something it never wanted to know: *which* machine holds the row
it is asking for. The query `SELECT * FROM customer WHERE customer_id = 42` used to be an address in
itself; now it needs a second fact, the shard, that lives nowhere in the SQL.

Vitess is the thing that holds that second fact so your application does not have to. It sits in front
of a fleet of ordinary MySQL servers and presents them to the application as a single database. The
application connects to Vitess with a normal MySQL driver, sends normal MySQL queries, and Vitess
figures out which server -- which **shard** -- owns each row and routes the query there. The sharding
knowledge lives in exactly one place, and that place is not your code.

This lesson is about the shape of a Vitess cluster: the pieces, what each one is responsible for, and
how to read the live topology. We will not shard a table yet -- that is the next lesson. First you
need the map.

## The pieces

A Vitess cluster is not one program. It is a handful of cooperating processes, and each one has a job
that maps cleanly onto a thing you already understand.

- **mysqld** is just MySQL. Vitess does not replace it; it stores your data in real, unmodified MySQL
  servers. Everything you know about InnoDB, replication, and the binlog is still true underneath.
- **vttablet** is a sidecar process that sits next to each mysqld, one per MySQL server. It is the
  only thing that talks to that mysqld directly. It manages the connection pool, enforces query
  limits, handles backups and the replication wiring, and answers the gateway's requests. A mysqld and
  its vttablet together are a **tablet**.
- **vtgate** is the proxy the application connects to. It speaks the MySQL wire protocol, so your
  driver cannot tell it apart from a real MySQL, but it stores no data. Its whole job is to take a
  query, decide which shard or shards it touches, forward it to the right tablets, and combine the
  answers. It is stateless and you run many of them.
- The **topology service** -- etcd, ZooKeeper, or Consul -- is the cluster's source of truth. It
  holds the metadata: which keyspaces exist, how they are sharded, which tablet is the primary for
  each shard, and the VSchema that says how tables map to shards. vtgate reads this to route; the
  tablets read it to know their role.
- **vtctld** is the admin server. It is how an operator changes the topology -- creates keyspaces,
  initiates resharding, reparents a shard to a new primary. It is off the request path entirely; a
  query never touches it.

```mermaid
flowchart TB
  app["Application<br/>(plain MySQL driver)"] --> vtgate["vtgate<br/>(stateless proxy, MySQL protocol)"]
  vtgate --> t0
  vtgate --> t1
  topo[("Topology service<br/>etcd / ZooKeeper<br/>keyspaces, shards, VSchema")]
  vtgate -.reads routing.-> topo
  vtctld["vtctld<br/>(admin, off the request path)"] -.writes topology.-> topo
  subgraph shard0["shard -80"]
    t0["vttablet"] --> m0[("mysqld")]
  end
  subgraph shard1["shard 80-"]
    t1["vttablet"] --> m1[("mysqld")]
  end
  t0 -.reads role.-> topo
  t1 -.reads role.-> topo
```

The important line in that diagram is the dotted one from vtgate to the topology service. The
application never names a shard, and vtgate never guesses one; it looks the answer up in the topology.
That indirection is the whole point of the earlier routing-tier lesson made real: vtgate *is* a
routing tier, and the topology service is the coordination store it watches.

## Keyspace, shard, tablet

Three words get used constantly and they are easy to blur, so pin them down.

A **keyspace** is a logical database. It is what your application thinks it is connected to -- it has
tables, it has a name like `commerce`, and you write `SELECT ... FROM commerce.customer` against it. A
keyspace is sharded or unsharded; that is a property of the keyspace, invisible to the query.

A **shard** is a horizontal slice of a keyspace. A sharded keyspace is divided into shards by a range
of **keyspace IDs** -- more on that in the next lesson -- and each shard owns a contiguous range. Two
shards are written `-80` and `80-`, which are the two halves of the ID space. The data in a shard is a
complete, independent MySQL database holding only the rows whose keyspace ID falls in that shard's
range.

A **tablet** is one MySQL server in a shard, plus its vttablet sidecar. A shard that cares about
availability has several tablets: one **primary** that takes writes, and one or more **replicas** that
take reads and stand ready to be promoted. The tablet is the unit of a running process; the shard is
the unit of data; the keyspace is the unit the application sees.

```mermaid
flowchart TB
  ks["keyspace: commerce<br/>(what the app sees)"]
  ks --> s0["shard -80<br/>(rows with keyspace id 00..7f)"]
  ks --> s1["shard 80-<br/>(rows with keyspace id 80..ff)"]
  s0 --> p0["tablet: PRIMARY<br/>(mysqld + vttablet)"]
  s0 --> r0["tablet: REPLICA"]
  s1 --> p1["tablet: PRIMARY"]
  s1 --> r1["tablet: REPLICA"]
```

## Stand one up

Running a real multi-process Vitess cluster by hand means an etcd, a vtctld, a vttablet and a mysqld
per shard, and a vtgate, all wired together. That is a lot of yak to shave to read a shard list. For
experiments Vitess ships `vttestserver`: a single container that starts an in-process topology, the
tablets and mysqlds for the shards you ask for, and a vtgate in front, all bundled. It is the same
code paths as production for everything we care about here, with the operational scaffolding collapsed
into one image.

Start a cluster with one keyspace, `commerce`, split into two shards. `NUM_SHARDS=2` gives you the two
halves `-80` and `80-`. `PORT=33574` sets the base port; vtgate's MySQL port is that plus three,
`33577`, which is the one the application uses.

```console runnable
$ docker run -d --name vttest \
    -e PORT=33574 \
    -e KEYSPACES=commerce \
    -e NUM_SHARDS=2 \
    -e MYSQL_BIND_HOST=0.0.0.0 \
    -e VSCHEMA_DDL_AUTHORIZED_USERS='%' \
    vitess/vttestserver:mysql80
WARNING: The requested image's platform (linux/amd64) does not match the detected host platform (linux/arm64/v8) and no specific platform was requested
1c6c824b7c942737b8b371a3dc07daea288c0af1860464d6c46578a191045d7f
```

Vitess has real work to do on startup -- initialise two mysqld data directories, bring up the tablets,
elect a primary per shard, start vtgate -- so it is not ready the instant the container exists. Do not
sleep and hope; **wait for readiness** by polling vtgate until it answers a trivial query, and give up
loudly if it never does.

```console runnable
$ wait-for "docker exec vttest mysql -h127.0.0.1 -P33577 -e 'SHOW keyspaces'" --timeout 180
```

From here on, `docker exec vttest mysql -h127.0.0.1 -P33577` is the application's view: a MySQL client
talking to vtgate. Nothing in that command line says anything about shards.

## Read the topology

The cluster will tell you its own shape. These are not ordinary MySQL statements -- a plain mysqld has
never heard of a keyspace -- they are Vitess extensions that vtgate answers by reading the topology
service. First, the keyspaces:

```console runnable
$ docker exec vttest mysql -h127.0.0.1 -P33577 -e 'SHOW keyspaces'
Database
commerce
```

Then the shards. Each one is printed as `keyspace/shard`, and you should see the keyspace split into
the two ID-range halves you asked for:

```console runnable
$ docker exec vttest mysql -h127.0.0.1 -P33577 -e 'SHOW vitess_shards'
Shards
commerce/-80
commerce/80-
```

Then the tablets -- the actual running MySQL-plus-sidecar processes. Each row names the cell, the
keyspace and shard it serves, and its type, which is where you see the `PRIMARY` that takes writes:

```console runnable
$ docker exec vttest mysql -h127.0.0.1 -P33577 -e 'SHOW vitess_tablets'
Cell	Keyspace	Shard	TabletType	State	Alias	Hostname	PrimaryTermStartTime
test	commerce	-80	PRIMARY	SERVING	test-0000000001		2026-11-14T11:24:25Z
test	commerce	-80	REPLICA	SERVING	test-0000000002
test	commerce	-80	RDONLY	SERVING	test-0000000003
test	commerce	80-	PRIMARY	SERVING	test-0000000004		2026-11-14T11:24:25Z
test	commerce	80-	REPLICA	SERVING	test-0000000005
test	commerce	80-	RDONLY	SERVING	test-0000000006
```

Sit with what just happened. You ran three queries against something that looks exactly like a MySQL
server, and it answered with the structure of a distributed cluster -- a logical database split into
two physical slices, each slice a real MySQL with a managing sidecar. The application connects to one
address and sees one database; the topology underneath has five or six cooperating processes. That gap
between what the application sees and what is actually running is the thing Vitess sells.

## Where the truth lives

The one idea to carry out of this lesson is that the sharding metadata is not in your application and
not in the MySQL servers. It is in the topology service, and vtgate reads it on the request path to
decide where each query goes. That is why you can run many stateless vtgates behind a load balancer:
they all read the same topology, so they all route identically, and losing one costs you nothing. It
is also why resharding -- which the rest of this part is about -- is a change to that metadata plus a
data move, coordinated by vtctld, rather than a change your application has to be redeployed to
understand.

```console runnable
$ docker rm -f vttest
vttest
```

The next lesson takes this cluster and actually shards a table across the two shards, by giving a
column a **vindex** -- the function that turns a row's sharding key into the keyspace ID that decides
which shard owns it -- and then watching rows land on one shard or the other.

```task
id: vt-read-the-topology
title: "Read a cluster's shape out of the topology"
goal: |
  The setup has started a Vitess cluster in a container named `vttest` with one keyspace, `commerce`,
  split into two shards, and has waited until vtgate answers. Connect to vtgate with
  `docker exec vttest mysql -h127.0.0.1 -P33577` and read the topology into three files, all in
  `/home/learner/lab/vitess/topology`.

  1. `keyspaces.txt`: the keyspace names, one per line, with no column header and no borders.
  2. `shards.txt`: the shards as `keyspace/shard`, one per line, sorted.
  3. `tablets.txt`: one line, the number of tablets the cluster is running.

  Use the `-N` flag (skip the column-name row) and `-B` (plain, tab-separated, no box drawing) so the
  files hold values and nothing else.
folder: /home/learner/lab/vitess/topology
setup: |
  mkdir -p /home/learner/lab/vitess/topology
  rm -f /home/learner/lab/vitess/topology/*.txt
  docker rm -f vttest >/dev/null 2>&1
  docker run -d --name vttest \
    -e PORT=33574 -e KEYSPACES=commerce -e NUM_SHARDS=2 \
    -e MYSQL_BIND_HOST=0.0.0.0 -e VSCHEMA_DDL_AUTHORIZED_USERS='%' \
    vitess/vttestserver:mysql80 >/dev/null
  wait-for "docker exec vttest mysql -h127.0.0.1 -P33577 -e 'SHOW keyspaces'" --timeout 180
hints:
  - "`SHOW keyspaces`, `SHOW vitess_shards` and `SHOW vitess_tablets` are vtgate extensions answered from the topology, not plain MySQL."
  - "`mysql -N -B` drops the header line and the ASCII box, leaving bare values; redirect the output into each file."
  - "Sort the shard list with `sort` so the two halves come out in a stable order; count the tablet lines with `wc -l`."
checks:
  - name: "the one keyspace is named"
    run: cd /home/learner/lab/vitess/topology && test -s keyspaces.txt && cat keyspaces.txt
    expect: commerce
  - name: "the keyspace is split into the two ID-range halves"
    run: cd /home/learner/lab/vitess/topology && test -s shards.txt && cat shards.txt
    expect: |
      commerce/-80
      commerce/80-
  - name: "the cluster is running tablets"
    run: cd /home/learner/lab/vitess/topology && test -s tablets.txt && test "$(cat tablets.txt)" -ge 2 && echo CONFIRMED
    expect: CONFIRMED
solution: |
  cd /home/learner/lab/vitess/topology
  docker exec vttest mysql -N -B -h127.0.0.1 -P33577 -e 'SHOW keyspaces' > keyspaces.txt
  docker exec vttest mysql -N -B -h127.0.0.1 -P33577 -e 'SHOW vitess_shards' | sort > shards.txt
  docker exec vttest mysql -N -B -h127.0.0.1 -P33577 -e 'SHOW vitess_tablets' | wc -l | tr -d ' ' > tablets.txt
```

```quiz
id: vt-what-is-vtgate
question: "Your application connects to a Vitess cluster with an ordinary MySQL driver and runs ordinary SQL. What is it actually connected to, and what does that component store?"
options:
  - text: "vtgate, a stateless proxy that speaks the MySQL protocol, stores no data, and routes each query to the shards that own the rows by reading the topology service"
    correct: true
  - text: "The primary mysqld of shard -80, which forwards any query for other shards to its peers"
    correct: false
  - text: "vtctld, the admin server, which holds the sharding metadata and answers queries from it"
    correct: false
  - text: "The topology service directly, which stores both the metadata and the table rows"
    correct: false
explain: "vtgate is the only thing the application talks to on the request path. It presents the MySQL wire protocol so the driver cannot tell it from a real server, but it holds no data of its own -- it reads the routing metadata from the topology service and forwards each query to the right tablets, then combines the answers. Because it is stateless you run many of them behind a load balancer. The mysqld servers hold the data, vtctld is the off-path admin tool, and the topology service holds metadata, not rows."
```

```quiz
id: vt-keyspace-shard-tablet
question: "What is the difference between a keyspace, a shard, and a tablet?"
options:
  - text: "A keyspace is the logical database the application sees; a shard is a horizontal slice of it owning a range of keyspace IDs; a tablet is one mysqld plus its vttablet sidecar, and a shard has several"
    correct: true
  - text: "A keyspace is a single MySQL server, a shard is a table within it, and a tablet is a row"
    correct: false
  - text: "They are three names for the same thing at different layers of the stack"
    correct: false
  - text: "A tablet is the logical database, a shard is a replica of it, and a keyspace is the whole cluster"
    correct: false
explain: "The keyspace is the unit the application addresses -- it writes commerce.customer and never names a shard. The shard is the unit of data: a contiguous range of keyspace IDs, physically an independent MySQL database holding only its rows. The tablet is the unit of process: one MySQL server and the vttablet that manages it. A shard that cares about availability runs several tablets -- one primary for writes, replicas for reads and failover."
```

```quiz
id: vt-metadata-home
question: "Where does the authoritative sharding metadata live, and why does that let you run many vtgates?"
options:
  - text: "In the topology service (etcd/ZooKeeper/Consul); every vtgate reads the same metadata to route, so any vtgate routes identically and losing one costs nothing"
    correct: true
  - text: "Baked into each vtgate's image, so all vtgates agree because they were built from the same config"
    correct: false
  - text: "In the application's connection string, which every vtgate parses the same way"
    correct: false
  - text: "In the primary mysqld of each shard, which vtgate queries on every request"
    correct: false
explain: "The metadata -- keyspaces, shard ranges, which tablet is primary, the VSchema -- lives in the topology service, the cluster's single source of truth. vtgate reads it on the request path to decide routing, and because every vtgate reads the same source they all make the same decision, which is exactly why they can be stateless and horizontally scaled behind a load balancer. It is also why resharding is a change to that metadata coordinated by vtctld, not a redeploy of your application."
```
