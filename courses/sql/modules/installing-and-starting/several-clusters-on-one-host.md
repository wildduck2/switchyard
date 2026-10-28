---
id: several-clusters-on-one-host
title: "Several clusters on one host"
summary: "Create two more clusters beside the packaged one, see which resources each gets to itself, reach each one deliberately, and read the three collisions that stop a second server from starting."
minutes: 45
objectives:
  - "Create and start two extra clusters on one machine and read the inventory that lists all of them."
  - "Name the four things a cluster has to itself and the one kernel object it registers."
  - "Reach a named cluster six different ways and say which rule wins when two of them disagree."
  - "Read the three collisions, the port, the socket and the data directory, and the message each one produces."
  - "Start a cluster the packaging knows nothing about and say what you lose by doing so."
---

A database server is not a database. One running server owns a directory of files, a port, a socket and a block of shared memory, and inside it sit as many databases as you care to create, which is the distinction the module on [[databases-and-tablespaces]] drew. So the first question to ask about running two of them on one machine is why you would, when one server can hold both sets of tables already.

The answers are all about the things a database cannot have of its own. A major version is one, since a cluster's files are readable by one major only and an upgrade rewrites them. Settings that need a restart are another, and so are the ones that are per cluster rather than per database, the encoding and the locale provider chosen at creation, the number of connections, the size of shared buffers, and every setting in the configuration file that the module on [[configuration]] lists as needing a restart. Separation is a third, since two clusters cannot see each other's files and a superuser in one is nobody in the other. And a standby is a fourth, because the cheapest way to practise the replication the module on [[replication]] covers is two clusters on the same machine.

This lesson creates two extra clusters beside the one the packaging made, looks at what each one gets to itself, connects to each on purpose, and then breaks the arrangement in the three ways it can be broken. The working directory is `/home/learner/lab/sc-lab`. Commands that change a cluster need `sudo` because the clusters belong to the `postgres` user, and the rest need nothing at all.

## Two more clusters

One cluster, the one the installation made, is where every lesson so far has been.

```console runnable
$ pg_lsclusters
Ver Cluster Port Status Owner    Data directory              Log file
18  main    5432 online postgres /var/lib/postgresql/18/main /var/log/postgresql/postgresql-18-main.log
```

Creating another is one command, and the previous lesson read every line of its output. Here only the last two lines matter, because they are the summary the program prints when it is done, and they say what it decided.

```console runnable
$ sudo pg_createcluster 18 app 2>&1 | tail -2
Ver Cluster Port Status Owner    Data directory             Log file
18  app     5433 down   postgres /var/lib/postgresql/18/app /var/log/postgresql/postgresql-18-app.log
```

```console runnable
$ sudo pg_createcluster 18 test 2>&1 | tail -2
Ver Cluster Port Status Owner    Data directory              Log file
18  test    5434 down   postgres /var/lib/postgresql/18/test /var/log/postgresql/postgresql-18-test.log
```

The port was not chosen by me. The creation program looked at the clusters that already exist, found 5432 taken, and handed out the next two numbers. The data directory and the log file were named the same way, by a rule that puts the version and the cluster name in both paths, so nothing had to be invented and nothing can collide. The configuration tree is the same shape.

```console runnable
$ ls /etc/postgresql/18
app
main
test
```

Each of those directories holds the seven entries the previous lesson walked through, and one of them is the setting that names the data directory, which is what lets three configuration trees in one place drive three data directories in another.

```console runnable
$ sudo pg_ctlcluster 18 app start && sudo pg_ctlcluster 18 test start && echo started both
started both
```

Starting both printed nothing, which for these wrappers means it worked.

```console runnable
$ pg_lsclusters
Ver Cluster Port Status Owner    Data directory              Log file
18  app     5433 online postgres /var/lib/postgresql/18/app  /var/log/postgresql/postgresql-18-app.log
18  main    5432 online postgres /var/lib/postgresql/18/main /var/log/postgresql/postgresql-18-main.log
18  test    5434 online postgres /var/lib/postgresql/18/test /var/log/postgresql/postgresql-18-test.log
```

Three rows, ordered by cluster name rather than by port, which is worth remembering the first time you read an inventory on a machine with six of them. The headerless form is the one to use in a script, and the four fields that matter are the version, the name, the port and the status.

```console runnable
$ pg_lsclusters --no-header | awk '{print $2, $3, $4}'
app 5433 online
main 5432 online
test 5434 online
```

The log files were created by the packaging too, one per cluster, in the directory it chose.

```console runnable
$ ls /var/log/postgresql
postgresql-18-app.log
postgresql-18-main.log
postgresql-18-test.log
```

## What they do not share

Three servers means three postmasters, and each one was started with a data directory and a configuration file of its own.

```console runnable
$ ps -eo pid,args | grep '[p]ostgres -D' | sed -E 's/^ *[0-9]+ /NNN /' | fold -s -w 92
NNN /usr/lib/postgresql/18/bin/postgres -D /var/lib/postgresql/18/main -c 
config_file=/etc/postgresql/18/main/postgresql.conf
NNN /usr/lib/postgresql/18/bin/postgres -D /var/lib/postgresql/18/app -c 
config_file=/etc/postgresql/18/app/postgresql.conf
NNN /usr/lib/postgresql/18/bin/postgres -D /var/lib/postgresql/18/test -c 
config_file=/etc/postgresql/18/test/postgresql.conf
```

Nothing about that process list says Postgres has any idea the others exist, because it does not. A postmaster reads one data directory, opens one port, creates one socket and one block of shared memory, and forks children that attach to it. The children are the easiest proof that the three are separate, because the packaging puts the cluster name in their process titles.

```console runnable
$ for c in main app test; do printf '%s %s\n' "$c" "$(ps -eo args | grep -c "[p]ostgres: 18/$c")"; done
main 8
app 8
test 8
```

Eight children each, the same eight in each cluster, because every one of those processes is part of what a single server needs to run.

```console runnable
$ ps -eo args | grep '[p]ostgres: 18/app' | sort
postgres: 18/app: autovacuum launcher 
postgres: 18/app: background writer 
postgres: 18/app: checkpointer 
postgres: 18/app: io worker 0
postgres: 18/app: io worker 1
postgres: 18/app: io worker 2
postgres: 18/app: logical replication launcher 
postgres: 18/app: walwriter 
```

That prefix is not a Postgres invention either. It is the `cluster_name` setting, which the creation program wrote into each configuration file, and its only job is to make a process listing on a machine with several clusters readable. A cluster with that setting empty, which is what you get if you create one by hand, shows up as `postgres: checkpointer` with nothing to say which server it belongs to.

The second thing each server has to itself is a port.

```console runnable
$ ss -lnt | grep -E ':543[2-4]' | sort -k4 | awk '{print $1, $4}'
LISTEN [::1]:5432
LISTEN [::1]:5433
LISTEN [::1]:5434
LISTEN 127.0.0.1:5432
LISTEN 127.0.0.1:5433
LISTEN 127.0.0.1:5434
```

Six rows for three servers, because `listen_addresses` is `localhost` on all three and localhost is two addresses, one IPv4 and one IPv6. The third thing is a socket, and all three sockets are in the same directory.

```console runnable
$ ls -A /var/run/postgresql
.s.PGSQL.5432
.s.PGSQL.5432.lock
.s.PGSQL.5433
.s.PGSQL.5433.lock
.s.PGSQL.5434
.s.PGSQL.5434.lock
18-app.pid
18-main.pid
18-test.pid
```

Which is the detail worth stopping on. The directory is shared, but the file name carries the port, so one directory holds as many clusters as you like and a client that knows the port finds the right one. The three `.lock` files beside them hold the pid of the server that owns each socket, which is how a second server can tell you who is already there rather than just failing.

The fourth thing is shared memory, and here the kernel is involved. Each server registers one System V segment.

```console runnable
$ ipcs -m | grep -c '^0x'
3
```

```console runnable
$ ipcs -m | awk '$1 ~ /^0x/ {print $5}' | sort -u
56
```

Fifty six bytes, which is nothing at all, because the real shared memory is not there. The segment is a header the postmaster uses to find out whether another postmaster is already running on the same files, and the number it registers it under is the one piece of arithmetic in this lesson worth knowing: it is the inode number of the data directory.

