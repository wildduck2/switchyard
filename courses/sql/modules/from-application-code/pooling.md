---
id: pooling
title: "Pooling"
objective: "Size a connection pool from the work it does, and show what a pool that is too large does to the server."
objectives:
  - "Measure what one connection costs, on the server and at the client, and say why that number is the whole argument for a pool."
  - "Find the three settings that fix the ceiling, and what a plain role can take out of it."
  - "Size a pool from the work rather than from the client count, and watch the queue the size creates."
  - "Say what has to be reset when a connection is handed back, and what transaction pooling costs a session that assumed it owned one."
---

A connection is not free, and almost every lesson in this course has been spending them as though it were. `psql` makes one, runs a statement, and throws it away; the next `psql` makes another. At a terminal that is the right trade, because a person types one statement every few seconds and a few milliseconds of setup is invisible. An application is not a person. It serves a request, and the request needs a database, and if the request pays for a connection the way `psql` does then setting up the connection can cost more than the query it was made for.

So applications keep connections and hand them round. That is all a pool is: a small set of open connections, a way of borrowing one, and a way of giving it back. The interesting part is not the mechanism, which is twenty lines of code, but the number: how many. Too few and requests queue behind each other for no reason. Too many and the server spends its time on the connections rather than on the work, and in the worst case the server refuses to accept them at all.

This lesson measures the cost that makes a pool worth having, finds the ceiling the server puts on connections and what a plain role gets out of it, sizes a pool from the work rather than from the client count, and then takes the hardest part seriously: a connection handed back carries everything the last borrower did to it, and a pooler that shares one server between clients can hand one client's session state to another.

The lesson before this one built the connection string, and [[the-wire-protocol]] took apart what a connection is on the wire. This lesson is about what happens when you make the same string a hundred times a second.

## The lab

One cluster, called `pool`, on port 6271, with `max_connections` set deliberately low at 30 so that a ceiling can be reached in a few seconds rather than a few minutes. It logs every connection and every disconnection, with the user, the database and the application name in the prefix, which is how the three lines of one connection's life become readable. Beside it is `bench`, a second database holding `pgbench`'s four tables at scale 2, and `m`, a second data directory that is never started and exists only to be asked questions. `pool.py` is the one program this lesson writes.

```console runnable
$ cd /home/learner/lab/pool && ls -1 && printf "cluster %s  databases %s  max_connections %s\n" "$(psql -Atw -c "select current_setting('cluster_name')" "host=127.0.0.1 port=6271 dbname=postgres user=learner")" "$(psql -Atw -c "select count(*) from pg_database where not datistemplate" "host=127.0.0.1 port=6271 dbname=postgres user=learner")" "$(psql -Atw -c "select current_setting('max_connections')" "host=127.0.0.1 port=6271 dbname=postgres user=learner")"
a
a-initdb.log
a.log
bouncer.ini
m
m-initdb.log
pool.py
userlist.txt
cluster pool  databases 2  max_connections 30
```

Two databases: `postgres` and `bench`. The templates are excluded because nobody connects to them.

## The ceiling, and the three settings that set it

`max_connections` is the number of connection slots the postmaster allocates at startup, and it is a `postmaster` setting, which means changing it is a restart rather than a reload. Two more settings carve pieces out of it:

```console runnable
$ cd /home/learner/lab/pool && psql -w -c "select name, setting, unit, context from pg_settings where name in ('max_connections','superuser_reserved_connections','reserved_connections') order by name" "host=127.0.0.1 port=6271 dbname=postgres user=learner"
              name              | setting | unit |  context   
--------------------------------+---------+------+------------
 max_connections                | 30      |      | postmaster
 reserved_connections           | 0       |      | postmaster
 superuser_reserved_connections | 3       |      | postmaster
(3 rows)
```

`superuser_reserved_connections` is 3, the default: the last three slots are kept for roles with `SUPERUSER`, so that when an application has exhausted the server you can still get in to find out why. `reserved_connections` is 0, also the default; it reserves slots for roles granted `pg_use_reserved_connections`, which is the same idea one notch down for a monitoring role that is not a superuser. Both are counted inside `max_connections`, not added to it.

What that means for a connecting client depends entirely on who the client is. A superuser gets all thirty:

```console runnable
$ cd /home/learner/lab/pool && python3 pool.py fill learner 6271 40
learner opened 30
connection failed: connection to server at "127.0.0.1", port 6271 failed: FATAL:  sorry, too many clients already
```

Thirty connections, and the thirty-first is refused with **`sorry, too many clients already`**. That is a `FATAL` from the postmaster, not from a backend: no process was forked, nothing was authenticated, the connection was turned away at the door.

The same loop as `app`, a role with `LOGIN` and no attributes at all:

```console runnable
$ cd /home/learner/lab/pool && PGPASSWORD=labpass python3 pool.py fill app 6271 40
app opened 27
connection failed: connection to server at "127.0.0.1", port 6271 failed: FATAL:  remaining connection slots are reserved for roles with the SUPERUSER attribute
```

Twenty-seven, and a different message: **`remaining connection slots are reserved for roles with the SUPERUSER attribute`**. Thirty minus the three reserved. This is the number that matters for sizing, and it is not the number in `postgresql.conf`. An application pool sized at thirty against this server would fail three connections short of full, intermittently, under load, which is the worst possible way to discover an arithmetic mistake.

## What one connection costs the server

PostgreSQL 18 answers this itself. With `log_connections = 'all'`, every connection produces a line reporting how long its own setup took, broken into the pieces:

```console runnable
$ cd /home/learner/lab/pool && grep "connection ready" a.log | tail -3 | sed -E "s/^[0-9-]+ [0-9:.]+ [A-Z]+/TIME/; s/\[[0-9]+\]/[PID]/" | sed -E "s/total=[0-9.]+ ms, fork=[0-9.]+ ms, authentication=[0-9.]+ ms/total=N ms, fork=N ms, authentication=N ms/; s/session time: [0-9:.]+/session time: H:MM:SS.mmm/; s/port=[0-9]+/port=NNNNN/"
TIME [PID] app@postgres app=[unknown] LOG:  connection ready: setup total=N ms, fork=N ms, authentication=N ms
TIME [PID] app@postgres app=[unknown] LOG:  connection ready: setup total=N ms, fork=N ms, authentication=N ms
TIME [PID] app@postgres app=[unknown] LOG:  connection ready: setup total=N ms, fork=N ms, authentication=N ms
```

`fork` is the postmaster forking a new process. `authentication` is checking the password. `setup total` is everything from the first packet to the point where the backend is ready for a query. These numbers are small - a millisecond or two on an idle machine - and they are also not the whole cost, because they measure only the server's share. The client had to open a socket, the kernel had to schedule a new process, and the new process had to read the catalogues it needs before it can plan anything.

The three lines of one connection's whole life, from one `psql` that ran one statement:

```console runnable
$ cd /home/learner/lab/pool && psql -Atw -c "select 1" "host=127.0.0.1 port=6271 dbname=postgres user=learner application_name=one-off" > /dev/null && sleep 1 && grep "one-off" a.log | sed -E "s/^[0-9-]+ [0-9:.]+ [A-Z]+/TIME/; s/\[[0-9]+\]/[PID]/" | sed -E "s/total=[0-9.]+ ms, fork=[0-9.]+ ms, authentication=[0-9.]+ ms/total=N ms, fork=N ms, authentication=N ms/; s/session time: [0-9:.]+/session time: H:MM:SS.mmm/; s/port=[0-9]+/port=NNNNN/"
TIME [PID] learner@postgres app=[unknown] LOG:  connection authorized: user=learner database=postgres application_name=one-off
TIME [PID] learner@postgres app=one-off LOG:  connection ready: setup total=N ms, fork=N ms, authentication=N ms
TIME [PID] learner@postgres app=one-off LOG:  disconnection: session time: H:MM:SS.mmm user=learner database=postgres host=127.0.0.1 port=NNNNN
```

The first line is `connection authorized`, and its prefix says `app=[unknown]` while its body says `application_name=one-off`. That is not an inconsistency: the prefix is expanded from the backend's current state, and at the moment authorization is logged the startup packet's `application_name` has not been applied yet. By the next line it has. The last line is the `disconnection`, which carries the session time, and for a connection that ran one trivial statement the session time is about a millisecond. Everything before and after it was setup and teardown.

## The same cost, from the client's side

`pgbench` can be told to make a new connection for every transaction instead of keeping one, with `-C`. Running the read-only script both ways over the same four clients is the comparison that matters:

```console runnable
$ cd /home/learner/lab/pool && pgbench -n -T 2 -c 4 -j 2 -S "host=127.0.0.1 port=6271 dbname=bench user=learner" 2>&1 | grep -E "^(tps|latency)" | sed -E "s/= [0-9.]+ ms/= N ms/; s/= [0-9.]+ \(/= N (/" && echo "--- a new connection for every transaction" && pgbench -n -T 2 -c 4 -j 2 -S -C "host=127.0.0.1 port=6271 dbname=bench user=learner" 2>&1 | grep -E "^(tps|latency)" | sed -E "s/= [0-9.]+ ms/= N ms/; s/= [0-9.]+ \(/= N (/"
latency average = N ms
tps = N (without initial connection time)
--- a new connection for every transaction
latency average = N ms
tps = N (including reconnection times)
```

The numbers are masked here because they are not reproducible - this is a shared machine and a two-second run - but the two labels are the finding. The first run reports its rate **`without initial connection time`**, because it connected four times and then worked. The second reports **`including reconnection times`**, because connecting *was* the work.

The claim worth keeping is the ratio, and a ratio can be asserted even when the numbers cannot:

```console runnable
$ cd /home/learner/lab/pool && pgbench -n -T 2 -c 4 -j 2 -S "host=127.0.0.1 port=6271 dbname=bench user=learner" 2>&1 | grep -oE "^tps = [0-9]+" > t-keep.txt && pgbench -n -T 2 -c 4 -j 2 -S -C "host=127.0.0.1 port=6271 dbname=bench user=learner" 2>&1 | grep -oE "^tps = [0-9]+" > t-new.txt && python3 -c "k=int(open('t-keep.txt').read().split()[2]); n=int(open('t-new.txt').read().split()[2]); print('reusing one connection is more than ten times faster:', k > 10*n); print('more than twenty times:', k > 20*n); print('more than a thousand times:', k > 1000*n)"
reusing one connection is more than ten times faster: True
more than twenty times: True
more than a thousand times: False
```

