---
id: connection-strings
title: "Connection strings"
objective: "Build a connection string and read every part of it, including the options that matter in production."
objectives:
  - "Write one connection four ways - keyword string, URI, service entry, environment - and say which wins when they disagree."
  - "Set the options that decide how a connection behaves badly: the per-host timeout, the keepalives, the name in the log and the settings a backend starts with."
  - "Write a multi-host string, and say what each `target_session_attrs` value accepts and what it rejects."
  - "Say where a password may live, which file libpq refuses to read, and what a client can demand of the server's authentication."
---

Every lesson in this course so far has connected to a database by typing `psql`, and the
part that mattered was whatever came after it. That was the right way round for learning
SQL. It is the wrong way round for running a program, because a program's connection is
not something a person types once: it is a string in a configuration file, read by a
driver, on a machine nobody is sitting at, and everything that string does not say is
decided for it by something else.

This lesson is about that string. Not the syntax of it - the previous module read
`PQconninfoParse` and the fifty options it reports, and [[the-wire-protocol]] is where
the parsing lives. This lesson is about the dozen of those fifty that decide how a
connection behaves when something goes wrong: when a host is down, when the network
drops a packet and says nothing, when the server is a replica that cannot take writes,
when a query should have been killed four minutes ago, and when somebody runs `ps` on
the machine your password is on.

Two clusters, because half of what matters about a connection string cannot be shown
with one server.

## The lab

Two clusters on two ports. `ca` on 6251 is an ordinary one. `cb` on 6252 is identical
except for `default_transaction_read_only`, which makes it a server that accepts
connections and refuses writes - the thing a replica looks like to a client, without
the cost of building a replica.

```console runnable
$ cd /home/learner/lab && for D in conn/a conn/b; do if [ -d $D ]; then /usr/lib/postgresql/18/bin/pg_ctl -D $D -m immediate stop > /dev/null 2>&1; fi; done; rm -rf conn && mkdir -p conn && cd conn && /usr/lib/postgresql/18/bin/initdb -D a -U learner --auth=trust -E UTF8 --no-sync > a-initdb.log 2>&1 && /usr/lib/postgresql/18/bin/initdb -D b -U learner --auth=trust -E UTF8 --no-sync > b-initdb.log 2>&1 && printf '%s\n' "port = 6251" "listen_addresses = '127.0.0.1'" "unix_socket_directories = '/home/learner/lab/conn'" "fsync = off" "cluster_name = 'ca'" >> a/postgresql.conf && printf '%s\n' "port = 6252" "listen_addresses = '127.0.0.1'" "unix_socket_directories = '/home/learner/lab/conn'" "fsync = off" "cluster_name = 'cb'" "default_transaction_read_only = on" >> b/postgresql.conf && /usr/lib/postgresql/18/bin/pg_ctl -D a -l a.log -w start > /dev/null && /usr/lib/postgresql/18/bin/pg_ctl -D b -l b.log -w start > /dev/null && for P in 6251 6252; do psql -At -w -c "select current_setting('cluster_name') || '  port ' || current_setting('port') || '  read_only ' || current_setting('transaction_read_only') || '  in_recovery ' || pg_is_in_recovery()" "host=127.0.0.1 port=$P dbname=postgres user=learner"; done
ca  port 6251  read_only off  in_recovery false
cb  port 6252  read_only on  in_recovery false
```

Both report `in_recovery false`, so neither is a standby. Only their transaction default
differs, and that single difference is enough to tell four of the six
`target_session_attrs` values apart later in the lesson.

One role with a password, and one line of `pg_hba.conf` that makes 6251 ask for it.

```console runnable
$ cd /home/learner/lab/conn && psql -w -X -q -c "create role app login password 'labpass'" "host=127.0.0.1 port=6251 dbname=postgres user=learner" && printf '%s\n' "host all app 127.0.0.1/32 scram-sha-256" > a/hba.new && cat a/pg_hba.conf >> a/hba.new && mv a/hba.new a/pg_hba.conf && psql -w -X -tAc "select pg_reload_conf()" "host=127.0.0.1 port=6251 dbname=postgres user=learner" && psql -w -X -tAc "select rolname, rolcanlogin, rolpassword is not null as has_a_verifier, left(rolpassword, 13) as verifier_prefix from pg_authid where rolname = 'app'" "host=127.0.0.1 port=6251 dbname=postgres user=learner"
t
app|t|t|SCRAM-SHA-256
```

`app` has a verifier whose first thirteen characters name the method that produced it.
Everything else about that column stays where it is; the course has read it twice and
there is nothing new in the rest of it.

## One connection, four spellings

The same server, reached four ways.

```console runnable
$ cd /home/learner/lab/conn && for S in "host=127.0.0.1 port=6251 dbname=postgres user=learner" "postgresql://learner@127.0.0.1:6251/postgres" "postgresql://learner@/postgres?host=/home/learner/lab/conn&port=6251" "host=/home/learner/lab/conn port=6251 dbname=postgres"; do printf "%-62s " "$S"; psql -At -w -c "select current_setting('cluster_name')" "$S"; done
host=127.0.0.1 port=6251 dbname=postgres user=learner          ca
postgresql://learner@127.0.0.1:6251/postgres                   ca
postgresql://learner@/postgres?host=/home/learner/lab/conn&port=6251 ca
host=/home/learner/lab/conn port=6251 dbname=postgres          ca
```

Four strings, one answer. The first is the keyword form, which is what libpq actually
works in. The second is the URI form, which resolves to the same options - `learner@` is
the `user`, the path is the `dbname`. The third is a URI with no host in the authority
at all and a `host` in the query string, which is how a URI names a Unix socket, because
a socket path has slashes in it and an authority cannot. The fourth is the keyword form
of that same socket connection, and it needs no `user` because the socket is trusted and
`learner` is the operating-system name the server will use.

The lesson of the third one is worth keeping. A URI cannot express everything a keyword
string can in its authority section, so the query string is not a second-class place to
put options: `?host=` is the normal way to write a socket, and any of the fifty options
can go there.

## A file of connections, and one word to name them

An application that needs two connections - one to write to and one to run reports
against - should not carry two strings. It should carry two names.

```console runnable
$ cd /home/learner/lab/conn && printf '%s\n' "[primary]" "host=127.0.0.1" "port=6251" "dbname=postgres" "user=learner" "application_name=from-service" "[reporting]" "host=127.0.0.1" "port=6252" "dbname=postgres" "user=learner" "application_name=reports" > svc.conf && cat svc.conf
[primary]
host=127.0.0.1
port=6251
dbname=postgres
user=learner
application_name=from-service
[reporting]
host=127.0.0.1
port=6252
dbname=postgres
user=learner
application_name=reports
```

Two blocks, each a set of options. `[primary]` is 6251 and `[reporting]` is 6252, and
each has its own `application_name`, so a connection made by name arrives at the server
already identified.

```console runnable
$ cd /home/learner/lab/conn && export PGSERVICEFILE=/home/learner/lab/conn/svc.conf; for S in primary reporting nosuch; do printf "%-10s " "service=$S"; psql -At -w -c "select current_setting('cluster_name') || '  ' || current_setting('application_name')" "service=$S" 2>&1 | head -1; done; printf "%-10s " "PGSERVICE"; PGSERVICE=reporting psql -At -w -c "select current_setting('cluster_name')" ""; unset PGSERVICEFILE; printf "%-10s " "no file"; PGSERVICE=reporting psql -At -w -c "select 1" "" 2>&1 | head -1
service=primary ca  from-service
service=reporting cb  reports
service=nosuch psql: error: definition of service "nosuch" not found
PGSERVICE  cb
no file    psql: error: definition of service "reporting" not found
```

`service=primary` reached `ca` and `service=reporting` reached `cb`, each carrying the
`application_name` its block named. `PGSERVICE` is the same thing through the
environment. A service that is not in the file is `definition of service "nosuch" not
found`, and so is a service that is in a file nobody told libpq about, which is the
failure you get when the file is on the developer's machine and not in the container.

## Which spelling wins

This is the part worth measuring rather than assuming, because the answer is not the one
most people guess.

```console runnable
$ cd /home/learner/lab/conn && Q="select current_setting('port') || '  ' || current_setting('application_name')"; export PGSERVICEFILE=/home/learner/lab/conn/svc.conf; printf "%-26s " "string only"; psql -At -w -c "$Q" "host=127.0.0.1 port=6251 dbname=postgres user=learner application_name=from-string"; printf "%-26s " "environment only"; PGHOST=127.0.0.1 PGPORT=6251 PGDATABASE=postgres PGAPPNAME=from-env psql -At -w -c "$Q" ""; printf "%-26s " "string and environment"; PGPORT=6252 PGAPPNAME=from-env psql -At -w -c "$Q" "host=127.0.0.1 port=6251 dbname=postgres user=learner application_name=from-string"; printf "%-26s " "service only"; psql -At -w -c "$Q" "service=primary"; printf "%-26s " "service and environment"; PGAPPNAME=from-env PGPORT=6252 psql -At -w -c "$Q" "service=primary"; printf "%-26s " "service and string"; psql -At -w -c "$Q" "service=primary application_name=from-string port=6252"
string only                6251  from-string
environment only           6251  from-env
string and environment     6251  from-string
service only               6251  from-service
service and environment    6251  from-service
service and string         6252  from-string
```

Read it line by line. The string alone gives `from-string`. The environment alone gives
`from-env`. Both together give `from-string`, so an explicit option beats the
environment, which is the expected half.

Then the service file. The file alone gives `from-service`. The file against the
environment gives `from-service` - `PGAPPNAME=from-env` and `PGPORT=6252` were both set
and both lost. And the file against an explicit string gives `from-string` on 6252, so
the string beat it.

So the order is: the connection string, then the service file, then the environment,
then the compiled-in default. A service file is not a set of fallbacks that the
environment can adjust; it is a set of values that overrides the environment, and an
application that sets `PGHOST` in a container and also ships a service file naming a
host is running on the host in the file.

## The timeout that is not what it looks like

`connect_timeout` is the only option that bounds how long a connection attempt may take,
and it is measured per host rather than for the attempt.

```console runnable
$ cd /home/learner/lab/conn && S=$(date +%s); timeout 20 psql -At -w -c "select 1" "host=192.0.2.1 port=5432 dbname=postgres user=learner connect_timeout=2" 2>&1 | head -1; printf "timeouts waited out: %s\n" "$(( ( $(date +%s) - S ) / 2 ))"
psql: error: connection to server at "192.0.2.1", port 5432 failed: timeout expired
timeouts waited out: 1
```

One address that does not answer, `connect_timeout=2`, one timeout waited out. The error
is `timeout expired`, which is libpq's own, not the operating system's; a host that
refuses gives `Connection refused` immediately and never reaches this code.

Now three hosts, two of them dead.

```console runnable
$ cd /home/learner/lab/conn && S=$(date +%s); timeout 30 psql -At -w -c "select current_setting('cluster_name')" "host=192.0.2.1,198.51.100.7,127.0.0.1 port=5432,5432,6251 dbname=postgres user=learner connect_timeout=2" 2>&1 | tail -1; printf "timeouts waited out: %s\n" "$(( ( $(date +%s) - S ) / 2 ))"
ca
timeouts waited out: 2
```

The connection succeeded on `ca`, and it waited out two timeouts to get there. Two dead
hosts at `connect_timeout=2` is four seconds, not two. That is the sentence to remember:
a string with five hosts and `connect_timeout=5` can take twenty-five seconds to fail,
and a request handler that gives up after ten has given up while libpq is still working
through the list.

## The name you did not want resolved

`host` is resolved by the client. `hostaddr` is not resolved at all.