```console runnable
$ sudo stat -c '%i' /var/lib/postgresql/18/main /var/lib/postgresql/18/app /var/lib/postgresql/18/test | while read -r i; do printf '0x%08x\n' "$i"; done | sort > keys.txt
```

```console runnable
$ ipcs -m | awk '$1 ~ /^0x/ {print $1}' | sort > segs.txt
```

```console runnable
$ cmp -s keys.txt segs.txt && echo the three keys are the three inodes
the three keys are the three inodes
```

Two directories cannot have the same inode on the same filesystem, so two clusters can never collide on that key, and that is the point of choosing it. The real shared memory is mapped rather than registered.

```console runnable
$ psql -tAq -c "select current_setting('shared_memory_type'), pg_size_pretty(sum(size)) from pg_shmem_allocations"
mmap|150 MB
```

A hundred and fifty megabytes per server, which is `shared_buffers` at its default of 128MB plus the rest of what the module on [[the-server]] takes apart, and it is anonymous mapped memory rather than a System V segment, which is why `ipcs` shows fifty six bytes and not a hundred and fifty megabytes. Semaphores are the other kernel object a server needs, and on Linux it does not take them from this family at all.

```console runnable
$ ipcs -s | grep -c '^0x'
0
```

Zero semaphore arrays with three servers running, because Postgres on Linux uses unnamed POSIX semaphores, which cost nothing from the System V limits. Any advice you read about raising `kernel.sem` before running several clusters is advice for a different operating system, or for a Postgres old enough to be out of support.
## The two refusals nobody expects

A bare `psql` still goes where it always went.

```console runnable
$ psql -tAq -c "select current_setting('cluster_name')"
18/main
```

Pointing it at the new cluster gets further than you might think and then stops.

```console runnable
$ psql -p 5433 -tAq -c "select current_setting('cluster_name')"
psql: error: connection to server on socket "/var/run/postgresql/.s.PGSQL.5433" failed: FATAL:  role "learner" does not exist
```

The connection reached the socket, so the server is there and listening. What it refused is the role. A new cluster has exactly the roles `initdb` created, which is one, named after whoever ran it, and that was the `postgres` user because the creation program runs as `postgres`. The `learner` account exists on this machine and in the cluster the installation set up, and it does not exist in a cluster made five minutes ago. Nothing about the packaging grants it, because a role is a row in a catalog inside a cluster and there is no machine wide registry of them.

So the way in is to be the user who does exist, which is what the previous lesson's cluster option is for.

```console runnable
$ sudo -u postgres psql --cluster 18/app -q -c "create role learner superuser login"
```

```console runnable
$ sudo -u postgres psql --cluster 18/test -q -c "create role learner superuser login"
```

```console runnable
$ psql -p 5433 -tAq -c "select current_setting('cluster_name')"
psql: error: connection to server on socket "/var/run/postgresql/.s.PGSQL.5433" failed: FATAL:  database "learner" does not exist
```

Which is the second refusal, and it is a different one. The role exists now. What does not exist is a database called `learner`, because `psql` connects to a database named after the user unless told otherwise, and a new cluster has `postgres`, `template0` and `template1`. Two ways out: name a database that does exist with `-d postgres`, or create the one the client is going to ask for.

```console runnable
$ createdb -p 5433; echo "exit $?"
exit 0
```

```console runnable
$ createdb -p 5434; echo "exit $?"
exit 0
```

`createdb` with no argument creates a database named after the current user, which is exactly the name the client will look for. Both clusters now have a `learner` role and a `learner` database, which is the state the packaged cluster was handed to you in.

## Asking a server which one it is

Three settings answer the question, and all three are readable from any connection.

```console runnable
$ psql -p 5433 -tAq -c "select current_setting('cluster_name'), current_setting('port'), current_setting('data_directory')"
18/app|5433|/var/lib/postgresql/18/app
```

`cluster_name` is the one the packaging set, the port is what you dialled, and the data directory is the only one of the three that cannot be made up. Two more settings say where the configuration came from.

```console runnable
$ psql -p 5433 -tAq -c "select current_setting('config_file'), current_setting('hba_file')"
/etc/postgresql/18/app/postgresql.conf|/etc/postgresql/18/app/pg_hba.conf
```

Both of them inside the tree for this cluster and not the one for `main`, which is the whole reason the packaging passes a configuration file on the command line. And `psql` has a command that prints what it connected to without a query at all.

```console runnable
$ psql -p 5433 -c '\conninfo' | sed -E 's/\| [0-9]{5,}/| NNNNNNN/'
           Connection Information
      Parameter       |        Value        
----------------------+---------------------
 Database             | learner
 Client User          | learner
 Socket Directory     | /var/run/postgresql
 Server Port          | 5433
 Options              | 
 Protocol Version     | 3.0
 Password Used        | false
 GSSAPI Authenticated | false
 Backend PID          | NNNNNNN
 SSL Connection       | false
 Superuser            | on
 Hot Standby          | off
(12 rows)
```

Twelve rows, of which the three that matter here are the socket directory, the server port and the database. Nothing in there names the cluster, because the cluster name is a server setting rather than a connection property, which is why `cluster_name` is the thing to select when you want one short answer.

## Six ways to say which cluster

The bare `psql` above took the last rule in the list of seven the previous lesson read, the one that says to use the cluster on port 5432 when nothing else has an opinion. The other ways start with the two that name a port or a cluster outright, and both have an environment variable and a command line spelling.

```console runnable
$ PGPORT=5434 psql -tAq -c "select current_setting('cluster_name')"
18/test
```

```console runnable
$ psql --cluster 18/test -tAq -c "select current_setting('cluster_name')"
18/test
```

```console runnable
$ PGCLUSTER=18/app psql -tAq -c "select current_setting('cluster_name'), current_setting('port')"
18/app|5433
```

A port is the most direct of all, since it is what libpq actually uses, and the cluster option is the wrapper's own, which turns a version and a name into a port and a socket directory by reading the configuration tree. The environment spelling of each does the same job for every program in the session rather than for one command, which is what you want in a script that talks to one cluster throughout.

Then the file in your home directory, three fields holding a version, a cluster and a database.

```console runnable
$ printf '18 app learner\n' > /home/learner/.postgresqlrc
```

```console runnable
$ psql -tAq -c "select current_setting('cluster_name')"
18/app
```

That is a trap worth setting off once in a quiet moment, because a file you wrote weeks ago silently changes where every client goes and nothing on the command line hints at it. Removing it puts the default back.

```console runnable
$ rm -f /home/learner/.postgresqlrc
```

```console runnable
$ psql -tAq -c "select current_setting('cluster_name')"
18/main
```

The last way is the one to actually use, and it is not a wrapper feature at all but a libpq one, which means it works with every client and every language binding rather than only with the Debian packaging. A service file turns a set of connection parameters into a name.

```console runnable
$ printf '[app]\nport=5433\ndbname=learner\n\n[test]\nport=5434\ndbname=learner\n' > /home/learner/.pg_service.conf
```

```console runnable
$ cat /home/learner/.pg_service.conf
[app]
port=5433
dbname=learner

[test]
port=5434
dbname=learner
```

```console runnable
$ psql service=app -tAq -c "select current_setting('cluster_name')"
18/app
```

```console runnable
$ PGSERVICE=test psql -tAq -c "select current_setting('cluster_name')"
18/test
```

One name instead of a port and a database, written once in a file that a program is told to read rather than having the port built into it. The name can be given as a parameter or set in the environment, and a parameter written after the service name overrides what the file said, because libpq applies them in the order it reads them.

```console runnable
$ psql "service=app port=5434" -tAq -c "select current_setting('cluster_name')"
18/test
```

So the rule when two of these disagree is that the later and the more specific wins, with an explicit host beating everything, because naming a host means you are not talking about a local cluster at all. A service name that is not in the file is an error from the client before any connection is attempted.

```console runnable
$ psql service=nope -tAq -c "select 1"; echo "exit $?"
psql: error: definition of service "nope" not found
exit 2
```

## The same cluster over TCP

All three servers are listening on localhost, so over TCP the port picks the cluster exactly as it does over the socket. The difference is authentication, because the packaged `pg_hba.conf` trusts a local peer and asks a TCP client for a password, so the role needs one before this will work at all.

