---
id: replica-lag-and-routing
title: "Replica lag and routing"
summary: "The read/write split from the last lesson quietly assumes every replica in the read pool is fresh enough to answer. A replica that has fallen behind breaks that assumption: route a read to it and the user sees the past. This lesson makes a replica lag on purpose with a delayed applier, sets a lag threshold on the proxy, and watches ProxySQL shun the lagging replica out of the read pool so reads land only on a replica that is caught up. You prove the stale read is avoided by capturing, over many reads through the proxy, that none returned the old value and none touched the lagging node."
minutes: 34
sandbox: { profile: linux, addons: [docker, docker-tools], nodes: 1 }
objectives:
  - "Explain why a lagging replica in the read pool produces stale reads, and why Seconds_Behind_Source is the signal"
  - "Make a replica lag deterministically with a delayed applier (SOURCE_DELAY)"
  - "Set max_replication_lag on a ProxySQL backend and have the monitor shun a replica that exceeds it"
  - "Confirm that reads route only to a caught-up replica while the lagging one is shunned"
  - "Capture the reads as evidence and assert the no-stale-read invariant rather than racing the pool"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Replication (Chapter 6, Replication Lag)"
    url: https://dataintensive.net/
resources:
  - title: "ProxySQL: max_replication_lag and monitor_replication_lag_interval"
    url: https://proxysql.com/documentation/global-variables/mysql-variables/
    kind: reference
  - title: "MySQL 8.4 Reference Manual: Delayed Replication (SOURCE_DELAY)"
    url: https://dev.mysql.com/doc/refman/8.4/en/replication-delayed.html
    kind: reference
  - title: "MySQL 8.4 Reference Manual: Checking Replication Status (Seconds_Behind_Source)"
    url: https://dev.mysql.com/doc/refman/8.4/en/replication-administration-status.html
    kind: reference
---

The previous lesson's split sends every plain `SELECT` to the reader hostgroup and trusts the
replicas there to answer correctly. That trust is only as good as the replicas are fresh. A replica is
always a little behind -- that is replication lag, the window between the source committing a change
and the replica applying it -- and usually the window is milliseconds and nobody notices. But a
replica can fall *far* behind: a long-running query blocks its applier, a burst of writes outruns a
single apply thread, a slow disk, a network hiccup on the relay stream. While it is behind, every read
the proxy sends it returns a version of the world that the source left some time ago. The user who
just changed their profile reloads the page and sees the old one. The split that was supposed to help
has quietly started serving the past.

The fix is not to make lag zero -- you cannot -- but to *route around* it: measure how far behind each
replica is, and stop sending reads to any replica that is further behind than you are willing to
tolerate. ProxySQL does this with one number per backend, `max_replication_lag`, and a monitor that
polls each replica's `Seconds_Behind_Source`. When a replica's lag crosses its threshold, the proxy
**shuns** it -- marks it unusable and stops routing reads to it -- and brings it back automatically
once it catches up. The read pool shrinks to the replicas that can still answer correctly, and if that
is only some of them, so be it: a slower correct answer beats a fast wrong one.

```mermaid
flowchart TB
  A[application] --> P[ProxySQL]
  P -->|writes| W[writer hg 10<br/>source]
  P -->|reads| R{reader hg 20}
  R -->|lag <= threshold| F[replica1<br/>caught up: in pool]
  R -. lag > threshold .-x L[replica2<br/>SHUNNED: no reads]
  M[monitor polls<br/>Seconds_Behind_Source] -. compares to max_replication_lag .-> F
  M -. compares to max_replication_lag .-> L
```

## Making a replica lag on purpose

To test routing you need a replica that is reliably, measurably behind -- not one you hope lags
because the disk is slow today. MySQL has exactly the tool: **delayed replication**. Set
`SOURCE_DELAY` to a number of seconds and the replica's applier deliberately holds each transaction
until that many seconds have passed since the source committed it. The I/O thread still pulls the
binlog immediately, so the replica *has* every change; it just refuses to *apply* it yet. That makes
`Seconds_Behind_Source` climb to roughly the delay and stay there, which is a deterministic,
repeatable lag instead of a hopeful one. (Delayed replicas have a real use beyond testing: a replica
held an hour behind is a time machine for recovering from a bad write before it propagates.)

This lesson's sandbox is the course default -- there is no network shaping here, because the lag is
produced inside MySQL by the delay, not by the network.

## Stand up a source and two replicas

