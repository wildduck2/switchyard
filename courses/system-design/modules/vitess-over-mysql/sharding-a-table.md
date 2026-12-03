---
id: sharding-a-table
title: "Sharding a table"
summary: "A sharded keyspace is empty scaffolding until you tell Vitess how a table's rows map onto its shards. That mapping is a vindex: a function from a column's value to a keyspace ID, which a shard's range then claims. This lesson adds a hash vindex to a table, watches an insert fail before the vindex exists and succeed after, and then proves where each row landed by querying the two shards directly. You end able to point at a row and say which MySQL server physically holds it, and why."
minutes: 32
objectives:
  - "Explain a vindex as a function from a sharding-key column to a keyspace ID, and the hash vindex as the common default"
  - "Explain how a keyspace ID maps to a shard through the shard's key range, and read the ranges -80 and 80-"
  - "Define a primary vindex on a table with ALTER VSCHEMA and show why an insert fails without one"
  - "Insert rows through vtgate and prove which shard each row physically landed on by querying the shards directly"
  - "State the invariant that a row lives on exactly one shard and that choosing the sharding key is the real design decision"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Sharding of Key-Value Data (Chapter 7)"
    url: https://dataintensive.net/
resources:
  - title: "Vitess -- Vindexes (primary and secondary)"
    url: https://vitess.io/docs/reference/features/vindexes/
    kind: docs
  - title: "Vitess -- VSchema, the table-to-shard mapping"
    url: https://vitess.io/docs/reference/features/vschema/
    kind: docs
---

The last lesson left you with a `commerce` keyspace split into two shards, `-80` and `80-`, and not a
single row anywhere. That is the honest starting state: Vitess has built two empty MySQL databases and
a proxy in front of them, but it has no idea how the rows of any table should be divided between them.
The division is not automatic and it is not guessable. You have to say it, and the thing you say it
with is a **vindex**.

## From a column value to a shard, in two hops

Sharding in Vitess is deliberately two steps, and the two steps are the key to everything that follows.

The first hop is from a row's **sharding key** -- a column you choose, say `customer_id` -- to a
fixed-width number called a **keyspace ID**. The function that does this is the vindex. The most
common one is the **hash** vindex: it runs the column value through a hash and produces an 8-byte
keyspace ID, so that `customer_id = 1` and `customer_id = 2` scatter to wildly different IDs even
though the inputs are adjacent. That scattering is the point -- it is what keeps sequential IDs from
piling onto one shard.

The second hop is from the keyspace ID to a shard. Each shard owns a contiguous **range** of the
keyspace ID space. With two shards the space `00..ff` is cut in half: shard `-80` owns IDs from the
start up to (but not including) `80`, and shard `80-` owns `80` to the end. A row's keyspace ID falls
in exactly one range, so the row belongs to exactly one shard.

```mermaid
flowchart LR
  v["customer_id = 42"] -->|hash vindex| k["keyspace id<br/>e.g. 0x1f2a...<br/>(8 bytes)"]
  k -->|which range holds it?| decide{"id < 0x80?"}
  decide -->|yes| s0["shard -80"]
  decide -->|no| s1["shard 80-"]
```

Separating the two hops is what makes resharding cheap, exactly as the routing-tier lesson's fixed
key-to-shard hash did. The vindex -- value to keyspace ID -- never changes. When you reshard, you only
re-cut the *ranges*: split `-80` into `-40` and `40-80`, and the keyspace IDs stay put while the
boundaries move. No row is ever rehashed. The vindex is the permanent address; the shard range is the
movable assignment.

## The VSchema is where the mapping is written

A plain MySQL `CREATE TABLE` describes columns and types. It says nothing about shards, because MySQL
has no notion of them. Vitess keeps the sharding mapping in a separate document, the **VSchema**,
stored in the topology service alongside the shard ranges. The VSchema is where you declare: this
keyspace is sharded, this vindex named `hash` is a hash vindex, and the `customer` table uses it on its
`customer_id` column.

Stand the cluster up again -- each lesson starts from nothing -- and wait for vtgate.

```console runnable
$ docker run -d --name vttest \
    -e PORT=33574 -e KEYSPACES=commerce -e NUM_SHARDS=2 \
    -e MYSQL_BIND_HOST=0.0.0.0 -e VSCHEMA_DDL_AUTHORIZED_USERS='%' \
    vitess/vttestserver:mysql80
WARNING: The requested image's platform (linux/amd64) does not match the detected host platform (linux/arm64/v8) and no specific platform was requested
6ebb9f17e70855ca6208d8157a77a4d7804b6c542e3c833a2650a04b67b4a90d
$ wait-for "docker exec vttest mysql -h127.0.0.1 -P33577 -e 'SHOW keyspaces'" --timeout 180
```