More than twenty times, and nowhere near a thousand. On this machine, over a loopback socket, with trust authentication and a tiny database entirely in cache, reusing a connection makes a trivial read-only transaction some tens of times cheaper. A real deployment makes the gap wider in both directions: a network between client and server adds a round trip to every connection, and SCRAM authentication adds several, while a query that does real work makes the setup a smaller share of the total.

## What a pool too large cannot even do

The arithmetic of the ceiling is not advice, it is a wall. Thirty-two `pgbench` clients against a server that allows thirty:

```console runnable
$ cd /home/learner/lab/pool && pgbench -n -T 2 -c 32 -j 4 -S "host=127.0.0.1 port=6271 dbname=bench user=learner" 2>&1 | grep -E "FATAL|could not create" | head -2 | sed -E "s/client [0-9]+/client N/" 
pgbench: error: connection to server at "127.0.0.1", port 6271 failed: FATAL:  sorry, too many clients already
pgbench: error: could not create connection for client N
```

`pgbench` gives up on the client it could not connect, and the run never starts. An application pool does the same thing less visibly: it fails the requests that arrive after the pool is full, with exactly this message, and the stack trace points at the database.

The tempting fix is to raise `max_connections`. It is not free, and the cost is visible without restarting anything, because a postmaster asked `-C shared_memory_size` computes the answer and exits:

```console runnable
$ cd /home/learner/lab/pool && for N in 30 100 500 2000; do printf "max_connections=%-5s shared_memory_size %s MB\n" "$N" "$(/usr/lib/postgresql/18/bin/postgres -D m -C shared_memory_size -c max_connections=$N)"; done
max_connections=30    shared_memory_size 145 MB
max_connections=100   shared_memory_size 150 MB
max_connections=500   shared_memory_size 172 MB
max_connections=2000  shared_memory_size 240 MB
```

Thirty slots cost 145 MB of shared memory; two thousand cost 240 MB. Ninety-five megabytes for 1970 extra slots is about fifty kilobytes each, which sounds cheap, and the shared memory is the part that *is* cheap. The expensive part is private:

```console runnable
$ cd /home/learner/lab/pool && nproc && python3 pool.py rss
4
a backend that has just started costs over 8 MB  True
and under 40 MB                                  True
reading the catalogue made it grow               True
counting two million rows made it grow again     True
and none of that growth reached 10 MB            True
```

Four cores, and a backend that has just started holds somewhere between 8 and 40 MB of resident memory, most of it shared pages from the postmaster rather than its own. Reading the catalogue grows it; counting two million rows grows it again; neither growth reaches ten megabytes. That is a backend doing nothing interesting. A backend running a sort or a hash join allocates up to `work_mem` per operation, and a backend that has touched a lot of catalogue allocates caches it never frees. Two thousand of those is not a shared-memory problem, it is a machine that has run out of memory, and before that it is a machine whose scheduler is doing nothing but context switching between processes that are all waiting.

## A pool, in twenty-five lines

There is nothing clever in it. A deque of open connections, a lock so that two threads cannot take the same one, and a semaphore so that a borrower waits when none are free:

```console runnable
$ cd /home/learner/lab/pool && sed -n "9,33p" pool.py
class Pool:
    """The whole idea, in four fields and two methods."""

    def __init__(self, size, dsn=SERVER, name="pool"):
        self.free = collections.deque(
            psycopg.connect(dsn + " application_name=" + name) for _ in range(size)
        )
        self.lock = threading.Lock()
        self.room = threading.Semaphore(size)

    def run(self, fn):
        self.room.acquire()
        with self.lock:
            c = self.free.popleft()
        try:
            return fn(c)
        finally:
            c.rollback()
            with self.lock:
                self.free.append(c)
            self.room.release()

    def close(self):
        for c in self.free:
            c.close()
```

`run` is the whole interface: take a connection, give it to a function, and put it back whatever happens. The `c.rollback()` in the `finally` block is the first thing a real pool does and the first thing a naive one forgets - a connection returned in the middle of a transaction is a connection that holds locks and a snapshot, and the next borrower inherits both.

The rest of `pool.py` is measurements built on this class, each a subcommand.

## The queue the size creates

A pool does not make work faster. It makes work wait in a different place. Eight units of work, each a second of doing nothing at all, through pools of four different sizes:

```console runnable
$ cd /home/learner/lab/pool && for K in 8 4 2 1; do python3 pool.py queue 8 $K; done
 8 units of one second through a pool of 8  took 1 s
 8 units of one second through a pool of 4  took 2 s
 8 units of one second through a pool of 2  took 4 s
 8 units of one second through a pool of 1  took 8 s
```

Eight seconds of work through eight connections takes one second; through one connection it takes eight. The arithmetic is exact because `pg_sleep` is exact, and it is the whole of pool sizing: the time to drain N units of work each taking L seconds through a pool of K is `N * L / K`, plus whatever the work itself contends over. Turned round, the pool size you need to keep up with a rate of R units per second each lasting L seconds is `R * L`. That is the useful form, because R and L are things you can measure in production and the client count is not.

This is why sizing from the client count is wrong. A thousand application threads that each spend a millisecond per second talking to the database need a pool of one. Four threads that each hold a connection for half of every second need a pool of two.

## What the server sees instead

Sixteen units of work through a pool of four, each reporting which server process served it:

```console runnable
$ cd /home/learner/lab/pool && python3 pool.py census 16 4
units of work 16  distinct server processes 4
```

Four. Sixteen pieces of work, four server processes, and the server never knew there were sixteen of anything. Double the work and nothing about the server changes:

```console runnable
$ cd /home/learner/lab/pool && N=$(grep -c "connection ready" a.log) && python3 pool.py census 32 4 && printf "connections the server logged while that ran: %s\n" "$(( $(grep -c "connection ready" a.log) - N ))"
units of work 32  distinct server processes 4
connections the server logged while that ran: 4
```

Thirty-two units of work, still four processes, and the server logged exactly four connections while that ran - the four the pool opened at the start. This is the trade a pool makes: the client-side concurrency is whatever the application wants, and the server-side concurrency is a number you chose.

## What comes back with a connection

Here is the part that breaks applications. A connection is a session, and a session accumulates state. Handing it back to the pool does not clear any of it. Six different kinds of state, set on one connection, then read back:

```console runnable
$ cd /home/learner/lab/pool && python3 pool.py state
after the work     search_path nosuch, public  statement_timeout 7s   temp 1 prepared 1 advisory 1 listening 1
after discard all  search_path "$user", public statement_timeout 0    temp 0 prepared 0 advisory 0 listening 0
```

Every one of them survived: a changed `search_path`, a `statement_timeout`, a temporary table, a prepared statement, an advisory lock, and a `LISTEN` registration. A borrower that sets `search_path` to reach its own schema and gives the connection back has changed which tables the *next* borrower sees. An advisory lock left behind is held until the connection closes, which for a pooled connection may be never.

The second line is the same six after one statement: **`DISCARD ALL`**. It resets the session to the state a fresh connection would have - `search_path` back to `"$user", public`, every setting back to its default, temporary tables dropped, prepared statements deallocated, advisory locks released, channels unlistened. It is one round trip, and it is what a pool must run on return unless it knows exactly what the borrower did.

## What nothing resets

Two things `DISCARD ALL` cannot help with. The first is time: a connection that is borrowed and never given back holds whatever it holds forever, and the server's defaults do not interrupt it:

```console runnable
$ cd /home/learner/lab/pool && psql -w -c "select name, setting, unit from pg_settings where name in ('statement_timeout','transaction_timeout','idle_in_transaction_session_timeout','idle_session_timeout') order by name" "host=127.0.0.1 port=6271 dbname=postgres user=learner"
                name                 | setting | unit 
-------------------------------------+---------+------
 idle_in_transaction_session_timeout | 0       | ms
 idle_session_timeout                | 0       | ms
 statement_timeout                   | 0       | ms
 transaction_timeout                 | 0       | ms
(4 rows)
```

All four are 0, meaning off. `statement_timeout` bounds one statement, `transaction_timeout` bounds a whole transaction, `idle_in_transaction_session_timeout` kills a session sitting inside an open transaction, and `idle_session_timeout` kills one sitting outside any transaction. An application with a pool should set the first three and leave the fourth alone, because killing idle sessions is exactly what a pool does not want.

The second is what an abandoned transaction does to the rest of the cluster:

```console runnable
$ cd /home/learner/lab/pool && python3 pool.py horizon
read committed   state idle in transaction  holds back the horizon False
repeatable read  state idle in transaction  holds back the horizon True
```

A session idle inside a `read committed` transaction holds no snapshot, because `read committed` takes a new one per statement and releases it at the end. The same session in `repeatable read` holds one, and a held snapshot holds back the cluster's horizon: no `VACUUM` anywhere can remove a row version that this session might still be entitled to see. A pool that returns connections without rolling back, running at `repeatable read`, is a table-bloat generator, and the only symptom is that `VACUUM` stops reclaiming anything.

## What the driver gives you

psycopg does not pool in its main package:

```console runnable
$ cd /home/learner/lab/pool && python3 -c "import psycopg; print('psycopg', psycopg.__version__)" && python3 -c "import psycopg_pool" 2>&1 | tail -1 && python3 -c "import psycopg.rows, psycopg.conninfo; print('what is in the package:', 'pool' in dir(psycopg))"
psycopg 3.3.2
ModuleNotFoundError: No module named 'psycopg_pool'
what is in the package: False
```

The pool is `psycopg_pool`, a separate distribution with its own release cycle, and it is not installed here, which is why this lesson wrote its own. What `psycopg_pool` adds over the twenty-five lines above is worth knowing even without it: a minimum and maximum size with connections opened on demand, a background thread that replaces connections that have died, a `max_lifetime` so that connections do not outlive a failover, a `reset` hook that runs on return, and a wait timeout so that a borrower fails fast instead of blocking forever. Every one of those is a thing the naive version gets wrong.

