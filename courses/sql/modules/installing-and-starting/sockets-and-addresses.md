---
id: sockets-and-addresses
title: "Sockets and addresses"
summary: "Read the five settings that decide where a server listens, drive a cluster of your own through every state of them, reach it by socket, by address, by name and by URI, and read the refusals that come from each layer."
minutes: 45
objectives:
  - "Name the five listener settings, say which file they live in and why all five need a restart."
  - "Read the socket file, its lock file and the two TCP rows that one setting of localhost produces."
  - "Start a cluster with no TCP listener at all, with one address, with two and with every address, and prove each from outside."
  - "Reach one server by port, by address, by host name, by URI, by environment and by a list, and say which part libpq uses for what."
  - "Tell apart the four refusals, a port that is not listening, an address with no rule, a socket the caller may not open, and a listener that could not be created."
---

A server on a Unix machine can be reached in exactly two ways. One is a Unix-domain socket, a file on the local disk that only processes on this machine can open. The other is a TCP port, which anything that can route a packet to this machine can try. Which of the two exist, and where, is decided by five settings, and every one of them is read once when the postmaster starts and never looked at again.

That makes reachability a different question from permission. Whether a connection can arrive is this lesson. Whether it is then allowed in is the authentication file, which the module on [[client-authentication]] is about. Keeping the two apart is the whole skill here, because the four refusals in this lesson come from four different layers, and three of them never reach the database at all.

The work happens in `/home/learner/lab/sa-lab`. The packaged cluster is read without changing anything, and then a cluster of our own, created with `initdb` and owned by the learner, is driven through every state of those five settings.

## Where this server listens

The five settings are all in one place in the catalogue, and the last column is the one to notice.

```console runnable
$ psql -c "select name, setting, context from pg_settings where name in ('listen_addresses','port','unix_socket_directories','unix_socket_group','unix_socket_permissions') order by name"
          name           |       setting       |  context   
-------------------------+---------------------+------------
 listen_addresses        | localhost           | postmaster
 port                    | 5432                | postmaster
 unix_socket_directories | /var/run/postgresql | postmaster
 unix_socket_group       |                     | postmaster
 unix_socket_permissions | 0777                | postmaster
(5 rows)
```

A context of `postmaster` means the value is read at startup and a change needs a restart. There is no reload for any of them, which is why a mistake here is an outage rather than a warning.

Only two of the five are in the packaged configuration file at all.

```console runnable
$ grep -nE '^(port|listen_addresses|unix_socket)' /etc/postgresql/18/main/postgresql.conf
64:port = 5432				# (change requires restart)
68:unix_socket_directories = '/var/run/postgresql' # comma-separated list of directories
```

The other three are not set, so the server uses its built-in defaults, and the sample file is where those are written down.

```console runnable
$ grep -nE '^#(listen_addresses|unix_socket_directories|unix_socket_group|unix_socket_permissions)' /usr/share/postgresql/18/postgresql.conf.sample
60:#listen_addresses = 'localhost'		# what IP address(es) to listen on;
68:#unix_socket_directories = '/tmp'	# comma-separated list of directories
70:#unix_socket_group = ''			# (change requires restart)
71:#unix_socket_permissions = 0777		# begin with 0 to use octal notation
```

Two things in that listing are worth keeping. The default for `listen_addresses` is `localhost`, which is why a freshly installed server answers the loopback addresses and nothing else, and the sample's `unix_socket_directories` is `/tmp` while this machine says `/var/run/postgresql`, which is one of the lines the packaging changed and the module on [[configuration]] tracks.

The socket directory holds three files for one cluster.

```console runnable
$ ls -la /var/run/postgresql | awk 'NR > 1 {print $1, $3, $4, $9}'
drwxrwsr-x postgres postgres .
drwxr-xr-x root root ..
srwxrwxrwx postgres postgres .s.PGSQL.5432
-rw------- postgres postgres .s.PGSQL.5432.lock
-rw-r--r-- postgres postgres 18-main.pid
```

The socket itself is the first entry, with an `s` where a regular file would have a dash, and mode `0777` so that anybody on the machine may try. Beside it is a lock file at mode `0600`, which is how a second server discovers that this socket belongs to somebody. The third file is the extra pid file the packaging asks for.

The lock file is five lines, and they are the same five the data directory's own `postmaster.pid` begins with.

```console runnable
$ sudo cat /var/run/postgresql/.s.PGSQL.5432.lock | sed -E '1s/^[0-9]+$/NNN/; 3s/^[0-9]+$/EPOCH/'
NNN
/var/lib/postgresql/18/main
EPOCH
5432
/var/run/postgresql
```

The pid, the data directory, the start time, the port and the socket directory. A program that finds this file knows which process owns the socket, which is exactly what the error message in the last lesson printed when a second server tried to take it.

From outside the database, the two listeners look like this.

```console runnable
$ ss -ltn '( sport = :5432 )'
State  Recv-Q Send-Q Local Address:Port Peer Address:Port
LISTEN 0      200        127.0.0.1:5432      0.0.0.0:*   
LISTEN 0      200            [::1]:5432         [::]:*   
```

One setting of `localhost` produced two rows, because the name resolves to a version four address and a version six address and each one is a separate socket in the kernel.

```console runnable
$ ss -lxn | grep PGSQL | sed -E 's/[0-9]{6,}/NNNNNNNN/'
u_str LISTEN 0      200    /var/run/postgresql/.s.PGSQL.5432 NNNNNNNN            * 0   
```

And one Unix listener, named by its path. The number in the fifth column is the socket's inode, which is of no use to anybody.

## Three ways to the same server

A connection over the socket has no addresses at all, and the four functions that report them all answer null.

```console runnable
$ psql -tAq -c "select coalesce(inet_server_addr()::text,'<null>'), coalesce(inet_server_port()::text,'<null>'), coalesce(inet_client_addr()::text,'<null>')"
<null>|<null>|<null>
```

That is the cheapest test of how a session arrived, and it is the one to use in a script. Naming the directory explicitly reaches the same socket.

```console runnable
$ psql -h /var/run/postgresql -tAq -c "select 'the same socket, named'"
the same socket, named
```

Over TCP the same server is a different proposition, because the authentication file has different rules for it. Without a password, the client gives up before it sends anything.

```console runnable
$ psql -w -h localhost -tAq -c "select 1"; echo "exit $?"
psql: error: connection to server at "localhost" (::1), port 5432 failed: fe_sendauth: no password supplied
exit 2
```

Two things happened there. The client resolved `localhost` to `::1` and tried that, and then libpq refused to continue because the server asked for a password and nothing had supplied one. The flag that produced that message rather than a prompt is worth remembering for scripts.

So give the role a password.

```console runnable
$ psql -q -c "alter role learner password 'labpass'"
```

And now the same two addresses answer, and the server reports which one the session arrived on.

```console runnable
$ PGPASSWORD=labpass psql -w -h localhost -tAq -c "select inet_server_addr(), inet_server_port(), inet_client_addr()"
::1|5432|::1
```

The name chose the version six address, which is the detail that catches people out when a firewall rule or a log filter was written for `127.0.0.1`.

```console runnable
$ PGPASSWORD=labpass psql -w -h 127.0.0.1 -tAq -c "select inet_server_addr(), inet_client_addr()"
127.0.0.1|127.0.0.1
```

Naming the address instead of the name is how to be sure which one you get.

The socket has its own rule, and it is not about passwords at all.

```console runnable
$ psql -U postgres -tAq -c "select 1"; echo "exit $?"
psql: error: connection to server on socket "/var/run/postgresql/.s.PGSQL.5432" failed: FATAL:  Peer authentication failed for user "postgres"
exit 2
```

That is the operating system account being checked against the database role name, and the two have to match. As the `postgres` account it works, and the session is still a socket session with no client address.

```console runnable
$ sudo -u postgres psql -tAq -c "select current_user, inet_client_addr() is null as over_a_socket"
postgres|t
```

All of that comes from six lines in one file.

```console runnable
$ sudo grep -vE '^[[:space:]]*#|^[[:space:]]*$' /etc/postgresql/18/main/pg_hba.conf
local   all             postgres                                peer
local   all             all                                     peer
host    all             all             127.0.0.1/32            scram-sha-256
host    all             all             ::1/128                 scram-sha-256
local   replication     all                                     peer
host    replication     all             127.0.0.1/32            scram-sha-256
host    replication     all             ::1/128                 scram-sha-256
```

Four of them are `local`, which means the socket, and three are `host`, which means TCP. The methods differ because the questions differ, and the module on [[client-authentication]] is where that file gets the attention it deserves. For this lesson the point is narrower. Reaching a server and being let in are two separate steps, and the error messages tell you which one you failed.
## A cluster to experiment on