```console runnable
$ psql -p 5433 -q -c "alter role learner password 'labpass'"
```

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -p 5433 -tAq -c "select current_setting('cluster_name'), inet_server_addr(), inet_server_port()"
18/app|127.0.0.1|5433
```

Three answers from one query, the cluster that replied, the address it is listening on and the port, and the last two come from functions that report the server side of the connection rather than what the client asked for. Without the password there is no connection.

```console runnable
$ psql -h 127.0.0.1 -p 5433 -w -tAq -c "select 1"; echo "exit $?"
psql: error: connection to server at "127.0.0.1", port 5433 failed: fe_sendauth: no password supplied
exit 2
```

Which is the right default, and it is also why the rest of this lesson uses the socket. The thing to take from it is that the port is the only difference between the three servers over TCP, and getting it wrong does not produce an error, it produces the wrong database.
## The three collisions

Four things make a cluster, and three of them are shared resources that a second server can walk into. The port is the obvious one, and the quickest way to try it is to stop a cluster and give it a port that is taken.

```console runnable
$ sudo pg_ctlcluster 18 test stop; echo "exit $?"
exit 0
```

```console runnable
$ sudo pg_conftool 18 test set port 5432
```

```console runnable
$ sudo pg_conftool 18 test show port
port = 5432
```

```console runnable
$ sudo pg_ctlcluster 18 test start; echo "exit $?"
Error: Port conflict: another instance is already running on /var/run/postgresql with port 5432
exit 1
```

The refusal did not come from Postgres. No server was started, nothing was written to any log, and the message is the wrapper's own, because it looked in the socket directory before doing anything else and found a cluster already answering on that port. The proof that it is looking at the socket rather than at TCP is to turn TCP off altogether and try again.

```console runnable
$ sudo pg_conftool 18 test set listen_addresses ''
```

```console runnable
$ sudo pg_ctlcluster 18 test start; echo "exit $?"
Error: Port conflict: another instance is already running on /var/run/postgresql with port 5432
exit 1
```

Same message. `listen_addresses` with nothing in it means the server will not listen on a network address at all, so there is no TCP port to collide with, and the wrapper still refuses, because the conflict it checks for is the socket file whose name carries the port number. That check is why a packaged cluster is hard to collide by accident, and it is also why the error is so much clearer than what the server itself would have said.

To see what the server says you have to go around the wrapper, which means `pg_ctl` and the configuration file named by hand, because a packaged cluster keeps its configuration outside its data directory. The first run puts the socket somewhere free and leaves the port taken.

```console runnable
$ sudo -u postgres /usr/lib/postgresql/18/bin/pg_ctl -D /var/lib/postgresql/18/test -l /var/log/postgresql/sc-x.log -o "-c config_file=/etc/postgresql/18/test/postgresql.conf -c listen_addresses=localhost -k /tmp" start > /dev/null 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ sudo sed -E 's/^[0-9-]+ [0-9:.]+ UTC \[[0-9]+\] /<when> [NNN] /' /var/log/postgresql/sc-x.log | tail -7 | fold -s -w 92
<when> [NNN] LOG:  could not bind IPv6 address "::1": Address already in use
<when> [NNN] HINT:  Is another postmaster already running on port 5432? If not, wait a few 
seconds and retry.
<when> [NNN] LOG:  could not bind IPv4 address "127.0.0.1": Address already in use
<when> [NNN] HINT:  Is another postmaster already running on port 5432? If not, wait a few 
seconds and retry.
<when> [NNN] WARNING:  could not create listen socket for "localhost"
<when> [NNN] FATAL:  could not create any TCP/IP sockets
<when> [NNN] LOG:  database system is shut down
```

Seven lines, of which the four in the middle are the story. The server tried both localhost addresses, failed on each with the same reason from the kernel, and printed a hint that names the port and says to wait a few seconds in case the previous server is still shutting down. Then a warning that it could not create a listen socket for the one name it was given, and then the fatal error, which is worth reading carefully: it did not fail because one address was busy, it failed because it had no TCP socket at all. A server given two addresses and able to bind one of them starts.

The second run leaves TCP off and lets the socket collide instead.

```console runnable
$ sudo -u postgres /usr/lib/postgresql/18/bin/pg_ctl -D /var/lib/postgresql/18/test -l /var/log/postgresql/sc-y.log -o "-c config_file=/etc/postgresql/18/test/postgresql.conf -c listen_addresses=" start > /dev/null 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ sudo sed -E -e 's/^[0-9-]+ [0-9:.]+ UTC \[[0-9]+\] /<when> [NNN] /' -e 's/PID [0-9]+/PID NNN/' /var/log/postgresql/sc-y.log | tail -3 | fold -s -w 92
<when> [NNN] FATAL:  lock file "/var/run/postgresql/.s.PGSQL.5432.lock" already exists
<when> [NNN] HINT:  Is another postmaster (PID NNN) using socket file 
"/var/run/postgresql/.s.PGSQL.5432"?
<when> [NNN] LOG:  database system is shut down
```

Three lines and a different mechanism. There is no kernel error here, because the server never got as far as a system call that could fail that way. It found a lock file beside the socket, read the pid out of it, checked that the process is alive, and refused with a hint naming the process that owns the socket. That lock file is the thing the previous lesson's `postmaster.pid` does for the data directory, and it is the second of the three collisions. The third is the data directory itself, which is `postmaster.pid`, the one the last lesson produced by starting a cluster twice.

Putting the port back and starting the cluster properly costs three commands.

```console runnable
$ sudo rm -f /var/log/postgresql/sc-x.log /var/log/postgresql/sc-y.log
```

```console runnable
$ sudo pg_conftool 18 test set port 5434
```

```console runnable
$ sudo pg_conftool 18 test set listen_addresses localhost
```

```console runnable
$ sudo pg_ctlcluster 18 test start; echo "exit $?"
exit 0
```

```console runnable
$ pg_lsclusters --no-header | awk '{print $2, $3, $4}'
app 5433 online
main 5432 online
test 5434 online
```

## A cluster the packaging does not know about

Everything so far went through the packaging. Nothing requires that. `initdb` is on the path and the directory you are standing in is yours, so a fourth cluster is one command, with the encoding and the locale named explicitly because an empty environment would otherwise give you the C locale and `SQL_ASCII`.

```console runnable
$ initdb -D mine -E UTF8 --locale=C > mine-initdb.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ ls mine | wc -l
22
```

Twenty two entries, the same twenty two the module's third lesson counted, and a configuration file inside the data directory rather than in a tree in `/etc`. Starting it needs a port nothing else is using and a socket directory you can write to, since the compiled in default on this machine is the packaging's directory and that belongs to `postgres`.

```console runnable
$ pg_ctl -D mine -l mine/server.log -o "-p 5450 -k /home/learner/lab/sc-lab/mine" start > /dev/null; echo "exit $?"
exit 0
```

Four servers are now running on this machine. The inventory still shows three.

```console runnable
$ pg_lsclusters --no-header | awk '{print $2, $3, $4}'
app 5433 online
main 5432 online
test 5434 online
```

```console runnable
$ ls /etc/postgresql/18
app
main
test
```

Which is the whole point of this section. `pg_lsclusters` is a listing of `/etc/postgresql`, not a scan of running processes, so a cluster created by hand is invisible to it, invisible to `pg_ctlcluster`, invisible to the service manager and therefore absent at the next boot, and invisible to whatever monitoring you built on top of the inventory. The process list is the only place all four appear.

```console runnable
$ ps -eo user,args | grep '[p]ostgres -D' | sed -E 's/ +/ /' | fold -s -w 92
postgres /usr/lib/postgresql/18/bin/postgres -D /var/lib/postgresql/18/main -c 
config_file=/etc/postgresql/18/main/postgresql.conf
postgres /usr/lib/postgresql/18/bin/postgres -D /var/lib/postgresql/18/app -c 
config_file=/etc/postgresql/18/app/postgresql.conf
postgres /usr/lib/postgresql/18/bin/postgres -D /var/lib/postgresql/18/test -c 
config_file=/etc/postgresql/18/test/postgresql.conf
learner /usr/lib/postgresql/18/bin/postgres -D mine -p 5450 -k /home/learner/lab/sc-lab/mine
```

The fourth line is the one that is different. It belongs to `learner` rather than to `postgres`, the data directory is relative because that is how it was typed, and the port and the socket directory are on the command line rather than in a configuration file, because that is where `pg_ctl` was told to put them. Its children have no cluster name in their titles.

```console runnable
$ ps -eo args | grep '[p]ostgres:' | grep -v ' 18/' | sort
postgres: autovacuum launcher 
postgres: background writer 
postgres: checkpointer 
postgres: io worker 0
postgres: io worker 1
postgres: io worker 2
postgres: logical replication launcher 
postgres: walwriter 
```

Eight processes that say nothing about which server they belong to, which on a machine with one hand made cluster is tolerable and on a machine with four is not. `cluster_name` is a setting like any other and setting it costs nothing, which is the lesson the packaging already learned.

The client is the other thing that does not know about this cluster.

```console runnable
$ psql -p 5450 -tAq -c "select 1"; echo "exit $?"
psql: error: connection to server on socket "/var/run/postgresql/.s.PGSQL.5450" failed: No such file or directory
	Is the server running locally and accepting connections on that socket?