```console runnable
$ cd /home/learner/lab/conn && printf "%-28s " "host and hostaddr"; psql -At -w -c "select current_setting('cluster_name')" "host=nosuchname.invalid hostaddr=127.0.0.1 port=6251 dbname=postgres user=learner" 2>&1 | head -1; printf "%-28s " "host alone"; psql -At -w -c "select 1" "host=nosuchname.invalid port=6251 dbname=postgres user=learner" 2>&1 | head -1; printf "%-28s " "hostaddr alone"; psql -At -w -c "select current_setting('cluster_name')" "hostaddr=127.0.0.1 port=6251 dbname=postgres user=learner" 2>&1 | head -1
host and hostaddr            ca
host alone                   psql: error: could not translate host name "nosuchname.invalid" to address: Name or service not known
hostaddr alone               ca
```

`host=nosuchname.invalid hostaddr=127.0.0.1` connects, because `hostaddr` is the address
libpq dials and `host` is only the name it uses afterwards - for `pg_hba.conf` matching
on the server's side, for certificate verification, and for the `.pgpass` lookup. The
same string without `hostaddr` fails in the resolver: `could not translate host name`.
With `hostaddr` alone it also connects, and then there is no name at all.

This is the option a pooler or a service mesh sets for you, and it is the option that
breaks `verify-full` and `.pgpass` if you set it by hand, because both of those match on
the name.

## The settings that keep a dead connection from looking alive

A TCP connection whose peer has vanished does not report anything. It sits there. The
five keepalive options are what turn that silence into an error.

```console runnable
$ cd /home/learner/lab/conn && K="keepalives=1 keepalives_idle=30 keepalives_interval=10 keepalives_count=3 tcp_user_timeout=9000"; printf "%-14s " "over tcp"; psql -At -w -c "select 1" "host=127.0.0.1 port=6251 dbname=postgres user=learner $K" 2>&1 | head -1; printf "%-14s " "over a socket"; psql -At -w -c "select 1" "host=/home/learner/lab/conn port=6251 dbname=postgres user=learner $K" 2>&1 | head -1
over tcp       1
over a socket  1
```

Both connections are accepted. The second one is over a Unix socket, where every one of
those five options is meaningless, and libpq takes them without a word. That is the
behaviour to know about: a connection string that sets `tcp_user_timeout` and then
connects to a socket is not wrong and is not warned about, it simply has no effect, so
the production string and the development string behave differently in the one respect
you set them for.

`keepalives_idle`, `keepalives_interval` and `keepalives_count` are the three numbers of
TCP keepalive - how long to wait before probing, how often to probe, how many failed
probes end it. `tcp_user_timeout` is the other mechanism: how long unacknowledged data
may stay unacknowledged before the connection is declared dead, which catches a peer
that vanished mid-query rather than mid-idle.

## The name in every log line

`application_name` costs nothing and is the single most useful option in the list.

```console runnable
$ cd /home/learner/lab/conn && psql -At -w -c "select current_setting('application_name') as from_the_setting, (select application_name from pg_stat_activity where pid = pg_backend_pid()) as from_the_view" "host=127.0.0.1 port=6251 dbname=postgres user=learner application_name=billing-worker"
billing-worker|billing-worker
```

It arrives as a `GUC`, so `current_setting` reads it, and it arrives in
`pg_stat_activity`, so anybody looking at the server can see which of your programs is
holding a connection. It is in the startup packet, which means it is set before the
first statement runs - there is no window in which a connection is anonymous.

Set it per process and per role, not per application. `billing-worker` tells you
something. `myapp` does not.

## Settings at startup, and the space that breaks them

`options` is a string of backend command-line switches, handed over in the startup
packet. It is how an application gives every connection a `statement_timeout` without
spending a round trip on a `set`.

```console runnable
$ cd /home/learner/lab/conn && printf "%-26s " "unquoted, with a space"; psql -At -w -c "select 1" "host=127.0.0.1 port=6251 dbname=postgres user=learner options=-c statement_timeout=3s" 2>&1 | head -1; printf "%-26s " "single quoted"; psql -At -w -c "select current_setting('statement_timeout')" "host=127.0.0.1 port=6251 dbname=postgres user=learner options='-c statement_timeout=3s'" 2>&1 | head -1; printf "%-26s " "backslash escaped"; psql -At -w -c "select current_setting('statement_timeout')" "host=127.0.0.1 port=6251 dbname=postgres user=learner options=-c\\ statement_timeout=4s" 2>&1 | head -1; printf "%-26s " "in a URI query string"; psql -At -w -c "select current_setting('statement_timeout')" "postgresql://learner@127.0.0.1:6251/postgres?options=-c%20statement_timeout%3D5s" 2>&1 | head -1; printf "%-26s " "two settings at once"; psql -At -w -c "select current_setting('statement_timeout') || '  ' || current_setting('lock_timeout')" "host=127.0.0.1 port=6251 dbname=postgres user=learner options='-c statement_timeout=6s -c lock_timeout=1s'" 2>&1 | head -1
unquoted, with a space     psql: error: invalid connection option "statement_timeout"
single quoted              3s
backslash escaped          4s
in a URI query string      5s
two settings at once       6s  1s
```

Five spellings, four that work. The first fails, and the failure is the one worth
understanding: `options=-c statement_timeout=3s` has a space in it, the connection string
is split on spaces, and so libpq read `statement_timeout=3s` as a second keyword and said
`invalid connection option "statement_timeout"`. The error names the setting you were
trying to pass, which makes it look like the setting was rejected. It was never seen.

Single quotes inside the string work. A backslash before the space works. In a URI the
space is `%20` and the equals sign inside the query-string value is `%3D`. And two
settings in one `options` is the normal case, since an application wants both timeouts.

A setting that does not exist is a different kind of failure.

```console runnable
$ cd /home/learner/lab/conn && psql -At -w -c "select 1" "host=127.0.0.1 port=6251 dbname=postgres user=learner options='-c nosuch_setting=1'" 2>&1 | head -1
psql: error: connection to server at "127.0.0.1", port 6251 failed: FATAL:  unrecognized configuration parameter "nosuch_setting"
```

`FATAL: unrecognized configuration parameter` comes from the server, during startup,
after authentication. An `options` typo is not caught by the client; it takes the
connection down on the far side, which is why it shows up in production as "the pool
cannot connect" rather than as a parse error.

## Two hosts, and what the client checks before accepting one

A connection string can name several hosts, and `target_session_attrs` decides which of
them is acceptable. The list is tried in order and the first host that passes the check
is used.

```console runnable
$ cd /home/learner/lab/conn && for T in any read-write read-only primary standby prefer-standby; do printf "%-16s " "$T"; psql -At -w -c "select current_setting('cluster_name') || '  port ' || current_setting('port')" "host=127.0.0.1,127.0.0.1 port=6252,6251 dbname=postgres user=learner target_session_attrs=$T" 2>&1 | head -1; done
any              cb  port 6252
read-write       ca  port 6251
read-only        cb  port 6252
primary          cb  port 6252
standby          psql: error: connection to server at "127.0.0.1", port 6252 failed: server is not in hot standby mode
prefer-standby   cb  port 6252
```

Six values and four distinct behaviours, over a list that puts the read-only cluster
first.

`any` takes the first host that accepts a connection: `cb`. `read-write` rejected `cb`
and went on to `ca`. `read-only` accepted `cb`. `primary` accepted `cb`. `standby`
rejected both and failed with `server is not in hot standby mode`. `prefer-standby`
found no standby, fell back to accepting anything, and took `cb`.

The pair to stop on is `read-write` and `primary`, which are not synonyms.

```console runnable
$ cd /home/learner/lab/conn && for P in 6251 6252; do printf "port %s  " "$P"; psql -At -w -c "select 'in_recovery ' || pg_is_in_recovery() || '   transaction_read_only ' || current_setting('transaction_read_only')" "host=127.0.0.1 port=$P dbname=postgres user=learner"; done
port 6251  in_recovery false   transaction_read_only off
port 6252  in_recovery false   transaction_read_only on
```

Neither cluster is in recovery, so both are primaries, and `primary` accepted the first
one it reached. Only `cb` has `transaction_read_only` on, and only `read-write` looked at
that. So `primary` asks "are you a standby?" and `read-write` asks "can I write?", and a
primary that someone set read-only - during a migration, during an incident, by
accident in a config file - answers yes to the first and no to the second.

If what your code needs is to write, ask for `read-write`. `primary` is for when you need
the original rather than a copy.

## Spreading connections over the list

By default the list is a failover order, not a pool.

```console runnable
$ cd /home/learner/lab/conn && for L in disable random; do printf "%-8s distinct hosts reached over ten connections: " "$L"; for I in 1 2 3 4 5 6 7 8 9 10; do psql -At -w -c "select current_setting('cluster_name')" "host=127.0.0.1,127.0.0.1 port=6251,6252 dbname=postgres user=learner load_balance_hosts=$L" 2>/dev/null; done | sort -u | paste -sd" " -; done
disable  distinct hosts reached over ten connections: ca
random   distinct hosts reached over ten connections: ca cb
```

With `load_balance_hosts=disable`, ten connections all landed on the first host. With
`random`, both hosts appear. The order is shuffled per connection, so the same string
spreads load without anything in front of it - and note what it costs: with `random`, a
connection no longer prefers the nearest host, and `target_session_attrs` is the only
thing still deciding what is acceptable.

## How the two lists line up

`host` and `port` are both lists, and the arithmetic between them is strict in one
direction only.

```console runnable
$ cd /home/learner/lab/conn && printf "%-26s " "two hosts, one port"; psql -At -w -c "select current_setting('port')" "host=127.0.0.1,127.0.0.1 port=6251 dbname=postgres user=learner" 2>&1 | head -1; printf "%-26s " "one host, two ports"; psql -At -w -c "select 1" "host=127.0.0.1 port=6251,6252 dbname=postgres user=learner" 2>&1 | head -1; printf "%-26s " "three hosts, two ports"; psql -At -w -c "select 1" "host=127.0.0.1,127.0.0.1,127.0.0.1 port=6251,6252 dbname=postgres user=learner" 2>&1 | head -1
two hosts, one port        6251
one host, two ports        psql: error: could not match 2 port numbers to 1 hosts
three hosts, two ports     psql: error: could not match 2 port numbers to 3 hosts
```

One port for two hosts is fine - the port applies to all of them, which is the common
case. Two ports for one host is `could not match 2 port numbers to 1 hosts`, and so is
two for three. Either give one port or give exactly as many as there are hosts.

## Where a mistake is caught

Three different places, and knowing which is which saves an hour.

```console runnable
$ cd /home/learner/lab/conn && for S in "nosuch=1" "port=abc" "sslmode=sometimes" "target_session_attrs=maybe" "connect_timeout=-5"; do printf "%-32s " "$S"; psql -At -w -c "select 1" "host=127.0.0.1 port=6251 dbname=postgres user=learner $S" 2>&1 | head -1; done
nosuch=1                         psql: error: invalid connection option "nosuch"
port=abc                         psql: error: invalid integer value "abc" for connection option "port"
sslmode=sometimes                psql: error: invalid sslmode value: "sometimes"
target_session_attrs=maybe       psql: error: invalid target_session_attrs value: "maybe"
connect_timeout=-5               1
```

`nosuch=1` is a keyword that does not exist, caught by the parser against its own list of
fifty. `port=abc` is `invalid integer value "abc" for connection option "port"`, caught
by the value check. `sslmode=sometimes` and `target_session_attrs=maybe` are caught by
each option's own validator, which is why those two messages are differently worded from
each other and from the integer one.

And `connect_timeout=-5` connects. A negative timeout is not rejected; it means no
timeout. That is the one in this group to remember, because a configuration file that
computes a timeout and gets it wrong by a sign has not switched to a short timeout, it has
switched the timeout off.

## Four places a password can live

```console runnable
$ cd /home/learner/lab/conn && printf "%-26s " "nothing at all"; psql -At -w -c "select 1" "host=127.0.0.1 port=6251 dbname=postgres user=app" 2>&1 | head -1; printf "%-26s " "in the string"; psql -At -w -c "select current_user" "host=127.0.0.1 port=6251 dbname=postgres user=app password=labpass" 2>&1 | head -1; printf "%-26s " "in the environment"; PGPASSWORD=labpass psql -At -w -c "select current_user" "host=127.0.0.1 port=6251 dbname=postgres user=app" 2>&1 | head -1
nothing at all             psql: error: connection to server at "127.0.0.1", port 6251 failed: fe_sendauth: no password supplied
in the string              app
in the environment         app
```