Changing any of those five settings on the packaged cluster means restarting the server the rest of the course is using, so the experiments happen on a cluster of our own. The previous lesson made one of these; this time its authentication file is the point of it.

```console runnable
$ initdb -D sa -E UTF8 --locale=C 2>&1 | grep -E 'warning|hint|Success'
initdb: warning: enabling "trust" authentication for local connections
initdb: hint: You can change this by editing pg_hba.conf or using the option -A, or --auth-local and --auth-host, the next time you run initdb.
Success. You can now start the database server using:
```

The warning is the one `initdb` always prints, and here it is welcome, because a cluster whose rules are all `trust` lets us ask about reachability without authentication getting in the way.

```console runnable
$ grep -vE '^[[:space:]]*#|^[[:space:]]*$' sa/pg_hba.conf
local   all             all                                     trust
host    all             all             127.0.0.1/32            trust
host    all             all             ::1/128                 trust
local   replication     all                                     trust
host    replication     all             127.0.0.1/32            trust
host    replication     all             ::1/128                 trust
```

Six lines, three for the socket and three for TCP, and every method is `trust`. From here on, a refusal means the connection did not arrive, not that it was turned away.

Start it with no TCP listener at all. The empty string is a real value for `listen_addresses` and it means exactly what it says.

```console runnable
$ pg_ctl -D sa -l sa.log -o "-c listen_addresses='' -c unix_socket_directories=/home/learner/lab/sa-lab/s1 -p 5440" start > /dev/null 2>&1; echo "exit $?"
exit 0
```

The log is four lines, and the second one is the only listener this server has.

```console runnable
$ sed -E -e 's/^[0-9-]+ [0-9:.]+ UTC \[[0-9]+\] /<when> [NNN] /' -e 's/shut down at .*UTC$/shut down at <when>/' sa.log
<when> [NNN] LOG:  starting PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1) on aarch64-unknown-linux-gnu, compiled by gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0, 64-bit
<when> [NNN] LOG:  listening on Unix socket "/home/learner/lab/sa-lab/s1/.s.PGSQL.5440"
<when> [NNN] LOG:  database system was shut down at <when>
<when> [NNN] LOG:  database system is ready to accept connections
```

Nothing about addresses, because there are none. The kernel agrees.

```console runnable
$ ss -ltn '( sport = :5440 )'
State Recv-Q Send-Q Local Address:Port Peer Address:Port
```

That is the header with no rows under it, which is what an empty listener list looks like from outside. The socket directory has the usual pair.

```console runnable
$ ls -la s1 | awk 'NR > 1 {print $1, $3, $4, $9}'
drwxr-xr-x learner learner .
drwxr-xr-x learner learner ..
srwxrwxrwx learner learner .s.PGSQL.5440
-rw------- learner learner .s.PGSQL.5440.lock
```

And the server itself confirms both halves of the arrangement.

```console runnable
$ psql -h /home/learner/lab/sa-lab/s1 -p 5440 -d postgres -tAq -c "select current_setting('listen_addresses') = '' as no_tcp, current_setting('unix_socket_directories')"
t|/home/learner/lab/sa-lab/s1
```

A client that asks for TCP anyway gets the shortest refusal in this lesson.

```console runnable
$ psql -h 127.0.0.1 -p 5440 -d postgres -tAq -c "select 1"; echo "exit $?"
psql: error: connection to server at "127.0.0.1", port 5440 failed: Connection refused
	Is the server running on that host and accepting TCP/IP connections?
exit 2
```

`Connection refused` means a packet reached the machine and nothing was listening on that port. No log line is written, because the server never heard about it. This is the refusal that comes from the kernel, and the hint underneath it is libpq's guess at the cause rather than anything the server said.

## Three settings of one line

Now the same cluster with the default value instead.

```console runnable
$ pg_ctl -D sa -l sa.log -o "-c listen_addresses=localhost -c unix_socket_directories=/home/learner/lab/sa-lab/s1 -p 5440" restart > /dev/null 2>&1; echo "exit $?"
exit 0
```

The log says what it bound, in the order it bound them.

```console runnable
$ grep 'listening on' sa.log | tail -3 | sed -E 's/^[0-9-]+ [0-9:.]+ UTC \[[0-9]+\] /<when> [NNN] /'
<when> [NNN] LOG:  listening on IPv6 address "::1", port 5440
<when> [NNN] LOG:  listening on IPv4 address "127.0.0.1", port 5440
<when> [NNN] LOG:  listening on Unix socket "/home/learner/lab/sa-lab/s1/.s.PGSQL.5440"
```

Version six first and version four second, both from the one word `localhost`, and the Unix socket after them. The kernel shows the two rows we read on the packaged server earlier.

```console runnable
$ ss -ltn '( sport = :5440 )'
State  Recv-Q Send-Q Local Address:Port Peer Address:Port
LISTEN 0      200        127.0.0.1:5440      0.0.0.0:*   
LISTEN 0      200            [::1]:5440         [::]:*   
```

Both answer, and the server reports which address the session arrived on.

```console runnable
$ psql -h 127.0.0.1 -p 5440 -d postgres -tAq -c "select inet_server_addr(), inet_server_port()"
127.0.0.1|5440
```

```console runnable
$ psql -h ::1 -p 5440 -d postgres -tAq -c "select inet_server_addr()"
::1
```

That is the whole of `listen_addresses` in its common form. The next value is the one that deserves care.

```console runnable
$ pg_ctl -D sa -l sa.log -o "-c listen_addresses=* -c unix_socket_directories=/home/learner/lab/sa-lab/s1 -p 5440" restart > /dev/null 2>&1; echo "exit $?"
exit 0
```

An asterisk means every address on every interface, and the log names the two wildcards rather than the interfaces.

```console runnable
$ grep 'listening on IP' sa.log | tail -2 | sed -E 's/^[0-9-]+ [0-9:.]+ UTC \[[0-9]+\] /<when> [NNN] /'
<when> [NNN] LOG:  listening on IPv4 address "0.0.0.0", port 5440
<when> [NNN] LOG:  listening on IPv6 address "::", port 5440
```

```console runnable
$ ss -ltn '( sport = :5440 )'
State  Recv-Q Send-Q Local Address:Port Peer Address:Port
LISTEN 0      200          0.0.0.0:5440      0.0.0.0:*   
LISTEN 0      200             [::]:5440         [::]:*   
```

`0.0.0.0` and `[::]` are how the kernel writes a listener that is not tied to one address. This machine has one real address besides the loopback.

```console runnable
$ A=$(hostname -I | awk '{print $1}'); echo "$A"
172.19.0.3
```

And a connection to it is refused, which is the part people do not expect.

```console runnable
$ psql -h "$A" -p 5440 -d postgres -tAq -c "select 1"; echo "exit $?"
psql: error: connection to server at "172.19.0.3", port 5440 failed: FATAL:  no pg_hba.conf entry for host "172.19.0.3", user "learner", database "postgres", no encryption
exit 2
```

The server was listening, the packet arrived, and the refusal came from the authentication file, which has rules for the two loopback addresses and nothing else. `no pg_hba.conf entry for host` is the third kind of refusal in this lesson, and the only one of the four that the server logs. Opening the listener and allowing the caller are separate decisions, and this is the message that proves it.

The authentication file is read on a reload, not a restart, so a rule for this address costs one signal.

```console runnable
$ echo "host all all $A/32 trust" >> sa/pg_hba.conf
```

```console runnable
$ pg_ctl -D sa reload
server signaled
```

```console runnable
$ psql -h "$A" -p 5440 -d postgres -tAq -c "select inet_server_addr(), inet_client_addr()"
172.19.0.3|172.19.0.3
```

Both functions now report the node's own address, which is what a connection from another machine would look like. For the opposite shape, a single address gives a single listener.

```console runnable
$ pg_ctl -D sa -l sa.log -o "-c listen_addresses=127.0.0.1 -c unix_socket_directories=/home/learner/lab/sa-lab/s1 -p 5440" restart > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ ss -ltn '( sport = :5440 )'
State  Recv-Q Send-Q Local Address:Port Peer Address:Port
LISTEN 0      200        127.0.0.1:5440      0.0.0.0:*   
```

One row, and the other loopback address is now in the same position as the whole internet.

```console runnable
$ psql -h ::1 -p 5440 -d postgres -tAq -c "select 1"; echo "exit $?"
psql: error: connection to server at "::1", port 5440 failed: Connection refused
	Is the server running on that host and accepting TCP/IP connections?
exit 2
```

Same message as before, from the kernel again, for a server that is running happily three lines above.

## Two refusals and one surprise

A name in `listen_addresses` that does not resolve is not a warning. It is the end of the startup.

