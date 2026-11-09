---
id: pg-isready-and-health-checks
title: "pg_isready"
summary: "The one program whose whole output is an exit status, what a check costs the server, and the four questions it cannot answer."
minutes: 35
objectives:
  - "Name the four exit statuses of pg_isready and the state of the server behind each one."
  - "Say what a check does on the wire, and why it needs no role and no database that exists."
  - "Write a wait loop around a starting server, and a health check that leaves no noise in the log."
  - "Name four things a successful check does not prove, and read the state that does prove them."
---

Every other program in this module does something. This one asks a
question. It connects to a server, reads the answer to the first thing a
connection says, throws the connection away, prints one line and exits with
a status that says which of four answers it got. There is no SQL in it, no
option that changes what it sends, and nothing to parse. That is the whole
program, and it is the reason it is the right thing to put in a container
health check, a wait loop, a monitoring probe or the first line of a deploy
script.

The reason to spend a lesson on something that small is that the four
answers are easy to misread. Three of them say something about the server
and one of them says something about the network between you and it. The
cheerful one does not mean your application can connect, it means a server
answered. And the check is a real connection, so it shows up in the log, in
the connection counters and in anything watching authentication, which
matters the moment the check runs every five seconds for a year.

The lab is one cluster of its own on port 5956 in a directory under the
home directory, started with a log prefix of nothing at all so that every
log line in the lesson is exactly what the server wrote, and with room for
only ten connections of which three are held back for superusers, so that
the section on what a check cannot tell you can fill the server up without
waiting. There is a role in it called app1 that is not a superuser, to
stand in for an application. Beside the cluster there is the course MySQL
server and a SQLite file, because the same question has an answer in both
and the answers are different in an interesting way.

## One question and four answers

The program is in the same directory as the client and is the same build as
everything else.

```console runnable
$ command -v pg_isready; pg_isready --version
/usr/bin/pg_isready
pg_isready (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

Run with nothing at all it takes the host and port from the environment
the way every client program does, which here is the lab cluster, and
prints the host and the port it asked and the answer it got.

```console runnable
$ pg_isready; echo "exit $?"
/home/learner/lab/ir:5956 - accepting connections
exit 0
```

The three words at the end are the answer. There are four of them in the
whole program and each one has a status of its own, which is the only part
of the output a script should read. The quiet option prints nothing and
leaves only that status, and that is the form that belongs in a script.

```console runnable
$ pg_isready -q; echo "exit $?"
exit 0
```

The help output is worth reading in full because it is short enough to
read in full, and because the list of options is the list of ways to point
the program at something, plus one option that is not about pointing.

```console runnable
$ pg_isready --help
pg_isready issues a connection check to a PostgreSQL database.

Usage:
  pg_isready [OPTION]...

Options:
  -d, --dbname=DBNAME      database name
  -q, --quiet              run quietly
  -V, --version            output version information, then exit
  -?, --help               show this help, then exit

Connection options:
  -h, --host=HOSTNAME      database server host or socket directory
  -p, --port=PORT          database server port
  -t, --timeout=SECS       seconds to wait when attempting connection, 0 disables (default: 3)
  -U, --username=USERNAME  user name to connect as

Report bugs to <pgsql-bugs@lists.postgresql.org>.
PostgreSQL home page: <https://www.postgresql.org/>
```

Four options name the server, which are the host, the port, the user name
and the database. One option is the timeout. One is the quiet switch. There
is nothing else, and in particular there is no option that changes the
question. The four statuses are the program.

The status zero case is the one above, where a server answered and said it
is ready for connections. Status one is a server that answered and said it
is not accepting connections yet or any more. Status two is no answer at
all, which means no server, or the wrong port, or the wrong socket
directory, or a firewall. Status three is the program refusing to try,
because something about the command line or the connection string was
wrong. The difference between two and three is the difference between the
server being unreachable and the check being broken, and a monitoring
system that treats them the same will page somebody at three in the morning
for a typo.

## What a check costs the server

The program does not have a mode where it does not connect. The question it
asks is asked by connecting, which means every check is a connection, and a
connection the server has to notice. Watch what three quiet checks leave
behind in the log of a cluster whose log prefix is empty.

```console runnable
$ cp p.log b1.log; pg_isready -q; pg_isready -q; pg_isready -q; echo "new fatal lines $(( $(grep -c FATAL p.log) - $(grep -c FATAL b1.log) ))"
new fatal lines 3
```

Three checks, three lines, and the lines are failures.

```console runnable
$ grep FATAL p.log | tail -1
FATAL:  database "learner" does not exist
```

This is the single most surprising thing about the program and the first
thing to fix in anybody's monitoring. With no database named, the client
libraries do what they always do and ask for a database with the same name
as the user, which here is learner, and there is no database called
learner in this cluster. The server reads the startup packet, authenticates
the connection, looks for the database, does not find it, and reports a
fatal error. The program does not care, because the error arrived after the
server had already made it clear that it was taking connections, and taking
connections was the entire question. So the check succeeds and the log grows
a fatal line.

Over a year at one check every five seconds that is six million fatal lines
in the log of a server with nothing wrong with it, and an alerting rule on
the phrase it contains that can never be made useful. The fix is to name a
database that exists, and the obvious one to name is postgres, which every
cluster has unless somebody dropped it.

```console runnable
$ cp p.log b2.log; pg_isready -d postgres -q; echo "exit $?"; echo "new fatal lines $(( $(grep -c FATAL p.log) - $(grep -c FATAL b2.log) ))"
exit 0
new fatal lines 0
```

No new lines at all. The same check, the same status, and nothing in the
log. Compare the file before and after to be sure of it rather than
trusting a count.

```console runnable
$ cp p.log b3.log; pg_isready -d postgres -q; diff b3.log p.log; echo "diff exit $?"
diff exit 0
```

The diff is empty and its status is zero, so the successful check wrote
nothing whatsoever. That is because connection logging is off by default,
and the only reason the earlier checks showed up was that they failed. Turn
connection logging on and the check becomes visible, which is also the
clearest way to see what it actually did. The setting takes a list of what
to log and the word for all of it is all, and it is a reloadable setting
like most of the logging ones, which the module on [[configuration]] goes
through in detail. Reloading is asynchronous, so the line below asks the
server for the value in a loop until the value changes rather than guessing
how long to wait for it.

```console runnable
$ printf '%s\n' "log_connections = 'all'" >> p/postgresql.conf; psql -w -X -q -d postgres -c "select pg_reload_conf()" > /dev/null; timeout 30 sh -c 'until [ "$(psql -w -X -d postgres -tAc "show log_connections")" = "all" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