Nothing at all gives `fe_sendauth: no password supplied`, which is a client-side refusal:
the server asked, libpq had nothing, and the attempt ended before an answer was sent.
`password=labpass` in the string works. `PGPASSWORD` works.

Both of those put the secret somewhere a process listing can reach. The fourth place is a
file, and the file has matching rules of its own.

```console runnable
$ cd /home/learner/lab/conn && for L in "127.0.0.1:6251:postgres:app:labpass" "*:*:*:app:labpass" "127.0.0.1:6251:otherdb:app:labpass" "localhost:6251:postgres:app:labpass" "127.0.0.1:*:*:*:labpass"; do printf '%s\n' "$L" > pgpass && chmod 600 pgpass; printf "%-42s " "$L"; PGPASSFILE=/home/learner/lab/conn/pgpass psql -At -w -c "select current_user" "host=127.0.0.1 port=6251 dbname=postgres user=app" 2>&1 | head -1; done
127.0.0.1:6251:postgres:app:labpass        app
*:*:*:app:labpass                          app
127.0.0.1:6251:otherdb:app:labpass         psql: error: connection to server at "127.0.0.1", port 6251 failed: fe_sendauth: no password supplied
localhost:6251:postgres:app:labpass        psql: error: connection to server at "127.0.0.1", port 6251 failed: fe_sendauth: no password supplied
127.0.0.1:*:*:*:labpass                    app
```

Five lines, three that match. The exact line matches. All wildcards match. The line naming
a different database does not match, so the fields really are compared. `localhost` does
not match a connection made to `127.0.0.1`, because the field is compared against the
`host` as written, not against the address it resolves to - which is the same reason
`hostaddr` breaks a passfile. And a line with a wildcard for the user matches, so the
password field can be reached without naming the role.

The file is only a secret if the filesystem agrees.

```console runnable
$ cd /home/learner/lab/conn && printf '%s\n' "*:*:*:app:labpass" > pgpass && chmod 644 pgpass && PGPASSFILE=/home/learner/lab/conn/pgpass psql -At -w -c "select 1" "host=127.0.0.1 port=6251 dbname=postgres user=app" 2>&1 | head -2; chmod 600 pgpass && printf "back at 600: "; PGPASSFILE=/home/learner/lab/conn/pgpass psql -At -w -c "select current_user" "host=127.0.0.1 port=6251 dbname=postgres user=app"
WARNING: password file "/home/learner/lab/conn/pgpass" has group or world access; permissions should be u=rw (0600) or less
psql: error: connection to server at "127.0.0.1", port 6251 failed: fe_sendauth: no password supplied
back at 600: app
```

At mode 644, libpq prints `has group or world access`, declines to read the file, and then
fails exactly as it did with no file at all. Nothing in the protocol asked for that check;
the library decided that a file anyone can read is not a password file. Back at 600 the
same connection works. A driver in another language that claims to support `.pgpass` has
to implement that check too, or it is not supporting `.pgpass`.

## What the client is allowed to demand

Authentication is usually described from the server's side: `pg_hba.conf` decides. The
client gets a say as well, and `require_auth` is it.

```console runnable
$ cd /home/learner/lab/conn && for R in none password md5 scram-sha-256 "!password" "scram-sha-256,password" trust; do printf "%-24s " "require_auth=$R"; PGPASSFILE=/home/learner/lab/conn/pgpass psql -At -w -c "select current_user" "host=127.0.0.1 port=6251 dbname=postgres user=app require_auth=$R" 2>&1 | head -1; done
require_auth=none        psql: error: connection to server at "127.0.0.1", port 6251 failed: authentication method requirement "none" failed: server requested SASL authentication
require_auth=password    psql: error: connection to server at "127.0.0.1", port 6251 failed: authentication method requirement "password" failed: server requested SASL authentication
require_auth=md5         psql: error: connection to server at "127.0.0.1", port 6251 failed: authentication method requirement "md5" failed: server requested SASL authentication
require_auth=scram-sha-256 app
require_auth=!password   app
require_auth=scram-sha-256,password app
require_auth=trust       psql: error: invalid require_auth value: "trust"
```

`app` is behind `scram-sha-256`. Demanding `none` fails with `server requested SASL
authentication` - the client was told to accept no authentication at all and the server
asked for some. Demanding `password` or `md5` fails the same way, and that is the point of
the option: the client refuses to send a password in a weaker form than it asked for, so a
server that has been replaced by something that asks for cleartext gets nothing.
`scram-sha-256` succeeds. `!password` - anything except plain password - succeeds. A list
succeeds if the method used is in it. And `trust` is not a value at all, because `trust` is
a server-side rule and not an authentication exchange.

The same options against the trusted role, and the one that needs encryption.

```console runnable
$ cd /home/learner/lab/conn && printf "%-26s " "learner, trusted"; psql -At -w -c "select current_user" "host=127.0.0.1 port=6251 dbname=postgres user=learner require_auth=none" 2>&1 | head -1; printf "%-26s " "learner, demanding scram"; psql -At -w -c "select 1" "host=127.0.0.1 port=6251 dbname=postgres user=learner require_auth=scram-sha-256" 2>&1 | head -1; printf "%-26s " "channel_binding=require"; PGPASSFILE=/home/learner/lab/conn/pgpass psql -At -w -c "select 1" "host=127.0.0.1 port=6251 dbname=postgres user=app channel_binding=require" 2>&1 | head -1
learner, trusted           learner
learner, demanding scram   psql: error: connection to server at "127.0.0.1", port 6251 failed: authentication method requirement "scram-sha-256" failed: server did not complete authentication
channel_binding=require    psql: error: connection to server at "127.0.0.1", port 6251 failed: channel binding required, but SSL not in use
```

`learner` on 6251 matches a `trust` line, so no authentication happens, and
`require_auth=none` is satisfied. Demanding `scram-sha-256` of that same connection fails
with `server did not complete authentication`, which is the honest description: the server
did not ask for anything, so the demand could not be met. `channel_binding=require` fails
with `channel binding required, but SSL not in use`, because channel binding ties the SCRAM
exchange to the TLS channel and there is no channel here.

## The six values of sslmode, against a server without it

```console runnable
$ cd /home/learner/lab/conn && for M in disable allow prefer require verify-ca verify-full; do printf "%-13s " "$M"; psql -At -w -c "select 1" "host=127.0.0.1 port=6251 dbname=postgres user=learner sslmode=$M" 2>&1 | head -1; done
disable       1
allow         1
prefer        1
require       psql: error: connection to server at "127.0.0.1", port 6251 failed: server does not support SSL, but SSL was required
verify-ca     psql: error: connection to server at "127.0.0.1", port 6251 failed: server does not support SSL, but SSL was required
verify-full   psql: error: connection to server at "127.0.0.1", port 6251 failed: server does not support SSL, but SSL was required
```

Three connect and three do not. `disable` does not ask. `allow` and `prefer` ask and accept
being told no - `prefer` is the compiled-in default, which is why almost every connection in
this course has sent an `SSLRequest` nobody wrote. `require`, `verify-ca` and `verify-full`
all fail with the same message, `server does not support SSL, but SSL was required`.

The three that fail are three different promises, and the error does not distinguish them
because none of them got far enough to differ. `require` means encrypted. `verify-ca` means
encrypted and the certificate is signed by a CA I trust. `verify-full` means that and the
name on the certificate is the host I asked for. Only the third one is protection against
talking to the wrong server, and `require` on its own is encryption with no idea who is on
the other end.

`sslnegotiation` is the newer option beside it.

```console runnable
$ cd /home/learner/lab/conn && printf "%-24s " "direct, weak sslmode"; psql -At -w -c "select 1" "host=127.0.0.1 port=6251 dbname=postgres user=learner sslnegotiation=direct" 2>&1 | head -1; printf "%-24s " "direct, sslmode=require"; psql -At -w -c "select 1" "host=127.0.0.1 port=6251 dbname=postgres user=learner sslmode=require sslnegotiation=direct" 2>&1 | head -1; printf "%-24s " "postgres, sslmode=require"; psql -At -w -c "select 1" "host=127.0.0.1 port=6251 dbname=postgres user=learner sslmode=require sslnegotiation=postgres" 2>&1 | head -1
direct, weak sslmode     psql: error: weak sslmode "prefer" may not be used with sslnegotiation=direct (use "require", "verify-ca", or "verify-full")
direct, sslmode=require  psql: error: connection to server at "127.0.0.1", port 6251 failed: SSL error: unexpected eof while reading
postgres, sslmode=require psql: error: connection to server at "127.0.0.1", port 6251 failed: server does not support SSL, but SSL was required
```

`direct` starts TLS immediately instead of asking the server's permission first, which saves
a round trip. It refuses to be combined with a weak `sslmode`: `weak sslmode "prefer" may
not be used with sslnegotiation=direct`, because a direct handshake has no way to fall back.
With `sslmode=require` it tries, and gets `SSL error: unexpected eof while reading` - the
server read a TLS client hello as a startup packet and closed the connection. The `postgres`
negotiation, which is the default, gets the civil answer instead.

## The protocol version nobody negotiated

```console runnable
$ cd /home/learner/lab/conn && for V in default 3.0 3.2; do case $V in default) O="";; *) O="max_protocol_version=$V ";; esac; printf "%-10s " "$V"; python3 -c "import psycopg,sys; c=psycopg.connect(sys.argv[1]); print('negotiated', c.info.full_protocol_version); c.close()" "${O}host=127.0.0.1 port=6251 dbname=postgres user=learner"; done
default    negotiated 30000
3.0        negotiated 30000
3.2        negotiated 30002
```

A default connection negotiates 3.0. Asking for 3.0 gets 3.0. Asking for 3.2 gets 3.2, so
the server has it. The default is the old one, on purpose: libpq will not ask for a newer
protocol version than it has to, so that a client built against a new library still talks to
an old server without a failed attempt. If you want the newer protocol you ask for it, and
`min_protocol_version` is how you refuse the old one.

## What the driver did to your string

A driver does not hand your string to libpq untouched.

```console runnable
$ cd /home/learner/lab/conn && python3 -c "import psycopg; c = psycopg.connect('host=127.0.0.1 port=6251 dbname=postgres user=learner application_name=py-app password=labpass'); i = c.info; print('dsn        ', i.dsn); print('host       ', i.host, 'port', i.port, 'db', i.dbname, 'user', i.user); print('parameters ', sorted(i.get_parameters())); print('the word password is in the dsn:', 'password' in i.dsn); c.close()"
dsn         user=learner dbname=postgres host=127.0.0.1 hostaddr=127.0.0.1 port=6251 application_name=py-app sslcertmode=allow
host        127.0.0.1 port 6251 db postgres user learner
parameters  ['application_name', 'dbname', 'host', 'hostaddr', 'port', 'sslcertmode', 'user']
the word password is in the dsn: False
```

Four things happened to that string. The options were reordered into the library's own
order. `hostaddr=127.0.0.1` was added - psycopg resolved the name itself so that the
connection attempt would not block in the resolver, which is exactly the option the
`hostaddr` section above said a pooler sets for you. `sslcertmode=allow` was added. And the
password is gone: the word `password` does not appear in the dsn at all, so a program that
logs `conn.info.dsn` when a connection fails is not logging the secret.

The same library will build a string for you from keyword arguments.

```console runnable
$ cd /home/learner/lab/conn && python3 -c "from psycopg.conninfo import conninfo_to_dict, make_conninfo; print(sorted(conninfo_to_dict('postgresql://learner@127.0.0.1:6251/postgres?application_name=app').items())); print(make_conninfo(host='127.0.0.1', port=6251, dbname='postgres', application_name='app')); print(make_conninfo('host=127.0.0.1 port=6251', dbname='postgres', application_name='app'))"
[('application_name', 'app'), ('dbname', 'postgres'), ('host', '127.0.0.1'), ('port', '6251'), ('user', 'learner')]
host=127.0.0.1 port=6251 dbname=postgres application_name=app
host=127.0.0.1 port=6251 dbname=postgres application_name=app
```