## A pooler in front of the server

The other place a pool can live is outside the application entirely, as a process that speaks the PostgreSQL protocol on one side and holds server connections on the other. This image has one:

```console runnable
$ cd /home/learner/lab/pool && pgbouncer --version | head -1 && cat bouncer.ini
PgBouncer 1.25.1
[databases]
postgres = host=127.0.0.1 port=6271 dbname=postgres
tight = host=127.0.0.1 port=6271 dbname=postgres pool_size=1
sessionwise = host=127.0.0.1 port=6271 dbname=postgres pool_mode=session pool_size=2

[pgbouncer]
listen_addr = 127.0.0.1
listen_port = 6272
unix_socket_dir = /home/learner/lab/pool
auth_type = trust
auth_file = /home/learner/lab/pool/userlist.txt
pool_mode = transaction
default_pool_size = 4
max_client_conn = 50
admin_users = learner
stats_users = learner
logfile = /home/learner/lab/pool/bouncer.log
pidfile = /home/learner/lab/pool/bouncer.pid
```

The `[databases]` section maps a name a client asks for to a server to reach, and may override pool settings per entry. Three entries point at the same cluster: `postgres` with the defaults, `tight` with a pool of one, and `sessionwise` with session pooling and a pool of two. The `[pgbouncer]` section is the pooler itself - which address to listen on, where the user list is, and `pool_mode = transaction`, which is the choice the rest of this section is about.

Started, it is indistinguishable from the server to a client that does not look closely:

```console runnable
$ cd /home/learner/lab/pool && pgbouncer -d bouncer.ini && sleep 2 && psql -w -c "select current_setting('cluster_name') as reached, current_setting('port') as its_port, inet_server_port() as the_port_i_asked_for" "host=127.0.0.1 port=6272 dbname=postgres user=learner"
 reached | its_port | the_port_i_asked_for 
---------+----------+----------------------
 pool    | 6271     |                 6271
(1 row)
```

The client asked for port 6272 and `inet_server_port()` says 6271, because the function reports the port of the connection *the backend* has, and the backend's connection came from the pooler. `cluster_name` confirms it is the same cluster. A client has no way to tell from SQL that it is not talking to the server directly, which is the point and also the danger.

Twenty clients, each holding a connection to the pooler and each doing a third of a second of work at the same time:

```console runnable
$ cd /home/learner/lab/pool && python3 -c "import psycopg, threading; cs=[psycopg.connect('host=127.0.0.1 port=6272 dbname=postgres user=learner', autocommit=True) for _ in range(20)]; r=[]; ts=[threading.Thread(target=lambda c=c: r.append(c.execute('select pg_backend_pid() from pg_sleep(0.3)').fetchone()[0])) for c in cs]; [t.start() for t in ts]; [t.join() for t in ts]; print('clients', len(cs), ' units of work', len(r), ' distinct server processes', len(set(r))); [c.close() for c in cs]"
clients 20  units of work 20  distinct server processes 4
```

Twenty clients, twenty units of work, four server processes. The pooler accepted twenty connections and multiplexed them onto `default_pool_size` server connections, queueing the rest. From the server's side:

```console runnable
$ cd /home/learner/lab/pool && psql -Atw -c "select count(*) as backends, count(*) filter (where state = 'idle') as idle from pg_stat_activity where datname = 'postgres' and application_name = ''" "host=127.0.0.1 port=6271 dbname=postgres user=learner"
4|4
```

Four backends, all idle. The server's view of a twenty-client application is four connections that are usually doing nothing.

## What the pooler says about itself

The pooler has an admin database, reachable with `dbname=pgbouncer`, which answers `SHOW` commands rather than SQL:

```console runnable
$ cd /home/learner/lab/pool && psql -Aw -F"|" -c "show pools" "host=127.0.0.1 port=6272 dbname=pgbouncer user=learner" | head -1 | tr "|" " " && psql -Atw -F"|" -c "show pools" "host=127.0.0.1 port=6272 dbname=pgbouncer user=learner" | awk -F"|" '{printf "%-12s %-10s cl_active %s cl_waiting %s sv_active %s sv_idle %s sv_used %s mode %s\n", $1, $2, $3, $4, $7, $10, $11, $16}'
database user cl_active cl_waiting cl_active_cancel_req cl_waiting_cancel_req sv_active sv_active_cancel sv_being_canceled sv_idle sv_used sv_tested sv_login maxwait maxwait_us pool_mode load_balance_hosts
pgbouncer    pgbouncer  cl_active 1 cl_waiting 0 sv_active 0 sv_idle 0 sv_used 0 mode statement
postgres     learner    cl_active 0 cl_waiting 0 sv_active 0 sv_idle 4 sv_used 0 mode transaction
```

Seventeen columns. The ones to read are `cl_active` and `cl_waiting`, clients served and clients queued, against `sv_active`, `sv_idle` and `sv_used`, server connections working, free, and free-but-not-yet-reset. Four idle servers and no waiting clients is a pool that has settled. `cl_waiting` climbing is the signal that the pool is too small; `maxwait` is how long the client at the front of the queue has been there, and it is the number to alert on.

The databases as the pooler sees them, with the per-entry overrides visible:

```console runnable
$ cd /home/learner/lab/pool && psql -Atw -F"|" -c "show databases" "host=127.0.0.1 port=6272 dbname=pgbouncer user=learner" | awk -F"|" '{printf "%-12s database %-10s pool_size %-3s pool_mode %s\n", $1, $4, $6, $10}'
pgbouncer    database pgbouncer  pool_size 2   pool_mode statement
postgres     database postgres   pool_size 4   pool_mode 
sessionwise  database postgres   pool_size 2   pool_mode session
tight        database postgres   pool_size 1   pool_mode 
```

`pool_mode` is empty for the two entries that did not override it, which means they use the global setting rather than `transaction` literally. `pgbouncer` itself appears as a database with `pool_mode statement`, which is what the admin console runs in.

The settings that decide the behaviour:

```console runnable
$ cd /home/learner/lab/pool && psql -Atw -F"|" -c "show config" "host=127.0.0.1 port=6272 dbname=pgbouncer user=learner" | awk -F"|" '$1 ~ /^(pool_mode|default_pool_size|min_pool_size|reserve_pool_size|max_client_conn|max_db_connections|server_lifetime|server_idle_timeout|server_reset_query|server_reset_query_always|max_prepared_statements)$/ {printf "%-28s %s\n", $1, $2}'
default_pool_size            4
max_client_conn              50
max_db_connections           0
max_prepared_statements      200
min_pool_size                0
pool_mode                    transaction
reserve_pool_size            0
server_idle_timeout          600
server_lifetime              3600
server_reset_query           DISCARD ALL
server_reset_query_always    0
```

`default_pool_size` 4 is per database and user pair, not per pooler - ten application roles against one database get ten pools of four. `max_client_conn` 50 is the pooler's own ceiling, the number of application connections it will accept. `max_db_connections` 0 means no extra per-database cap beyond the pool sizes. `server_lifetime` 3600 and `server_idle_timeout` 600 are how long a server connection may live and how long it may idle, which together are what makes a pooler survive a failover without help. And **`server_reset_query`** is `DISCARD ALL` - the same statement measured above, which the pooler runs for you, with `server_reset_query_always` 0 meaning it runs it only in session mode, because in transaction mode a server is only ever released at a transaction boundary with nothing left to discard.

## What transaction pooling costs

`pool_mode = transaction` is the mode everybody wants, because it is the one that gets four server connections to serve twenty clients. What it costs is the assumption every client library makes: that a connection is a session you own.

Two clients against the entry whose pool is one server, and then against the entry that pools per session:

```console runnable
$ cd /home/learner/lab/pool && echo "transaction pooling, one server to share" && python3 pool.py leak tight && echo "session pooling, a server each" && python3 pool.py leak sessionwise
transaction pooling, one server to share
  A set a timeout, B reads      7s
  A made a temp table, B reads it yes
  the two clients share a server True
session pooling, a server each
  A set a timeout, B reads      0
  A made a temp table, B reads it relation "t_sessionwise" does not exist
  the two clients share a server False
```

Against `tight`, client A set a `statement_timeout` and **client B read it back**. Client A created a temporary table and **client B selected from it**. The two clients are on the same server process, and they are not the same client - in an application they would be two unrelated requests, possibly for two different users. Against `sessionwise`, in session mode, B sees the default timeout and `relation "t_sessionwise" does not exist`, because B has a server of its own for as long as it stays connected.

This is the trade in one measurement. Transaction pooling gives you the multiplexing; it takes away the session. Anything that spans more than one transaction is unsafe through it: a `SET` outside a transaction, a temporary table, an advisory lock, a `LISTEN`, a `WITH HOLD` cursor, and a server-side prepared statement unless the pooler tracks them for you, which this one does up to `max_prepared_statements`.

## The pooler's own ceiling

A pooler does not remove the ceiling, it moves it:

```console runnable
$ cd /home/learner/lab/pool && python3 pool.py fill learner 6272 60
learner opened 50
connection failed: connection to server at "127.0.0.1", port 6272 failed: FATAL:  no more connections allowed (max_client_conn)
```

Fifty clients, and the fifty-first gets **`no more connections allowed (max_client_conn)`** - a `FATAL` from the pooler, not from PostgreSQL, though a client cannot tell the difference from the error alone. The difference that matters is what fifty costs: fifty idle client connections to the pooler are fifty sockets and a few kilobytes each, where fifty idle connections to the server would have been fifty processes.

And the promise the whole arrangement rests on, checked rather than assumed:

```console runnable
$ cd /home/learner/lab/pool && psql -Atw -F"|" -c "show pools" "host=127.0.0.1 port=6272 dbname=pgbouncer user=learner" | awk -F"|" '$1 != "pgbouncer" {k = ($1 == "postgres") ? 4 : (($1 == "tight") ? 1 : 2); printf "%-12s servers %s  its pool size %s  more than that, ever %s\n", $1, $7 + $10 + $11, k, (($7 + $10 + $11) > k) ? "yes" : "no"}'
postgres     servers 4  its pool size 4  more than that, ever no
sessionwise  servers 2  its pool size 2  more than that, ever no
tight        servers 1  its pool size 1  more than that, ever no
```