Now the same check again, with the log diffed before and after and the
three timings on the last line masked because they are different every
time.

```console runnable
$ cp p.log b4.log; pg_isready -d postgres -q; diff b4.log p.log | grep "^>" | sed -E 's/total=[0-9.]+ ms, fork=[0-9.]+ ms, authentication=[0-9.]+ ms/<the three timings>/'
> LOG:  connection received: host=[local]
> LOG:  connection authenticated: user="learner" method=trust (/home/learner/lab/ir/p/pg_hba.conf:117)
> LOG:  connection authorized: user=learner database=postgres application_name=pg_isready
> LOG:  connection ready: setup <the three timings>
```

Four lines for one check, and they describe a connection that went all the
way. The server received it, authenticated it against a rule in the host
based authentication file whose path and line number are named in the log,
authorised it for a role and a database, and finished setting it up. The
third line is worth looking at twice, because the application name in it is
pg_isready. The program sets its own name like every other client, which
means that in a cluster that logs connections you can count your health
checks, separate them from your application, and find the one monitoring
box that is checking forty times a second because somebody wrote the
interval in milliseconds.

So the cost of a check is one connection, with authentication and all the
setup that goes with it. That is cheap but it is not free, and the module on
[[client-authentication]] has the authentication methods that are not
cheap, where a check every second against a directory server is a load all
of its own.

## It does not authenticate as anybody

The user name and the database are options, and neither of them has to
exist.

```console runnable
$ pg_isready -U nosuchrole -d nosuchdb; echo "exit $?"
/home/learner/lab/ir:5956 - accepting connections
exit 0
```

A role that was never created and a database that was never created, and
the answer is still that the server is accepting connections. This is not a
bug and it is not a fallback. The program sends the startup packet, which
carries the role and the database as parameters, and then reads the
server's reply. Any reply at all that is not silence tells it the server is
there and taking connections, and a complaint about the role is a reply. It
never gets as far as needing a password, which is why it works on a cluster
it has no credentials for, and why it is safe to put in a health check
without inventing an account for it.

The client, asked the same thing, gives the other half of the picture.

```console runnable
$ psql -w -X -U nosuchrole -d nosuchdb -c "select 1" 2>&1 | head -1
psql: error: connection to server on socket "/home/learner/lab/ir/.s.PGSQL.5956" failed: FATAL:  role "nosuchrole" does not exist
```

```console runnable
$ psql -w -X -U nosuchrole -d nosuchdb -c "select 1" > /dev/null 2>&1; echo "exit $?"
exit 2
```

The client wanted to run a statement, so a connection it could not finish
is a failure, and its status for a connection failure is two. That is a
difference worth remembering from the module on [[psql-in-depth]], where
the client's statuses are one for a rejected statement and two for a
connection it could not make. The check program has no statement to run, so
there is nothing for it to fail at, and the fatal error it caused is
somebody else's problem. It is in the log either way.

## No answer at all

Status two is the interesting failure, because it is the one that happens
when the thing you are checking is not where you said it was. The plainest
version is a port with nothing listening on it.

```console runnable
$ pg_isready -p 5999; echo "exit $?"
/home/learner/lab/ir:5999 - no response
exit 2
```

The line names the host and the port it tried, which is the only diagnostic
the program gives you and is usually enough. Over a network the same check
goes over TCP, and the lab cluster listens on the loopback address as well
as on its socket.

```console runnable
$ pg_isready -h 127.0.0.1; echo "exit $?"
127.0.0.1:5956 - accepting connections
exit 0
```

The name resolves the same way it does for every other client, and a role
that is not a superuser makes no difference because the role is not used
for anything.

```console runnable
$ pg_isready -h localhost -p 5956 -U app1 -d postgres; echo "exit $?"
localhost:5956 - accepting connections
exit 0
```

Now the two ways to get status two while the server is perfectly healthy.
The first is a socket directory that is not the one the server is using,
which is the single most common cause of this answer on a machine where
everything is in fact running.

```console runnable
$ pg_isready -h /nosuchdir; echo "exit $?"
/nosuchdir:5956 - no response
exit 2
```

The port number was right, the server was up, and the answer is no
response, because there is no socket file in that directory to connect to.
The second way is a port that is not a port.

```console runnable
$ pg_isready -p abc; echo "exit $?"
/home/learner/lab/ir:abc - no response
exit 2
```

That is not an error. The program printed the word abc where the port
number goes and reported no response, because the port is not validated by
the program at all, it is handed to the connection library as a string and
the connection fails. A health check fed a port from a configuration file
with a typo in it reports exactly what it reports when the server is down,
and nothing anywhere says the number was not a number. The same is true of
a port of zero. This is the reason status two should never be read as the
server is down, only as nobody answered.

## When it will not even try

Status three is the program declining, and there are three ways to get it.
The first is an option it does not know.

```console runnable
$ pg_isready --nosuch; echo "exit $?"
/usr/lib/postgresql/18/bin/pg_isready: unrecognized option '--nosuch'
pg_isready: hint: Try "pg_isready --help" for more information.
exit 3
```

Two lines, a hint, and the name of the real program on disk rather than the
name you typed, exactly as the four wrapper programs did in the lesson
before this one. The second way is a connection string with something wrong
inside it, because the database option takes a whole connection string as
well as a plain name.

```console runnable
$ pg_isready -d "host=/home/learner/lab/ir port=5956 bogus=1"; echo "exit $?"
pg_isready: error: invalid connection option "bogus"
exit 3
```

```console runnable
$ pg_isready -d "postgresql://learner@localhost:5956/x?bogus=1"; echo "exit $?"
pg_isready: error: invalid URI query parameter: "bogus"
exit 3
```

