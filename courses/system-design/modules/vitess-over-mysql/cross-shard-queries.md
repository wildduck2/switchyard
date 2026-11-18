---
id: cross-shard-queries
title: "Cross-shard queries"
summary: "A sharded database is only transparent until a query needs rows from more than one shard. Then vtgate has to do work MySQL never had to: send the query to several shards, collect the pieces, and finish the computation itself. This lesson shows the two shapes a query can take -- a single-shard route when the sharding key is in the predicate, and a scatter-gather when it is not -- reads the plan vtgate builds for each with vexplain, and makes the cost of scatter concrete. You leave knowing why the sharding key decides whether a query is cheap."
minutes: 32
objectives:
  - "Distinguish a single-shard route from a scatter-gather, and tie each to whether the sharding key is in the predicate"
  - "Explain what vtgate does on a scatter: fan out to every shard, gather the partial results, and finish aggregation, sort and limit itself"
  - "Read the routing plan for a query with vexplain and name the operator vtgate chose"
  - "Explain why scatter cost grows with shard count and why cross-shard joins and aggregates are the expensive cases"
  - "State the design rule: shape the sharding key and the query so the common path is a single-shard route"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Sharding and Secondary Indexes, Request Routing (Chapter 7)"
    url: https://dataintensive.net/
resources:
  - title: "Vitess -- vexplain, reading the plan vtgate builds"
    url: https://vitess.io/docs/reference/compatibility/vexplain/
    kind: docs
  - title: "Vitess -- the query serving plan and scatter queries"
    url: https://vitess.io/docs/reference/query-serving/
    kind: docs
---

The whole promise of the last two lessons was transparency: the application speaks plain MySQL to
vtgate and never names a shard. That promise holds perfectly for a query that touches one shard. The
moment a query needs rows from more than one, vtgate has to do something a single MySQL server never
does -- run the query in several places at once and assemble the answer -- and the cost of that work is
the thing you spend the rest of your life as a Vitess operator managing.

## Two shapes of query

Every query vtgate sees falls into one of two shapes, and which one it is depends entirely on whether
the **sharding key** appears in the predicate with an equality.

A **single-shard route** happens when the query pins the sharding key: `WHERE customer_id = 42`. vtgate
hashes `42`, gets the keyspace ID, finds the one shard whose range holds it, and sends the query to
exactly that shard. One shard does the work; vtgate forwards the answer untouched. This is as cheap as
an unsharded query and scales perfectly, because adding shards never makes this query touch more than
one of them.

A **scatter-gather** happens when the query does not pin the sharding key: `WHERE email = 'a@x.io'`, or
`COUNT(*)`, or any query whose rows could be anywhere. vtgate cannot know which shard holds the answer,
so it sends the query to **every** shard, waits for all of them, and combines the partial results
itself. The combining is real query-engine work: a `COUNT(*)` becomes a count on each shard summed at
vtgate; an `ORDER BY ... LIMIT 10` becomes a sorted top-10 from each shard merged down to a global
top-10 at vtgate.

```mermaid
sequenceDiagram
  participant App as Application
  participant G as vtgate
  participant S0 as shard -80
  participant S1 as shard 80-
  Note over App,S1: single-shard route: WHERE customer_id = 42
  App->>G: SELECT ... WHERE customer_id = 42
  G->>S0: forward (42 hashes into -80)
  S0-->>G: rows
  G-->>App: rows (untouched)
  Note over App,S1: scatter-gather: SELECT COUNT(*)
  App->>G: SELECT COUNT(*)
  G->>S0: COUNT(*)
  G->>S1: COUNT(*)
  S0-->>G: partial count
  S1-->>G: partial count
  G-->>App: summed count
```

The sharding key is the hinge. A workload whose common queries all name the sharding key is a workload
where almost every query is a cheap single-shard route. A workload that mostly queries by some other
column scatters on nearly everything, and scatter is where sharding stops being free.

## Read the plan

You do not have to guess which shape a query takes. vtgate will show you the plan it builds, with
`vexplain`. Stand up a sharded, populated cluster first -- table `customer` sharded on `customer_id`,
with rows -- so there is something real to plan against.