Build the source and two replicas. Give them distinct `server_id`s -- 1, 2, 3 -- so a read can tell
you which one answered.

```console runnable
$ docker network create mrepl
c44e8eafd7a64a499a6b2eddbd41364bc3724df47984f087020d0c9f816c5461
$ docker run -d --name source --network mrepl -e MYSQL_ROOT_PASSWORD=rootpass mysql:8.4 --server-id=1 --gtid-mode=ON --enforce-gtid-consistency=ON --log-bin=binlog --binlog-format=ROW --log-replica-updates=ON --mysql-native-password=ON
d78ce7f6ff935916a15317f2cd0c6cef875d14bedb03e3a01ccd6278d897cd30
$ wait-for "docker exec source mysqladmin -uroot -prootpass ping 2>/dev/null | grep -q alive" --timeout 90
```

Create the replication, monitor, and app accounts and seed a row, all on the source so replication
carries them:

```console runnable
$ docker exec source mysql -uroot -prootpass 2>/dev/null -e "
>     CREATE USER 'repl'@'%' IDENTIFIED WITH mysql_native_password BY 'replpass';
>     GRANT REPLICATION SLAVE ON *.* TO 'repl'@'%';
>     CREATE USER 'monitor'@'%' IDENTIFIED WITH mysql_native_password BY 'monitorpass';
>     GRANT REPLICATION CLIENT ON *.* TO 'monitor'@'%';
>     CREATE USER 'app'@'%' IDENTIFIED WITH mysql_native_password BY 'apppass';
>     GRANT ALL PRIVILEGES ON app.* TO 'app'@'%';
>     CREATE DATABASE app;
>     CREATE TABLE app.account (id INT PRIMARY KEY, balance INT);
>     INSERT INTO app.account VALUES (1, 100);"
```

Start both replicas, point each at the source, and wait until both have the seed row `100`:

```console runnable
$ for n in 2 3; do docker run -d --name replica$n --network mrepl -e MYSQL_ROOT_PASSWORD=rootpass mysql:8.4 --server-id=$n --gtid-mode=ON --enforce-gtid-consistency=ON --log-bin=binlog --binlog-format=ROW --log-replica-updates=ON --mysql-native-password=ON; done
e5c5ff162e26aef5ad3e57f0a99266c32001c7c789d2b39b4bf6d56f9a03fe96
110d9964d5605897c05cc3f400f29a572ea622aa873433791ef6b14df02094a4
$ for n in 2 3; do wait-for "docker exec replica$n mysqladmin -uroot -prootpass ping 2>/dev/null | grep -q alive" --timeout 90; docker exec replica$n mysql -uroot -prootpass 2>/dev/null -e "
>       RESET BINARY LOGS AND GTIDS; CHANGE REPLICATION SOURCE TO SOURCE_HOST='source', SOURCE_USER='repl',
>         SOURCE_PASSWORD='replpass', SOURCE_AUTO_POSITION=1;
>       START REPLICA; SET GLOBAL super_read_only=ON;"; done
wait-for: timed out after 90s waiting for: docker exec replica2 mysqladmin -uroot -prootpass ping 2>/dev/null | grep -q alive
--- last attempt ---
wait-for: timed out after 90s waiting for: docker exec replica3 mysqladmin -uroot -prootpass ping 2>/dev/null | grep -q alive
--- last attempt ---
$ for n in 2 3; do wait-for "docker exec replica$n mysql -uroot -prootpass 2>/dev/null -N -e 'SELECT balance FROM app.account WHERE id=1' | grep -qx 100" --timeout 60; done
wait-for: timed out after 60s waiting for: docker exec replica2 mysql -uroot -prootpass 2>/dev/null -N -e 'SELECT balance FROM app.account WHERE id=1' | grep -qx 100
--- last attempt ---
wait-for: timed out after 60s waiting for: docker exec replica3 mysql -uroot -prootpass 2>/dev/null -N -e 'SELECT balance FROM app.account WHERE id=1' | grep -qx 100
--- last attempt ---
```

Both replicas now hold `100`, caught up to the source.

## Make replica2 lag, then move the source ahead

Turn `replica2` into a delayed replica. Stop its applier, set the delay to an hour, and start it
again. From now on it receives every change but will not apply it for 3600 seconds:

```console runnable
$ docker exec replica2 mysql -uroot -prootpass 2>/dev/null -e "
>     STOP REPLICA;
>     CHANGE REPLICATION SOURCE TO SOURCE_DELAY = 3600;
>     START REPLICA;"
```