The first is a keyword the connection library does not have, the second is
a query parameter in a URI, and both are caught before anything is sent. A
correct URI is accepted and does what you would expect, which makes the
database option the way to check a server described entirely by one string
from a configuration file.

```console runnable
$ pg_isready -d "postgresql://learner@localhost:5956/postgres"; echo "exit $?"
localhost:5956 - accepting connections
exit 0
```

And since a connection string is only recognised as one when it contains an
equals sign, a database name with a space in it is still just a database
name.

```console runnable
$ pg_isready -d "a b"; echo "exit $?"
/home/learner/lab/ir:5956 - accepting connections
exit 0
```

The last option is the timeout, which is how long the program waits for the
answer before deciding there is not one, and defaults to three seconds. A
value of zero turns the waiting off entirely, which means the program waits
as long as the operating system makes it wait.

```console runnable
$ pg_isready -t 0; echo "exit $?"
/home/learner/lab/ir:5956 - accepting connections
exit 0
```

Three seconds is a good default for a health check and a bad one for a
server under heavy load, where a check that times out while the server is
merely busy looks exactly like a server that has died. If your checks go
red in bursts under load, the timeout is the first thing to raise.

## The environment, as usual

Every connection variable the client libraries read works here too, which
is what makes the program pleasant in a container where the connection
details are already in the environment. The database variable is the one
that fixes the log noise from earlier without changing the command line.

```console runnable
$ PGDATABASE=postgres pg_isready -q; echo "exit $?"
exit 0
```

```console runnable
$ PGPORT=5999 pg_isready; echo "exit $?"
/home/learner/lab/ir:5999 - no response
exit 2
```

A check with no arguments at all in an environment that already says where
the server is, which is one line in a Dockerfile, and the port variable
pointing at nothing gives the same status two as the option did. The module
on [[from-application-code]] has the full list of the variables and what
each one defaults to.

## What a successful check does not prove

Here is the part that decides whether the program is useful to you or
dangerous to you. Status zero means a server answered and said it is
accepting connections. It does not mean your application can connect. Fill
the cluster up to prove it. The cluster has room for ten connections and
holds three of them back for superusers, so seven sessions from an ordinary
role is all it takes, and these seven hold themselves open by sleeping.

```console runnable
$ for I in 1 2 3 4 5 6 7; do psql -w -X -q -U app1 -d postgres -c "select pg_sleep(60)" > /dev/null 2>&1 < /dev/null & done
```

```console runnable
$ timeout 30 sh -c 'until [ "$(grep -c "user=app1" p.log)" -ge 7 ]; do sleep 1; done'; echo "exit $?"
exit 0
```

The wait reads the log rather than sleeping for a guessed number of
seconds, and it reads the log rather than asking the server, because a wait
that connects would hold one of the slots this section is trying to fill
and the seventh session would be the one refused instead of the eighth.
The seven are up. Now an eighth connection from the same role.

```console runnable
$ psql -w -X -U app1 -d postgres -c "select 1" 2>&1 | head -1
psql: error: connection to server on socket "/home/learner/lab/ir/.s.PGSQL.5956" failed: FATAL:  remaining connection slots are reserved for roles with the SUPERUSER attribute
```

The role cannot connect. The slots that are left are the reserved ones and
it is not a superuser, which is the whole point of reserving them, and the
module on [[configuration]] has the setting. So the application is down.
Ask the health check.

```console runnable
$ pg_isready; echo "exit $?"
/home/learner/lab/ir:5956 - accepting connections
exit 0
```

The server is accepting connections, and it is telling the truth. There is
a slot free, for a superuser, and the check connects as the learner role
which is one. The count confirms what is in there.

```console runnable
$ psql -w -X -d postgres -tAc "select count(*) from pg_stat_activity where client_port = -1"
8
```

Eight client backends, counted with a predicate that needs no quoting
since a client that came in over a Unix socket has minus one for its port,
which is the seven sleepers plus the one asking the question. A health check that runs as a superuser will go on saying yes
through exactly the situation your users are complaining about, and the
reserved slots are what make that possible. Terminating the sleepers gives
the cluster back.

