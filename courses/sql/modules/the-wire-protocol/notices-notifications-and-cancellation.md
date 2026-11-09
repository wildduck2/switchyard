---
id: notices-notifications-and-cancellation
title: "Notices, notifications and cancellation"
objective: "Receive a notice, a `LISTEN` notification and a cancel request, and say which connection each travels on."
objectives:
  - "Take over the handling of a notice, and read every field the server sent with it."
  - "Listen on a channel, notify it from another session, and say when a notification is delivered and when it is not."
  - "Cancel a running statement through both cancel interfaces, and prove the request used a second connection."
  - "Read what a server-side cancel and a timeout do instead, and what the other two engines put in this place."
---

Every message in this module so far has been an answer. The client sent a `Query` or a
`Parse`, the server sent back a row description and some rows and a command tag, and the
whole exchange was a question followed by its reply. The two exceptions in the first
lesson went past almost unremarked: a `NoticeResponse` arrived in the middle of a
statement that succeeded, and a `NotificationResponse` arrived with no statement in
flight at all.

Those two, plus one message that travels the other way on a connection of its own, are
the whole of this lesson. They are what a driver has to handle that is not a reply:

- A **notice** is the server volunteering something about the statement you just sent. `NOTICE:  table "x" does not exist, skipping` is one. It is not an error, nothing was refused, and the statement that produced it still reports success.
- A **notification** is the server telling you something another session asked it to tell you. `LISTEN` says which channels you care about; `NOTIFY` in any session puts a message on them. Nothing in your own code asked for it, and it can arrive when your connection is sitting idle.
- A **cancel request** is you telling the server to stop running a statement. It cannot travel on the connection the statement is running on -- that connection is busy -- so it goes out on a brand new one, which has to prove it is entitled to interrupt the first.

So the three answer the question in the title the same way and differently: the notice
and the notification come down the connection they belong to, out of band of any result;
the cancel goes up a second connection that exists for the length of one request. By the
end of the lesson there is a trace of a connection with a notice and a notification in
it, and a server log showing the extra connection a cancel opened.

## The lab

A cluster of its own, on a port of its own, with its socket in the folder it works in.
Two settings matter for the readings further down. `log_statement = 'all'` writes the
text of every statement, which is how the log can be read at the end as the server's own
account of the lesson. `log_connections = 'all'` writes four lines per connection, which
is what makes the cancel's second connection visible -- a cancel connection produces one
of those four lines and never gets the other three, and that gap is the proof.

```console runnable
$ rm -rf /home/learner/lab/ntf; mkdir -p /home/learner/lab/ntf; cd /home/learner/lab/ntf && initdb -D pgd -U learner --auth=trust > initdb.log 2>&1 && printf 'port = 6147\nunix_socket_directories = %s\nlisten_addresses = %s\nlog_line_prefix = %s\nlog_statement = %s\nlog_connections = %s\nautovacuum = off\n' "'/home/learner/lab/ntf'" "'127.0.0.1'" "''" "'all'" "'all'" >> pgd/postgresql.conf && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && i=0; until pg_isready -q -h /home/learner/lab/ntf -p 6147 || [ $i -ge 2000 ]; do i=$((i+1)); done; psql -w -X -h /home/learner/lab/ntf -p 6147 -d postgres -Atc "select current_setting('port'), version() ~ 'PostgreSQL 18'"
6147|t
```

The timeouts and the message floor, all in one place, because they come back several
times below. `client_min_messages` at `notice` is the floor a notice has to clear to be
sent to the client at all, and it is `user` context so a session can move it. The four
timeouts are all zero, which means off, and all `user` context. `max_notify_queue_pages`
is the one `postmaster` setting here: the notification queue is shared by the whole
cluster, so its size is fixed when the server starts.

```console runnable
$ psql -w -X -h /home/learner/lab/ntf -p 6147 -d postgres -c "select name, setting, unit, context from pg_settings where name in ('client_min_messages','statement_timeout','lock_timeout','transaction_timeout','idle_session_timeout','max_notify_queue_pages') order by name"
          name          | setting | unit |  context   
------------------------+---------+------+------------
 client_min_messages    | notice  |      | user
 idle_session_timeout   | 0       | ms   | user
 lock_timeout           | 0       | ms   | user
 max_notify_queue_pages | 1048576 |      | postmaster
 statement_timeout      | 0       | ms   | user
 transaction_timeout    | 0       | ms   | user
(6 rows)
```

## The program

One C file in sixteen modes. The modes are in its header comment, and the program prints
every line of its own with a leading `=` so that what it says can be told apart from
what libpq or psql says.

```console runnable
$ cd /home/learner/lab/ntf && cp /var/tmp/nt.c . && grep -E "^ \*   [a-z]" nt.c | tr -s " " | sed "s/^ //"
* version
* notice <conninfo>
* fields <conninfo>
* mincl <conninfo>
* listen <conninfo>
* noconsume <conninfo>
* intx <conninfo>
* two <conninfo>
* collapse <conninfo>
* cancel <conninfo>
* cancelpoll <conninfo>
* cancelold <conninfo>
* cancelidle <conninfo>
* reset <conninfo>
* sqlcancel <conninfo>
* trace <conninfo> <path>
* timeout <conninfo>
```

It compiles clean, and reports the library it linked.

```console runnable
$ cd /home/learner/lab/ntf && gcc -O2 -Wall -o nt nt.c -I"$(pg_config --includedir)" -lpq && echo "compiled with no warnings" && ./nt version
compiled with no warnings
= PQlibVersion 180006
```

## A notice, in the header

Two typedefs and two setters. That is the whole notice interface.

```console runnable
$ grep -n "PQnoticeReceiver\|PQnoticeProcessor" "$(pg_config --includedir)/libpq-fe.h"
241:typedef void (*PQnoticeReceiver) (void *arg, const PGresult *res);
242:typedef void (*PQnoticeProcessor) (void *arg, const char *message);
454:extern PQnoticeReceiver PQsetNoticeReceiver(PGconn *conn,
455:											PQnoticeReceiver proc,
457:extern PQnoticeProcessor PQsetNoticeProcessor(PGconn *conn,
458:											  PQnoticeProcessor proc,
```

The difference between them is how much work libpq has already done. A **notice
processor** is handed a `const char *` -- one string, already rendered, with the
severity on the front and a newline on the end, exactly what would have gone to the
terminal. A **notice receiver** is handed a `const PGresult *` -- the message as a
result object, with every field still separate and nothing rendered. If you set neither,
libpq uses a default processor that writes the rendered string to standard error, which
is why a C program that never mentions notices still prints them.

Setting a receiver is how a driver stops notices going to a terminal and puts them where
its own users will find them: a logging framework, a warnings list on the connection
object, a callback. Setting a processor is the cheap version of the same thing when the
rendered string is all you want.

## A notification, in the header

One struct and two functions.

```console runnable
$ sed -n "/typedef struct pgNotify/,/} PGnotify;/p" "$(pg_config --includedir)/libpq-fe.h" | expand -t 4
typedef struct pgNotify
{
    char       *relname;        /* notification condition name */
    int         be_pid;         /* process ID of notifying server process */
    char       *extra;          /* notification parameter */
    /* Fields below here are private to libpq; apps should not use 'em */
    struct pgNotify *next;      /* list link */
} PGnotify;
```

Three fields matter and the fourth is libpq's. `relname` is the channel, and the name is
a leftover: notifications were once tied to a table, and have not been for a long time.
`be_pid` is the process id of the backend that sent it, which is how a listener can tell
a notification it caused itself from one somebody else caused. `extra` is the payload,
and it is never null -- a notification sent with no payload has an empty string there,
exactly as a null and an empty string were indistinguishable in the previous lesson's
result reading.

`PQnotifies` pops one notification off a list libpq keeps and hands you ownership of it,
so a loop over it ends when it returns null, and every one it returns has to be freed.
`PQfreeNotify` is a macro over `PQfreemem`.

## A cancel, in the header

Nine functions for the current interface and four more for the older one.

```console runnable
$ grep -n "PQcancel\|PQgetCancel\|PQfreeCancel\|PQrequestCancel\|PGcancelConn" "$(pg_config --includedir)/libpq-fe.h"
47:/* Indicates presence of PGcancelConn typedef and associated routines */
204:/* PGcancelConn encapsulates a cancel connection to the backend.
207:typedef struct pg_cancel_conn PGcancelConn;
368:/* Create a PGcancelConn that's used to cancel a query on the given PGconn */
369:extern PGcancelConn *PQcancelCreate(PGconn *conn);
372:extern int	PQcancelStart(PGcancelConn *cancelConn);
375:extern int	PQcancelBlocking(PGcancelConn *cancelConn);
378:extern PostgresPollingStatusType PQcancelPoll(PGcancelConn *cancelConn);
379:extern ConnStatusType PQcancelStatus(const PGcancelConn *cancelConn);
380:extern int	PQcancelSocket(const PGcancelConn *cancelConn);
381:extern char *PQcancelErrorMessage(const PGcancelConn *cancelConn);
382:extern void PQcancelReset(PGcancelConn *cancelConn);
383:extern void PQcancelFinish(PGcancelConn *cancelConn);
387:extern PGcancel *PQgetCancel(PGconn *conn);
390:extern void PQfreeCancel(PGcancel *cancel);
392:/* deprecated version of PQcancelBlocking, but one which is signal-safe */
393:extern int	PQcancel(PGcancel *cancel, char *errbuf, int errbufsize);
395:/* deprecated version of PQcancel; not thread-safe */
396:extern int	PQrequestCancel(PGconn *conn);
```

The shape of the first nine is the shape of a connection, which is the point.
`PQcancelCreate` takes the connection whose statement you want to stop and gives back a
`PGcancelConn`, which is not a cancel request but a second connection waiting to be
made. `PQcancelBlocking` makes it and sends the request and waits. `PQcancelStart` plus
`PQcancelPoll` plus `PQcancelSocket` are the same thing taken apart, the way
`PQconnectStart` and `PQconnectPoll` were the blocking connect taken apart two lessons
ago -- and for the same reason, which is that a program with a window cannot afford a
blocking call. `PQcancelStatus` and `PQcancelErrorMessage` read it, `PQcancelReset` puts
it back so it can be used again, and `PQcancelFinish` frees it.

The older four are still there, and the comments say exactly why.

```console runnable
$ grep -n -A1 "deprecated version of" "$(pg_config --includedir)/libpq-fe.h"
392:/* deprecated version of PQcancelBlocking, but one which is signal-safe */
393-extern int	PQcancel(PGcancel *cancel, char *errbuf, int errbufsize);
--
395:/* deprecated version of PQcancel; not thread-safe */
396-extern int	PQrequestCancel(PGconn *conn);
```

`PQcancel` is deprecated and signal-safe, and `PQcancelBlocking`, which replaces it, is
not signal-safe. That is not a contradiction, it is a trade: the new interface allocates
and can block, which a signal handler must not do. So a program that cancels from a
`SIGINT` handler -- which is what every interactive client does, psql included -- still
reaches for the deprecated one, because the thing that makes it deprecated is the thing
that makes it usable there. `PQrequestCancel` is the one with no excuse: it is
deprecated and not thread-safe and does the same job as `PQcancel` through the
connection object instead of a copy of its credentials, which is precisely what a signal
handler cannot safely touch.

## Three messages, and who prints them

`raise` in a PL/pgSQL block is the easiest way to make the server volunteer something.
Three of them at three severities, first with the default processor and then with one of
our own.

```console runnable
$ cd /home/learner/lab/ntf && ./nt notice "host=127.0.0.1 port=6147 dbname=postgres user=learner sslmode=disable"
= three messages with the default processor, which writes to stderr
INFO:  an info
NOTICE:  a notice
WARNING:  a warning
= notices our own code saw: 0
= the same three with a processor of our own
= processor got 15 bytes: INFO:  an info
= processor got 18 bytes: NOTICE:  a notice
= processor got 20 bytes: WARNING:  a warning
= notices our own code saw: 3
= a notice with a detail and a hint
= processor got 75 bytes: NOTICE:  the primary message
DETAIL:  the detail line
HINT:  the hint line
= a statement that errors is not a notice
= select nosuch from nosuch failed: ERROR:  relation "nosuch" does not exist
LINE 1: select nosuch from nosuch
                           ^
= notices our own code saw: 4
```

The first three lines are libpq's default processor writing to standard error. Our own
code saw none of them -- the counter reads `0` -- which is the point: a program that has
not set a processor is not told about notices, it merely finds them on its terminal.

After `PQsetNoticeProcessor`, the same three statements deliver the same three strings
to our function instead, and the counter reads `3`. The lengths are worth reading: `15`,
`18` and `20` bytes for `INFO:  an info`, `NOTICE:  a notice` and `WARNING:  a warning`,
each with its trailing newline, each with the two spaces after the colon that psql also
prints. The rendering is libpq's, not the server's -- the server sent typed fields.

The fourth is one notice carrying three fields, and the processor gets all of it in one
75-byte string with the `DETAIL` and `HINT` on lines of their own. A processor sees the
rendered form and nothing else, so a program that wants to match on the detail line has
to parse that string back apart.

The last reading is the one that makes the category clear. A statement that fails does
not produce a notice. `select nosuch from nosuch` returned a result with
`PGRES_FATAL_ERROR` and its message came back through `PQerrorMessage`, and the notice
counter stayed where the detail-and-hint notice left it, at `4`. An error is the answer
to the statement; a notice is something said alongside it.

## A notice is a result

The receiver gets the same message as a `PGresult`, and every field is still separate.

```console runnable
$ cd /home/learner/lab/ntf && ./nt fields "host=127.0.0.1 port=6147 dbname=postgres user=learner sslmode=disable"
= receiver status PGRES_NONFATAL_ERROR
=   severity NOTICE
=   severity_nonlocalized NOTICE
=   sqlstate 00000
=   message the primary message
=   detail the detail line
=   hint the hint line
=   context PL/pgSQL function inline_code_block line 1 at RAISE
=   whole message NOTICE:  the primary message
DETAIL:  the detail line
HINT:  the hint line
= notices our own code saw: 1
= a receiver replaces the processor, so nothing went to stderr
```

`PGRES_NONFATAL_ERROR` is the status of a notice result, and it is the only place that
status appears -- the previous lesson's eighteen error fields are the same eighteen
fields here, on a result that is not an error. `S` and `V` both read `NOTICE`, the
localized and non-localized severities, and comparing the non-localized one is how a
program decides how loud to be about a notice without depending on the server's
language. The sqlstate is `00000`, which is `successful_completion`: nothing went wrong,
and matching on the code would tell a program nothing.

The three fields the `raise` set are there under their own names, and `W`, the context,
says which PL/pgSQL block and which line produced it -- the server's own stack, free.
`PQresultErrorMessage` on the same result renders exactly the string the processor would
have been handed, so a receiver can always fall back to the processor's view, while a
processor can never get back to the receiver's.

The last line is the other half of the interface: setting a receiver replaced the
default processor, so nothing reached standard error. The two are not layered, they are
alternatives -- libpq's default processor is just the receiver it installs when you
install nothing.

## The floor a notice has to clear

A notice is sent only if its severity reaches `client_min_messages`.

```console runnable
$ cd /home/learner/lab/ntf && ./nt mincl "host=127.0.0.1 port=6147 dbname=postgres user=learner sslmode=disable"
= client_min_messages among the volunteered statuses: no
= client_min_messages: notice
= processor got 24 bytes: NOTICE:  at the default
= seen 1
= processor got 19 bytes: WARNING:  above it
= seen 2
= processor got 69 bytes: LOG:  statement: do $$ begin raise debug 'under the default'; end $$
= processor got 26 bytes: DEBUG:  under the default
= seen 4
```

The first reading is a small surprise: `client_min_messages` is not among the fifteen
settings the server volunteers in `ParameterStatus` during the handshake, so a driver
that wants to know it has to ask. Asking gives `notice`, the default, and a `raise
notice` at that setting arrives.

Raising the floor to `warning` makes the notice disappear and lets the warning through:
one message instead of two, and the counter goes from 1 to 2 rather than to 3. The
notice was not dropped by the client -- the server never sent it. That matters for a
driver: notices cost a message each, and a program that logs nothing below `warning`
should move the floor rather than discard them after the fact.

Lowering the floor to `debug1` does something you have to see once to expect. Two
messages arrive for one `raise debug`, and the first is `LOG:  statement: do $$ ...` --
the server's own log line for the statement, arriving at the client as a notice.
`log_statement = 'all'` makes the server write that line at severity `LOG`, and `LOG` is
above `debug1` in the client ordering, so once the floor is below it the client gets the
server's log too. The counter reads `4` for what was one `raise`.

## The same three in psql

psql is a libpq program with a notice processor of its own, so the three severities
print the way the server named them, and `DO` is still the command tag of a block that
raised a warning.

```console runnable
$ psql -w -X -h /home/learner/lab/ntf -p 6147 -d postgres -c "do \$\$ begin raise info 'an info'; raise notice 'a notice'; raise warning 'a warning'; end \$\$"
INFO:  an info
NOTICE:  a notice
WARNING:  a warning
DO
```

Raising the floor in psql does exactly what it did in C.

```console runnable
$ psql -w -X -h /home/learner/lab/ntf -p 6147 -d postgres -c "set client_min_messages = warning" -c "do \$\$ begin raise notice 'below the floor'; raise warning 'above it'; end \$\$"
SET
WARNING:  above it
DO
```

## An error is not a notice

The same `raise`, with an `exception` instead, and `VERBOSITY verbose` so the fields show.

```console runnable
$ psql -w -X -h /home/learner/lab/ntf -p 6147 -d postgres -v ON_ERROR_STOP=0 -c "\\set VERBOSITY verbose" -c "do \$\$ begin raise exception 'a raised error' using errcode = '22023', detail = 'the detail', hint = 'the hint'; end \$\$" 2>&1 | grep -v "^LOCATION"
ERROR:  22023: a raised error
DETAIL:  the detail
HINT:  the hint
CONTEXT:  PL/pgSQL function inline_code_block line 1 at RAISE
```

Four lines that look like the notice's four fields, and they are the same four fields --
but this is the statement's result and not something said alongside it. The `22023` is
the sqlstate the `raise` chose, printed in front of the message because the verbosity
asked for it; a notice's code is `00000` and could not be chosen. One is the answer, the
other is commentary, and the only structural difference is the severity field and which
result the fields hang off.

## Listening to yourself

The simplest notification is one you send to yourself.

```console runnable
$ cd /home/learner/lab/ntf && ./nt listen "host=127.0.0.1 port=6147 dbname=postgres user=learner sslmode=disable"
= listening on: lab
= notifying our own connection
= notification 1 channel 'lab' payload 'a payload' payload length 9
=   be_pid is this connection's backend: yes
= notifications read: 1
= a notification with no payload
= notification 2 channel 'lab' payload '' payload length 0
=   be_pid is this connection's backend: yes
= a channel we are not listening on
= notifications read: 2
= and after an unlisten
= listening on: no rows
= notifications read: 2
```

`listen lab` is a statement like any other, and `pg_listening_channels()` reads back
what this session is listening to -- one row, `lab`. `notify lab, 'a payload'` is also a
statement, and by the time it has returned its command tag the notification is already
in libpq's hands, because libpq read the reply to the `NOTIFY` and parsed everything
that arrived with it.

The notification reads back with the channel, the payload and its length, and `be_pid`
equal to this connection's own backend process id: we sent it, so we are the sender. A
listener that would loop forever reacting to its own notifications tells them apart on
exactly that comparison.

A `NOTIFY` with no payload gives a notification whose payload is the empty string with
length 0, not a null. A `NOTIFY` on a channel this session is not listening to gives
nothing at all -- the count stays at 2. And after `unlisten lab` the channel list is
empty and a `NOTIFY` on `lab` delivers nothing, which is the whole of unsubscribing.

## A notification nobody read

Now the part that catches drivers out. The notification was in hand immediately above
only because a statement had just run. With a second connection doing the notifying,
nothing on the listener's side has read the socket.

```console runnable
$ cd /home/learner/lab/ntf && ./nt noconsume "host=127.0.0.1 port=6147 dbname=postgres user=learner sslmode=disable"
= the listener has run nothing since, PQnotifies: no
= PQsocket is a real descriptor: yes
= after waiting on the socket and consuming input
= notification 1 channel 'lab' payload 'queued' payload length 6
=   be_pid is this connection's backend: no
= it took at least one consume: yes
= or any statement at all will do it
= after an unrelated statement, PQnotifies: yes
```

`PQnotifies` straight away returns nothing, although the server has already sent the
message. libpq has not looked at the socket, so the message is sitting in the kernel's
receive buffer and libpq's notification list is empty. `PQnotifies` is not a read, it is
a pop.

The fix is the asynchronous machinery of the previous lesson: wait on `PQsocket` until
it is readable, call `PQconsumeInput` to parse whatever arrived, and try the pop again.
One round of that produces the notification, with `be_pid` now reporting that we were
not the sender.

The last two lines are the shortcut every program that does not want an event loop uses:
run any statement at all, and the reply's arrival consumes the input, and the
notification pops out behind it. `select 1` is enough. That is polling, and it is why a
listener that wants to react promptly without an event loop ends up running a pointless
query on a timer -- and why the right answer is to wait on the socket.

## Two connections

With the roles clearly separated the process ids say what they should.

```console runnable
$ cd /home/learner/lab/ntf && ./nt two "host=127.0.0.1 port=6147 dbname=postgres user=learner sslmode=disable"
= the two connections have different backends: yes
= notification 1 channel 'lab' payload 'from the other connection' payload length 25
=   be_pid is this connection's backend: no
= notifications read: 1
= the sender was not us, so be_pid is the other backend
```

Different backends, and the notification's `be_pid` is the sender's, not the listener's.
The listener here waits on its socket in a loop, which is what a real listener does for
the rest of its life.

## A listener in a transaction

A notification is delivered to a session that is between transactions, and not before.

```console runnable
$ cd /home/learner/lab/ntf && ./nt intx "host=127.0.0.1 port=6147 dbname=postgres user=learner sslmode=disable"
= inside the transaction, notifications read: 0
= notification 1 channel 'lab' payload 'sent while the listener is in a transaction' payload length 43
=   be_pid is this connection's backend: no
= after the commit, notifications read: 1
```

The listener opens a transaction, the other connection notifies, the listener runs
`select 1` inside the transaction and consumes input -- and gets nothing. The
notification is not lost; it is held until the listener's transaction ends, and the
`commit` releases it.