Each pool holds server connections up to its configured size and never more. Fifty clients came and went, and three pools of four, two and one held seven server connections between them.

## Clearing up

The pooler, then the cluster, then the folder:

```console runnable
$ cd /home/learner/lab/pool && pkill -x pgbouncer; sleep 1; /usr/lib/postgresql/18/bin/pg_ctl -D a -m fast stop && cd /home/learner/lab && rm -rf pool && pgrep -c -x pgbouncer; ls -d /home/learner/lab/pool 2>&1 | tail -1
waiting for server to shut down.... done
server stopped
0
ls: cannot access '/home/learner/lab/pool': No such file or directory
```

The course cluster is untouched, as always; everything in this lesson lived on ports 6271 and 6272.

```quiz
id: q-po-plain-role-ceiling
question: "A server has `max_connections = 30` and the default `superuser_reserved_connections`. How many connections can an application role with no attributes open?"
options:
  - text: "Twenty-seven, because the three reserved slots are carved out of the thirty rather than added to it."
    correct: true
    explain: "`superuser_reserved_connections` defaults to 3 and is counted inside `max_connections`, so a role without SUPERUSER is refused at 28 with a message naming the reservation."
  - text: "Thirty, because the reservation only applies once the server is already full."
    why: "The reservation is what makes the server full for a plain role. The refusal arrives at 28, not at 31."
  - text: "Thirty-three, because the reserved slots are extra capacity on top of the limit."
    why: "They are carved out of the limit. The postmaster allocates thirty slots in total."
  - text: "It depends on `reserved_connections`, which defaults to 3 as well."
    why: "`reserved_connections` defaults to 0 and reserves slots for roles granted `pg_use_reserved_connections`. The 3 here comes from the superuser reservation."
```

```quiz
id: q-po-size-from-work
question: "An application handles 200 requests a second, and each request holds a database connection for 10 milliseconds. What pool size keeps up?"
options:
  - text: "Two, because the rate times the holding time is the number of connections in use at any moment."
    correct: true
    explain: "200 per second times 0.01 seconds each is 2 connections busy on average. Sizing from the request rate and the holding time is the arithmetic the queue measurement demonstrates."
  - text: "Two hundred, one for each request that might arrive in a second."
    why: "A connection held for 10 ms serves a hundred requests a second on its own. Sizing from the arrival rate alone overshoots by the holding time's reciprocal."
  - text: "As many as the application has threads, since each thread needs its own."
    why: "A thread needs a connection only while it is using one. Sizing from the client count is the mistake the lesson is arguing against."
  - text: "One per core on the database server."
    why: "Core count bounds useful *concurrent CPU work*, not pool size. A pool of 2 here is right whether the server has 4 cores or 40."
```

```quiz
id: q-po-discard-all
question: "What does `DISCARD ALL` do that makes a pool safe to share?"
options:
  - text: "It returns the session to the state a fresh connection would have, dropping temporary tables and prepared statements and releasing advisory locks and listens."
    correct: true
    explain: "The measurement showed six kinds of state surviving a return to the pool and all six cleared by one `DISCARD ALL`, which is also what pgbouncer runs as its `server_reset_query`."
  - text: "It rolls back the open transaction and nothing else."
    why: "A rollback is necessary and is not enough. A committed `SET`, a temporary table and an advisory lock all survive a rollback."
  - text: "It closes the connection and opens a replacement."
    why: "It is one statement on the existing connection, which is the point - it costs a round trip rather than a fork and an authentication."
  - text: "It clears the server's plan cache for every session."
    why: "It affects only the session that runs it. Other sessions' prepared statements and temporary objects are untouched."
```

```quiz
id: q-po-repeatable-read-horizon
question: "Why is a pooled connection left idle inside a `repeatable read` transaction worse than one left idle inside a `read committed` transaction?"
options:
  - text: "It holds a snapshot, so no `VACUUM` anywhere in the cluster can remove row versions it might still see."
    correct: true
    explain: "`backend_xmin` is null for the read-committed session and set for the repeatable-read one, and a held xmin is the cluster's vacuum horizon - the symptom is bloat with no obvious cause."
  - text: "It holds more locks, so other sessions block on its tables."
    why: "Neither session took a lock beyond what `select 1` needs. The difference is the snapshot, not the locks."
  - text: "It consumes more of `max_connections`."
    why: "Both consume exactly one slot. The isolation level does not change the slot count."
  - text: "`read committed` sessions are killed automatically after a timeout and `repeatable read` ones are not."
    why: "`idle_in_transaction_session_timeout` defaults to 0 and applies the same way to both. Nothing is killed automatically here."
```

```quiz
id: q-po-max-connections-cost
question: "Raising `max_connections` from 30 to 2000 added about 95 MB of shared memory. Why is that number misleading as the cost of the change?"
options:
  - text: "Shared memory is the cheap part; each actual backend is a process with its own private memory and its own share of the scheduler."
    correct: true
    explain: "A backend that has just started holds between 8 and 40 MB resident, grows as it touches the catalogue, and allocates up to `work_mem` per sort or hash. Two thousand of those is a memory and scheduling problem, not a shared-memory one."
  - text: "The figure is wrong because the server was not restarted when it was measured."
    why: "It was computed by a postmaster asked `-C shared_memory_size` against a data directory that was never started, which is exactly how to get the right figure without a restart."
  - text: "Shared memory grows non-linearly, so the real figure at 2000 is much larger."
    why: "The measured progression from 145 to 150 to 172 to 240 MB is close to linear in the slot count. The understatement is about private memory, not about this number."
  - text: "Because `max_connections` can be changed with a reload, so the cost is only paid temporarily."
    why: "Its context is `postmaster`, so changing it is a restart. The cost is paid for as long as the setting stands."
```

```quiz
id: q-po-pool-of-one-leak
question: "Through a pooler in transaction mode with a pool of one server, client A ran `set statement_timeout = '7s'` and client B then read `statement_timeout` back. What did B see, and why?"
options:
  - text: "Seven seconds, because both clients are multiplexed onto the same server process and a `SET` outside a transaction outlives the transaction boundary the pooler releases on."
    correct: true
    explain: "Transaction pooling returns the server to the pool at each commit, so session state set by one client is inherited by the next. The same measurement showed B selecting from A's temporary table."
  - text: "Zero, because the pooler isolates clients from each other."
    why: "That is what session mode does, and the measurement against the session-mode entry showed exactly that. Transaction mode does not isolate sessions."
  - text: "An error, because `SET` is rejected in transaction mode."
    why: "It is accepted and applied to whichever server connection happens to be assigned. That it is accepted is the problem."
  - text: "Seven seconds, but only because the pool had not yet run its reset query."
    why: "`server_reset_query_always` is 0, so `DISCARD ALL` is not run in transaction mode at all. There is no pending reset that would have saved B."
```

```quiz
id: q-po-reconnect-labels
question: "Two `pgbench` runs over the same script reported their rate `without initial connection time` and `including reconnection times`. What distinguishes them?"
options:
  - text: "The second was run with `-C`, which makes a new connection for every transaction, so connecting is part of the measured work."
    correct: true
    explain: "Without `-C`, pgbench connects once per client and excludes that setup from the rate. With `-C` the reconnection is the transaction's dominant cost, which is why the label changes."
  - text: "The second connected to a different server over a network."
    why: "Both ran against the same loopback socket on the same cluster. Only the `-C` flag differed."
  - text: "The second used more clients, so its connections overlapped."
    why: "Both used four clients and two threads. The client count was held constant on purpose."
  - text: "The first excluded failed connections from its count and the second included them."
    why: "No connection failed in either run. The labels are about whether connection time is inside the measured interval."
```

```quiz
id: q-po-server-connection-count
question: "Twenty clients connected to a pooler with `default_pool_size = 4` and all did work at once. How many backends did the server have, and what bounds that number?"
options:
  - text: "Four, bounded by the pool size for that database and user pair, with the other sixteen clients queued inside the pooler."
    correct: true
    explain: "`default_pool_size` is per database and user pair, so each such pair gets its own pool of four. The clients that cannot be served wait in the pooler and appear as `cl_waiting`."
  - text: "Twenty, because each client connection is proxied to its own backend."
    why: "That would be a proxy, not a pool. The whole point of the measurement is that the server saw four."
  - text: "Four, bounded by `max_client_conn`."
    why: "`max_client_conn` was 50 and bounds *client* connections to the pooler. The server side is bounded by the pool size."
  - text: "Between four and twenty, depending on how long each client's work took."
    why: "The pool size is a hard cap. Longer work makes clients queue longer, not the pool grow."
```

```quiz
id: q-po-rollback-on-return
question: "A pool's `run` method puts the connection back in a `finally` block and calls `rollback()` first. What goes wrong if the rollback is left out?"
options:
  - text: "A connection returned mid-transaction keeps its locks and its snapshot, and the next borrower inherits both."
    correct: true
    explain: "The next borrower's statements join the previous borrower's open transaction, so its work can be rolled back by somebody else's failure, and the held snapshot blocks vacuuming for as long as the transaction stays open."
  - text: "Nothing, because the connection is closed and reopened when it is borrowed again."
    why: "A pool exists precisely so that the connection is not closed. Whatever state it has is handed to the next borrower."
  - text: "The pool leaks connections, because an unrolled-back connection cannot be reused."
    why: "It can be reused, and that is the problem. It is returned to the deque and handed out in whatever state it was left."
  - text: "The server refuses the next statement until the transaction is committed."
    why: "The server accepts further statements inside the open transaction without complaint. There is no error to alert on."
```

## What to remember

A connection costs a fork, an authentication and a catalogue read before it can answer anything. PostgreSQL 18 tells you its own share: `log_connections = 'all'` writes a `connection ready` line carrying `setup total`, `fork` and `authentication`, a millisecond or two each on an idle machine. The client's share is larger, and the comparison that matters is `pgbench` with and without `-C`: reusing one connection makes a trivial read-only transaction some tens of times cheaper over a loopback socket, and the gap widens with a network and with SCRAM.