```console runnable
$ pg_ctl -D sa -l bad.log -o "-c listen_addresses=nosuchhost.invalid -c unix_socket_directories=/home/learner/lab/sa-lab/s1 -p 5440" restart > /dev/null 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ sed -E 's/^[0-9-]+ [0-9:.]+ UTC \[[0-9]+\] /<when> [NNN] /' bad.log
<when> [NNN] LOG:  starting PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1) on aarch64-unknown-linux-gnu, compiled by gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0, 64-bit
<when> [NNN] LOG:  could not translate host name "nosuchhost.invalid", service "5440" to address: Name or service not known
<when> [NNN] WARNING:  could not create listen socket for "nosuchhost.invalid"
<when> [NNN] FATAL:  could not create any TCP/IP sockets
<when> [NNN] LOG:  database system is shut down
```

Five lines that are worth reading in order. The name could not be translated, so no listener could be created for it, and since it was the only entry there were no TCP listeners at all, which is fatal. The word `WARNING` in the middle is there because one failed address out of several is survivable; the `FATAL` underneath is there because none of them worked. This is the same pair of messages the previous lesson produced from a port that was already taken, which is worth knowing because the cause is completely different and the last two lines are identical.

The surprise is the port number. A port below 1024 is reserved for root on a traditional Unix machine, so a server running as an ordinary user should not be able to bind one.

```console runnable
$ pg_ctl -D sa -l low.log -o "-c listen_addresses=127.0.0.1 -c unix_socket_directories=/home/learner/lab/sa-lab/s1 -p 443" start > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep 'listening on' low.log | sed -E 's/^[0-9-]+ [0-9:.]+ UTC \[[0-9]+\] /<when> [NNN] /'
<when> [NNN] LOG:  listening on IPv4 address "127.0.0.1", port 443
<when> [NNN] LOG:  listening on Unix socket "/home/learner/lab/sa-lab/s1/.s.PGSQL.443"
```

It bound port 443 as the learner, because this container has the knob that governs it set to zero.

```console runnable
$ cat /proc/sys/net/ipv4/ip_unprivileged_port_start
0
```

That file is the lowest port an unprivileged process may bind. A traditional machine says 1024 and the bind fails with a permission error; here it says zero, so nothing is reserved. It is worth reading before concluding that a low port proves anything about who started a server.

```console runnable
$ pg_ctl -D sa stop > /dev/null; echo "exit $?"
exit 0
```
## Naming the server

With the listener settled, the other half of the question is how a client says which one it wants. Put the cluster back on the loopback addresses and both of its listeners are available again.

```console runnable
$ pg_ctl -D sa -l sa.log -o "-c listen_addresses=localhost -c unix_socket_directories=/home/learner/lab/sa-lab/s1 -p 5440" start > /dev/null 2>&1; echo "exit $?"
exit 0
```

Everything from here is one connection string at a time, and the server answers with the address it saw. A name is resolved by the client.

```console runnable
$ psql "host=localhost port=5440 dbname=postgres" -tAq -c "select inet_server_addr()"
::1
```

`::1`, because that is what the resolver returned first. An address alongside the name changes which one is used without changing the name.

```console runnable
$ psql "host=localhost hostaddr=127.0.0.1 port=5440 dbname=postgres" -tAq -c "select inet_server_addr()"
127.0.0.1
```

`hostaddr` is the parameter that says where to connect. `host` is the parameter that says what to call the place, and it is what authentication and certificate checks use. Given both, libpq connects to the address and skips the lookup entirely.

```console runnable
$ psql "hostaddr=127.0.0.1 port=5440 dbname=postgres" -tAq -c "select inet_server_addr()"
127.0.0.1
```

An address on its own is enough.

```console runnable
$ psql "host=nosuchhost.invalid hostaddr=127.0.0.1 port=5440 dbname=postgres" -tAq -c "select 'no name resolution needed'"
no name resolution needed
```

And this is the use for the pair that matters in production. The name is nonsense, there is no DNS at all, and the connection still works because nothing had to be resolved. A server behind a load balancer, or a client in a container with no resolver, is reached this way.

```console runnable
$ psql "host=nosuchhost.invalid port=5440 dbname=postgres" -tAq -c "select 1"; echo "exit $?"
psql: error: could not translate host name "nosuchhost.invalid" to address: Name or service not known
exit 2
```

Without the address, the same name is the fourth refusal in this lesson, and it comes from the resolver inside the client before any packet is sent. The message says `could not translate host name` and no port is mentioned, which is how to tell it apart from a refused connection.

The same parameters have a URI spelling, which is what most drivers and most environment variables carry.

```console runnable
$ psql "postgresql://127.0.0.1:5440/postgres" -tAq -c "select 'a URI over TCP'"
a URI over TCP
```

```console runnable
$ psql "postgresql:///postgres?host=/home/learner/lab/sa-lab/s1&port=5440" -tAq -c "select 'a URI over a socket'"
a URI over a socket
```

A URI with no host before the slash is a socket connection, and the directory goes in a query parameter. It can also go in the host position, percent-encoded, which is uglier and sometimes necessary.

```console runnable
$ psql "postgresql://%2Fhome%2Flearner%2Flab%2Fsa-lab%2Fs1:5440/postgres" -tAq -c "select 'the same socket, encoded'"
the same socket, encoded
```

Every one of these parameters has an environment variable, and a client with none of its own picks them up.

```console runnable
$ PGHOST=/home/learner/lab/sa-lab/s1 PGPORT=5440 psql -d postgres -tAq -c "select 'from the environment'"
from the environment
```

```console runnable
$ PGHOST=localhost PGHOSTADDR=127.0.0.1 PGPORT=5440 psql -d postgres -tAq -c "select inet_server_addr()"
127.0.0.1
```

That pair is the environment spelling of the name and address together. The module on [[psql-in-depth]] has the rest of the variables, and the module on [[from-application-code]] is where the same strings turn up in a driver.

The last form is a list. More than one host in a string is tried in order until one answers.

```console runnable
$ psql "host=/tmp/nope,/home/learner/lab/sa-lab/s1 port=5440 dbname=postgres" -tAq -c "select 'the second host answered'"
the second host answered
```

A directory that does not exist is skipped and the second one answers. Ports can be a list too, one per host.

```console runnable
$ psql "host=127.0.0.1,127.0.0.1 port=5439,5440 dbname=postgres" -tAq -c "select 'the second port answered'"
the second port answered
```

That is the client-side failover libpq has had for years, and it is why a connection string with two hosts in it is not a typo.

## Sockets in more than one place

`unix_socket_directories` is a list, and a server can put a socket in several places at once.

```console runnable
$ pg_ctl -D sa -l sa.log -o "-c listen_addresses=localhost -c unix_socket_directories=/home/learner/lab/sa-lab/s1,/tmp/sa-s -p 5440" restart > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep 'Unix socket' sa.log | tail -2 | sed -E 's/^[0-9-]+ [0-9:.]+ UTC \[[0-9]+\] /<when> [NNN] /'
<when> [NNN] LOG:  listening on Unix socket "/home/learner/lab/sa-lab/s1/.s.PGSQL.5440"
<when> [NNN] LOG:  listening on Unix socket "/tmp/sa-s/.s.PGSQL.5440"
```

Two sockets, same port, same server. Both exist on disk.

```console runnable
$ ls -la s1/.s.PGSQL.5440 /tmp/sa-s/.s.PGSQL.5440 | awk '{print $1, $3, $4, $9}'
srwxrwxrwx learner learner /tmp/sa-s/.s.PGSQL.5440
srwxrwxrwx learner learner s1/.s.PGSQL.5440
```

```console runnable
$ psql -h /home/learner/lab/sa-lab/s1 -p 5440 -d postgres -tAq -c "select current_setting('unix_socket_directories')"
/home/learner/lab/sa-lab/s1,/tmp/sa-s
```

And both work, with no difference at all from a client's point of view.

```console runnable
$ psql -h /tmp/sa-s -p 5440 -d postgres -tAq -c "select 'the second socket'"
the second socket
```

The reason to do this is that the path is part of a client's configuration. Software that was told to look in `/tmp` and software that was told to look in `/var/run/postgresql` can both be right, and a second socket costs nothing.

## Who may open the socket

A socket is a file, so the ordinary rules apply, and there are two of them to get past. The directories above it have to be reachable.

```console runnable
$ ls -ld /home/learner
drwxr-x--- 1 learner learner 4096 Oct 28 16:39 /home/learner
```

That home directory is `drwxr-x---`, which means nobody but the learner and the learner's group may even look inside it. So the socket in the lab directory is out of reach for another account.