This has a practical edge. A worker that opens a long transaction and expects to be
woken inside it will never be woken. The notification arrives the moment the transaction
closes, which for a batch job that commits once an hour means an hour of latency with
nothing in the logs to explain it.

## Four notifies, two notifications

The sending side is transactional too, and more thoroughly than you might guess.

```console runnable
$ cd /home/learner/lab/ntf && ./nt collapse "host=127.0.0.1 port=6147 dbname=postgres user=learner sslmode=disable"
= four notify statements in one transaction, none delivered yet
= notifications read so far: 0
= notification 1 channel 'lab' payload 'same' payload length 4
=   be_pid is this connection's backend: yes
= notification 2 channel 'lab' payload 'other' payload length 5
=   be_pid is this connection's backend: yes
= after the commit, notifications read: 2
= after the rollback, notifications read: 2
```

Four `NOTIFY` statements inside one transaction, and nothing is delivered while it is
open -- the server is queueing them for commit, because a notification that escaped
before the commit could tell a listener about a row that then rolled back.

At the commit, two notifications arrive for four statements. The three identical `(lab,
'same')` pairs were collapsed into one; `(lab, 'other')` is a different pair and
survives. The rule is that duplicate channel-and-payload pairs inside one transaction
are delivered once, which is a decision in the server, not in the client: a trigger
firing a hundred times on a hundred rows with the same payload costs one notification.
It is also a trap for anyone counting -- a payload that carries the row id is a hundred
notifications, and one that carries only the table name is one.

The rollback case closes it. A `NOTIFY` in a transaction that rolls back is delivered to
nobody, and the count stays at 2.

## psql prints them too

psql has its own handling for notifications, and prints every field of one.

```console runnable
$ psql -w -X -h /home/learner/lab/ntf -p 6147 -d postgres -c "listen chat" -c "notify chat, 'hello from psql'" -c "select 1 as after" 2>&1 | sed -E 's/PID [0-9]+/PID <masked>/'
LISTEN
NOTIFY
Asynchronous notification "chat" with payload "hello from psql" received from server process with PID <masked>.
 after 
-------
     1
(1 row)
```

The line is psql's, built out of the three `PGnotify` fields, and the process id is
masked here because it changes every run. psql checks for notifications after every
statement, which is the polling shortcut above, built in -- which is why `select 1 as
after` was needed to make it look.

## The channel list

`pg_listening_channels()` is a set-returning function over this session's subscriptions.

```console runnable
$ psql -w -X -h /home/learner/lab/ntf -p 6147 -d postgres -c "listen a" -c "listen b" -c "select pg_listening_channels() as channel" -c "unlisten a" -c "select pg_listening_channels() as channel" -c "unlisten *" -c "select count(*) as channels from pg_listening_channels()"
LISTEN
LISTEN
 channel 
---------
 a
 b
(2 rows)

UNLISTEN
 channel 
---------
 b
(1 row)

UNLISTEN
 channels 
----------
        0
(1 row)
```

Two listens give two rows, `unlisten a` leaves one, and `unlisten *` leaves none. The
function reads session state and nothing else: another session's channels are not
visible through it, and there is no catalogue of who is listening to what. That is a
real design consequence -- a producer cannot ask whether anybody is listening before it
notifies, so `NOTIFY` on a channel nobody listens to is not an error and not a warning,
it is a no-op.

## The function and the statement

`NOTIFY` is a statement with a literal channel name; `pg_notify` is a function with two arguments.

```console runnable
$ psql -w -X -h /home/learner/lab/ntf -p 6147 -d postgres -c "listen fn" -c "select pg_notify('fn', 'through the function')" -c "select 1 as after" 2>&1 | sed -E 's/PID [0-9]+/PID <masked>/'
LISTEN
 pg_notify 
-----------
 
(1 row)

Asynchronous notification "fn" with payload "through the function" received from server process with PID <masked>.
 after 
-------
     1
(1 row)
```

The notification is identical. The function exists because a statement cannot take its
channel name from a variable: `NOTIFY` parses its channel as an identifier, so a trigger
that wants to notify a channel built from the table name has to call the function. Its
return type is `void`, which is why psql prints a one-row table with an empty cell.

## How much a notification can carry

A payload is a string with a limit, and so is a channel name.

```console runnable
$ psql -w -X -h /home/learner/lab/ntf -p 6147 -d postgres -Atc "select length(repeat('a',7999)) as payload_length" -c "listen big" -c "select pg_notify('big', repeat('a',7999))" -c "select 1 as after" 2>&1 | sed -E 's/PID [0-9]+/PID <masked>/' | sed -E "s/payload \"a+\"/payload <7999 a characters>/"
7999
LISTEN

Asynchronous notification "big" with payload <7999 a characters> received from server process with PID <masked>.
1
```

7999 bytes of payload go through and come back whole.

```console runnable
$ psql -w -X -h /home/learner/lab/ntf -p 6147 -d postgres -v ON_ERROR_STOP=0 -c "select pg_notify('big', repeat('a',8000))" -c "select pg_notify(repeat('n',63), 'x') is null as sixty_three_is_fine" -c "select pg_notify(repeat('n',64), 'x')" 2>&1
ERROR:  payload string too long
 sixty_three_is_fine 
---------------------
 f
(1 row)

ERROR:  channel name too long
```

8000 does not: `payload string too long`. The limit is 7999 bytes, which is a block
minus the room the queue entry needs for its own fields, and it is a hard limit rather
than a setting. A channel name of 63 characters is accepted -- the `f` is `pg_notify`
returning void, so `is null` is false -- and 64 is `channel name too long`, because a
channel name is an identifier and identifiers are 63 bytes.

The practical reading is that the payload is for a key and not for a row. A worker told
`row 12345 changed` goes and reads row 12345; a worker told the whole row has to be told
it in under 8000 bytes, and will one day be given a row that does not fit.

## The queue

Undelivered notifications live in a cluster-wide queue on disk.

```console runnable
$ psql -w -X -h /home/learner/lab/ntf -p 6147 -d postgres -Atc "select pg_notification_queue_usage()" -c "select name, setting, context from pg_settings where name = 'max_notify_queue_pages'"
0
max_notify_queue_pages|1048576|postmaster
```

`pg_notification_queue_usage()` is the fraction of it in use, `0` here, and
`max_notify_queue_pages` is its size in 8 kB pages -- 1048576 of them, which is 8 GB,
and `postmaster` context so changing it means a restart.

The queue has one slow consumer problem. An entry can be discarded only once every
listening session has read past it, so a session that listens and then stops reading its
socket holds the queue's tail. At 8 GB that takes a while, but the failure mode is real:
the server starts warning, and then refuses to `NOTIFY` at all. The listener that caused
it looks perfectly healthy -- it is connected, it is idle, and it is simply not calling
`PQconsumeInput`.

## A trigger that notifies

Put the two halves together and you have the shape almost every real use takes: a
trigger that notifies, and a client that listens.

```console runnable
$ psql -w -X -h /home/learner/lab/ntf -p 6147 -d postgres -c "create table t (id int primary key, name text)" -c "create function t_notify() returns trigger language plpgsql as \$\$ begin perform pg_notify('rows', tg_op || ' ' || new.id::text); return new; end \$\$" -c "create trigger t_ins after insert on t for each row execute function t_notify()" -c "listen rows" -c "begin" -c "insert into t values (1, 'one'), (2, 'two')" -c "select 1 as inside" -c "commit" -c "select 1 as after" 2>&1 | sed -E 's/PID [0-9]+/PID <masked>/'
CREATE TABLE
CREATE FUNCTION
CREATE TRIGGER
LISTEN
BEGIN
INSERT 0 2
 inside 
--------
      1
(1 row)

COMMIT
Asynchronous notification "rows" with payload "INSERT 1" received from server process with PID <masked>.
Asynchronous notification "rows" with payload "INSERT 2" received from server process with PID <masked>.
 after 
-------
     1
(1 row)
```

The trigger calls `pg_notify` with the operation and the row's key. The insert of two
rows fires it twice, and inside the transaction `select 1 as inside` sees nothing. The
`commit` delivers both -- `INSERT 1` and `INSERT 2`, two different payloads, so nothing
collapses -- and psql prints them before the next statement's result.

This is a cache invalidator in nine lines, and the thing to notice about it is what it
does not guarantee. A listener that is not connected when the commit happens never hears
about it: `NOTIFY` is delivery to current listeners, not a durable queue. A worker that
must not miss a row still needs a table it can read, with the notification serving only
to tell it to look now rather than in thirty seconds.

## The cancel, whole

A statement that takes thirty seconds, and a cancel.

```console runnable
$ cd /home/learner/lab/ntf && ./nt cancel "host=127.0.0.1 port=6147 dbname=postgres user=learner sslmode=disable"
= PQsendQuery returned 1
= PQcancelCreate gave an object: yes
= PQcancelStatus before starting: CONNECTION_ALLOCATED
= PQcancelSocket before starting: no
= PQcancelBlocking returned 1
= PQcancelStatus after: CONNECTION_OK
= PQcancelSocket after: no
= PQcancelErrorMessage is empty: yes
= cancel result 1 status PGRES_FATAL_ERROR
= cancel   sqlstate 57014
= cancel   message ERROR:  canceling statement due to user request
= cancel results read: 1
= the connection is still usable: CONNECTION_OK
= transaction status PQTRANS_IDLE
```

`PQsendQuery` returns 1, so `select pg_sleep(30)` is in flight and the connection is
busy. `PQcancelCreate` on that connection gives an object whose status is
`CONNECTION_ALLOCATED` -- allocated, not started: nothing has been connected and
`PQcancelSocket` has no descriptor to report. The cancel request has not gone anywhere
yet.

`PQcancelBlocking` returns 1, the status becomes `CONNECTION_OK`, and the error message
is empty. Its return value says the request was delivered, and nothing more than that.

What the cancel did shows up on the original connection: one result,
`PGRES_FATAL_ERROR`, sqlstate `57014`, message `canceling statement due to user
request`. That is `query_canceled`, and it is an ordinary error result -- the connection
is still `CONNECTION_OK` and its transaction status is back to `PQTRANS_IDLE`. A cancel
does not break a connection; it ends one statement.

`PQcancelSocket` reads as no descriptor after the blocking call too, because the
blocking call opened a socket, sent sixteen bytes and closed it before returning. The
descriptor is only meaningful during the polled version, which is next.

## The same cancel, polled

`PQcancelStart` plus `PQcancelPoll` is the same request with the waiting given back to the caller.

```console runnable
$ cd /home/learner/lab/ntf && ./nt cancelpoll "host=127.0.0.1 port=6147 dbname=postgres user=learner sslmode=disable"
= PQcancelStart returned 1
= PQcancelStatus after the start: CONNECTION_STARTED
= poll answers in order of first appearance: PGRES_POLLING_WRITING PGRES_POLLING_READING PGRES_POLLING_OK
= it took at least one poll: yes
= PQcancelStatus at the end: CONNECTION_OK
= poll result 1 status PGRES_FATAL_ERROR
= poll   sqlstate 57014
= poll   message ERROR:  canceling statement due to user request
= poll results read: 1
```

`PQcancelStart` returns 1 and the status becomes `CONNECTION_STARTED`. The poll answers,
in the order they first appeared, are `PGRES_POLLING_WRITING`, then
`PGRES_POLLING_READING`, then `PGRES_POLLING_OK` -- the same three a connection's own
handshake gave two lessons ago, for the same reason: first there is something to send,
then there is something to wait for, then it is done. Between the answers the program
waits on `PQcancelSocket` with `PQsocketPoll`, which is the descriptor that
`PQcancelBlocking` never let anybody see.

The result on the original connection is identical: `57014`, same message. The two
interfaces send the same request; the only difference is who does the waiting.

## A cancel with nothing to cancel

A cancel request is addressed to a backend, not to a statement.

```console runnable
$ cd /home/learner/lab/ntf && ./nt cancelidle "host=127.0.0.1 port=6147 dbname=postgres user=learner sslmode=disable"
= nothing is running on this connection
= transaction status PQTRANS_IDLE
= PQcancelBlocking returned 1
= PQcancelErrorMessage is empty: yes
= the next statement returned PGRES_TUPLES_OK with value 42
```

Nothing is running, the transaction status is idle, and `PQcancelBlocking` still returns
1. The request was delivered and the backend had nothing to interrupt, so it did
nothing, and the next statement runs normally and returns 42.

So the return value means delivered, not cancelled. There is no acknowledgement in the
other direction, and there could not be a useful one: by the time an acknowledgement
arrived the statement might have finished on its own. A client that needs to know
whether its cancel landed finds out by reading the result of the statement it cancelled
-- `57014` means it did, anything else means it did not.

## The older way, and why it is still there

`PQgetCancel` and `PQcancel` are the pre-17 interface.

```console runnable
$ cd /home/learner/lab/ntf && ./nt cancelold "host=127.0.0.1 port=6147 dbname=postgres user=learner sslmode=disable"
= PQgetCancel gave an object: yes
= PQcancel returned 1
= its error buffer is empty: yes
= old result 1 status PGRES_FATAL_ERROR
= old   sqlstate 57014
= old   message ERROR:  canceling statement due to user request
= old results read: 1
```

`PQgetCancel` copies the backend process id and the cancel key out of the connection
into a small object; `PQcancel` opens the socket, sends them, and reports through a
caller-supplied buffer instead of through the object. The result on the original
connection is the same `57014`.

The buffer is the signal-safety: nothing is allocated, nothing is looked up, and the
function touches only the copy it was given. That is why psql's interrupt handler can
call it from inside a `SIGINT` handler while a statement is running, and why the modern
interface, which allocates, cannot.

## One object, two cancels

A `PGcancelConn` can be used again.

```console runnable
$ cd /home/learner/lab/ntf && ./nt reset "host=127.0.0.1 port=6147 dbname=postgres user=learner sslmode=disable"
= first cancel returned 1
= first result 1 status PGRES_FATAL_ERROR
= first   sqlstate 57014
= first   message ERROR:  canceling statement due to user request
= first results read: 1
= PQcancelStatus before the reset: CONNECTION_OK
= PQcancelStatus after the reset: CONNECTION_ALLOCATED
= second cancel on the same object returned 1
= second result 1 status PGRES_FATAL_ERROR
= second   sqlstate 57014
= second   message ERROR:  canceling statement due to user request
= second results read: 1
```

The first cancel works; its status afterwards is `CONNECTION_OK`. `PQcancelReset` puts
it back to `CONNECTION_ALLOCATED` -- the state a fresh one is in -- and the second
cancel on the same object works too. Each cancel is one connection, made and closed; the
object holds the credentials, not the socket. A client that cancels often makes the
object once.

## The second connection, in the log

The claim at the top of the lesson was that a cancel cannot travel on the connection it
is cancelling. `log_connections = 'all'` proves it by counting.

```console runnable
$ cd /home/learner/lab/ntf && R=$(grep -c "connection received" lab.log) && A=$(grep -c "connection authorized" lab.log) && ./nt cancel "host=127.0.0.1 port=6147 dbname=postgres user=learner sslmode=disable" > /dev/null 2>&1 && echo "connection received lines went up by $(($(grep -c "connection received" lab.log) - R))" && echo "connection authorized lines went up by $(($(grep -c "connection authorized" lab.log) - A))"
connection received lines went up by 2
connection authorized lines went up by 1
```

One run of the cancel mode added two `connection received` lines and one `connection
authorized` line. Two sockets were accepted and only one of them turned into a session:
the query connection authenticated and got a backend, and the cancel connection was
accepted, read, and dropped.

The lines themselves show the gap.

```console runnable
$ cd /home/learner/lab/ntf && grep -A2 "connection received" lab.log | tail -3 | sed -E "s/port=[0-9]+/port=<masked>/"
LOG:  connection received: host=127.0.0.1 port=<masked>
ERROR:  canceling statement due to user request
STATEMENT:  select pg_sleep(30)
```

`connection received` with a port of its own, and then straight to the error on the
other connection -- no `connection authorized`, no `connection ready`, no `connection
authenticated`. The postmaster reads the sixteen-byte cancel request, checks the process
id and the key against the backend they name, signals it, and closes the socket without
ever forking a backend or asking for a password.

That is also why the request carries a key at all. It is unauthenticated by construction
-- there is nowhere to authenticate, since there is no session -- so the only thing
stopping anybody from cancelling anybody's statements is the four bytes of
`BackendKeyData` the first lesson read out of the handshake, which is also why asking
for protocol 3.2 there made that field 32 bytes instead of 4.

## The server cancelling itself

`statement_timeout` is the same cancellation with the server as the one asking.

```console runnable
$ cd /home/learner/lab/ntf && ./nt timeout "host=127.0.0.1 port=6147 dbname=postgres user=learner sslmode=disable"
= status PGRES_FATAL_ERROR
= sqlstate 57014
= message ERROR:  canceling statement due to statement timeout
= the connection is still usable: CONNECTION_OK
= the next statement returned PGRES_TUPLES_OK
```

Same sqlstate `57014`, different message: `canceling statement due to statement
timeout`. The connection survives, the next statement runs. For a client there is
nothing to distinguish this from a user cancel except the message text, which is exactly
the thing the previous lesson said not to match on -- so a driver that wants to retry on
a timeout but not on a user cancel has a genuine problem, and the usual answer is to not
care, because both mean the statement did not run.

## A cancel somebody else asked for

The third way, and the one that does not need a client library at all.

```console runnable
$ cd /home/learner/lab/ntf && ./nt sqlcancel "host=127.0.0.1 port=6147 dbname=postgres user=learner sslmode=disable" 2>&1 | grep -v "^[[:space:]]"
= pg_cancel_backend answered: t
= cancel result 1 status PGRES_FATAL_ERROR
= cancel   sqlstate 57014
= cancel   message ERROR:  canceling statement due to user request
= cancel results read: 1
= the connection is still usable: CONNECTION_OK
= pg_terminate_backend answered: t
= terminate result 1 status PGRES_FATAL_ERROR
= terminate   sqlstate 57P01
= terminate   message FATAL:  terminating connection due to administrator command
= terminate result 2 status PGRES_FATAL_ERROR
= terminate   sqlstate (null)
= terminate   message server closed the connection unexpectedly
= terminate results read: 2
= the connection afterwards: CONNECTION_BAD
= its error message: FATAL:  terminating connection due to administrator command
server closed the connection unexpectedly
```

`pg_cancel_backend(pid)` returns `t` and the sleeping statement comes back with `57014`
and `canceling statement due to user request` -- the same code and the same words as the
protocol-level cancel, because it is the same mechanism with a different trigger. The
connection is still `CONNECTION_OK`.

`pg_terminate_backend(pid)` is a different thing. The first result is `57P01`,
`admin_shutdown`, with the message `terminating connection due to administrator
command`, at severity `FATAL` rather than `ERROR`. Then a second result arrives, also
`PGRES_FATAL_ERROR`, whose sqlstate is `(null)` and whose message is `server closed the
connection unexpectedly` -- and the null is the tell, because that result was
manufactured by libpq when the socket closed under it, not sent by the server. The
connection afterwards is `CONNECTION_BAD`.

So the pair is: cancel ends a statement and keeps the session, terminate ends the
session. Both take a process id, which is what `PQbackendPID` is for, and both are
restricted to superusers and to roles granted `pg_signal_backend` -- which is a much
weaker check than the cancel key, since the function runs inside an authenticated
session that the server already trusts.

## The same code twice

Reading the code rather than the message, through psql.

```console runnable
$ psql -w -X -h /home/learner/lab/ntf -p 6147 -d postgres -v ON_ERROR_STOP=0 -c "\\set VERBOSITY sqlstate" -c "set statement_timeout = '300ms'" -c "select pg_sleep(30)" -c "\\set VERBOSITY default" -c "select pg_sleep(30)" 2>&1
SET
ERROR:  57014
ERROR:  canceling statement due to statement timeout
```

`VERBOSITY sqlstate` prints `ERROR:  57014` and nothing else; `VERBOSITY default` prints
the message for the same statement. One number, two renderings, and nothing fetched
again -- the four verbosities of the previous lesson, applied to the error a
cancellation produces.

## All three on one connection

The lesson's title asks which connection each of these travels on, and a trace answers
it in eleven lines.

```console runnable
$ cd /home/learner/lab/ntf && ./nt trace "host=127.0.0.1 port=6147 dbname=postgres user=learner sslmode=disable" tr.txt
NOTICE:  a traced notice
= notification 1 channel 'lab' payload 'a traced payload' payload length 16
=   be_pid is this connection's backend: yes
= notifications read: 1
= the trace is in tr.txt
```

```console runnable
$ cd /home/learner/lab/ntf && echo "trace lines: $(grep -c "" tr.txt)" && echo "F lines: $(grep -c "^F" tr.txt)" && echo "B lines: $(grep -c "^B" tr.txt)" && echo "lines mentioning a cancel: $(grep -ci cancel tr.txt)" && cat tr.txt
trace lines: 11
F lines: 3
B lines: 8
lines mentioning a cancel: 0
F	15	Query	 "listen lab"
B	11	CommandComplete	 "LISTEN"
B	5	ReadyForQuery	 I
F	55	Query	 "do $$ begin raise notice 'a traced notice'; end $$"
B	NN	NoticeResponse	 S "NOTICE" V "NOTICE" C "00000" M "a traced notice" W "PL/pgSQL function inline_code_block line 1 at RAISE" F "SSSS" L "SSSS" R "SSSS" \x00
B	7	CommandComplete	 "DO"
B	5	ReadyForQuery	 I
F	35	Query	 "notify lab, 'a traced payload'"
B	11	CommandComplete	 "NOTIFY"
B	29	NotificationResponse	 NNNN "lab" "a traced payload"
B	5	ReadyForQuery	 I
```

Three `Query` messages out, eight messages back, and both of the lesson's first two
subjects are in there as backend messages on the ordinary connection:

- `NoticeResponse` arrives between the `Query` that caused it and that query's `CommandComplete`. Its fields are the notice receiver's fields in wire order -- `S`, `V`, `C "00000"`, `M`, `W` -- with `F`, `L` and `R` masked to `SSSS` by regress mode, and the terminating zero byte printing as `\x00`. It is not a result; the result is the `CommandComplete` two lines later.
- `NotificationResponse` arrives after the `CommandComplete` of the `NOTIFY` and before that statement's `ReadyForQuery`. Its fields are the three `PGnotify` fields in wire order: the sending process id, masked to `NNNN` because it changes, then the channel, then the payload. A notification on an idle connection would arrive with no `Query` anywhere near it, which is the case that forces `PQconsumeInput` on a client with nothing to ask.