The ceiling is `max_connections`, a `postmaster` setting, so changing it is a restart. Two settings carve pieces out of it rather than adding to it: `superuser_reserved_connections`, 3 by default, and `reserved_connections`, 0 by default, for roles granted `pg_use_reserved_connections`. A superuser gets all of `max_connections`; an ordinary application role gets `max_connections` minus both reservations, and that smaller number is the one to size a pool against.

The two refusals are different and arrive at different points. `sorry, too many clients already` comes from the postmaster before anything is forked. `remaining connection slots are reserved for roles with the SUPERUSER attribute` comes after authentication, which is why a server at its limit logs one more `connection authorized` than `connection ready`.

Raising `max_connections` looks cheap and is not. A postmaster asked `-C shared_memory_size` against a data directory it is not running will compute the figure without a restart: thirty slots cost about 145 MB and two thousand about 240 MB, roughly fifty kilobytes a slot. The expensive half is private: a backend that has just started holds tens of megabytes resident, grows as it touches the catalogue, and allocates up to `work_mem` per sort or hash. Two thousand backends is a memory problem and a scheduling problem long before it is a shared-memory problem.

A pool is a deque of open connections, a lock so two threads cannot take the same one, and a semaphore so a borrower waits when none are free. The one line a naive version forgets is the rollback on return: a connection given back mid-transaction carries its locks and its snapshot to the next borrower.

Size the pool from the work, not from the client count. The time to drain N units of work each lasting L through a pool of K is `N * L / K`; turned round, keeping up with R units a second each lasting L needs a pool of about `R * L`. Two hundred requests a second holding a connection for ten milliseconds need a pool of two. A thousand application threads that each use a millisecond a second need a pool of one. Four threads that each hold a connection half the time need two.

Sixteen units of work through a pool of four reach four server processes, and thirty-two reach the same four: the client-side concurrency is whatever the application wants and the server-side concurrency is the number you chose. The pool opens its connections once, which the server's own log confirms.

Everything a borrower did to a connection is still there when the next one takes it: `search_path`, every `SET`, temporary tables, prepared statements, advisory locks, and `LISTEN` registrations all survive. `DISCARD ALL` clears all six in one round trip, and it is what a pool must run on return unless it knows exactly what the borrower did.

Two things `DISCARD ALL` cannot fix. Time: `statement_timeout`, `transaction_timeout`, `idle_in_transaction_session_timeout` and `idle_session_timeout` are all 0 by default, and an application with a pool should set the first three and leave the fourth alone. And the vacuum horizon: a session idle inside a `read committed` transaction holds no snapshot, but the same session in `repeatable read` holds one, and a held snapshot stops `VACUUM` reclaiming anywhere in the cluster. The only symptom is bloat.

psycopg's pool is `psycopg_pool`, a separate distribution. What it adds over a hand-rolled one is the part a hand-rolled one gets wrong: a minimum and maximum size, replacement of dead connections, a `max_lifetime` so connections do not outlive a failover, a reset hook, and a wait timeout so a borrower fails fast instead of blocking forever.

A pooler outside the application speaks the protocol on one side and holds server connections on the other. From SQL a client cannot tell: `inet_server_port()` reports the server's port, not the one the client dialled. `default_pool_size` is per database and user pair, `max_client_conn` is the pooler's own ceiling, and `server_reset_query` is `DISCARD ALL` with `server_reset_query_always` 0, meaning it runs only in session mode because a transaction-mode server is released at a boundary with nothing left to discard.

Transaction pooling is what gets four server connections to serve twenty clients, and it takes away the session. Two unrelated clients sharing one server see each other's `SET` and each other's temporary tables. Anything that spans more than one transaction is unsafe through it: a `SET` outside a transaction, a temporary table, an advisory lock, a `LISTEN`, a `WITH HOLD` cursor, and server-side prepared statements beyond what the pooler tracks. Session pooling keeps the session and gives up most of the multiplexing.

## Practical tasks