`conninfo_to_dict` parses a URI into the options it means. `make_conninfo` goes the other
way, from keyword arguments to a string. And the third call shows the form an application
actually uses: a base string from configuration, plus the per-process options the code
knows about, merged into one. That is the shape to copy - one string in the environment
naming the server, and `application_name` added by the program that knows its own name.

## What psql will tell you about a connection it has

```console runnable
$ cd /home/learner/lab/conn && PGPASSFILE=/home/learner/lab/conn/pgpass psql -X -w -c "\conninfo" "host=127.0.0.1 port=6251 dbname=postgres user=app" | sed -E "s/^( Backend PID +\| ).*$/\1<pid>/"
      Connection Information
      Parameter       |   Value   
----------------------+-----------
 Database             | postgres
 Client User          | app
 Host                 | 127.0.0.1
 Server Port          | 6251
 Options              | 
 Protocol Version     | 3.0
 Password Used        | true
 GSSAPI Authenticated | false
 Backend PID          | <pid>
 SSL Connection       | false
 Superuser            | off
 Hot Standby          | off
(12 rows)
```

Twelve rows, and `Password Used | true` is the one that answers a question nothing else
does: this connection sent a password. Over a socket the table is different.

```console runnable
$ cd /home/learner/lab/conn && psql -X -w -c "\conninfo" "host=/home/learner/lab/conn port=6251 dbname=postgres user=learner" | sed -E "s/^( Backend PID +\| ).*$/\1<pid>/"
            Connection Information
      Parameter       |         Value          
----------------------+------------------------
 Database             | postgres
 Client User          | learner
 Socket Directory     | /home/learner/lab/conn
 Server Port          | 6251
 Options              | 
 Protocol Version     | 3.0
 Password Used        | false
 GSSAPI Authenticated | false
 Backend PID          | <pid>
 SSL Connection       | false
 Superuser            | on
 Hot Standby          | off
(12 rows)
```

`Socket Directory` in place of `Host`, `Password Used | false`, and `Superuser | on`,
because `learner` owns this cluster. The backend pid is masked here because it changes on
every connection; everything else in both tables is the same on every run.

## What the server wrote down

```console runnable
$ cd /home/learner/lab/conn && printf '%s\n' "log_connections = 'all'" "log_disconnections = on" "log_line_prefix = '%m [%p] %q%u@%d app=%a '" >> a/postgresql.conf && psql -X -w -tAc "select pg_reload_conf()" "host=127.0.0.1 port=6251 dbname=postgres user=learner" > /dev/null && PGPASSFILE=/home/learner/lab/conn/pgpass psql -At -w -c "select 1" "host=127.0.0.1 port=6251 dbname=postgres user=app application_name=billing-worker" > /dev/null && sleep 1 && grep "billing-worker" a.log | sed -E "s/^[0-9-]+ [0-9:.]+ [A-Z]+/TIME/; s/\[[0-9]+\]/[PID]/; s/port=[0-9]+/port=NNNNN/; s/session time: [0-9:.]+/session time: H:MM:SS.mmm/; s/total=[0-9.]+ ms, fork=[0-9.]+ ms, authentication=[0-9.]+ ms/total=N ms, fork=N ms, authentication=N ms/"
TIME [PID] app@postgres app=[unknown] LOG:  connection authorized: user=app database=postgres application_name=billing-worker
TIME [PID] app@postgres app=billing-worker LOG:  connection ready: setup total=N ms, fork=N ms, authentication=N ms
TIME [PID] app@postgres app=billing-worker LOG:  disconnection: session time: H:MM:SS.mmm user=app database=postgres host=127.0.0.1 port=NNNNN
```

Three lines for one connection. `connection authorized` names the role, the database and the
application. `connection ready` breaks the setup time into forking and authenticating, which
is new enough to be worth knowing exists - it is how you find out that your connection
latency is authentication rather than the network. `disconnection` gives the session's
length and the client's port.

Look at the first line again. Its prefix says `app=[unknown]` while its body says
`application_name=billing-worker`. The prefix is filled in from the session's state, and at
the moment authorization is logged the startup packet's parameters have not been applied yet;
the message body carries them because the authorization code was handed them directly. One
log line, two different answers to the same question, and the body is the one to trust.

## Where the string leaks

```console runnable
$ cd /home/learner/lab/conn && (psql -X -w -c "select pg_sleep(4)" "host=127.0.0.1 port=6251 dbname=postgres user=app password=labpass" > /dev/null 2>&1 &) ; sleep 1; ps -eo args | grep "[p]sql -X -w" | sed -E "s/password=[^ \"]*/password=<it is right there>/" | head -1; wait 2>/dev/null; sleep 4
/usr/lib/postgresql/18/bin/psql -X -w -c select pg_sleep(4) host=127.0.0.1 port=6251 dbname=postgres user=app password=<it is right there>
```

The password is in the process listing, masked here only because this lesson will not print
it. Anything on that machine that can run `ps` has it. `PGPASSWORD` is no better - it is in
`/proc/<pid>/environ`, readable by the same people. The password file is the only one of the
four places that is not visible to another process, and that is the whole argument for it.

The matching argument for the rest of the string is smaller but real: a connection string in
a shell command ends up in shell history, in a CI job's log, and in the `ps` output of
whatever ran it. A service file and a password file keep both halves out of all three.

## Asking whether a server is there

```console runnable
$ cd /home/learner/lab/conn && pg_isready -d "postgresql://learner@127.0.0.1:6251/postgres"; echo "[exit $?]"; pg_isready -d "postgresql://learner@127.0.0.1:1/postgres"; echo "[exit $?]"; pg_isready -d "host=127.0.0.1,127.0.0.1 port=1,6251 dbname=postgres"; echo "[exit $?]"
127.0.0.1:6251 - accepting connections
[exit 0]
127.0.0.1:1 - no response
[exit 2]
127.0.0.1,127.0.0.1:1,6251 - accepting connections
[exit 0]
```

`pg_isready` makes a connection, learns whether a server answered, and throws it away. It
takes exactly the same strings - a URI, a keyword string, a multi-host list - and reports the
host it reached. Exit nought is accepting connections, exit two is no response, and for a
multi-host string it prints the whole list and tells you the attempt succeeded. That is the
check to put in front of a migration, not a `select 1` through your application's pool.

## Clearing up

```console runnable
$ cd /home/learner/lab/conn && /usr/lib/postgresql/18/bin/pg_ctl -D a -m fast stop > /dev/null && /usr/lib/postgresql/18/bin/pg_ctl -D b -m fast stop > /dev/null && cd /home/learner/lab && rm -rf conn && ls -A /home/learner/lab; printf "postgres -D processes %s\n" "$(ps -eo args | grep -c '[p]ostgres -D')"
postgres -D processes 1
```

Both lab clusters are stopped and their directory is gone. The one `postgres -D` still
running is the course cluster's postmaster, which nothing in this lesson touched.

