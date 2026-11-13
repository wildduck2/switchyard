---
id: databases
title: Databases
summary: "A server has numbered databases, 16 by default. Switch with SELECT, count them in INFO keyspace, swap two at once with SWAPDB, and empty one or all with FLUSHDB and FLUSHALL, synchronously or in the background. Then see why most production systems use only database 0."
minutes: 25
objectives:
  - Switch databases with `SELECT`, and say that the choice belongs to one connection
  - Read every database's key count in `INFO keyspace`
  - Swap two databases atomically with `SWAPDB`, and say what that is good for
  - Empty databases with `FLUSHDB` and `FLUSHALL`, with `ASYNC` and `SYNC`
  - Explain why clusters support only database 0, and what to use instead
sources:
  - title: "SELECT"
    url: https://redis.io/docs/latest/commands/select/
  - title: "SWAPDB"
    url: https://redis.io/docs/latest/commands/swapdb/
  - title: "FLUSHALL"
    url: https://redis.io/docs/latest/commands/flushall/
  - title: "FLUSHDB"
    url: https://redis.io/docs/latest/commands/flushdb/
---

## Numbered databases

A Redis server holds several separate keyspaces, numbered from 0. The `databases` setting says how many, 16 by default. A connection starts in database 0, and `SELECT n` moves **that connection** to another:

```console runnable
$ printf 'SELECT 1\nSET where one\nSELECT 0\nGET where\n' | redis-cli
OK
OK
OK
(nil)

$ redis-cli -n 1 GET where
"one"

$ redis-cli SELECT 16
(error) ERR DB index is out of range
```

The four commands ran on one connection: the key went into database 1, and database 0 has no such key. `SELECT 16` fails because the databases are 0 to 15. Clients that keep a pool of connections must select the database on every one, which is why most client libraries take the database as a connection option.

## Counting them

```console runnable
$ redis-cli -n 7 SET x 1
OK

$ redis-cli INFO keyspace
# Keyspace
db0:keys=3207,expires=0,avg_ttl=0,subexpiry=0
db1:keys=1,expires=0,avg_ttl=0,subexpiry=0
db7:keys=1,expires=0,avg_ttl=0,subexpiry=0
```

Each database with keys gets a line. Empty databases are not listed.

## SWAPDB

`SWAPDB a b` swaps two databases' contents in one step. Every client connected to database 0 sees database 1's keys at once, with no window where neither is complete:

```console runnable
$ redis-cli -n 2 SET version new
OK

$ redis-cli -n 3 SET version old
OK

$ redis-cli SWAPDB 2 3
OK

$ redis-cli -n 2 GET version
"old"
```

That is a way to rebuild a data set offline and switch to it atomically: load the new data into database 1 while clients read database 0, then `SWAPDB 0 1`, then flush the old one.

## FLUSHDB and FLUSHALL

`FLUSHDB` deletes every key in the selected database, and `FLUSHALL` every key in every database. Both take `ASYNC`, which frees the memory in a background thread and returns at once, or `SYNC`, which frees it before answering:

```console runnable
$ redis-cli -n 7 FLUSHDB
OK

$ redis-cli -n 2 FLUSHDB ASYNC
OK

$ redis-cli INFO keyspace
# Keyspace
db0:keys=3207,expires=0,avg_ttl=0,subexpiry=0
db1:keys=1,expires=0,avg_ttl=0,subexpiry=0
db3:keys=1,expires=0,avg_ttl=0,subexpiry=0
```

Without either option the server uses `lazyfree-lazy-user-flush`, which is `no` by default, so a plain flush is synchronous and blocks for as long as freeing takes. On a large server, use `ASYNC`. And treat `FLUSHALL` with respect: there is no undo, and many teams disable it with an ACL or rename it.

## Why production uses database 0

Numbered databases share one server: one memory limit, one eviction policy, one thread. They are not isolation, and **Redis Cluster supports only database 0**. The docs recommend separate servers, or one database with key prefixes, for separate data sets. Use the extra databases for tests, for a staged data set before a `SWAPDB`, and for little else.

```mistakes
- **Assuming `SELECT` applies to every connection.** It changes only the connection that sent it. Set the database in the client's connection options.
- **Using databases for isolation between applications.** They share memory, policy and the CPU. Run separate servers.
- **Planning on databases in a cluster.** Cluster has only database 0.
- **Running a synchronous `FLUSHALL` on a big server.** It blocks while it frees memory. Use `ASYNC`.
```

## Practice

```quiz
id: db-select-scope
question: A web app uses a pool of ten connections and sends SELECT 2 on one of them. Which connections use database 2?
options:
  - All ten
  - text: Only the one that sent SELECT
    correct: true
  - None, until the pool restarts
  - Every client of the server
explain: The selected database is per connection.
```

```quiz
id: db-cluster
question: What does Redis Cluster support for numbered databases?
options:
  - All 16
  - text: Only database 0
    correct: true
  - One database per node
  - As many as there are slots
explain: Use key prefixes or separate clusters instead.
```

```task
id: db-swap-task
title: Switch to a new data set
goal: |
  Database 6 holds a freshly built set of prices, and database 5 the old set. Swap them atomically so that database 5 has the new prices, then empty database 6 in the background.
setup: |
  redis-cli -n 5 FLUSHDB >/dev/null
  redis-cli -n 6 FLUSHDB >/dev/null
  redis-cli -n 5 MSET price:a 10 price:b 20 >/dev/null
  redis-cli -n 6 MSET price:a 11 price:b 22 price:c 33 >/dev/null
hints:
  - '`SWAPDB 5 6`, then `redis-cli -n 6 FLUSHDB ASYNC`.'
checks:
  - name: database 5 has the new prices
    run: redis-cli -n 5 --raw MGET price:a price:b price:c
    expect: |
      11
      22
      33
  - name: database 6 is empty
    run: |
      i=0; while [ "$(redis-cli -n 6 --raw DBSIZE)" != 0 ] && [ $i -lt 50 ]; do i=$((i+1)); sleep 0.1; done
      redis-cli -n 6 --raw DBSIZE
    expect: "0"
solution: |
  redis-cli SWAPDB 5 6
  redis-cli -n 6 FLUSHDB ASYNC
```