```task
id: po-t1
title: "The ceiling, and what one connection costs"
folder: /home/learner/lab/po-t1
timeout: 300
setup: |
  set -e
  B=/usr/lib/postgresql/18/bin
  W=/home/learner/lab/po-t1
  if [ -d $W/a ]; then $B/pg_ctl -D $W/a -m immediate stop > /dev/null 2>&1 || true; fi
  rm -rf $W
  mkdir -p $W
  cd $W
  $B/initdb -D a -U learner --auth=trust -E UTF8 --no-sync > a-initdb.log 2>&1
  $B/initdb -D m -U learner --auth=trust -E UTF8 --no-sync > m-initdb.log 2>&1
  printf '%s\n' "port = 6281" "listen_addresses = '127.0.0.1'" "unix_socket_directories = '$W'" "fsync = off" "cluster_name = 'ceiling'" "max_connections = 20" "log_connections = 'all'" "log_disconnections = on" "log_line_prefix = '%m [%p] %q%u@%d app=%a '" >> a/postgresql.conf
  $B/pg_ctl -D a -l a.log -w start > /dev/null
  psql -w -X -q -c "create database bench" "host=127.0.0.1 port=6281 dbname=postgres user=learner"
  psql -w -X -q -c "create role app login password 'labpass'" "host=127.0.0.1 port=6281 dbname=postgres user=learner"
  pgbench -i -q -s 2 "host=127.0.0.1 port=6281 dbname=bench user=learner" > /dev/null 2>&1
  cat > fill.py <<'PYEOF'
  import subprocess, sys
  import psycopg
  user, port, limit = sys.argv[1], sys.argv[2], int(sys.argv[3])
  cs = []
  try:
      for _ in range(limit):
          cs.append(psycopg.connect("host=127.0.0.1 port=%s dbname=postgres user=%s" % (port, user)))
      print("opened all %s" % limit)
  except Exception as e:
      print("%s opened %s" % (user, len(cs)))
      print(str(e).strip().split("\n")[0])
  for c in cs:
      c.close()
  PYEOF
  cat > rss.py <<'PYEOF'
  import subprocess
  import psycopg
  c = psycopg.connect("host=127.0.0.1 port=6281 dbname=postgres user=learner")
  p = c.execute("select pg_backend_pid()").fetchone()[0]
  read = lambda: int(subprocess.run(["ps", "-o", "rss=", "-p", str(p)], capture_output=True, text=True).stdout.strip())
  fresh = read()
  c.execute("select count(*) from pg_class")
  warm = read()
  c.execute("select count(*) from generate_series(1, 2000000)")
  busy = read()
  print("a backend that has just started costs over 8 MB  %s" % (fresh > 8 * 1024))
  print("and under 40 MB                                  %s" % (fresh < 40 * 1024))
  print("reading the catalogue made it grow               %s" % (warm > fresh))
  print("counting two million rows made it grow again     %s" % (busy > warm))
  c.close()
  PYEOF
  chmod 644 fill.py rss.py
goal: |
  A cluster is running on port 6281 with max_connections deliberately low at 20, logging every connection and disconnection with the user and the application name in the prefix, beside a role app with no attributes, a bench database holding pgbench's tables at scale 2, and a second data directory m that is never started. Two helpers are already written: fill.py opens connections as a given user until the server refuses, and rss.py reports what one backend costs. Establish the ceiling, what a plain role gets out of it, and what a connection costs on both sides of the socket.
  ceiling.txt: the three settings with their contexts, then how many connections a superuser can take and the refusal that stops it, then the same for app, then the arithmetic as one number out of pg_settings.
  cost.txt: the three log lines of one named connection with the timings and the session time and the client port masked, then the last three connection ready lines, then the two refusals counted in the log and whether every authorized connection also became ready.
  bench.txt: pgbench over four clients with its numbers masked, then the same with a connection per transaction, then the ratio as three claims that hold rather than as figures, then more clients than the server allows.
  memory.txt: shared_memory_size at four values of max_connections asked of the data directory that is not running, then the core count and what one backend's resident memory does as it works.
hints:
  - 'pg_settings carries the context column, which says whether a setting needs a restart or only a reload.'
  - 'fill.py takes a user, a port and a limit; PGPASSWORD is how app gets its password in.'
  - 'Mask the varying parts of the log before writing them: the timestamp, the bracketed PID, the three setup timings, the session time and the client port.'
  - 'pgbench -C makes a new connection for every transaction, and the rate line says so in its own words.'
  - 'A ratio can be asserted when the numbers cannot: capture both tps figures and compare them with a multiplier.'
  - 'A postmaster asked -C shared_memory_size computes the answer and exits, but only against a data directory nothing is running.'
solution: |
  cd /home/learner/lab/po-t1
  W=/home/learner/lab/po-t1
  A="host=127.0.0.1 port=6281 dbname=postgres user=learner"
  BE="host=127.0.0.1 port=6281 dbname=bench user=learner"
  echo "=== the three settings that fix the ceiling" > $W/ceiling.txt
  psql -w -c "select name, setting, context from pg_settings where name in ('max_connections','superuser_reserved_connections','reserved_connections') order by name" "$A" >> $W/ceiling.txt
  echo "--- what a superuser can take" >> $W/ceiling.txt
  python3 fill.py learner 6281 30 >> $W/ceiling.txt
  echo "--- and what a role with no attributes can take" >> $W/ceiling.txt
  PGPASSWORD=labpass python3 fill.py app 6281 30 >> $W/ceiling.txt
  echo "--- the arithmetic" >> $W/ceiling.txt
  psql -Atw -c "select current_setting('max_connections')::int - current_setting('superuser_reserved_connections')::int - current_setting('reserved_connections')::int as a_plain_role_gets" "$A" >> $W/ceiling.txt
  echo "=== the three lines of one connection" > $W/cost.txt
  psql -Atw -c "select 1" "$A application_name=one-off" > /dev/null
  sleep 1
  grep "one-off" $W/a.log | sed -E "s/^[0-9-]+ [0-9:.]+ [A-Z]+/TIME/; s/\[[0-9]+\]/[PID]/; s/total=[0-9.]+ ms, fork=[0-9.]+ ms, authentication=[0-9.]+ ms/total=N ms, fork=N ms, authentication=N ms/; s/session time: [0-9:.]+/session time: H:MM:SS.mmm/; s/port=[0-9]+/port=NNNNN/" >> $W/cost.txt
  echo "--- what the server says its own setup cost" >> $W/cost.txt
  grep "connection ready" $W/a.log | tail -3 | sed -E "s/^[0-9-]+ [0-9:.]+ [A-Z]+/TIME/; s/\[[0-9]+\]/[PID]/; s/total=[0-9.]+ ms, fork=[0-9.]+ ms, authentication=[0-9.]+ ms/total=N ms, fork=N ms, authentication=N ms/" >> $W/cost.txt
  echo "--- and the two refusals it logged" >> $W/cost.txt
  printf "turned away for want of a slot %s  turned away by the reservation %s\n" "$(grep -c 'sorry, too many clients already' $W/a.log)" "$(grep -c 'reserved for roles with the SUPERUSER' $W/a.log)" >> $W/cost.txt
  printf "every connection that was authorized also became ready: %s\n" "$(if [ "$(grep -c 'connection authorized' $W/a.log)" = "$(grep -c 'connection ready' $W/a.log)" ]; then echo yes; else echo no; fi)" >> $W/cost.txt
  echo "=== keeping a connection against making one" > $W/bench.txt
  pgbench -n -T 2 -c 4 -j 2 -S "$BE" 2>&1 | grep -E "^(tps|latency)" | sed -E "s/= [0-9.]+ ms/= N ms/; s/= [0-9.]+ \(/= N (/" >> $W/bench.txt
  echo "--- a new connection for every transaction" >> $W/bench.txt
  pgbench -n -T 2 -c 4 -j 2 -S -C "$BE" 2>&1 | grep -E "^(tps|latency)" | sed -E "s/= [0-9.]+ ms/= N ms/; s/= [0-9.]+ \(/= N (/" >> $W/bench.txt
  echo "--- and the ratio, as a claim that holds" >> $W/bench.txt
  pgbench -n -T 2 -c 4 -j 2 -S "$BE" 2>&1 | grep -oE "^tps = [0-9]+" > $W/t-keep.out
  pgbench -n -T 2 -c 4 -j 2 -S -C "$BE" 2>&1 | grep -oE "^tps = [0-9]+" > $W/t-new.out
  python3 -c "k=int(open('t-keep.out').read().split()[2]); n=int(open('t-new.out').read().split()[2]); print('more than ten times faster:', k > 10*n); print('more than twenty times:', k > 20*n); print('more than a thousand times:', k > 1000*n)" >> $W/bench.txt
  echo "--- more clients than the server allows" >> $W/bench.txt
  pgbench -n -T 2 -c 24 -j 4 -S "$BE" 2>&1 | grep -E "FATAL|could not create" | head -2 | sed -E "s/client [0-9]+/client N/" >> $W/bench.txt
  echo "=== what raising the ceiling costs" > $W/memory.txt
  for N in 20 100 500 2000; do printf "max_connections=%-5s shared_memory_size %s MB\n" "$N" "$(/usr/lib/postgresql/18/bin/postgres -D m -C shared_memory_size -c max_connections=$N)" >> $W/memory.txt; done
  echo "--- and what the expensive half is" >> $W/memory.txt
  printf "cores %s\n" "$(nproc)" >> $W/memory.txt
  python3 rss.py >> $W/memory.txt
  cd $W
  for F in ceiling.txt cost.txt bench.txt memory.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' ceiling.txt cost.txt bench.txt memory.txt
  ls -1 ceiling.txt cost.txt bench.txt memory.txt
checks:
  - name: "the ceiling and who gets how much of it"
    run: cd /home/learner/lab/po-t1 && test -s ceiling.txt && cat ceiling.txt
    expect: |
      === the three settings that fix the ceiling
                    name              | setting |  context
      --------------------------------+---------+------------
       max_connections                | 20      | postmaster
       reserved_connections           | 0       | postmaster
       superuser_reserved_connections | 3       | postmaster
      (3 rows)
      
      --- what a superuser can take
      learner opened 20
      connection failed: connection to server at "127.0.0.1", port 6281 failed: FATAL:  sorry, too many clients already
      --- and what a role with no attributes can take
      app opened 17
      connection failed: connection to server at "127.0.0.1", port 6281 failed: FATAL:  remaining connection slots are reserved for roles with the SUPERUSER attribute
      --- the arithmetic
      17
  - name: "what one connection cost, in the server own words"
    run: cd /home/learner/lab/po-t1 && test -s cost.txt && cat cost.txt
    expect: |
      === the three lines of one connection
      TIME [PID] learner@postgres app=[unknown] LOG:  connection authorized: user=learner database=postgres application_name=one-off
      TIME [PID] learner@postgres app=one-off LOG:  connection ready: setup total=N ms, fork=N ms, authentication=N ms
      TIME [PID] learner@postgres app=one-off LOG:  disconnection: session time: H:MM:SS.mmm user=learner database=postgres host=127.0.0.1 port=NNNNN
      --- what the server says its own setup cost
      TIME [PID] app@postgres app=[unknown] LOG:  connection ready: setup total=N ms, fork=N ms, authentication=N ms
      TIME [PID] learner@postgres app=psql LOG:  connection ready: setup total=N ms, fork=N ms, authentication=N ms
      TIME [PID] learner@postgres app=one-off LOG:  connection ready: setup total=N ms, fork=N ms, authentication=N ms
      --- and the two refusals it logged
      turned away for want of a slot 1  turned away by the reservation 1
      every connection that was authorized also became ready: no
  - name: "keeping a connection against making one"
    run: cd /home/learner/lab/po-t1 && test -s bench.txt && cat bench.txt
    expect: |
      === keeping a connection against making one
      latency average = N ms
      tps = N (without initial connection time)
      --- a new connection for every transaction
      latency average = N ms
      tps = N (including reconnection times)
      --- and the ratio, as a claim that holds
      more than ten times faster: True
      more than twenty times: True
      more than a thousand times: False
      --- more clients than the server allows
      pgbench: error: connection to server at "127.0.0.1", port 6281 failed: FATAL:  sorry, too many clients already
      pgbench: error: could not create connection for client N
  - name: "what raising the ceiling would cost"
    run: cd /home/learner/lab/po-t1 && test -s memory.txt && cat memory.txt
    expect: |
      === what raising the ceiling costs
      max_connections=20    shared_memory_size 144 MB
      max_connections=100   shared_memory_size 150 MB
      max_connections=500   shared_memory_size 172 MB
      max_connections=2000  shared_memory_size 240 MB
      --- and what the expensive half is
      cores 4
      a backend that has just started costs over 8 MB  True
      and under 40 MB                                  True
      reading the catalogue made it grow               True
      counting two million rows made it grow again     True
```