exit 2
```

The port is right and the socket is not there, because the client looked in its own compiled in default directory and the server put its socket where it was told. Naming the directory finds it.

```console runnable
$ psql -h /home/learner/lab/sc-lab/mine -p 5450 -d postgres -tAq -c "select coalesce(nullif(current_setting('cluster_name'),''),'(empty)'), current_setting('unix_socket_directories')"
(empty)|/home/learner/lab/sc-lab/mine
```

```console runnable
$ ls -A mine | grep PGSQL
.s.PGSQL.5450
.s.PGSQL.5450.lock
```

Two files, the socket and its lock, sitting in the data directory because that is the directory I passed. The kernel knows about this server exactly as it knows about the other three.

```console runnable
$ ipcs -m | grep -c '^0x'
4
```

Four segments now, one per running server, keyed by four different inodes. Stopping it brings the machine back to three.

```console runnable
$ pg_ctl -D mine stop > /dev/null; echo "exit $?"
exit 0
```
## Dividing one machine between three servers

Every cluster was created with the same defaults, which is the first thing to fix on a machine that is going to run more than one of them.

```console runnable
$ for p in 5432 5433 5434; do psql -p $p -d postgres -tAq -c "select current_setting('port') || ' ' || current_setting('shared_buffers') || ' ' || current_setting('max_connections')"; done
5432 128MB 100
5433 128MB 100
5434 128MB 100
```

A hundred connections each and a hundred and twenty eight megabytes of buffers each, three times, because `initdb` chose those numbers without knowing anything about the other two. The shared memory each one reserved says the same thing.

```console runnable
$ for p in 5432 5433 5434; do psql -p $p -d postgres -tAq -c "select current_setting('port') || ' ' || pg_size_pretty(sum(size)) from pg_shmem_allocations"; done
5432 150 MB
5433 150 MB
5434 150 MB
```

Four hundred and fifty megabytes of shared memory for three servers that between them are doing nothing at all, and on this machine that is a serious fraction of what there is. The arithmetic to do before creating a second cluster is simple and nobody does it: `shared_buffers` is per cluster, `work_mem` is per sort inside each cluster, and `max_connections` multiplies the number of processes the machine may have to run. Three clusters at defaults is three times the appetite of one.

Fixing it is one setting and a restart, because `shared_buffers` cannot change while the server is up.

```console runnable
$ sudo pg_conftool 18 test set shared_buffers 32MB
```

```console runnable
$ sudo pg_ctlcluster 18 test restart; echo "exit $?"
exit 0
```

```console runnable
$ psql -p 5434 -d postgres -tAq -c "select current_setting('shared_buffers') || ' ' || pg_size_pretty(sum(size)) from pg_shmem_allocations"
32MB 44 MB
```

Thirty two megabytes of buffers brings the whole reservation down to forty four, which is a third of what the others take, and that is the shape of the decision: the cluster that matters gets the memory and the ones beside it get what is left. There is one more default to notice on a cluster you created as an afterthought.

```console runnable
$ grep -v '^#' /etc/postgresql/18/app/start.conf | grep .
auto
```

`auto`, which means it comes up at the next boot like the main one. Three clusters created for an afternoon's experiment are three clusters that start every time the machine does, and the previous lesson's `manual` or `disabled` is the one word that stops that.

## Stopping one of three

The last thing worth proving is that these really are independent, which is easiest to see by taking one away.

```console runnable
$ sudo pg_ctlcluster 18 app stop; echo "exit $?"
exit 0
```

```console runnable
$ pg_lsclusters --no-header | awk '{print $2, $3, $4}'
app 5433 down
main 5432 online
test 5434 online
```

```console runnable
$ psql -p 5433 -tAq -c "select 1"; echo "exit $?"
psql: error: connection to server on socket "/var/run/postgresql/.s.PGSQL.5433" failed: No such file or directory
	Is the server running locally and accepting connections on that socket?
exit 2
```

```console runnable
$ ls -A /var/run/postgresql
.s.PGSQL.5432
.s.PGSQL.5432.lock
.s.PGSQL.5434
.s.PGSQL.5434.lock
18-main.pid
18-test.pid
```

One cluster down, two still serving, the socket and the pid file for the one that stopped simply gone from the directory, and nothing in the other two aware that anything happened. That is what a cluster boundary buys, and it is the reason to spend a port and a hundred megabytes on one.

```console runnable
$ sudo pg_ctlcluster 18 app start; echo "exit $?"
exit 0
```
## The same job in MySQL

MySQL runs several servers on one machine too, and the difference is in the bookkeeping. There is no inventory command, no tree of configuration directories and no program that creates an instance for you. What there is instead is a list of things that must differ, and reading them off the running server is the way to find out how long the list is.

```console runnable
$ mysql -e "select @@port, @@mysqlx_port, @@socket, @@mysqlx_socket, @@datadir, @@pid_file\G"
*************************** 1. row ***************************
         @@port: 3306
  @@mysqlx_port: 33060
       @@socket: /var/run/mysqld/mysqld.sock
@@mysqlx_socket: /var/run/mysqld/mysqlx.sock
      @@datadir: /var/lib/mysql/
     @@pid_file: /run/mysqld/mysqld.pid