```quiz
id: q-cs-service-beats-env
question: With `PGSERVICEFILE` pointing at a file whose `[primary]` block sets `port=6251` and `application_name=from-service`, the string `service=primary` connected to 6251 as `from-service` even with `PGPORT=6252` and `PGAPPNAME=from-env` both set. What does that establish about the four places an option can come from?
options:
  - text: The service file overrides the environment, so the order is the connection string, then the service file, then the environment, then the compiled-in default
    correct: true
    explain: The same file lost to an explicit `application_name=from-string port=6252` in the string, which connected to 6252 as `from-string`. So the string is above the file and the file is above the environment. An application that sets `PGHOST` in a container and also ships a service file naming a host connects to the host in the file.
  - text: The environment is read only when no connection string is given at all, so setting any option in the string disables it
    why: The environment-only row gave `from-env` with an empty string, but the string-and-environment row kept `from-string` for `application_name` while nothing in that string set anything else. An option in a string does not switch off the environment for other options.
  - text: A service name is expanded by psql before libpq sees it, so the environment never gets a chance
    why: psql has no connection logic of its own. The expansion is in libpq, which is why `service=` works from a three-line C program and from psycopg without either of them implementing it.
  - text: Both lost because `application_name` in particular cannot be set from the environment
    why: It can - `PGAPPNAME` is in the defaults table beside its option, and the environment-only row set it successfully to `from-env`. It lost to the file, not to a restriction.
```
```quiz
id: q-cs-timeout-is-per-host
question: One unreachable address with `connect_timeout=2` waited out one timeout. Three hosts, the first two unreachable, with the same `connect_timeout=2`, waited out two before succeeding on the third. What does an application need to know from that?
options:
  - text: The timeout bounds each host's attempt rather than the whole string, so the worst case is the timeout multiplied by the number of hosts
    correct: true
    explain: Five hosts at `connect_timeout=5` can take twenty-five seconds to fail. A request handler that gives up after ten seconds has given up while libpq is still working through the list, and the connection it was waiting for may still arrive afterwards.
  - text: The timeout applies to the whole attempt, and the second measurement was slower only because three connections were made instead of one
    why: Only one connection was made in each case - the third host answered. The extra time is two timeouts waited out at two seconds each, which is the timeout being spent twice.
  - text: A host that is unreachable is retried, so the two seconds were doubled by a retry rather than by a second host
    why: libpq does not retry a host inside one attempt. It moves to the next entry in the list, which is what the measurement shows - the first two entries cost one timeout each and the third succeeded.
  - text: The timeout is per host only when `target_session_attrs` is set, since that is what makes libpq walk the list
    why: Neither measurement set it, and the list was walked anyway. `target_session_attrs` decides which hosts are acceptable, not whether the list is tried in order.
```
```quiz
id: q-cs-options-space
question: The string `host=127.0.0.1 port=6251 dbname=postgres user=learner options=-c statement_timeout=3s` failed with `invalid connection option "statement_timeout"`. The setting exists. What went wrong?
options:
  - text: The connection string is split on spaces, so `statement_timeout=3s` was read as a second keyword and the value of `options` was only the `-c`
    correct: true
    explain: The error names the setting you were trying to pass, which makes it look as though the setting was rejected by the server. It never reached the server. Quoting the value, escaping the space with a backslash, or writing `%20` in a URI all work, and the last of those also needs `%3D` for the equals sign.
  - text: Only one setting may be passed in `options`, and the string tried to pass two
    why: Two work. `options='-c statement_timeout=6s -c lock_timeout=1s'` set both, which is the normal case for an application that wants both timeouts.
  - text: The setting `statement_timeout` cannot be set from `options` because it is changeable only after login
    why: It was set from `options` in the next four rows of the same measurement, arriving as `3s`, `4s`, `5s` and `6s`. The switch is applied at backend startup.
  - text: The server rejected the setting because the units were spelled out, and `options` requires a plain number
    why: Nothing was rejected by the server. A setting the server really does not recognise gives `FATAL unrecognized configuration parameter` from the far side after authentication, which is a visibly different failure.
```
```quiz
id: q-cs-primary-is-not-read-write
question: Over a list that put the read-only cluster first, `target_session_attrs=primary` accepted it and `target_session_attrs=read-write` skipped it. Both clusters reported `in_recovery false`. What is the difference between the two checks?
options:
  - text: One asks whether the server is a standby and the other asks whether the session can write, so a primary that has been set read-only answers yes to `primary` and no to `read-write`
    correct: true
    explain: The read-only cluster differed from the other one in exactly one setting, `default_transaction_read_only`, and that is what `read-write` looked at. If the code needs to write, ask for `read-write`. `primary` is for when you need the original rather than a copy.
  - text: The value `primary` is an older spelling kept for compatibility and matches any host, which is why it took the first one
    why: Asking for `standby` on the same list rejected both hosts and failed with `server is not in hot standby mode`, so these values really are checked. The first host was taken because it passed the check.
  - text: Asking for `read-write` reconnects to find a writable host and `primary` does not, so only the first one saw the second cluster
    why: Both walk the same list in the same order. The difference is the test applied to each host, not how many hosts are visited.
  - text: The read-only cluster was in recovery, so `primary` rejected it and the answer came from the other one
    why: Both reported `in_recovery false`, which was measured directly on each port. Neither is a standby.
```
```quiz
id: q-cs-negative-timeout
question: In a row of deliberately malformed options, `nosuch=1`, `port=abc`, `sslmode=sometimes` and `target_session_attrs=maybe` were each refused with their own message, and `connect_timeout=-5` connected. Why does that one matter more than the four that failed?
options:
  - text: A negative timeout means no timeout, so a configuration that gets the sign wrong has switched the timeout off rather than made it short
    correct: true
    explain: The four that failed fail loudly, at the client, before anything connects. This one succeeds and leaves the connection unbounded, which shows up much later as an attempt that hangs rather than as a bad value.
  - text: It connected because the value was clamped to the compiled-in default, which is two seconds
    why: There is no compiled-in default for `connect_timeout` - the defaults table shows it empty, which is the same thing as no timeout. There is nothing to clamp to.
  - text: Negative numbers are valid for every integer option, so the measurement says nothing specific about this one
    why: Writing `port=abc` shows that integer options are validated at all. The point here is what this option's validator accepts, and it accepts a negative value as meaning unbounded.
  - text: The timeout was ignored because the host was local, and a socket connection cannot time out
    why: The connection was to 127.0.0.1 over TCP, and the same host with `connect_timeout=1` also connected. The value was accepted, not skipped.
```
```quiz
id: q-cs-passfile-host-field
question: A password file line reading `localhost:6251:postgres:app:labpass` did not supply a password for a connection made with `host=127.0.0.1`, while `127.0.0.1:6251:postgres:app:labpass` did. What is being compared?
options:
  - text: The host as written in the connection string, not the address it resolves to, so a name in the file matches only a connection that used that name
    correct: true
    explain: It is the same reason `hostaddr` breaks a password file - the lookup has a name to match only if the string gave one. The fix is to write the file in whatever form the application's connection string uses, or to wildcard the field.
  - text: The file was read in order and stopped at the first line, which was a different one
    why: Each of the five lines in that measurement was the only line in the file when it was tested. The `localhost` line was the whole file and still did not match.
  - text: The name `localhost` resolves to the IPv6 loopback on this machine, so it matched a different address
    why: No resolution happens on the file's side at all. A line naming `[::1]` would have failed against a `127.0.0.1` connection for the same reason this one did.
  - text: The database field also has to match, and `postgres` is not the real database name
    why: The database really is `postgres`. The line naming `otherdb` in the same measurement is the one that tested the database field, and it failed for that reason.
```
```quiz
id: q-cs-require-auth-none
question: Against a role behind `scram-sha-256`, `require_auth=none` failed with `server requested SASL authentication`, and `require_auth=scram-sha-256` succeeded. What is the option for?
options:
  - text: It lets the client state which authentication exchanges it will take part in, so a server asking for a weaker one gets nothing
    correct: true
    explain: Demanding `password` or `md5` failed the same way. That is the protection - a server replaced by something that asks for a cleartext password never receives one, because the client refuses the exchange rather than completing it and complaining afterwards. The negated form `!password` and a comma-separated list both work.
  - text: It selects which method the client prefers, and the connection failed because `none` sorted before the method the server offered
    why: There is no preference order being applied. `none` means the client will accept no authentication at all, and the server asked for some, so the requirement was not met.
  - text: It is the client half of `pg_hba.conf` and has to name the same method the server's rule names, including `trust`
    why: The value `trust` is not valid at all, and the refusal says so. It is a server-side rule meaning no exchange happens, and the client spelling for that is `none`.
  - text: It only affects whether a password file is consulted, so `none` prevented the file from being read
    why: The file was in place and named by `PGPASSFILE` for every row of that measurement, and `scram-sha-256` used it successfully. The option governs the exchange, not where the password comes from.
```
```quiz
id: q-cs-passfile-mode
question: At mode 644 the password file produced `has group or world access`, libpq declined to read it, and the connection then failed exactly as it had with no file at all. Which part of the system decided that?
options:
  - text: The client library, on its own, with nothing in the protocol asking for it
    correct: true
    explain: The server never learns that a file exists. libpq decided that a file anyone can read is not a password file, warned, and carried on as though it had nothing. A driver in another language that claims to support a password file has to implement this check too, or it is not supporting the same thing.
  - text: The server, which refuses an authentication attempt from a client whose password file is world-readable
    why: The server cannot see the client's filesystem. The warning is printed by the client before anything is sent, and the failure that follows is `fe_sendauth`, which is also the client's.
  - text: The operating system, which refused to open the file at that mode
    why: Mode 644 is readable by its owner. The file was opened and its mode inspected, which is how the warning can name the problem so precisely.
  - text: psql, which checks the file before handing the connection string to the library
    why: psql passes the string straight to `PQconnectdb`. The same check fires from any program that links libpq, which is the reason it is worth knowing about rather than a psql convenience.
```
```quiz
id: q-cs-driver-rewrote-it
question: A psycopg connection made with `host=127.0.0.1 ... password=labpass` reported its dsn as `user=learner dbname=postgres host=127.0.0.1 hostaddr=127.0.0.1 port=6251 application_name=py-app sslcertmode=allow`. Two options appear that were not written and one that was written is gone. What is going on?
options:
  - text: The driver resolved the host itself and passed the address as `hostaddr` so the attempt would not block in the resolver, added a default for `sslcertmode`, and leaves the password out of the dsn it reports
    correct: true
    explain: It is the same `hostaddr` the earlier section described a pooler setting for you, arriving here from the driver instead. And the omission is useful - a program that logs the dsn when a connection fails is not logging the secret, which is why that is the thing to log.
  - text: The dsn is the server's view of the connection, so it shows what the server resolved and not what the client sent
    why: The server has no view of a dsn. This string is built by the client from the options it used, which is why the password could be left out of it at all.
  - text: The password was moved into the password file, which is why it no longer appears in the string
    why: Nothing was written to a file. The password was used for this connection and is simply not reported, which the measurement confirms by testing whether the word appears in the dsn at all.
  - text: The option `hostaddr` was already implied by writing a numeric address, so libpq filled it in and psycopg only reported it
    why: The earlier measurement with plain psql and the same numeric host did not report `hostaddr`, and the course has read the defaults table where it is empty. The driver added it.
```

## What to remember

A connection string has four spellings and they all reach the same socket. The keyword form is `host=... port=... dbname=...`, the URI form is `postgresql://user@host:port/dbname?option=value`, a service entry is one word standing for a block in a file, and the environment is `PGHOST`, `PGPORT`, `PGDATABASE` and thirty-two others. The four are not alternatives you choose between once: a real connection usually draws from three of them at the same time, which is why the order matters.

The order is the string first, then the service entry, then the environment, then the compiled-in default. A service entry beats the environment, which is the one most people get backwards, because it means a `PGPORT` exported in a shell cannot redirect a connection that names a service. The string beats the service entry, so `service=primary port=6262` connects to 6262.

`connect_timeout` is per host, not per connection. With three hosts in the list and `connect_timeout=2`, a client that finds the first two unreachable waits four seconds before it reaches the third, and a connection attempt has no overall deadline of its own. A negative value, or zero, means no timeout at all, so `connect_timeout=-5` connects rather than failing.

`hostaddr` is the address libpq dials and `host` is the name everything else uses: the name in a certificate, the name in a `.pgpass` line, the name in an error message. Given both, the resolver is never consulted, which is how a connection to `host=nosuchname.invalid hostaddr=127.0.0.1` succeeds. Given `host` alone, a name that does not resolve fails before a packet is sent.

`options` hands `-c setting=value` to the backend at startup, and the space inside it has to survive the parser twice. Unquoted, `options=-c statement_timeout=3s` is read as two options and the second one is rejected as `invalid connection option "statement_timeout"`. Single-quoted, backslash-escaped, or percent-encoded in a URI, it works. A setting the server does not know is a `FATAL` from the backend, not a client-side complaint, because the client never reads the value.

`target_session_attrs` is what the client checks after connecting and before handing the connection back. `read-write` asks whether the session can write, `primary` asks whether the server is out of recovery, and those are two different questions: a primary with `default_transaction_read_only = on` answers yes to `primary` and no to `read-write`. `any` accepts the first host that answers, `standby` and `prefer-standby` ask the recovery question the other way, and the one that falls back rather than failing is `prefer-standby`.

The host list and the port list have to line up: one port for every host, or exactly one port for all of them. Two hosts and one port is fine, one host and two ports is `could not match 2 port numbers to 1 hosts`. `load_balance_hosts=random` shuffles the list per connection rather than always starting at the front, which is the difference between a list used for failover and a list used as a pool.

A password can come from the string, from `PGPASSWORD`, or from a password file, and the file is matched field by field: host, port, database, user, password, with `*` matching anything. The host field is compared as written, so a `localhost:...` line does not match a connection to `127.0.0.1`. A file that is group or world readable is refused with a warning and the connection then fails for want of a password, which is the one permission check libpq makes on your behalf.

`require_auth` lets the client state what it will accept. Against a server asking for SCRAM, `require_auth=none` fails with `authentication method requirement "none" failed: server requested SASL authentication` - the client hangs up rather than answering. `!password` means anything except cleartext, a comma-separated list means any of these, and the value is checked by the client, so `require_auth=trust` is rejected locally as an invalid value.

`sslmode` has six values and only three of them connect to a server with SSL off: `disable`, `allow` and `prefer`. `prefer` is the default, which means an ordinary connection string silently accepts a plaintext connection. `require` and above fail with `server does not support SSL, but SSL was required`. `sslnegotiation=direct` skips the `SSLRequest` round trip and refuses to be combined with a weak `sslmode`.

Everything in the string is visible in `ps` to anyone on the client machine, password included, because `psql` and most drivers take it as an argument. The server sees it too: `log_connections = 'all'` writes an `authorized` line, a `ready` line with the setup timing, and a `disconnection` line with the session duration, and `application_name` is what makes those three lines greppable. The `authorized` line is written before the startup packet's `application_name` has been applied, so its prefix says `app=[unknown]` while its body names the application.

## Practical tasks