```console runnable
$ sudo -u postgres psql -h /home/learner/lab/sa-lab/s1 -p 5440 -d postgres -tAq -c "select 1"; echo "exit $?"
psql: error: connection to server on socket "/home/learner/lab/sa-lab/s1/.s.PGSQL.5440" failed: Permission denied
	Is the server running locally and accepting connections on that socket?
exit 2
```

`Permission denied`, from the operating system, before any database was involved. The socket under `/tmp` is a different story, because `/tmp` is reachable by everybody.

```console runnable
$ sudo -u postgres psql -h /tmp/sa-s -p 5440 -d postgres -tAq -c "select 1"; echo "exit $?"
psql: error: connection to server on socket "/tmp/sa-s/.s.PGSQL.5440" failed: FATAL:  role "postgres" does not exist
exit 2
```

That looks like a failure and is actually the opposite. The connection arrived, the server read it, and the complaint is about a database role, which only the server could know. Getting as far as a role name is proof that the socket was opened.

The setting that controls the socket's own mode takes an octal number.

```console runnable
$ pg_ctl -D sa -l sa.log -o "-c listen_addresses=localhost -c unix_socket_directories=/tmp/sa-s -c unix_socket_permissions=0700 -p 5440" restart > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ ls -la /tmp/sa-s | awk 'NR > 1 {print $1, $3, $4, $9}'
drwxr-xr-x learner learner .
drwxrwxrwt root root ..
srwx------ learner learner .s.PGSQL.5440
-rw------- learner learner .s.PGSQL.5440.lock
```

```console runnable
$ psql -h /tmp/sa-s -p 5440 -d postgres -tAq -c "select current_setting('unix_socket_permissions')"
0700
```

`0700` on a socket means only the user running the server may connect through it, and the proof is the same message as before from a different cause.

```console runnable
$ sudo -u postgres psql -h /tmp/sa-s -p 5440 -d postgres -tAq -c "select 1"; echo "exit $?"
psql: error: connection to server on socket "/tmp/sa-s/.s.PGSQL.5440" failed: Permission denied
	Is the server running locally and accepting connections on that socket?
exit 2
```

Two layers, one message. The first time, the directory was unreachable; this time, the directory is fine and the socket itself is not. Both say `Permission denied`, which is why the fix starts with reading the modes rather than guessing.

Between the two extremes there is a group.

```console runnable
$ pg_ctl -D sa -l sa.log -o "-c listen_addresses=localhost -c unix_socket_directories=/tmp/sa-s -c unix_socket_group=sudo -c unix_socket_permissions=0770 -p 5440" restart > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ ls -la /tmp/sa-s | awk 'NR > 1 {print $1, $3, $4, $9}'
drwxr-xr-x learner learner .
drwxrwxrwt root root ..
srwxrwx--- learner sudo .s.PGSQL.5440
-rw------- learner learner .s.PGSQL.5440.lock
```

The socket is now owned by the server's user and the named group, at mode `0770`, so membership of that group is the permission to connect.

```console runnable
$ id -nG learner; id -nG postgres
learner sudo docker
postgres ssl-cert
```

The learner is in that group and the `postgres` account is not, which decides the next two results.

```console runnable
$ psql -h /tmp/sa-s -p 5440 -d postgres -tAq -c "select 'a member of that group'"
a member of that group
```

```console runnable
$ sudo -u postgres psql -h /tmp/sa-s -p 5440 -d postgres -tAq -c "select 1"; echo "exit $?"
psql: error: connection to server on socket "/tmp/sa-s/.s.PGSQL.5440" failed: Permission denied
	Is the server running locally and accepting connections on that socket?
exit 2
```

That is the mechanism for giving a handful of accounts socket access on a shared machine without opening TCP at all. A group that does not exist, on the other hand, stops the server.

```console runnable
$ pg_ctl -D sa -l grp.log -o "-c listen_addresses=localhost -c unix_socket_directories=/tmp/sa-s -c unix_socket_group=nosuchgroup -p 5440" restart > /dev/null 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ sed -E 's/^[0-9-]+ [0-9:.]+ UTC \[[0-9]+\] /<when> [NNN] /' grp.log
<when> [NNN] LOG:  starting PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1) on aarch64-unknown-linux-gnu, compiled by gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0, 64-bit
<when> [NNN] LOG:  listening on IPv6 address "::1", port 5440
<when> [NNN] LOG:  listening on IPv4 address "127.0.0.1", port 5440
<when> [NNN] LOG:  group "nosuchgroup" does not exist
<when> [NNN] WARNING:  could not create Unix-domain socket in directory "/tmp/sa-s"
<when> [NNN] FATAL:  could not create any Unix-domain sockets
<when> [NNN] LOG:  database system is shut down
```

Seven lines, and the third from the end names the cause. The two TCP listeners above it were created successfully; it is the socket that could not be, and with no socket the server exits with a message that is the exact counterpart of the TCP one from the last section. A server with no listener of either kind has nothing to offer, so both are fatal.

## The lock file, and the socket that went missing

Back to a plain socket, and to the file beside it.

```console runnable
$ pg_ctl -D sa -l sa.log -o "-c listen_addresses=localhost -c unix_socket_directories=/tmp/sa-s -p 5440" start > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ cat /tmp/sa-s/.s.PGSQL.5440.lock | sed -E '1s/^[0-9]+$/NNN/; 3s/^[0-9]+$/EPOCH/'
NNN
/home/learner/lab/sa-lab/sa
EPOCH
5440
/tmp/sa-s
```

The same five lines as the packaged cluster's lock file, naming this cluster's own data directory and port. Now the experiment nobody wants to run by accident.

```console runnable
$ rm /tmp/sa-s/.s.PGSQL.5440
```

```console runnable
$ psql -h /tmp/sa-s -p 5440 -d postgres -tAq -c "select 1"; echo "exit $?"
psql: error: connection to server on socket "/tmp/sa-s/.s.PGSQL.5440" failed: No such file or directory
	Is the server running locally and accepting connections on that socket?
exit 2
```

The socket file is gone, so clients looking for it get the message a missing file deserves, and this is the fifth distinct refusal in a lesson about five settings. The server, meanwhile, is fine.

```console runnable
$ psql -h 127.0.0.1 -p 5440 -d postgres -tAq -c "select 'TCP is unaffected'"
TCP is unaffected
```

It is still running, still serving TCP, and it will not notice the missing socket until it restarts, because the socket was created once at startup. The directory is down to the lock file.

```console runnable
$ ls -la /tmp/sa-s | awk 'NR > 1 {print $1, $3, $4, $9}'
drwxr-xr-x learner learner .
drwxrwxrwt root root ..
-rw------- learner learner .s.PGSQL.5440.lock
```

Which also means a cleanup script that empties a socket directory takes the database down for every local client and leaves the logs completely silent. A restart is the way back.

```console runnable
$ pg_ctl -D sa -l sa.log -o "-c listen_addresses=localhost -c unix_socket_directories=/tmp/sa-s -p 5440" restart > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ ls -la /tmp/sa-s | awk 'NR > 1 {print $1, $3, $4, $9}'
drwxr-xr-x learner learner .
drwxrwxrwt root root ..
srwxrwxrwx learner learner .s.PGSQL.5440
-rw------- learner learner .s.PGSQL.5440.lock
```

```console runnable
$ pg_ctl -D sa stop > /dev/null; echo "exit $?"
exit 0
```
## Changing it on a packaged cluster

Everything so far was passed on a command line, which is the right way to experiment and the wrong way to run a server. On a packaged cluster the value goes in the configuration file, and there is a tool for that.

```console runnable
$ sudo pg_createcluster --start -p 5441 18 net > /dev/null; echo "exit $?"
exit 0
```

```console runnable
$ sudo pg_conftool 18 net show listen_addresses; echo "exit $?"
exit 1
```

Nothing, and an exit code of one, because `listen_addresses` is not in the file. The server is using the built-in default, which the catalogue reports alongside the current value.

```console runnable
$ sudo -u postgres psql --cluster 18/net -tAq -c "select setting, boot_val, context from pg_settings where name = 'listen_addresses'"
localhost|localhost|postmaster
```

Now the trap. The obvious value to write is an address.

```console runnable
$ sudo pg_conftool 18 net set listen_addresses 0.0.0.0
```

```console runnable
$ grep -n listen_addresses /etc/postgresql/18/net/postgresql.conf
60:listen_addresses = 0.0.0.0		# what IP address(es) to listen on;
```

Written without quotes, and that is a syntax error. The tool decides whether to quote by looking at the value, a string of digits and dots looks like a number to it, and the parser then stops at the second dot. The server finds out on the next reload.

```console runnable
$ sudo pg_ctlcluster 18 net reload; echo "exit $?"
exit 0
```

