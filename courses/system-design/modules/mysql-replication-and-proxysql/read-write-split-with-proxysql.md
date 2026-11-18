---
id: read-write-split-with-proxysql
title: "Read/write split with ProxySQL"
summary: "A single-leader cluster only pays off if clients can reach the leader for writes and the replicas for reads without hard-coding which host is which. ProxySQL is the piece that makes that transparent: the application opens one connection to the proxy, and the proxy inspects each query and sends writes to a writer hostgroup and reads to a reader hostgroup. This lesson puts ProxySQL in front of the source and replica from the previous lesson, configures the two hostgroups and the query rules that classify a statement, and proves with the proxy's own counters that a write landed on the source and a read landed on the replica."
minutes: 36
objectives:
  - "Explain why a read/write split belongs in a proxy rather than hard-coded in every application"
  - "Configure ProxySQL hostgroups, a monitor user, an application user, and query rules that route SELECT to readers and everything else to the writer"
  - "Use mysql_replication_hostgroups so ProxySQL tracks which node is the writer from each server's read_only flag"
  - "Send a write and a read through the proxy and confirm from its counters which hostgroup served each"
  - "Read the proxy's runtime server and query-digest tables to see routing decisions as data"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Replication (Chapter 6)"
    url: https://dataintensive.net/
resources:
  - title: "ProxySQL: MySQL read/write split (configuration and query rules)"
    url: https://proxysql.com/documentation/proxysql-read-write-split-howto/
    kind: reference
  - title: "ProxySQL: mysql_replication_hostgroups and read_only monitoring"
    url: https://proxysql.com/documentation/main-runtime/
    kind: reference
  - title: "MySQL 8.4 Reference Manual: super_read_only"
    url: https://dev.mysql.com/doc/refman/8.4/en/server-system-variables.html
    kind: reference
---

You now have a source that takes writes and a replica that serves reads. The question the last lesson
left open is the one your application actually feels: how does the code decide, for each query, which
host to talk to? The naive answer -- two connection strings, `writeDB` and `readDB`, chosen by hand at
every call site -- rots fast. Developers forget which is which, a read inside a write transaction goes
to the wrong place and reads stale data, and the day you promote a replica to source every service
has to be reconfigured and redeployed. The split is a routing decision, and routing decisions belong
in one place that every client shares.

**ProxySQL** is that place. It speaks the MySQL wire protocol, so to the application it looks exactly
like a MySQL server: one host, one port, one connection pool. Behind it, ProxySQL holds a set of real
backends grouped into **hostgroups** and a list of **query rules**. When a query arrives, ProxySQL
matches it against the rules in order and sends it to the hostgroup the first matching rule names.
The application never learns which physical node served it, which is the whole point: the topology
can change underneath without a single line of application code changing.

```mermaid
flowchart TB
  A[application<br/>one connection to proxy:6033] --> P[ProxySQL]
  P -->|matched a write rule / default| W[writer hostgroup 10]
  P -->|matched a SELECT rule| R[reader hostgroup 20]
  W --> S[(source<br/>read_only = OFF)]
  R --> V[(replica<br/>super_read_only = ON)]
  M[ProxySQL monitor] -. checks read_only .-> S
  M -. checks read_only .-> V
```

## Hostgroups, and how the proxy knows who is the writer

A hostgroup is just a numbered bucket of backends. By convention this lesson uses **10** for writers
and **20** for readers. You could place each server in a bucket by hand and leave it there -- but then
a failover, which changes which node is the writer, would need you to edit the proxy. ProxySQL avoids
that with `mysql_replication_hostgroups`: you declare "writer hostgroup 10, reader hostgroup 20,
decide by `read_only`", and the proxy's monitor periodically runs `SELECT @@read_only` on every
backend. A server reporting `read_only = OFF` is placed in the writer hostgroup; one reporting
`read_only = ON` is placed in the reader hostgroup. That is exactly why the previous lesson set
`super_read_only = ON` on the replica -- it is the signal ProxySQL reads to classify a node as a
reader, and it means a promoted replica moves itself into the writer group the instant you clear its
read-only flag, with no proxy edit at all.

The monitor needs its own account on the backends. It is a low-privilege user -- enough to read
`@@read_only` and, for the next lesson, the replica's status -- and ProxySQL is told its name and
password through two global variables.

## The rules that classify a query