```console runnable
$ psql -w -X -d postgres -tAc "select count(pg_terminate_backend(pid)) from pg_stat_activity where client_port = -1 and pid <> pg_backend_pid()" > /dev/null 2>&1; timeout 30 sh -c 'until [ "$(psql -w -X -d postgres -tAc "select count(*) from pg_stat_activity where client_port = -1")" = "1" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

That is the first of four things a check does not prove. The others are
worth saying plainly because each one has a reading of its own. It does not
say whether the server is a primary or a standby, so a check against a
standby that was never promoted is as cheerful as a check against the
primary, and the module on [[replication]] has the function that tells you
which you are talking to. It does not say whether the server is read only,
which is a setting rather than a role. And it says nothing about any
particular database, since the database it names does not even have to
exist.

```console runnable
$ psql -w -X -d postgres -tAc "select pg_is_in_recovery(), current_setting('default_transaction_read_only'), current_setting('max_connections')"
f|off|10
```

Those three columns are what you have to ask for yourself, and none of them
can come out of a program whose only output is a status. The lesson is not
that the check is useless, it is that it answers one question: is there a
server there, taking connections. For a container that should not be routed
traffic until the server is up, that is exactly the right question. For an
alert that says the database is fine, it is not.

## The local answer, from the pidfile

There is a second way to ask, and it answers a different question, so it is
worth putting beside the check rather than instead of it. The control
program reports the state of a cluster from its data directory.

```console runnable
$ pg_ctl -D p status | sed -E 's/\(PID: [0-9]+\)/(PID masked)/'; echo "exit $?"
pg_ctl: server is running (PID masked)
/usr/lib/postgresql/18/bin/postgres "-D" "p"
exit 0
```

It prints that the server is running, the process id, and the command line
the postmaster was started with, which comes out of the options file in the
data directory. The status is zero. This is a local answer and it is read
out of the pidfile, with no connection involved, which has two
consequences. It works when the server is not accepting connections, which
the check cannot distinguish from a server that is not there. And it needs
the data directory and the permission to read it, which means it cannot
answer for a server on another machine at all. The module on
[[installing-and-starting]] has the rest of that program.

## A shutdown, second by second

The two programs disagree during a shutdown, and the way they disagree is
the clearest explanation of what each one is actually measuring. The lab
needs a session that is open and will let go on its own, so this one runs a
statement that sleeps for fifteen seconds and then ends.

```console runnable
$ psql -w -X -q -d postgres -c "select pg_sleep(15)" > /dev/null 2>&1 < /dev/null &
```

```console runnable
$ timeout 30 sh -c 'until [ "$(psql -w -X -d postgres -tAc "select count(*) from pg_stat_activity where client_port = -1")" -ge 2 ]; do sleep 1; done'; echo "exit $?"
exit 0
```

With that session in place, ask for the gentlest of the shutdown modes,
which waits for every client to disconnect by itself, and which the module
on [[the-server]] covers along with the two less patient ones. The request
goes into the background because it will not return until the sleeper is
done.

```console runnable
$ pg_ctl -D p -m smart stop > /dev/null 2>&1 < /dev/null &
```

```console runnable
$ timeout 30 sh -c 'until pg_isready 2>&1 | grep -q rejecting; do sleep 1; done'; echo "exit $?"
exit 0
```

The server is now in the state that status one exists for.

```console runnable
$ pg_isready; echo "exit $?"
/home/learner/lab/ir:5956 - rejecting connections
exit 1
```

```console runnable
$ pg_isready -q; echo "exit $?"
exit 1
```

Rejecting connections, status one, and the quiet form gives the same status
with nothing printed. The server is up, it is listening, it answered the
question, and the answer is no. A client trying to do real work gets told
why.

```console runnable
$ psql -w -X -d postgres -c "select 1" 2>&1 | head -1
psql: error: connection to server on socket "/home/learner/lab/ir/.s.PGSQL.5956" failed: FATAL:  the database system is shutting down
```

Meanwhile the local answer has not changed at all.

```console runnable
$ pg_ctl -D p status | sed -E 's/\(PID: [0-9]+\)/(PID masked)/'; echo "exit $?"
pg_ctl: server is running (PID masked)
/usr/lib/postgresql/18/bin/postgres "-D" "p"
exit 0
```

The pidfile is still there and still names a running process, because the
postmaster is still running. It is finishing. So during a shutdown the
network answer is no and the local answer is yes, and both are correct about
what they measure. A load balancer wants the network answer, because it
wants to stop sending traffic. A script waiting to start a new server wants
the local one, because it wants to know when the directory is free.

Fifteen seconds in, the sleeper finishes, its client disconnects, and the
shutdown completes.

```console runnable
$ timeout 60 sh -c 'until pg_isready 2>&1 | grep -q "no response"; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ pg_isready; echo "exit $?"
/home/learner/lab/ir:5956 - no response
exit 2
```

```console runnable
$ pg_ctl -D p status; echo "exit $?"
pg_ctl: no server running
exit 3
```

```console runnable
$ ls p/postmaster.pid; echo "exit $?"
ls: cannot access 'p/postmaster.pid': No such file or directory
exit 2
```

Now the check says no response, which is the same thing it said when the
port was wrong, and the local answer has changed to no server running with
a status of three. The pidfile is gone, which is what the control program
was reading and is also the thing that makes a data directory safe to start
again. Four answers from two programs in one shutdown: accepting and
running, rejecting and running, no response and not running.

## The wait loop

The other place this program belongs is in front of something that needs
the server, which is a loop that checks until the answer is yes and gives up
after a while. The quiet form is what it is for.

```console runnable
$ pg_ctl -D p -l p.log start > /dev/null; timeout 30 sh -c 'until pg_isready -q; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ pg_isready; echo "exit $?"
/home/learner/lab/ir:5956 - accepting connections
exit 0
```

The loop ran zero times, because the control program's start already waits
for the server to be ready before it returns, which is worth knowing before
writing a loop you do not need. The loop is for the cases where the thing
that starts the server is not the thing that is waiting: a container that
depends on another container, a test suite waiting for a database image, a
deploy script waiting on a server somebody else restarted. Two rules for
writing it. Bound it, with the timeout program or a counter, because a loop
with no bound around a server that will never come up is a job that hangs
until somebody notices. And remember that the check's own timeout is part
of each iteration, so a loop that sleeps one second between checks against a
host that is not answering takes four seconds per turn and not one.

## The same job in MySQL

MySQL's answer is a subcommand of its administration program, and the
word it prints is more cheerful than the one Postgres prints.

```console runnable
$ mysqladmin ping; echo "exit $?"
mysqld is alive
exit 0
```

The program connects as a real client, which is the first difference,
because unlike the Postgres check it has an account and a password to think
about. Or so you would expect. Give it a user that does not exist.

```console runnable
$ mysqladmin ping -u nosuchuser 2>&1 | head -2
mysqladmin: connect to server at 'localhost' failed
error: 'Access denied for user 'nosuchuser'@'localhost' (using password: NO)'
```

```console runnable
$ mysqladmin ping -u nosuchuser > /dev/null 2>&1; echo "exit $?"
exit 0
```

It reports that the connection failed and prints the access denied error,
and exits zero. The reasoning is the same as the Postgres program's, that an
error about the account is proof a server answered, and the conclusion is
the same, but the output is the opposite way round: the Postgres check
prints a success line and leaves the error in the server log, while this one
prints the error and hides the success in the status. A script reading the
output of this command and not the status will conclude the server is down
every time somebody rotates the password.

With nothing listening at all there is no answer and the status says so.

```console runnable
$ mysqladmin --protocol=tcp --port=3399 --connect-timeout=2 ping 2>&1 | head -2
mysqladmin: connect to server at 'localhost' failed
error: 'Can't connect to MySQL server on 'localhost:3399' (111)'
```

```console runnable
$ mysqladmin --protocol=tcp --port=3399 --connect-timeout=2 ping > /dev/null 2>&1; echo "exit $?"
exit 1
```

A connection error that is not an access denied error, and status one. There
is only one failing status, so this program cannot tell the difference
between a server that is shutting down, a server that is not there and a
server that refused the account, and all three of those are one in the
Postgres program's four. What it does have that the Postgres program does
not is a repeat built in.

```console runnable
$ mysqladmin --sleep=1 --count=2 ping; echo "exit $?"
mysqld is alive
mysqld is alive
exit 0
```

Two pings a second apart from one invocation, which is a small monitoring
loop without a shell loop around it, and with the count left off it runs
until it is interrupted. There is no equivalent in Postgres, where the loop
is yours to write.

## And in SQLite

The question does not survive the trip to SQLite, because there is no
server to ask and no connection to make. What takes its place is whether
the file is there and whether it is intact, and the first of those has a
trap in it that this lesson is the right place to find.

```console runnable
$ sqlite3 a.db "select 1"; stat -c '%n %s' a.db
1
a.db 0
```

The query ran, printed its answer, and left behind a file that did not
exist before, of zero bytes. That is the whole hazard of using the shell as
a health check for a SQLite database: a check with a typo in the path
reports perfect health, every time, for ever, about a database it created
itself. Nothing complains, because creating the file is what the library is
supposed to do when asked to open one that is not there.

The fix is the read only option, which refuses rather than creates.

```console runnable
$ sqlite3 -readonly b.db "select 1"; echo "exit $?"
Error: unable to open database "b.db": unable to open database file
exit 1
```

```console runnable
$ ls b.db; echo "exit $?"
ls: cannot access 'b.db': No such file or directory
exit 2
```

An error naming the file, status one, and no file left behind, which is the
answer a health check wants. On a database that does exist the same option
is a working check that cannot damage anything.

```console runnable
$ sqlite3 c.db "create table t (a int)"; sqlite3 -readonly c.db "select 1"; echo "exit $?"
1
exit 0
```

And since the file is the database, there is a real question to ask about it
that has no equivalent on a server, which is whether its pages are
consistent. There are two forms. The quick one checks the structure of each
table and index without cross checking them against each other.

```console runnable
$ sqlite3 -readonly c.db "pragma quick_check"; echo "exit $?"
ok
exit 0
```

The thorough one also verifies that every index entry matches a row and that
every row is in the indexes that should hold it, which on a large database
is slow enough to be a maintenance job rather than a health check.

```console runnable
$ sqlite3 -readonly c.db "pragma integrity_check"; echo "exit $?"
ok
exit 0
```

Both print one word when there is nothing wrong, and a list of problems
when there is. So the three engines line up as three different questions.
Postgres asks whether a process is accepting connections and answers in four
statuses with no authentication. MySQL asks the same thing through a real
client and answers in two. SQLite has nothing to accept connections, so the
only honest check is whether the file opens read only and whether its pages
agree with each other, and the module on [[other-engines]] has more of
where that difference comes from.

## What to remember

The program connects, reads the server's first answer, throws the
connection away and exits with one of four statuses. Zero is accepting
connections, one is a server that answered and said no, two is no answer at
all, and three is the program refusing to try because the command line or
the connection string was wrong.

Status two does not mean the server is down. It means nobody answered, and
the wrong socket directory, the wrong port and a port that is not a number
at all all produce it while the server is running perfectly. Nothing
validates the port.

The check needs no role and no database that exists, because a complaint
about the role is still proof that a server answered. That is what makes it
safe to run with no credentials, and it is also why a check with no database
named leaves a fatal line in the log for every run. Name a database that
exists, usually postgres, and the log stays clean.

A check is a real connection, with authentication and setup, and with
connection logging on it appears as four lines carrying the program's own
application name. That is how you count your health checks and find the one
that is running too often.

Status zero does not mean your application can connect. A cluster with
every ordinary slot full and its reserved slots held back for superusers
answers yes to a superuser check while refusing every application
connection. It also says nothing about whether the server is a standby,
whether it is read only, or whether any particular database exists.

The control program's status answers a different question from the
pidfile, with no connection involved, so it works when connections are
refused and cannot work from another machine. During a shutdown the network
answer is rejecting and the local answer is still running, and both are
right.

Bound every wait loop, and remember the check's own timeout is part of each
iteration. The start subcommand of the control program already waits, so a
loop is for waiting on a server somebody else started.

MySQL's ping is a real client connection that exits zero even when the
account was refused, prints its error on the way, and has only one failing
status for every kind of failure, with a repeat option built in. SQLite has
no server, and a shell query against a path that does not exist creates an
empty file and reports success, so a SQLite health check uses the read only
option and the integrity pragmas.

```quiz
id: ir-q1
question: A check prints a line ending in the words rejecting connections. What is the exit status, and what is the server doing?
options:
  - text: One, and the server is up and answered the question, but it is not taking connections yet or any more
    correct: true
    explain: Status one is the only answer that means the server itself said no, which happens while it is starting up and while it is shutting down, and it is the answer a load balancer should act on.
  - text: Two, because a refusal is a kind of no answer
    why: Two is no answer at all, which is what a wrong port or a wrong socket directory gives while the server is perfectly healthy.
  - text: Three, because the check could not be completed
    why: Three is the program declining to try, for an option it does not know or a connection string it cannot parse.
  - text: Zero, with the refusal reported on standard error
    why: Zero is only for accepting connections, and the one line the program prints goes to standard output whichever of the four answers it got.