```console runnable
$ sudo tail -2 /var/log/postgresql/postgresql-18-net.log | sed -E 's/^[0-9-]+ [0-9:.]+ (UTC|GMT) \[[0-9]+\] /<when> [NNN] /'
<when> [NNN] LOG:  syntax error in file "/etc/postgresql/18/net/postgresql.conf" line 60, near token ".0"
<when> [NNN] LOG:  configuration file "/etc/postgresql/18/net/postgresql.conf" contains errors; no changes were applied
```

Exit code zero, because a reload is a signal and a signal cannot fail, and two log lines that say the file could not be parsed and that nothing at all was applied. A parse error is all or nothing for the whole file, which is the opposite of the per-setting behaviour the module on [[configuration]] describes for a file that parses but asks for the impossible.

The value that does work is the wildcard, because it does not look like a number.

```console runnable
$ sudo pg_conftool 18 net set listen_addresses '*'
```

```console runnable
$ grep -n listen_addresses /etc/postgresql/18/net/postgresql.conf
60:listen_addresses = '*'		# what IP address(es) to listen on;
```

```console runnable
$ sudo pg_ctlcluster 18 net reload; echo "exit $?"
exit 0
```

```console runnable
$ sudo -u postgres psql --cluster 18/net -tAq -c "select setting, pending_restart from pg_settings where name = 'listen_addresses'"
localhost|t
```

The file is fine now and the reload was accepted, and the running server still says `localhost`. The second column is the catalogue telling you why.

```console runnable
$ sudo tail -2 /var/log/postgresql/postgresql-18-net.log | sed -E 's/^[0-9-]+ [0-9:.]+ (UTC|GMT) \[[0-9]+\] /<when> [NNN] /'
<when> [NNN] LOG:  parameter "listen_addresses" cannot be changed without restarting the server
<when> [NNN] LOG:  configuration file "/etc/postgresql/18/net/postgresql.conf" contains errors; unaffected changes were applied
```

`cannot be changed without restarting the server` is the log line for a setting whose context is `postmaster`, and `pending_restart` in the catalogue is the same fact as a column you can query. Note the second line, which says the file contains errors and that the changes not affected by them were applied, which is how this server describes a file where one setting could not be taken.

A restart takes it.

```console runnable
$ sudo pg_ctlcluster 18 net restart; echo "exit $?"
exit 0
```

```console runnable
$ sudo -u postgres psql --cluster 18/net -tAq -c "select setting, pending_restart from pg_settings where name = 'listen_addresses'"
*|f
```

```console runnable
$ ss -ltn '( sport = :5441 )'
State  Recv-Q Send-Q Local Address:Port Peer Address:Port
LISTEN 0      200          0.0.0.0:5441      0.0.0.0:*   
LISTEN 0      200             [::]:5441         [::]:*   
```

Two wildcard listeners, from a value that needed a restart to arrive, on a cluster that is about to be thrown away.

```console runnable
$ sudo pg_dropcluster --stop 18 net; echo "exit $?"
exit 0
```

That is the whole shape of the job on a real machine. Write the value with quotes, reload to check the file parses, read `pending_restart` to find out whether you are done, and schedule a restart if you are not.

## The same questions in MySQL

MySQL answers all of this with variables rather than a file you grep, and the first four are the ones that matter.

```console runnable
$ mysql -e "select @@bind_address, @@port, @@socket, @@skip_networking" -t
+----------------+--------+-----------------------------+-------------------+
| @@bind_address | @@port | @@socket                    | @@skip_networking |
+----------------+--------+-----------------------------+-------------------+
| 127.0.0.1      |   3306 | /var/run/mysqld/mysqld.sock |                 0 |
+----------------+--------+-----------------------------+-------------------+
```

One address rather than a list in the Postgres sense, the same default port, a socket under a directory of its own, and a flag that turns TCP off entirely, which is the counterpart of an empty `listen_addresses`. The second protocol has its own pair of everything.

```console runnable
$ mysql -e "select @@mysqlx_bind_address, @@mysqlx_port, @@mysqlx_socket" -t
+-----------------------+---------------+-----------------------------+
| @@mysqlx_bind_address | @@mysqlx_port | @@mysqlx_socket             |
+-----------------------+---------------+-----------------------------+
| 127.0.0.1             |         33060 | /var/run/mysqld/mysqlx.sock |
+-----------------------+---------------+-----------------------------+
```

And there is a third listener that exists for administrators, which is off here because its address is unset.

```console runnable
$ mysql -e "select @@admin_address is null as unset, @@admin_port" -t
+-------+--------------+
| unset | @@admin_port |
+-------+--------------+
|     1 |        33062 |
+-------+--------------+
```

Two of those values came from the distribution's configuration file.

```console runnable
$ grep -nE '^(bind-address|mysqlx-bind-address)' /etc/mysql/mysql.conf.d/mysqld.cnf
31:bind-address		= 127.0.0.1
32:mysqlx-bind-address	= 127.0.0.1
```

Which the kernel confirms, with both ports on the loopback address only.

```console runnable
$ ss -ltn '( sport = :3306 or sport = :33060 )'
State  Recv-Q Send-Q Local Address:Port  Peer Address:Port
LISTEN 0      70         127.0.0.1:33060      0.0.0.0:*   
LISTEN 0      151        127.0.0.1:3306       0.0.0.0:*   
```

The socket directory holds two sockets and two lock files, one pair per protocol, beside the pid file.

```console runnable
$ ls -l /var/run/mysqld/ | awk 'NR > 1 {print $1, $3, $4, $9}'
-rw-r----- mysql mysql mysqld.pid
srwxrwxrwx mysql mysql mysqld.sock
-rw------- mysql mysql mysqld.sock.lock
srwxrwxrwx mysql mysql mysqlx.sock
-rw------- mysql mysql mysqlx.sock.lock
```

Now the part that costs people hours. This client is connected over the socket, and the server describes the account it matched.

```console runnable
$ mysql -e "select current_user(), user()" -t
+-------------------+-------------------+
| current_user()    | user()            |
+-------------------+-------------------+
| learner@localhost | learner@localhost |
+-------------------+-------------------+
```

The word `localhost` in that answer is not the client's `localhost`. It is the host part of a grant, and in MySQL it means a local connection of any kind.

```console runnable
$ mysql -e "select user, host, plugin from mysql.user order by user" -t
+------------------+-----------+-----------------------+
| user             | host      | plugin                |
+------------------+-----------+-----------------------+
| debian-sys-maint | localhost | auth_socket           |
| learner          | localhost | auth_socket           |
| mysql.infoschema | localhost | caching_sha2_password |
| mysql.session    | localhost | caching_sha2_password |
| mysql.sys        | localhost | caching_sha2_password |
| root             | localhost | auth_socket           |
+------------------+-----------+-----------------------+
```

Six accounts, every one of them defined for `localhost`, and four of them using the plugin that reads the credentials of a Unix socket. So a TCP connection has nowhere to go.

```console runnable
$ mysql -h 127.0.0.1 -e "select 1"; echo "exit $?"
ERROR 1698 (28000): Access denied for user 'learner'@'localhost'
exit 1
```

The server resolved `127.0.0.1` back to a name, matched the same account, and then the plugin failed because there is no socket peer to read. Error 1698 is that specific situation, and nothing about the message says socket.

The trap in the other direction is the client's.

```console runnable
$ mysql -h localhost -P 9999 -e "select 'the port was ignored'" -t; echo "exit $?"
+----------------------+
| the port was ignored |
+----------------------+
| the port was ignored |
+----------------------+
exit 0
```

A port that nothing is listening on, and the query ran anyway, because to the MySQL client `localhost` means the socket and the port is then meaningless. The same command with the address spelled out behaves as you would expect.

```console runnable
$ mysql -h 127.0.0.1 -P 9999 -e "select 1"; echo "exit $?"
ERROR 2003 (HY000): Can't connect to MySQL server on '127.0.0.1:9999' (111)
exit 1
```

```console runnable
$ mysql --protocol=TCP -h localhost -P 9999 -e "select 1"; echo "exit $?"
ERROR 2003 (HY000): Can't connect to MySQL server on 'localhost:9999' (111)
exit 1
```

Asking for TCP by name makes the name behave like an address, and the error then names the port. The flag works in the other direction too.

```console runnable
$ mysql --protocol=SOCKET -e "select 'the socket, asked for by name'" -t; echo "exit $?"
+-------------------------------+
| the socket, asked for by name |
+-------------------------------+
| the socket, asked for by name |
+-------------------------------+
exit 0
```

```console runnable
$ mysql --protocol=SOCKET -h 127.0.0.1 -e "select 1"; echo "exit $?"
ERROR 2047 (HY000): Wrong or unknown protocol
exit 1
```