```task
id: po-t2
title: "A pool of your own, and what comes back with a connection"
folder: /home/learner/lab/po-t2
timeout: 300
setup: |
  set -e
  B=/usr/lib/postgresql/18/bin
  W=/home/learner/lab/po-t2
  if [ -d $W/a ]; then $B/pg_ctl -D $W/a -m immediate stop > /dev/null 2>&1 || true; fi
  rm -rf $W
  mkdir -p $W
  cd $W
  $B/initdb -D a -U learner --auth=trust -E UTF8 --no-sync > a-initdb.log 2>&1
  printf '%s\n' "port = 6282" "listen_addresses = '127.0.0.1'" "unix_socket_directories = '$W'" "fsync = off" "cluster_name = 'pooled'" "max_connections = 30" "log_connections = 'all'" "log_disconnections = on" "log_line_prefix = '%m [%p] %q%u@%d app=%a '" >> a/postgresql.conf
  $B/pg_ctl -D a -l a.log -w start > /dev/null
  cat > pool.py <<'PYEOF'
  import collections, sys, threading, time
  import psycopg
  
  SERVER = "host=127.0.0.1 port=6282 dbname=postgres user=learner"
  
  
  class Pool:
      """A pool is a deque, a lock and a semaphore."""
  
      def __init__(self, size):
          self.free = collections.deque(
              psycopg.connect(SERVER + " application_name=pool") for _ in range(size)
          )
          self.lock = threading.Lock()
          self.room = threading.Semaphore(size)
  
      def run(self, fn):
          self.room.acquire()
          with self.lock:
              c = self.free.popleft()
          try:
              return fn(c)
          finally:
              c.rollback()
              with self.lock:
                  self.free.append(c)
              self.room.release()
  
      def close(self):
          for c in self.free:
              c.close()
  
  
  def spread(pool, n, fn):
      out = []
      ts = [threading.Thread(target=lambda: out.append(pool.run(fn))) for _ in range(n)]
      for t in ts:
          t.start()
      for t in ts:
          t.join()
      return out
  
  
  def queue(n, k):
      p = Pool(k)
      s = time.time()
      spread(p, n, lambda c: c.execute("select pg_sleep(1)"))
      print("%2d units of one second through a pool of %-2d took %d s" % (n, k, round(time.time() - s)))
      p.close()
  
  
  def census(n, k):
      p = Pool(k)
      pids = spread(p, n, lambda c: c.execute("select pg_backend_pid()").fetchone()[0])
      print("units of work %s  distinct server processes %s" % (len(pids), len(set(pids))))
      p.close()
  
  
  def state():
      c = psycopg.connect(SERVER, autocommit=True)
      c.execute("set search_path = nosuch, public")
      c.execute("set statement_timeout = '7s'")
      c.execute("create temp table leftover(x int)")
      c.execute("prepare p as select 1")
      c.execute("select pg_advisory_lock(42)")
      c.execute("listen channel_one")
      q = """select current_setting('search_path'), current_setting('statement_timeout'),
                    (select count(*) from pg_class where relname = 'leftover'),
                    (select count(*) from pg_prepared_statements),
                    (select count(*) from pg_locks where locktype = 'advisory'),
                    (select count(*) from pg_listening_channels())"""
      for label in ("after the work", "after discard all"):
          r = c.execute(q).fetchone()
          print("%-18s search_path %-15s statement_timeout %-4s temp %s prepared %s advisory %s listening %s" % ((label,) + r))
          c.execute("discard all")
      c.close()
  
  
  def horizon():
      w = psycopg.connect(SERVER, autocommit=True)
      for iso in ("read committed", "repeatable read"):
          h = psycopg.connect(SERVER)
          h.execute("set transaction isolation level " + iso)
          h.execute("select 1")
          r = w.execute(
              "select state, backend_xmin is not null from pg_stat_activity where pid = %s",
              (h.info.backend_pid,),
          ).fetchone()
          print("%-16s state %-20s holds back the horizon %s" % ((iso,) + r))
          h.rollback()
          h.close()
      w.close()
  
  
  if __name__ == "__main__":
      a = sys.argv[1:]
      {"queue": lambda: queue(int(a[1]), int(a[2])),
       "census": lambda: census(int(a[1]), int(a[2])),
       "state": state, "horizon": horizon}[a[0]]()
  PYEOF
  chmod 644 pool.py
goal: |
  A cluster is running on port 6282 logging every connection, and pool.py is already written: a Pool class of a deque, a lock and a semaphore, with four subcommands over it - queue, census, state and horizon. Read the class, measure the queue a size creates, show the server what a pool does to its connection count, and then find everything a returned connection still carries.
  pool.txt: the class itself out of the file, from its first line to the function after it, with the lines in the class and the lines in the whole file counted.
  queue.txt: eight units of one second through pools of eight, four, two and one, then the sizing arithmetic worked for three different shapes of load.
  census.txt: sixteen and then thirty-two units of work through a pool of four with the distinct server processes each reached, then how many connections the server logged while both ran, then eight units of the same work with no pool at all.
  state.txt: six kinds of session state read back after the work and again after one discard all, then the four timeouts that bound a session and their defaults, then what an idle transaction holds at two isolation levels.
hints:
  - 'sed can print a range between two patterns, and dropping its last line leaves the class without the function that follows it.'
  - 'The queue is exact because pg_sleep is exact, so eight seconds of work through a pool of two takes four.'
  - 'The pool size you need is the rate times the holding time, so work three different rates and three different holding times.'
  - 'Count the connection ready lines in the log before and after, and the difference is how many connections the pool actually opened.'
  - 'The six kinds of state are a search_path, a setting, a temp table, a prepared statement, an advisory lock and a listen.'
  - 'read committed releases its snapshot at the end of each statement and repeatable read does not, which is what backend_xmin reports.'
solution: |
  cd /home/learner/lab/po-t2
  W=/home/learner/lab/po-t2
  A="host=127.0.0.1 port=6282 dbname=postgres user=learner"
  echo "=== the whole of a pool" > $W/pool.txt
  sed -n "/^class Pool/,/^def spread/p" $W/pool.py | sed '$d' >> $W/pool.txt
  printf "lines in the class %s  lines in the file %s\n" "$(sed -n '/^class Pool/,/^def spread/p' $W/pool.py | sed '$d' | grep -c '')" "$(grep -c '' $W/pool.py)" >> $W/pool.txt
  echo "=== the queue a size creates" > $W/queue.txt
  for K in 8 4 2 1; do python3 pool.py queue 8 $K >> $W/queue.txt; done
  echo "--- and the arithmetic behind it" >> $W/queue.txt
  python3 -c "print('a rate of 200 a second holding 10 ms each needs a pool of', round(200 * 0.010)); print('a rate of 20 a second holding 250 ms each needs a pool of', round(20 * 0.250)); print('a thousand threads using 1 ms a second each need a pool of', round(1000 * 0.001))" >> $W/queue.txt
  echo "=== what the server saw instead" > $W/census.txt
  N=$(grep -c "connection ready" $W/a.log)
  python3 pool.py census 16 4 >> $W/census.txt
  python3 pool.py census 32 4 >> $W/census.txt
  printf "connections the server logged while both ran: %s\n" "$(( $(grep -c 'connection ready' $W/a.log) - N ))" >> $W/census.txt
  echo "--- against the same work with no pool at all" >> $W/census.txt
  M=$(grep -c "connection ready" $W/a.log)
  for I in 1 2 3 4 5 6 7 8; do psql -Atw -c "select 1" "$A" > /dev/null; done
  printf "eight units of work, eight fresh connections: %s\n" "$(( $(grep -c 'connection ready' $W/a.log) - M ))" >> $W/census.txt
  echo "=== what comes back with a connection" > $W/state.txt
  python3 pool.py state >> $W/state.txt
  echo "--- what nothing resets, part one" >> $W/state.txt
  psql -w -c "select name, setting, unit from pg_settings where name in ('statement_timeout','transaction_timeout','idle_in_transaction_session_timeout','idle_session_timeout') order by name" "$A" >> $W/state.txt
  echo "--- what nothing resets, part two" >> $W/state.txt
  python3 pool.py horizon >> $W/state.txt
  cd $W
  for F in pool.txt queue.txt census.txt state.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' pool.txt queue.txt census.txt state.txt
  ls -1 pool.txt queue.txt census.txt state.txt
checks:
  - name: "the whole of a pool, in one class"
    run: cd /home/learner/lab/po-t2 && test -s pool.txt && cat pool.txt
    expect: |
      === the whole of a pool
      class Pool:
          """A pool is a deque, a lock and a semaphore."""
      
          def __init__(self, size):
              self.free = collections.deque(
                  psycopg.connect(SERVER + " application_name=pool") for _ in range(size)
              )
              self.lock = threading.Lock()
              self.room = threading.Semaphore(size)
      
          def run(self, fn):
              self.room.acquire()
              with self.lock:
                  c = self.free.popleft()
              try:
                  return fn(c)
              finally:
                  c.rollback()
                  with self.lock:
                      self.free.append(c)
                  self.room.release()
      
          def close(self):
              for c in self.free:
                  c.close()
      
      
      lines in the class 27  lines in the file 99
  - name: "the queue a pool size creates"
    run: cd /home/learner/lab/po-t2 && test -s queue.txt && cat queue.txt
    expect: |
      === the queue a size creates
       8 units of one second through a pool of 8  took 1 s
       8 units of one second through a pool of 4  took 2 s
       8 units of one second through a pool of 2  took 4 s
       8 units of one second through a pool of 1  took 8 s
      --- and the arithmetic behind it
      a rate of 200 a second holding 10 ms each needs a pool of 2
      a rate of 20 a second holding 250 ms each needs a pool of 5
      a thousand threads using 1 ms a second each need a pool of 1
  - name: "what the server saw instead"
    run: cd /home/learner/lab/po-t2 && test -s census.txt && cat census.txt
    expect: |
      === what the server saw instead
      units of work 16  distinct server processes 4
      units of work 32  distinct server processes 4
      connections the server logged while both ran: 8
      --- against the same work with no pool at all
      eight units of work, eight fresh connections: 8
  - name: "what comes back with a connection"
    run: cd /home/learner/lab/po-t2 && test -s state.txt && cat state.txt
    expect: |
      === what comes back with a connection
      after the work     search_path nosuch, public  statement_timeout 7s   temp 1 prepared 1 advisory 1 listening 1
      after discard all  search_path "$user", public statement_timeout 0    temp 0 prepared 0 advisory 0 listening 0
      --- what nothing resets, part one
                      name                 | setting | unit
      -------------------------------------+---------+------
       idle_in_transaction_session_timeout | 0       | ms
       idle_session_timeout                | 0       | ms
       statement_timeout                   | 0       | ms
       transaction_timeout                 | 0       | ms
      (4 rows)
      
      --- what nothing resets, part two
      read committed   state idle in transaction  holds back the horizon False
      repeatable read  state idle in transaction  holds back the horizon True
```