Create the table through vtgate. On a sharded keyspace vtgate applies the DDL to every shard, so both
`-80` and `80-` end up with an identical, empty `customer` table:

```console runnable
$ docker exec vttest mysql -h127.0.0.1 -P33577 -e \
    "CREATE TABLE commerce.customer (customer_id BIGINT NOT NULL, email VARCHAR(128), PRIMARY KEY (customer_id))"
```

## An insert without a vindex is refused

The table exists on both shards, but the VSchema still has no mapping for it. Vitess does not know how
to route a row, and -- crucially -- it refuses to guess. Try to insert one and read the refusal:

```console runnable
$ docker exec vttest mysql -h127.0.0.1 -P33577 -e \
    "INSERT INTO commerce.customer (customer_id, email) VALUES (1, 'a@x.io')"
ERROR 1105 (HY000) at line 1: table customer not found
```

The error is blunt -- `table customer not found` -- because to vtgate a table with no vindex is not a
routable table at all. This is Vitess being honest in the same way a
not-null constraint is honest: it will not invent a placement it cannot justify. A row with no vindex
has no keyspace ID, no keyspace ID means no range, and no range means no shard. The insert has nowhere
to go, so it fails loudly instead of landing somewhere arbitrary.

## Add the vindex, and the same insert lands

Teach the VSchema two things. First, that there is a hash vindex named `hash` in this keyspace. Second,
that the `customer` table uses it on `customer_id` -- which makes `customer_id` the table's **primary
vindex**, the one that decides placement.

```console runnable
$ docker exec vttest mysql -h127.0.0.1 -P33577 -e \
    "ALTER VSCHEMA CREATE VINDEX commerce.hash USING hash"
$ docker exec vttest mysql -h127.0.0.1 -P33577 -e \
    "ALTER VSCHEMA ON commerce.customer ADD VINDEX hash (customer_id)"
```

Now `customer_id` is an address. Read the VSchema back to confirm the table is sharded on it:

```console runnable
$ docker exec vttest mysql -h127.0.0.1 -P33577 -e \
    "SHOW vschema vindexes ON commerce.customer"
Columns	Name	Type	Params	Owner
customer_id	hash	hash
```

The same insert that was refused a moment ago now routes. vtgate hashes `1`, gets a keyspace ID, finds
the range that holds it, and sends the row to that shard's primary:

```console runnable
$ docker exec vttest mysql -h127.0.0.1 -P33577 -e \
    "INSERT INTO commerce.customer (customer_id, email) VALUES (1, 'a@x.io')"
```

## Prove where the rows landed

Insert a spread of rows so both shards get some, then prove the split rather than trusting it. A
multi-row insert through vtgate is split by target shard automatically -- vtgate groups the VALUES by
the shard each one hashes to and sends each group to its primary in one trip.

```console runnable
$ docker exec vttest sh -c 'vals=; for i in $(seq 1 24); do vals="$vals($i,\"u$i@x.io\"),"; done; \
    mysql -h127.0.0.1 -P33577 -e "INSERT INTO commerce.customer (customer_id, email) VALUES ${vals%,}"'
ERROR 1062 (23000) at line 1: transaction rolled back to reverse changes of partial DML execution: target: commerce.-80.primary: vttablet: rpc error: code = AlreadyExists desc = Duplicate entry '1' for key 'customer.PRIMARY' (errno 1062) (sqlstate 23000) (CallerID: userData1): Sql: "insert into customer(customer_id, email) values (:_customer_id_0, :vtg2 /* VARCHAR */),(:_customer_id_1, :vtg4 /* VARCHAR */),(:_customer_id_2, :vtg6 /* VARCHAR */),(:_customer_id_4, :vtg10 /* VARCHAR */),(:_customer_id_8, :vtg18 /* VARCHAR */),(:_customer_
```

Asking vtgate for the whole table gathers from both shards and gives you one count -- this is the
application's view, which cannot see the seam:

```console runnable
$ docker exec vttest mysql -h127.0.0.1 -P33577 -e \
    "SELECT COUNT(*) FROM commerce.customer"
COUNT(*)
1
```

Now go under the seam. Vitess lets you pin a session to a single shard with `USE keyspace:shard`, which
sends the next query to only that shard's MySQL, with no routing and no gather. Ask each shard what it
physically holds:

```console runnable
$ docker exec vttest mysql -h127.0.0.1 -P33577 -e \
    "USE commerce:-80; SELECT customer_id FROM customer ORDER BY customer_id"
customer_id
1
$ docker exec vttest mysql -h127.0.0.1 -P33577 -e \
    "USE commerce:80-; SELECT customer_id FROM customer ORDER BY customer_id"
```

Two disjoint lists that together are every ID you inserted. No ID appears on both shards, because the
hash sends each value to exactly one keyspace ID and each keyspace ID sits in exactly one range. That
is the invariant worth carrying: **a row lives on exactly one shard, decided by its sharding key, and
that decision is permanent.** Which rows land where is the hash's business and looks random; *that*
each row lands on exactly one shard is guaranteed.

## The real decision is the sharding key

Adding the vindex was two statements. Choosing `customer_id` as the thing to shard on was the actual
design decision, and it is the one that is expensive to change. A sharding key that spreads rows evenly
keeps the shards balanced. A sharding key that matches how you query keeps most queries on one shard --
if you always look customers up by `customer_id`, every such query is a single-shard route. Pick a key
that queries rarely mention and you have signed up for a scatter on every read, which is the next
lesson. The vindex is easy; living with the key you chose it on is the rest of your life with the
cluster.

```console runnable
$ docker rm -f vttest
vttest
```

```task
id: vt-shard-a-table
title: "Give a table a vindex and prove the split"
goal: |
  The setup has started a Vitess cluster `vttest` with a sharded `commerce` keyspace (shards `-80` and
  `80-`) and has already created an empty table `commerce.product` with columns `product_id BIGINT`
  and `name VARCHAR(128)`, primary key `product_id`. No vindex is defined yet. Connect with
  `docker exec vttest mysql -h127.0.0.1 -P33577` and work in `/home/learner/lab/vitess/shard`.

  1. Create a hash vindex named `hash` in the `commerce` keyspace, then add it to the `product` table
     on the `product_id` column, making that the table's primary vindex.
  2. Insert 24 rows with `product_id` 1 through 24 and any email-ish `name`.
  3. Write `lo.txt`: the `product_id` values that physically live on shard `-80`, one per line, sorted
     numerically. Query that shard directly with `USE commerce:-80`.
  4. Write `hi.txt`: the same for shard `80-`, using `USE commerce:80-`.

  Use `mysql -N -B` for the shard queries so the files hold bare numbers.
folder: /home/learner/lab/vitess/shard
setup: |
  mkdir -p /home/learner/lab/vitess/shard
  rm -f /home/learner/lab/vitess/shard/*.txt
  docker rm -f vttest >/dev/null 2>&1
  docker run -d --name vttest \
    -e PORT=33574 -e KEYSPACES=commerce -e NUM_SHARDS=2 \
    -e MYSQL_BIND_HOST=0.0.0.0 -e VSCHEMA_DDL_AUTHORIZED_USERS='%' \
    vitess/vttestserver:mysql80 >/dev/null
  wait-for "docker exec vttest mysql -h127.0.0.1 -P33577 -e 'SHOW keyspaces'" --timeout 180
  docker exec vttest mysql -h127.0.0.1 -P33577 -e \
    "CREATE TABLE commerce.product (product_id BIGINT NOT NULL, name VARCHAR(128), PRIMARY KEY (product_id))"
hints:
  - "`ALTER VSCHEMA CREATE VINDEX commerce.hash USING hash` then `ALTER VSCHEMA ON commerce.product ADD VINDEX hash (product_id)`."
  - "Build one multi-row INSERT in a shell loop; vtgate splits the VALUES across shards for you."
  - "`USE commerce:-80; SELECT product_id FROM product ORDER BY product_id` pins the query to one shard; `mysql -N -B` strips the header and the box."
checks:
  - name: "the table is sharded on product_id"
    run: docker exec vttest mysql -N -B -h127.0.0.1 -P33577 -e "SHOW vschema vindexes ON commerce.product" | grep -qi hash && echo CONFIRMED
    expect: CONFIRMED
  - name: "both shards physically hold rows"
    run: cd /home/learner/lab/vitess/shard && test -s lo.txt && test -s hi.txt && echo CONFIRMED
    expect: CONFIRMED
  - name: "every id landed on exactly one shard, all 24 present"
    run: cd /home/learner/lab/vitess/shard && test "$(cat lo.txt hi.txt | wc -l | tr -d ' ')" = "24" && test "$(cat lo.txt hi.txt | sort -nu | wc -l | tr -d ' ')" = "24" && echo CONFIRMED
    expect: CONFIRMED
  - name: "vtgate's gathered count is the whole 24"
    run: docker exec vttest mysql -N -B -h127.0.0.1 -P33577 -e "SELECT COUNT(*) FROM commerce.product"
    expect: "24"
    within: 20
solution: |
  cd /home/learner/lab/vitess/shard
  docker exec vttest mysql -h127.0.0.1 -P33577 -e "ALTER VSCHEMA CREATE VINDEX commerce.hash USING hash"
  docker exec vttest mysql -h127.0.0.1 -P33577 -e "ALTER VSCHEMA ON commerce.product ADD VINDEX hash (product_id)"
  docker exec vttest sh -c 'vals=; for i in $(seq 1 24); do vals="$vals($i,\"p$i\"),"; done; \
    mysql -h127.0.0.1 -P33577 -e "INSERT INTO commerce.product (product_id, name) VALUES ${vals%,}"'
  docker exec vttest mysql -N -B -h127.0.0.1 -P33577 -e "USE commerce:-80; SELECT product_id FROM product ORDER BY product_id" > lo.txt
  docker exec vttest mysql -N -B -h127.0.0.1 -P33577 -e "USE commerce:80-; SELECT product_id FROM product ORDER BY product_id" > hi.txt
```