```

```quiz
id: ir-q2
question: A probe reports status two against a machine where the server is running and healthy. Which of these explains it?
options:
  - text: The socket directory given does not hold the server socket, or the port given is not even a number
    correct: true
    explain: Status two means nobody answered, and the program validates nothing about the port, so a port of abc prints that word where the number goes and reports no response exactly as a dead server would.
  - text: The role named on the command line does not exist on that server
    why: A complaint about the role is still an answer, so the check reports accepting connections and exits zero.
  - text: The database named on the command line does not exist on that server
    why: That is the default case, and it also exits zero. The database does not have to exist for the check to succeed.
  - text: The server has run out of connection slots
    why: A server with every slot full still answers, and the answer is accepting connections.
```

```quiz
id: ir-q3
question: Why does a check work against a cluster you have no account on?
options:
  - text: Because it reads only the server reply to the startup packet, and an error about the role or the database is already proof a server is taking connections
    correct: true
    explain: The program never gets as far as needing a password, which is what makes it safe in a health check with no credentials, and also why the role and database options can name things that were never created.
  - text: Because it connects as the operating system user, which every cluster trusts for local connections
    why: Local trust is a rule in the authentication file of this lab cluster and not a property of the program. The check works just as well where that rule does not exist.
  - text: Because it asks the postmaster rather than a backend, and the postmaster does not authenticate
    why: A backend is forked and the connection is authenticated, which the connection log lines show in full.
  - text: Because it sends no startup packet at all and only opens the socket
    why: It sends a startup packet carrying the role and the database, and the whole answer comes from what the server replies to it.