And the last count is the one that matters: zero lines in the trace mention a cancel.
Five cancels were sent to this cluster above, and not one of them left a mark on the
connection it cancelled, because a trace records a connection and the cancel was never
on it. Notices and notifications are backend messages on your connection; a cancel is a
frontend message on a connection of its own.

## Two more ways to end a session

For completeness, because they show up in the same incident reports.

```console runnable
$ psql -w -X -h /home/learner/lab/ntf -p 6147 -d postgres -v ON_ERROR_STOP=0 -c "set transaction_timeout = '300ms'" -c "begin" -c "select pg_sleep(1)" -c "select 1 as after" 2>&1 | grep -v "^[[:space:]]"
SET
BEGIN
FATAL:  terminating connection due to transaction timeout
server closed the connection unexpectedly
connection to server was lost
```

`transaction_timeout` does not cancel the statement, it terminates the connection:
`terminating connection due to transaction timeout`. A transaction that has been open
too long is not a statement that has run too long, and the server's answer is to take
the session away rather than let it reopen. `idle_in_transaction_session_timeout`
behaves the same way for a transaction that is open and doing nothing.

```console runnable
$ psql -w -X -h /home/learner/lab/ntf -p 6147 -d postgres -v ON_ERROR_STOP=0 -Atc "select pg_cancel_backend(pg_backend_pid())" 2>&1; psql -w -X -h /home/learner/lab/ntf -p 6147 -d postgres -v ON_ERROR_STOP=0 -Atc "select pg_terminate_backend(pg_backend_pid())" 2>&1 | grep -v "^[[:space:]]"
ERROR:  canceling statement due to user request
FATAL:  terminating connection due to administrator command
server closed the connection unexpectedly
connection to server was lost
```

A session may cancel and terminate itself, which is the cheapest way to see both
messages, and the terminate case gives libpq's two-line `server closed the connection
unexpectedly` because psql's connection really did go.

## The five functions

Everything the SQL level offers for all three subjects.

```console runnable
$ psql -w -X -h /home/learner/lab/ntf -p 6147 -d postgres -c "select proname, pg_get_function_arguments(oid) as arguments, prorettype::regtype as returns from pg_proc where proname in ('pg_cancel_backend','pg_terminate_backend','pg_notify','pg_listening_channels','pg_notification_queue_usage') order by proname"
           proname           |               arguments               |     returns      
-----------------------------+---------------------------------------+------------------
 pg_cancel_backend           | integer                               | boolean
 pg_listening_channels       |                                       | text
 pg_notification_queue_usage |                                       | double precision
 pg_notify                   | text, text                            | void
 pg_terminate_backend        | pid integer, timeout bigint DEFAULT 0 | boolean
(5 rows)
```

Two return `boolean` and take a process id. `pg_notify` returns `void` and takes a
channel and a payload. `pg_listening_channels` returns `text` as a set, and
`pg_notification_queue_usage` returns `double precision`. There is no SQL-level function
for a notice -- a notice is produced by `raise` inside a function, or by the server's
own code -- and no SQL-level way to listen other than the `LISTEN` statement itself,
because listening is a property of a session and a function cannot be the session.

## What the server logged

The log is the server's own account of the whole lesson.

```console runnable
$ cd /home/learner/lab/ntf && echo "log lines: $(grep -c "" lab.log)" && echo "canceling statement due to user request: $(grep -c "canceling statement due to user request" lab.log)" && echo "canceling statement due to statement timeout: $(grep -c "canceling statement due to statement timeout" lab.log)" && echo "terminating connection due to administrator command: $(grep -c "terminating connection due to administrator command" lab.log)" && echo "statement: notify lines: $(grep -c "statement: notify" lab.log)"
log lines: 321
canceling statement due to user request: 8
canceling statement due to statement timeout: 3
terminating connection due to administrator command: 2
statement: notify lines: 15
```

Eight `canceling statement due to user request` lines for the cancels this lesson sent
-- the five protocol cancels and three from `pg_cancel_backend` -- three timeouts, two
terminations, and fifteen `statement: notify` lines.

The reading is in what is missing. There is no log line for a notification being
delivered, and none for a notice being sent; the notice the `raise` produced appears in
the log only because it was also logged on its own merits, and the cancel appears as the
error it caused rather than as a request that arrived. The log records statements and
the errors they produced. The out-of-band traffic this lesson is about is invisible in
it, which is worth knowing the first time a listener stops hearing anything and the log
looks perfectly normal.

## MySQL, where the cancel is a statement

The other server engine has no notification mechanism at all and no notice processor,
and its cancel is a statement rather than a second connection.

```console runnable
$ mysql learner -e "help kill" 2>&1 | sed -n "1,5p"
Name: 'KILL'
Description:
Syntax:
KILL [CONNECTION | QUERY] processlist_id
```

`KILL [CONNECTION | QUERY] processlist_id`. The id comes from `connection_id()` or from
the process list, and the statement runs on an ordinary authenticated connection --
which is a completely different design decision from a cancel key on an unauthenticated
socket. The consequence is immediate: a client that is blocked waiting for its own query
cannot send it, so cancelling means having a second connection open already, where libpq
makes one on demand.

The thing being interrupted reports it oddly.

```console runnable
$ mysql learner -e "select connection_id() is not null as have_an_id, sleep(0.1) as interrupted"
have_an_id	interrupted
1	0
```

`sleep(0.1)` returns `0`, which means it slept the whole time. That is the baseline for
the next reading.

```console runnable
$ cd /home/learner/lab/ntf && (mysql learner -e "select sleep(30) as interrupted" > kq.txt 2>&1 &) ; i=0; until mysql learner -N -e "select 1 from information_schema.processlist where info like 'select sleep(30)%' limit 1" | grep -q 1 || [ $i -ge 200 ]; do i=$((i+1)); done; I=$(mysql learner -N -e "select id from information_schema.processlist where info like 'select sleep(30)%' limit 1") && mysql learner -e "kill query $I" && i=0; until grep -q . kq.txt || [ $i -ge 2000 ]; do i=$((i+1)); done; cat kq.txt
interrupted
1
```

A `select sleep(30)` on another connection, killed with `KILL QUERY`, returns `1` -- and
no error at all. `SLEEP()` returns 1 when it is interrupted, and the statement is
considered to have succeeded. An interruption that produces a successful result with a
flag in it is the kind of thing a driver has to know per function.

```console runnable
$ cd /home/learner/lab/ntf && (mysql learner -e "select sleep(30) as s" > kc.txt 2>&1 &) ; i=0; until mysql learner -N -e "select 1 from information_schema.processlist where info like 'select sleep(30)%' limit 1" | grep -q 1 || [ $i -ge 200 ]; do i=$((i+1)); done; I=$(mysql learner -N -e "select id from information_schema.processlist where info like 'select sleep(30)%' limit 1") && mysql learner -e "kill connection $I" && i=0; until grep -q . kc.txt || [ $i -ge 2000 ]; do i=$((i+1)); done; cat kc.txt
ERROR 2013 (HY000) at line 1: Lost connection to MySQL server during query
```

`KILL CONNECTION` on the same shape gives the client `ERROR 2013 (HY000): Lost
connection to MySQL server during query`, which is this engine's version of the
two-result ending `pg_terminate_backend` gave above: the error is the client noticing
the socket go, not the server explaining itself.

```console runnable
$ mysql learner -e "kill query connection_id()" 2>&1; mysql learner -e "select @@max_execution_time as the_default"; mysql learner -e "set session max_execution_time = 200; select count(*) from information_schema.columns a, information_schema.columns b" 2>&1
ERROR 1317 (70100) at line 1: Query execution was interrupted
the_default
0
ERROR 3024 (HY000) at line 1: Query execution was interrupted, maximum statement execution time exceeded
```

Three more. `KILL QUERY connection_id()` -- a session killing its own query -- gives
`ERROR 1317 (70100): Query execution was interrupted`, the general interruption error.
`max_execution_time` is `0`, meaning off, and setting it to 200 milliseconds and running
a genuinely expensive join gives `ERROR 3024 (HY000): Query execution was interrupted,
maximum statement execution time exceeded` -- the same family as 1317 with its own code,
so here the cause is in the code rather than only in the message, which is the opposite
of the `57014`-for-everything choice made on the other side.

## MySQL's warnings

What this engine has in place of notices is a list you ask for.

```console runnable
$ mysql learner -e "select @@sql_notes, @@max_error_count"; mysql learner -e "create temporary table w (i int); create temporary table if not exists w (i int); show warnings; select @@warning_count as n" 2>&1
@@sql_notes	@@max_error_count
1	1024
Level	Code	Message
Note	1050	Table 'w' already exists
n
1
```

`sql_notes` is on and `max_error_count` is 1024, which is how many diagnostics the
server will keep for one statement. `create temporary table if not exists` on a table
that exists produces a `Note`, and `SHOW WARNINGS` prints it as a three-column table:
level, code, message. `@@warning_count` reads 1.

```console runnable
$ mysql learner -e "select 1/0 as x; show warnings" 2>&1; mysql learner -e "listen lab" 2>&1 | cut -c1-60; mysql learner -e "notify lab" 2>&1 | cut -c1-60; mysql learner -e "select @@event_scheduler as the_nearest_thing"
x
NULL
Level	Code	Message
Warning	1365	Division by 0
ERROR 1064 (42000) at line 1: You have an error in your SQL 
ERROR 1064 (42000) at line 1: You have an error in your SQL 
the_nearest_thing
ON
```

`select 1/0` returns `NULL` and a `Warning 1365 Division by 0` behind it. So the
information is the same information -- a severity, a numeric code, a message -- and the
delivery is the exact opposite: there, pushed to the client as a message it may ignore;
here, held on the server for the length of one statement and fetched by a second
statement if the client cares. A client that never runs `SHOW WARNINGS` never learns,
and a client that runs one statement too many loses the warnings of the statement
before.

The two `ERROR 1064` lines are `listen lab` and `notify lab`: not unimplemented, not
permitted, simply not words in this grammar. There is no publish-and-subscribe here, and
the nearest thing in the server is the event scheduler, which is `ON` -- a server-side
timer that runs statements on a schedule, which is what you would build a polling
notifier on top of.

## SQLite, where the interrupt is a function call

No server, no connection, no protocol: so no notices to push, nothing to notify, and a
cancel that is a function another thread calls.

```console runnable
$ sqlite3 --version | cut -d" " -f1; sqlite3 :memory: ".progress 1000" "with recursive r(i) as (select 1 union all select i+1 from r where i<2000) select count(*) as rows_counted from r" 2>&1 | tail -3
3.46.1
Progress 33
Progress 34
2000
```

The engine's interrupt is `sqlite3_interrupt`, and the shell's way of reaching it is the
progress handler. `.progress N` installs a callback that fires every N virtual machine
instructions, and the shell's callback prints a line and counts. A 2000-row recursive
query at one callback per 1000 instructions fires it 34 times and then returns 2000.

```console runnable
$ cd /home/learner/lab/ntf && sqlite3 :memory: ".progress 1000" "with recursive r(i) as (select 1 union all select i+1 from r where i<2000) select count(*) from r" 2>/dev/null | grep -c Progress
34
```

Exactly 34, every run, because the number of instructions a statement executes is a
property of the statement and the build rather than of the clock. That is the first
difference from everything above: an interrupt here is checked at a point you can count,
not at a moment that arrives.

```console runnable
$ cd /home/learner/lab/ntf && sqlite3 :memory: ".progress 100 --limit 3 -q" "with recursive r(i) as (select 1 union all select i+1 from r where i<100000) select count(*) from r" > pg.out 2>pg.err; echo "--- stdout"; cat pg.out; echo "--- stderr"; cat pg.err
--- stdout
Progress limit reached (3)
--- stderr
Error: stepping, interrupted (9)
```

`--limit 3` makes the handler interrupt instead of just printing, and the two streams
show the two halves of it. On standard output the shell says `Progress limit reached
(3)`; on standard error the library says `Error: stepping, interrupted (9)`. Result code
9 is `SQLITE_INTERRUPT`, and it comes out of `sqlite3_step`, which is to say out of the
function call that was running -- there is no message to receive and no connection to be
interrupted on, only a return value.

```console runnable
$ sqlite3 :memory: ".help progress" | expand -t 4; sqlite3 :memory: ".help timeout" | expand -t 4; sqlite3 :memory: "pragma compile_options" | grep -c .; sqlite3 :memory: "pragma compile_options" | grep -E "HOOK|SESSION"
.progress N              Invoke progress handler after every N opcodes
   --limit N                 Interrupt after N progress callbacks
   --once                    Do no more than one progress interrupt
   --quiet|-q                No output except at interrupts
   --reset                   Reset the count for each input and interrupt
.timeout MS              Try opening locked tables for MS milliseconds
59
ENABLE_PREUPDATE_HOOK
ENABLE_SESSION
```

The two dot commands, side by side, are the two kinds of waiting this engine has:
`.progress` is the interrupt hook, and `.timeout` is the busy handler for a locked
database, which is this engine's whole answer to the question another engine answers
with `lock_timeout`. And two of the 59 compile options are the closest thing here to a
notification: `ENABLE_PREUPDATE_HOOK` and `ENABLE_SESSION` are callbacks the library
makes into your own process when data changes. Same information as a `NOTIFY` from a
trigger, delivered as a function call, to one process, with no channel and no queue and
nobody else able to subscribe -- because there is nobody else.

## The three engines side by side

Three subjects, three engines.

A **notice** is a pushed message on this server: `NoticeResponse` on your own
connection, with eighteen typed fields, a severity, a sqlstate of `00000`, gated by
`client_min_messages`, delivered to a callback the driver installs. The other server
engine holds the same information server-side as a diagnostics list, and the client
fetches it with a statement or never sees it. The file based engine has no mechanism,
because a library in your process can raise or log or return however its host language
prefers.

A **notification** is a channel, a payload under 8000 bytes and a sending process id,
queued at commit, collapsed when duplicated, delivered to current listeners only, and
arriving on your connection when the server has it and you read the socket. The other
server engine has nothing of the kind and a timer to build one on. The file based engine
has hooks that are the same idea inside one process.

A **cancel** is sixteen bytes on a new, unauthenticated connection, proved by a key from
the handshake, that signals a backend and closes; it is also a SQL function for a
session that is already trusted, and also a timeout the server applies to itself, and
all three produce the same `57014`. The other server engine makes it a statement on an
authenticated connection with its own error codes for each cause. The file based engine
makes it a function call from another thread and a return code from `sqlite3_step`.

What is the same in all three is the division the lesson started with. Everything a
client gets that is not the answer to its own question has to arrive somehow, and there
are only three somehows: pushed down the connection you already have, held somewhere
until you ask, or carried on something new. This server pushes two of the three and
opens a connection for the third, and once you have seen which is which, a driver's
notice callback, its listener loop and its cancel method stop looking like three
unrelated features.

## Clearing up

Stop the cluster, remove the folder, and check that the only postmaster left is the
course cluster's.

```console runnable
$ cd /home/learner/lab/ntf && pg_ctl -D pgd -m fast stop > /dev/null 2>&1; cd /home/learner/lab && rm -rf ntf && ls -A /home/learner/lab | wc -l && ps -eo args | grep -c "[p]ostgres -D /var/lib/postgresql/18/main" && ps -eo args | grep -c "[p]ostgres"
0
1
9
```

```quiz
id: q-nt-which-connection
question: A libpq trace of a connection that received a notice and a notification held eleven lines, and none of them mentioned a cancel, although five cancels had been sent to the same cluster. What does that establish?
options:
  - text: That notices and notifications are backend messages on the connection they belong to, while a cancel request travels on a connection of its own that the traced connection never sees
    correct: true
    explain: The trace holds `NoticeResponse` and `NotificationResponse` as `B` lines between the `Query` messages that surrounded them. A cancel is sixteen bytes on a second socket that the postmaster accepts, reads and closes, so nothing about it can appear in a trace of the first connection.
  - text: That regress mode suppresses cancel messages from the trace
    why: Regress mode masks object ids, variable lengths and the error fields for file, line and routine. It removes no message, and a cancel never reached this connection to be removed.
  - text: That the cancels were sent after the trace was turned off
    why: The trace mode made its own connection and cancelled nothing. The five cancels were sent on five other connections, and a trace records one connection.
  - text: That a cancel produces no messages at all, on any connection
    why: It produces sixteen bytes on the new connection, and on the cancelled one it produces an `ErrorResponse` with sqlstate `57014`. What it never produces is a frontend message on the connection it is cancelling.
```
```quiz
id: q-nt-notice-not-an-error
question: A notice result read through a notice receiver had status `PGRES_NONFATAL_ERROR` and sqlstate `00000`. What should a program match on to classify it?
options:
  - text: The severity field, because the sqlstate of a notice is always the successful-completion code and carries no information
    correct: true
    explain: The code `00000` is `successful_completion`, so every notice has the same code. `V`, the non-localized severity, is the field that distinguishes a `DEBUG` from a `NOTICE` from a `WARNING`, and it is the one to compare because `S` is translated.
  - text: The sqlstate, as with any other result
    why: For an error the sqlstate is the contract. For a notice it is `00000` on every notice there is, so matching on it sorts nothing.
  - text: The status, since `PGRES_NONFATAL_ERROR` separates the severities
    why: All notices share that status whatever their severity. It separates a notice from an error result, and nothing finer.
  - text: The rendered message, which begins with the severity name
    why: A receiver has the severity as its own field, and the rendered string is translated. Parsing it back out of the text throws away the structure the server sent.
```
```quiz
id: q-nt-min-messages
question: With `client_min_messages` left at its default, a `raise notice` arrived at the client. After `set client_min_messages = warning`, the same `raise notice` produced nothing. Where was it dropped?
options:
  - text: At the server, which never sent the message, so the client paid nothing for it
    correct: true
    explain: The setting `client_min_messages` is a server setting that decides which messages are written to the connection at all. The client did not filter anything, because nothing arrived. That is why a program that logs nothing below `warning` should raise the floor rather than discard notices after receiving them.
  - text: In libpq, which compares the severity against the setting before calling the processor
    why: libpq does not know the setting. It is not among the parameter statuses the server volunteers during the handshake, which is why the program had to run `show client_min_messages` to read it.
  - text: In the notice processor, which is only called for messages above the floor
    why: The processor is called for every notice message that arrives. None arrived.
  - text: Nowhere, since the notice was still delivered and the counter simply did not move
    why: The counter is incremented by the processor itself, and it went from 1 to 2 across a notice and a warning rather than to 3. One message arrived where two were raised.
```
```quiz
id: q-nt-pqnotifies-is-a-pop
question: A second connection sent a `NOTIFY` on a channel this connection was listening to, and `PQnotifies` on the listener returned nothing. Why?
options:
  - text: Because `PQnotifies` pops from a list libpq fills while parsing input, and the listener had read nothing from its socket since the notification was sent
    correct: true
    explain: The message was sitting in the kernel's receive buffer. `PQconsumeInput` is what reads and parses it into libpq's notification list, and only then does `PQnotifies` have anything to pop. Running any statement has the same effect, because reading its reply consumes the input behind it.
  - text: Because a notification is delivered only to a connection that is in a transaction
    why: The opposite is true. A notification is held until the listening session is between transactions, which the lesson's transaction reading shows.
  - text: Because a notification sent by a different backend has to be fetched with a statement
    why: There is no fetch. It arrives as a `NotificationResponse` on the listener's own socket, whoever sent it.
  - text: Because `PQnotifies` only returns notifications the connection sent to itself
    why: It returns every notification on the channels the session listens to. The one in that reading came from the other connection, with `be_pid` reporting that the listener was not the sender.
```
```quiz
id: q-nt-four-notifies
question: Four `NOTIFY` statements in one transaction -- three of them `lab` with payload `same` and one `lab` with payload `other` -- delivered two notifications at commit. Who collapsed the three?
options:
  - text: The server, which delivers duplicate channel-and-payload pairs from one transaction once
    correct: true
    explain: The queueing happens in the server at commit, and identical pairs inside one transaction are collapsed there. It is why a trigger firing a hundred times with the same payload costs one notification, and why a payload carrying the row key costs a hundred.
  - text: libpq, which keeps one entry per channel in its notification list
    why: libpq keeps every notification it parses as a separate list entry. It had two to hand over because two arrived.
  - text: The commit, which cannot carry more than one payload per channel
    why: The commit delivered two notifications on the same channel. Two payloads, one channel, both delivered.
  - text: Nobody, since the other two were delivered later
    why: The count stayed at two for the rest of the run, and the rollback case afterwards delivered nothing at all.
```
```quiz
id: q-nt-cancel-return-value
question: A call to `PQcancelBlocking` returned 1 on a connection that had nothing running at all, and the next statement on that connection succeeded. What does the return value mean?
options:
  - text: That the request was delivered, and nothing about whether a statement was interrupted
    correct: true
    explain: A cancel is addressed to a backend, not to a statement. The postmaster signalled the backend, which had nothing to interrupt and did nothing. A client that needs to know whether its cancel landed reads the result of the statement it cancelled and looks for `57014`.
  - text: That a statement was found and cancelled
    why: Nothing was running, and the transaction status was idle before the cancel and the next statement returned 42.
  - text: That the cancel connection was made, with the request itself still in flight
    why: The blocking form makes the connection, writes the request, and returns after it has been sent. The polled form is the one that hands the waiting back.
  - text: That the backend acknowledged the cancel
    why: There is no acknowledgement in that direction and there could not be a useful one, since the statement might have finished on its own before one arrived.
```
```quiz
id: q-nt-two-received-one-authorized
question: One run of the cancel mode added two `connection received` lines to the log and one `connection authorized` line. What is the connection that was received and never authorized?
options:
  - text: The cancel connection, which the postmaster accepts, reads sixteen bytes from, checks against the backend they name, and closes without ever forking a backend or authenticating
    correct: true
    explain: A cancel request has no session, so there is nowhere to authenticate. What stands in for authentication is the cancel key from `BackendKeyData`, which is why that field exists and why asking for protocol 3.2 makes it 32 bytes instead of 4.
  - text: The program's own query connection, which had already been authorized before the count started
    why: The counts were taken immediately before and after one run of the mode, and that run made both connections. One of them produced an authorized line.
  - text: A connection the server opened to signal the backend
    why: The postmaster signals its own child with a signal, not with a connection. The second accepted socket was the client's cancel request arriving.
  - text: A failed connection attempt, since the cancel was rejected
    why: The cancel succeeded, and the cancelled statement came back with `57014`. A cancel connection gets no authorized line even when everything works.