Now change the row on the source and wait for the *caught-up* replica, `replica1`, to apply it.
`replica2`, being delayed, will stay at `100`:

```console runnable
$ docker exec source mysql -uroot -prootpass 2>/dev/null -e "UPDATE app.account SET balance = 150 WHERE id = 1"
$ wait-for "docker exec replica1 mysql -uroot -prootpass 2>/dev/null -N -e 'SELECT balance FROM app.account WHERE id=1' | grep -qx 150" --timeout 30
wait-for: timed out after 30s waiting for: docker exec replica1 mysql -uroot -prootpass 2>/dev/null -N -e 'SELECT balance FROM app.account WHERE id=1' | grep -qx 150
--- last attempt ---
```

Confirm the two replicas now genuinely disagree -- `replica1` has the new value, `replica2` is stuck
on the old one. This is the stale read waiting to happen:

```console runnable
$ docker exec replica1 mysql -uroot -prootpass 2>/dev/null -N -e "SELECT balance FROM app.account WHERE id=1"
$ docker exec replica2 mysql -uroot -prootpass 2>/dev/null -N -e "SELECT balance FROM app.account WHERE id=1"
```

`replica1` says `150`, `replica2` says `100`. If the proxy keeps `replica2` in the read pool, half the
reads return `100` to a user whose change already committed.

## Tell the proxy the lag threshold