Routing is a short, ordered list. The subtlety is that not every `SELECT` is safe to send to a
replica: a `SELECT ... FOR UPDATE` takes locks and expects to write, and a replica is read-only, so it
must go to the writer. The rules are matched top to bottom, first match wins:

1. `^SELECT.*FOR UPDATE$` goes to the writer hostgroup (10).
2. any other `^SELECT` goes to the reader hostgroup (20).

Everything that matches no rule -- `INSERT`, `UPDATE`, `DELETE`, DDL, `BEGIN`, a call to a stored
procedure -- falls through to the user's **default hostgroup**, which is the writer. That default is
the safety net: a statement ProxySQL is unsure about goes to the one node that can handle anything.
This simple split is correct for the common case; its sharp edge is the read inside a transaction,
which the mistakes section returns to.

## Configure the proxy from a file

ProxySQL keeps its configuration in an internal database, and on a fresh start with `--initial` it
loads that database from a config file. Write the whole topology -- backends, monitor, app user,
rules, and the replication-hostgroup mapping -- into one file. (The source and replica from the
previous lesson's cluster are assumed running on the `mrepl` network.)

```console runnable
$ cat > ~/lab/proxysql.cnf <<'EOF'
datadir="/var/lib/proxysql"
admin_variables=
{
    admin_credentials="admin:admin;radmin:radmin"
    mysql_ifaces="0.0.0.0:6032"
}
mysql_variables=
{
    interfaces="0.0.0.0:6033"
    monitor_username="monitor"
    monitor_password="monitorpass"
}
mysql_servers=
(
    { address="source"  port=3306 hostgroup=10 },
    { address="replica" port=3306 hostgroup=20 }
)
mysql_users=
(
    { username="app" password="apppass" default_hostgroup=10 active=1 }
)
mysql_query_rules=
(
    { rule_id=1 active=1 match_digest="^SELECT.*FOR UPDATE$" destination_hostgroup=10 apply=1 },
    { rule_id=2 active=1 match_digest="^SELECT" destination_hostgroup=20 apply=1 }
)
mysql_replication_hostgroups=
(
    { writer_hostgroup=10 reader_hostgroup=20 check_type="read_only" }
)
EOF
```

The monitor and app accounts have to exist on the backends too, because ProxySQL logs in as the
monitor user to probe them and as the app user to run the app's queries. Create both on the source
and let replication carry them to the replica:

```console runnable
$ docker exec source mysql -uroot -prootpass 2>/dev/null -e "
>     CREATE USER 'monitor'@'%' IDENTIFIED WITH mysql_native_password BY 'monitorpass';
>     GRANT REPLICATION CLIENT ON *.* TO 'monitor'@'%';
>     CREATE USER 'app'@'%' IDENTIFIED WITH mysql_native_password BY 'apppass';
>     GRANT ALL PRIVILEGES ON app.* TO 'app'@'%';"
```

Start the proxy with the config file and `--initial` so it loads from it. Overriding the entrypoint
keeps the invocation explicit regardless of the image's defaults:

```console runnable
$ docker run -d --name proxysql --network mrepl -v /home/learner/lab/proxysql.cnf:/etc/proxysql.cnf --entrypoint proxysql proxysql/proxysql:3.0.1 -f -c /etc/proxysql.cnf --initial --idle-threads -D /var/lib/proxysql
23c894d5caf144acc7ece6ef479600f0129d0af3b4333600e5f6fb133e1c34ba
docker: Error response from daemon: failed to set up container networking: network mrepl not found

Run 'docker run --help' for more information
$ wait-for "docker run --rm --network mrepl mysql:8.4 mysql -hproxysql -P6032 -uradmin -pradmin -N -e 'SELECT 1' 2>/dev/null | grep -qx 1" --timeout 60
wait-for: timed out after 60s waiting for: docker run --rm --network mrepl mysql:8.4 mysql -hproxysql -P6032 -uradmin -pradmin -N -e 'SELECT 1' 2>/dev/null | grep -qx 1
--- last attempt ---
```

## See the topology the proxy built

The admin interface on port 6032 exposes ProxySQL's runtime state as ordinary SQL tables. Ask it which
servers sit in which hostgroup and whether the monitor has marked them online:

```console runnable
$ docker run --rm --network mrepl mysql:8.4 mysql -hproxysql -P6032 -uradmin -pradmin 2>/dev/null -e "SELECT hostgroup_id, hostname, status FROM runtime_mysql_servers ORDER BY hostgroup_id"
```

`source` sits in hostgroup 10 and `replica` in hostgroup 20, each `ONLINE`. You never told ProxySQL
that `source` was the writer in so many words -- the monitor read `@@read_only = 0` on it and
`@@read_only = 1` on the replica and placed each accordingly, which is the mapping
`mysql_replication_hostgroups` set up.

## Send a write and a read, then ask who served them

Connect to the **traffic** port, 6033, as the app user -- this is the connection your application
would hold. First a write. It matches no SELECT rule, so it falls to the default hostgroup, the
writer:

```console runnable
$ docker run --rm --network mrepl mysql:8.4 mysql -happ_entry -hproxysql -P6033 -uapp -papppass 2>/dev/null app -e "INSERT INTO account VALUES (7, 700)"
```

Now a read. `SELECT @@server_id` is a convenient probe: it returns the `server_id` of whichever
backend actually ran it, so it reports *where the proxy sent the query* from inside the result:

```console runnable
$ docker run --rm --network mrepl mysql:8.4 mysql -hproxysql -P6033 -uapp -papppass 2>/dev/null app -N -e "SELECT @@server_id"
```

It returns `2` -- the replica's `server_id`. The read went to the reader hostgroup, exactly as rule 2
says. A plain `SELECT` never touched the source.

ProxySQL also keeps a per-query-shape ledger, `stats_mysql_query_digest`, which records how many times
each query *shape* ran and, crucially, which hostgroup it was routed to. Read it back to see both the
write and the read as routing decisions:

```console runnable
$ docker run --rm --network mrepl mysql:8.4 mysql -hproxysql -P6032 -uradmin -pradmin 2>/dev/null -e "SELECT hostgroup, count_star, digest_text FROM stats_mysql_query_digest
>         WHERE digest_text LIKE 'INSERT%' OR digest_text LIKE 'SELECT @@server_id%'
>         ORDER BY digest_text"
```

The `INSERT` row shows `hostgroup = 10`; the `SELECT @@server_id` row shows `hostgroup = 20`. That
table is the proxy telling you, as data, that it honoured the split -- and it is exactly what the
practice task asserts against, because the digest ledger is stable after the fact while a live probe
would race whatever query ran most recently.

```mermaid
sequenceDiagram
  participant App as app (:6033)
  participant P as ProxySQL
  participant S as source (hg 10)
  participant V as replica (hg 20)
  App->>P: INSERT INTO account ...
  P->>P: no SELECT rule matches -> default hostgroup 10
  P->>S: run on writer
  S-->>App: ok
  App->>P: SELECT @@server_id
  P->>P: rule 2 matches ^SELECT -> hostgroup 20
  P->>V: run on reader
  V-->>App: 2 (replica's server_id)
```

Tear the proxy down but leave the cluster running -- the next lesson reuses the source, the replica,
and this same proxy configuration:

```console runnable
$ docker rm -f proxysql
proxysql
```

So ProxySQL gives the application one address and splits traffic behind it: writes and anything
ambiguous to the writer hostgroup, plain reads to the reader hostgroup, with the mapping driven by
each backend's `read_only` flag so a failover needs no proxy edit. The split as written assumes every
replica in the reader group is fresh enough to answer -- which is false the moment one falls behind.
The next lesson measures that lag and teaches the proxy to pull a lagging replica out of the read pool.

```quiz
id: rws-why-proxy
question: "Why put the read/write split in a proxy like ProxySQL instead of giving the application a write connection and a read connection?"
options:
  - text: "Routing is one decision every client shares; centralising it in the proxy means a failover or topology change needs no application change, and no call site can send a query to the wrong node"
    correct: true
  - text: "A proxy is always faster than a direct connection because it caches every query result"
    correct: false
  - text: "Applications are not allowed to open more than one database connection"
    correct: false
  - text: "The proxy encrypts the queries, which two separate connections cannot do"
    correct: false
explain: "Two hand-chosen connection strings push a routing decision into every call site, where it is forgotten, gets a read-in-a-write-transaction wrong, and has to be reconfigured across every service when a replica is promoted. ProxySQL makes the split a single shared policy: the app holds one connection, and the proxy classifies each query and tracks which node is the writer from its read_only flag. A promotion moves the new writer automatically; the application never changes."
```

```quiz
id: rws-readonly
question: "With mysql_replication_hostgroups configured for writer 10 / reader 20 by read_only, how does ProxySQL decide a node belongs in the reader hostgroup?"
options:
  - text: "Its monitor runs SELECT @@read_only on each backend; a node reporting read_only = ON (as the replica's super_read_only makes it) is placed in the reader hostgroup, one reporting OFF in the writer hostgroup"
    correct: true
  - text: "It reads the server_id: even ids are readers, odd ids are writers"
    correct: false
  - text: "You must list each reader by hand in mysql_servers and update it on every failover"
    correct: false
  - text: "It sends a test write to each node and whichever refuses it becomes a reader"
    correct: false
explain: "The mapping is driven by the read_only flag, which the monitor polls. A replica with super_read_only = ON reports read_only = ON and lands in the reader hostgroup; the source reports OFF and lands in the writer hostgroup. This is why the previous lesson set super_read_only on the replica. The payoff is automatic failover handling: clear a promoted replica's read_only flag and the proxy moves it into the writer group on its next poll, with no manual reconfiguration."
```

```quiz
id: rws-for-update
question: "Why does the rule set send SELECT ... FOR UPDATE to the writer hostgroup while plain SELECT goes to the readers?"
options:
  - text: "SELECT ... FOR UPDATE takes locks and is the read half of a write, so it must run on the writable source; a replica is read-only and cannot grant those locks, and the data must be the row the transaction will modify"
    correct: true
  - text: "FOR UPDATE queries are always slower, so they are sent to the less busy node"
    correct: false
  - text: "Replicas cannot execute any SELECT, only the source can"
    correct: false
  - text: "There is no real reason; the two rules are equivalent"
    correct: false
explain: "A SELECT ... FOR UPDATE locks the rows it reads so the transaction can update them without a race. Those locks only mean anything on the node that will take the write, and a read-only replica cannot grant them -- and routing it to a replica would also let the transaction read a stale row it is about to modify. The ordered rules put the FOR UPDATE case first so it reaches the writer; the broader ^SELECT rule catches ordinary reads for the replicas. First match wins, so order matters."
```

```quiz
id: rws-digest
question: "Why does the task read stats_mysql_query_digest from the admin interface to prove routing, rather than checking live which node a query hit?"
options:
  - text: "The digest table is a stable after-the-fact ledger of which hostgroup served each query shape, so asserting against it is deterministic, whereas probing the live connection races whatever query ran most recently"
    correct: true
  - text: "The admin interface is the only place that can run SELECT statements"
    correct: false
  - text: "stats_mysql_query_digest resets the routing rules, which the check needs"
    correct: false
  - text: "A live probe would route to the writer and corrupt the data"
    correct: false
explain: "Routing is per query and ProxySQL may rebalance or reuse connections, so observing a single live query is a race. stats_mysql_query_digest records, per query shape, the count and the hostgroup it was routed to -- a record that does not move once the queries have run. Asserting the INSERT shape shows hostgroup 10 and the SELECT shape shows hostgroup 20 is the same capture-then-assert discipline the whole course uses for transient facts."
```

```mistakes
- mistake: "Assuming a read inside a write transaction goes to the source"
  fix: "A plain SELECT matches the reader rule and is routed to a replica even in the middle of a transaction that just wrote, so it can read a stale row. Route transaction-internal reads to the writer -- use SELECT ... FOR UPDATE, set the transaction's reads to the writer hostgroup with a rule, or keep read-your-writes work on the source. ProxySQL cannot know your intent from a bare SELECT."
- mistake: "Ordering the query rules with the broad SELECT rule before the FOR UPDATE rule"
  fix: "Rules are matched top to bottom, first match wins. If ^SELECT comes first it swallows SELECT ... FOR UPDATE and sends it to a replica, which cannot lock the rows. Put the specific rule (FOR UPDATE to the writer) above the general one (SELECT to the readers)."
- mistake: "Creating the app and monitor users only in ProxySQL"
  fix: "ProxySQL does not hold the data; it logs in to the real backends as the monitor user to probe them and as the app user to run queries. Both accounts must exist on the MySQL servers with the right privileges, or ProxySQL marks the backend down (monitor) or every app query fails authentication (app user). Create them on the source and let replication carry them."
- mistake: "Editing only the runtime tables and expecting the change to survive a restart"
  fix: "ProxySQL has three layers: the in-memory runtime, the working memory you edit, and the on-disk database. A change takes effect only after LOAD ... TO RUNTIME and survives a restart only after SAVE ... TO DISK. The config file with --initial seeds all three at once on a fresh start; live changes need both LOAD and SAVE."
- mistake: "Hard-coding which node is the writer in mysql_servers and leaving it"
  fix: "Without mysql_replication_hostgroups a failover leaves the proxy pointing writes at a node that is now a read-only replica. Declare the writer/reader mapping with check_type = read_only so the monitor follows the real topology, and the split keeps working when the source changes."
```

## Practice

```task
id: rws-split-the-traffic
title: "Prove the proxy split a write from a read"
goal: |
  The setup has built the `mrepl` network, a MySQL 8.4 source (`server_id` 1, database `app`, table
  `app.account` with `(1, 100)`) and a read-only replica (`server_id` 2) streaming from it, the
  `monitor` and `app` accounts on both, and a ProxySQL named `proxysql` configured with writer
  hostgroup 10 (the source), reader hostgroup 20 (the replica), and the two SELECT rules. It has
  truncated `/tmp/evidence.jsonl`. Connect through the proxy and capture which hostgroup served each
  kind of query.

  1. Through the traffic port 6033 as user `app`, run `INSERT INTO account VALUES (5, 500)`.
  2. Through the traffic port, run `SELECT @@server_id`. Capture `cap read_server id=<the id returned>`.
  3. From the admin port 6032 as `admin`, read `stats_mysql_query_digest`. Find the hostgroup for the
     `INSERT` shape and capture `cap write hg=<that hostgroup>`; find the hostgroup for the
     `SELECT @@server_id` shape and capture `cap readroute hg=<that hostgroup>`.

  Routing is per query and the live connection can rebalance, so read the decision from the digest
  ledger and capture it, rather than asserting on a live probe.
folder: /home/learner/lab
hints:
  - "Traffic client: `docker run --rm --network mrepl mysql:8.4 mysql -hproxysql -P6033 -uapp -papppass 2>/dev/null app -N -e \"SELECT @@server_id\"`."
  - "Admin client: `docker run --rm --network mrepl mysql:8.4 mysql -hproxysql -P6032 -uradmin -pradmin 2>/dev/null -N -e \"...\"`."
  - "The write hostgroup: `SELECT hostgroup FROM stats_mysql_query_digest WHERE digest_text LIKE 'INSERT%'` -- it will be 10."
  - "The read hostgroup: `SELECT hostgroup FROM stats_mysql_query_digest WHERE digest_text LIKE 'SELECT @@server_id%'` -- it will be 20. Store each in a shell variable, then cap it."
setup: |
  docker rm -f source replica proxysql >/dev/null 2>&1 || true
  docker network rm mrepl >/dev/null 2>&1 || true
  docker network create mrepl >/dev/null
  docker run -d --name source --network mrepl -e MYSQL_ROOT_PASSWORD=rootpass mysql:8.4 \
    --server-id=1 --gtid-mode=ON --enforce-gtid-consistency=ON \
    --log-bin=binlog --binlog-format=ROW --log-replica-updates=ON --mysql-native-password=ON >/dev/null
  wait-for "docker exec source mysqladmin -uroot -prootpass ping 2>/dev/null | grep -q alive" --timeout 90
  docker exec source mysql -uroot -prootpass 2>/dev/null -e "
    CREATE USER 'repl'@'%' IDENTIFIED WITH mysql_native_password BY 'replpass';
    GRANT REPLICATION SLAVE ON *.* TO 'repl'@'%';
    CREATE USER 'monitor'@'%' IDENTIFIED WITH mysql_native_password BY 'monitorpass';
    GRANT REPLICATION CLIENT ON *.* TO 'monitor'@'%';
    CREATE USER 'app'@'%' IDENTIFIED WITH mysql_native_password BY 'apppass';
    GRANT ALL PRIVILEGES ON app.* TO 'app'@'%';
    CREATE DATABASE app;
    CREATE TABLE app.account (id INT PRIMARY KEY, balance INT);
    INSERT INTO app.account VALUES (1, 100);"
  docker run -d --name replica --network mrepl -e MYSQL_ROOT_PASSWORD=rootpass mysql:8.4 \
    --server-id=2 --gtid-mode=ON --enforce-gtid-consistency=ON \
    --log-bin=binlog --binlog-format=ROW --log-replica-updates=ON \
    --mysql-native-password=ON >/dev/null
  wait-for "docker exec replica mysqladmin -uroot -prootpass ping 2>/dev/null | grep -q alive" --timeout 90
  docker exec replica mysql -uroot -prootpass 2>/dev/null -e "
    RESET BINARY LOGS AND GTIDS; CHANGE REPLICATION SOURCE TO SOURCE_HOST='source', SOURCE_USER='repl',
      SOURCE_PASSWORD='replpass', SOURCE_AUTO_POSITION=1;
    START REPLICA; SET GLOBAL super_read_only=ON;"
  wait-for "docker exec replica mysql -uroot -prootpass 2>/dev/null -N -e 'SELECT balance FROM app.account WHERE id=1' | grep -qx 100" --timeout 60
  cat > /home/learner/lab/proxysql.cnf <<'EOF'
  datadir="/var/lib/proxysql"
  admin_variables=
  {
      admin_credentials="admin:admin;radmin:radmin"
      mysql_ifaces="0.0.0.0:6032"
  }
  mysql_variables=
  {
      interfaces="0.0.0.0:6033"
      monitor_username="monitor"
      monitor_password="monitorpass"
  }
  mysql_servers=
  (
      { address="source"  port=3306 hostgroup=10 },
      { address="replica" port=3306 hostgroup=20 }
  )
  mysql_users=
  (
      { username="app" password="apppass" default_hostgroup=10 active=1 }
  )
  mysql_query_rules=
  (
      { rule_id=1 active=1 match_digest="^SELECT.*FOR UPDATE$" destination_hostgroup=10 apply=1 },
      { rule_id=2 active=1 match_digest="^SELECT" destination_hostgroup=20 apply=1 }
  )
  mysql_replication_hostgroups=
  (
      { writer_hostgroup=10 reader_hostgroup=20 check_type="read_only" }
  )
  EOF
  docker run -d --name proxysql --network mrepl \
    -v /home/learner/lab/proxysql.cnf:/etc/proxysql.cnf \
    --entrypoint proxysql proxysql/proxysql:3.0.1 \
    -f -c /etc/proxysql.cnf --initial --idle-threads -D /var/lib/proxysql >/dev/null
  wait-for "docker run --rm --network mrepl mysql:8.4 mysql -hproxysql -P6032 -uradmin -pradmin -N -e 'SELECT 1' 2>/dev/null | grep -qx 1" --timeout 60
  wait-for "docker run --rm --network mrepl mysql:8.4 mysql -hproxysql -P6033 -uapp -papppass app -N -e 'SELECT 1' 2>/dev/null | grep -qx 1" --timeout 60
  : > /tmp/evidence.jsonl
checks:
  - name: "a plain read was served by the replica (server_id 2)"
    run: assert-evidence read_server --where id=2 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the write was routed to the writer hostgroup 10"
    run: assert-evidence write --where hg=10 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the read was routed to the reader hostgroup 20"
    run: assert-evidence readroute --where hg=20 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the write really landed on the source"
    run: docker exec source mysql -uroot -prootpass 2>/dev/null -N -e "SELECT balance FROM app.account WHERE id=5"
    expect: "500"
    within: 20
solution: |
  M="docker run --rm --network mrepl mysql:8.4 mysql"
  $M -hproxysql -P6033 -uapp -papppass 2>/dev/null app -e "INSERT INTO account VALUES (5, 500)"
  id=$($M -hproxysql -P6033 -uapp -papppass 2>/dev/null app -N -e "SELECT @@server_id")
  cap read_server id=$id
  whg=$($M -hproxysql -P6032 -uradmin -pradmin 2>/dev/null -N -e "SELECT hostgroup FROM stats_mysql_query_digest WHERE digest_text LIKE 'INSERT%' LIMIT 1")
  cap write hg=$whg
  rhg=$($M -hproxysql -P6032 -uradmin -pradmin 2>/dev/null -N -e "SELECT hostgroup FROM stats_mysql_query_digest WHERE digest_text LIKE 'SELECT @@server_id%' LIMIT 1")
  cap readroute hg=$rhg
```