```

```quiz
id: ir-q4
question: A cluster with nothing wrong with it has millions of fatal lines in its log, one for every health check. What is happening, and what fixes it?
options:
  - text: The check names no database, so the libraries ask for one named after the user, which does not exist, and naming an existing database such as postgres fixes it
    correct: true
    explain: The failure arrives after the server has already made it clear it is taking connections, so the check succeeds and the log grows a line, which is why every health check should name a database that exists.
  - text: The check is being refused by the authentication file, and a rule for it fixes it
    why: Authentication succeeds. The log line is about the database, and it is written after the connection has been authenticated.
  - text: The quiet option suppresses the error on the client but not in the server, and dropping it fixes it
    why: The quiet option only stops the program printing its own line. It changes nothing about what is sent or logged.
  - text: Connection logging is on, and turning it off fixes it
    why: Connection logging is off by default and these lines appear anyway, because a fatal error is logged whatever the connection logging says.
```

```quiz
id: ir-q5
question: With connection logging set to log everything, one successful check leaves four lines. Which fact in them is the useful one for an operator?
options:
  - text: The authorisation line carries the application name of the program, so checks can be counted and separated from application connections
    correct: true
    explain: The program sets its own application name like any other client, which is how you find the monitoring box that is checking forty times a second because somebody wrote the interval in milliseconds.
  - text: The first line names the role the check authenticated as, which is the role the check ran its query as
    why: There is no query. The program throws the connection away as soon as it has its answer.
  - text: The last line gives the time the server spent on the check, which is stable enough to alert on
    why: Those timings are different on every connection, which is why they are masked in the reading.
  - text: The authentication line proves the check used a password, so the account can be rotated safely
    why: The method named on that line is the one from the authentication file, and in this lab it is trust. The check never needs a password at all.
```

```quiz
id: ir-q6
question: A cluster has ten connection slots with three reserved for superusers, and seven sessions from an ordinary role are open. What does a check run by a superuser report?
options:
  - text: Accepting connections, with status zero, while every further connection from the ordinary role is refused
    correct: true
    explain: The reserved slots are what make this possible, and it is the reason a successful check is not a statement that the application can connect.
  - text: Rejecting connections, with status one, because the server is at its limit
    why: Status one is for a server that is starting up or shutting down. A full server still accepts connections, from whoever has a slot left.
  - text: No response, with status two, because the connection cannot be made
    why: The connection is made. The check is a superuser connection and there are slots held back for exactly that.
  - text: Accepting connections, but with status one to signal the pressure
    why: There is one status per answer and the answer here is accepting, so the status is zero. The program has no idea how full the server is.
```

```quiz
id: ir-q7
question: During a shutdown the check says rejecting connections while the control program says the server is running. Which is wrong?
options:
  - text: Neither, because one asks over the network what the server will accept and the other reads the pidfile in the data directory
    correct: true
    explain: A load balancer wants the network answer so that it stops sending traffic, and a script waiting to start a new server wants the local one so that it knows when the directory is free.
  - text: The control program, because it reads a pidfile that is only removed later and should not be trusted
    why: The pidfile is removed when the postmaster exits, and until then the postmaster really is running and finishing its work.
  - text: The check, because a server that is still running is still up
    why: It is up and it is refusing connections, which is exactly what status one means and exactly what a client gets told.
  - text: The control program, because it needs a connection to answer and cannot make one
    why: It makes no connection at all, which is why it can answer while connections are refused and why it cannot answer for another machine.
```

```quiz
id: ir-q8
question: What is the one thing a wait loop around this program must have?
options:
  - text: A bound, either a timeout around the loop or a counter inside it
    correct: true
    explain: An unbounded loop against a server that will never come up is a job that hangs until somebody notices, and the check has its own timeout of three seconds that is part of every iteration as well.
  - text: A sleep of at least five seconds between checks, so the server is not overloaded
    why: A check is one connection. The interval matters for log volume rather than for load, and the loop can be as tight as you like.
  - text: The quiet option, because the loop cannot read the status otherwise
    why: The status is there either way. The quiet option only keeps the output clean.
  - text: A database that exists, because the loop cannot succeed otherwise
    why: It succeeds either way. Naming a database that exists keeps the log clean, which is a different problem.
```

```quiz
id: ir-q9
question: What is the trap in using the SQLite shell as a health check for a database file?
options:
  - text: A query against a path that does not exist creates the file and reports success, so a typo in the path is a check that passes for ever
    correct: true
    explain: Creating the file is what the library does when asked to open one that is not there, so the read only option is what a health check needs, and it refuses with a status of one and leaves nothing behind.
  - text: The shell exits zero even when the file is corrupt, so the status cannot be trusted
    why: The integrity pragmas report what they find and the shell reports a real error on a file it cannot read.
  - text: A read only connection cannot run the integrity pragmas
    why: Both pragmas work read only, which is what makes them safe to run against a live file.
  - text: The shell locks the file, so a check can block the application
    why: A read of a database in its default mode takes a shared lock for the length of the read, and the pragmas do not block writers for any longer than a query would.
```

```task
id: ir-four
title: The four answers and the noise
folder: /home/learner/lab/ir-four
timeout: 300
setup: |
  mkdir -p /home/learner/lab/ir-four
  rm -f /home/learner/lab/ir-four/status.txt /home/learner/lab/ir-four/noise.txt /home/learner/lab/ir-four/fatal.txt /home/learner/lab/ir-four/logged.txt
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
goal: |
  Build a cluster of your own on port 6076 whose socket lives in the task folder and whose log prefix is empty, so that every log line is exactly what the server wrote.

  Then produce four files:

  1. `status.txt` -- the line and the exit status of three checks, each pair on two lines, which are a check against your cluster, a check against port 6079 where nothing is listening, and a check given the option --nosuch
  2. `noise.txt` -- behind the label default, the number of new fatal lines three checks leave in the log when no database is named, and behind the label postgres, the number three checks leave when they name the postgres database
  3. `fatal.txt` -- the last fatal line those plain checks left in the log
  4. `logged.txt` -- the log lines one successful check adds once connection logging is set to log everything, with the three timings on the last of them replaced by the words <the three timings>