```

Six, where Postgres had four, because MySQL listens on two protocols rather than one. The classic protocol has a port and a socket, the X protocol has a port and a socket of its own, and then there is the data directory and the pid file. Miss any one of them and something collides.

The way to pin six values down is a file, which is also how a real second instance is configured, since every MySQL program accepts a defaults file and reads nothing else when it is given one.

```console runnable
$ mkdir -p my
```

```console runnable
$ printf '[mysqld]\nuser=learner\ndatadir=/home/learner/lab/sc-lab/my/data\nport=3307\nsocket=/home/learner/lab/sc-lab/my/my.sock\npid-file=/home/learner/lab/sc-lab/my/my.pid\nlog-error=/home/learner/lab/sc-lab/my/err.log\n' > my/second.cnf
```

```console runnable
$ cat my/second.cnf
[mysqld]
user=learner
datadir=/home/learner/lab/sc-lab/my/data
port=3307
socket=/home/learner/lab/sc-lab/my/my.sock
pid-file=/home/learner/lab/sc-lab/my/my.pid
log-error=/home/learner/lab/sc-lab/my/err.log
```

Four of the six, deliberately. Then the instance is initialised with the same file, which is where the data directory comes from, and with the log for the initialisation named separately so that the two phases do not write into one file.

```console runnable
$ mysqld --defaults-file=$HOME/lab/sc-lab/my/second.cnf --initialize-insecure --log-error=$HOME/lab/sc-lab/my/init.log; echo "exit $?"
exit 0
```

```console runnable
$ ls my/data | wc -l
22
```

```console runnable
$ grep -c ERROR my/init.log
0
```

Twenty two entries, as the module's third lesson found, and no errors. Two lines of that log are worth reading.

```console runnable
$ grep -E 'root@localhost|initializing' my/init.log | sed -E -e 's/^[0-9T:.-]+Z [0-9]+ //' -e 's/process [0-9]+/process NNN/' | fold -s -w 92
[System] [MY-013169] [Server] /usr/sbin/mysqld (mysqld 8.4.11-0ubuntu0.26.04.1) 
initializing of server in progress as process NNN
[Warning] [MY-010453] [Server] root@localhost is created with an empty password ! Please 
consider switching off the --initialize-insecure option.
```

The first says what it is doing and names its own process, and the second is the warning that the insecure spelling earns, because the root account it created has no password at all. That is a fine thing for an instance you are about to throw away and nothing else.

Starting it is the defaults file and nothing more, in the background, with a wait until it answers rather than a guess at how long it takes.

```console runnable
$ mysqld --defaults-file=$HOME/lab/sc-lab/my/second.cnf > /dev/null 2>&1 &
```

```console runnable
$ i=0; while ! mysqladmin --socket=my/my.sock -u root ping > /dev/null 2>&1 && [ $i -lt 60 ]; do i=$((i+1)); sleep 1; done; echo it answered
it answered
```

It answered, so the server is up. And it is broken.

```console runnable
$ grep -c ERROR my/err.log
4
```

```console runnable
$ grep ERROR my/err.log | sed -E 's/^[0-9T:.-]+Z [0-9]+ //' | fold -s -w 92
[ERROR] [MY-011292] [Server] Plugin mysqlx reported: 'Preparation of I/O interfaces failed, 
X Protocol won't be accessible'
[ERROR] [MY-011300] [Server] Plugin mysqlx reported: 'Setup of bind-address: '*' port: 
33060 failed, `bind()` failed with error: Address already in use (98). Do you already have 
another mysqld server running with Mysqlx ?'
[ERROR] [MY-013597] [Server] Plugin mysqlx reported: 'Value '*' set to 
`Mysqlx_bind_address`, X Plugin can't bind to it. Skipping this value.'
[ERROR] [MY-011300] [Server] Plugin mysqlx reported: 'Setup of socket: 
'/var/run/mysqld/mysqlx.sock' failed, can't open lock file /var/run/mysqld/mysqlx.sock.lock'
```

Four errors, all from one plugin, and the server did not stop for any of them. The X protocol wanted its default port, found the first server already holding it, could not bind, then tried its default socket and could not take the lock file either, and gave up with a line saying the X protocol will not be accessible. Everything else about the server works.

```console runnable
$ grep 'ready for connections' my/err.log | sed -E 's/^[0-9T:.-]+Z [0-9]+ //' | fold -s -w 92
[System] [MY-010931] [Server] /usr/sbin/mysqld: ready for connections. Version: 
'8.4.11-0ubuntu0.26.04.1'  socket: '/home/learner/lab/sc-lab/my/my.sock'  port: 3307  
(Ubuntu).
```

One line saying it is ready for connections, on the port and socket from the file, and that is the line a startup script greps for. A second instance that comes up like this looks healthy to anybody who reads only that line, has been running for a week before somebody tries to connect to it with a client that uses the X protocol, and the variable even tells you the wrong thing.

```console runnable
$ mysql --socket=my/my.sock -u root -e "select @@port, @@mysqlx_port, @@socket\G"
*************************** 1. row ***************************
       @@port: 3307
@@mysqlx_port: 33060
     @@socket: /home/learner/lab/sc-lab/my/my.sock
```

Port 3307 as asked, and `mysqlx_port` still reporting 33060 as though it were listening there, because the variable holds what was configured rather than what succeeded. Fixing it is two more lines in the file.

```console runnable
$ mysqladmin --socket=my/my.sock -u root shutdown; echo "exit $?"
exit 0
```

```console runnable
$ printf 'mysqlx_port=33070\nmysqlx_socket=/home/learner/lab/sc-lab/my/myx.sock\n' >> my/second.cnf
```

```console runnable
$ rm -f my/err.log
```

```console runnable
$ mysqld --defaults-file=$HOME/lab/sc-lab/my/second.cnf > /dev/null 2>&1 &
```

```console runnable
$ i=0; while ! mysqladmin --socket=my/my.sock -u root ping > /dev/null 2>&1 && [ $i -lt 60 ]; do i=$((i+1)); sleep 1; done; echo it answered
it answered
```

```console runnable
$ grep -c ERROR my/err.log
0
```

```console runnable
$ grep 'ready for connections' my/err.log | sed -E 's/^[0-9T:.-]+Z [0-9]+ //' | fold -s -w 92
[System] [MY-011323] [Server] X Plugin ready for connections. Bind-address: '::' port: 
33070, socket: /home/learner/lab/sc-lab/my/myx.sock
[System] [MY-010931] [Server] /usr/sbin/mysqld: ready for connections. Version: 
'8.4.11-0ubuntu0.26.04.1'  socket: '/home/learner/lab/sc-lab/my/my.sock'  port: 3307  
(Ubuntu).
```

No errors this time, and two ready lines rather than one, because the X plugin now has an address of its own and says so. The six values are all ours.

```console runnable
$ mysql --socket=my/my.sock -u root -e "select @@port, @@mysqlx_port, @@socket, @@mysqlx_socket\G"
*************************** 1. row ***************************
         @@port: 3307
  @@mysqlx_port: 33070
       @@socket: /home/learner/lab/sc-lab/my/my.sock
@@mysqlx_socket: /home/learner/lab/sc-lab/my/myx.sock
```

There is one more consequence of the defaults file, and it is the kind of thing worth checking before anybody else does.

```console runnable
$ ss -lnt | grep -E ':(3306|3307|33060|33070)[[:space:]]' | sort -k4 | awk '{print $1, $4}'
LISTEN *:33070
LISTEN *:3307
LISTEN 127.0.0.1:33060
LISTEN 127.0.0.1:3306
```

The two servers are not listening the same way. The packaged one is on `127.0.0.1` for both protocols because the distribution's configuration says so, and ours is on every address on the machine, because a defaults file replaces the distribution's files rather than adding to them, so the `bind-address` line that came with the package was never read. A second instance assembled this way is reachable from the network with a root account that has no password.

The first server never noticed any of this.

```console runnable
$ mysql -e "select @@port, @@datadir\G"
*************************** 1. row ***************************
   @@port: 3306
@@datadir: /var/lib/mysql/
```

```console runnable
$ ps -eo args | grep -c '[m]ysqld '
2
```

```console runnable
$ ps -eo args | grep '[m]ysqld ' | awk '{print $1, $2}'
/usr/sbin/mysqld --daemonize
mysqld --defaults-file=/home/learner/lab/sc-lab/my/second.cnf
```

Two processes, two data directories, and the only thing that makes the second one findable is the defaults file whose path is in its command line. Shutting it down goes through its own socket, because `mysqladmin` has the same problem every client has: it has to be told which server you mean.

```console runnable
$ mysqladmin --socket=my/my.sock -u root shutdown; echo "exit $?"
exit 0
```

```console runnable
$ ls my
data
err.log
init.log
second.cnf
```

The socket and the pid file are gone and the data directory and the logs remain, which is the same bookkeeping Postgres does, by hand.

## And in SQLite

There is no such thing as several SQLite clusters, because there is no server to run twice. What there is instead is several files, and the interesting question is not how to run two of them but how to use two at once.

```console runnable
$ mkdir -p sq
```

```console runnable
$ sqlite3 sq/one.db "create table t(a int); insert into t values (1),(2)"
```

```console runnable
$ sqlite3 sq/two.db "create table u(b int); insert into u values (2),(3)"
```

One table in each of two files. A single connection can hold both.

```console runnable
$ sqlite3 sq/one.db "attach 'sq/two.db' as two; select count(*) from t; select count(*) from two.u"
2
2
```

The second file is attached under a name, and from then on `two.u` is as ordinary a table as `t` is. Which means a join across two database files costs nothing and reads like any other join.

```console runnable
$ sqlite3 sq/one.db "attach 'sq/two.db' as two; select t.a from t join two.u on u.b = t.a"
2
```

That is the thing Postgres cannot do. Two clusters on one machine are two servers with no connection between them, and a query in one cannot see a table in the other without something like the foreign data wrapper. Two SQLite files in one process are one namespace. The list of what is attached is a pragma.

```console runnable
$ sqlite3 sq/one.db "attach 'sq/two.db' as two; pragma database_list"
0|main|/home/learner/lab/sc-lab/sq/one.db
2|two|/home/learner/lab/sc-lab/sq/two.db
```

Sequence zero is always the main database, the one the connection was opened on, and sequence one is reserved for the temporary database and does not appear until something has used it, which is why the file attached here is sequence two. The shell has its own spelling of the same list, which adds whether each one is writable.

```console runnable
$ printf "attach 'sq/two.db' as two;\n.databases\n" | sqlite3 sq/one.db
main: /home/learner/lab/sc-lab/sq/one.db r/w
two: /home/learner/lab/sc-lab/sq/two.db r/w
```

The limit is a compile time one with a default this build kept.

```console runnable
$ sqlite3 sq/one.db ".limits attached"
            attached 10