```task
id: cs-t1
title: "The four spellings and the order they win in"
folder: /home/learner/lab/cs-t1
timeout: 300
setup: |
  set -e
  B=/usr/lib/postgresql/18/bin
  W=/home/learner/lab/cs-t1
  for D in $W/a $W/b; do if [ -d $D ]; then $B/pg_ctl -D $D -m immediate stop > /dev/null 2>&1 || true; fi; done
  rm -rf $W
  mkdir -p $W
  cd $W
  $B/initdb -D a -U learner --auth=trust -E UTF8 --no-sync > a-initdb.log 2>&1
  $B/initdb -D b -U learner --auth=trust -E UTF8 --no-sync > b-initdb.log 2>&1
  printf '%s\n' "port = 6261" "listen_addresses = '127.0.0.1'" "unix_socket_directories = '$W'" "fsync = off" "cluster_name = 'ca'" >> a/postgresql.conf
  printf '%s\n' "port = 6262" "listen_addresses = '127.0.0.1'" "unix_socket_directories = '$W'" "fsync = off" "cluster_name = 'cb'" "default_transaction_read_only = on" >> b/postgresql.conf
  $B/pg_ctl -D a -l a.log -w start > /dev/null
  $B/pg_ctl -D b -l b.log -w start > /dev/null
  printf '%s\n' "[primary]" "host=127.0.0.1" "port=6261" "dbname=postgres" "user=learner" "application_name=from-service" "[reporting]" "host=127.0.0.1" "port=6262" "dbname=postgres" "user=learner" "application_name=reports" > $W/svc.conf
goal: |
  Two clusters are running, ca on port 6261 and cb on port 6262, both with a socket in this folder, and a service file svc.conf naming them primary and reporting. Write the same connection four ways, read a service entry by name, and establish which spelling wins when two of them disagree.
  spellings.txt: the keyword form, the URI form, the URI form with the socket directory in its query string, and the keyword form over the socket, each printing the cluster_name it reached; then one URI carrying application_name and an options setting in its query string; then what pg_isready makes of four strings with its exit status beside each.
  service.txt: the service file as written, then three service names including one that does not exist, then the same entry named through PGSERVICE, then PGSERVICE with no service file in sight.
  precedence.txt: the port and application_name reported for six connections - string only, environment only, string against environment, service only, service against environment, and service against string.
  reported.txt: what psycopg says about a connection it has made, both directions of conninfo_to_dict and make_conninfo, and the twelve rows psql prints for the backslash conninfo command with the backend PID masked.
hints:
  - 'The four spellings are host=... port=..., postgresql://user@host:port/db, the same URI with ?host=<dir>, and host=<dir> for the socket.'
  - 'current_setting(''cluster_name'') says which of the two clusters answered.'
  - 'In a URI query string a space is %20 and an equals sign is %3D, so options=-c%20statement_timeout%3D8s.'
  - 'PGSERVICEFILE names the file and service=<name> or PGSERVICE picks the block; a name that is not in the file is an error from libpq.'
  - 'For the precedence rows set PGPORT and PGAPPNAME in front of psql and compare what current_setting reports with what you asked for.'
  - 'psycopg exposes the string it used as connection.info.dsn, and psycopg.conninfo has conninfo_to_dict and make_conninfo.'
solution: |
  cd /home/learner/lab/cs-t1
  W=/home/learner/lab/cs-t1
  echo "=== one connection, four spellings" > $W/spellings.txt
  for S in "host=127.0.0.1 port=6261 dbname=postgres user=learner" "postgresql://learner@127.0.0.1:6261/postgres" "postgresql://learner@/postgres?host=$W&port=6261" "host=$W port=6261 dbname=postgres"; do
    printf "%-64s " "$S" >> $W/spellings.txt
    psql -At -w -c "select current_setting('cluster_name')" "$S" >> $W/spellings.txt
  done
  echo "--- and the same options in a URI query string" >> $W/spellings.txt
  psql -At -w -c "select current_setting('application_name') || '  ' || current_setting('statement_timeout')" "postgresql://learner@127.0.0.1:6261/postgres?application_name=uri-app&options=-c%20statement_timeout%3D8s" >> $W/spellings.txt
  echo "--- what pg_isready makes of each" >> $W/spellings.txt
  for S in "postgresql://learner@127.0.0.1:6261/postgres" "host=127.0.0.1 port=6262 dbname=postgres" "host=127.0.0.1,127.0.0.1 port=1,6261 dbname=postgres" "postgresql://learner@127.0.0.1:1/postgres"; do
    O=$(pg_isready -d "$S")
    E=$?
    printf "%s  [exit %s]\n" "$O" "$E" >> $W/spellings.txt
  done
  echo "=== a file of connections" > $W/service.txt
  cat $W/svc.conf >> $W/service.txt
  echo "--- one word each" >> $W/service.txt
  export PGSERVICEFILE=$W/svc.conf
  for S in primary reporting nosuch; do
    printf "%-18s " "service=$S" >> $W/service.txt
    psql -At -w -c "select current_setting('cluster_name') || '  ' || current_setting('application_name')" "service=$S" 2>&1 | head -1 >> $W/service.txt
  done
  printf "%-18s " "PGSERVICE" >> $W/service.txt
  PGSERVICE=reporting psql -At -w -c "select current_setting('cluster_name')" "" >> $W/service.txt
  unset PGSERVICEFILE
  printf "%-18s " "no file at all" >> $W/service.txt
  PGSERVICE=reporting psql -At -w -c "select 1" "" 2>&1 | head -1 >> $W/service.txt
  echo "=== which spelling wins" > $W/precedence.txt
  Q="select current_setting('port') || '  ' || current_setting('application_name')"
  export PGSERVICEFILE=$W/svc.conf
  printf "%-28s " "string only" >> $W/precedence.txt
  psql -At -w -c "$Q" "host=127.0.0.1 port=6261 dbname=postgres user=learner application_name=from-string" >> $W/precedence.txt
  printf "%-28s " "environment only" >> $W/precedence.txt
  PGHOST=127.0.0.1 PGPORT=6261 PGDATABASE=postgres PGAPPNAME=from-env psql -At -w -c "$Q" "" >> $W/precedence.txt
  printf "%-28s " "string against environment" >> $W/precedence.txt
  PGPORT=6262 PGAPPNAME=from-env psql -At -w -c "$Q" "host=127.0.0.1 port=6261 dbname=postgres user=learner application_name=from-string" >> $W/precedence.txt
  printf "%-28s " "service only" >> $W/precedence.txt
  psql -At -w -c "$Q" "service=primary" >> $W/precedence.txt
  printf "%-28s " "service against environment" >> $W/precedence.txt
  PGAPPNAME=from-env PGPORT=6262 psql -At -w -c "$Q" "service=primary" >> $W/precedence.txt
  printf "%-28s " "service against string" >> $W/precedence.txt
  psql -At -w -c "$Q" "service=primary application_name=from-string port=6262" >> $W/precedence.txt
  unset PGSERVICEFILE
  echo "=== what the client reports about its own connection" > $W/reported.txt
  python3 -c "import psycopg; c = psycopg.connect('host=127.0.0.1 port=6261 dbname=postgres user=learner application_name=py-app password=labpass'); i = c.info; print('dsn        ', i.dsn); print('host       ', i.host, 'port', i.port, 'db', i.dbname, 'user', i.user); print('parameters ', sorted(i.get_parameters())); print('the word password is in the dsn:', 'password' in i.dsn); c.close()" >> $W/reported.txt
  echo "--- and the two directions of the same string" >> $W/reported.txt
  python3 -c "from psycopg.conninfo import conninfo_to_dict, make_conninfo; print(sorted(conninfo_to_dict('postgresql://learner@127.0.0.1:6261/postgres?application_name=app').items())); print(make_conninfo(host='127.0.0.1', port=6261, dbname='postgres', application_name='app')); print(make_conninfo('host=127.0.0.1 port=6261', dbname='postgres', application_name='app'))" >> $W/reported.txt
  echo "--- what psql says" >> $W/reported.txt
  psql -X -w -c '\conninfo' "host=127.0.0.1 port=6261 dbname=postgres user=learner" | sed -E "s/^( Backend PID +\| ).*$/\1<pid>/" >> $W/reported.txt
  cd $W
  for F in spellings.txt service.txt precedence.txt reported.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' spellings.txt service.txt precedence.txt reported.txt
  ls -1 spellings.txt service.txt precedence.txt reported.txt
checks:
  - name: "the four spellings and what pg_isready makes of them"
    run: cd /home/learner/lab/cs-t1 && test -s spellings.txt && cat spellings.txt
    expect: |
      === one connection, four spellings
      host=127.0.0.1 port=6261 dbname=postgres user=learner            ca
      postgresql://learner@127.0.0.1:6261/postgres                     ca
      postgresql://learner@/postgres?host=/home/learner/lab/cs-t1&port=6261 ca
      host=/home/learner/lab/cs-t1 port=6261 dbname=postgres           ca
      --- and the same options in a URI query string
      uri-app  8s
      --- what pg_isready makes of each
      127.0.0.1:6261 - accepting connections  [exit 0]
      127.0.0.1:6262 - accepting connections  [exit 0]
      127.0.0.1,127.0.0.1:1,6261 - accepting connections  [exit 0]
      127.0.0.1:1 - no response  [exit 2]
  - name: "the service file and the names that read it"
    run: cd /home/learner/lab/cs-t1 && test -s service.txt && cat service.txt
    expect: |
      === a file of connections
      [primary]
      host=127.0.0.1
      port=6261
      dbname=postgres
      user=learner
      application_name=from-service
      [reporting]
      host=127.0.0.1
      port=6262
      dbname=postgres
      user=learner
      application_name=reports
      --- one word each
      service=primary    ca  from-service
      service=reporting  cb  reports
      service=nosuch     psql: error: definition of service "nosuch" not found
      PGSERVICE          cb
      no file at all     psql: error: definition of service "reporting" not found
  - name: "which spelling wins when two disagree"
    run: cd /home/learner/lab/cs-t1 && test -s precedence.txt && cat precedence.txt
    expect: |
      === which spelling wins
      string only                  6261  from-string
      environment only             6261  from-env
      string against environment   6261  from-string
      service only                 6261  from-service
      service against environment  6261  from-service
      service against string       6262  from-string
  - name: "what the client reports about its own connection"
    run: cd /home/learner/lab/cs-t1 && test -s reported.txt && cat reported.txt
    expect: |
      === what the client reports about its own connection
      dsn         user=learner dbname=postgres host=127.0.0.1 hostaddr=127.0.0.1 port=6261 application_name=py-app sslcertmode=allow
      host        127.0.0.1 port 6261 db postgres user learner
      parameters  ['application_name', 'dbname', 'host', 'hostaddr', 'port', 'sslcertmode', 'user']
      the word password is in the dsn: False
      --- and the two directions of the same string
      [('application_name', 'app'), ('dbname', 'postgres'), ('host', '127.0.0.1'), ('port', '6261'), ('user', 'learner')]
      host=127.0.0.1 port=6261 dbname=postgres application_name=app
      host=127.0.0.1 port=6261 dbname=postgres application_name=app
      --- what psql says
            Connection Information
            Parameter       |   Value
      ----------------------+-----------
       Database             | postgres
       Client User          | learner
       Host                 | 127.0.0.1
       Server Port          | 6261
       Options              |
       Protocol Version     | 3.0
       Password Used        | false
       GSSAPI Authenticated | false
       Backend PID          | <pid>
       SSL Connection       | false
       Superuser            | on
       Hot Standby          | off
      (12 rows)
```