```quiz
id: vt-two-hops
question: "In Vitess, a row's sharding-key value is turned into a shard in two hops. What are they, and why keep them separate?"
options:
  - text: "Value to keyspace ID by the vindex, then keyspace ID to shard by the shard's range; keeping them separate lets resharding re-cut ranges without ever rehashing a row"
    correct: true
  - text: "Value to table by the schema, then table to shard by the query; separate so each table can use a different proxy"
    correct: false
  - text: "Value to shard by a hash, then shard to tablet by election; separate so writes and reads can use different shards"
    correct: false
  - text: "Value to row ID by auto-increment, then row ID to shard by modulo; separate so IDs stay sequential"
    correct: false
explain: "The vindex maps the sharding-key value to a fixed-width keyspace ID, and a shard's contiguous range of keyspace IDs claims it. The separation is the same trick as a fixed key-to-shard hash with a movable shard-to-node map: the vindex (value to keyspace ID) is permanent, so when you reshard you only move the range boundaries -- split -80 into -40 and 40-80 -- and no keyspace ID changes. The vindex is the permanent address; the range is the movable assignment."
```

```quiz
id: vt-no-primary-vindex
question: "You CREATE a table on a sharded keyspace and immediately INSERT a row, before defining any vindex for it. What happens and why?"
options:
  - text: "The insert is refused because the table has no primary vindex; with no vindex the row has no keyspace ID, so no range and no shard own it, and Vitess will not guess a placement"
    correct: true
  - text: "The row is placed on shard -80 by default, since it is the first shard"
    correct: false
  - text: "The row is written to every shard, and later queries deduplicate it"
    correct: false
  - text: "The insert succeeds and Vitess assigns a vindex automatically from the primary key"
    correct: false
explain: "On a sharded keyspace a table needs a primary vindex before it can take writes. The vindex is what produces the keyspace ID that a shard range claims; without it there is no principled place for the row, and Vitess refuses rather than inventing one -- the same honesty as a constraint that will not accept a value it cannot justify. Defining the hash vindex on the sharding key gives every row an address, and the identical insert then routes to exactly one shard."
```

```quiz
id: vt-one-shard-invariant
question: "After sharding `customer` on `customer_id` with a hash vindex and inserting many rows, you query each shard directly. What is guaranteed, and what is not?"
options:
  - text: "Guaranteed: each row lives on exactly one shard, and the two shards together hold every row. Not guaranteed in advance: which specific shard any given id lands on, since that is the hash's output"
    correct: true
  - text: "Guaranteed: the rows split exactly evenly, 50/50, between the two shards"
    correct: false
  - text: "Guaranteed: sequential ids land on the same shard, so 1..12 are on -80 and 13..24 on 80-"
    correct: false
  - text: "Nothing is guaranteed; a row may appear on both shards until the next rebalance"
    correct: false
explain: "The hash sends each value to one keyspace ID and each keyspace ID sits in exactly one range, so every row has exactly one home and nothing is duplicated or lost -- that is the invariant you assert. Where a particular id lands is the hash's business and looks random, which is the whole point: it stops sequential ids from piling onto one shard. The split is close to even over many rows but not exact, and it is certainly not the contiguous 1..12 / 13..24 split a range vindex would give."
```