```

```console runnable
$ for i in 1 2 3 4 5 6 7 8 9 10 11; do sqlite3 "sq/d$i.db" "create table x(i int)"; done
```

```console runnable
$ { for i in 1 2 3 4 5 6 7 8 9 10 11; do printf "attach 'sq/d%s.db' as a%s;\n" "$i" "$i"; done; echo "select count(*) from pragma_database_list;"; } > sq/att.sql
```

```console runnable
$ sqlite3 sq/one.db ".read sq/att.sql"
Runtime error near line 11: too many attached databases - max 10
11
```

Ten attachments is the limit, the eleventh is refused with a message that names it, and the pragma then reports eleven databases, which is the ten that attached plus the main one. The refusal is per statement rather than fatal, so the script carried on and the query after it ran.

```console runnable
$ ls sq | wc -l
14
```
## What to remember

A cluster is a server, and several databases inside one server are not the same thing as several servers, so the reasons to run two are the things a database cannot have of its own, a major version, a restart only setting, an encoding chosen at creation, and separation.

`pg_createcluster` picks the next free port and derives the data directory, the configuration tree and the log file from the version and the name, so nothing collides unless you make it collide.

The inventory is ordered by cluster name rather than by port, and the headerless form is the one to parse.

Four things belong to one cluster alone, the data directory, the port, the socket and the block of shared memory, and the first three are the three ways a second server can collide.

All the sockets live in one directory and the port is in the file name, which is how one directory holds as many clusters as you like.

The System V segment a server registers is fifty six bytes and its key is the inode number of the data directory, which is why two clusters can never collide on it.

The real shared memory is mapped rather than registered, which is why `ipcs` shows fifty six bytes while the server reports a hundred and fifty megabytes.

Postgres on Linux takes no System V semaphores at all, so `ipcs -s` is empty however many clusters are running.

A cluster you just created has one role, named after whoever ran `initdb`, and three databases, none of them named after you, which is two refusals in a row for the first connection.

`cluster_name` is what puts the cluster in the process titles and in one short query, and a cluster created by hand has it empty.

Seven rules decide which cluster a client picks, and the later and more specific one wins, with an explicit host beating everything because it means you are not talking about a local cluster at all.

A service file is the one selection mechanism that is libpq's rather than the packaging's, so it works with every client in every language, and a parameter written after the service name overrides the file.

A file in your home directory that names a cluster changes where every client goes with nothing on the command line to hint at it.

The wrapper refuses a port conflict by looking in the socket directory, so it refuses even when the server would not have listened on TCP at all.

`could not create any TCP/IP sockets` is the fatal error for a port collision, and it is fatal because no address worked rather than because one did not.

A socket collision is a lock file that already exists, and the hint names the pid that owns it, because that pid is written in the lock file.

`pg_lsclusters` lists `/etc/postgresql` rather than running processes, so a cluster made by hand with `initdb` is invisible to it, to `pg_ctlcluster`, to the service manager and to anything you built on the inventory.

`shared_buffers` and `max_connections` are per cluster, so three clusters at the defaults have three times the appetite of one and the arithmetic is yours to do.

A cluster created for an afternoon has `auto` in its startup file and will come up at every boot until somebody writes `manual` there.

MySQL has six things that must differ rather than four, because the X protocol has a port and a socket of its own, and a defaults file is the way to pin all six down.

An instance started with three of the six changed comes up, says it is ready for connections, logs four errors from the X plugin and still reports the port it failed to bind, which is the kind of half failure that survives for weeks.

A defaults file replaces the distribution's configuration rather than adding to it, so the `bind-address` line that came with the package is not read and the second instance listens on every address.

SQLite has nothing to run twice, and two files attached in one connection are one namespace, which is a cross file join that no pair of Postgres clusters can do.

Ten attachments is the compile time limit, the eleventh is refused per statement rather than fatally, and the pragma that lists them counts the main database too.

```quiz
id: sc-q1
question: Three clusters are running and ipcs -m shows three segments of fifty six bytes each. What are the keys?
options:
  - text: The inode numbers of the three data directories.
    correct: true
  - text: The three port numbers, so that the key and the port always agree.
    why: The port is not involved. Two clusters on different ports in one directory would still need distinct keys, and the inode gives them that for free.
  - text: Random numbers the postmaster picks and writes into postmaster.pid.
    why: The pid file does carry the key, but it is not random. It is derived, which is what lets a second postmaster compute it rather than read it.
  - text: A hash of the cluster name, which is why the packaging insists every cluster has one.
    why: A hand made cluster has no cluster name at all and still registers a segment, so the name cannot be the source.
explain: Two directories on one filesystem cannot share an inode, so deriving the key from it guarantees that two clusters never collide there, and it also lets a postmaster work out which segment belongs to the files it is about to open.
```

```quiz
id: sc-q2
question: All three clusters put their socket in /var/run/postgresql. What keeps them apart?
options:
  - text: The port number is part of the socket file name, so each cluster has its own file in the shared directory.
    correct: true
  - text: Each cluster gets a subdirectory named after it.
    why: There are no subdirectories there. The listing is a flat set of sockets, lock files and pid files.
  - text: The lock file beside each socket, which the servers take turns holding.
    why: The lock file is not a turn. It exists once per socket and holds the pid of the one server that owns that socket.
  - text: Nothing does, which is why only one cluster can use the packaging's socket directory.
    why: Three clusters are using it at once in this lesson, and the listing shows three sockets side by side.
explain: Because the port is in the name, one directory holds as many clusters as you like, and a client that knows the port finds the right file without being told anything else.
```

```quiz
id: sc-q3
question: A cluster with listen_addresses set to nothing at all is given a port that another cluster is using, and pg_ctlcluster still refuses to start it. Why?
options:
  - text: The wrapper checks for a socket file with that port in its name, and the socket exists whether or not the server would have listened on TCP.
    correct: true
  - text: It asked the kernel to bind the port and the bind failed.
    why: No server was started and nothing bound anything. The refusal comes from the wrapper before pg_ctl is called.
  - text: The configuration file is invalid, since listen_addresses cannot be empty.
    why: An empty listen_addresses is valid and means socket connections only, which is a reasonable setting for a cluster nobody should reach over the network.
  - text: Two clusters cannot share a configuration directory.
    why: They do not share one. Each has its own tree under /etc/postgresql named after it.
explain: The socket is the shared resource the wrapper can see cheaply, and since the port is in the socket file name, checking the directory catches the conflict for both kinds of listener at once.
```

```quiz
id: sc-q4
question: A second cluster is started by hand with a port that is taken and a socket directory that is free. The log ends with a fatal error about TCP/IP sockets. What does fatal mean there?
options:
  - text: Not one of the addresses it was given could be bound, so the server has no network listener at all and will not continue.
    correct: true
  - text: One of the two localhost addresses failed, and a single failure is fatal.
    why: Each failed bind is logged at LOG with a hint, and a warning follows for the name. The fatal error comes only when nothing is left.
  - text: The socket directory was also in use.
    why: The socket directory was free, which is the point of the setup. Had it collided the error would have named a lock file instead.
  - text: The data directory was locked by the other server.
    why: The two clusters have different data directories. A data directory collision produces a postmaster.pid error, which is the third kind.
explain: A server given several addresses and able to bind one of them starts, so the fatal error is about having none rather than about losing one, and the two LOG lines above it name the addresses it tried.
```

```quiz
id: sc-q5
question: A cluster created a minute ago refuses the first connection with a message about a role, and then with a message about a database. Why two?
options:
  - text: A new cluster has only the role initdb created and only the three databases it made, and the client asks for a role and a database named after you.
    correct: true
  - text: The role was created but not granted the login attribute, so the second error is the same problem again.
    why: The role was created with login. The second error names a database, which is a different object entirely.
  - text: The packaging grants roles when it creates a cluster and this one was made without it.
    why: The packaging creates no roles. The cluster the course has been using had its role created the same way, by somebody running a command.
  - text: The connection was going to the wrong cluster both times.
    why: Both errors name the socket for the new cluster's port, and the server answering is the new one.