Asking for the socket and naming an address is refused outright rather than silently resolved one way or the other, which is more honest than the default. The rule worth carrying away is that in MySQL the protocol is chosen by the host name you typed unless you say otherwise, and in Postgres it is chosen by whether the host looks like a path.

## And in SQLite

There is nothing to listen on and nothing to configure, so the questions become file questions.

```console runnable
$ mkdir -p sq
```

```console runnable
$ sqlite3 sq/n.db "create table t(i int); insert into t values (1)"
```

```console runnable
$ ls -la sq | awk 'NR > 1 {print $1, $3, $4, $9}'
drwxr-xr-x learner learner .
drwxr-xr-x learner learner ..
-rw-r--r-- learner learner n.db
```

One file, no socket, no port, no directory of runtime state. What stands in for the listener settings is the mode on that file.

```console runnable
$ chmod 400 sq/n.db
```

```console runnable
$ sqlite3 sq/n.db "insert into t values (2)"; echo "exit $?"
Error: stepping, attempt to write a readonly database (8)
exit 8
```

The write failed with a message about a read-only database and an exit code of eight, which is the library's code for exactly this. Reading is unaffected.

```console runnable
$ sqlite3 sq/n.db "select count(*) from t"
1
```

So the file's own permissions are the whole of the access control, and there is no equivalent of a server deciding to refuse. Read-only can also be asked for deliberately, in two spellings.

```console runnable
$ chmod 600 sq/n.db
```

```console runnable
$ sqlite3 "file:sq/n.db?mode=ro" "insert into t values (3)"; echo "exit $?"
Error: stepping, attempt to write a readonly database (8)
exit 8
```

```console runnable
$ sqlite3 -readonly sq/n.db "insert into t values (4)"; echo "exit $?"
Error: stepping, attempt to write a readonly database (8)
exit 8
```

A URI parameter and a command-line flag, with the same error from both, which is the way to open a database you must not change by accident.

The subtler one is the directory.

```console runnable
$ mkdir -p sq/dir; sqlite3 sq/dir/x.db "create table t(i int)"; chmod 500 sq/dir; ls -ld sq/dir
dr-x------ 2 learner learner 4096 Oct 28 16:53 sq/dir
```

```console runnable
$ sqlite3 sq/dir/x.db "insert into t values (1)"; echo "exit $?"
Error: stepping, attempt to write a readonly database (8)
exit 8
```

The file is writable and the write still fails, because a transaction needs a journal file beside the database and the directory will not take one.

```console runnable
$ sqlite3 sq/dir/x.db "select count(*) from t"; echo "exit $?"
0
exit 0
```

```console runnable
$ ls -la sq/dir | awk 'NR > 1 {print $1, $9}'
dr-x------ .
drwxr-xr-x ..
-rw-r--r-- x.db
```

Reading works, no journal was created, and the error message says nothing about a directory, which makes this a good candidate for the most misleading five words in SQLite. The last reading is the one that sums the engine up.

```console runnable
$ chmod 700 sq/dir
```

```console runnable
$ pgrep -c sqlite3; echo "exit $?"
0
exit 1
```

No process, so nothing to bind, nothing to refuse a connection, and nothing to restart. Every refusal in this section came from the filesystem, and the only reason the exit code was worth printing is that there is no log to look in.
## What to remember

Five settings decide where a server can be reached, `listen_addresses`, `port`, `unix_socket_directories`, `unix_socket_group` and `unix_socket_permissions`, and every one of them has a context of postmaster, so every one of them needs a restart.

The default for `listen_addresses` is the one word localhost, which is why a new server answers the two loopback addresses and nothing else, and the empty string means no TCP listener at all.

One name in that setting can be several listeners, because localhost resolves to a version four and a version six address and each is a socket of its own.

An asterisk means every address, and the kernel shows that as `0.0.0.0` and `[::]` rather than as a list of interfaces.

Opening a listener and allowing a caller are separate decisions, so a server that is listening on every address still refuses an address the authentication file has no rule for, and that refusal is the only one of the five in this lesson that the server logs.

The authentication file is read on a reload, so a rule costs one signal, while any of the five listener settings costs a restart.

`Connection refused` comes from the kernel and means nothing was listening on that port, `could not translate host name` comes from the resolver inside the client before any packet is sent, and neither one leaves a trace in the server log.

A socket is a file, so there are two layers of permission to get past, the directories above it and its own mode, and both produce the same `Permission denied` from the client.

`unix_socket_permissions` is an octal number and `unix_socket_group` names the group, so a mode of 0770 with a group makes membership of that group the permission to connect locally.

A group that does not exist is fatal, with a log line naming the group, a warning that the socket could not be created, and a fatal error that is the exact counterpart of the one for TCP.

A server creates its sockets once at startup, so deleting a socket file breaks every local client, leaves TCP working and writes nothing to the log.

Beside each socket is a lock file of five lines, the pid, the data directory, the start time, the port and the socket directory, which is how one server finds out who owns a socket it wanted.

`unix_socket_directories` is a list, and a second socket costs nothing, which is the answer when two pieces of software disagree about where the socket should be.

In a connection string `host` is what the place is called and `hostaddr` is where to connect, so giving both skips name resolution entirely and still authenticates against the name.

A URI with nothing before the slash is a socket connection, with the directory as a query parameter or percent-encoded in the host position.

Several hosts, and several ports, can go in one connection string, and libpq tries them in order until one answers.

The configuration tool will not quote a value that looks like a number, so writing a dotted address with it produces a file that does not parse, and a file that does not parse means a reload applies nothing at all.

A reload that finds a setting it cannot change logs that the parameter needs a restart and sets `pending_restart` in the catalogue, which is the column to check before believing a change took effect.

MySQL puts all of this in variables, with one address rather than a list, a separate port and socket for its second protocol, a third listener for administrators that is off unless you give it an address, and `skip_networking` where Postgres has an empty string.

To the MySQL client the word localhost means the socket, so a port given beside it is ignored, and the flag that names the protocol is the only way to be sure.

In a MySQL grant the word localhost means a local connection of any kind, so a TCP connection from the loopback address matches the same account and then fails if its plugin needs a socket peer.

SQLite has no listener, no socket and no process, so the mode on the file is the whole of the access control and the mode on the directory decides whether a write can create its journal.

A read-only directory and a read-only file produce the same five words about a read-only database, and the exit code of eight is the only thing that distinguishes any of it, since there is no log to read.

```quiz
id: sa-q1
question: A server has listen_addresses set to the single word localhost, and the kernel shows two listening rows for its port. Why two?
options:
  - text: The name resolves to a version four and a version six loopback address, and each address is a separate listening socket.
    correct: true
  - text: One row is the TCP listener and the other is the Unix socket.
    why: The listing was of TCP sockets only. The Unix socket appears in a different listing, keyed by path rather than by port.
  - text: The server listens twice so that one socket can be used for replication.
    why: Replication connections arrive on the same listener as everything else. There is no second port for them.
  - text: One of the two is the postmaster and the other is a backend that has inherited it.
    why: Backends inherit the accepted connection, not the listening socket, and a listening socket is listed once per address regardless of how many processes hold it.
explain: Each address a server binds is its own socket in the kernel, so a setting of one name can produce two rows, and a setting of an asterisk produces two wildcard rows instead.
```

```quiz
id: sa-q2
question: listen_addresses is changed in the configuration file and the server is reloaded. The file parses, the reload exits zero, and the running server still reports the old value. What happened?
options:
  - text: The setting has a context of postmaster, so the reload logged that it cannot be changed without a restart and set pending_restart in the catalogue.
    correct: true
  - text: The reload failed silently because a signal cannot report an error.
    why: A signal cannot fail, which is why the exit code is zero, but the server did act and did log what it did. The old value is not a silent failure.
  - text: The file was written with the wrong quoting and the server ignored it.
    why: That is a different failure, and it looks different. An unparsable file means nothing at all is applied and the log says the file contains errors.
  - text: The change needs a second reload to take effect.
    why: No number of reloads will take it. The value is read once when the postmaster starts.
explain: All five listener settings are read at startup only, so the pair to check after a reload is the log line about restarting and the pending_restart column, and the fix is a scheduled restart rather than another signal.
```

```quiz
id: sa-q3
question: A server is listening on every address, and a connection from another machine is refused with a message about pg_hba.conf. What does that prove?
options:
  - text: The listener was open and the packet arrived, and the refusal came from the authentication file, which is a separate decision.
    correct: true
  - text: listen_addresses was not really applied, since a working listener would have accepted the connection.
    why: The listener accepted the connection, which is how the server got far enough to look the caller up and log a complaint about it.
  - text: The client could not resolve the server's name.
    why: Name resolution happens in the client and produces a different message, with no server involvement and nothing in the log.
  - text: The port was wrong, so nothing was listening on it.
    why: That produces Connection refused from the kernel, with no log line at all, because the server never sees the attempt.
explain: Reachability and permission are two layers, and this message is the only refusal in the lesson that the server itself logs, which makes it the one to look for in the log when a listener is known to be open.
```