hints:
  - 'The program writes its one line on standard output and its refusals on standard error, so redirect both into the file, and take the status on the line after with a separate echo.'
  - 'Count the fatal lines in a copy of the log taken before the checks and in the log after them, and subtract one count from the other inside the echo.'
  - 'The connection logging setting is reloadable, and a reload is asynchronous, so ask the server for the value in a bounded loop until it changes rather than sleeping.'
  - 'Diff the copy against the log and keep only the added lines, then mask the timings on the last line with a substitution.'
solution: |
  cd /home/learner/lab/ir-four
  rm -f status.txt noise.txt fatal.txt logged.txt before.log p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "port = 6076" "unix_socket_directories = '/home/learner/lab/ir-four'" "log_line_prefix = ''" >> p/postgresql.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/ir-four
  export PGPORT=6076
  pg_isready > status.txt 2>&1
  echo "exit $?" >> status.txt
  pg_isready -p 6079 >> status.txt 2>&1
  echo "exit $?" >> status.txt
  pg_isready --nosuch >> status.txt 2>&1
  echo "exit $?" >> status.txt
  cp p.log before.log
  pg_isready -q
  pg_isready -q
  pg_isready -q
  echo "default $(( $(grep -c FATAL p.log) - $(grep -c FATAL before.log) ))" > noise.txt
  cp p.log before.log
  pg_isready -q -d postgres
  pg_isready -q -d postgres
  pg_isready -q -d postgres
  echo "postgres $(( $(grep -c FATAL p.log) - $(grep -c FATAL before.log) ))" >> noise.txt
  grep FATAL p.log | tail -1 > fatal.txt
  printf '%s\n' "log_connections = 'all'" >> p/postgresql.conf
  psql -X -q -d postgres -c "select pg_reload_conf()" > /dev/null
  timeout 60 sh -c 'until [ "$(psql -X -d postgres -tAc "show log_connections")" = "all" ]; do sleep 1; done'
  cp p.log before.log
  pg_isready -q -d postgres
  diff before.log p.log | grep '^>' | sed -E 's/total=[0-9.]+ ms, fork=[0-9.]+ ms, authentication=[0-9.]+ ms/<the three timings>/' > logged.txt
checks:
  - name: "Three questions, three answers, three statuses"
    run: cd /home/learner/lab/ir-four && test -s status.txt && cat status.txt
    expect: |
      /home/learner/lab/ir-four:6076 - accepting connections
      exit 0
      /home/learner/lab/ir-four:6079 - no response
      exit 2
      /usr/lib/postgresql/18/bin/pg_isready: unrecognized option '--nosuch'
      pg_isready: hint: Try "pg_isready --help" for more information.
      exit 3
  - name: "A check with no database named leaves a line behind"
    run: cd /home/learner/lab/ir-four && test -s noise.txt && cat noise.txt
    expect: |
      default 3
      postgres 0
  - name: "And this is the line"
    run: cd /home/learner/lab/ir-four && test -s fatal.txt && cat fatal.txt
    expect: |
      FATAL:  database "learner" does not exist
  - name: "One check is one authenticated connection"
    run: cd /home/learner/lab/ir-four && test -s logged.txt && cat logged.txt
    expect: |
      > LOG:  connection received: host=[local]
      > LOG:  connection authenticated: user="learner" method=trust (/home/learner/lab/ir-four/p/pg_hba.conf:117)
      > LOG:  connection authorized: user=learner database=postgres application_name=pg_isready
      > LOG:  connection ready: setup <the three timings>
```

```task
id: ir-limits
title: What a yes does not prove
folder: /home/learner/lab/ir-limits
timeout: 300
setup: |
  mkdir -p /home/learner/lab/ir-limits
  rm -f /home/learner/lab/ir-limits/full.txt /home/learner/lab/ir-limits/ready.txt /home/learner/lab/ir-limits/count.txt /home/learner/lab/ir-limits/state.txt
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
goal: |
  Build a cluster of your own on port 6077 whose socket lives in the task folder, with room for ten connections of which three are held back for superusers, and a role called app1 that can log in and is not a superuser. Fill every slot that role is allowed to use with sessions that sleep.

  Then produce four files:

  1. `full.txt` -- the first line of the error one more connection from app1 gets
  2. `ready.txt` -- the line a check prints at that moment and its exit status
  3. `count.txt` -- the number of client backends connected over the socket at that moment
  4. `state.txt` -- whether the server is in recovery and whether it is read only, on one line
hints:
  - 'Seven sessions is the number, and each one holds itself open by running a sleep long enough to outlast the rest of the task.'
  - 'Log the authorisations and wait for seven of them to name the role in the log, because a wait that connects would hold a slot and get the seventh session refused instead of the eighth.'
  - 'The error from the refused connection is on standard error, so fold it into standard output before taking the first line.'
  - 'Ask for the recovery function and the read only setting in one query with one row and no frame around it.'
solution: |
  cd /home/learner/lab/ir-limits
  rm -f full.txt ready.txt count.txt state.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "port = 6077" "unix_socket_directories = '/home/learner/lab/ir-limits'" "log_line_prefix = ''" "log_connections = 'authorization'" "max_connections = 10" "superuser_reserved_connections = 3" >> p/postgresql.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/ir-limits
  export PGPORT=6077
  psql -X -q -d postgres -c "create role app1 login"
  for I in 1 2 3 4 5 6 7; do psql -X -q -U app1 -d postgres -c "select pg_sleep(120)" > /dev/null 2>&1 < /dev/null & done
  timeout 60 sh -c 'until [ "$(grep -c "user=app1" p.log)" -ge 7 ]; do sleep 1; done'
  psql -X -U app1 -d postgres -c "select 1" 2>&1 | head -1 > full.txt
  pg_isready > ready.txt 2>&1
  echo "exit $?" >> ready.txt
  psql -X -d postgres -tAc "select count(*) from pg_stat_activity where client_port = -1" > count.txt
  psql -X -d postgres -tAc "select pg_is_in_recovery(), current_setting('default_transaction_read_only')" > state.txt
  psql -X -q -d postgres -c "select count(pg_terminate_backend(pid)) from pg_stat_activity where client_port = -1 and pid <> pg_backend_pid()" > /dev/null