```task
id: cs-t2
title: "The options that decide how a connection behaves badly"
folder: /home/learner/lab/cs-t2
timeout: 300
setup: |
  set -e
  B=/usr/lib/postgresql/18/bin
  W=/home/learner/lab/cs-t2
  if [ -d $W/a ]; then $B/pg_ctl -D $W/a -m immediate stop > /dev/null 2>&1 || true; fi
  rm -rf $W
  mkdir -p $W
  cd $W
  $B/initdb -D a -U learner --auth=trust -E UTF8 --no-sync > a-initdb.log 2>&1
  printf '%s\n' "port = 6263" "listen_addresses = '127.0.0.1'" "unix_socket_directories = '$W'" "fsync = off" "cluster_name = 'ca'" "log_connections = 'all'" "log_disconnections = on" "log_line_prefix = '%m [%p] %q%u@%d app=%a '" >> a/postgresql.conf
  $B/pg_ctl -D a -l a.log -w start > /dev/null
goal: |
  One cluster is running on port 6263 with log_connections set to all, log_disconnections on, and a log_line_prefix carrying the user, the database and the application name. Measure what connect_timeout is counted against, hand settings to a backend at startup, and read the three lines the server writes for one connection.
  timeout.txt: how long a connection to one unreachable host with connect_timeout=2 actually takes, the same for a list of three hosts where two are unreachable, and what connect_timeout=1 and connect_timeout=-5 each do.
  startup.txt: six ways of writing an options setting - unquoted with a space, single quoted, backslash escaped, percent encoded in a URI, two settings at once, and a setting the server has never heard of; then where four different mistakes in a string are caught.
  names.txt: application_name read from the setting and from pg_stat_activity, then host with hostaddr, host alone and hostaddr alone against a name that does not resolve, then the five keepalive options over TCP and over a Unix socket.
  logged.txt: the three log lines one named connection produced, with the timestamp, the PID, the port and the timings masked; then the protocol version negotiated by default, with max_protocol_version=3.0 and with 3.2.
hints:
  - 'date +%s before and after the connection, divided by the timeout, counts the timeouts that were waited out.'
  - '192.0.2.1 and 198.51.100.7 are documentation addresses, so a connection to either one will not be answered.'
  - 'The space in options=-c statement_timeout=3s has to survive the connection-string parser: try it unquoted, in single quotes, with a backslash, and as %20 in a URI.'
  - 'hostaddr is the address libpq dials; host is the name everything else uses, including the resolver when hostaddr is absent.'
  - 'Mask the varying parts of the log with sed before you write them: the timestamp, the bracketed PID, the client port and the three setup timings.'
  - 'psycopg reports the agreed protocol version as connection.info.full_protocol_version, as a single number.'
solution: |
  cd /home/learner/lab/cs-t2
  W=/home/learner/lab/cs-t2
  A="host=127.0.0.1 port=6263 dbname=postgres user=learner"
  echo "=== the timeout, and what it is measured against" > $W/timeout.txt
  S=$(date +%s)
  timeout 20 psql -At -w -c "select 1" "host=192.0.2.1 port=5432 dbname=postgres user=learner connect_timeout=2" 2>&1 | head -1 >> $W/timeout.txt
  printf "one unreachable host, timeouts waited out: %s\n" "$(( ( $(date +%s) - S ) / 2 ))" >> $W/timeout.txt
  S=$(date +%s)
  timeout 30 psql -At -w -c "select current_setting('cluster_name')" "host=192.0.2.1,198.51.100.7,127.0.0.1 port=5432,5432,6263 dbname=postgres user=learner connect_timeout=2" 2>&1 | tail -1 >> $W/timeout.txt
  printf "two of three unreachable, timeouts waited out: %s\n" "$(( ( $(date +%s) - S ) / 2 ))" >> $W/timeout.txt
  echo "--- and the value that switches it off" >> $W/timeout.txt
  for V in 1 -5; do
    printf "%-20s " "connect_timeout=$V" >> $W/timeout.txt
    psql -At -w -c "select 1" "$A connect_timeout=$V" 2>&1 | head -1 >> $W/timeout.txt
  done
  echo "=== settings handed over at startup" > $W/startup.txt
  printf "%-26s " "unquoted, with a space" >> $W/startup.txt
  psql -At -w -c "select 1" "$A options=-c statement_timeout=3s" 2>&1 | head -1 >> $W/startup.txt
  printf "%-26s " "single quoted" >> $W/startup.txt
  psql -At -w -c "select current_setting('statement_timeout')" "$A options='-c statement_timeout=3s'" 2>&1 | head -1 >> $W/startup.txt
  printf "%-26s " "backslash escaped" >> $W/startup.txt
  psql -At -w -c "select current_setting('statement_timeout')" "$A options=-c\\ statement_timeout=4s" 2>&1 | head -1 >> $W/startup.txt
  printf "%-26s " "in a URI query string" >> $W/startup.txt
  psql -At -w -c "select current_setting('statement_timeout')" "postgresql://learner@127.0.0.1:6263/postgres?options=-c%20statement_timeout%3D5s" 2>&1 | head -1 >> $W/startup.txt
  printf "%-26s " "both timeouts at once" >> $W/startup.txt
  psql -At -w -c "select current_setting('statement_timeout') || '  ' || current_setting('lock_timeout')" "$A options='-c statement_timeout=6s -c lock_timeout=1s'" 2>&1 | head -1 >> $W/startup.txt
  printf "%-26s " "a setting that is not one" >> $W/startup.txt
  psql -At -w -c "select 1" "$A options='-c nosuch_setting=1'" 2>&1 | head -1 >> $W/startup.txt
  echo "--- where each kind of mistake is caught" >> $W/startup.txt
  for S in "nosuch=1" "port=abc" "sslmode=sometimes" "target_session_attrs=maybe"; do
    printf "%-32s " "$S" >> $W/startup.txt
    psql -At -w -c "select 1" "host=127.0.0.1 port=6263 dbname=postgres user=learner $S" 2>&1 | head -1 >> $W/startup.txt
  done
  echo "=== the name, the address and the keepalives" > $W/names.txt
  psql -At -w -c "select current_setting('application_name') as from_the_setting, (select application_name from pg_stat_activity where pid = pg_backend_pid()) as from_the_view" "$A application_name=billing-worker" >> $W/names.txt
  echo "--- the address libpq dials" >> $W/names.txt
  printf "%-28s " "host and hostaddr" >> $W/names.txt
  psql -At -w -c "select current_setting('cluster_name')" "host=nosuchname.invalid hostaddr=127.0.0.1 port=6263 dbname=postgres user=learner" 2>&1 | head -1 >> $W/names.txt
  printf "%-28s " "host alone" >> $W/names.txt
  psql -At -w -c "select 1" "host=nosuchname.invalid port=6263 dbname=postgres user=learner" 2>&1 | head -1 >> $W/names.txt
  printf "%-28s " "hostaddr alone" >> $W/names.txt
  psql -At -w -c "select current_setting('cluster_name')" "hostaddr=127.0.0.1 port=6263 dbname=postgres user=learner" 2>&1 | head -1 >> $W/names.txt
  echo "--- five options that mean nothing over a socket" >> $W/names.txt
  K="keepalives=1 keepalives_idle=30 keepalives_interval=10 keepalives_count=3 tcp_user_timeout=9000"
  printf "%-14s " "over tcp" >> $W/names.txt
  psql -At -w -c "select 1" "$A $K" 2>&1 | head -1 >> $W/names.txt
  printf "%-14s " "over a socket" >> $W/names.txt
  psql -At -w -c "select 1" "host=$W port=6263 dbname=postgres user=learner $K" 2>&1 | head -1 >> $W/names.txt
  echo "=== what the server wrote down" > $W/logged.txt
  psql -At -w -c "select 1" "$A application_name=nightly-reports" > /dev/null
  sleep 1
  grep "nightly-reports" $W/a.log | sed -E "s/^[0-9-]+ [0-9:.]+ [A-Z]+/TIME/; s/\[[0-9]+\]/[PID]/; s/port=[0-9]+/port=NNNNN/; s/session time: [0-9:.]+/session time: H:MM:SS.mmm/; s/total=[0-9.]+ ms, fork=[0-9.]+ ms, authentication=[0-9.]+ ms/total=N ms, fork=N ms, authentication=N ms/" >> $W/logged.txt
  echo "--- and the protocol version it agreed to" >> $W/logged.txt
  for V in default 3.0 3.2; do
    case $V in default) O="";; *) O="max_protocol_version=$V ";; esac
    printf "%-10s " "$V" >> $W/logged.txt
    python3 -c "import psycopg,sys; c=psycopg.connect(sys.argv[1]); print('negotiated', c.info.full_protocol_version); c.close()" "${O}host=127.0.0.1 port=6263 dbname=postgres user=learner" >> $W/logged.txt
  done
  cd $W
  for F in timeout.txt startup.txt names.txt logged.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' timeout.txt startup.txt names.txt logged.txt
  ls -1 timeout.txt startup.txt names.txt logged.txt
checks:
  - name: "what connect_timeout is counted against"
    run: cd /home/learner/lab/cs-t2 && test -s timeout.txt && cat timeout.txt
    expect: |
      === the timeout, and what it is measured against
      psql: error: connection to server at "192.0.2.1", port 5432 failed: timeout expired
      one unreachable host, timeouts waited out: 1
      ca
      two of three unreachable, timeouts waited out: 2
      --- and the value that switches it off
      connect_timeout=1    1
      connect_timeout=-5   1
  - name: "settings handed over at startup, and where a mistake is caught"
    run: cd /home/learner/lab/cs-t2 && test -s startup.txt && cat startup.txt
    expect: |
      === settings handed over at startup
      unquoted, with a space     psql: error: invalid connection option "statement_timeout"
      single quoted              3s
      backslash escaped          4s
      in a URI query string      5s
      both timeouts at once      6s  1s
      a setting that is not one  psql: error: connection to server at "127.0.0.1", port 6263 failed: FATAL:  unrecognized configuration parameter "nosuch_setting"
      --- where each kind of mistake is caught
      nosuch=1                         psql: error: invalid connection option "nosuch"
      port=abc                         psql: error: invalid integer value "abc" for connection option "port"
      sslmode=sometimes                psql: error: invalid sslmode value: "sometimes"
      target_session_attrs=maybe       psql: error: invalid target_session_attrs value: "maybe"
  - name: "the name, the address and the keepalives"
    run: cd /home/learner/lab/cs-t2 && test -s names.txt && cat names.txt
    expect: |
      === the name, the address and the keepalives
      billing-worker|billing-worker
      --- the address libpq dials
      host and hostaddr            ca
      host alone                   psql: error: could not translate host name "nosuchname.invalid" to address: Name or service not known
      hostaddr alone               ca
      --- five options that mean nothing over a socket
      over tcp       1
      over a socket  1
  - name: "the three lines the server wrote, and the protocol version"
    run: cd /home/learner/lab/cs-t2 && test -s logged.txt && cat logged.txt
    expect: |
      === what the server wrote down
      TIME [PID] learner@postgres app=[unknown] LOG:  connection authorized: user=learner database=postgres application_name=nightly-reports
      TIME [PID] learner@postgres app=nightly-reports LOG:  connection ready: setup total=N ms, fork=N ms, authentication=N ms
      TIME [PID] learner@postgres app=nightly-reports LOG:  disconnection: session time: H:MM:SS.mmm user=learner database=postgres host=127.0.0.1 port=NNNNN
      --- and the protocol version it agreed to
      default    negotiated 30000
      3.0        negotiated 30000
      3.2        negotiated 30002
```