```quiz
id: sa-q4
question: A connection string gives host as a name that does not resolve and hostaddr as a working address. What happens?
options:
  - text: It connects, because hostaddr says where to go and no name resolution is attempted at all.
    correct: true
  - text: It fails, because the name has to resolve before the address is used.
    why: The name is not resolved when an address is supplied. That is the whole point of the pair.
  - text: It connects, and the name is thrown away.
    why: The name is kept and used for authentication and certificate checks, which is why a name plus an address is not the same as an address alone.
  - text: It fails, because giving both is an error.
    why: Giving both is supported and useful, for a client with no resolver or a server reached through a load balancer.
explain: host is what the place is called and hostaddr is where to connect, so the pair lets you skip DNS without losing the name that authentication depends on.
```

```quiz
id: sa-q5
question: Which connection string reaches a server through a Unix socket in /var/run/postgresql?
options:
  - text: A URI with nothing between the slashes and the directory as a host query parameter.
    correct: true
  - text: A URI whose host part is localhost.
    why: That is a TCP connection to the loopback addresses. A name in the host position is resolved, never treated as a path.
  - text: A URI with the port but no host, which defaults to the socket.
    why: Leaving the host out of a URI does default to the socket, but it defaults to the compiled-in directory, which is not necessarily this one.
  - text: Any URI, since libpq tries the socket first and falls back to TCP.
    why: There is no fallback between the two. The host decides, and a host that starts with a slash is a directory.
explain: A host that looks like a path is a socket directory, in a URI query parameter or percent-encoded in the host position, and a host that looks like a name or an address is TCP.
```

```quiz
id: sa-q6
question: Another account on the machine gets Permission denied when connecting to a socket. Which two things have to be checked?
options:
  - text: The modes on the directories leading to the socket, and the mode on the socket file itself.
    correct: true
  - text: The authentication file and the role's password.
    why: Neither has been consulted. The message came from the operating system before the server saw anything.
  - text: unix_socket_permissions alone, since the directory does not matter.
    why: An unreadable directory stops the caller before the socket's own mode is reached, and produces exactly the same message.
  - text: The server's own user, since only the account that started it may connect.
    why: That is true only when the socket is at mode 0700. The default is 0777, where anybody who can reach the file may connect.
explain: A socket is a file, so both layers apply and both report the same four syllables, which is why the first move is to read the modes from the directory down rather than to change a setting.
```

```quiz
id: sa-q7
question: A cleanup script deletes everything in the socket directory of a running server. What do you see?
options:
  - text: Local clients fail with a message about a missing file, TCP clients carry on, and the server log says nothing.
    correct: true
  - text: The server notices and recreates the socket.
    why: Sockets are created once at startup. Nothing watches the directory afterwards.
  - text: The server crashes, since the socket is how backends talk to the postmaster.
    why: Backends are forked by the postmaster and do not use the socket between themselves. The socket is only for arriving clients.
  - text: Nothing at all, since the lock file is what clients actually open.
    why: The lock file is for other servers. Clients open the socket, which is why its absence is fatal to them.
explain: The failure is total for local clients, invisible in the log and silent on the TCP side, which makes it one of the harder outages to read backwards unless you know the socket is created once.
```

```quiz
id: sa-q8
question: A MySQL client is given the host localhost and a port number that nothing is listening on, and the query works. Why?
options:
  - text: To the client the word localhost means use the Unix socket, so the port is irrelevant.
    correct: true
  - text: The client fell back to the socket after the port was refused.
    why: There is no fallback. The decision is made from the host name before anything is tried.
  - text: The server is listening on every port.
    why: It is listening on one port, and naming the address instead of the name proves it by failing on the port given.
  - text: The port was out of range and the client ignored it.
    why: The port is a perfectly ordinary number. It was ignored because the connection was never going to be a TCP connection.
explain: In MySQL the host name chooses the protocol, so localhost means the socket and the loopback address means TCP, and the flag that names the protocol is the only way to be certain which one you get.
```

```quiz
id: sa-q9
question: A SQLite database file is writable, its directory is not, and an insert fails with a message about a read-only database. What is actually wrong?
options:
  - text: A transaction needs to create a journal file beside the database, and the directory will not take a new file.
    correct: true
  - text: The file's mode is wrong despite appearances.
    why: The file is writable and reading proves the database opens. The failure is about a file that does not exist yet.
  - text: The database was opened with the read-only flag.
    why: That produces the same message, which is the problem with it, but no flag was given here.
  - text: Another process holds a write lock.
    why: A lock gives a different message about the database being locked, and it clears when the other process finishes.
explain: The error names the database rather than the directory, so a write failure on a writable file is a cue to look at the directory, where the journal has to live for the duration of the transaction.
```
```task
id: sa-read
title: "Where the packaged server listens"
goal: |
  Read four facts about the running cluster's listeners without changing anything. Write four files.

  1. `set.txt` -- one line with three fields, the value of `listen_addresses`, the port and the socket directory, in that order.
  2. `files.txt` -- one line with two fields, the permission string of the socket file as `ls` prints it, and how many lines are in the lock file beside it.
  3. `listen.txt` -- one line with two fields, how many TCP listening rows the kernel shows for that port, and how many Unix listening rows it shows for that socket path.
  4. `hba.txt` -- one line with two fields, the method on the authentication line for all roles over the socket, and the method on the line for all roles from the version four loopback address.
folder: /home/learner/lab/sa-lab/read
setup: |
  mkdir -p /home/learner/lab/sa-lab/read
  sudo pg_ctlcluster 18 main start > /dev/null 2>&1 || true
  rm -f /home/learner/lab/sa-lab/read/set.txt /home/learner/lab/sa-lab/read/files.txt /home/learner/lab/sa-lab/read/listen.txt /home/learner/lab/sa-lab/read/hba.txt
hints:
  - 'All three values in the first file are settings, so one query with current_setting answers it.'
  - 'The lock file belongs to the postgres user at mode 0600, so counting its lines needs sudo.'
  - 'The TCP listing can be filtered by port with a filter expression, and the Unix listing is a different flag whose rows carry the path.'
  - 'awk can pick the line out of the authentication file by matching its first four fields, which is safer than counting lines.'
checks:
  - name: the three settings
    run: cd /home/learner/lab/sa-lab/read && test -s set.txt && cat set.txt
    expect: |
      localhost 5432 /var/run/postgresql
  - name: a socket and its lock file
    run: cd /home/learner/lab/sa-lab/read && test -s files.txt && cat files.txt
    expect: |
      srwxrwxrwx 5
  - name: two rows for one name, and one socket
    run: cd /home/learner/lab/sa-lab/read && test -s listen.txt && cat listen.txt
    expect: |
      2 1
  - name: one file, two questions
    run: cd /home/learner/lab/sa-lab/read && test -s hba.txt && cat hba.txt
    expect: |
      peer scram-sha-256
solution: |
  cd /home/learner/lab/sa-lab/read
  rm -f set.txt files.txt listen.txt hba.txt
  psql -tAq -c "select current_setting('listen_addresses') || ' ' || current_setting('port') || ' ' || current_setting('unix_socket_directories')" > set.txt
  echo "$(ls -l /var/run/postgresql/.s.PGSQL.5432 | awk '{print $1}') $(sudo grep -c '' /var/run/postgresql/.s.PGSQL.5432.lock)" > files.txt
  echo "$(ss -ltn '( sport = :5432 )' | grep -c LISTEN) $(ss -lxn | grep -c '/var/run/postgresql/.s.PGSQL.5432 ')" > listen.txt
  echo "$(sudo awk '$1 == "local" && $2 == "all" && $3 == "all" {print $4}' /etc/postgresql/18/main/pg_hba.conf) $(sudo awk '$1 == "host" && $2 == "all" && $3 == "all" && $4 == "127.0.0.1/32" {print $5}' /etc/postgresql/18/main/pg_hba.conf)" > hba.txt
```