explain: A role is a row in a catalog inside one cluster and a database is a directory inside one cluster, so neither is inherited from the machine or from the other clusters, and a cluster of your own needs both created before a bare psql works.
```

```quiz
id: sc-q6
question: A service file defines app with port 5433, and the client is run with service=app port=5434. Which cluster answers?
options:
  - text: The one on 5434, because a parameter given after the service name overrides what the file said.
    correct: true
  - text: The one on 5433, because the file is more specific than the command line.
    why: It is the other way around. The file supplies defaults for the name and anything later replaces them.
  - text: Neither, because the two values conflict and libpq refuses.
    why: There is no conflict to refuse. libpq applies parameters in the order it reads them and the last one for a given key wins.
  - text: Both are tried in turn, 5433 first.
    why: Several hosts in one string are tried in turn, but that is a list of hosts, not a disagreement between two sources for one parameter.
explain: The whole selection list works this way, with the later and more specific source winning, which is why an explicit host beats every cluster rule and a file in your home directory beats only the final fallback to 5432.
```

```quiz
id: sc-q7
question: A fourth server is running, started by hand with pg_ctl, and pg_lsclusters still shows three rows. What follows from that?
options:
  - text: The inventory is a listing of /etc/postgresql, so the hand made cluster is also invisible to pg_ctlcluster and to the service manager, and will not come back after a reboot.
    correct: true
  - text: The inventory only lists clusters owned by postgres, and this one belongs to learner.
    why: Ownership is a column in the listing, not a filter. A cluster owned by another account would still appear if it had a directory under /etc/postgresql.
  - text: The server is not really a cluster, since only pg_createcluster makes those.
    why: It is a cluster in every sense Postgres cares about, with a data directory, a control file, a port and a socket. What it lacks is a registration the packaging invented.
  - text: It will appear once it has been running long enough for the inventory to notice.
    why: Nothing scans for servers. The listing is built from directory names and the files inside them, so it will never appear.
explain: Registration is the directory under /etc/postgresql and nothing else, which is why a cluster made by hand is cheap to create and absent from every tool the packaging built on that directory.
```

```quiz
id: sc-q8
question: Three clusters created with pg_createcluster each report shared_buffers of 128MB. What has to be decided before putting a third one on a small machine?
options:
  - text: How to divide the memory, since shared_buffers is per cluster and each one reserves its own.
    correct: true
  - text: Nothing, because the three servers share one pool of buffers.
    why: Nothing is shared between clusters. Each postmaster maps its own region and the three reservations add up.
  - text: Whether to raise shared_buffers, since three clusters need more cache than one.
    why: The same data is not being cached three times. Three clusters hold different data and the machine has no more memory than before.
  - text: Which cluster gets the System V segment, since there is one per machine.
    why: There is one segment per cluster, keyed by its data directory, and they are fifty six bytes each.
explain: initdb chooses a default without knowing what else is on the machine, so three clusters reserve three times the memory and the per cluster settings, shared_buffers and max_connections among them, are the ones to set deliberately.
```

```quiz
id: sc-q9
question: A second mysqld is started with its data directory, port and socket changed and nothing else, and the log says it is ready for connections. What is wrong with it?
options:
  - text: The X protocol could not bind its own port or its own socket, so the server is up with four errors in the log and that protocol unavailable.
    correct: true
  - text: Nothing, since those three are the three things that have to differ.
    why: There are six. The X protocol has a port and a socket of its own, and the pid file is the sixth.
  - text: It refused to start and the ready line is from the first server.
    why: The ready line names the new port and the new socket, and a client connects to it happily over the classic protocol.
  - text: It is sharing the first server's data directory, which is why the plugin failed.
    why: The data directory was changed and is its own. The two failures name a TCP port and a socket lock file, both belonging to the X protocol.
explain: The variable still reports the port the plugin failed to bind, so the only honest sources are the error log and a listener listing, which is the shape of most MySQL multi instance mistakes.
```
```task
id: sc-two
title: "Two clusters of your own"
goal: |
  Create two more clusters on this machine with the packaging's own program, start them, and then prove what they do and do not share. Write four files.

  1. `made.txt` -- one line with six fields taken from the headerless inventory, the name, the port and the status of each of the two clusters, the one named `blue` first.
  2. `apart.txt` -- one line with two fields, the value of `cluster_name` as each of the two servers reports it, `blue` first.
  3. `procs.txt` -- one line with two fields, how many processes have a title beginning with the name of each cluster, `blue` first.
  4. `shm.txt` -- one line with two fields, how many of the two data directory inode numbers appear as a System V shared memory key, and how many System V semaphore arrays exist on the machine.

  Use the ports 5460 for `blue` and 5461 for `red`, and leave both clusters running.
folder: /home/learner/lab/sc-lab/two
setup: |
  mkdir -p /home/learner/lab/sc-lab/two
  sudo pg_ctlcluster 18 main start > /dev/null 2>&1 || true
  for c in blue red; do [ -d /etc/postgresql/18/$c ] && sudo pg_dropcluster --stop 18 $c; done
  rm -f /home/learner/lab/sc-lab/two/made.txt /home/learner/lab/sc-lab/two/apart.txt /home/learner/lab/sc-lab/two/procs.txt /home/learner/lab/sc-lab/two/shm.txt
hints:
  - 'The creation program takes an option for the port, and another that starts the cluster once it has made it.'
  - 'A new cluster has neither your role nor your database, so two commands as the postgres user and two as yourself come before the first bare connection.'
  - 'A process title begins with the word postgres, a space, and the version and cluster name joined by a slash, and a bracketed first character in the pattern keeps grep out of its own count.'
  - 'The key a server registers is the inode number of its data directory printed as eight hexadecimal digits behind 0x, and stat prints the inode with sudo since the directory is not yours to read.'
checks:
  - name: two clusters, two ports, both up
    run: cd /home/learner/lab/sc-lab/two && test -s made.txt && cat made.txt
    expect: |
      blue 5460 online red 5461 online
  - name: each server knows which one it is
    run: cd /home/learner/lab/sc-lab/two && test -s apart.txt && cat apart.txt
    expect: |
      18/blue 18/red
  - name: the same family of processes twice
    run: cd /home/learner/lab/sc-lab/two && test -s procs.txt && cat procs.txt
    expect: |
      8 8
  - name: two keys from two inodes and no semaphores at all
    run: cd /home/learner/lab/sc-lab/two && test -s shm.txt && cat shm.txt
    expect: |
      2 0
solution: |
  cd /home/learner/lab/sc-lab/two
  rm -f made.txt apart.txt procs.txt shm.txt
  for c in blue red; do [ -d /etc/postgresql/18/$c ] && sudo pg_dropcluster --stop 18 $c; done
  sudo pg_createcluster --start -p 5460 18 blue > /dev/null
  sudo pg_createcluster --start -p 5461 18 red > /dev/null
  for c in blue red; do sudo -u postgres psql --cluster 18/$c -q -c "create role learner superuser login"; done
  createdb -p 5460
  createdb -p 5461
  pg_lsclusters --no-header | awk '$2 == "blue" || $2 == "red" {printf "%s %s %s ", $2, $3, $4}' | sed 's/ $//' > made.txt
  echo "$(psql -p 5460 -tAq -c "select current_setting('cluster_name')") $(psql -p 5461 -tAq -c "select current_setting('cluster_name')")" > apart.txt
  echo "$(ps -eo args | grep -c '[p]ostgres: 18/blue') $(ps -eo args | grep -c '[p]ostgres: 18/red')" > procs.txt
  N=0
  for c in blue red; do k=$(printf '0x%08x' "$(sudo stat -c '%i' /var/lib/postgresql/18/$c)"); ipcs -m | grep -q "^$k " && N=$((N+1)); done
  echo "$N $(ipcs -s | grep -c '^0x')" > shm.txt