```
```quiz
id: q-nt-terminate-two-results
question: A call to `pg_terminate_backend` on a connection running `pg_sleep(30)` produced two results, the first with sqlstate `57P01` and the second with a null sqlstate. Where did the second come from?
options:
  - text: From libpq, which manufactured it when the socket closed under it, so there was no server message and therefore no sqlstate
    correct: true
    explain: The server sent one `FATAL` message, `terminating connection due to administrator command`, with code `57P01`. Then it closed the socket, and libpq reported that as a result of its own whose message is `server closed the connection unexpectedly`. A null sqlstate on an error result is the mark of a message the library wrote rather than received.
  - text: From the server, which sends a second error after a terminate
    why: The server had closed the connection. It sent nothing after the `FATAL` message.
  - text: From the cancel key check failing on the second attempt
    why: No cancel request was involved. `pg_terminate_backend` runs as a statement inside an authenticated session.
  - text: From the first result being re-reported at a different verbosity
    why: The two results have different statuses, different messages and different codes. Verbosity changes how one result's fields are rendered and never produces a second result.
```
```quiz
id: q-nt-mysql-quick
question: On the other server engine, `select sleep(30)` on one connection was stopped with `KILL QUERY` from another, and the killed client printed a successful one-row result whose value was 1. What does that say about how it reports an interruption?
options:
  - text: That the interruption is per function here, since `SLEEP()` returns 1 when interrupted and the statement is considered to have succeeded
    correct: true
    explain: A `select sleep(0.1)` that is left alone returns 0. There is no error and no code, so a driver cannot tell an interrupted statement from a finished one without knowing what each function does. A session killing its own query gives `ERROR 1317` and a `KILL CONNECTION` gives `ERROR 2013`, so the shape of the report depends on what was killed and how.
  - text: That `KILL QUERY` did not reach the connection
    why: It did. A `sleep(0.1)` left alone returns 0, and this one returned 1 long before thirty seconds had passed.
  - text: That this engine reports every interruption as success
    why: A `KILL QUERY connection_id()` gave `ERROR 1317` and exceeding `max_execution_time` gave `ERROR 3024`. Only the function's own return value was involved here.
  - text: That the statement was retried automatically and the second attempt succeeded
    why: Nothing retried anything. One statement ran, was interrupted, and returned the flag that says so.
```

## What to remember

- Three things reach a client that are not the answer to its own question, and they travel three ways. A notice and a notification are backend messages on the connection they belong to; a cancel request is sixteen bytes on a second connection that exists for the length of one request.
- A notice is commentary on a statement that still succeeded. An error is the statement's answer. The only structural difference is the severity field and which result the fields hang off.
- libpq has two notice hooks and they differ in how much work is already done. `PQsetNoticeProcessor` is handed the rendered string -- severity, two spaces, message, newline -- and `PQsetNoticeReceiver` is handed a `PGresult` with every field still separate. Setting a receiver replaces the processor; they are alternatives, not layers.
- A program that sets neither gets libpq's default processor, which writes notices to standard error. That is why a C program that never mentions notices still prints them, and why the first thing a driver does is take that over.
- A notice result has status `PGRES_NONFATAL_ERROR` and sqlstate `00000`, which is `successful_completion`. Every notice has that code, so a program classifies a notice by its non-localized severity in `V` and never by its sqlstate.
- A notice carries the same eighteen fields an error carries, including `D` for the detail, `H` for the hint and `W` for the PL/pgSQL context. A processor sees only the rendered string, so a program that needs a field needs a receiver.
- `client_min_messages` decides which messages the server writes to the connection at all. Raising it to `warning` means the notice is never sent, not that the client dropped it, and the setting is not among the parameter statuses the handshake volunteers, so a driver has to ask for it.
- Lowering `client_min_messages` below `LOG` makes the server's own log lines arrive at the client as notices. With `log_statement = 'all'` set, one `raise debug` produced two messages, the first being the server's log line for the statement.
- A notification is a channel name, a payload and the sending backend's process id. The payload is never null -- a `NOTIFY` with no payload gives an empty string -- and `be_pid` compared against `PQbackendPID` is how a listener tells its own notifications from everybody else's.
- `PQnotifies` is a pop, not a read. It takes one notification off a list libpq fills while parsing input, and returns nothing if nothing has been parsed. A listener with no statement to run has to wait on `PQsocket` and call `PQconsumeInput`; running any statement works too, which is polling.
- A notification is delivered to a session that is between transactions. A worker that opens a long transaction and expects to be woken inside it will not be, and the notification arrives the moment the transaction closes.
- A `NOTIFY` is delivered at commit, and never if the transaction rolls back. Identical channel-and-payload pairs inside one transaction are collapsed to one delivery by the server, so a trigger that notifies with a constant payload costs one notification and one that notifies with the row key costs one per row.
- `pg_listening_channels()` reads this session's subscriptions and nothing else. There is no catalogue of who is listening, so a producer cannot find out whether anybody is there, and `NOTIFY` on a channel nobody listens to is a no-op rather than an error.
- `NOTIFY` takes its channel as an identifier, so `pg_notify(channel, payload)` exists for the case where the channel name is in a variable, which is every trigger that builds it from the table name.
- A payload is at most 7999 bytes and a channel name at most 63, both hard limits rather than settings. The payload is for a key, not for a row.
- Undelivered notifications live in one cluster-wide queue sized by `max_notify_queue_pages`, which is `postmaster` context. An entry is freed only when every listening session has read past it, so a session that listens and then stops calling `PQconsumeInput` holds the tail and eventually stops the cluster notifying at all.
- `NOTIFY` is delivery to current listeners, not a durable queue. A listener that was disconnected at commit time never hears about it, so anything that must not be missed needs a table to read, with the notification only saying look now.
- `PQcancelCreate` gives a `PGcancelConn` in state `CONNECTION_ALLOCATED` -- credentials, not a socket. `PQcancelBlocking` makes the connection and sends the request; `PQcancelStart` with `PQcancelPoll` and `PQcancelSocket` is the same request with the waiting handed back, and the poll answers are the three a handshake gives.
- `PQcancelReset` puts the object back to `CONNECTION_ALLOCATED` so it can be used again. Each cancel is its own short-lived connection; the object holds only what identifies the backend.
- A cancel's return value of 1 means the request was delivered, not that a statement was interrupted. Sent to a connection with nothing running it still returns 1 and nothing happens. The only way to know a cancel landed is to read the cancelled statement's result and find `57014`.
- `PQcancel` is deprecated and signal-safe; `PQcancelBlocking`, which replaces it, is not. A client that cancels from a `SIGINT` handler still needs the deprecated one, because the allocation that makes the new interface pleasant is the thing a signal handler must not do.
- The cancel connection is accepted and never authenticated, which `log_connections = 'all'` shows as one extra `connection received` line with no `connection authorized`, `connection authenticated` or `connection ready` behind it. What stands in for authentication is the cancel key from `BackendKeyData`, which is why that field exists and why protocol 3.2 makes it 32 bytes instead of 4.
- Everything that stops a statement reports `57014`. A protocol cancel, `pg_cancel_backend` and `statement_timeout` differ only in the message text -- `canceling statement due to user request` against `canceling statement due to statement timeout` -- which is the one field the previous lesson said not to match on.
- `pg_cancel_backend` ends a statement and keeps the session; `pg_terminate_backend` ends the session with `57P01` at severity `FATAL`. Both take a process id, which is what `PQbackendPID` is for, and both run inside an already trusted session, which is a far weaker check than the cancel key.
- After a terminate, libpq reports a second result whose sqlstate is null and whose message is `server closed the connection unexpectedly`. A null sqlstate on an error result is the mark of a message the library wrote rather than received.
- `transaction_timeout` and `idle_in_transaction_session_timeout` do not cancel a statement, they terminate the connection, because a transaction open too long is not a statement running too long.
- The server logs the error a cancel produced, never the request. Notifications and notices are not logged as events at all, so a listener that has stopped hearing anything leaves a log that looks entirely normal.
- The other server engine makes the cancel a statement, `KILL [CONNECTION | QUERY] processlist_id`, on an ordinary authenticated connection -- so cancelling requires a second connection you already have, where libpq makes one on demand. Its codes separate the causes: `1317` for an interrupted query, `3024` for `max_execution_time`, `2013` at the client for a killed connection.
- `SLEEP()` on that engine returns 1 when it is interrupted and the statement is reported as successful, so an interruption there can be invisible unless you know what each function does.
- That engine's answer to notices is a diagnostics list held on the server for the length of one statement and read with `SHOW WARNINGS` -- a level, a code and a message, the same information pulled instead of pushed, lost if the client runs one statement too many. It has no `LISTEN` and no `NOTIFY`, and the nearest thing in the server is the event scheduler.
- The file based engine has no protocol and therefore none of the three. Its interrupt is `sqlite3_interrupt` from another thread, surfacing as result code 9 out of `sqlite3_step`, which the shell reaches through `.progress N --limit N`; a statement's progress callbacks are counted in virtual machine instructions, so the count is the same every run.
- `ENABLE_PREUPDATE_HOOK` and `ENABLE_SESSION` are that engine's nearest thing to a notification -- a callback into your own process when data changes, with no channel, no queue and nobody else able to subscribe, because there is nobody else.

## Practical tasks

```task
id: p-nt-a-notice-and-its-fields
title: "A notice and its fields"
folder: /home/learner/lab/nt-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/nt-t1
  cd /home/learner/lab/nt-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f notice.txt floor.txt header.txt trace.txt nt initdb.log lab.log tr.txt kq.txt pg.out pg.err
  cat > nt.c <<'CEOF'
  /*
   * nt.c -- notices, notifications and cancellation with libpq.
   *
   * Build: gcc -O2 -Wall -o nt nt.c -I"$(pg_config --includedir)" -lpq
   *
   * Modes:
   *   version
   *   notice     <conninfo>
   *   fields     <conninfo>
   *   mincl      <conninfo>
   *   listen     <conninfo>
   *   noconsume  <conninfo>
   *   intx       <conninfo>
   *   two        <conninfo>
   *   collapse   <conninfo>
   *   cancel     <conninfo>
   *   cancelpoll <conninfo>
   *   cancelold  <conninfo>
   *   cancelidle <conninfo>
   *   reset      <conninfo>
   *   sqlcancel  <conninfo>
   *   trace      <conninfo> <path>
   *   timeout    <conninfo>
   */
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>
  #include <libpq-fe.h>
  static int notice_count;
  static const char *
  tf(int b)
  {
      return b ? "yes" : "no";
  }
  static const char *
  conn_name(ConnStatusType s)
  {
      switch (s)
      {
          case CONNECTION_OK: return "CONNECTION_OK";
          case CONNECTION_BAD: return "CONNECTION_BAD";
          case CONNECTION_STARTED: return "CONNECTION_STARTED";
          case CONNECTION_MADE: return "CONNECTION_MADE";
          case CONNECTION_AWAITING_RESPONSE: return "CONNECTION_AWAITING_RESPONSE";
          case CONNECTION_AUTH_OK: return "CONNECTION_AUTH_OK";
          case CONNECTION_SSL_STARTUP: return "CONNECTION_SSL_STARTUP";
          case CONNECTION_NEEDED: return "CONNECTION_NEEDED";
          case CONNECTION_CHECK_WRITABLE: return "CONNECTION_CHECK_WRITABLE";
          case CONNECTION_CONSUME: return "CONNECTION_CONSUME";
          case CONNECTION_GSS_STARTUP: return "CONNECTION_GSS_STARTUP";
          case CONNECTION_CHECK_TARGET: return "CONNECTION_CHECK_TARGET";
          case CONNECTION_CHECK_STANDBY: return "CONNECTION_CHECK_STANDBY";
          case CONNECTION_ALLOCATED: return "CONNECTION_ALLOCATED";
          case CONNECTION_AUTHENTICATING: return "CONNECTION_AUTHENTICATING";
          default: return "other";
      }
  }
  static const char *
  polling_name(PostgresPollingStatusType s)
  {
      switch (s)
      {
          case PGRES_POLLING_FAILED: return "PGRES_POLLING_FAILED";
          case PGRES_POLLING_READING: return "PGRES_POLLING_READING";
          case PGRES_POLLING_WRITING: return "PGRES_POLLING_WRITING";
          case PGRES_POLLING_OK: return "PGRES_POLLING_OK";
          default: return "PGRES_POLLING_ACTIVE";
      }
  }
  /* a notice processor: one string, already rendered by libpq */
  static void
  my_processor(void *arg, const char *message)
  {
      (void) arg;
      notice_count++;
      printf("= processor got %d bytes: %s", (int) strlen(message), message);
  }
  /* a notice receiver: the whole PGresult, nothing rendered yet */
  static void
  my_receiver(void *arg, const PGresult *res)
  {
      const char *f;
      (void) arg;
      notice_count++;
      printf("= receiver status %s\n", PQresStatus(PQresultStatus(res)));
      f = PQresultErrorField(res, PG_DIAG_SEVERITY);
      printf("=   severity %s\n", f ? f : "(null)");
      f = PQresultErrorField(res, PG_DIAG_SEVERITY_NONLOCALIZED);
      printf("=   severity_nonlocalized %s\n", f ? f : "(null)");
      f = PQresultErrorField(res, PG_DIAG_SQLSTATE);
      printf("=   sqlstate %s\n", f ? f : "(null)");
      f = PQresultErrorField(res, PG_DIAG_MESSAGE_PRIMARY);
      printf("=   message %s\n", f ? f : "(null)");
      f = PQresultErrorField(res, PG_DIAG_MESSAGE_DETAIL);
      printf("=   detail %s\n", f ? f : "(null)");
      f = PQresultErrorField(res, PG_DIAG_MESSAGE_HINT);
      printf("=   hint %s\n", f ? f : "(null)");
      f = PQresultErrorField(res, PG_DIAG_CONTEXT);
      printf("=   context %s\n", f ? f : "(null)");
      printf("=   whole message %s", PQresultErrorMessage(res));
  }
  static PGconn *
  open_conn(const char *info)
  {
      PGconn *c = PQconnectdb(info);
      if (PQstatus(c) != CONNECTION_OK)
      {
          fprintf(stderr, "connect failed: %s", PQerrorMessage(c));
          PQfinish(c);
          exit(1);
      }
      return c;
  }
  static void
  run(PGconn *c, const char *sql)
  {
      PGresult *r = PQexec(c, sql);
      if (PQresultStatus(r) != PGRES_COMMAND_OK &&
          PQresultStatus(r) != PGRES_TUPLES_OK)
          printf("= %s failed: %s", sql, PQerrorMessage(c));
      PQclear(r);
  }
  /* print one scalar, or the word none when the query returned no row */
  static void
  one(PGconn *c, const char *tag, const char *sql)
  {
      PGresult *r = PQexec(c, sql);
      if (PQresultStatus(r) != PGRES_TUPLES_OK)
          printf("= %s failed: %s", tag, PQerrorMessage(c));
      else if (PQntuples(r) == 0)
          printf("= %s: no rows\n", tag);
      else
          printf("= %s: %s\n", tag, PQgetvalue(r, 0, 0));
      PQclear(r);
  }
  /* print one notification, with the sending pid compared rather than printed */
  static void
  show_notify(PGconn *c, PGnotify *n, int i)
  {
      printf("= notification %d channel '%s' payload '%s' payload length %d\n",
             i, n->relname, n->extra, (int) strlen(n->extra));
      printf("=   be_pid is this connection's backend: %s\n",
             tf(n->be_pid == PQbackendPID(c)));
  }
  /* drain every notification libpq is already holding */
  static int
  drain_notifies(PGconn *c, int from)
  {
      PGnotify *n;
      int i = from;
      while ((n = PQnotifies(c)) != NULL)
      {
          show_notify(c, n, ++i);
          PQfreeNotify(n);
      }
      return i;
  }
  static int
  do_notice(const char *info)
  {
      PGconn *c = open_conn(info);
      printf("= three messages with the default processor, which writes to stderr\n");
      fflush(stdout);
      run(c, "do $$ begin raise info 'an info'; raise notice 'a notice'; raise warning 'a warning'; end $$");
      fflush(stderr);
      printf("= notices our own code saw: %d\n", notice_count);
      printf("= the same three with a processor of our own\n");
      PQsetNoticeProcessor(c, my_processor, NULL);
      run(c, "do $$ begin raise info 'an info'; raise notice 'a notice'; raise warning 'a warning'; end $$");
      printf("= notices our own code saw: %d\n", notice_count);
      printf("= a notice with a detail and a hint\n");
      run(c, "do $$ begin raise notice 'the primary message' using detail = 'the detail line', hint = 'the hint line'; end $$");
      printf("= a statement that errors is not a notice\n");
      run(c, "select nosuch from nosuch");
      printf("= notices our own code saw: %d\n", notice_count);
      PQfinish(c);
      return 0;
  }
  static int
  do_fields(const char *info)
  {
      PGconn *c = open_conn(info);
      PQsetNoticeReceiver(c, my_receiver, NULL);
      run(c, "do $$ begin raise notice 'the primary message' using detail = 'the detail line', hint = 'the hint line'; end $$");
      printf("= notices our own code saw: %d\n", notice_count);
      printf("= a receiver replaces the processor, so nothing went to stderr\n");
      PQfinish(c);
      return 0;
  }
  static int
  do_mincl(const char *info)
  {
      PGconn *c = open_conn(info);
      PQsetNoticeProcessor(c, my_processor, NULL);
      printf("= client_min_messages among the volunteered statuses: %s\n",
             tf(PQparameterStatus(c, "client_min_messages") != NULL));
      one(c, "client_min_messages", "show client_min_messages");
      run(c, "do $$ begin raise notice 'at the default'; end $$");
      printf("= seen %d\n", notice_count);
      run(c, "set client_min_messages = warning");
      run(c, "do $$ begin raise notice 'below the floor'; raise warning 'above it'; end $$");
      printf("= seen %d\n", notice_count);
      run(c, "set client_min_messages = debug1");
      run(c, "do $$ begin raise debug 'under the default'; end $$");
      printf("= seen %d\n", notice_count);
      PQfinish(c);
      return 0;
  }
  static int
  do_listen(const char *info)
  {
      PGconn *c = open_conn(info);
      int n = 0;
      run(c, "listen lab");
      one(c, "listening on", "select pg_listening_channels()");
      printf("= notifying our own connection\n");
      run(c, "notify lab, 'a payload'");
      n = drain_notifies(c, n);
      printf("= notifications read: %d\n", n);
      printf("= a notification with no payload\n");
      run(c, "notify lab");
      n = drain_notifies(c, n);
      printf("= a channel we are not listening on\n");
      run(c, "notify other, 'not for us'");
      n = drain_notifies(c, n);
      printf("= notifications read: %d\n", n);
      printf("= and after an unlisten\n");
      run(c, "unlisten lab");
      one(c, "listening on", "select pg_listening_channels()");
      run(c, "notify lab, 'after unlisten'");
      n = drain_notifies(c, n);
      printf("= notifications read: %d\n", n);
      PQfinish(c);
      return 0;
  }
  static int
  do_noconsume(const char *info)
  {
      PGconn *a = open_conn(info);
      PGconn *b = open_conn(info);
      PGnotify *n;
      PGresult *r;
      int loops = 0;
      run(a, "listen lab");
      run(b, "notify lab, 'queued'");
      printf("= the listener has run nothing since, PQnotifies: %s\n",
             tf(PQnotifies(a) != NULL));
      printf("= PQsocket is a real descriptor: %s\n", tf(PQsocket(a) >= 0));
      while ((n = PQnotifies(a)) == NULL)
      {
          if (PQsocketPoll(PQsocket(a), 1, 0, -1) < 0)
              break;
          if (PQconsumeInput(a) != 1)
              break;
          loops++;
      }
      printf("= after waiting on the socket and consuming input\n");
      if (n != NULL)
      {
          show_notify(a, n, 1);
          PQfreeNotify(n);
      }
      printf("= it took at least one consume: %s\n", tf(loops >= 1));
      run(b, "notify lab, 'again'");
      printf("= or any statement at all will do it\n");
      r = PQexec(a, "select 1");
      PQclear(r);
      printf("= after an unrelated statement, PQnotifies: %s\n",
             tf(PQnotifies(a) != NULL));
      PQfinish(b);
      PQfinish(a);
      return 0;
  }
  static int
  do_intx(const char *info)
  {
      PGconn *a = open_conn(info);
      PGconn *b = open_conn(info);
      int n = 0;
      run(a, "listen lab");
      run(a, "begin");
      run(b, "notify lab, 'sent while the listener is in a transaction'");
      run(a, "select 1");
      PQconsumeInput(a);
      printf("= inside the transaction, notifications read: %d\n", drain_notifies(a, n));
      run(a, "commit");
      PQconsumeInput(a);
      n = drain_notifies(a, n);
      printf("= after the commit, notifications read: %d\n", n);
      PQfinish(b);
      PQfinish(a);
      return 0;
  }
  static int
  do_two(const char *info)
  {
      PGconn *a = open_conn(info);
      PGconn *b = open_conn(info);
      int n = 0;
      run(a, "listen lab");
      printf("= the two connections have different backends: %s\n",
             tf(PQbackendPID(a) != PQbackendPID(b)));
      run(b, "notify lab, 'from the other connection'");
      PQconsumeInput(a);
      while ((n = drain_notifies(a, n)) == 0)
      {
          if (PQsocketPoll(PQsocket(a), 1, 0, -1) < 0)
              break;
          PQconsumeInput(a);
      }
      printf("= notifications read: %d\n", n);
      printf("= the sender was not us, so be_pid is the other backend\n");
      PQfinish(b);
      PQfinish(a);
      return 0;
  }
  static int
  do_collapse(const char *info)
  {
      PGconn *c = open_conn(info);
      int n = 0;
      run(c, "listen lab");
      run(c, "begin");
      run(c, "notify lab, 'same'");
      run(c, "notify lab, 'same'");
      run(c, "notify lab, 'same'");
      run(c, "notify lab, 'other'");
      printf("= four notify statements in one transaction, none delivered yet\n");
      PQconsumeInput(c);
      printf("= notifications read so far: %d\n", drain_notifies(c, n));
      run(c, "commit");
      PQconsumeInput(c);
      n = drain_notifies(c, n);
      printf("= after the commit, notifications read: %d\n", n);
      run(c, "begin");
      run(c, "notify lab, 'rolled back'");
      run(c, "rollback");
      PQconsumeInput(c);
      n = drain_notifies(c, n);
      printf("= after the rollback, notifications read: %d\n", n);
      PQfinish(c);
      return 0;
  }
  /* send a statement, cancel it, read the error */
  static void
  read_cancelled(PGconn *c, const char *tag)
  {
      PGresult *r;
      int results = 0;
      while ((r = PQgetResult(c)) != NULL)
      {
          results++;
          printf("= %s result %d status %s\n", tag, results, PQresStatus(PQresultStatus(r)));
          if (PQresultStatus(r) == PGRES_FATAL_ERROR)
          {
              printf("= %s   sqlstate %s\n", tag,
                     PQresultErrorField(r, PG_DIAG_SQLSTATE));
              printf("= %s   message %s", tag,
                     PQresultErrorMessage(r));
          }
          PQclear(r);
      }
      printf("= %s results read: %d\n", tag, results);
  }
  static int
  do_cancel(const char *info)
  {
      PGconn *c = open_conn(info);
      PGcancelConn *cc;
      printf("= PQsendQuery returned %d\n", PQsendQuery(c, "select pg_sleep(30)"));
      cc = PQcancelCreate(c);
      printf("= PQcancelCreate gave an object: %s\n", tf(cc != NULL));
      printf("= PQcancelStatus before starting: %s\n", conn_name(PQcancelStatus(cc)));
      printf("= PQcancelSocket before starting: %s\n", tf(PQcancelSocket(cc) >= 0));
      printf("= PQcancelBlocking returned %d\n", PQcancelBlocking(cc));
      printf("= PQcancelStatus after: %s\n", conn_name(PQcancelStatus(cc)));
      printf("= PQcancelSocket after: %s\n", tf(PQcancelSocket(cc) >= 0));
      printf("= PQcancelErrorMessage is empty: %s\n",
             tf(PQcancelErrorMessage(cc)[0] == '\0'));
      PQcancelFinish(cc);
      read_cancelled(c, "cancel");
      printf("= the connection is still usable: %s\n",
             conn_name(PQstatus(c)));
      printf("= transaction status %s\n",
             PQtransactionStatus(c) == PQTRANS_IDLE ? "PQTRANS_IDLE" : "not idle");
      PQfinish(c);
      return 0;
  }
  static int
  do_cancelpoll(const char *info)
  {
      PGconn *c = open_conn(info);
      PGcancelConn *cc;
      PostgresPollingStatusType p;
      char seen[8][40];
      int nseen = 0;
      int i;
      int loops = 0;
      PQsendQuery(c, "select pg_sleep(30)");
      cc = PQcancelCreate(c);
      printf("= PQcancelStart returned %d\n", PQcancelStart(cc));
      printf("= PQcancelStatus after the start: %s\n", conn_name(PQcancelStatus(cc)));
      for (;;)
      {
          p = PQcancelPoll(cc);
          loops++;
          for (i = 0; i < nseen; i++)
              if (strcmp(seen[i], polling_name(p)) == 0)
                  break;
          if (i == nseen && nseen < 8)
              snprintf(seen[nseen++], sizeof(seen[0]), "%s", polling_name(p));
          if (p == PGRES_POLLING_OK || p == PGRES_POLLING_FAILED)
              break;
          if (PQsocketPoll(PQcancelSocket(cc),
                           p == PGRES_POLLING_READING,
                           p == PGRES_POLLING_WRITING, -1) < 0)
              break;
      }
      printf("= poll answers in order of first appearance:");
      for (i = 0; i < nseen; i++)
          printf(" %s", seen[i]);
      printf("\n");
      printf("= it took at least one poll: %s\n", tf(loops >= 1));
      printf("= PQcancelStatus at the end: %s\n", conn_name(PQcancelStatus(cc)));
      PQcancelFinish(cc);
      read_cancelled(c, "poll");
      PQfinish(c);
      return 0;
  }
  static int
  do_cancelold(const char *info)
  {
      PGconn *c = open_conn(info);
      PGcancel *old;
      char errbuf[256];
      PQsendQuery(c, "select pg_sleep(30)");
      old = PQgetCancel(c);
      printf("= PQgetCancel gave an object: %s\n", tf(old != NULL));
      errbuf[0] = '\0';
      printf("= PQcancel returned %d\n", PQcancel(old, errbuf, sizeof(errbuf)));
      printf("= its error buffer is empty: %s\n", tf(errbuf[0] == '\0'));
      PQfreeCancel(old);
      read_cancelled(c, "old");
      PQfinish(c);
      return 0;
  }
  static int
  do_cancelidle(const char *info)
  {
      PGconn *c = open_conn(info);
      PGcancelConn *cc;
      PGresult *r;
      printf("= nothing is running on this connection\n");
      printf("= transaction status %s\n",
             PQtransactionStatus(c) == PQTRANS_IDLE ? "PQTRANS_IDLE" : "not idle");
      cc = PQcancelCreate(c);
      printf("= PQcancelBlocking returned %d\n", PQcancelBlocking(cc));
      printf("= PQcancelErrorMessage is empty: %s\n",
             tf(PQcancelErrorMessage(cc)[0] == '\0'));
      PQcancelFinish(cc);
      r = PQexec(c, "select 42 as still_works");
      printf("= the next statement returned %s with value %s\n",
             PQresStatus(PQresultStatus(r)), PQgetvalue(r, 0, 0));
      PQclear(r);
      PQfinish(c);
      return 0;
  }
  static int
  do_reset(const char *info)
  {
      PGconn *c = open_conn(info);
      PGcancelConn *cc;
      cc = PQcancelCreate(c);
      PQsendQuery(c, "select pg_sleep(30)");
      printf("= first cancel returned %d\n", PQcancelBlocking(cc));
      read_cancelled(c, "first");
      printf("= PQcancelStatus before the reset: %s\n", conn_name(PQcancelStatus(cc)));
      PQcancelReset(cc);
      printf("= PQcancelStatus after the reset: %s\n", conn_name(PQcancelStatus(cc)));
      PQsendQuery(c, "select pg_sleep(30)");
      printf("= second cancel on the same object returned %d\n", PQcancelBlocking(cc));
      read_cancelled(c, "second");
      PQcancelFinish(cc);
      PQfinish(c);
      return 0;
  }
  static int
  do_sqlcancel(const char *info)
  {
      PGconn *a = open_conn(info);
      PGconn *b = open_conn(info);
      char sql[128];
      PQsendQuery(a, "select pg_sleep(30)");
      snprintf(sql, sizeof(sql), "select pg_cancel_backend(%d)", PQbackendPID(a));
      one(b, "pg_cancel_backend answered", sql);
      read_cancelled(a, "cancel");
      printf("= the connection is still usable: %s\n", conn_name(PQstatus(a)));
      PQsendQuery(a, "select pg_sleep(30)");
      snprintf(sql, sizeof(sql), "select pg_terminate_backend(%d)", PQbackendPID(a));
      one(b, "pg_terminate_backend answered", sql);
      read_cancelled(a, "terminate");
      printf("= the connection afterwards: %s\n", conn_name(PQstatus(a)));
      printf("= its error message: %s", PQerrorMessage(a));
      PQfinish(b);
      PQfinish(a);
      return 0;
  }
  static int
  do_trace(const char *info, const char *path)
  {
      PGconn *c = open_conn(info);
      FILE *f = fopen(path, "w");
      int n = 0;
      if (f == NULL)
      {
          fprintf(stderr, "cannot write %s\n", path);
          return 1;
      }
      PQtrace(c, f);
      PQsetTraceFlags(c, PQTRACE_SUPPRESS_TIMESTAMPS | PQTRACE_REGRESS_MODE);
      run(c, "listen lab");
      run(c, "do $$ begin raise notice 'a traced notice'; end $$");
      run(c, "notify lab, 'a traced payload'");
      n = drain_notifies(c, n);
      printf("= notifications read: %d\n", n);
      PQuntrace(c);
      fclose(f);
      printf("= the trace is in %s\n", path);
      PQfinish(c);
      return 0;
  }
  static int
  do_timeout(const char *info)
  {
      PGconn *c = open_conn(info);
      PGresult *r;
      run(c, "set statement_timeout = '300ms'");
      r = PQexec(c, "select pg_sleep(30)");
      printf("= status %s\n", PQresStatus(PQresultStatus(r)));
      printf("= sqlstate %s\n", PQresultErrorField(r, PG_DIAG_SQLSTATE));
      printf("= message %s", PQresultErrorMessage(r));
      PQclear(r);
      printf("= the connection is still usable: %s\n", conn_name(PQstatus(c)));
      run(c, "set statement_timeout = 0");
      r = PQexec(c, "select 1 as fine");
      printf("= the next statement returned %s\n", PQresStatus(PQresultStatus(r)));
      PQclear(r);
      PQfinish(c);
      return 0;
  }
  int
  main(int argc, char **argv)
  {
      const char *mode;
      if (argc < 2)
      {
          fprintf(stderr, "usage: nt <mode> [args]\n");
          return 2;
      }
      mode = argv[1];
      if (strcmp(mode, "version") == 0)
      {
          printf("= PQlibVersion %d\n", PQlibVersion());
          return 0;
      }
      if (argc < 3)
      {
          fprintf(stderr, "usage: nt %s <conninfo>\n", mode);
          return 2;
      }
      if (strcmp(mode, "notice") == 0)
          return do_notice(argv[2]);
      if (strcmp(mode, "fields") == 0)
          return do_fields(argv[2]);
      if (strcmp(mode, "mincl") == 0)
          return do_mincl(argv[2]);
      if (strcmp(mode, "listen") == 0)
          return do_listen(argv[2]);
      if (strcmp(mode, "noconsume") == 0)
          return do_noconsume(argv[2]);
      if (strcmp(mode, "intx") == 0)
          return do_intx(argv[2]);
      if (strcmp(mode, "two") == 0)
          return do_two(argv[2]);
      if (strcmp(mode, "collapse") == 0)
          return do_collapse(argv[2]);
      if (strcmp(mode, "cancel") == 0)
          return do_cancel(argv[2]);
      if (strcmp(mode, "cancelpoll") == 0)
          return do_cancelpoll(argv[2]);
      if (strcmp(mode, "cancelold") == 0)
          return do_cancelold(argv[2]);
      if (strcmp(mode, "cancelidle") == 0)
          return do_cancelidle(argv[2]);
      if (strcmp(mode, "reset") == 0)
          return do_reset(argv[2]);
      if (strcmp(mode, "trace") == 0)
      {
          if (argc < 4)
          {
              fprintf(stderr, "usage: nt trace <conninfo> <path>\n");
              return 2;
          }
          return do_trace(argv[2], argv[3]);
      }
      if (strcmp(mode, "sqlcancel") == 0)
          return do_sqlcancel(argv[2]);
      if (strcmp(mode, "timeout") == 0)
          return do_timeout(argv[2]);
      fprintf(stderr, "unknown mode %s\n", mode);
      return 2;
  }
  CEOF