```console runnable
$ docker run -d --name vttest \
    -e PORT=33574 -e KEYSPACES=commerce -e NUM_SHARDS=2 \
    -e MYSQL_BIND_HOST=0.0.0.0 -e VSCHEMA_DDL_AUTHORIZED_USERS='%' \
    vitess/vttestserver:mysql80
Unable to find image 'vitess/vttestserver:mysql80' locally
mysql80: Pulling from vitess/vttestserver
570430a448b1: Pull complete
c1ec50261501: Pull complete
74dfc3661ae8: Pull complete
ba6dbfd46da8: Pull complete
7fd1ebe418b5: Pull complete
45260b3b6f93: Pull complete
419488c798e1: Pull complete
b5630670cbed: Pull complete
Digest: sha256:3ed17770774c7501f9292cb3dec537749817a485c2207ab06a8b05d3f13108fa
Status: Downloaded newer image for vitess/vttestserver:mysql80
WARNING: The requested image's platform (linux/amd64) does not match the detected host platform (linux/arm64/v8) and no specific platform was requested
1f4189e49459603b595a9f41c7071c892da197637df7b9dfc9b0d0212b6b300c
$ wait-for "docker exec vttest mysql -h127.0.0.1 -P33577 -e 'SHOW keyspaces'" --timeout 180
$ docker exec vttest mysql -h127.0.0.1 -P33577 -e \
    "CREATE TABLE commerce.customer (customer_id BIGINT NOT NULL, email VARCHAR(128), PRIMARY KEY (customer_id))"
$ docker exec vttest mysql -h127.0.0.1 -P33577 -e "ALTER VSCHEMA CREATE VINDEX commerce.hash USING hash"
$ docker exec vttest mysql -h127.0.0.1 -P33577 -e "ALTER VSCHEMA ON commerce.customer ADD VINDEX hash (customer_id)"
$ docker exec vttest sh -c 'vals=; for i in $(seq 1 24); do vals="$vals($i,\"u$i@x.io\"),"; done; \
    mysql -h127.0.0.1 -P33577 -e "INSERT INTO commerce.customer (customer_id, email) VALUES ${vals%,}"'
```

`vexplain plan` shows the routing plan -- the operators vtgate will run and, for the route operator,
its **variant**. Ask for the plan of a query that pins the sharding key:

```console runnable
$ docker exec vttest mysql -h127.0.0.1 -P33577 -e \
    "VEXPLAIN PLAN SELECT * FROM commerce.customer WHERE customer_id = 7"
JSON
{\n\t"OperatorType": "Route",\n\t"Variant": "EqualUnique",\n\t"Keyspace": {\n\t\t"Name": "commerce",\n\t\t"Sharded": true\n\t},\n\t"FieldQuery": "select * from customer where 1 != 1",\n\t"Query": "select * from customer where customer_id = :customer_id /* INT64 */",\n\t"Values": [\n\t\t":customer_id"\n\t],\n\t"Vindex": "hash"\n}
```

The variant comes back as `EqualUnique`: vtgate knows this hits exactly one shard, because the
sharding key is pinned to a single value through a unique vindex. Now ask for the plan of a query that
does not name the sharding key at all:

```console runnable
$ docker exec vttest mysql -h127.0.0.1 -P33577 -e \
    "VEXPLAIN PLAN SELECT COUNT(*) FROM commerce.customer"
JSON
{\n\t"OperatorType": "Aggregate",\n\t"Variant": "Scalar",\n\t"Aggregates": "sum_count_star(0) AS COUNT(*)",\n\t"Inputs": [\n\t\t{\n\t\t\t"OperatorType": "Route",\n\t\t\t"Variant": "Scatter",\n\t\t\t"Keyspace": {\n\t\t\t\t"Name": "commerce",\n\t\t\t\t"Sharded": true\n\t\t\t},\n\t\t\t"FieldQuery": "select count(*) from customer where 1 != 1",\n\t\t\t"Query": "select count(*) from customer"\n\t\t}\n\t]\n}
```

The route variant is now `Scatter`, usually under an aggregation operator -- vtgate will send a count
to every shard and sum the results. A query filtered on a non-sharding column scatters the same way,
because the matching rows could sit on any shard:

```console runnable
$ docker exec vttest mysql -h127.0.0.1 -P33577 -e \
    "VEXPLAIN PLAN SELECT * FROM commerce.customer WHERE email = 'u7@x.io'"
JSON
{\n\t"OperatorType": "Route",\n\t"Variant": "Scatter",\n\t"Keyspace": {\n\t\t"Name": "commerce",\n\t\t"Sharded": true\n\t},\n\t"FieldQuery": "select * from customer where 1 != 1",\n\t"Query": "select * from customer where email = :email /* VARCHAR */"\n}
```

## See what each shard actually ran

`vexplain plan` shows intent; `vexplain queries` shows what was really sent, one row per query that
hit a shard. Run it on the scatter and you see the query dispatched to both shards:

```console runnable
$ docker exec vttest mysql -h127.0.0.1 -P33577 -e \
    "VEXPLAIN QUERIES SELECT COUNT(*) FROM commerce.customer"
#	keyspace	shard	query
0	commerce	-80	select count(*) from customer
1	commerce	80-	select count(*) from customer
```

Two rows, one per shard, each a `count(*)` against that shard's local `customer` table. vtgate took the
two partial counts and added them. Run the same on the single-shard query and only one shard appears,
because vtgate sent it nowhere else:

```console runnable
$ docker exec vttest mysql -h127.0.0.1 -P33577 -e \
    "VEXPLAIN QUERIES SELECT * FROM commerce.customer WHERE customer_id = 7"
#	keyspace	shard	query
0	commerce	80-	select * from customer where customer_id = 7
```

The result of the scatter is still correct -- the application sees one number -- but it cost two shard
round-trips and a sum at vtgate, where the single-shard query cost one round-trip and nothing else.
Both return the right answer; they do not cost the same.

## Why scatter is the expensive shape

With two shards a scatter touches two MySQLs. With two hundred shards it touches two hundred, and the
query is only as fast as the slowest of them -- a scatter waits for its last straggler, so the tail
latency of the whole fleet becomes the latency of the query. Worse, every scatter consumes a
connection and a query slot on *every* shard, so a stream of scatter queries multiplies load across the
entire cluster instead of spreading it. Sharding is supposed to divide load; scatter undivides it.

Two cases are especially sharp. A **cross-shard join** -- joining two sharded tables on something other
than their shared sharding key -- forces vtgate to pull rows from shards and join them itself, which can
mean dragging large intermediate results across the network. A **cross-shard aggregate with grouping**
makes each shard compute partial groups that vtgate must merge. Vitess does all of this correctly, and
it is genuinely useful that it can, but every one of these is a signal that the data was sharded on a
key the query does not use.

```mermaid
flowchart TB
  q["query"] --> k{"sharding key<br/>pinned to one value?"}
  k -->|yes| one["single-shard route<br/>1 shard, scales with shard count"]
  k -->|no| scat["scatter-gather<br/>every shard, waits for the slowest,<br/>load on the whole cluster"]
  scat --> agg["vtgate finishes:<br/>sum / merge-sort / limit / join"]
```

## The rule

The design rule falls straight out of this. **Shape the sharding key and your queries so the common
path is a single-shard route.** Shard on the column your hot queries filter by, so those queries pin
the key and route to one shard. Accept scatter for the rare analytical query, and reach for a global
secondary index -- the earlier lesson's tool -- when a second access pattern is common enough that
scattering it is too expensive. The query engine will make any query work; your job is to arrange the
world so the queries that run a million times a day are the cheap shape, and only the ones that run
occasionally pay for scatter.

```console runnable
$ docker rm -f vttest
vttest
```

```task
id: vt-route-vs-scatter
title: "Tell a route from a scatter, with the plan"
goal: |
  The setup has started a Vitess cluster `vttest` with a `commerce.customer` table sharded on
  `customer_id` (hash vindex) and 24 rows loaded. Connect with
  `docker exec vttest mysql -h127.0.0.1 -P33577` and work in `/home/learner/lab/vitess/query`.

  1. Get the routing plan for `SELECT * FROM commerce.customer WHERE customer_id = 7` and write it to
     `route.txt`. This query pins the sharding key.
  2. Get the routing plan for `SELECT COUNT(*) FROM commerce.customer` and write it to `scatter.txt`.
     This query names no sharding key.
  3. Run the count query for real and write the single number it returns to `count.txt`.

  Use `VEXPLAIN PLAN <query>` for the two plans and `mysql -N -B` so the files hold the plan text and
  the bare number.
folder: /home/learner/lab/vitess/query
setup: |
  mkdir -p /home/learner/lab/vitess/query
  rm -f /home/learner/lab/vitess/query/*.txt
  docker rm -f vttest >/dev/null 2>&1
  docker run -d --name vttest \
    -e PORT=33574 -e KEYSPACES=commerce -e NUM_SHARDS=2 \
    -e MYSQL_BIND_HOST=0.0.0.0 -e VSCHEMA_DDL_AUTHORIZED_USERS='%' \
    vitess/vttestserver:mysql80 >/dev/null
  wait-for "docker exec vttest mysql -h127.0.0.1 -P33577 -e 'SHOW keyspaces'" --timeout 180
  docker exec vttest mysql -h127.0.0.1 -P33577 -e \
    "CREATE TABLE commerce.customer (customer_id BIGINT NOT NULL, email VARCHAR(128), PRIMARY KEY (customer_id))"
  docker exec vttest mysql -h127.0.0.1 -P33577 -e "ALTER VSCHEMA CREATE VINDEX commerce.hash USING hash"
  docker exec vttest mysql -h127.0.0.1 -P33577 -e "ALTER VSCHEMA ON commerce.customer ADD VINDEX hash (customer_id)"
  docker exec vttest sh -c 'vals=; for i in $(seq 1 24); do vals="$vals($i,\"u$i@x.io\"),"; done; \
    mysql -h127.0.0.1 -P33577 -e "INSERT INTO commerce.customer (customer_id, email) VALUES ${vals%,}"'
hints:
  - "`VEXPLAIN PLAN <query>` returns the plan vtgate builds; redirect it into the file with `mysql -N -B`."
  - "A query that pins the sharding key to one value plans as a unique-equal route; a query with no sharding key plans as a scatter."
  - "`SELECT COUNT(*) FROM commerce.customer` through vtgate gathers across shards and returns one number."
checks:
  - name: "the pinned-key query plans as a single-shard (unique equal) route"
    run: cd /home/learner/lab/vitess/query && test -s route.txt && grep -qi EqualUnique route.txt && echo CONFIRMED
    expect: CONFIRMED
  - name: "the count query plans as a scatter"
    run: cd /home/learner/lab/vitess/query && test -s scatter.txt && grep -qi Scatter scatter.txt && echo CONFIRMED
    expect: CONFIRMED
  - name: "the scatter still returns the right total"
    run: cd /home/learner/lab/vitess/query && test "$(cat count.txt)" = "24" && echo CONFIRMED
    expect: CONFIRMED
solution: |
  cd /home/learner/lab/vitess/query
  docker exec vttest mysql -N -B -h127.0.0.1 -P33577 -e \
    "VEXPLAIN PLAN SELECT * FROM commerce.customer WHERE customer_id = 7" > route.txt
  docker exec vttest mysql -N -B -h127.0.0.1 -P33577 -e \
    "VEXPLAIN PLAN SELECT COUNT(*) FROM commerce.customer" > scatter.txt
  docker exec vttest mysql -N -B -h127.0.0.1 -P33577 -e \
    "SELECT COUNT(*) FROM commerce.customer" > count.txt
```