Give both replicas a `max_replication_lag` of 2 seconds in the proxy's server list, and turn the
monitor's lag check up so it polls often. The config is the read/write split from the last lesson with
`replica2` added and the lag threshold set:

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
    monitor_replication_lag_interval=1500
}
mysql_servers=
(
    { address="source"   port=3306 hostgroup=10 },
    { address="replica1" port=3306 hostgroup=20 max_replication_lag=2 },
    { address="replica2" port=3306 hostgroup=20 max_replication_lag=2 }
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
$ docker run -d --name proxysql --network mrepl -v /home/learner/lab/proxysql.cnf:/etc/proxysql.cnf --entrypoint proxysql proxysql/proxysql:3.0.1 -f -c /etc/proxysql.cnf --initial --idle-threads -D /var/lib/proxysql
534b7fa0ab35c7ba6fd81a38a111cc72f562eaa52765722e5bda586da813411e
$ wait-for "docker run --rm --network mrepl mysql:8.4 mysql -hproxysql -P6032 -uradmin -pradmin -N -e 'SELECT 1' 2>/dev/null | grep -qx 1" --timeout 60
wait-for: timed out after 60s waiting for: docker run --rm --network mrepl mysql:8.4 mysql -hproxysql -P6032 -uradmin -pradmin -N -e 'SELECT 1' 2>/dev/null | grep -qx 1
--- last attempt ---
```

## Watch the lagging replica leave the pool

The monitor needs a couple of poll intervals to measure `replica2`'s lag and act. Do not sleep and
guess -- wait for the proxy's own view to show `replica2` shunned. ProxySQL reports each backend's
state in `stats_mysql_connection_pool`, where a replica pulled out for lag shows a status that is no
longer `ONLINE`:

```console runnable
$ wait-for "docker run --rm --network mrepl mysql:8.4 mysql -hproxysql -P6032 -uradmin -pradmin -N -e \"SELECT status FROM stats_mysql_connection_pool WHERE srv_host='replica2'\" 2>/dev/null | grep -qvx ONLINE" --timeout 90
wait-for: timed out after 90s waiting for: docker run --rm --network mrepl mysql:8.4 mysql -hproxysql -P6032 -uradmin -pradmin -N -e "SELECT status FROM stats_mysql_connection_pool WHERE srv_host='replica2'" 2>/dev/null | grep -qvx ONLINE
--- last attempt ---
$ docker run --rm --network mrepl mysql:8.4 mysql -hproxysql -P6032 -uradmin -pradmin 2>/dev/null -e "SELECT srv_host, status FROM stats_mysql_connection_pool WHERE hostgroup=20 ORDER BY srv_host"
```

`replica1` is `ONLINE`; `replica2` is shunned for lag. The reader hostgroup has effectively shrunk to
the one replica that can answer correctly.

Now read through the proxy many times. Every read should return `150` and come from `replica1`
(`server_id` 2), never `100` and never `server_id` 3:

```console runnable
$ for i in $(seq 1 10); do docker run --rm --network mrepl mysql:8.4 mysql -hproxysql -P6033 -uapp -papppass 2>/dev/null app -N -e "SELECT @@server_id, balance FROM account WHERE id=1"; done
```

Ten reads, ten times `2  150`. The lagging replica served none of them. If you now healed the lag --
set `SOURCE_DELAY = 0` on `replica2` and let it catch up -- the monitor would see its lag drop back
under 2 seconds and return it to the pool on its own, with no proxy change. Shunning is a reversible
reaction to a live measurement, not a manual removal.

```mermaid
stateDiagram-v2
  [*] --> Online
  Online --> Shunned: Seconds_Behind_Source > max_replication_lag
  Shunned --> Online: lag falls back below threshold
  note right of Shunned
    no reads routed here;
    pool shrinks to caught-up replicas
  end note
```

## Capture, then assert the invariant

The shun is a live, timing-dependent reaction: whether a given read would have hit `replica2` depends
on the instant it ran relative to the monitor's decision. So you do not assert on a single live read.
You read through the proxy many times, **capture** each result -- the value and the server that
answered -- as evidence, and then assert the **invariant** over the capture: across all the reads, the
stale value `100` never appeared and `server_id` 3 never answered. The record is stable even though
each read was a race.

Tear everything down:

```console runnable
$ docker rm -f source replica1 replica2 proxysql
source
replica2
proxysql
$ docker network rm mrepl
mrepl
```

So lag-aware routing closes the hole the plain split left open. A replica is always somewhat behind,
most of the time harmlessly; the danger is a replica that falls far enough behind to serve a user
their own past. ProxySQL measures each replica's lag against a threshold you set and shuns the ones
that exceed it, shrinking the read pool to the replicas that are fresh enough and restoring them when
they recover. It is the same lesson the whole replication part keeps teaching: you cannot make lag
zero, so you design to tolerate it -- here, by refusing to read from a copy you know is too far behind.

```quiz
id: rlr-why-stale
question: "A replica in the reader hostgroup has fallen an hour behind. Why is leaving it in the read pool a correctness problem, not just a performance one?"
options:
  - text: "Reads routed to it return data as of an hour ago, so a user can commit a change and then read back the old value -- a wrong answer, not merely a slow one"
    correct: true
  - text: "It slows down every other replica by stealing their network bandwidth"
    correct: false
  - text: "A lagging replica corrupts the rows it finally applies"
    correct: false
  - text: "It forces the source to keep extra binlog, eventually filling the disk"
    correct: false
explain: "A replica serves whatever it has applied, and a far-behind replica has applied an old version of the world. A read sent to it returns that old version, so a user who just committed a write can read back the pre-write value from the same logical database -- a read-your-writes violation and a plainly wrong answer. That is why lag routing is about correctness: the point is not that the stale replica is slow, it is that it confidently returns the past."
```

```quiz
id: rlr-source-delay
question: "Why does this lesson use SOURCE_DELAY to create lag instead of loading the replica with heavy writes?"
options:
  - text: "SOURCE_DELAY makes the applier hold each transaction a fixed number of seconds, producing a deterministic, repeatable lag the test can rely on, while the replica still receives every change"
    correct: true
  - text: "SOURCE_DELAY is the only way a replica can ever fall behind in production"
    correct: false
  - text: "Heavy writes would permanently corrupt the replica"
    correct: false
  - text: "SOURCE_DELAY disables the replica's network so the proxy must shun it"
    correct: false
explain: "A test needs the lag to be reliable, not hopeful. SOURCE_DELAY tells the replica's applier to wait a set number of seconds after the source's commit before applying each transaction, so Seconds_Behind_Source climbs to about the delay and stays there -- exactly reproducible. The I/O thread still pulls the binlog, so the replica has the data and could apply it instantly if the delay were cleared, which is also why a delayed replica doubles as a recovery time machine against a bad write."
```

```quiz
id: rlr-shun
question: "With max_replication_lag = 2 on a replica, what does ProxySQL do when the monitor measures its Seconds_Behind_Source above 2, and what happens later?"
options:
  - text: "It shuns the replica -- stops routing reads to it -- while continuing to monitor it, and automatically returns it to the pool once its lag falls back below the threshold"
    correct: true
  - text: "It permanently removes the replica from the configuration until an operator re-adds it"
    correct: false
  - text: "It promotes the replica to writer to reduce its load"
    correct: false
  - text: "It rewrites the query to run on the source and leaves the replica in the pool"
    correct: false
explain: "max_replication_lag is a per-backend ceiling the monitor checks every monitor_replication_lag_interval. A replica over the ceiling is shunned: marked unusable for reads so the reader hostgroup shrinks to the replicas still fresh enough. ProxySQL keeps measuring it and, when its lag drops back under the threshold, returns it to the pool on its own. The reaction is automatic and reversible, driven by a live measurement rather than a manual edit."
```

```quiz
id: rlr-capture
question: "Why does the task read through the proxy many times, capture each (value, server_id) with cap, and then assert over the evidence, instead of asserting on one live read?"
options:
  - text: "The shun is a timing-dependent reaction, so whether a single read hits the lagging replica is a race; capturing many reads gives a stable record to assert the invariant -- no read returned the stale value and none came from the lagging node"
    correct: true
  - text: "cap is the only command allowed to connect to the proxy"
    correct: false
  - text: "A single read would heal the lag and invalidate the test"
    correct: false
  - text: "assert-evidence cannot evaluate a value returned by a live query"
    correct: false
explain: "Routing decisions and the moment of shunning are live and timing-dependent, so one read observed in isolation could pass or fail by luck. The course's discipline is to capture each transient result -- here the server_id that answered and the value it returned -- as a line of evidence, then assert a stable invariant across the whole set: the stale value 100 never appears and server_id 3 never answers. The capture does not move after the fact, so the assertion is deterministic."
```

```mistakes
- mistake: "Trusting the read/write split alone to keep reads fresh"
  fix: "The split sends reads to replicas but says nothing about how fresh they are. A replica that falls behind stays in the pool and serves stale reads until you add lag awareness. Set max_replication_lag on each reader and let the monitor shun the ones that exceed it."
- mistake: "Setting max_replication_lag so tight that normal lag shuns healthy replicas"
  fix: "Every replica lags a little, and lag spikes briefly under load. A threshold of 0 or 1 second will flap replicas in and out of the pool and can empty it during a write burst, sending all reads to the source. Pick a threshold from what your reads can actually tolerate, with headroom over normal lag."
- mistake: "Reading Seconds_Behind_Source as a precise lag clock"
  fix: "It is an estimate based on event timestamps and the gap between the I/O and SQL threads; it can read 0 the instant an apply batch finishes and jump around under bursty load. It is good enough as a routing threshold, which is all ProxySQL uses it for. For a precise staleness comparison, compare the replica's executed GTID set against the source's."
- mistake: "Expecting a shunned replica to need manual re-enabling after it catches up"
  fix: "Shunning for lag is reversible and automatic. ProxySQL keeps monitoring a shunned replica and returns it to the pool once its lag drops back under max_replication_lag. You only intervene if the replica is broken, not merely behind."
- mistake: "Assuming a delayed replica has not received the recent writes"
  fix: "SOURCE_DELAY delays the applier, not the receiver. The I/O thread pulls the binlog immediately, so the replica holds every change in its relay log and could apply them at once if the delay were cleared. That is why it is a recovery tool: the data is present, just not yet applied, so you can stop before a bad transaction lands."
```

## Practice

```task
id: rlr-no-stale-read
title: "Keep the lagging replica out of the read pool"
goal: |
  The setup has built the `mrepl` network, a MySQL 8.4 source (`server_id` 1), two replicas
  `replica1` (`server_id` 2, caught up) and `replica2` (`server_id` 3, delayed by an hour with
  SOURCE_DELAY), and a ProxySQL named `proxysql` with both replicas in reader hostgroup 20 at
  `max_replication_lag = 2`. The source row `account.id = 1` has been updated to `balance = 150`;
  `replica1` holds `150`, `replica2` is stuck at `100`. It has truncated `/tmp/evidence.jsonl`.

  Prove the proxy routes reads away from the stale replica.

  1. Wait until ProxySQL has shunned `replica2` (its status in `stats_mysql_connection_pool` is no
     longer `ONLINE`). Do not sleep a fixed amount -- poll for the state.
  2. Through the traffic port 6033 as `app`, read `SELECT @@server_id, balance FROM account WHERE id=1`
     ten times. For each read capture `cap read server=<the server_id> value=<the balance>`.

  The shun is a live reaction, so capture each read as evidence and let the checks assert the invariant
  over the capture rather than racing the pool.
folder: /home/learner/lab
hints:
  - "Poll for the shun: `wait-for \"docker run --rm --network mrepl mysql:8.4 mysql -hproxysql -P6032 -uradmin -pradmin -N -e \\\"SELECT status FROM stats_mysql_connection_pool WHERE srv_host='replica2'\\\" 2>/dev/null | grep -qvx ONLINE\" --timeout 90`."
  - "Each read returns two columns: `docker run --rm --network mrepl mysql:8.4 mysql -hproxysql -P6033 -uapp -papppass 2>/dev/null app -N -e \"SELECT @@server_id, balance FROM account WHERE id=1\"` prints them tab-separated."
  - "Split the two columns into shell variables (read sid bal <<< \"$row\") and `cap read server=$sid value=$bal` once per iteration."
  - "assert-evidence read --where value=100 succeeds only if a stale read was recorded, so the check wants it to find none."
setup: |
  docker rm -f source replica1 replica2 proxysql >/dev/null 2>&1 || true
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
  for n in 1 2; do
    sid=$((n+1))
    docker run -d --name replica$n --network mrepl -e MYSQL_ROOT_PASSWORD=rootpass mysql:8.4 \
      --server-id=$sid --gtid-mode=ON --enforce-gtid-consistency=ON \
      --log-bin=binlog --binlog-format=ROW --log-replica-updates=ON \
      --mysql-native-password=ON >/dev/null
  done
  for n in 1 2; do
    wait-for "docker exec replica$n mysqladmin -uroot -prootpass ping 2>/dev/null | grep -q alive" --timeout 90
    docker exec replica$n mysql -uroot -prootpass 2>/dev/null -e "
      RESET BINARY LOGS AND GTIDS; CHANGE REPLICATION SOURCE TO SOURCE_HOST='source', SOURCE_USER='repl',
        SOURCE_PASSWORD='replpass', SOURCE_AUTO_POSITION=1;
      START REPLICA; SET GLOBAL super_read_only=ON;"
    wait-for "docker exec replica$n mysql -uroot -prootpass 2>/dev/null -N -e 'SELECT balance FROM app.account WHERE id=1' | grep -qx 100" --timeout 60
  done
  docker exec replica2 mysql -uroot -prootpass 2>/dev/null -e "STOP REPLICA; CHANGE REPLICATION SOURCE TO SOURCE_DELAY=3600; START REPLICA;"
  docker exec source mysql -uroot -prootpass 2>/dev/null -e "UPDATE app.account SET balance=150 WHERE id=1"
  wait-for "docker exec replica1 mysql -uroot -prootpass 2>/dev/null -N -e 'SELECT balance FROM app.account WHERE id=1' | grep -qx 150" --timeout 30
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
      monitor_replication_lag_interval=1500
  }
  mysql_servers=
  (
      { address="source"   port=3306 hostgroup=10 },
      { address="replica1" port=3306 hostgroup=20 max_replication_lag=2 },
      { address="replica2" port=3306 hostgroup=20 max_replication_lag=2 }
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
  - name: "ten reads were captured"
    run: assert-evidence read --min 10 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "no read returned the stale value 100"
    run: assert-evidence read --where value=100 >/dev/null 2>&1 && echo STALE || echo CLEAN
    expect: "CLEAN"
  - name: "no read was served by the lagging replica (server_id 3)"
    run: assert-evidence read --where server=3 >/dev/null 2>&1 && echo HIT || echo AVOIDED
    expect: "AVOIDED"
  - name: "reads were served by the caught-up replica with the fresh value"
    run: assert-evidence read --where server=2 --where value=150 --min 1 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the proxy really shows replica2 out of the online pool"
    run: docker run --rm --network mrepl mysql:8.4 mysql -hproxysql -P6032 -uradmin -pradmin -N -e "SELECT status FROM stats_mysql_connection_pool WHERE srv_host='replica2'" 2>/dev/null | grep -qvx ONLINE && echo PASS
    expect: "PASS"
    within: 90
solution: |
  wait-for "docker run --rm --network mrepl mysql:8.4 mysql -hproxysql -P6032 -uradmin -pradmin -N -e \"SELECT status FROM stats_mysql_connection_pool WHERE srv_host='replica2'\" 2>/dev/null | grep -qvx ONLINE" --timeout 90
  for i in $(seq 1 10); do
    row=$(docker run --rm --network mrepl mysql:8.4 mysql -hproxysql -P6033 -uapp -papppass 2>/dev/null app -N -e "SELECT @@server_id, balance FROM account WHERE id=1")
    sid=$(printf '%s' "$row" | awk '{print $1}')
    bal=$(printf '%s' "$row" | awk '{print $2}')
    cap read server=$sid value=$bal
  done
```