```task
id: sa-own
title: "Four states of one setting"
goal: |
  Create a cluster of your own in the task folder, with the data directory `own` and two socket directories `s1` and `s2` beside it, and drive it through four states of its listener settings on port 5450. Write four files, and stop the server at the end.

  1. `none.txt` -- one line with two fields, how many TCP listening rows exist with `listen_addresses` set to the empty string, and the exit code of a client that asks for the version four loopback address anyway.
  2. `local.txt` -- one line with two fields, how many rows exist with the setting at its default of localhost, and the address the server reports for a session that arrived on the version four loopback address.
  3. `one.txt` -- one line with two fields, how many rows exist with the setting naming only the version four loopback address, and the exit code of a client that asks for the version six one.
  4. `two.txt` -- one line with two fields, how many socket files exist with both `s1` and `s2` in the socket directory setting, and the setting as the server reports it.
folder: /home/learner/lab/sa-lab/own
setup: |
  mkdir -p /home/learner/lab/sa-lab/own
  pg_ctl -D /home/learner/lab/sa-lab/own/own stop > /dev/null 2>&1 || true
  rm -rf /home/learner/lab/sa-lab/own/own /home/learner/lab/sa-lab/own/s1 /home/learner/lab/sa-lab/own/s2
  rm -f /home/learner/lab/sa-lab/own/none.txt /home/learner/lab/sa-lab/own/local.txt /home/learner/lab/sa-lab/own/one.txt /home/learner/lab/sa-lab/own/two.txt
hints:
  - 'initdb makes the cluster and the control program starts it, and every setting can be passed through with the option that forwards server options rather than written into a file.'
  - 'The two socket directories have to exist before the server starts, since it will not create them.'
  - 'An exit code has to be captured into a variable in the same command as the client that produced it.'
  - 'Counting the sockets is a listing of the two paths by name, since a leading dot hides them from a listing of the directory.'
checks:
  - name: no listener, and a client that wanted one
    run: cd /home/learner/lab/sa-lab/own && test -s none.txt && cat none.txt
    expect: |
      0 2
  - name: the default, and the address it answered on
    run: cd /home/learner/lab/sa-lab/own && test -s local.txt && cat local.txt
    expect: |
      2 127.0.0.1
  - name: one address only
    run: cd /home/learner/lab/sa-lab/own && test -s one.txt && cat one.txt
    expect: |
      1 2
  - name: two sockets for one server
    run: cd /home/learner/lab/sa-lab/own && test -s two.txt && cat two.txt
    expect: |
      2 /home/learner/lab/sa-lab/own/s1,/home/learner/lab/sa-lab/own/s2
solution: |
  cd /home/learner/lab/sa-lab/own
  rm -f none.txt local.txt one.txt two.txt
  pg_ctl -D own stop > /dev/null 2>&1
  rm -rf own s1 s2
  mkdir -p s1 s2
  initdb -D own -E UTF8 --locale=C > /dev/null
  pg_ctl -D own -l own.log -o "-c listen_addresses='' -c unix_socket_directories=/home/learner/lab/sa-lab/own/s1 -p 5450" start > /dev/null
  psql -h 127.0.0.1 -p 5450 -d postgres -tAq -c "select 1" > /dev/null 2>&1; RC=$?
  echo "$(ss -ltn '( sport = :5450 )' | grep -c LISTEN) $RC" > none.txt
  pg_ctl -D own -l own.log -o "-c listen_addresses=localhost -c unix_socket_directories=/home/learner/lab/sa-lab/own/s1 -p 5450" restart > /dev/null
  echo "$(ss -ltn '( sport = :5450 )' | grep -c LISTEN) $(psql -h 127.0.0.1 -p 5450 -d postgres -tAq -c 'select inet_server_addr()')" > local.txt
  pg_ctl -D own -l own.log -o "-c listen_addresses=127.0.0.1 -c unix_socket_directories=/home/learner/lab/sa-lab/own/s1 -p 5450" restart > /dev/null
  psql -h ::1 -p 5450 -d postgres -tAq -c "select 1" > /dev/null 2>&1; RC2=$?
  echo "$(ss -ltn '( sport = :5450 )' | grep -c LISTEN) $RC2" > one.txt
  pg_ctl -D own -l own.log -o "-c listen_addresses=localhost -c unix_socket_directories=/home/learner/lab/sa-lab/own/s1,/home/learner/lab/sa-lab/own/s2 -p 5450" restart > /dev/null
  echo "$(ls s1/.s.PGSQL.5450 s2/.s.PGSQL.5450 | grep -c PGSQL) $(psql -h /home/learner/lab/sa-lab/own/s1 -p 5450 -d postgres -tAq -c "select current_setting('unix_socket_directories')")" > two.txt
  pg_ctl -D own stop > /dev/null
```

```task
id: sa-refuse
title: "Four refusals"
goal: |
  Produce four refusals and record what each one says. The cluster is yours, with the data directory `r` in the task folder and its socket in `/tmp/sa-r`, on port 5451. Write four files, and leave nothing running.

  1. `name.txt` -- the fatal line from the log of a server whose `listen_addresses` names a host that does not resolve.
  2. `group.txt` -- the fatal line from the log of a server whose `unix_socket_group` names a group that does not exist.
  3. `mode.txt` -- what a client belonging to another account is told when the socket is at mode 0700, with everything up to and including the word failed removed.
  4. `sqlite.txt` -- one line with two fields, the exit code of an insert into a SQLite database in the read-only directory `dir`, and the number of rows a select then returns from it.
folder: /home/learner/lab/sa-lab/refuse
setup: |
  mkdir -p /home/learner/lab/sa-lab/refuse
  pg_ctl -D /home/learner/lab/sa-lab/refuse/r stop > /dev/null 2>&1 || true
  chmod 700 /home/learner/lab/sa-lab/refuse/dir > /dev/null 2>&1 || true
  rm -rf /home/learner/lab/sa-lab/refuse/r /home/learner/lab/sa-lab/refuse/dir /tmp/sa-r
  rm -f /home/learner/lab/sa-lab/refuse/name.txt /home/learner/lab/sa-lab/refuse/group.txt /home/learner/lab/sa-lab/refuse/mode.txt /home/learner/lab/sa-lab/refuse/sqlite.txt
hints:
  - 'Both server refusals write their log to the file you name with the log option, and the fatal line is the last one that begins with that word.'
  - 'The socket has to be somewhere the other account can reach, which a home directory at mode 0750 is not.'
  - 'The other account is the one the packaged clusters belong to, and sudo runs a command as it.'
  - 'A read-only directory stops a transaction because the journal cannot be created, so make the directory and the database first and change the mode afterwards.'
checks:
  - name: a name that does not resolve
    run: cd /home/learner/lab/sa-lab/refuse && test -s name.txt && cat name.txt
    expect: |
      FATAL:  could not create any TCP/IP sockets
  - name: a group that does not exist
    run: cd /home/learner/lab/sa-lab/refuse && test -s group.txt && cat group.txt
    expect: |
      FATAL:  could not create any Unix-domain sockets
  - name: a socket another account may not open
    run: cd /home/learner/lab/sa-lab/refuse && test -s mode.txt && cat mode.txt
    expect: |
      Permission denied
  - name: a directory that will not take a journal
    run: cd /home/learner/lab/sa-lab/refuse && test -s sqlite.txt && cat sqlite.txt
    expect: |
      8 0
solution: |
  cd /home/learner/lab/sa-lab/refuse
  rm -f name.txt group.txt mode.txt sqlite.txt
  pg_ctl -D r stop > /dev/null 2>&1
  rm -rf r dir bad.log grp.log r.log
  rm -rf /tmp/sa-r
  mkdir -p /tmp/sa-r
  initdb -D r -E UTF8 --locale=C > /dev/null
  pg_ctl -D r -l bad.log -o "-c listen_addresses=nosuchhost.invalid -c unix_socket_directories=/tmp/sa-r -p 5451" start > /dev/null 2>&1
  grep -o 'FATAL.*' bad.log | tail -1 > name.txt
  pg_ctl -D r -l grp.log -o "-c listen_addresses=localhost -c unix_socket_directories=/tmp/sa-r -c unix_socket_group=nosuchgroup -p 5451" start > /dev/null 2>&1
  grep -o 'FATAL.*' grp.log | tail -1 > group.txt
  pg_ctl -D r -l r.log -o "-c listen_addresses=localhost -c unix_socket_directories=/tmp/sa-r -c unix_socket_permissions=0700 -p 5451" start > /dev/null
  sudo -u postgres psql -h /tmp/sa-r -p 5451 -d postgres -tAq -c "select 1" 2>&1 | sed -n '1s/.*failed: //p' > mode.txt
  pg_ctl -D r stop > /dev/null
  mkdir -p dir
  sqlite3 dir/x.db "create table t(i int)"
  chmod 500 dir
  sqlite3 dir/x.db "insert into t values (1)" > /dev/null 2>&1; RC=$?
  echo "$RC $(sqlite3 dir/x.db 'select count(*) from t')" > sqlite.txt
  chmod 700 dir
```