```

```task
id: sc-pick
title: "Which cluster answers"
goal: |
  Create one more cluster on port 5462 called `pick`, give it your role and your database, and then reach it four different ways without ever naming its port on the command line more than once. Write four files, each holding what the server answering says its `cluster_name` is.

  1. `port.txt` -- reached by giving the client the port.
  2. `cluster.txt` -- reached by giving the client the version and cluster name.
  3. `service.txt` -- two fields, the cluster name and the port, reached through a service named `pick` defined in your own service file.
  4. `rc.txt` -- two fields, the cluster a bare client reaches while a file in your home directory names `pick`, and the cluster a bare client reaches once that file is gone.
folder: /home/learner/lab/sc-lab/pick
setup: |
  mkdir -p /home/learner/lab/sc-lab/pick
  sudo pg_ctlcluster 18 main start > /dev/null 2>&1 || true
  [ -d /etc/postgresql/18/pick ] && sudo pg_dropcluster --stop 18 pick
  rm -f /home/learner/.pg_service.conf /home/learner/.postgresqlrc
  rm -f /home/learner/lab/sc-lab/pick/port.txt /home/learner/lab/sc-lab/pick/cluster.txt /home/learner/lab/sc-lab/pick/service.txt /home/learner/lab/sc-lab/pick/rc.txt
hints:
  - 'The service file lives in your home directory under the name libpq looks for, and a stanza is a name in square brackets followed by connection parameters one per line.'
  - 'A service needs a database name as well as a port, since the default database is still your account name.'
  - 'The file that names a cluster for every client takes three fields on one line, the version, the cluster and the database.'
  - 'Capture the first answer into a variable, remove the file, and only then run the second client, or the second answer will be the first one again.'
checks:
  - name: by port
    run: cd /home/learner/lab/sc-lab/pick && test -s port.txt && cat port.txt
    expect: |
      18/pick
  - name: by name
    run: cd /home/learner/lab/sc-lab/pick && test -s cluster.txt && cat cluster.txt
    expect: |
      18/pick
  - name: by service
    run: cd /home/learner/lab/sc-lab/pick && test -s service.txt && cat service.txt
    expect: |
      18/pick 5462
  - name: by a file in your home directory, and then without it
    run: cd /home/learner/lab/sc-lab/pick && test -s rc.txt && cat rc.txt
    expect: |
      18/pick 18/main
solution: |
  cd /home/learner/lab/sc-lab/pick
  rm -f port.txt cluster.txt service.txt rc.txt
  [ -d /etc/postgresql/18/pick ] && sudo pg_dropcluster --stop 18 pick
  sudo pg_createcluster --start -p 5462 18 pick > /dev/null
  sudo -u postgres psql --cluster 18/pick -q -c "create role learner superuser login"
  createdb -p 5462
  psql -p 5462 -tAq -c "select current_setting('cluster_name')" > port.txt
  psql --cluster 18/pick -tAq -c "select current_setting('cluster_name')" > cluster.txt
  printf '[pick]\nport=5462\ndbname=learner\n' > /home/learner/.pg_service.conf
  psql service=pick -tAq -c "select current_setting('cluster_name') || ' ' || current_setting('port')" > service.txt
  printf '18 pick learner\n' > /home/learner/.postgresqlrc
  A=$(psql -tAq -c "select current_setting('cluster_name')")
  rm -f /home/learner/.postgresqlrc
  echo "$A $(psql -tAq -c "select current_setting('cluster_name')")" > rc.txt
  rm -f /home/learner/.pg_service.conf
```

```task
id: sc-clash
title: "Collisions, and a cluster nobody registered"
goal: |
  Make a cluster collide with the one on 5432, read the two different refusals that come back, then build a cluster the packaging knows nothing about and see what that costs. Write four files.

  1. `clash.txt` -- one line with two fields, the exit code of starting a registered cluster whose port is already taken, and the status word the inventory then shows for it.
  2. `bind.txt` -- the last fatal line from the log of a server started by hand on the taken port with a socket directory of its own.
  3. `hidden.txt` -- one line with two fields, how many rows of the inventory mention the data directory of the cluster you made by hand, and the socket directory that cluster reports when you connect to it.
  4. `attach.txt` -- one line with two fields, the SQLite limit on attached databases, and how many rows the database list pragma returns with ten of them attached.

  Create the registered cluster as `clash` on port 5464 before changing its port, put the hand made cluster in `mine` inside the task folder, and give it port 5465 for the connection. Drop the `clash` cluster and stop the hand made server when you are done.
folder: /home/learner/lab/sc-lab/clash
setup: |
  mkdir -p /home/learner/lab/sc-lab/clash
  sudo pg_ctlcluster 18 main start > /dev/null 2>&1 || true
  [ -d /etc/postgresql/18/clash ] && sudo pg_dropcluster --stop 18 clash
  rm -rf /home/learner/lab/sc-lab/clash/mine
  rm -f /home/learner/lab/sc-lab/clash/clash.txt /home/learner/lab/sc-lab/clash/bind.txt /home/learner/lab/sc-lab/clash/hidden.txt /home/learner/lab/sc-lab/clash/attach.txt
hints:
  - 'The configuration tool writes the new port into the cluster you name, and the wrapper refuses before it starts anything because it looks in the socket directory.'
  - 'A server started by hand needs a log file and a socket directory it can write, and the socket directory is what keeps the second collision out of the way of the first.'
  - 'The inventory is built from the directories under /etc/postgresql, so counting its rows is a grep over its output rather than a search for a process.'
  - 'A client that is not given a host looks in the packaging socket directory, so connecting to the hand made cluster means naming its directory as the host.'
checks:
  - name: the wrapper refuses a taken port
    run: cd /home/learner/lab/sc-lab/clash && test -s clash.txt && cat clash.txt
    expect: |
      1 down
  - name: and the server itself refuses differently
    run: cd /home/learner/lab/sc-lab/clash && test -s bind.txt && cat bind.txt
    expect: |
      FATAL:  could not create any TCP/IP sockets
  - name: running, and in no inventory
    run: cd /home/learner/lab/sc-lab/clash && test -s hidden.txt && cat hidden.txt
    expect: |
      0 /home/learner/lab/sc-lab/clash/mine
  - name: ten attachments and eleven rows
    run: cd /home/learner/lab/sc-lab/clash && test -s attach.txt && cat attach.txt
    expect: |
      10 11
solution: |
  cd /home/learner/lab/sc-lab/clash
  rm -f clash.txt bind.txt hidden.txt attach.txt tcp.log mine.log att.sql
  rm -rf mine
  [ -d /etc/postgresql/18/clash ] && sudo pg_dropcluster --stop 18 clash
  sudo pg_createcluster -p 5464 18 clash > /dev/null
  sudo pg_conftool 18 clash set port 5432
  sudo pg_ctlcluster 18 clash start > /dev/null 2>&1
  echo "$? $(pg_lsclusters --no-header | awk '$2 == "clash" {print $4}')" > clash.txt
  initdb -D mine -E UTF8 --locale=C > /dev/null
  pg_ctl -D mine -l tcp.log -o "-p 5432 -k /home/learner/lab/sc-lab/clash/mine" start > /dev/null 2>&1
  grep -o 'FATAL.*' tcp.log | tail -1 > bind.txt
  pg_ctl -D mine -l mine.log -o "-p 5465 -k /home/learner/lab/sc-lab/clash/mine" start > /dev/null
  echo "$(pg_lsclusters --no-header | grep -c 'sc-lab/clash/mine') $(psql -h /home/learner/lab/sc-lab/clash/mine -p 5465 -d postgres -tAq -c "select current_setting('unix_socket_directories')")" > hidden.txt
  pg_ctl -D mine stop > /dev/null
  sudo pg_dropcluster --stop 18 clash
  for i in 1 2 3 4 5 6 7 8 9 10; do sqlite3 "a$i.db" "create table x(i int)"; done
  { for i in 1 2 3 4 5 6 7 8 9 10; do printf "attach 'a%s.db' as b%s;\n" "$i" "$i"; done; echo "select count(*) from pragma_database_list;"; } > att.sql
  echo "$(sqlite3 a1.db '.limits attached' | awk '{print $2}') $(sqlite3 a1.db '.read att.sql')" > attach.txt
```