```quiz
id: vt-route-or-scatter
question: "What decides whether a query is a cheap single-shard route or an expensive scatter-gather?"
options:
  - text: "Whether the sharding key is pinned to a value in the predicate: if it is, vtgate routes to the one shard whose range holds that key; if not, it must send the query to every shard"
    correct: true
  - text: "Whether the query is a SELECT or a write, since writes always scatter"
    correct: false
  - text: "Whether the table is large enough to span more than one shard on disk"
    correct: false
  - text: "Whether the application connects to vtgate or directly to a tablet"
    correct: false
explain: "The sharding key in the predicate is the hinge. WHERE customer_id = 42 lets vtgate hash the value, find the single shard whose keyspace-ID range holds it, and route there -- one shard, scales perfectly. A query with no sharding key (COUNT(*), a filter on email) could match rows on any shard, so vtgate has no choice but to scatter to all of them and gather. Which shape your common queries take is decided by whether they name the key you sharded on."
```

```quiz
id: vt-what-vtgate-does
question: "On a scatter query like `SELECT COUNT(*) FROM customer`, what does vtgate actually do?"
options:
  - text: "Sends a count to every shard, waits for all of them, and sums the partial counts itself -- finishing aggregation, sorting and limiting at the gateway"
    correct: true
  - text: "Picks one shard at random and trusts its count, since all shards hold roughly equal data"
    correct: false
  - text: "Asks the topology service for a cached total it keeps up to date"
    correct: false
  - text: "Forwards the query to the primary of shard -80, which coordinates with the other shards"
    correct: false
explain: "vtgate is a real query engine for the cross-shard part. It fans the query out to every shard, each shard computes its local piece (a partial count here), and vtgate combines the pieces -- summing counts, merging sorted streams for ORDER BY ... LIMIT, joining rows for a cross-shard join. The application sees one correct answer, but it cost a round-trip to every shard plus the gateway's own work, which is why scatter is the expensive shape."
```

```quiz
id: vt-scatter-cost
question: "Why does scatter get more expensive as you add shards, and what is the design response?"
options:
  - text: "A scatter touches every shard and waits for the slowest, so more shards means more fan-out, more tail-latency exposure, and load on the whole cluster; the response is to shard on the key the hot queries filter by so they route to one shard"
    correct: true
  - text: "Each new shard halves the data, so scatter queries get faster, and the response is to add shards freely"
    correct: false
  - text: "Scatter cost is fixed regardless of shard count; the response is to add vtgates"
    correct: false
  - text: "More shards reduce scatter cost because the topology service caches more; the response is to grow the topology service"
    correct: false
explain: "Scatter fans out to all shards, so its fan-out and its exposure to the slowest shard both grow with the shard count, and because it consumes a slot on every shard it multiplies load across the cluster rather than dividing it. Sharding is meant to divide load, and scatter undivides it. The response is to choose the sharding key so the million-times-a-day queries pin it and route to a single shard, accept scatter for rare analytical queries, and add a global secondary index when a second access pattern is hot enough to be worth it."
```