```task
id: cs-t3
title: "A list of hosts, a password and what the client may demand"
folder: /home/learner/lab/cs-t3
timeout: 300
setup: |
  set -e
  B=/usr/lib/postgresql/18/bin
  W=/home/learner/lab/cs-t3
  for D in $W/a $W/b; do if [ -d $D ]; then $B/pg_ctl -D $D -m immediate stop > /dev/null 2>&1 || true; fi; done
  rm -rf $W
  mkdir -p $W
  cd $W
  $B/initdb -D a -U learner --auth=trust -E UTF8 --no-sync > a-initdb.log 2>&1
  $B/initdb -D b -U learner --auth=trust -E UTF8 --no-sync > b-initdb.log 2>&1
  printf '%s\n' "port = 6264" "listen_addresses = '127.0.0.1'" "unix_socket_directories = '$W'" "fsync = off" "cluster_name = 'ca'" >> a/postgresql.conf
  printf '%s\n' "port = 6265" "listen_addresses = '127.0.0.1'" "unix_socket_directories = '$W'" "fsync = off" "cluster_name = 'cb'" "default_transaction_read_only = on" >> b/postgresql.conf
  $B/pg_ctl -D a -l a.log -w start > /dev/null
  $B/pg_ctl -D b -l b.log -w start > /dev/null
  psql -w -X -q -c "create role app login password 'labpass'" "host=127.0.0.1 port=6264 dbname=postgres user=learner"
  printf '%s\n' "host all app 127.0.0.1/32 scram-sha-256" > $W/a/hba.new
  cat $W/a/pg_hba.conf >> $W/a/hba.new
  mv $W/a/hba.new $W/a/pg_hba.conf
  psql -w -X -tAc "select pg_reload_conf()" "host=127.0.0.1 port=6264 dbname=postgres user=learner" > /dev/null
goal: |
  Two clusters are running, ca on port 6264 and cb on port 6265, where cb has default_transaction_read_only set on, and ca has a role app with a password and a scram-sha-256 line in its hba file. Work out what each target_session_attrs value accepts, where a password may live, and what a client can insist the server do.
  attrs.txt: six values of target_session_attrs against the list port=6265,6264, each printing the cluster it settled on; then what pg_is_in_recovery and transaction_read_only actually say for both clusters; then three host-and-port lists, one of which cannot be matched up.
  balance.txt: the distinct clusters reached over ten connections with load_balance_hosts set to disable and then to random; then a list whose first host is dead, and what pg_isready makes of two such strings with its exit status.
  secret.txt: connecting as app with no password at all, with one in the string, with one in the environment, then five password-file lines of which three match and two do not, then the same file at mode 644.
  demands.txt: seven values of require_auth against a server asking for SCRAM, then channel_binding=require without SSL, then the six values of sslmode against a server built without it, then the two ways of starting the handshake.
hints:
  - 'target_session_attrs is checked by the client after it connects, so put the read-only cluster first in the list and see which values walk past it.'
  - 'read-write asks whether the session can write; primary asks whether the server is out of recovery. They are not the same question.'
  - 'For the ten-connection census print the cluster name each time and reduce it with sort -u, because the split itself is not reproducible.'
  - 'A password file line is host:port:database:user:password with * matching anything, and the host field is compared as written.'
  - 'chmod 644 on the password file is enough to make libpq refuse it; keep the warning and the error that follows.'
  - 'require_auth=!password means anything but cleartext, and a comma-separated list means any one of these.'
solution: |
  cd /home/learner/lab/cs-t3
  W=/home/learner/lab/cs-t3
  L="host=127.0.0.1,127.0.0.1 port=6265,6264 dbname=postgres user=learner"
  echo "=== what the client checks before accepting a host" > $W/attrs.txt
  for T in any read-write read-only primary standby prefer-standby; do
    printf "%-16s " "$T" >> $W/attrs.txt
    psql -At -w -c "select current_setting('cluster_name') || '  port ' || current_setting('port')" "$L target_session_attrs=$T" 2>&1 | head -1 >> $W/attrs.txt
  done
  echo "--- and what the two clusters actually are" >> $W/attrs.txt
  for P in 6264 6265; do
    printf "port %s  " "$P" >> $W/attrs.txt
    psql -At -w -c "select 'in_recovery ' || pg_is_in_recovery() || '   transaction_read_only ' || current_setting('transaction_read_only')" "host=127.0.0.1 port=$P dbname=postgres user=learner" >> $W/attrs.txt
  done
  echo "--- how the two lists line up" >> $W/attrs.txt
  printf "%-26s " "two hosts, one port" >> $W/attrs.txt
  psql -At -w -c "select current_setting('port')" "host=127.0.0.1,127.0.0.1 port=6264 dbname=postgres user=learner" 2>&1 | head -1 >> $W/attrs.txt
  printf "%-26s " "one host, two ports" >> $W/attrs.txt
  psql -At -w -c "select 1" "host=127.0.0.1 port=6264,6265 dbname=postgres user=learner" 2>&1 | head -1 >> $W/attrs.txt
  printf "%-26s " "three hosts, two ports" >> $W/attrs.txt
  psql -At -w -c "select 1" "host=127.0.0.1,127.0.0.1,127.0.0.1 port=6264,6265 dbname=postgres user=learner" 2>&1 | head -1 >> $W/attrs.txt
  echo "=== failover order against a pool" > $W/balance.txt
  for B in disable random; do
    printf "%-8s distinct hosts reached over ten connections: " "$B" >> $W/balance.txt
    for I in 1 2 3 4 5 6 7 8 9 10; do psql -At -w -c "select current_setting('cluster_name')" "host=127.0.0.1,127.0.0.1 port=6264,6265 dbname=postgres user=learner load_balance_hosts=$B" 2>/dev/null; done | sort -u | paste -sd" " - >> $W/balance.txt
  done
  echo "--- a dead first host, and the fallback" >> $W/balance.txt
  psql -At -w -c "select current_setting('cluster_name')" "host=127.0.0.1,127.0.0.1 port=1,6264 dbname=postgres user=learner" 2>&1 | tail -1 >> $W/balance.txt
  O=$(pg_isready -d "host=127.0.0.1,127.0.0.1 port=1,6264 dbname=postgres")
  E=$?
  printf "%s  [exit %s]\n" "$O" "$E" >> $W/balance.txt
  O=$(pg_isready -d "postgresql://learner@127.0.0.1:1/postgres")
  E=$?
  printf "%s  [exit %s]\n" "$O" "$E" >> $W/balance.txt
  echo "=== four places a password can live" > $W/secret.txt
  printf "%-26s " "nothing at all" >> $W/secret.txt
  psql -At -w -c "select 1" "host=127.0.0.1 port=6264 dbname=postgres user=app" 2>&1 | head -1 >> $W/secret.txt
  printf "%-26s " "in the string" >> $W/secret.txt
  psql -At -w -c "select current_user" "host=127.0.0.1 port=6264 dbname=postgres user=app password=labpass" 2>&1 | head -1 >> $W/secret.txt
  printf "%-26s " "in the environment" >> $W/secret.txt
  PGPASSWORD=labpass psql -At -w -c "select current_user" "host=127.0.0.1 port=6264 dbname=postgres user=app" 2>&1 | head -1 >> $W/secret.txt
  echo "--- and in a file, which is matched field by field" >> $W/secret.txt
  for E in "127.0.0.1:6264:postgres:app:labpass" "*:*:*:app:labpass" "127.0.0.1:6264:otherdb:app:labpass" "localhost:6264:postgres:app:labpass" "127.0.0.1:*:*:*:labpass"; do
    printf '%s\n' "$E" > $W/pgpass
    chmod 600 $W/pgpass
    printf "%-42s " "$E" >> $W/secret.txt
    PGPASSFILE=$W/pgpass psql -At -w -c "select current_user" "host=127.0.0.1 port=6264 dbname=postgres user=app" 2>&1 | head -1 >> $W/secret.txt
  done
  echo "--- and only if the filesystem agrees" >> $W/secret.txt
  printf '%s\n' "*:*:*:app:labpass" > $W/pgpass
  chmod 644 $W/pgpass
  PGPASSFILE=$W/pgpass psql -At -w -c "select 1" "host=127.0.0.1 port=6264 dbname=postgres user=app" 2>&1 | head -2 >> $W/secret.txt
  chmod 600 $W/pgpass
  printf "back at 600: " >> $W/secret.txt
  PGPASSFILE=$W/pgpass psql -At -w -c "select current_user" "host=127.0.0.1 port=6264 dbname=postgres user=app" >> $W/secret.txt
  echo "=== what the client is allowed to demand" > $W/demands.txt
  for R in none password md5 scram-sha-256 '!password' 'scram-sha-256,password' trust; do
    printf "%-26s " "require_auth=$R" >> $W/demands.txt
    PGPASSFILE=$W/pgpass psql -At -w -c "select current_user" "host=127.0.0.1 port=6264 dbname=postgres user=app require_auth=$R" 2>&1 | head -1 >> $W/demands.txt
  done
  printf "%-26s " "channel_binding=require" >> $W/demands.txt
  PGPASSFILE=$W/pgpass psql -At -w -c "select 1" "host=127.0.0.1 port=6264 dbname=postgres user=app channel_binding=require" 2>&1 | head -1 >> $W/demands.txt
  echo "--- six values of sslmode against a server without it" >> $W/demands.txt
  for M in disable allow prefer require verify-ca verify-full; do
    printf "%-13s " "$M" >> $W/demands.txt
    psql -At -w -c "select 1" "host=127.0.0.1 port=6264 dbname=postgres user=learner sslmode=$M" 2>&1 | head -1 >> $W/demands.txt
  done
  echo "--- and the two ways of starting the handshake" >> $W/demands.txt
  printf "%-26s " "direct, weak sslmode" >> $W/demands.txt
  psql -At -w -c "select 1" "host=127.0.0.1 port=6264 dbname=postgres user=learner sslnegotiation=direct" 2>&1 | head -1 >> $W/demands.txt
  printf "%-26s " "direct, sslmode=require" >> $W/demands.txt
  psql -At -w -c "select 1" "host=127.0.0.1 port=6264 dbname=postgres user=learner sslmode=require sslnegotiation=direct" 2>&1 | head -1 >> $W/demands.txt
  cd $W
  for F in attrs.txt balance.txt secret.txt demands.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' attrs.txt balance.txt secret.txt demands.txt
  ls -1 attrs.txt balance.txt secret.txt demands.txt
checks:
  - name: "what the client checks before accepting a host"
    run: cd /home/learner/lab/cs-t3 && test -s attrs.txt && cat attrs.txt
    expect: |
      === what the client checks before accepting a host
      any              cb  port 6265
      read-write       ca  port 6264
      read-only        cb  port 6265
      primary          cb  port 6265
      standby          psql: error: connection to server at "127.0.0.1", port 6265 failed: server is not in hot standby mode
      prefer-standby   cb  port 6265
      --- and what the two clusters actually are
      port 6264  in_recovery false   transaction_read_only off
      port 6265  in_recovery false   transaction_read_only on
      --- how the two lists line up
      two hosts, one port        6264
      one host, two ports        psql: error: could not match 2 port numbers to 1 hosts
      three hosts, two ports     psql: error: could not match 2 port numbers to 3 hosts
  - name: "the order the list is tried in"
    run: cd /home/learner/lab/cs-t3 && test -s balance.txt && cat balance.txt
    expect: |
      === failover order against a pool
      disable  distinct hosts reached over ten connections: ca
      random   distinct hosts reached over ten connections: ca cb
      --- a dead first host, and the fallback
      ca
      127.0.0.1,127.0.0.1:1,6264 - accepting connections  [exit 0]
      127.0.0.1:1 - no response  [exit 2]
  - name: "four places a password can live"
    run: cd /home/learner/lab/cs-t3 && test -s secret.txt && cat secret.txt
    expect: |
      === four places a password can live
      nothing at all             psql: error: connection to server at "127.0.0.1", port 6264 failed: fe_sendauth: no password supplied
      in the string              app
      in the environment         app
      --- and in a file, which is matched field by field
      127.0.0.1:6264:postgres:app:labpass        app
      *:*:*:app:labpass                          app
      127.0.0.1:6264:otherdb:app:labpass         psql: error: connection to server at "127.0.0.1", port 6264 failed: fe_sendauth: no password supplied
      localhost:6264:postgres:app:labpass        psql: error: connection to server at "127.0.0.1", port 6264 failed: fe_sendauth: no password supplied
      127.0.0.1:*:*:*:labpass                    app
      --- and only if the filesystem agrees
      WARNING: password file "/home/learner/lab/cs-t3/pgpass" has group or world access; permissions should be u=rw (0600) or less
      psql: error: connection to server at "127.0.0.1", port 6264 failed: fe_sendauth: no password supplied
      back at 600: app
  - name: "what the client is allowed to demand"
    run: cd /home/learner/lab/cs-t3 && test -s demands.txt && cat demands.txt
    expect: |
      === what the client is allowed to demand
      require_auth=none          psql: error: connection to server at "127.0.0.1", port 6264 failed: authentication method requirement "none" failed: server requested SASL authentication
      require_auth=password      psql: error: connection to server at "127.0.0.1", port 6264 failed: authentication method requirement "password" failed: server requested SASL authentication
      require_auth=md5           psql: error: connection to server at "127.0.0.1", port 6264 failed: authentication method requirement "md5" failed: server requested SASL authentication
      require_auth=scram-sha-256 app
      require_auth=!password     app
      require_auth=scram-sha-256,password app
      require_auth=trust         psql: error: invalid require_auth value: "trust"
      channel_binding=require    psql: error: connection to server at "127.0.0.1", port 6264 failed: channel binding required, but SSL not in use
      --- six values of sslmode against a server without it
      disable       1
      allow         1
      prefer        1
      require       psql: error: connection to server at "127.0.0.1", port 6264 failed: server does not support SSL, but SSL was required
      verify-ca     psql: error: connection to server at "127.0.0.1", port 6264 failed: server does not support SSL, but SSL was required
      verify-full   psql: error: connection to server at "127.0.0.1", port 6264 failed: server does not support SSL, but SSL was required
      --- and the two ways of starting the handshake
      direct, weak sslmode       psql: error: weak sslmode "prefer" may not be used with sslnegotiation=direct (use "require", "verify-ca", or "verify-full")
      direct, sslmode=require    psql: error: connection to server at "127.0.0.1", port 6264 failed: SSL error: unexpected eof while reading
```