```task
id: po-t3
title: "A pooler in front, and what transaction pooling costs"
folder: /home/learner/lab/po-t3
timeout: 300
setup: |
  set -e
  B=/usr/lib/postgresql/18/bin
  W=/home/learner/lab/po-t3
  if [ -d $W/a ]; then $B/pg_ctl -D $W/a -m immediate stop > /dev/null 2>&1 || true; fi
  if [ -f $W/bouncer.pid ]; then kill -TERM $(cat $W/bouncer.pid) 2>/dev/null || true; fi
  sleep 1
  rm -rf $W
  mkdir -p $W
  cd $W
  $B/initdb -D a -U learner --auth=trust -E UTF8 --no-sync > a-initdb.log 2>&1
  printf '%s\n' "port = 6283" "listen_addresses = '127.0.0.1'" "unix_socket_directories = '$W'" "fsync = off" "cluster_name = 'behind'" "max_connections = 30" >> a/postgresql.conf
  $B/pg_ctl -D a -l a.log -w start > /dev/null
  printf '%s\n' '"learner" ""' > userlist.conf
  cat > bouncer.ini <<'INIEOF'
  [databases]
  postgres = host=127.0.0.1 port=6283 dbname=postgres
  tight = host=127.0.0.1 port=6283 dbname=postgres pool_size=1
  sessionwise = host=127.0.0.1 port=6283 dbname=postgres pool_mode=session pool_size=2
  
  [pgbouncer]
  listen_addr = 127.0.0.1
  listen_port = 6284
  unix_socket_dir = /home/learner/lab/po-t3
  auth_type = trust
  auth_file = /home/learner/lab/po-t3/userlist.conf
  pool_mode = transaction
  default_pool_size = 4
  max_client_conn = 40
  admin_users = learner
  stats_users = learner
  logfile = /home/learner/lab/po-t3/bouncer.log
  pidfile = /home/learner/lab/po-t3/bouncer.pid
  INIEOF
  cat > client.py <<'PYEOF'
  import sys, threading
  import psycopg
  
  POOLER = "host=127.0.0.1 port=6284 dbname=%s user=learner"
  
  
  def many(n):
      cs = [psycopg.connect(POOLER % "postgres", autocommit=True) for _ in range(n)]
      out = []
      ts = [threading.Thread(target=lambda c=c: out.append(c.execute("select pg_backend_pid() from pg_sleep(0.3)").fetchone()[0])) for c in cs]
      for t in ts:
          t.start()
      for t in ts:
          t.join()
      print("clients %s  units of work %s  distinct server processes %s" % (len(cs), len(out), len(set(out))))
      for c in cs:
          c.close()
  
  
  def leak(db):
      a = psycopg.connect(POOLER % db, autocommit=True)
      b = psycopg.connect(POOLER % db, autocommit=True)
      t = "t_" + db
      a.execute("set statement_timeout = '7s'")
      print("  A set a timeout, B reads     ", b.execute("select current_setting('statement_timeout')").fetchone()[0])
      a.execute("create temp table %s(x int)" % t)
      try:
          b.execute("select count(*) from " + t)
          print("  A made a temp table, B reads it", "yes")
      except Exception as e:
          print("  A made a temp table, B reads it", str(e).strip().split("\n")[0])
      print("  the two clients share a server", a.execute("select pg_backend_pid()").fetchone()[0] == b.execute("select pg_backend_pid()").fetchone()[0])
      a.close()
      b.close()
  
  
  def fill(limit):
      cs = []
      try:
          for _ in range(limit):
              cs.append(psycopg.connect(POOLER % "postgres"))
          print("opened all %s" % limit)
      except Exception as e:
          print("the pooler accepted %s" % len(cs))
          print(str(e).strip().split("\n")[0])
      for c in cs:
          c.close()
  PYEOF
  printf '%s\n' '' 'if __name__ == "__main__":' '    a = sys.argv[1:]' '    {"many": lambda: many(int(a[1])), "leak": lambda: leak(a[1]), "fill": lambda: fill(int(a[1]))}[a[0]]()' >> client.py
  chmod 644 client.py
  pgbouncer -d bouncer.ini
  sleep 2
goal: |
  A cluster is running on port 6283 and pgbouncer in front of it on port 6284, with three database entries pointing at the same cluster - postgres on the defaults, tight with a pool of one, and sessionwise with session pooling and a pool of two - and a default pool size of four against a client ceiling of forty. client.py is already written, with subcommands many, leak and fill. Show that twenty clients reach four backends, read the pooler's own books, and then measure what transaction pooling takes away.
  front.txt: the pooler's version and the whole of its configuration file, then the one row a client gets when it asks the pooler which cluster and which port it reached.
  pools.txt: twenty clients each doing a third of a second of work at once with the distinct server processes they reached, then the server's own count of backends and how many are idle, then the seventeen column names of the pools table and a row per pool, then the databases with their per-entry overrides.
  config.txt: the eleven settings that decide the behaviour, from the pool mode to the reset query.
  cost.txt: two clients against the entry with one server and then against the entry that pools per session, each reporting what the second client sees of the first's timeout and temporary table and whether they share a server, then the pooler's own ceiling and the refusal that stops it, then every pool's server count against its configured size.
hints:
  - 'The pooler has an admin database reachable with dbname=pgbouncer, which answers show commands rather than SQL.'
  - 'inet_server_port() reports the port the backend has, not the port the client dialled.'
  - 'The clients have to be doing work at the same time for the pool to open more than one server, which is what the sleep in client.py is for.'
  - 'show pools has seventeen columns, so print the header separately and pick the ones worth reading by position.'
  - 'The leak is only visible under contention: one server shared between two clients is what makes it certain.'
  - 'A refusal from the pooler is a FATAL like any other, and the message names the setting that caused it.'
solution: |
  cd /home/learner/lab/po-t3
  W=/home/learner/lab/po-t3
  A="host=127.0.0.1 port=6283 dbname=postgres user=learner"
  AD="host=127.0.0.1 port=6284 dbname=pgbouncer user=learner"
  echo "=== a pooler in front of the server" > $W/front.txt
  pgbouncer --version | head -1 >> $W/front.txt
  cat $W/bouncer.ini >> $W/front.txt
  echo "--- and what a client can tell about it" >> $W/front.txt
  psql -w -c "select current_setting('cluster_name') as reached, current_setting('port') as its_port, inet_server_port() as the_port_i_asked_for" "host=127.0.0.1 port=6284 dbname=postgres user=learner" >> $W/front.txt
  echo "=== twenty clients, and what the server saw" > $W/pools.txt
  python3 client.py many 20 >> $W/pools.txt
  psql -Atw -c "select count(*) as backends, count(*) filter (where state = 'idle') as idle from pg_stat_activity where datname = 'postgres' and application_name = ''" "$A" >> $W/pools.txt
  echo "--- the pooler's own books" >> $W/pools.txt
  psql -Aw -F"|" -c "show pools" "$AD" | head -1 | tr "|" " " >> $W/pools.txt
  psql -Atw -F"|" -c "show pools" "$AD" | awk -F"|" '{printf "%-12s %-10s cl_active %s cl_waiting %s sv_active %s sv_idle %s sv_used %s mode %s\n", $1, $2, $3, $4, $7, $10, $11, $16}' >> $W/pools.txt
  echo "--- and the databases it was given" >> $W/pools.txt
  psql -Atw -F"|" -c "show databases" "$AD" | awk -F"|" '{printf "%-12s database %-10s pool_size %-3s pool_mode %s\n", $1, $4, $6, $10}' >> $W/pools.txt
  echo "=== the settings that decide the behaviour" > $W/config.txt
  psql -Atw -F"|" -c "show config" "$AD" | awk -F"|" '$1 ~ /^(pool_mode|default_pool_size|min_pool_size|reserve_pool_size|max_client_conn|max_db_connections|server_lifetime|server_idle_timeout|server_reset_query|server_reset_query_always|max_prepared_statements)$/ {printf "%-28s %s\n", $1, $2}' >> $W/config.txt
  echo "=== what transaction pooling costs" > $W/cost.txt
  echo "transaction pooling, one server to share" >> $W/cost.txt
  python3 client.py leak tight >> $W/cost.txt
  echo "session pooling, a server each" >> $W/cost.txt
  python3 client.py leak sessionwise >> $W/cost.txt
  echo "--- the pooler's own ceiling" >> $W/cost.txt
  python3 client.py fill 50 >> $W/cost.txt
  echo "--- and the promise it rests on" >> $W/cost.txt
  psql -Atw -F"|" -c "show pools" "$AD" | awk -F"|" '$1 != "pgbouncer" {k = ($1 == "postgres") ? 4 : (($1 == "tight") ? 1 : 2); printf "%-12s servers %s  its pool size %s  more than that, ever %s\n", $1, $7 + $10 + $11, k, (($7 + $10 + $11) > k) ? "yes" : "no"}' >> $W/cost.txt
  cd $W
  for F in front.txt pools.txt config.txt cost.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' front.txt pools.txt config.txt cost.txt
  ls -1 front.txt pools.txt config.txt cost.txt
checks:
  - name: "a pooler in front of the server"
    run: cd /home/learner/lab/po-t3 && test -s front.txt && cat front.txt
    expect: |
      === a pooler in front of the server
      PgBouncer 1.25.1
      [databases]
      postgres = host=127.0.0.1 port=6283 dbname=postgres
      tight = host=127.0.0.1 port=6283 dbname=postgres pool_size=1
      sessionwise = host=127.0.0.1 port=6283 dbname=postgres pool_mode=session pool_size=2
      
      [pgbouncer]
      listen_addr = 127.0.0.1
      listen_port = 6284
      unix_socket_dir = /home/learner/lab/po-t3
      auth_type = trust
      auth_file = /home/learner/lab/po-t3/userlist.conf
      pool_mode = transaction
      default_pool_size = 4
      max_client_conn = 40
      admin_users = learner
      stats_users = learner
      logfile = /home/learner/lab/po-t3/bouncer.log
      pidfile = /home/learner/lab/po-t3/bouncer.pid
      --- and what a client can tell about it
       reached | its_port | the_port_i_asked_for
      ---------+----------+----------------------
       behind  | 6283     |                 6283
      (1 row)
  - name: "twenty clients, and what the server saw"
    run: cd /home/learner/lab/po-t3 && test -s pools.txt && cat pools.txt
    expect: |
      === twenty clients, and what the server saw
      clients 20  units of work 20  distinct server processes 4
      4|4
      --- the pooler's own books
      database user cl_active cl_waiting cl_active_cancel_req cl_waiting_cancel_req sv_active sv_active_cancel sv_being_canceled sv_idle sv_used sv_tested sv_login maxwait maxwait_us pool_mode load_balance_hosts
      pgbouncer    pgbouncer  cl_active 1 cl_waiting 0 sv_active 0 sv_idle 0 sv_used 0 mode statement
      postgres     learner    cl_active 0 cl_waiting 0 sv_active 0 sv_idle 4 sv_used 0 mode transaction
      --- and the databases it was given
      pgbouncer    database pgbouncer  pool_size 2   pool_mode statement
      postgres     database postgres   pool_size 4   pool_mode
      sessionwise  database postgres   pool_size 2   pool_mode session
      tight        database postgres   pool_size 1   pool_mode
  - name: "the settings that decide the behaviour"
    run: cd /home/learner/lab/po-t3 && test -s config.txt && cat config.txt
    expect: |
      === the settings that decide the behaviour
      default_pool_size            4
      max_client_conn              40
      max_db_connections           0
      max_prepared_statements      200
      min_pool_size                0
      pool_mode                    transaction
      reserve_pool_size            0
      server_idle_timeout          600
      server_lifetime              3600
      server_reset_query           DISCARD ALL
      server_reset_query_always    0
  - name: "what transaction pooling costs"
    run: cd /home/learner/lab/po-t3 && test -s cost.txt && cat cost.txt
    expect: |
      === what transaction pooling costs
      transaction pooling, one server to share
        A set a timeout, B reads      7s
        A made a temp table, B reads it yes
        the two clients share a server True
      session pooling, a server each
        A set a timeout, B reads      0
        A made a temp table, B reads it relation "t_sessionwise" does not exist
        the two clients share a server False
      --- the pooler's own ceiling
      the pooler accepted 40
      connection failed: connection to server at "127.0.0.1", port 6284 failed: FATAL:  no more connections allowed (max_client_conn)
      --- and the promise it rests on
      postgres     servers 4  its pool size 4  more than that, ever no
      sessionwise  servers 2  its pool size 2  more than that, ever no
      tight        servers 1  its pool size 1  more than that, ever no
```