checks:
  - name: "The application cannot connect"
    run: cd /home/learner/lab/ir-limits && test -s full.txt && cat full.txt
    expect: |
      psql: error: connection to server on socket "/home/learner/lab/ir-limits/.s.PGSQL.6077" failed: FATAL:  remaining connection slots are reserved for roles with the SUPERUSER attribute
  - name: "The health check says yes anyway"
    run: cd /home/learner/lab/ir-limits && test -s ready.txt && cat ready.txt
    expect: |
      /home/learner/lab/ir-limits:6077 - accepting connections
      exit 0
  - name: "Seven sleepers and the one that asked"
    run: cd /home/learner/lab/ir-limits && test -s count.txt && cat count.txt
    expect: |
      8
  - name: "Two more things the check never said"
    run: cd /home/learner/lab/ir-limits && test -s state.txt && cat state.txt
    expect: |
      f|off
```

```task
id: ir-down
title: A shutdown, and two other engines
folder: /home/learner/lab/ir-down
timeout: 300
setup: |
  mkdir -p /home/learner/lab/ir-down
  rm -f /home/learner/lab/ir-down/down.txt /home/learner/lab/ir-down/gone.txt /home/learner/lab/ir-down/up.txt /home/learner/lab/ir-down/others.txt
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
goal: |
  Build a cluster of your own on port 6078 whose socket lives in the task folder, open one session that sleeps for twenty seconds and then ends by itself, and ask for the gentlest shutdown while that session is still open.

  Then produce four files:

  1. `down.txt` -- while the shutdown is waiting, the check line and its exit status, then the first line of the control program status report with the process id replaced by the words PID masked, and its exit status
  2. `gone.txt` -- the same four readings once the server has gone
  3. `up.txt` -- the check line and its exit status after starting the cluster again behind a bounded wait loop
  4. `others.txt` -- the exit status of a MySQL ping given a user that does not exist and of one against port 3399 where nothing is listening, each behind the label mysql, then the error the SQLite shell gives for a read only query against the missing file b.db and the proof that no such file was created
hints:
  - 'The shutdown request will not return while the session is open, so put it in the background, and wait for the rejecting answer in a bounded loop before taking any reading.'
  - 'A status taken through a pipe is the status of the last program in the pipe, so run the control program twice, once for the line and once for the status.'
  - 'The MySQL ping prints its error and still exits zero for an account it was refused, so take the status with the output thrown away.'
  - 'The read only option is what makes the SQLite reading a check rather than a file creation, and a listing of the file afterwards is the proof.'
solution: |
  cd /home/learner/lab/ir-down
  rm -f down.txt gone.txt up.txt others.txt p.log b.db
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "port = 6078" "unix_socket_directories = '/home/learner/lab/ir-down'" "log_line_prefix = ''" >> p/postgresql.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/ir-down
  export PGPORT=6078
  psql -X -q -d postgres -c "select pg_sleep(20)" > /dev/null 2>&1 < /dev/null &
  timeout 60 sh -c 'until [ "$(psql -X -d postgres -tAc "select count(*) from pg_stat_activity where client_port = -1")" -ge 2 ]; do sleep 1; done'
  pg_ctl -D p -m smart stop > /dev/null 2>&1 < /dev/null &
  timeout 60 sh -c 'until pg_isready 2>&1 | grep -q rejecting; do sleep 1; done'
  pg_isready > down.txt 2>&1
  echo "exit $?" >> down.txt
  pg_ctl -D p status | head -1 | sed -E 's/\(PID: [0-9]+\)/(PID masked)/' >> down.txt
  pg_ctl -D p status > /dev/null 2>&1
  echo "exit $?" >> down.txt
  timeout 90 sh -c 'until pg_isready 2>&1 | grep -q "no response"; do sleep 1; done'
  pg_isready > gone.txt 2>&1
  echo "exit $?" >> gone.txt
  pg_ctl -D p status >> gone.txt 2>&1
  pg_ctl -D p status > /dev/null 2>&1
  echo "exit $?" >> gone.txt
  pg_ctl -D p -l p.log start > /dev/null
  timeout 60 sh -c 'until pg_isready -q; do sleep 1; done'
  pg_isready > up.txt 2>&1
  echo "exit $?" >> up.txt
  mysqladmin ping -u nosuchuser > /dev/null 2>&1
  echo "mysql exit $?" > others.txt
  mysqladmin --protocol=tcp --port=3399 --connect-timeout=2 ping > /dev/null 2>&1
  echo "mysql exit $?" >> others.txt
  sqlite3 -readonly b.db "select 1" >> others.txt 2>&1
  ls b.db >> others.txt 2>&1
  test -s others.txt
checks:
  - name: "Rejecting over the socket, running in the directory"
    run: cd /home/learner/lab/ir-down && test -s down.txt && cat down.txt
    expect: |
      /home/learner/lab/ir-down:6078 - rejecting connections
      exit 1
      pg_ctl: server is running (PID masked)
      exit 0
  - name: "No response, and no server"
    run: cd /home/learner/lab/ir-down && test -s gone.txt && cat gone.txt
    expect: |
      /home/learner/lab/ir-down:6078 - no response
      exit 2
      pg_ctl: no server running
      exit 3
  - name: "Up again, behind a loop that waited"
    run: cd /home/learner/lab/ir-down && test -s up.txt && cat up.txt
    expect: |
      /home/learner/lab/ir-down:6078 - accepting connections
      exit 0
  - name: "A ping that exits zero, and a file that was not created"
    run: cd /home/learner/lab/ir-down && test -s others.txt && cat others.txt
    expect: |
      mysql exit 0
      mysql exit 1
      Error: unable to open database "b.db": unable to open database file
      ls: cannot access 'b.db': No such file or directory
```