goal: |
  Build the program, read a notice two ways, move the floor, and trace a connection.
  
  Write four files in this folder.
  
  In `notice.txt`: the compile line, the port, the library version, the whole of what
  `notice` reports, and the whole of what `fields` reports.
  
  In `floor.txt`: the whole of what `mincl` reports; then the three severities as psql
  prints them, the same at a floor of `warning`, and the four lines a raised exception
  prints at verbose verbosity with the location line left out.
  
  In `header.txt`: the program's own list of modes out of the comment at the top of its
  source, the header lines for the two notice typedefs and the two setters, and the
  `PGnotify` struct.
  
  In `trace.txt`: what `trace` reports, then the trace's line count and its frontend,
  backend and cancel line counts, and then the trace itself.
hints:
  - 'A notice is written to standard error by libpq until a program takes it over, so `notice` needs `2>&1` to land in a file.'
  - 'The two notice typedefs and the two setters all match one grep for `PQnoticeReceiver` and `PQnoticeProcessor`.'
  - 'The header file is at `/usr/include/postgresql/libpq-fe.h`; its tabs come out tidier through `expand -t 4`.'
  - 'A psql function body can be an ordinary SQL string with doubled quotes inside it, which avoids dollar quoting in the shell.'
solution: |
  cd /home/learner/lab/nt-t1
  W=/home/learner/lab/nt-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 6148" "unix_socket_directories = '$W'" "listen_addresses = '127.0.0.1'" "log_line_prefix = ''" "autovacuum = off" "log_statement = 'all'" "log_connections = 'all'" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 6148 -d postgres -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 6148 -d postgres"
  C="host=127.0.0.1 port=6148 dbname=postgres user=learner sslmode=disable"
  gcc -O2 -Wall -o nt nt.c -I"$(pg_config --includedir)" -lpq && echo "compiled with no warnings" >> notice.txt
  $Q -q -c "create function say_three() returns void language plpgsql as 'begin raise info ''an info''; raise notice ''a notice''; raise warning ''a warning''; end'"
  $Q -q -c "create function say_error() returns void language plpgsql as 'begin raise exception ''a raised error'' using errcode = ''22023'', detail = ''the detail'', hint = ''the hint''; end'"
  $Q -tAc "select current_setting('port') as the_port" >> notice.txt
  ./nt version >> notice.txt
  ./nt notice "$C" >> notice.txt 2>&1
  ./nt fields "$C" >> notice.txt
  ./nt mincl "$C" >> floor.txt
  $Q -c "select say_three()" >> floor.txt 2>&1
  $Q -c "set client_min_messages = warning" -c "select say_three()" >> floor.txt 2>&1
  $Q -v ON_ERROR_STOP=0 -c "\set VERBOSITY verbose" -c "select say_error()" 2>&1 | grep -v "^LOCATION" >> floor.txt
  grep -E "^ \\*   [a-z]" nt.c | sed -E "s/^ \\*   //" >> header.txt
  grep -n "PQnoticeReceiver\\|PQnoticeProcessor" /usr/include/postgresql/libpq-fe.h | sed -E "s/[[:space:]]+/ /g" >> header.txt
  sed -n "/typedef struct pgNotify/,/} PGnotify;/p" /usr/include/postgresql/libpq-fe.h | expand -t 4 >> header.txt
  ./nt trace "$C" tr.txt >> trace.txt
  echo "trace lines: $(grep -c "" tr.txt)" >> trace.txt
  echo "F lines: $(grep -c "^F" tr.txt)" >> trace.txt
  echo "B lines: $(grep -c "^B" tr.txt)" >> trace.txt
  echo "lines mentioning a cancel: $(grep -ci cancel tr.txt)" >> trace.txt
  cat tr.txt >> trace.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "a notice two ways"
    run: cd /home/learner/lab/nt-t1 && test -s notice.txt && cat notice.txt
    expect: |
      compiled with no warnings
      6148
      = PQlibVersion 180006
      = three messages with the default processor, which writes to stderr
      INFO:  an info
      NOTICE:  a notice
      WARNING:  a warning
      = notices our own code saw: 0
      = the same three with a processor of our own
      = processor got 15 bytes: INFO:  an info
      = processor got 18 bytes: NOTICE:  a notice
      = processor got 20 bytes: WARNING:  a warning
      = notices our own code saw: 3
      = a notice with a detail and a hint
      = processor got 75 bytes: NOTICE:  the primary message
      DETAIL:  the detail line
      HINT:  the hint line
      = a statement that errors is not a notice
      = select nosuch from nosuch failed: ERROR:  relation "nosuch" does not exist
      LINE 1: select nosuch from nosuch
                                 ^
      = notices our own code saw: 4
      = receiver status PGRES_NONFATAL_ERROR
      =   severity NOTICE
      =   severity_nonlocalized NOTICE
      =   sqlstate 00000
      =   message the primary message
      =   detail the detail line
      =   hint the hint line
      =   context PL/pgSQL function inline_code_block line 1 at RAISE
      =   whole message NOTICE:  the primary message
      DETAIL:  the detail line
      HINT:  the hint line
      = notices our own code saw: 1
      = a receiver replaces the processor, so nothing went to stderr
  - name: "the floor a notice clears"
    run: cd /home/learner/lab/nt-t1 && test -s floor.txt && cat floor.txt
    expect: |
      = client_min_messages among the volunteered statuses: no
      = client_min_messages: notice
      = processor got 24 bytes: NOTICE:  at the default
      = seen 1
      = processor got 19 bytes: WARNING:  above it
      = seen 2
      = processor got 69 bytes: LOG:  statement: do $$ begin raise debug 'under the default'; end $$
      = processor got 26 bytes: DEBUG:  under the default
      = seen 4
      INFO:  an info
      NOTICE:  a notice
      WARNING:  a warning
       say_three 
      -----------
       
      (1 row)
      
      SET
      INFO:  an info
      WARNING:  a warning
       say_three 
      -----------
       
      (1 row)
      
      ERROR:  22023: a raised error
      DETAIL:  the detail
      HINT:  the hint
      CONTEXT:  PL/pgSQL function say_error() line 1 at RAISE
  - name: "the modes and the header"
    run: cd /home/learner/lab/nt-t1 && test -s header.txt && cat header.txt
    expect: |
      version
      notice     <conninfo>
      fields     <conninfo>
      mincl      <conninfo>
      listen     <conninfo>
      noconsume  <conninfo>
      intx       <conninfo>
      two        <conninfo>
      collapse   <conninfo>
      cancel     <conninfo>
      cancelpoll <conninfo>
      cancelold  <conninfo>
      cancelidle <conninfo>
      reset      <conninfo>
      sqlcancel  <conninfo>
      trace      <conninfo> <path>
      timeout    <conninfo>
      241:typedef void (*PQnoticeReceiver) (void *arg, const PGresult *res);
      242:typedef void (*PQnoticeProcessor) (void *arg, const char *message);
      454:extern PQnoticeReceiver PQsetNoticeReceiver(PGconn *conn,
      455: PQnoticeReceiver proc,
      457:extern PQnoticeProcessor PQsetNoticeProcessor(PGconn *conn,
      458: PQnoticeProcessor proc,
      typedef struct pgNotify
      {
          char       *relname;        /* notification condition name */
          int         be_pid;         /* process ID of notifying server process */
          char       *extra;          /* notification parameter */
          /* Fields below here are private to libpq; apps should not use 'em */
          struct pgNotify *next;      /* list link */
      } PGnotify;
  - name: "all of it on one connection"
    run: cd /home/learner/lab/nt-t1 && test -s trace.txt && cat trace.txt
    expect: |
      = notification 1 channel 'lab' payload 'a traced payload' payload length 16
      =   be_pid is this connection's backend: yes
      = notifications read: 1
      = the trace is in tr.txt
      trace lines: 11
      F lines: 3
      B lines: 8
      lines mentioning a cancel: 0
      F	15	Query	 "listen lab"
      B	11	CommandComplete	 "LISTEN"
      B	5	ReadyForQuery	 I
      F	55	Query	 "do $$ begin raise notice 'a traced notice'; end $$"
      B	NN	NoticeResponse	 S "NOTICE" V "NOTICE" C "00000" M "a traced notice" W "PL/pgSQL function inline_code_block line 1 at RAISE" F "SSSS" L "SSSS" R "SSSS" \x00
      B	7	CommandComplete	 "DO"
      B	5	ReadyForQuery	 I
      F	35	Query	 "notify lab, 'a traced payload'"
      B	11	CommandComplete	 "NOTIFY"
      B	29	NotificationResponse	 NNNN "lab" "a traced payload"
      B	5	ReadyForQuery	 I
```

```task
id: p-nt-listening-and-notifying
title: "Listening and notifying"
folder: /home/learner/lab/nt-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/nt-t2
  cd /home/learner/lab/nt-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f listen.txt wait.txt commit.txt limits.txt nt initdb.log lab.log tr.txt kq.txt pg.out pg.err
  cat > nt.c <<'CEOF'
  /*
   * nt.c -- notices, notifications and cancellation with libpq.
   *
   * Build: gcc -O2 -Wall -o nt nt.c -I"$(pg_config --includedir)" -lpq
   *
   * Modes:
   *   version
   *   notice     <conninfo>
   *   fields     <conninfo>
   *   mincl      <conninfo>
   *   listen     <conninfo>
   *   noconsume  <conninfo>
   *   intx       <conninfo>
   *   two        <conninfo>
   *   collapse   <conninfo>
   *   cancel     <conninfo>
   *   cancelpoll <conninfo>
   *   cancelold  <conninfo>
   *   cancelidle <conninfo>
   *   reset      <conninfo>
   *   sqlcancel  <conninfo>
   *   trace      <conninfo> <path>
   *   timeout    <conninfo>
   */
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>
  #include <libpq-fe.h>
  static int notice_count;
  static const char *
  tf(int b)
  {
      return b ? "yes" : "no";
  }
  static const char *
  conn_name(ConnStatusType s)
  {
      switch (s)
      {
          case CONNECTION_OK: return "CONNECTION_OK";
          case CONNECTION_BAD: return "CONNECTION_BAD";
          case CONNECTION_STARTED: return "CONNECTION_STARTED";
          case CONNECTION_MADE: return "CONNECTION_MADE";
          case CONNECTION_AWAITING_RESPONSE: return "CONNECTION_AWAITING_RESPONSE";
          case CONNECTION_AUTH_OK: return "CONNECTION_AUTH_OK";
          case CONNECTION_SSL_STARTUP: return "CONNECTION_SSL_STARTUP";
          case CONNECTION_NEEDED: return "CONNECTION_NEEDED";
          case CONNECTION_CHECK_WRITABLE: return "CONNECTION_CHECK_WRITABLE";
          case CONNECTION_CONSUME: return "CONNECTION_CONSUME";
          case CONNECTION_GSS_STARTUP: return "CONNECTION_GSS_STARTUP";
          case CONNECTION_CHECK_TARGET: return "CONNECTION_CHECK_TARGET";
          case CONNECTION_CHECK_STANDBY: return "CONNECTION_CHECK_STANDBY";
          case CONNECTION_ALLOCATED: return "CONNECTION_ALLOCATED";
          case CONNECTION_AUTHENTICATING: return "CONNECTION_AUTHENTICATING";
          default: return "other";
      }
  }
  static const char *
  polling_name(PostgresPollingStatusType s)
  {
      switch (s)
      {
          case PGRES_POLLING_FAILED: return "PGRES_POLLING_FAILED";
          case PGRES_POLLING_READING: return "PGRES_POLLING_READING";
          case PGRES_POLLING_WRITING: return "PGRES_POLLING_WRITING";
          case PGRES_POLLING_OK: return "PGRES_POLLING_OK";
          default: return "PGRES_POLLING_ACTIVE";
      }
  }
  /* a notice processor: one string, already rendered by libpq */
  static void
  my_processor(void *arg, const char *message)
  {
      (void) arg;
      notice_count++;
      printf("= processor got %d bytes: %s", (int) strlen(message), message);
  }
  /* a notice receiver: the whole PGresult, nothing rendered yet */
  static void
  my_receiver(void *arg, const PGresult *res)
  {
      const char *f;
      (void) arg;
      notice_count++;
      printf("= receiver status %s\n", PQresStatus(PQresultStatus(res)));
      f = PQresultErrorField(res, PG_DIAG_SEVERITY);
      printf("=   severity %s\n", f ? f : "(null)");
      f = PQresultErrorField(res, PG_DIAG_SEVERITY_NONLOCALIZED);
      printf("=   severity_nonlocalized %s\n", f ? f : "(null)");
      f = PQresultErrorField(res, PG_DIAG_SQLSTATE);
      printf("=   sqlstate %s\n", f ? f : "(null)");
      f = PQresultErrorField(res, PG_DIAG_MESSAGE_PRIMARY);
      printf("=   message %s\n", f ? f : "(null)");
      f = PQresultErrorField(res, PG_DIAG_MESSAGE_DETAIL);
      printf("=   detail %s\n", f ? f : "(null)");
      f = PQresultErrorField(res, PG_DIAG_MESSAGE_HINT);
      printf("=   hint %s\n", f ? f : "(null)");
      f = PQresultErrorField(res, PG_DIAG_CONTEXT);
      printf("=   context %s\n", f ? f : "(null)");
      printf("=   whole message %s", PQresultErrorMessage(res));
  }
  static PGconn *
  open_conn(const char *info)
  {
      PGconn *c = PQconnectdb(info);
      if (PQstatus(c) != CONNECTION_OK)
      {
          fprintf(stderr, "connect failed: %s", PQerrorMessage(c));
          PQfinish(c);
          exit(1);
      }
      return c;
  }
  static void
  run(PGconn *c, const char *sql)
  {
      PGresult *r = PQexec(c, sql);
      if (PQresultStatus(r) != PGRES_COMMAND_OK &&
          PQresultStatus(r) != PGRES_TUPLES_OK)
          printf("= %s failed: %s", sql, PQerrorMessage(c));
      PQclear(r);
  }
  /* print one scalar, or the word none when the query returned no row */
  static void
  one(PGconn *c, const char *tag, const char *sql)
  {
      PGresult *r = PQexec(c, sql);
      if (PQresultStatus(r) != PGRES_TUPLES_OK)
          printf("= %s failed: %s", tag, PQerrorMessage(c));
      else if (PQntuples(r) == 0)
          printf("= %s: no rows\n", tag);
      else
          printf("= %s: %s\n", tag, PQgetvalue(r, 0, 0));
      PQclear(r);
  }
  /* print one notification, with the sending pid compared rather than printed */
  static void
  show_notify(PGconn *c, PGnotify *n, int i)
  {
      printf("= notification %d channel '%s' payload '%s' payload length %d\n",
             i, n->relname, n->extra, (int) strlen(n->extra));
      printf("=   be_pid is this connection's backend: %s\n",
             tf(n->be_pid == PQbackendPID(c)));
  }
  /* drain every notification libpq is already holding */
  static int
  drain_notifies(PGconn *c, int from)
  {
      PGnotify *n;
      int i = from;
      while ((n = PQnotifies(c)) != NULL)
      {
          show_notify(c, n, ++i);
          PQfreeNotify(n);
      }
      return i;
  }
  static int
  do_notice(const char *info)
  {
      PGconn *c = open_conn(info);
      printf("= three messages with the default processor, which writes to stderr\n");
      fflush(stdout);
      run(c, "do $$ begin raise info 'an info'; raise notice 'a notice'; raise warning 'a warning'; end $$");
      fflush(stderr);
      printf("= notices our own code saw: %d\n", notice_count);
      printf("= the same three with a processor of our own\n");
      PQsetNoticeProcessor(c, my_processor, NULL);
      run(c, "do $$ begin raise info 'an info'; raise notice 'a notice'; raise warning 'a warning'; end $$");
      printf("= notices our own code saw: %d\n", notice_count);
      printf("= a notice with a detail and a hint\n");
      run(c, "do $$ begin raise notice 'the primary message' using detail = 'the detail line', hint = 'the hint line'; end $$");
      printf("= a statement that errors is not a notice\n");
      run(c, "select nosuch from nosuch");
      printf("= notices our own code saw: %d\n", notice_count);
      PQfinish(c);
      return 0;
  }
  static int
  do_fields(const char *info)
  {
      PGconn *c = open_conn(info);
      PQsetNoticeReceiver(c, my_receiver, NULL);
      run(c, "do $$ begin raise notice 'the primary message' using detail = 'the detail line', hint = 'the hint line'; end $$");
      printf("= notices our own code saw: %d\n", notice_count);
      printf("= a receiver replaces the processor, so nothing went to stderr\n");
      PQfinish(c);
      return 0;
  }
  static int
  do_mincl(const char *info)
  {
      PGconn *c = open_conn(info);
      PQsetNoticeProcessor(c, my_processor, NULL);
      printf("= client_min_messages among the volunteered statuses: %s\n",
             tf(PQparameterStatus(c, "client_min_messages") != NULL));
      one(c, "client_min_messages", "show client_min_messages");
      run(c, "do $$ begin raise notice 'at the default'; end $$");
      printf("= seen %d\n", notice_count);
      run(c, "set client_min_messages = warning");
      run(c, "do $$ begin raise notice 'below the floor'; raise warning 'above it'; end $$");
      printf("= seen %d\n", notice_count);
      run(c, "set client_min_messages = debug1");
      run(c, "do $$ begin raise debug 'under the default'; end $$");
      printf("= seen %d\n", notice_count);
      PQfinish(c);
      return 0;
  }
  static int
  do_listen(const char *info)
  {
      PGconn *c = open_conn(info);
      int n = 0;
      run(c, "listen lab");
      one(c, "listening on", "select pg_listening_channels()");
      printf("= notifying our own connection\n");
      run(c, "notify lab, 'a payload'");
      n = drain_notifies(c, n);
      printf("= notifications read: %d\n", n);
      printf("= a notification with no payload\n");
      run(c, "notify lab");
      n = drain_notifies(c, n);
      printf("= a channel we are not listening on\n");
      run(c, "notify other, 'not for us'");
      n = drain_notifies(c, n);
      printf("= notifications read: %d\n", n);
      printf("= and after an unlisten\n");
      run(c, "unlisten lab");
      one(c, "listening on", "select pg_listening_channels()");
      run(c, "notify lab, 'after unlisten'");
      n = drain_notifies(c, n);
      printf("= notifications read: %d\n", n);
      PQfinish(c);
      return 0;
  }
  static int
  do_noconsume(const char *info)
  {
      PGconn *a = open_conn(info);
      PGconn *b = open_conn(info);
      PGnotify *n;
      PGresult *r;
      int loops = 0;
      run(a, "listen lab");
      run(b, "notify lab, 'queued'");
      printf("= the listener has run nothing since, PQnotifies: %s\n",
             tf(PQnotifies(a) != NULL));
      printf("= PQsocket is a real descriptor: %s\n", tf(PQsocket(a) >= 0));
      while ((n = PQnotifies(a)) == NULL)
      {
          if (PQsocketPoll(PQsocket(a), 1, 0, -1) < 0)
              break;
          if (PQconsumeInput(a) != 1)
              break;
          loops++;
      }
      printf("= after waiting on the socket and consuming input\n");
      if (n != NULL)
      {
          show_notify(a, n, 1);
          PQfreeNotify(n);
      }
      printf("= it took at least one consume: %s\n", tf(loops >= 1));
      run(b, "notify lab, 'again'");
      printf("= or any statement at all will do it\n");
      r = PQexec(a, "select 1");
      PQclear(r);
      printf("= after an unrelated statement, PQnotifies: %s\n",
             tf(PQnotifies(a) != NULL));
      PQfinish(b);
      PQfinish(a);
      return 0;
  }
  static int
  do_intx(const char *info)
  {
      PGconn *a = open_conn(info);
      PGconn *b = open_conn(info);
      int n = 0;
      run(a, "listen lab");
      run(a, "begin");
      run(b, "notify lab, 'sent while the listener is in a transaction'");
      run(a, "select 1");
      PQconsumeInput(a);
      printf("= inside the transaction, notifications read: %d\n", drain_notifies(a, n));
      run(a, "commit");
      PQconsumeInput(a);
      n = drain_notifies(a, n);
      printf("= after the commit, notifications read: %d\n", n);
      PQfinish(b);
      PQfinish(a);
      return 0;
  }
  static int
  do_two(const char *info)
  {
      PGconn *a = open_conn(info);
      PGconn *b = open_conn(info);
      int n = 0;
      run(a, "listen lab");
      printf("= the two connections have different backends: %s\n",
             tf(PQbackendPID(a) != PQbackendPID(b)));
      run(b, "notify lab, 'from the other connection'");
      PQconsumeInput(a);
      while ((n = drain_notifies(a, n)) == 0)
      {
          if (PQsocketPoll(PQsocket(a), 1, 0, -1) < 0)
              break;
          PQconsumeInput(a);
      }
      printf("= notifications read: %d\n", n);
      printf("= the sender was not us, so be_pid is the other backend\n");
      PQfinish(b);
      PQfinish(a);
      return 0;
  }
  static int
  do_collapse(const char *info)
  {
      PGconn *c = open_conn(info);
      int n = 0;
      run(c, "listen lab");
      run(c, "begin");
      run(c, "notify lab, 'same'");
      run(c, "notify lab, 'same'");
      run(c, "notify lab, 'same'");
      run(c, "notify lab, 'other'");
      printf("= four notify statements in one transaction, none delivered yet\n");
      PQconsumeInput(c);
      printf("= notifications read so far: %d\n", drain_notifies(c, n));
      run(c, "commit");
      PQconsumeInput(c);
      n = drain_notifies(c, n);
      printf("= after the commit, notifications read: %d\n", n);
      run(c, "begin");
      run(c, "notify lab, 'rolled back'");
      run(c, "rollback");
      PQconsumeInput(c);
      n = drain_notifies(c, n);
      printf("= after the rollback, notifications read: %d\n", n);
      PQfinish(c);
      return 0;
  }
  /* send a statement, cancel it, read the error */
  static void
  read_cancelled(PGconn *c, const char *tag)
  {
      PGresult *r;
      int results = 0;
      while ((r = PQgetResult(c)) != NULL)
      {
          results++;
          printf("= %s result %d status %s\n", tag, results, PQresStatus(PQresultStatus(r)));
          if (PQresultStatus(r) == PGRES_FATAL_ERROR)
          {
              printf("= %s   sqlstate %s\n", tag,
                     PQresultErrorField(r, PG_DIAG_SQLSTATE));
              printf("= %s   message %s", tag,
                     PQresultErrorMessage(r));
          }
          PQclear(r);
      }
      printf("= %s results read: %d\n", tag, results);
  }
  static int
  do_cancel(const char *info)
  {
      PGconn *c = open_conn(info);
      PGcancelConn *cc;
      printf("= PQsendQuery returned %d\n", PQsendQuery(c, "select pg_sleep(30)"));
      cc = PQcancelCreate(c);
      printf("= PQcancelCreate gave an object: %s\n", tf(cc != NULL));
      printf("= PQcancelStatus before starting: %s\n", conn_name(PQcancelStatus(cc)));
      printf("= PQcancelSocket before starting: %s\n", tf(PQcancelSocket(cc) >= 0));
      printf("= PQcancelBlocking returned %d\n", PQcancelBlocking(cc));
      printf("= PQcancelStatus after: %s\n", conn_name(PQcancelStatus(cc)));
      printf("= PQcancelSocket after: %s\n", tf(PQcancelSocket(cc) >= 0));
      printf("= PQcancelErrorMessage is empty: %s\n",
             tf(PQcancelErrorMessage(cc)[0] == '\0'));
      PQcancelFinish(cc);
      read_cancelled(c, "cancel");
      printf("= the connection is still usable: %s\n",
             conn_name(PQstatus(c)));
      printf("= transaction status %s\n",
             PQtransactionStatus(c) == PQTRANS_IDLE ? "PQTRANS_IDLE" : "not idle");
      PQfinish(c);
      return 0;
  }
  static int
  do_cancelpoll(const char *info)
  {
      PGconn *c = open_conn(info);
      PGcancelConn *cc;
      PostgresPollingStatusType p;
      char seen[8][40];
      int nseen = 0;
      int i;
      int loops = 0;
      PQsendQuery(c, "select pg_sleep(30)");
      cc = PQcancelCreate(c);
      printf("= PQcancelStart returned %d\n", PQcancelStart(cc));
      printf("= PQcancelStatus after the start: %s\n", conn_name(PQcancelStatus(cc)));
      for (;;)
      {
          p = PQcancelPoll(cc);
          loops++;
          for (i = 0; i < nseen; i++)
              if (strcmp(seen[i], polling_name(p)) == 0)
                  break;
          if (i == nseen && nseen < 8)
              snprintf(seen[nseen++], sizeof(seen[0]), "%s", polling_name(p));
          if (p == PGRES_POLLING_OK || p == PGRES_POLLING_FAILED)
              break;
          if (PQsocketPoll(PQcancelSocket(cc),
                           p == PGRES_POLLING_READING,
                           p == PGRES_POLLING_WRITING, -1) < 0)
              break;
      }
      printf("= poll answers in order of first appearance:");
      for (i = 0; i < nseen; i++)
          printf(" %s", seen[i]);
      printf("\n");
      printf("= it took at least one poll: %s\n", tf(loops >= 1));
      printf("= PQcancelStatus at the end: %s\n", conn_name(PQcancelStatus(cc)));
      PQcancelFinish(cc);
      read_cancelled(c, "poll");
      PQfinish(c);
      return 0;
  }
  static int
  do_cancelold(const char *info)
  {
      PGconn *c = open_conn(info);
      PGcancel *old;
      char errbuf[256];
      PQsendQuery(c, "select pg_sleep(30)");
      old = PQgetCancel(c);
      printf("= PQgetCancel gave an object: %s\n", tf(old != NULL));
      errbuf[0] = '\0';
      printf("= PQcancel returned %d\n", PQcancel(old, errbuf, sizeof(errbuf)));
      printf("= its error buffer is empty: %s\n", tf(errbuf[0] == '\0'));
      PQfreeCancel(old);
      read_cancelled(c, "old");
      PQfinish(c);
      return 0;
  }
  static int
  do_cancelidle(const char *info)
  {
      PGconn *c = open_conn(info);
      PGcancelConn *cc;
      PGresult *r;
      printf("= nothing is running on this connection\n");
      printf("= transaction status %s\n",
             PQtransactionStatus(c) == PQTRANS_IDLE ? "PQTRANS_IDLE" : "not idle");
      cc = PQcancelCreate(c);
      printf("= PQcancelBlocking returned %d\n", PQcancelBlocking(cc));
      printf("= PQcancelErrorMessage is empty: %s\n",
             tf(PQcancelErrorMessage(cc)[0] == '\0'));
      PQcancelFinish(cc);
      r = PQexec(c, "select 42 as still_works");
      printf("= the next statement returned %s with value %s\n",
             PQresStatus(PQresultStatus(r)), PQgetvalue(r, 0, 0));
      PQclear(r);
      PQfinish(c);
      return 0;
  }
  static int
  do_reset(const char *info)
  {
      PGconn *c = open_conn(info);
      PGcancelConn *cc;
      cc = PQcancelCreate(c);
      PQsendQuery(c, "select pg_sleep(30)");
      printf("= first cancel returned %d\n", PQcancelBlocking(cc));
      read_cancelled(c, "first");
      printf("= PQcancelStatus before the reset: %s\n", conn_name(PQcancelStatus(cc)));
      PQcancelReset(cc);
      printf("= PQcancelStatus after the reset: %s\n", conn_name(PQcancelStatus(cc)));
      PQsendQuery(c, "select pg_sleep(30)");
      printf("= second cancel on the same object returned %d\n", PQcancelBlocking(cc));
      read_cancelled(c, "second");
      PQcancelFinish(cc);
      PQfinish(c);
      return 0;
  }
  static int
  do_sqlcancel(const char *info)
  {
      PGconn *a = open_conn(info);
      PGconn *b = open_conn(info);
      char sql[128];
      PQsendQuery(a, "select pg_sleep(30)");
      snprintf(sql, sizeof(sql), "select pg_cancel_backend(%d)", PQbackendPID(a));
      one(b, "pg_cancel_backend answered", sql);
      read_cancelled(a, "cancel");
      printf("= the connection is still usable: %s\n", conn_name(PQstatus(a)));
      PQsendQuery(a, "select pg_sleep(30)");
      snprintf(sql, sizeof(sql), "select pg_terminate_backend(%d)", PQbackendPID(a));
      one(b, "pg_terminate_backend answered", sql);
      read_cancelled(a, "terminate");
      printf("= the connection afterwards: %s\n", conn_name(PQstatus(a)));
      printf("= its error message: %s", PQerrorMessage(a));
      PQfinish(b);
      PQfinish(a);
      return 0;
  }
  static int
  do_trace(const char *info, const char *path)
  {
      PGconn *c = open_conn(info);
      FILE *f = fopen(path, "w");
      int n = 0;
      if (f == NULL)
      {
          fprintf(stderr, "cannot write %s\n", path);
          return 1;
      }
      PQtrace(c, f);
      PQsetTraceFlags(c, PQTRACE_SUPPRESS_TIMESTAMPS | PQTRACE_REGRESS_MODE);
      run(c, "listen lab");
      run(c, "do $$ begin raise notice 'a traced notice'; end $$");
      run(c, "notify lab, 'a traced payload'");
      n = drain_notifies(c, n);
      printf("= notifications read: %d\n", n);
      PQuntrace(c);
      fclose(f);
      printf("= the trace is in %s\n", path);
      PQfinish(c);
      return 0;
  }
  static int
  do_timeout(const char *info)
  {
      PGconn *c = open_conn(info);
      PGresult *r;
      run(c, "set statement_timeout = '300ms'");
      r = PQexec(c, "select pg_sleep(30)");
      printf("= status %s\n", PQresStatus(PQresultStatus(r)));
      printf("= sqlstate %s\n", PQresultErrorField(r, PG_DIAG_SQLSTATE));
      printf("= message %s", PQresultErrorMessage(r));
      PQclear(r);
      printf("= the connection is still usable: %s\n", conn_name(PQstatus(c)));
      run(c, "set statement_timeout = 0");
      r = PQexec(c, "select 1 as fine");
      printf("= the next statement returned %s\n", PQresStatus(PQresultStatus(r)));
      PQclear(r);
      PQfinish(c);
      return 0;
  }
  int
  main(int argc, char **argv)
  {
      const char *mode;
      if (argc < 2)
      {
          fprintf(stderr, "usage: nt <mode> [args]\n");
          return 2;
      }
      mode = argv[1];
      if (strcmp(mode, "version") == 0)
      {
          printf("= PQlibVersion %d\n", PQlibVersion());
          return 0;
      }
      if (argc < 3)
      {
          fprintf(stderr, "usage: nt %s <conninfo>\n", mode);
          return 2;
      }
      if (strcmp(mode, "notice") == 0)
          return do_notice(argv[2]);
      if (strcmp(mode, "fields") == 0)
          return do_fields(argv[2]);
      if (strcmp(mode, "mincl") == 0)
          return do_mincl(argv[2]);
      if (strcmp(mode, "listen") == 0)
          return do_listen(argv[2]);
      if (strcmp(mode, "noconsume") == 0)
          return do_noconsume(argv[2]);
      if (strcmp(mode, "intx") == 0)
          return do_intx(argv[2]);
      if (strcmp(mode, "two") == 0)
          return do_two(argv[2]);
      if (strcmp(mode, "collapse") == 0)
          return do_collapse(argv[2]);
      if (strcmp(mode, "cancel") == 0)
          return do_cancel(argv[2]);
      if (strcmp(mode, "cancelpoll") == 0)
          return do_cancelpoll(argv[2]);
      if (strcmp(mode, "cancelold") == 0)
          return do_cancelold(argv[2]);
      if (strcmp(mode, "cancelidle") == 0)
          return do_cancelidle(argv[2]);
      if (strcmp(mode, "reset") == 0)
          return do_reset(argv[2]);
      if (strcmp(mode, "trace") == 0)
      {
          if (argc < 4)
          {
              fprintf(stderr, "usage: nt trace <conninfo> <path>\n");
              return 2;
          }
          return do_trace(argv[2], argv[3]);
      }
      if (strcmp(mode, "sqlcancel") == 0)
          return do_sqlcancel(argv[2]);
      if (strcmp(mode, "timeout") == 0)
          return do_timeout(argv[2]);
      fprintf(stderr, "unknown mode %s\n", mode);
      return 2;
  }
  CEOF
goal: |
  Listen, notify, and find out when a notification is and is not delivered.
  
  Write four files in this folder.
  
  In `listen.txt`: the whole of what `listen` reports; then two channels read back from
  `pg_listening_channels()`, what one `unlisten` leaves and what `unlisten *` leaves; then
  one notification sent through `pg_notify` with the process id masked.
  
  In `wait.txt`: the whole of what `noconsume`, `two` and `intx` report, in that order.
  
  In `commit.txt`: the whole of what `collapse` reports; then one notification as psql
  prints it with the process id masked; then a table with a trigger that notifies, with an
  insert of two rows inside a transaction, a statement inside it, the commit and a
  statement after it, all with the process id masked.
  
  In `limits.txt`: the length of the largest payload that goes through, the error one byte
  more gives, a channel name of 63 characters and the error 64 gives, the fraction of the
  notification queue in use, and the setting that sizes it with its value and context.
hints:
  - 'Every notification psql prints names the sending backend, which changes every run, so `sed -E` over `PID [0-9]+` is what makes the file reproduce.'
  - 'A trigger function can be an ordinary SQL string with doubled quotes inside it, and `pg_notify` is the form to use because `NOTIFY` wants a literal channel name.'
  - 'The payload limit is one byte below a round number, and the channel name limit is the identifier length.'
  - 'The function `pg_notify` returns void, so `is null` on its result is false.'
solution: |
  cd /home/learner/lab/nt-t2
  W=/home/learner/lab/nt-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 6149" "unix_socket_directories = '$W'" "listen_addresses = '127.0.0.1'" "log_line_prefix = ''" "autovacuum = off" "log_statement = 'all'" "log_connections = 'all'" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 6149 -d postgres -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 6149 -d postgres"
  C="host=127.0.0.1 port=6149 dbname=postgres user=learner sslmode=disable"
  gcc -O2 -Wall -o nt nt.c -I"$(pg_config --includedir)" -lpq && echo "compiled with no warnings" >> listen.txt
  ./nt listen "$C" >> listen.txt
  $Q -c "listen a" -c "listen b" -c "select pg_listening_channels() as channel" -c "unlisten a" -c "select pg_listening_channels() as channel" -c "unlisten *" -c "select count(*) as channels from pg_listening_channels()" >> listen.txt
  $Q -c "listen fn" -c "select pg_notify('fn', 'through the function')" -c "select 1 as after" 2>&1 | sed -E 's/PID [0-9]+/PID <masked>/' >> listen.txt
  ./nt noconsume "$C" >> wait.txt
  ./nt two "$C" >> wait.txt
  ./nt intx "$C" >> wait.txt
  ./nt collapse "$C" >> commit.txt
  $Q -c "listen chat" -c "notify chat, 'hello from psql'" -c "select 1 as after" 2>&1 | sed -E 's/PID [0-9]+/PID <masked>/' >> commit.txt
  $Q -q -c "create table t (id int primary key, name text)"
  $Q -q -c "create function t_notify() returns trigger language plpgsql as 'begin perform pg_notify(''rows'', tg_op || '' '' || new.id::text); return new; end'"
  $Q -q -c "create trigger t_ins after insert on t for each row execute function t_notify()"
  $Q -c "listen rows" -c "begin" -c "insert into t values (1, 'one'), (2, 'two')" -c "select 1 as inside" -c "commit" -c "select 1 as after" 2>&1 | sed -E 's/PID [0-9]+/PID <masked>/' >> commit.txt
  $Q -tAc "select length(repeat('a',7999)) as payload_length" >> limits.txt
  $Q -v ON_ERROR_STOP=0 -c "select pg_notify('big', repeat('a',8000))" -c "select pg_notify(repeat('n',63), 'x') is null as sixty_three_is_fine" -c "select pg_notify(repeat('n',64), 'x')" >> limits.txt 2>&1
  $Q -tAc "select pg_notification_queue_usage() as in_use" >> limits.txt
  $Q -tAc "select name, setting, context from pg_settings where name = 'max_notify_queue_pages'" >> limits.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "listening, and unlistening"
    run: cd /home/learner/lab/nt-t2 && test -s listen.txt && cat listen.txt
    expect: |
      compiled with no warnings
      = listening on: lab
      = notifying our own connection
      = notification 1 channel 'lab' payload 'a payload' payload length 9
      =   be_pid is this connection's backend: yes
      = notifications read: 1
      = a notification with no payload
      = notification 2 channel 'lab' payload '' payload length 0
      =   be_pid is this connection's backend: yes
      = a channel we are not listening on
      = notifications read: 2
      = and after an unlisten
      = listening on: no rows
      = notifications read: 2
      LISTEN
      LISTEN
       channel 
      ---------
       a
       b
      (2 rows)
      
      UNLISTEN
       channel 
      ---------
       b
      (1 row)
      
      UNLISTEN
       channels 
      ----------
              0
      (1 row)
      
      LISTEN
       pg_notify 
      -----------
       
      (1 row)
      
      Asynchronous notification "fn" with payload "through the function" received from server process with PID <masked>.
       after 
      -------
           1
      (1 row)
  - name: "a notification nobody read"
    run: cd /home/learner/lab/nt-t2 && test -s wait.txt && cat wait.txt
    expect: |
      = the listener has run nothing since, PQnotifies: no
      = PQsocket is a real descriptor: yes
      = after waiting on the socket and consuming input
      = notification 1 channel 'lab' payload 'queued' payload length 6
      =   be_pid is this connection's backend: no
      = it took at least one consume: yes
      = or any statement at all will do it
      = after an unrelated statement, PQnotifies: yes
      = the two connections have different backends: yes
      = notification 1 channel 'lab' payload 'from the other connection' payload length 25
      =   be_pid is this connection's backend: no
      = notifications read: 1
      = the sender was not us, so be_pid is the other backend
      = inside the transaction, notifications read: 0
      = notification 1 channel 'lab' payload 'sent while the listener is in a transaction' payload length 43
      =   be_pid is this connection's backend: no
      = after the commit, notifications read: 1
  - name: "delivered at commit"
    run: cd /home/learner/lab/nt-t2 && test -s commit.txt && cat commit.txt
    expect: |
      = four notify statements in one transaction, none delivered yet
      = notifications read so far: 0
      = notification 1 channel 'lab' payload 'same' payload length 4
      =   be_pid is this connection's backend: yes
      = notification 2 channel 'lab' payload 'other' payload length 5
      =   be_pid is this connection's backend: yes
      = after the commit, notifications read: 2
      = after the rollback, notifications read: 2
      LISTEN
      NOTIFY
      Asynchronous notification "chat" with payload "hello from psql" received from server process with PID <masked>.
       after 
      -------
           1
      (1 row)
      
      LISTEN
      BEGIN
      INSERT 0 2
       inside 
      --------
            1
      (1 row)
      
      COMMIT
      Asynchronous notification "rows" with payload "INSERT 1" received from server process with PID <masked>.
      Asynchronous notification "rows" with payload "INSERT 2" received from server process with PID <masked>.
       after 
      -------
           1
      (1 row)
  - name: "what a notification can carry"
    run: cd /home/learner/lab/nt-t2 && test -s limits.txt && cat limits.txt
    expect: |
      7999
      ERROR:  payload string too long
       sixty_three_is_fine 
      ---------------------
       f
      (1 row)
      
      ERROR:  channel name too long
      0
      max_notify_queue_pages|1048576|postmaster
```

```task
id: p-nt-cancelling-and-the-other-engines
title: "Cancelling, and the other engines"
folder: /home/learner/lab/nt-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/nt-t3
  cd /home/learner/lab/nt-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f cancel.txt second.txt server.txt other.txt nt initdb.log lab.log tr.txt kq.txt pg.out pg.err
  cat > nt.c <<'CEOF'
  /*
   * nt.c -- notices, notifications and cancellation with libpq.
   *
   * Build: gcc -O2 -Wall -o nt nt.c -I"$(pg_config --includedir)" -lpq
   *
   * Modes:
   *   version
   *   notice     <conninfo>
   *   fields     <conninfo>
   *   mincl      <conninfo>
   *   listen     <conninfo>
   *   noconsume  <conninfo>
   *   intx       <conninfo>
   *   two        <conninfo>
   *   collapse   <conninfo>
   *   cancel     <conninfo>
   *   cancelpoll <conninfo>
   *   cancelold  <conninfo>
   *   cancelidle <conninfo>
   *   reset      <conninfo>
   *   sqlcancel  <conninfo>
   *   trace      <conninfo> <path>
   *   timeout    <conninfo>
   */
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>
  #include <libpq-fe.h>
  static int notice_count;
  static const char *
  tf(int b)
  {
      return b ? "yes" : "no";
  }
  static const char *
  conn_name(ConnStatusType s)
  {
      switch (s)
      {
          case CONNECTION_OK: return "CONNECTION_OK";
          case CONNECTION_BAD: return "CONNECTION_BAD";
          case CONNECTION_STARTED: return "CONNECTION_STARTED";
          case CONNECTION_MADE: return "CONNECTION_MADE";
          case CONNECTION_AWAITING_RESPONSE: return "CONNECTION_AWAITING_RESPONSE";
          case CONNECTION_AUTH_OK: return "CONNECTION_AUTH_OK";
          case CONNECTION_SSL_STARTUP: return "CONNECTION_SSL_STARTUP";
          case CONNECTION_NEEDED: return "CONNECTION_NEEDED";
          case CONNECTION_CHECK_WRITABLE: return "CONNECTION_CHECK_WRITABLE";
          case CONNECTION_CONSUME: return "CONNECTION_CONSUME";
          case CONNECTION_GSS_STARTUP: return "CONNECTION_GSS_STARTUP";
          case CONNECTION_CHECK_TARGET: return "CONNECTION_CHECK_TARGET";
          case CONNECTION_CHECK_STANDBY: return "CONNECTION_CHECK_STANDBY";
          case CONNECTION_ALLOCATED: return "CONNECTION_ALLOCATED";
          case CONNECTION_AUTHENTICATING: return "CONNECTION_AUTHENTICATING";
          default: return "other";
      }
  }
  static const char *
  polling_name(PostgresPollingStatusType s)
  {
      switch (s)
      {
          case PGRES_POLLING_FAILED: return "PGRES_POLLING_FAILED";
          case PGRES_POLLING_READING: return "PGRES_POLLING_READING";
          case PGRES_POLLING_WRITING: return "PGRES_POLLING_WRITING";
          case PGRES_POLLING_OK: return "PGRES_POLLING_OK";
          default: return "PGRES_POLLING_ACTIVE";
      }
  }
  /* a notice processor: one string, already rendered by libpq */
  static void
  my_processor(void *arg, const char *message)
  {
      (void) arg;
      notice_count++;
      printf("= processor got %d bytes: %s", (int) strlen(message), message);
  }
  /* a notice receiver: the whole PGresult, nothing rendered yet */
  static void
  my_receiver(void *arg, const PGresult *res)
  {
      const char *f;
      (void) arg;
      notice_count++;
      printf("= receiver status %s\n", PQresStatus(PQresultStatus(res)));
      f = PQresultErrorField(res, PG_DIAG_SEVERITY);
      printf("=   severity %s\n", f ? f : "(null)");
      f = PQresultErrorField(res, PG_DIAG_SEVERITY_NONLOCALIZED);
      printf("=   severity_nonlocalized %s\n", f ? f : "(null)");
      f = PQresultErrorField(res, PG_DIAG_SQLSTATE);
      printf("=   sqlstate %s\n", f ? f : "(null)");
      f = PQresultErrorField(res, PG_DIAG_MESSAGE_PRIMARY);
      printf("=   message %s\n", f ? f : "(null)");
      f = PQresultErrorField(res, PG_DIAG_MESSAGE_DETAIL);
      printf("=   detail %s\n", f ? f : "(null)");
      f = PQresultErrorField(res, PG_DIAG_MESSAGE_HINT);
      printf("=   hint %s\n", f ? f : "(null)");
      f = PQresultErrorField(res, PG_DIAG_CONTEXT);
      printf("=   context %s\n", f ? f : "(null)");
      printf("=   whole message %s", PQresultErrorMessage(res));
  }
  static PGconn *
  open_conn(const char *info)
  {
      PGconn *c = PQconnectdb(info);
      if (PQstatus(c) != CONNECTION_OK)
      {
          fprintf(stderr, "connect failed: %s", PQerrorMessage(c));
          PQfinish(c);
          exit(1);
      }
      return c;
  }
  static void
  run(PGconn *c, const char *sql)
  {
      PGresult *r = PQexec(c, sql);
      if (PQresultStatus(r) != PGRES_COMMAND_OK &&
          PQresultStatus(r) != PGRES_TUPLES_OK)
          printf("= %s failed: %s", sql, PQerrorMessage(c));
      PQclear(r);
  }
  /* print one scalar, or the word none when the query returned no row */
  static void
  one(PGconn *c, const char *tag, const char *sql)
  {
      PGresult *r = PQexec(c, sql);
      if (PQresultStatus(r) != PGRES_TUPLES_OK)
          printf("= %s failed: %s", tag, PQerrorMessage(c));
      else if (PQntuples(r) == 0)
          printf("= %s: no rows\n", tag);
      else
          printf("= %s: %s\n", tag, PQgetvalue(r, 0, 0));
      PQclear(r);
  }
  /* print one notification, with the sending pid compared rather than printed */
  static void
  show_notify(PGconn *c, PGnotify *n, int i)
  {
      printf("= notification %d channel '%s' payload '%s' payload length %d\n",
             i, n->relname, n->extra, (int) strlen(n->extra));
      printf("=   be_pid is this connection's backend: %s\n",
             tf(n->be_pid == PQbackendPID(c)));
  }
  /* drain every notification libpq is already holding */
  static int
  drain_notifies(PGconn *c, int from)
  {
      PGnotify *n;
      int i = from;
      while ((n = PQnotifies(c)) != NULL)
      {
          show_notify(c, n, ++i);
          PQfreeNotify(n);
      }
      return i;
  }
  static int
  do_notice(const char *info)
  {
      PGconn *c = open_conn(info);
      printf("= three messages with the default processor, which writes to stderr\n");
      fflush(stdout);
      run(c, "do $$ begin raise info 'an info'; raise notice 'a notice'; raise warning 'a warning'; end $$");
      fflush(stderr);
      printf("= notices our own code saw: %d\n", notice_count);
      printf("= the same three with a processor of our own\n");
      PQsetNoticeProcessor(c, my_processor, NULL);
      run(c, "do $$ begin raise info 'an info'; raise notice 'a notice'; raise warning 'a warning'; end $$");
      printf("= notices our own code saw: %d\n", notice_count);
      printf("= a notice with a detail and a hint\n");
      run(c, "do $$ begin raise notice 'the primary message' using detail = 'the detail line', hint = 'the hint line'; end $$");
      printf("= a statement that errors is not a notice\n");
      run(c, "select nosuch from nosuch");
      printf("= notices our own code saw: %d\n", notice_count);
      PQfinish(c);
      return 0;
  }
  static int
  do_fields(const char *info)
  {
      PGconn *c = open_conn(info);
      PQsetNoticeReceiver(c, my_receiver, NULL);
      run(c, "do $$ begin raise notice 'the primary message' using detail = 'the detail line', hint = 'the hint line'; end $$");
      printf("= notices our own code saw: %d\n", notice_count);
      printf("= a receiver replaces the processor, so nothing went to stderr\n");
      PQfinish(c);
      return 0;
  }
  static int
  do_mincl(const char *info)
  {
      PGconn *c = open_conn(info);
      PQsetNoticeProcessor(c, my_processor, NULL);
      printf("= client_min_messages among the volunteered statuses: %s\n",
             tf(PQparameterStatus(c, "client_min_messages") != NULL));
      one(c, "client_min_messages", "show client_min_messages");
      run(c, "do $$ begin raise notice 'at the default'; end $$");
      printf("= seen %d\n", notice_count);
      run(c, "set client_min_messages = warning");
      run(c, "do $$ begin raise notice 'below the floor'; raise warning 'above it'; end $$");
      printf("= seen %d\n", notice_count);
      run(c, "set client_min_messages = debug1");
      run(c, "do $$ begin raise debug 'under the default'; end $$");
      printf("= seen %d\n", notice_count);
      PQfinish(c);
      return 0;
  }
  static int
  do_listen(const char *info)
  {
      PGconn *c = open_conn(info);
      int n = 0;
      run(c, "listen lab");
      one(c, "listening on", "select pg_listening_channels()");
      printf("= notifying our own connection\n");
      run(c, "notify lab, 'a payload'");
      n = drain_notifies(c, n);
      printf("= notifications read: %d\n", n);
      printf("= a notification with no payload\n");
      run(c, "notify lab");
      n = drain_notifies(c, n);
      printf("= a channel we are not listening on\n");
      run(c, "notify other, 'not for us'");
      n = drain_notifies(c, n);
      printf("= notifications read: %d\n", n);
      printf("= and after an unlisten\n");
      run(c, "unlisten lab");
      one(c, "listening on", "select pg_listening_channels()");
      run(c, "notify lab, 'after unlisten'");
      n = drain_notifies(c, n);
      printf("= notifications read: %d\n", n);
      PQfinish(c);
      return 0;
  }
  static int
  do_noconsume(const char *info)
  {
      PGconn *a = open_conn(info);
      PGconn *b = open_conn(info);
      PGnotify *n;
      PGresult *r;
      int loops = 0;
      run(a, "listen lab");
      run(b, "notify lab, 'queued'");
      printf("= the listener has run nothing since, PQnotifies: %s\n",
             tf(PQnotifies(a) != NULL));
      printf("= PQsocket is a real descriptor: %s\n", tf(PQsocket(a) >= 0));
      while ((n = PQnotifies(a)) == NULL)
      {
          if (PQsocketPoll(PQsocket(a), 1, 0, -1) < 0)
              break;
          if (PQconsumeInput(a) != 1)
              break;
          loops++;
      }
      printf("= after waiting on the socket and consuming input\n");
      if (n != NULL)
      {
          show_notify(a, n, 1);
          PQfreeNotify(n);
      }
      printf("= it took at least one consume: %s\n", tf(loops >= 1));
      run(b, "notify lab, 'again'");
      printf("= or any statement at all will do it\n");
      r = PQexec(a, "select 1");
      PQclear(r);
      printf("= after an unrelated statement, PQnotifies: %s\n",
             tf(PQnotifies(a) != NULL));
      PQfinish(b);
      PQfinish(a);
      return 0;
  }
  static int
  do_intx(const char *info)
  {
      PGconn *a = open_conn(info);
      PGconn *b = open_conn(info);
      int n = 0;
      run(a, "listen lab");
      run(a, "begin");
      run(b, "notify lab, 'sent while the listener is in a transaction'");
      run(a, "select 1");
      PQconsumeInput(a);
      printf("= inside the transaction, notifications read: %d\n", drain_notifies(a, n));
      run(a, "commit");
      PQconsumeInput(a);
      n = drain_notifies(a, n);
      printf("= after the commit, notifications read: %d\n", n);
      PQfinish(b);
      PQfinish(a);
      return 0;
  }
  static int
  do_two(const char *info)
  {
      PGconn *a = open_conn(info);
      PGconn *b = open_conn(info);
      int n = 0;
      run(a, "listen lab");
      printf("= the two connections have different backends: %s\n",
             tf(PQbackendPID(a) != PQbackendPID(b)));
      run(b, "notify lab, 'from the other connection'");
      PQconsumeInput(a);
      while ((n = drain_notifies(a, n)) == 0)
      {
          if (PQsocketPoll(PQsocket(a), 1, 0, -1) < 0)
              break;
          PQconsumeInput(a);
      }
      printf("= notifications read: %d\n", n);
      printf("= the sender was not us, so be_pid is the other backend\n");
      PQfinish(b);
      PQfinish(a);
      return 0;
  }
  static int
  do_collapse(const char *info)
  {
      PGconn *c = open_conn(info);
      int n = 0;
      run(c, "listen lab");
      run(c, "begin");
      run(c, "notify lab, 'same'");
      run(c, "notify lab, 'same'");
      run(c, "notify lab, 'same'");
      run(c, "notify lab, 'other'");
      printf("= four notify statements in one transaction, none delivered yet\n");
      PQconsumeInput(c);
      printf("= notifications read so far: %d\n", drain_notifies(c, n));
      run(c, "commit");
      PQconsumeInput(c);
      n = drain_notifies(c, n);
      printf("= after the commit, notifications read: %d\n", n);
      run(c, "begin");
      run(c, "notify lab, 'rolled back'");
      run(c, "rollback");
      PQconsumeInput(c);
      n = drain_notifies(c, n);
      printf("= after the rollback, notifications read: %d\n", n);
      PQfinish(c);
      return 0;
  }
  /* send a statement, cancel it, read the error */
  static void
  read_cancelled(PGconn *c, const char *tag)
  {
      PGresult *r;
      int results = 0;
      while ((r = PQgetResult(c)) != NULL)
      {
          results++;
          printf("= %s result %d status %s\n", tag, results, PQresStatus(PQresultStatus(r)));
          if (PQresultStatus(r) == PGRES_FATAL_ERROR)
          {
              printf("= %s   sqlstate %s\n", tag,
                     PQresultErrorField(r, PG_DIAG_SQLSTATE));
              printf("= %s   message %s", tag,
                     PQresultErrorMessage(r));
          }
          PQclear(r);
      }
      printf("= %s results read: %d\n", tag, results);
  }
  static int
  do_cancel(const char *info)
  {
      PGconn *c = open_conn(info);
      PGcancelConn *cc;
      printf("= PQsendQuery returned %d\n", PQsendQuery(c, "select pg_sleep(30)"));
      cc = PQcancelCreate(c);
      printf("= PQcancelCreate gave an object: %s\n", tf(cc != NULL));
      printf("= PQcancelStatus before starting: %s\n", conn_name(PQcancelStatus(cc)));
      printf("= PQcancelSocket before starting: %s\n", tf(PQcancelSocket(cc) >= 0));
      printf("= PQcancelBlocking returned %d\n", PQcancelBlocking(cc));
      printf("= PQcancelStatus after: %s\n", conn_name(PQcancelStatus(cc)));
      printf("= PQcancelSocket after: %s\n", tf(PQcancelSocket(cc) >= 0));
      printf("= PQcancelErrorMessage is empty: %s\n",
             tf(PQcancelErrorMessage(cc)[0] == '\0'));
      PQcancelFinish(cc);
      read_cancelled(c, "cancel");
      printf("= the connection is still usable: %s\n",
             conn_name(PQstatus(c)));
      printf("= transaction status %s\n",
             PQtransactionStatus(c) == PQTRANS_IDLE ? "PQTRANS_IDLE" : "not idle");
      PQfinish(c);
      return 0;
  }
  static int
  do_cancelpoll(const char *info)
  {
      PGconn *c = open_conn(info);
      PGcancelConn *cc;
      PostgresPollingStatusType p;
      char seen[8][40];
      int nseen = 0;
      int i;
      int loops = 0;
      PQsendQuery(c, "select pg_sleep(30)");
      cc = PQcancelCreate(c);
      printf("= PQcancelStart returned %d\n", PQcancelStart(cc));
      printf("= PQcancelStatus after the start: %s\n", conn_name(PQcancelStatus(cc)));
      for (;;)
      {
          p = PQcancelPoll(cc);
          loops++;
          for (i = 0; i < nseen; i++)
              if (strcmp(seen[i], polling_name(p)) == 0)
                  break;
          if (i == nseen && nseen < 8)
              snprintf(seen[nseen++], sizeof(seen[0]), "%s", polling_name(p));
          if (p == PGRES_POLLING_OK || p == PGRES_POLLING_FAILED)
              break;
          if (PQsocketPoll(PQcancelSocket(cc),
                           p == PGRES_POLLING_READING,
                           p == PGRES_POLLING_WRITING, -1) < 0)
              break;
      }
      printf("= poll answers in order of first appearance:");
      for (i = 0; i < nseen; i++)
          printf(" %s", seen[i]);
      printf("\n");
      printf("= it took at least one poll: %s\n", tf(loops >= 1));
      printf("= PQcancelStatus at the end: %s\n", conn_name(PQcancelStatus(cc)));
      PQcancelFinish(cc);
      read_cancelled(c, "poll");
      PQfinish(c);
      return 0;
  }
  static int
  do_cancelold(const char *info)
  {
      PGconn *c = open_conn(info);
      PGcancel *old;
      char errbuf[256];
      PQsendQuery(c, "select pg_sleep(30)");
      old = PQgetCancel(c);
      printf("= PQgetCancel gave an object: %s\n", tf(old != NULL));
      errbuf[0] = '\0';
      printf("= PQcancel returned %d\n", PQcancel(old, errbuf, sizeof(errbuf)));
      printf("= its error buffer is empty: %s\n", tf(errbuf[0] == '\0'));
      PQfreeCancel(old);
      read_cancelled(c, "old");
      PQfinish(c);
      return 0;
  }
  static int
  do_cancelidle(const char *info)
  {
      PGconn *c = open_conn(info);
      PGcancelConn *cc;
      PGresult *r;
      printf("= nothing is running on this connection\n");
      printf("= transaction status %s\n",
             PQtransactionStatus(c) == PQTRANS_IDLE ? "PQTRANS_IDLE" : "not idle");
      cc = PQcancelCreate(c);
      printf("= PQcancelBlocking returned %d\n", PQcancelBlocking(cc));
      printf("= PQcancelErrorMessage is empty: %s\n",
             tf(PQcancelErrorMessage(cc)[0] == '\0'));
      PQcancelFinish(cc);
      r = PQexec(c, "select 42 as still_works");
      printf("= the next statement returned %s with value %s\n",
             PQresStatus(PQresultStatus(r)), PQgetvalue(r, 0, 0));
      PQclear(r);
      PQfinish(c);
      return 0;
  }
  static int
  do_reset(const char *info)
  {
      PGconn *c = open_conn(info);
      PGcancelConn *cc;
      cc = PQcancelCreate(c);
      PQsendQuery(c, "select pg_sleep(30)");
      printf("= first cancel returned %d\n", PQcancelBlocking(cc));
      read_cancelled(c, "first");
      printf("= PQcancelStatus before the reset: %s\n", conn_name(PQcancelStatus(cc)));
      PQcancelReset(cc);
      printf("= PQcancelStatus after the reset: %s\n", conn_name(PQcancelStatus(cc)));
      PQsendQuery(c, "select pg_sleep(30)");
      printf("= second cancel on the same object returned %d\n", PQcancelBlocking(cc));
      read_cancelled(c, "second");
      PQcancelFinish(cc);
      PQfinish(c);
      return 0;
  }
  static int
  do_sqlcancel(const char *info)
  {
      PGconn *a = open_conn(info);
      PGconn *b = open_conn(info);
      char sql[128];
      PQsendQuery(a, "select pg_sleep(30)");
      snprintf(sql, sizeof(sql), "select pg_cancel_backend(%d)", PQbackendPID(a));
      one(b, "pg_cancel_backend answered", sql);
      read_cancelled(a, "cancel");
      printf("= the connection is still usable: %s\n", conn_name(PQstatus(a)));
      PQsendQuery(a, "select pg_sleep(30)");
      snprintf(sql, sizeof(sql), "select pg_terminate_backend(%d)", PQbackendPID(a));
      one(b, "pg_terminate_backend answered", sql);
      read_cancelled(a, "terminate");
      printf("= the connection afterwards: %s\n", conn_name(PQstatus(a)));
      printf("= its error message: %s", PQerrorMessage(a));
      PQfinish(b);
      PQfinish(a);
      return 0;
  }
  static int
  do_trace(const char *info, const char *path)
  {
      PGconn *c = open_conn(info);
      FILE *f = fopen(path, "w");
      int n = 0;
      if (f == NULL)
      {
          fprintf(stderr, "cannot write %s\n", path);
          return 1;
      }
      PQtrace(c, f);
      PQsetTraceFlags(c, PQTRACE_SUPPRESS_TIMESTAMPS | PQTRACE_REGRESS_MODE);
      run(c, "listen lab");
      run(c, "do $$ begin raise notice 'a traced notice'; end $$");
      run(c, "notify lab, 'a traced payload'");
      n = drain_notifies(c, n);
      printf("= notifications read: %d\n", n);
      PQuntrace(c);
      fclose(f);
      printf("= the trace is in %s\n", path);
      PQfinish(c);
      return 0;
  }
  static int
  do_timeout(const char *info)
  {
      PGconn *c = open_conn(info);
      PGresult *r;
      run(c, "set statement_timeout = '300ms'");
      r = PQexec(c, "select pg_sleep(30)");
      printf("= status %s\n", PQresStatus(PQresultStatus(r)));
      printf("= sqlstate %s\n", PQresultErrorField(r, PG_DIAG_SQLSTATE));
      printf("= message %s", PQresultErrorMessage(r));
      PQclear(r);
      printf("= the connection is still usable: %s\n", conn_name(PQstatus(c)));
      run(c, "set statement_timeout = 0");
      r = PQexec(c, "select 1 as fine");
      printf("= the next statement returned %s\n", PQresStatus(PQresultStatus(r)));
      PQclear(r);
      PQfinish(c);
      return 0;
  }
  int
  main(int argc, char **argv)
  {
      const char *mode;
      if (argc < 2)
      {
          fprintf(stderr, "usage: nt <mode> [args]\n");
          return 2;
      }
      mode = argv[1];
      if (strcmp(mode, "version") == 0)
      {
          printf("= PQlibVersion %d\n", PQlibVersion());
          return 0;
      }
      if (argc < 3)
      {
          fprintf(stderr, "usage: nt %s <conninfo>\n", mode);
          return 2;
      }
      if (strcmp(mode, "notice") == 0)
          return do_notice(argv[2]);
      if (strcmp(mode, "fields") == 0)
          return do_fields(argv[2]);
      if (strcmp(mode, "mincl") == 0)
          return do_mincl(argv[2]);
      if (strcmp(mode, "listen") == 0)
          return do_listen(argv[2]);
      if (strcmp(mode, "noconsume") == 0)
          return do_noconsume(argv[2]);
      if (strcmp(mode, "intx") == 0)
          return do_intx(argv[2]);
      if (strcmp(mode, "two") == 0)
          return do_two(argv[2]);
      if (strcmp(mode, "collapse") == 0)
          return do_collapse(argv[2]);
      if (strcmp(mode, "cancel") == 0)
          return do_cancel(argv[2]);
      if (strcmp(mode, "cancelpoll") == 0)
          return do_cancelpoll(argv[2]);
      if (strcmp(mode, "cancelold") == 0)
          return do_cancelold(argv[2]);
      if (strcmp(mode, "cancelidle") == 0)
          return do_cancelidle(argv[2]);
      if (strcmp(mode, "reset") == 0)
          return do_reset(argv[2]);
      if (strcmp(mode, "trace") == 0)
      {
          if (argc < 4)
          {
              fprintf(stderr, "usage: nt trace <conninfo> <path>\n");
              return 2;
          }
          return do_trace(argv[2], argv[3]);
      }
      if (strcmp(mode, "sqlcancel") == 0)
          return do_sqlcancel(argv[2]);
      if (strcmp(mode, "timeout") == 0)
          return do_timeout(argv[2]);
      fprintf(stderr, "unknown mode %s\n", mode);
      return 2;
  }
  CEOF
goal: |
  Cancel a statement five ways, prove the cancel used a second connection, and read what
  the other two engines do instead.
  
  Write four files in this folder.
  
  In `cancel.txt`: the whole of what `cancel`, `cancelpoll`, `cancelold`, `cancelidle` and
  `reset` report, in that order.
  
  In `second.txt`: how many `connection received` and `connection authorized` lines one
  cancel added to the server log, then the last three of those log lines with the port
  masked, then the header lines for the cancel family and the two deprecation comments
  with their declarations.
  
  In `server.txt`: the whole of what `timeout` reports; the whole of what `sqlcancel`
  reports with libpq's indented continuation lines left out; a timeout read as a sqlstate
  and then as a message; what a transaction timeout does to a session; what a session
  cancelling and then terminating itself prints; the five functions with their arguments
  and return types; and three counts out of the server log.
  
  In `other.txt`: the other server's `KILL` syntax, a sleep left alone and a sleep killed
  from another connection, a session killing its own query, its execution time setting and
  what exceeding it gives, its two warning settings, a note and a warning read back, what
  `LISTEN` gives there, its nearest thing to a server-side push; and the file based
  engine's progress callbacks for one statement, their count, what a progress limit
  interrupts with on each stream, the two dot commands, and the two compile options that
  are its nearest thing to a notification.
hints:
  - 'The log proof is a count taken before and after one cancel, so read both counts into variables first.'
  - 'A terminate makes libpq add indented continuation lines of its own, and `grep -v` over a leading space class keeps the file to one line per reading.'
  - 'To kill another connection you need its id from `information_schema.processlist`, which means starting the sleeping statement in the background and waiting for it to appear.'
  - 'The file based engine prints its progress lines on standard output and its interrupt on standard error, so capture the two streams separately.'
solution: |
  cd /home/learner/lab/nt-t3
  W=/home/learner/lab/nt-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 6150" "unix_socket_directories = '$W'" "listen_addresses = '127.0.0.1'" "log_line_prefix = ''" "autovacuum = off" "log_statement = 'all'" "log_connections = 'all'" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 6150 -d postgres -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 6150 -d postgres"
  C="host=127.0.0.1 port=6150 dbname=postgres user=learner sslmode=disable"
  gcc -O2 -Wall -o nt nt.c -I"$(pg_config --includedir)" -lpq && echo "compiled with no warnings" >> cancel.txt
  ./nt cancel "$C" >> cancel.txt
  ./nt cancelpoll "$C" >> cancel.txt
  ./nt cancelold "$C" >> cancel.txt
  ./nt cancelidle "$C" >> cancel.txt
  ./nt reset "$C" >> cancel.txt
  R=$(grep -c "connection received" lab.log)
  A=$(grep -c "connection authorized" lab.log)
  ./nt cancel "$C" > /dev/null 2>&1
  echo "connection received lines went up by $(($(grep -c "connection received" lab.log) - R))" >> second.txt
  echo "connection authorized lines went up by $(($(grep -c "connection authorized" lab.log) - A))" >> second.txt
  grep -A2 "connection received" lab.log | tail -3 | sed -E "s/port=[0-9]+/port=<masked>/" >> second.txt
  grep -n "PQcancel\\|PQgetCancel\\|PQfreeCancel\\|PQrequestCancel\\|PGcancelConn" /usr/include/postgresql/libpq-fe.h | sed -E "s/[[:space:]]+/ /g" >> second.txt
  grep -n -A1 "deprecated version of" /usr/include/postgresql/libpq-fe.h | sed -E "s/[[:space:]]+/ /g" >> second.txt
  ./nt timeout "$C" >> server.txt
  ./nt sqlcancel "$C" 2>&1 | grep -v "^[[:space:]]" >> server.txt
  $Q -v ON_ERROR_STOP=0 -c "\set VERBOSITY sqlstate" -c "set statement_timeout = '300ms'" -c "select pg_sleep(30)" -c "\set VERBOSITY default" -c "select pg_sleep(30)" >> server.txt 2>&1
  $Q -v ON_ERROR_STOP=0 -c "set transaction_timeout = '300ms'" -c "begin" -c "select pg_sleep(1)" -c "select 1 as after" 2>&1 | grep -v "^[[:space:]]" >> server.txt
  $Q -v ON_ERROR_STOP=0 -tAc "select pg_cancel_backend(pg_backend_pid())" >> server.txt 2>&1
  $Q -v ON_ERROR_STOP=0 -tAc "select pg_terminate_backend(pg_backend_pid())" 2>&1 | grep -v "^[[:space:]]" >> server.txt
  $Q -tAc "select proname, pg_get_function_arguments(oid) as arguments, prorettype::regtype as returns from pg_proc where proname in ('pg_cancel_backend','pg_terminate_backend','pg_notify','pg_listening_channels','pg_notification_queue_usage') order by proname" >> server.txt
  echo "canceling statement due to user request: $(grep -c "canceling statement due to user request" lab.log)" >> server.txt
  echo "canceling statement due to statement timeout: $(grep -c "canceling statement due to statement timeout" lab.log)" >> server.txt
  echo "terminating connection due to administrator command: $(grep -c "terminating connection due to administrator command" lab.log)" >> server.txt
  mysql learner -e "help kill" 2>&1 | sed -n "1,5p" >> other.txt
  mysql learner -e "select sleep(0.1) as interrupted" >> other.txt
  (mysql learner -e "select sleep(30) as interrupted" > kq.txt 2>&1 &)
  I=""; N=0; while [ -z "$I" ] && [ $N -lt 300 ]; do I=$(mysql learner -N -e "select id from information_schema.processlist where info like 'select sleep(30)%' limit 1"); N=$((N+1)); done
  mysql learner -e "kill query $I"
  N=0; while [ -z "$(cat kq.txt)" ] && [ $N -lt 4000 ]; do N=$((N+1)); done
  cat kq.txt >> other.txt
  mysql learner -e "kill query connection_id()" >> other.txt 2>&1
  mysql learner -e "select @@max_execution_time as the_default" >> other.txt
  mysql learner -e "set session max_execution_time = 200; select count(*) from information_schema.columns a, information_schema.columns b" >> other.txt 2>&1
  mysql learner -e "select @@sql_notes, @@max_error_count" >> other.txt
  mysql learner -e "create temporary table w (i int); create temporary table if not exists w (i int); show warnings; select @@warning_count as n" >> other.txt 2>&1
  mysql learner -e "select 1/0 as x; show warnings" >> other.txt 2>&1
  mysql learner -e "listen lab" 2>&1 | cut -c1-60 >> other.txt
  mysql learner -e "select @@event_scheduler as the_nearest_thing" >> other.txt
  sqlite3 :memory: ".progress 1000" "with recursive r(i) as (select 1 union all select i+1 from r where i<2000) select count(*) as rows_counted from r" 2>/dev/null | tail -3 >> other.txt
  sqlite3 :memory: ".progress 1000" "with recursive r(i) as (select 1 union all select i+1 from r where i<2000) select count(*) from r" 2>/dev/null | grep -c Progress >> other.txt
  sqlite3 :memory: ".progress 100 --limit 3 -q" "with recursive r(i) as (select 1 union all select i+1 from r where i<100000) select count(*) from r" > pg.out 2>pg.err
  cat pg.out >> other.txt
  cat pg.err >> other.txt
  sqlite3 :memory: ".help progress" | expand -t 4 >> other.txt
  sqlite3 :memory: ".help timeout" | expand -t 4 >> other.txt
  sqlite3 :memory: "pragma compile_options" | grep -E "HOOK|SESSION" >> other.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "five cancels"
    run: cd /home/learner/lab/nt-t3 && test -s cancel.txt && cat cancel.txt
    expect: |
      compiled with no warnings
      = PQsendQuery returned 1
      = PQcancelCreate gave an object: yes
      = PQcancelStatus before starting: CONNECTION_ALLOCATED
      = PQcancelSocket before starting: no
      = PQcancelBlocking returned 1
      = PQcancelStatus after: CONNECTION_OK
      = PQcancelSocket after: no
      = PQcancelErrorMessage is empty: yes
      = cancel result 1 status PGRES_FATAL_ERROR
      = cancel   sqlstate 57014
      = cancel   message ERROR:  canceling statement due to user request
      = cancel results read: 1
      = the connection is still usable: CONNECTION_OK
      = transaction status PQTRANS_IDLE
      = PQcancelStart returned 1
      = PQcancelStatus after the start: CONNECTION_STARTED
      = poll answers in order of first appearance: PGRES_POLLING_WRITING PGRES_POLLING_READING PGRES_POLLING_OK
      = it took at least one poll: yes
      = PQcancelStatus at the end: CONNECTION_OK
      = poll result 1 status PGRES_FATAL_ERROR
      = poll   sqlstate 57014
      = poll   message ERROR:  canceling statement due to user request
      = poll results read: 1
      = PQgetCancel gave an object: yes
      = PQcancel returned 1
      = its error buffer is empty: yes
      = old result 1 status PGRES_FATAL_ERROR
      = old   sqlstate 57014
      = old   message ERROR:  canceling statement due to user request
      = old results read: 1
      = nothing is running on this connection
      = transaction status PQTRANS_IDLE
      = PQcancelBlocking returned 1
      = PQcancelErrorMessage is empty: yes
      = the next statement returned PGRES_TUPLES_OK with value 42
      = first cancel returned 1
      = first result 1 status PGRES_FATAL_ERROR
      = first   sqlstate 57014
      = first   message ERROR:  canceling statement due to user request
      = first results read: 1
      = PQcancelStatus before the reset: CONNECTION_OK
      = PQcancelStatus after the reset: CONNECTION_ALLOCATED
      = second cancel on the same object returned 1
      = second result 1 status PGRES_FATAL_ERROR
      = second   sqlstate 57014
      = second   message ERROR:  canceling statement due to user request
      = second results read: 1
  - name: "the second connection"
    run: cd /home/learner/lab/nt-t3 && test -s second.txt && cat second.txt
    expect: |
      connection received lines went up by 2
      connection authorized lines went up by 1
      LOG:  connection received: host=127.0.0.1 port=<masked>
      ERROR:  canceling statement due to user request
      STATEMENT:  select pg_sleep(30)
      47:/* Indicates presence of PGcancelConn typedef and associated routines */
      204:/* PGcancelConn encapsulates a cancel connection to the backend.
      207:typedef struct pg_cancel_conn PGcancelConn;
      368:/* Create a PGcancelConn that's used to cancel a query on the given PGconn */
      369:extern PGcancelConn *PQcancelCreate(PGconn *conn);
      372:extern int PQcancelStart(PGcancelConn *cancelConn);
      375:extern int PQcancelBlocking(PGcancelConn *cancelConn);
      378:extern PostgresPollingStatusType PQcancelPoll(PGcancelConn *cancelConn);
      379:extern ConnStatusType PQcancelStatus(const PGcancelConn *cancelConn);
      380:extern int PQcancelSocket(const PGcancelConn *cancelConn);
      381:extern char *PQcancelErrorMessage(const PGcancelConn *cancelConn);
      382:extern void PQcancelReset(PGcancelConn *cancelConn);
      383:extern void PQcancelFinish(PGcancelConn *cancelConn);
      387:extern PGcancel *PQgetCancel(PGconn *conn);
      390:extern void PQfreeCancel(PGcancel *cancel);
      392:/* deprecated version of PQcancelBlocking, but one which is signal-safe */
      393:extern int PQcancel(PGcancel *cancel, char *errbuf, int errbufsize);
      395:/* deprecated version of PQcancel; not thread-safe */
      396:extern int PQrequestCancel(PGconn *conn);
      392:/* deprecated version of PQcancelBlocking, but one which is signal-safe */
      393-extern int PQcancel(PGcancel *cancel, char *errbuf, int errbufsize);
      --
      395:/* deprecated version of PQcancel; not thread-safe */
      396-extern int PQrequestCancel(PGconn *conn);
  - name: "the server cancelling itself"
    run: cd /home/learner/lab/nt-t3 && test -s server.txt && cat server.txt
    expect: |
      = status PGRES_FATAL_ERROR
      = sqlstate 57014
      = message ERROR:  canceling statement due to statement timeout
      = the connection is still usable: CONNECTION_OK
      = the next statement returned PGRES_TUPLES_OK
      = pg_cancel_backend answered: t
      = cancel result 1 status PGRES_FATAL_ERROR
      = cancel   sqlstate 57014
      = cancel   message ERROR:  canceling statement due to user request
      = cancel results read: 1
      = the connection is still usable: CONNECTION_OK
      = pg_terminate_backend answered: t
      = terminate result 1 status PGRES_FATAL_ERROR
      = terminate   sqlstate 57P01
      = terminate   message FATAL:  terminating connection due to administrator command
      = terminate result 2 status PGRES_FATAL_ERROR
      = terminate   sqlstate (null)
      = terminate   message server closed the connection unexpectedly
      = terminate results read: 2
      = the connection afterwards: CONNECTION_BAD
      = its error message: FATAL:  terminating connection due to administrator command
      server closed the connection unexpectedly
      SET
      ERROR:  57014
      ERROR:  canceling statement due to statement timeout
      SET
      BEGIN
      FATAL:  terminating connection due to transaction timeout
      server closed the connection unexpectedly
      connection to server was lost
      ERROR:  canceling statement due to user request
      FATAL:  terminating connection due to administrator command
      server closed the connection unexpectedly
      connection to server was lost
      pg_cancel_backend|integer|boolean
      pg_listening_channels||text
      pg_notification_queue_usage||double precision
      pg_notify|text, text|void
      pg_terminate_backend|pid integer, timeout bigint DEFAULT 0|boolean
      canceling statement due to user request: 8
      canceling statement due to statement timeout: 3
      terminating connection due to administrator command: 2
  - name: "the other two engines"
    run: cd /home/learner/lab/nt-t3 && test -s other.txt && cat other.txt
    expect: |
      Name: 'KILL'
      Description:
      Syntax:
      KILL [CONNECTION | QUERY] processlist_id
      
      interrupted
      0
      interrupted
      1
      ERROR 1317 (70100) at line 1: Query execution was interrupted
      the_default
      0
      ERROR 3024 (HY000) at line 1: Query execution was interrupted, maximum statement execution time exceeded
      @@sql_notes	@@max_error_count
      1	1024
      Level	Code	Message
      Note	1050	Table 'w' already exists
      n
      1
      x
      NULL
      Level	Code	Message
      Warning	1365	Division by 0
      ERROR 1064 (42000) at line 1: You have an error in your SQL 
      the_nearest_thing
      ON
      Progress 33
      Progress 34
      2000
      34
      Progress limit reached (3)
      Error: stepping, interrupted (9)
      .progress N              Invoke progress handler after every N opcodes
         --limit N                 Interrupt after N progress callbacks
         --once                    Do no more than one progress interrupt
         --quiet|-q                No output except at interrupts
         --reset                   Reset the count for each input and interrupt
      .timeout MS              Try opening locked tables for MS milliseconds
      ENABLE_PREUPDATE_HOOK
      ENABLE_SESSION
```
