---
id: the-message-flow
title: "The message flow"
objective: "Follow startup, authentication, query and termination as messages, and name the ones a simple query produces."
objectives:
  - "Read a whole connection as a list of messages, from the startup packet to Terminate."
  - "Name every field of RowDescription, DataRow, CommandComplete, ErrorResponse and ReadyForQuery."
  - "Say what the simple query protocol does with two statements in one message, and with an error in the middle."
  - "Say where encryption and authentication sit relative to the protocol, and what a refusal looks like on the wire."
---

Everything in this course so far has been a statement and an answer. You typed `select 1`, something came back, and the thing in between was a client program you did not look at.

There is a protocol in between, and it is small enough to read in one sitting. Every client the server has ever spoken to - `psql`, a Java driver, a Python driver, a connection pooler, a replica asking for the write ahead log - speaks the same one. Nine message types do a simple query. Everything else in this module is a refinement of them.

This lesson follows one connection from its first byte to its last. Not a description of the protocol from a manual: a trace printed by the client library itself, of a real connection to a real server, which you can run again and get the same bytes.

## The tracer

libpq, the C library every other driver either wraps or imitates, can print every message it sends and receives. `PQtrace` points it at a stream, and `PQsetTraceFlags` turns off the two things that would make the output different on every run: timestamps, and the values that change per connection.

Seventy-seven lines is the whole of it. Save it as `trace.c` in `/home/learner/lab`, because the lab below copies it in beside the cluster.

```c
/* trace.c -- connect with libpq, trace every protocol message, run each
   statement given on the command line, then close the connection. */
#include <stdio.h>
#include <string.h>
#include <sys/select.h>
#include <libpq-fe.h>

int main(int argc, char **argv)
{
    PGconn *conn;
    int i;

    if (argc < 2) {
        fprintf(stderr, "usage: trace \"conninfo\" [statement ...]\n");
        return 2;
    }

    conn = PQconnectStart(argv[1]);
    if (conn == NULL) {
        fprintf(stderr, "out of memory\n");
        return 2;
    }
    PQtrace(conn, stdout);
    PQsetTraceFlags(conn, PQTRACE_SUPPRESS_TIMESTAMPS | PQTRACE_REGRESS_MODE);

    for (;;) {
        PostgresPollingStatusType st = PQconnectPoll(conn);
        fd_set rs, ws;
        struct timeval tv;
        int sock;

        if (st == PGRES_POLLING_OK)
            break;
        if (st == PGRES_POLLING_FAILED) {
            fprintf(stderr, "connect failed: %s", PQerrorMessage(conn));
            PQfinish(conn);
            return 1;
        }
        sock = PQsocket(conn);
        FD_ZERO(&rs);
        FD_ZERO(&ws);
        if (st == PGRES_POLLING_READING)
            FD_SET(sock, &rs);
        else
            FD_SET(sock, &ws);
        tv.tv_sec = 5;
        tv.tv_usec = 0;
        if (select(sock + 1, &rs, &ws, NULL, &tv) <= 0) {
            fprintf(stderr, "timed out waiting for the server\n");
            PQfinish(conn);
            return 1;
        }
    }

    printf("= connected, protocol %d.%d\n",
           PQfullProtocolVersion(conn) / 10000,
           PQfullProtocolVersion(conn) % 10000);

    for (i = 2; i < argc; i++) {
        PGresult *r = PQexec(conn, argv[i]);
        ExecStatusType s = PQresultStatus(r);

        printf("= %s", PQresStatus(s));
        if (s == PGRES_TUPLES_OK)
            printf(", %d rows, %d columns", PQntuples(r), PQnfields(r));
        if (s == PGRES_COMMAND_OK && PQcmdTuples(r)[0] != '\0')
            printf(", %s rows affected", PQcmdTuples(r));
        if (s == PGRES_FATAL_ERROR || s == PGRES_NONFATAL_ERROR)
            printf(", sqlstate %s", PQresultErrorField(r, PG_DIAG_SQLSTATE));
        printf("\n");
        PQclear(r);
    }

    PQfinish(conn);
    printf("= closed\n");
    return 0;
}
```

It takes a connection string and then any number of statements. It connects with `PQconnectStart` and `PQconnectPoll` rather than `PQconnectdb` because the trace has to be turned on before the handshake, and only the polling form lets you do anything between creating the connection and completing it - `PQconnectdb` would hand back a connection that had already exchanged every message you wanted to see.

After each statement it prints a line of its own starting with `=`, so you can tell which messages belong to which statement: the result status, then the row and column counts for a select, the affected row count for a write, and the sqlstate for an error.

`PQfullProtocolVersion` returns the major version times ten thousand plus the minor, which is why the `printf` divides by ten thousand and takes the remainder.

## The lab

A cluster of its own on a port of its own, so that the log holds nothing but this lesson's connections, with the tracer copied in beside it.

```console runnable
$ cd /home/learner/lab && if [ -d mf/pgd ]; then pg_ctl -D mf/pgd -m immediate stop > /dev/null 2>&1; fi; rm -rf mf && mkdir -p mf && cd mf && cp ../trace.c . && initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && printf '%s\n' "port = 6127" "unix_socket_directories = '/home/learner/lab/mf'" "listen_addresses = '127.0.0.1'" "log_line_prefix = ''" "autovacuum = off" "log_connections = 'all'" "log_disconnections = on" "log_statement = 'all'" >> pgd/postgresql.conf && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h /home/learner/lab/mf -p 6127 -d postgres -q && break; sleep 1; done; psql -w -X -h /home/learner/lab/mf -p 6127 -d postgres -tAc "select current_setting('port') as the_port, current_setting('listen_addresses') as listen_addresses"
6127|127.0.0.1
```

Four logging settings matter here, and they go in the file rather than on a `set` because of the `context` column.

```console runnable
$ psql -w -X -h /home/learner/lab/mf -p 6127 -d postgres -c "select name, setting, context from pg_settings where name in ('log_connections', 'log_disconnections', 'log_statement', 'log_line_prefix') order by name"
        name        | setting |      context      
--------------------+---------+-------------------
 log_connections    | all     | superuser-backend
 log_disconnections | on      | superuser-backend
 log_line_prefix    |         | sighup
 log_statement      | all     | superuser
(4 rows)
```

`log_connections` and `log_disconnections` are `superuser-backend`, which means they can only be changed for a session that has not started yet - and a connection's own log lines are written while it is starting, so by the time a statement could change them the lines are already missing. `log_statement` is `superuser`, and `log_line_prefix` is `sighup`, meaning the file plus a reload. All four are in `postgresql.conf` above, and the empty `log_line_prefix` is deliberate: it strips the timestamp and the process id from every line, so the log reproduces.

`log_connections = 'all'` is the newer spelling. It takes a list of stages - `receipt`, `authentication`, `authorization`, `setup_durations` - and `all` is every one of them. That is what gives four lines per connection later in the lesson instead of one.

## Compiling it

```console runnable
$ gcc -O2 -Wall -o trace trace.c -I"$(pg_config --includedir)" -lpq && echo "compiled with no warnings" && pg_config --version && ./trace; echo "[exit $?]"
compiled with no warnings
PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
usage: trace "conninfo" [statement ...]
[exit 2]
```

Run with no arguments it prints its usage and exits 2, which is how you know it compiled rather than silently doing nothing.

## One query, whole

A connection, one `select`, and a close. This is the whole protocol for a simple query, and everything else in the lesson is one of these lines read closely.

```console runnable
$ C="host=127.0.0.1 port=6127 dbname=postgres user=learner sslmode=disable" && ./trace "$C" "select 1 as one" > o.txt 2> e.txt; echo "[exit $?]"; cat o.txt; cat e.txt
[exit 0]
F	40	StartupMessage	 3 0 "user" "learner" "database" "postgres"
B	23	ParameterStatus	 "in_hot_standby" "off"
B	25	ParameterStatus	 "integer_datetimes" "on"
B	21	ParameterStatus	 "TimeZone" "Etc/UTC"
B	27	ParameterStatus	 "IntervalStyle" "postgres"
B	32	ParameterStatus	 "search_path" ""$user", public"
B	20	ParameterStatus	 "is_superuser" "on"
B	22	ParameterStatus	 "application_name" ""
B	38	ParameterStatus	 "default_transaction_read_only" "off"
B	26	ParameterStatus	 "scram_iterations" "4096"
B	23	ParameterStatus	 "DateStyle" "ISO, MDY"
B	35	ParameterStatus	 "standard_conforming_strings" "on"
B	34	ParameterStatus	 "session_authorization" "learner"
B	25	ParameterStatus	 "client_encoding" "UTF8"
B	55	ParameterStatus	 "server_version" "18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)"
B	25	ParameterStatus	 "server_encoding" "UTF8"
B	12	BackendKeyData	 NNNN 'BBBB'
B	5	ReadyForQuery	 I
= connected, protocol 3.0
F	20	Query	 "select 1 as one"
B	28	RowDescription	 1 "one" NNNN 0 NNNN 4 -1 0
B	11	DataRow	 1 1 '1'
B	13	CommandComplete	 "SELECT 1"
B	5	ReadyForQuery	 I
= PGRES_TUPLES_OK, 1 rows, 1 columns
F	4	Terminate
= closed
```

Read the shape first. Every traced line starts with `F` for a message the frontend sent or `B` for one the backend sent, then the message's length in bytes, then its name, then its fields. `NNNN` is an object id, `'BBBB'` the cancel key, and `NN` a length that varies - all three masked by `PQTRACE_REGRESS_MODE`, which exists so that the regression tests can compare traces, and which is exactly what this lesson needs.

The order is the protocol:

- `F StartupMessage` is the first thing on the connection. Forty bytes: the protocol version as two numbers, `3` and `0`, then a list of name and value pairs. No message type byte, because there is nothing before it to say which protocol to read it as.
- Fifteen `B ParameterStatus` messages, each a setting's name and its value.
- `B BackendKeyData`, twelve bytes, carrying the backend's process id and a secret key.
- `B ReadyForQuery`, five bytes, with a one byte status: `I`.
- `F Query`, twenty bytes, carrying the statement as text.
- `B RowDescription`, the shape of the rows that are about to arrive.
- `B DataRow`, one per row.
- `B CommandComplete`, with a tag saying what happened.
- `B ReadyForQuery` again.
- `F Terminate`, four bytes and no payload.

Nine message types in all - three the client sends and six the server sends. Four of the server's six are the reply to the query itself; the other two belong to a handshake that cost seventeen replies before a single statement was sent.

What is not there is worth saying out loud. There is no `AuthenticationOk` line. The protocol defines one - the server's reply to a successful authentication - and libpq's trace does not print it. What the trace shows is libpq's view of the connection, not a packet capture, and the only evidence in it that authentication succeeded is that the parameter status messages started arriving.

## The message census

The same trace counted by direction and name.

```console runnable
$ awk -F'\t' 'NF >= 3 {print $1 "|" $3}' o.txt | sort | uniq -c | sort -rn
     15 B|ParameterStatus
      2 B|ReadyForQuery
      1 F|Terminate
      1 F|StartupMessage
      1 F|Query
      1 B|RowDescription
      1 B|DataRow
      1 B|CommandComplete
      1 B|BackendKeyData
```

Three frontend messages and twenty-one backend ones, of which fifteen are the same type. The protocol is not symmetric and it is not chatty: the client sent a startup packet, a query and a goodbye.

## What the server tells you before you ask

Fifteen `ParameterStatus` messages arrive before the connection is usable, and the client did not ask for any of them.

```console runnable
$ grep -c ParameterStatus o.txt && awk -F'\t' '$3 == "ParameterStatus" {print $4}' o.txt | tr -d '"' | awk '{print $1}' | paste -sd' ' -
15
in_hot_standby integer_datetimes TimeZone IntervalStyle search_path is_superuser application_name default_transaction_read_only scram_iterations DateStyle standard_conforming_strings session_authorization client_encoding server_version server_encoding
```

These are the settings whose values a client has to know to interpret what comes back. `client_encoding` says how to decode every string. `DateStyle` and `IntervalStyle` say how to parse a date and an interval. `integer_datetimes` says whether timestamps are integers or floats. `standard_conforming_strings` says whether a backslash in a string literal is an escape. `server_version` is how a driver decides which features to use. `is_superuser` and `session_authorization` are who you turned out to be. `in_hot_standby` is whether writes will be refused.

The server also sends a fresh `ParameterStatus` later in the session if one of these changes, which is how a driver that has cached `client_encoding` finds out that a `set` has invalidated it. The list is fixed in the server: these are the ones a client cannot work without, and no statement adds to it.

## The startup packet is a list of pairs

`user` and `database` were in the first trace because the connection string had them. The packet is just a list, and every connection parameter that belongs to the server rather than to the client goes into it.

```console runnable
$ ./trace "$C application_name=lab" "select current_setting('application_name') as application_name" > o.txt 2> e.txt; grep -E "StartupMessage|DataRow" o.txt
F	61	StartupMessage	 3 0 "user" "learner" "database" "postgres" "application_name" "lab"
B	13	DataRow	 1 3 'lab'
```

`application_name=lab` made the packet sixty-one bytes instead of forty and arrived as a third pair. The `select` then read it back out of the session, because the server treated the pair as a `set` before the connection was handed over.

```console runnable
$ ./trace "$C client_encoding=LATIN1" "select 1" > o.txt 2> e.txt; grep -E "StartupMessage|client_encoding" o.txt
F	63	StartupMessage	 3 0 "user" "learner" "database" "postgres" "client_encoding" "LATIN1"
B	27	ParameterStatus	 "client_encoding" "LATIN1"
```

`client_encoding=LATIN1` went in the same way, and the server's own `ParameterStatus` for `client_encoding` came back as `LATIN1` rather than `UTF8`. The client asked, and the server's answer is the one that counts: a driver reads the reply, not its own request.

```console runnable
$ ./trace "$C options='-c application_name=viaoptions'" "select current_setting('application_name') as application_name" > o.txt 2> e.txt; grep -E "StartupMessage|DataRow" o.txt
F	79	StartupMessage	 3 0 "user" "learner" "database" "postgres" "options" "-c application_name=viaoptions"
B	20	DataRow	 1 10 'viaoptions'
```

`options` is the escape hatch: a string of command line switches, sent as one pair, applied as if you had passed them to the backend. `-c application_name=viaoptions` sets the same setting a different way. Note the quoting - `options='-c application_name=viaoptions'` with the inner quotes, because a connection string splits on spaces and without them `-c` and `application_name=viaoptions` would be two keywords and both would be errors.

## The cancel key and the protocol version

`BackendKeyData` is twelve bytes and it is the only message in the handshake that is a secret.

```console runnable
$ ./trace "$C" "select 1" > o.txt 2> e.txt; grep -E "BackendKeyData|connected" o.txt
B	12	BackendKeyData	 NNNN 'BBBB'
= connected, protocol 3.0
```

Four bytes of header, four of process id, four of cancel key. It is sent because of a problem the rest of the protocol cannot solve: a connection that is waiting for a long query cannot also be asked to stop, so a cancel request travels on a second connection, and the second connection has to prove it is entitled to interrupt the first. The key is that proof. The lesson on `[[monitoring]]` cancels a query with a function; a client does it with these twelve bytes.

Twelve bytes is the 3.0 answer. The protocol has a newer minor version.

```console runnable
$ ./trace "$C max_protocol_version=3.2" "select 1" > o.txt 2> e.txt; grep -E "StartupMessage|BackendKeyData|connected" o.txt
F	40	StartupMessage	 3 2 "user" "learner" "database" "postgres"
B	40	BackendKeyData	 NNNN 'BBBB'
= connected, protocol 3.2
```

`max_protocol_version=3.2` made the startup packet say `3 2`, and `BackendKeyData` came back as forty bytes rather than twelve - a longer cancel key, because four bytes is small enough to guess. The version is a floor and a ceiling: the client sends the highest it will speak, and the server answers with the highest it will speak that is no higher.

```console runnable
$ ./trace "$C min_protocol_version=3.2 max_protocol_version=3.2" "select 1" > o.txt 2> e.txt; grep -cE "NegotiateProtocolVersion" o.txt; grep -E "connected" o.txt
0
= connected, protocol 3.2
```

Asking for exactly 3.2 and getting 3.2 produced no `NegotiateProtocolVersion` message at all. That message is the server's way of saying it will speak something lower than you asked for, or that it did not understand one of your startup pairs. Its absence means the request was met exactly. Everything else in this lesson is at 3.0, which is what libpq still asks for by default, and what every driver in the field speaks.

## ReadyForQuery is the one byte that matters

`ReadyForQuery` arrives after every statement and it carries one byte. That byte is the whole of what a client knows about transaction state.

```console runnable
$ ./trace "$C" "begin" "select 1" "select nosuchcolumn" "select 1" "rollback" > o.txt 2> e.txt; grep -E "^F.Query|ReadyForQuery|= PGRES" o.txt
B	5	ReadyForQuery	 I
B	5	ReadyForQuery	 T
= PGRES_COMMAND_OK
B	5	ReadyForQuery	 T
= PGRES_TUPLES_OK, 1 rows, 1 columns
B	5	ReadyForQuery	 E
= PGRES_FATAL_ERROR, sqlstate 42703
B	5	ReadyForQuery	 E
= PGRES_FATAL_ERROR, sqlstate 25P02
B	5	ReadyForQuery	 I
= PGRES_COMMAND_OK
```

Read the statuses down the column. `I` after the handshake: idle, no transaction. `T` after `begin`: in a transaction block. `T` again after the `select`. `E` after the error: the transaction is still open and will refuse everything until it ends. `E` again after the next `select`, with sqlstate `25P02`, which is `in_failed_sql_transaction` - the server refused to run it. `I` after the `rollback`.

This is why a driver can tell you whether you are in a transaction without asking. It is also the whole mechanism behind a connection pooler's hardest problem: a connection returned to the pool with status `T` is holding a transaction open, and the pooler has to notice.

## RowDescription and DataRow

Three columns of three types, so the fields are distinguishable.

```console runnable
$ ./trace "$C" "select 1 as n, 'x'::text as t, '2026-01-01'::date as d" > o.txt 2> e.txt; grep -E "RowDescription|DataRow" o.txt
B	66	RowDescription	 3 "n" NNNN 0 NNNN 4 -1 0 "t" NNNN 0 NNNN 65535 -1 0 "d" NNNN 0 NNNN 4 -1 0
B	30	DataRow	 3 1 '1' 1 'x' 10 '2026-01-01'
```

`RowDescription` starts with the column count, then seven fields per column: the name, the table's object id, the column's number within that table, the type's object id, the type's length, the type modifier, and the format code.

For `"n"` the table id is masked and the column number is `0`, because the column is an expression rather than a column of a table. `4` is the type's length in bytes. `-1` is the type modifier, meaning none - this is where `varchar(10)` would put its ten. `0` is the format code, and `0` means text.

For `"t"` the length reads `65535`. That field is two bytes and unsigned, and `65535` is how two bytes spell `-1`:

```console runnable
$ psql -w -X -h /home/learner/lab/mf -p 6127 -d postgres -c "select oid, typname, typlen from pg_type where typname in ('int4', 'text', 'date') order by typname"
 oid  | typname | typlen 
------+---------+--------
 1082 | date    |      4
   23 | int4    |      4
   25 | text    |     -1
(3 rows)
```

`text` has `typlen` of `-1` in the catalogue, meaning variable length. `int4` and `date` are both four bytes, which is why both printed `4`. The type modifier field is signed and four bytes wide, which is why it managed to print `-1` honestly on the same line.

`DataRow` is simpler: the column count, then a length and a value per column. `3 1 '1' 1 'x' 10 '2026-01-01'` is three columns - one byte `1`, one byte `x`, ten bytes `2026-01-01`. The integer travelled as the character `1`, not as four bytes of binary, because the format code was `0`. The server holds a date as four bytes and sent ten characters, because this is the text format and the client asked for nothing else.

## The six tags

`CommandComplete` carries one string, and the string is the only place the row count lives.

```console runnable
$ ./trace "$C" "create table t (id int)" "insert into t values (1), (2)" "update t set id = id + 1" "delete from t where id = 2" "select * from t" "drop table t" > o.txt 2> e.txt; grep -E "CommandComplete|= PGRES" o.txt
B	17	CommandComplete	 "CREATE TABLE"
= PGRES_COMMAND_OK
B	15	CommandComplete	 "INSERT 0 2"
= PGRES_COMMAND_OK, 2 rows affected
B	13	CommandComplete	 "UPDATE 2"
= PGRES_COMMAND_OK, 2 rows affected
B	13	CommandComplete	 "DELETE 1"
= PGRES_COMMAND_OK, 1 rows affected
B	13	CommandComplete	 "SELECT 1"
= PGRES_TUPLES_OK, 1 rows, 1 columns
B	15	CommandComplete	 "DROP TABLE"
= PGRES_COMMAND_OK
```

`CREATE TABLE` and `DROP TABLE` are the statement, no count. `INSERT 0 2` is two numbers: an object id, which is always `0` now and was the oid of the inserted row in a version of the server nobody runs, and then the count. `UPDATE 2` and `DELETE 1` are the count alone. `SELECT 1` is the number of rows returned, which is why the tag on a select is not a constant.

The `=` lines are libpq's reading of the same thing: `PQcmdTuples` gives the count parsed out of the tag, and `PQntuples` counts the `DataRow` messages it actually received. Those are different numbers for different statements, and the tag is the only one the server sent.

## Two statements in one message

`Query` carries a string, and a string can hold semicolons.

```console runnable
$ ./trace "$C" "select 1; select 2" > o.txt 2> e.txt; grep -E "^F|RowDescription|DataRow|CommandComplete|ReadyForQuery|= PGRES" o.txt
F	40	StartupMessage	 3 0 "user" "learner" "database" "postgres"
B	5	ReadyForQuery	 I
F	23	Query	 "select 1; select 2"
B	33	RowDescription	 1 "?column?" NNNN 0 NNNN 4 -1 0
B	11	DataRow	 1 1 '1'
B	13	CommandComplete	 "SELECT 1"
B	33	RowDescription	 1 "?column?" NNNN 0 NNNN 4 -1 0
B	11	DataRow	 1 1 '2'
B	13	CommandComplete	 "SELECT 1"
B	5	ReadyForQuery	 I
= PGRES_TUPLES_OK, 1 rows, 1 columns
F	4	Terminate
```

Two `RowDescription`, two `DataRow`, two `CommandComplete` - and one `ReadyForQuery`. The server ran both and reported both. libpq's own line says `1 rows`, because `PQexec` returns one result and the one it returns is the last: everything the first statement produced was received and thrown away.

That is the first real limitation of the simple query protocol, and the reason drivers that need every result use the extended query protocol of the next lesson, or send one statement per message.

The second limitation is the more surprising one.

```console runnable
$ ./trace "$C" "create table t (id int)" "insert into t values (1); select nosuchcolumn" "select count(*) as rows_in_t from t" "drop table t" > o.txt 2> e.txt; grep -E "^F.Query|CommandComplete|ErrorResponse|DataRow|ReadyForQuery" o.txt | sed -E 's/ F "SSSS".*$/ F "SSSS" L "SSSS" R "SSSS"/'
B	5	ReadyForQuery	 I
B	17	CommandComplete	 "CREATE TABLE"
B	5	ReadyForQuery	 I
B	15	CommandComplete	 "INSERT 0 1"
B	NN	ErrorResponse	 S "ERROR" V "ERROR" C "42703" M "column "nosuchcolumn" does not exist" P "34" F "SSSS" L "SSSS" R "SSSS"
B	5	ReadyForQuery	 I
B	11	DataRow	 1 1 '0'
B	13	CommandComplete	 "SELECT 1"
B	5	ReadyForQuery	 I
B	15	CommandComplete	 "DROP TABLE"
B	5	ReadyForQuery	 I
```

An `insert` that succeeded and a `select` that failed, in one `Query`. The `CommandComplete` for the insert says `INSERT 0 1`. The `ErrorResponse` for the select says `42703`. And then the count of rows in the table is `0`.

The insert was undone. Several statements in one `Query` run in one implicit transaction, so an error anywhere in the string rolls back everything in it. Note the status byte on the `ReadyForQuery` that follows: `I`, not `E`. The implicit transaction was opened and closed by the server inside that one message, so by the time the client is told it is idle again, there is no transaction left to be in a failed state.

## Errors and notices are the same shape

```console runnable
$ ./trace "$C" "select nosuchcolumn" > o.txt 2> e.txt; grep -E "ErrorResponse" o.txt
B	NN	ErrorResponse	 S "ERROR" V "ERROR" C "42703" M "column "nosuchcolumn" does not exist" P "8" F "SSSS" L "SSSS" R "SSSS" \x00
```

`ErrorResponse` is a list of typed fields, each one a single letter and a string, terminated by a zero byte - which is the `\x00` the trace prints at the end. `S` is the severity, localised for display. `V` is the same severity never localised, so a program can compare it. `C` is the five character sqlstate. `M` is the message. `P` is the position in the statement, in characters, which is what makes `psql` able to draw its caret. `F`, `L` and `R` are the server's source file, line number and function name - masked to `"SSSS"` here by regress mode, because they change every time the server is recompiled.

Nothing in that list is the thing you should match on except `C`. The message text is translated and rewritten between versions; the sqlstate is the contract.

```console runnable
$ ./trace "$C" "drop table if exists nosuchtable" "do \$\$ begin raise notice 'from the server'; end \$\$" > o.txt 2> e.txt; grep -E "NoticeResponse|CommandComplete" o.txt; cat e.txt
B	NN	NoticeResponse	 S "NOTICE" V "NOTICE" C "00000" M "table "nosuchtable" does not exist, skipping" F "SSSS" L "SSSS" R "SSSS" \x00
B	15	CommandComplete	 "DROP TABLE"
B	NN	NoticeResponse	 S "NOTICE" V "NOTICE" C "00000" M "from the server" W "PL/pgSQL function inline_code_block line 1 at RAISE" F "SSSS" L "SSSS" R "SSSS" \x00
B	7	CommandComplete	 "DO"
NOTICE:  table "nosuchtable" does not exist, skipping
NOTICE:  from the server
```

`NoticeResponse` has exactly the same fields - the same severity, the same `C`, the same `M` - and `00000` for a code, which is `successful_completion`. It is not an error and it does not interrupt anything: the `drop table if exists` that produced it still reported `DROP TABLE`, and the `do` block still reported `DO`. A notice can arrive at any time, including when the client is not waiting for one, which is why `W` exists on the second of them: the context line, the same `PL/pgSQL function inline_code_block line 1 at RAISE` that `psql` prints under a notice from a function.

## The empty query, and a connection that asks nothing

```console runnable
$ ./trace "$C" "" > o.txt 2> e.txt; grep -E "^F|^B" o.txt | grep -vE "ParameterStatus|BackendKeyData"
F	40	StartupMessage	 3 0 "user" "learner" "database" "postgres"
B	5	ReadyForQuery	 I
F	5	Query	 ""
B	4	EmptyQueryResponse
B	5	ReadyForQuery	 I
F	4	Terminate
```

An empty string is a valid `Query`. The reply is `EmptyQueryResponse`, four bytes, which is the protocol's way of saying there was nothing to run - a separate message rather than a `CommandComplete` with an empty tag, because a client counting command completions would otherwise be wrong.

```console runnable
$ ./trace "$C" > o.txt 2> e.txt; grep -cE "^F|^B" o.txt && grep -E "^F" o.txt
19
F	40	StartupMessage	 3 0 "user" "learner" "database" "postgres"
F	4	Terminate
```

Nineteen messages for a connection that never ran a statement: the startup packet, fifteen parameter statuses, the key data, one `ReadyForQuery` and the `Terminate`. That is the fixed cost of a connection, and it is the number a connection pooler exists to avoid paying.

```console runnable
$ grep -c Authentication o.txt; sed -n '2p' o.txt
0
B	23	ParameterStatus	 "in_hot_standby" "off"
```

Zero lines matching `Authentication` for a `trust` connection, and the second line of the trace is already a `ParameterStatus`. The trace is libpq's record of what it had to do, and on a trust connection it had nothing to do.

## Authentication: the five messages of SCRAM

A password changes that. Two roles and a `pg_hba.conf` with four rules:

```console runnable
$ printf '%s\n' "local all all trust" "host all learner 127.0.0.1/32 trust" "host all scramrole 127.0.0.1/32 scram-sha-256" "host all rejectrole 127.0.0.1/32 reject" > pgd/pg_hba.conf && psql -w -X -h /home/learner/lab/mf -p 6127 -d postgres -q -c "create role scramrole login password 'labpass'" -c "create role rejectrole login password 'labpass'" && pg_ctl -D pgd reload > /dev/null 2>&1 && sleep 1 && psql -w -X -h /home/learner/lab/mf -p 6127 -d postgres -tAc "select rolname, rolcanlogin, rolpassword is not null as has_a_verifier, left(rolpassword, 13) as verifier_starts_with from pg_authid where rolname in ('scramrole', 'rejectrole') order by rolname"
rejectrole|t|t|SCRAM-SHA-256
scramrole|t|t|SCRAM-SHA-256
```

Both roles have a verifier and both verifiers start with `SCRAM-SHA-256`, which is the method name stored in front of the salt and the iteration count. That prefix is all this lesson prints of them.

```console runnable
$ psql -w -X -h /home/learner/lab/mf -p 6127 -d postgres -tAc "select line_number, type, database, user_name, address, auth_method from pg_hba_file_rules order by line_number"
1|local|{all}|{all}||trust
2|host|{all}|{learner}|127.0.0.1|trust
3|host|{all}|{scramrole}|127.0.0.1|scram-sha-256
4|host|{all}|{rejectrole}|127.0.0.1|reject
```

Four rules, read in order, first match wins: the socket is trust, `learner` over TCP is trust, `scramrole` must do SCRAM, and `rejectrole` is refused outright. `pg_hba_file_rules` is the catalogue view of the file, and it is the only way to read the file as rows rather than as text. The module on `[[client-authentication]]` is about what goes in it; here it is a way to make the server ask for five more messages.

```console runnable
$ PGPASSWORD=labpass ./trace "host=127.0.0.1 port=6127 dbname=postgres user=scramrole sslmode=disable" "select current_user" > o.txt 2> e.txt; awk -F'\t' 'NF >= 3 {print $1, $3}' o.txt | grep -vE "ParameterStatus"
F StartupMessage
B AuthenticationSASL
F SASLInitialResponse
B AuthenticationSASLContinue
F SASLResponse
B AuthenticationSASLFinal
B BackendKeyData
B ReadyForQuery
F Query
B RowDescription
B DataRow
B CommandComplete
B ReadyForQuery
F Terminate
```

Five messages between the startup packet and the key data, and the password is not one of them.

- `B AuthenticationSASL` - the server offers a list of mechanisms.
- `F SASLInitialResponse` - the client picks one and sends its first message: a nonce it invented.
- `B AuthenticationSASLContinue` - the server's nonce, the salt, and the iteration count.
- `F SASLResponse` - the client's proof, computed from the password and both nonces.
- `B AuthenticationSASLFinal` - the server's own signature, which proves to the client that the server also knew the verifier.

Every payload in those messages printed as `'BBBB'`, because regress mode masks them. That is a convenience here and a necessity in general: these are the bytes you would never want in a log. What matters is the shape. The password never crosses the connection in any form, the exchange is four round trips rather than one, and the last message is the server proving itself to the client - which is the difference between SCRAM and a password sent in a packet.

## Four ways to be refused

Every refusal is the same message type as a query error, arriving before the connection is up.

```console runnable
$ PGPASSWORD=wrongpass ./trace "host=127.0.0.1 port=6127 dbname=postgres user=scramrole sslmode=disable" "select 1" > o.txt 2> e.txt; echo "[exit $?]"; grep -E "ErrorResponse" o.txt; cat e.txt
[exit 1]
B	NN	ErrorResponse	 S "FATAL" V "FATAL" C "28P01" M "password authentication failed for user "scramrole"" F "SSSS" L "SSSS" R "SSSS" \x00
connect failed: connection to server at "127.0.0.1", port 6127 failed: FATAL:  password authentication failed for user "scramrole"
```

`28P01` is `invalid_password`. The connection failed, the tracer exited 1, and libpq's `PQerrorMessage` is the `M` field of the `ErrorResponse` with the host and port prepended by the client.

```console runnable
$ PGPASSWORD=labpass ./trace "host=127.0.0.1 port=6127 dbname=postgres user=rejectrole sslmode=disable" "select 1" > o.txt 2> e.txt; echo "[exit $?]"; grep -E "ErrorResponse" o.txt | sed -E 's/ F "SSSS".*$/ F "SSSS" L "SSSS" R "SSSS"/'
[exit 1]
B	NN	ErrorResponse	 S "FATAL" V "FATAL" C "28000" M "pg_hba.conf rejects connection for host "127.0.0.1", user "rejectrole", database "postgres", no encryption" F "SSSS" L "SSSS" R "SSSS"
```

`28000` is `invalid_authorization_specification`, and the message names the file, the rule's effect, the host, the user, the database and whether the connection was encrypted. A `reject` rule is not a failed authentication: the server never asked for anything.

```console runnable
$ ./trace "host=127.0.0.1 port=6127 dbname=nosuchdb user=learner sslmode=disable" "select 1" > o.txt 2> e.txt; grep -E "ErrorResponse" o.txt | sed -E 's/ F "SSSS".*$/ F "SSSS" L "SSSS" R "SSSS"/'
B	NN	ErrorResponse	 S "FATAL" V "FATAL" C "3D000" M "database "nosuchdb" does not exist" F "SSSS" L "SSSS" R "SSSS"
```

`3D000` is `invalid_catalog_name`. The database is checked after authentication, which is why this is a different sqlstate from the two above and why a wrong database name on a correct password is distinguishable from the other way round.

```console runnable
$ ./trace "host=127.0.0.1 port=6127 dbname=postgres user=nosuchrole sslmode=disable" "select 1" > o.txt 2> e.txt; grep -E "ErrorResponse" o.txt | sed -E 's/ F "SSSS".*$/ F "SSSS" L "SSSS" R "SSSS"/'
B	NN	ErrorResponse	 S "FATAL" V "FATAL" C "28000" M "no pg_hba.conf entry for host "127.0.0.1", user "nosuchrole", database "postgres", no encryption" F "SSSS" L "SSSS" R "SSSS"
```

The same `28000` for a role that matches no rule at all. `no pg_hba.conf entry` and `pg_hba.conf rejects connection` are the two halves of the same decision: the first means the file ran out of rules, the second means a rule said no. Both of them end the connection before the protocol proper starts.

## Encryption is asked for before the protocol starts

```console runnable
$ ./trace "host=127.0.0.1 port=6127 dbname=postgres user=learner sslmode=prefer" "select 1" > o.txt 2> e.txt; head -3 o.txt
F	8	SSLRequest	 1234 5679
B	1	SSLResponse	 N
F	40	StartupMessage	 3 0 "user" "learner" "database" "postgres"
```

`SSLRequest` is eight bytes and it is sent before the startup packet. Its body is `1234 5679`, which is one number, 80877103, printed as the two halves of the version field - a value no real protocol version could be, which is exactly why it was chosen. The server's reply is one byte: `N` for no, `S` for yes.

With `sslmode=prefer`, the default, the client asked, was told no, and sent the startup packet unencrypted on the same connection.

```console runnable
$ ./trace "host=127.0.0.1 port=6127 dbname=postgres user=learner sslmode=require" "select 1" > o.txt 2> e.txt; echo "[exit $?]"; head -2 o.txt; cat e.txt
[exit 1]
F	8	SSLRequest	 1234 5679
B	1	SSLResponse	 N
connect failed: connection to server at "127.0.0.1", port 6127 failed: server does not support SSL, but SSL was required
```

With `sslmode=require` the same two messages happened and then libpq refused to continue. The decision is the client's: the server said no and the client is the one that treats no as fatal.

```console runnable
$ psql -w -X -h /home/learner/lab/mf -p 6127 -d postgres -tAc "select current_setting('ssl') as ssl, current_setting('ssl_cert_file') as ssl_cert_file"
off|server.crt
```

`ssl` is `off` in this cluster, which is why. The setting is `postmaster` context and the cluster has no certificate, so a lab server is unencrypted and says so.

```console runnable
$ ./trace "$C gssencmode=require" "select 1" > o.txt 2> e.txt; echo "[exit $?]"; grep -cE "^F|^B" o.txt; cat e.txt
[exit 1]
0
connect failed: GSSAPI encryption required but no credential cache
```

`gssencmode=require` fails differently: zero messages traced. The client needed a Kerberos credential cache, did not find one, and gave up before opening the connection. A failure before the first byte is a client failure, and the trace being empty is how you tell it apart from every refusal above.

## Terminate

```console runnable
$ ./trace "$C" "select 1" > o.txt 2> e.txt; tail -3 o.txt
= PGRES_TUPLES_OK, 1 rows, 1 columns
F	4	Terminate
= closed
```

Four bytes, no payload, no reply. The server closes the socket when it reads it. A client that just closes the socket without sending it gets the same result with a line in the server log saying the connection was lost unexpectedly - which is why a driver with a connection pool sends it, and why a crashed client leaves a line you can find.

## The same connection from the server's side

Everything above is the client's view. The server wrote its own account of the same connections into the log.

```console runnable
$ grep -E "connection (received|authenticated|authorized|ready)" lab.log | tail -4 | sed -E "s/port=[0-9]+/port=N/; s/total=[0-9.]+ ms/total=N ms/; s/fork=[0-9.]+ ms/fork=N ms/; s/authentication=[0-9.]+ ms/authentication=N ms/"
LOG:  connection received: host=127.0.0.1 port=N
LOG:  connection authenticated: user="learner" method=trust (/home/learner/lab/mf/pgd/pg_hba.conf:2)
LOG:  connection authorized: user=learner database=postgres
LOG:  connection ready: setup total=N ms, fork=N ms, authentication=N ms
```

Four lines per connection, which is what `log_connections = 'all'` bought. `connection received` is the socket. `connection authenticated` names the method and the file and the line number of the rule that chose it - `pg_hba.conf:2`, the second rule, which is the `learner` trust line from the reading above. `connection authorized` is the database and user it settled on. `connection ready` is three durations, masked here because they vary, and they are the answer to where the time went on a connection that has not run anything yet.

```console runnable
$ grep -E "^LOG:  statement:" lab.log | tail -4
LOG:  statement: select current_user
LOG:  statement: select 1
LOG:  statement: select current_setting('ssl') as ssl, current_setting('ssl_cert_file') as ssl_cert_file
LOG:  statement: select 1
```

`log_statement = 'all'` writes the text of every statement. This is the server's view of the `Query` messages: the same strings, in the order they arrived.

```console runnable
$ grep -E "^LOG:  disconnection" lab.log | tail -1 | sed -E "s/session time: [0-9:.]+/session time: N/; s/port=[0-9]+/port=N/"
LOG:  disconnection: session time: N user=learner database=postgres host=127.0.0.1 port=N
```

`disconnection` closes the account with the session's duration. The `Terminate` message is what prompted it.

```console runnable
$ grep -cE "^LOG:  connection received" lab.log
32
```

Thirty-two connections for one lesson, which is what tracing a protocol costs.

```console runnable
$ PGAPPNAME=lab psql -w -X -h 127.0.0.1 -p 6127 -d postgres -c "select application_name, usename, datname, backend_type, state, client_addr from pg_stat_activity where pid = pg_backend_pid()"
 application_name | usename | datname  |  backend_type  | state  | client_addr 
------------------+---------+----------+----------------+--------+-------------
 lab              | learner | postgres | client backend | active | 127.0.0.1
(1 row)
```

And the pair that ties the two views together: the `application_name` in `pg_stat_activity` is the one from the startup packet. `client_addr` is the address the socket came from, `backend_type` is `client backend` rather than one of the server's own processes, and `state` is `active` because the backend is running the very statement that is asking. A session is a protocol connection seen from inside the server.

## A second driver, the same protocol

libpq is one client. A driver that does not use libpq at all speaks the same protocol, and the proof is that it can tell you which version it negotiated.

```console runnable
$ python3 -c "import psycopg; c = psycopg.connect('host=127.0.0.1 port=6127 dbname=postgres user=learner application_name=psycopg'); i = c.info; print('full_protocol_version', i.full_protocol_version); print('server_version', i.server_version); print('application_name', i.parameter_status('application_name')); print('server_encoding', i.parameter_status('server_encoding')); print('transaction_status', i.transaction_status); print('in the view', c.execute('select application_name, state from pg_stat_activity where pid = %s', (i.backend_pid,)).fetchone()); c.close()"
full_protocol_version 30000
server_version 180006
application_name psycopg
server_encoding UTF8
transaction_status 0
in the view ('psycopg', 'active')
```

`psycopg` is Python's driver. It does not write the protocol itself: it calls libpq, and the
last lesson of this module reads which binding it uses to do that. `full_protocol_version` of `30000` is major times ten thousand plus minor, so 3.0 - the same version the tracer negotiated. `server_version` of `180006` is the same arithmetic on three parts: 18.6. `parameter_status` reads the `ParameterStatus` messages the driver cached during the handshake, which is how it answers `application_name` and `server_encoding` without asking the server. `transaction_status` of `0` is the `ReadyForQuery` byte, as a number: idle.

```console runnable
$ grep -E "^LOG:  (statement|execute)" lab.log | tail -3
LOG:  statement: select application_name, usename, datname, backend_type, state, client_addr from pg_stat_activity where pid = pg_backend_pid()
LOG:  statement: BEGIN
LOG:  execute <unnamed>: select application_name, state from pg_stat_activity where pid = $1
```

One difference in the log, and it is the whole of the next lesson. The two statements this driver sent arrived as `BEGIN` and then `execute <unnamed>`, not as `statement:`. `execute` is what the log writes for the extended query protocol: the driver parsed the statement and bound a parameter to it, rather than putting the value into the string. That is why the statement in the log still has `$1` in it.

## MySQL: one protocol version, and then a second protocol

```console runnable
$ mysql learner -e "show variables where variable_name in ('protocol_version', 'port', 'socket', 'max_allowed_packet', 'require_secure_transport')"
Variable_name	Value
max_allowed_packet	67108864
port	3306
protocol_version	10
require_secure_transport	OFF
socket	/var/run/mysqld/mysqld.sock
```

`protocol_version` is `10`. One number for the whole protocol, not a major and a minor negotiated per connection, and it does not change from release to release. Capabilities are negotiated instead, as a bitmask in the handshake, which is a different design for the same problem: this server says what it can do and the client replies with what it will use.

`max_allowed_packet` is a limit this protocol has that the one above does not: 67108864 bytes, and a statement or a result row larger than that is an error rather than something split across messages. `require_secure_transport` is `OFF`, the equivalent of the `ssl` reading earlier.

```console runnable
$ mysql learner -e "show variables where variable_name in ('mysqlx_port', 'mysqlx_socket', 'mysqlx_enable_hello_notice')" && mysql learner -N -e "select count(*) as mysqlx_settings from performance_schema.global_variables where variable_name like 'mysqlx%'"
Variable_name	Value
mysqlx_enable_hello_notice	ON
mysqlx_port	33060
mysqlx_socket	/var/run/mysqld/mysqlx.sock
29
```

And the thing with no equivalent at all: a second wire protocol on a second port. The X protocol listens on 33060 and is a different encoding - protocol buffers rather than the hand rolled packets of 3306 - with twenty-nine settings of its own. One server, two protocols, two ports, and a client picks one when it connects.

```console runnable
$ mysql learner -e "select user, host, db, command, state from information_schema.processlist where id = connection_id()"
user	host	db	command	state
learner	localhost	learner	Query	executing
```

`information_schema.processlist` is this engine's `pg_stat_activity`: the user, the host, the database and what the connection is doing right now.

```console runnable
$ mysql learner -e "show variables where variable_name in ('character_set_client', 'character_set_connection', 'collation_connection')"
Variable_name	Value
character_set_client	utf8mb4
character_set_connection	utf8mb4
collation_connection	utf8mb4_0900_ai_ci
```

`character_set_client`, `character_set_connection` and `collation_connection` are the `client_encoding` of this protocol, and there are three of them because the encoding of what you send, the encoding the server converts it to, and the collation it compares it with are separately settable. All three are negotiated in the handshake.

```console runnable
$ mysql learner -N -e "select count(*) as protocol_settings from performance_schema.global_variables where variable_name like '%protocol%'" && mysql learner -N -e "select variable_name from performance_schema.global_variables where variable_name like '%protocol%' order by 1"
4
protocol_compression_algorithms
protocol_version
replica_compressed_protocol
slave_compressed_protocol
```

Four settings with `protocol` in the name, and two of them are the same setting under its old and new spelling. There is no catalogue of the protocol here any more than there is in the other server: the protocol is in the source and the documentation, and what the server exposes is its own settings.

## SQLite: no protocol at all

```console runnable
$ sqlite3 --version | cut -d' ' -f1 && sqlite3 ":memory:" "select sqlite_version() as version, 1 as rows_with_no_server_running"
3.46.1
3.46.1|1
```

A version and a query, with no server running. There is nothing to connect to, so there is no handshake, no authentication, no encoding negotiation and no message types: a statement is a function call into a library in your own process, and the answer comes back as a return value.

```console runnable
$ cd /home/learner/lab/mf && rm -f s.db && sqlite3 s.db "create table a (id integer primary key); insert into a values (1); select count(*) as rows_in_a from a" && sqlite3 s.db "select seq, name, file from pragma_database_list" && ls s.db*
1
0|main|/home/learner/lab/mf/s.db
s.db
```

The nearest thing to a connection is a file. `pragma_database_list` is the nearest thing to `pg_stat_activity` and it lists open files, not sessions, with `main` being the one you opened. A second process opening the same file is not a second connection to anything - it is a second process locking a file.

```console runnable
$ cd /home/learner/lab/mf && sqlite3 ":memory:" "select count(*) as options_about_threads from pragma_compile_options where compile_options like '%THREAD%'" && sqlite3 ":memory:" "select compile_options from pragma_compile_options where compile_options like '%THREAD%' order by 1"
4
DEFAULT_WORKER_THREADS=0
MAX_WORKER_THREADS=8
MUTEX_PTHREADS
THREADSAFE=1
```

Four compile options about threads, because the only concurrency question this engine has is whether two threads in one process may use it at once, and the answer is set when the library is built. What the other two engines do with a protocol, this one does with file locks: there is no message to send because there is nobody to send it to.

## The three engines side by side

This server has a versioned message protocol: a startup packet with a major and a minor version, a list of name and value pairs for the session, fifteen parameter status messages the server volunteers, a twelve or forty byte cancel key, and a one byte transaction status after every statement. A simple query is one `Query` message and a reply of a row description, a data row per row, a command complete with a tag and a ready for query. Encryption and authentication are both negotiated before the protocol proper begins, and both refusals arrive as the same `ErrorResponse` that a syntax error does.

The other server engine has one protocol version number that does not change from release to release, with capability bits negotiated per connection in place of a version; a maximum packet size the protocol enforces; three encoding settings instead of one; and a whole second protocol on a second port for clients that want it.

The file based engine has no protocol, because it has no server. The library is in your process, a statement is a function call, and what the other two settle with messages this one settles with locks on a file.

What is the same is the division. In all three, the thing on the wire - or the thing in the function signature - is an agreement about how a statement and its answer are framed, and nothing about what the statement means. The protocol does not know what a `select` is. It knows that a string goes one way and a description and some rows come back, which is why the same nine messages carry a one row query and a four table join.

## Clearing up

```console runnable
$ cd /home/learner/lab/mf && rm -f s.db o.txt e.txt && pg_ctl -D /home/learner/lab/mf/pgd -m fast stop > /dev/null 2>&1; cd /home/learner/lab && rm -rf mf && echo dropped && pgrep -c postgres
dropped
9
```

Nine processes left, which is the course cluster from `[[getting-started]]` and nothing else.

```quiz
id: q-mf-what-ready-for-query-carries
question: What does the one status byte on a `ReadyForQuery` message tell the client?
options:
  - text: Whether the session is idle, in a transaction block, or in a failed transaction block
    correct: true
    explain: The three values are `I`, `T` and `E`. The trace showed `I` after the handshake, `T` inside a `begin`, `E` after an error, and `I` again after the `rollback`, which is how a driver knows the transaction state without asking.
  - text: Whether the last statement succeeded
    why: That is the difference between `CommandComplete` and `ErrorResponse`; `ReadyForQuery` arrives after both.
  - text: How many rows the last statement returned
    why: The count is in the `CommandComplete` tag, for instance `SELECT 1`.
  - text: Whether the server is ready to accept another connection
    why: It is about this session's transaction state, and it arrives once per statement.
```

```quiz
id: q-mf-why-fifteen-parameter-status
question: Why does the server send fifteen `ParameterStatus` messages before the client has asked for anything?
options:
  - text: They are the settings a client cannot interpret a result without, such as `client_encoding`, `DateStyle` and `integer_datetimes`
    correct: true
    explain: The list is fixed in the server. The server also sends a fresh one whenever such a setting changes mid-session, so a driver that cached `client_encoding` finds out that a `set` invalidated it.
  - text: They are every setting in `pg_settings` whose value is not the default
    why: There are hundreds of settings; fifteen specific ones are sent, chosen because a client needs them.
  - text: The client asked for them in the startup packet
    why: The first trace sent only `user` and `database` and still received all fifteen.
  - text: They are the settings the startup packet set
    why: Only one of the fifteen, `application_name`, can be set that way, and all fifteen arrive when none were sent.
```

```quiz
id: q-mf-text-typlen-65535
question: In the `RowDescription` for a `text` column the type length field read `65535`. What is that?
options:
  - text: The two byte field spelling `-1`, which is what the catalogue stores for a variable length type
    correct: true
    explain: The catalogue stores a `typlen` of `-1` for `text`. The protocol's length field is two bytes and unsigned, so `-1` prints as `65535`, while the four byte signed type modifier on the same line printed `-1` honestly.
  - text: The maximum length of a `text` value
    why: A `text` column has no declared maximum, and the field here is a width rather than a limit.
  - text: The number of bytes the value took on the wire
    why: That is in the `DataRow`; the `x` in this lesson was one byte.
  - text: A masked value, like the object ids on the same line
    why: Regress mode masks object ids as `NNNN`, lengths as `NN` and the cancel key as `'BBBB'`; `65535` is the real field.
```

```quiz
id: q-mf-two-statements-one-query
question: One `Query` message carried `insert into t values (1); select nosuchcolumn`. The insert reported `INSERT 0 1`, the select raised `42703`, and the table ended up with no rows. Why?
options:
  - text: Several statements in one `Query` run in one implicit transaction, so an error anywhere in the string rolls back everything in it
    correct: true
    explain: The `CommandComplete` for the insert was sent before the error, so the client was told both things. The `ReadyForQuery` that followed said `I` rather than `E`, because the server opened and closed that implicit transaction inside the one message.
  - text: The insert never ran; the server parses the whole string before executing any of it
    why: Its `CommandComplete` with `INSERT 0 1` is in the trace, so it ran and reported a row.
  - text: The error left the session in a failed transaction, and the insert will be committed when it ends
    why: The following `ReadyForQuery` said `I`, and the count afterwards was zero.
  - text: The table was dropped by the error
    why: The `select count(*)` ran against it afterwards and returned a row.
```

```quiz
id: q-mf-error-field-to-match-on
question: An `ErrorResponse` carries `S`, `V`, `C`, `M`, `P`, `F`, `L` and `R`. Which one should a program match on, and why?
options:
  - text: The sqlstate in `C`, because the message text is translated and rewritten between versions
    correct: true
    explain: The message in `M` is for people. `S` is localised and `V` is the same severity unlocalised, so `V` is comparable but says only how bad it is. `F`, `L` and `R` are the server's own source file, line and function, which change when the server is recompiled - which is why regress mode masks them to `"SSSS"`.
  - text: The message in `M`, because it is the only field that says what went wrong
    why: It says it in prose, in the server's configured language, and the wording changes between releases.
  - text: The routine name in `R`, because it identifies the check that failed
    why: It names a function in the server's source and changes with the source.
  - text: The position in `P`, because it locates the problem
    why: It is a character offset for drawing a caret, and it is absent on errors that have no position.
```

```quiz
id: q-mf-scram-five-messages
question: A SCRAM connection added five messages to the handshake. What crossed the connection in them?
options:
  - text: Two nonces, the salt, the iteration count, the client's proof and the server's signature - never the password
    correct: true
    explain: The server offers mechanisms, the client sends a nonce, the server answers with its own nonce plus the salt and iterations, the client sends a proof computed from the password and both nonces, and the server sends a signature proving it also knew the verifier. Regress mode printed every payload as `'BBBB'`.
  - text: The password, encrypted with the server's certificate
    why: This cluster has `ssl` off and the exchange still worked; SCRAM does not encrypt the connection and never sends the password.
  - text: The password, hashed once with the role name as salt
    why: That describes the older `md5` method, which is a different set of messages.
  - text: The verifier from `pg_authid`, which the client compares against its own
    why: The verifier stays on the server; what the client proves is that it could have produced it.
```

```quiz
id: q-mf-ssl-request-before-startup
question: What is the eight byte `SSLRequest` with a body of `1234 5679`, and when is it sent?
options:
  - text: A request to encrypt the connection, sent before the startup packet, whose body is the number 80877103 in the field where a version would go
    correct: true
    explain: The value cannot be a real protocol version, which is how the server tells the two apart when reading the first bytes of a connection. The reply is one byte, `N` for no and `S` for yes. With `sslmode=prefer` the client carried on unencrypted; with `require` the client is the one that treated `N` as fatal.
  - text: The protocol version 12.34, requested by clients that want encryption
    why: It is one 32 bit number printed as two halves, deliberately outside the range of any version.
  - text: A message sent after authentication to upgrade the connection
    why: It is the first message on the connection, before the startup packet.
  - text: The server's offer of encryption, which the client accepts or declines
    why: It is a frontend message - the trace marks it `F` - and the server's one byte answer is the `SSLResponse`.
```

```quiz
id: q-mf-gssencmode-zero-messages
question: Asking for `gssencmode=require` failed with zero messages in the trace, while a wrong password failed with an `ErrorResponse`. What does the empty trace tell you?
options:
  - text: The connection failed in the client, before any bytes were sent
    correct: true
    explain: libpq needed a Kerberos credential cache, found none, and gave up without opening the connection. Every refusal from the server - `28P01`, `28000`, `3D000` - arrives as an `ErrorResponse`, so a trace with messages in it means the server made the decision.
  - text: The server closed the connection without saying anything
    why: Then the startup packet would be in the trace as a sent message.
  - text: GSSAPI messages are not traced by libpq
    why: The error names a missing credential cache, and the connection never reached the point of sending anything.
  - text: The trace file was overwritten by the error output
    why: Standard output and standard error went to separate files in every block of this lesson.
```

```quiz
id: q-mf-psycopg-execute-in-the-log
question: The Python driver's statement appeared in the server log on an `execute <unnamed>` line, with `$1` still in the text, rather than on a `statement` line. What does that tell you?
options:
  - text: It used the extended query protocol, parsing the statement and binding the parameter separately rather than putting the value into the string
    correct: true
    explain: A `statement` line is what the log writes for a `Query` message. An `execute` line is what it writes for the extended protocol, which is why the logged text still contains `$1` - the value never entered the statement at all.
  - text: It ran a server side prepared statement created earlier with `prepare`
    why: The name `<unnamed>` is the unnamed statement itself, created and discarded for this execution.
  - text: It used a different protocol version from libpq
    why: Its `full_protocol_version` was `30000`, the same 3.0 the tracer negotiated.
  - text: The driver asked the server to log it differently
    why: The log line follows from the message type the server received, not from anything the client requested.
```

## What to remember

- Every client the server speaks to uses one protocol. A simple query needs nine message types, and `psql`, a Java driver, a pooler and a replica are all sending the same bytes.
- `PQtrace` plus `PQsetTraceFlags(conn, PQTRACE_SUPPRESS_TIMESTAMPS | PQTRACE_REGRESS_MODE)` prints every message with the values that change per connection masked - object ids as `NNNN`, variable lengths as `NN`, the cancel key and the SASL payloads as `'BBBB'`, and the error fields `F`, `L` and `R` as `"SSSS"`. That is what makes a trace comparable between runs, and it is also what keeps secrets out of it.
- `F` is a message the frontend sent and `B` one the backend sent. The number after it is the message's length in bytes.
- `StartupMessage` has no type byte, because nothing before it says which protocol to read it as. It carries the version as two numbers and then a list of name and value pairs: `user`, `database`, `application_name`, `client_encoding`, and `options` for a string of command line switches.
- Fifteen `ParameterStatus` messages arrive unasked, and they are the settings a client cannot interpret a result without: `client_encoding`, `DateStyle`, `IntervalStyle`, `integer_datetimes`, `standard_conforming_strings`, `server_version`, `is_superuser`, `in_hot_standby` and the rest. A later change to one of them sends a fresh message.
- `BackendKeyData` is the process id and a cancel key - twelve bytes at protocol 3.0 and forty at 3.2, because four bytes of key is guessable. A cancel request travels on a second connection and the key is what entitles it to interrupt the first.
- `max_protocol_version=3.2` makes the startup packet say `3 2`. A `NegotiateProtocolVersion` message is the server saying it will speak something lower, or that it did not recognise a startup pair; getting none means the request was met exactly.
- `ReadyForQuery` ends every statement with one status byte: `I` idle, `T` in a transaction block, `E` in a failed one. That byte is how a driver knows the transaction state without asking, and how a pooler notices a connection handed back mid-transaction.
- `RowDescription` is the column count and then seven fields per column: name, table oid, column number, type oid, type length, type modifier, format code. A column number of `0` means the column is an expression. The type length field is two bytes and unsigned, so `text`, whose `typlen` is `-1`, prints as `65535`.
- `DataRow` is the column count and then a length and a value per column. At format code `0` the values are text, so the integer `1` crossed as one byte and a date as ten.
- `CommandComplete` carries the tag, and the tag is the only place a row count exists. `INSERT 0 2` is an always zero oid and then the count; `UPDATE 2`, `DELETE 1` and `SELECT 1` are the count alone; `CREATE TABLE` has none.
- Two statements in one `Query` produce two of everything and one `ReadyForQuery`, and `PQexec` keeps only the last result. They also run in one implicit transaction, so an error in the second rolls back the first - and the following `ReadyForQuery` says `I`, because the server opened and closed that transaction inside the one message.
- `ErrorResponse` and `NoticeResponse` are the same shape: a list of single letter fields terminated by a zero byte. `S` localised severity, `V` unlocalised, `C` sqlstate, `M` message, `P` position in characters, `W` context, `F`, `L` and `R` the server's source file, line and function. Match on `C`; everything else is for people or for the server's own developers.
- An empty query string is answered with `EmptyQueryResponse` rather than a `CommandComplete` with an empty tag, so a client counting completions stays right.
- A connection that runs nothing still costs nineteen messages. That number is why connection poolers exist.
- libpq's trace prints no `AuthenticationOk`. On a `trust` connection there is no line matching `Authentication` at all, and the only sign in the trace that authentication succeeded is that the parameter statuses started.
- SCRAM is five messages: `AuthenticationSASL` with the mechanism list, `SASLInitialResponse` with the client's nonce, `AuthenticationSASLContinue` with the server's nonce and the salt and the iteration count, `SASLResponse` with the client's proof, `AuthenticationSASLFinal` with the server's signature. The password never crosses the connection, and the last message is the server proving itself to the client.
- Every refusal from the server is an `ErrorResponse` before the connection is up: `28P01` a wrong password, `28000` either a `reject` rule or no matching rule at all, `3D000` a database that does not exist - which is checked after authentication, so the two are distinguishable.
- `SSLRequest` is eight bytes sent before the startup packet, its body the number 80877103 printed as `1234 5679` because it sits in the version field and could not be a version. The reply is one byte, `N` or `S`. `sslmode=prefer` carries on after `N`; `sslmode=require` is the client refusing to.
- A failure with zero messages in the trace is a client side failure - `gssencmode=require` with no credential cache never opened the connection. A trace with messages in it means the server decided.
- `Terminate` is four bytes and gets no reply. A client that closes the socket instead leaves a line in the log about an unexpected loss.
- `log_connections = 'all'` writes four lines per connection: received, authenticated with the `pg_hba.conf` line number that matched, authorized, and ready with the setup durations. `log_connections` and `log_disconnections` are `superuser-backend` context, so they have to be in the file - by the time a session could set them its own lines are already past.
- `pg_stat_activity` is the protocol connection seen from inside the server: `application_name` is the one from the startup packet, `client_addr` the socket's address, `backend_type` `client backend`.
- A driver that does not use libpq speaks the same protocol. `psycopg` reports `full_protocol_version` of `30000`, which is major times ten thousand plus minor, and answers `parameter_status` from the messages it cached during the handshake. Its statements appear in the log as `execute <unnamed>` rather than `statement:`, because it uses the extended protocol - the subject of the next lesson.
- The other server engine has one protocol version, `10`, which does not change from release to release, with capability bits negotiated per connection instead of a version; `max_allowed_packet` as a limit the protocol enforces; three encoding settings rather than one; and a second wire protocol on port 33060 using a different encoding entirely.
- The file based engine has no protocol, because it has no server. A statement is a function call in your own process, the nearest thing to a connection is an open file, and what the others settle with messages this one settles with locks.

## Practical tasks

```task
id: p-mf-one-connection-message-by-message
title: "One connection, message by message"
folder: /home/learner/lab/mf-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/mf-t1
  cd /home/learner/lab/mf-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f flow.txt startup.txt rows.txt tags.txt o.txt e.txt trace initdb.log lab.log s.db s.db-journal s.db-wal s.db-shm
  cat > trace.c <<'CEOF'
  /* trace.c -- connect with libpq, trace every protocol message, run each
     statement given on the command line, then close the connection. */
  #include <stdio.h>
  #include <string.h>
  #include <sys/select.h>
  #include <libpq-fe.h>
  int main(int argc, char **argv)
  {
      PGconn *conn;
      int i;
      if (argc < 2) {
          fprintf(stderr, "usage: trace \"conninfo\" [statement ...]\n");
          return 2;
      }
      conn = PQconnectStart(argv[1]);
      if (conn == NULL) {
          fprintf(stderr, "out of memory\n");
          return 2;
      }
      PQtrace(conn, stdout);
      PQsetTraceFlags(conn, PQTRACE_SUPPRESS_TIMESTAMPS | PQTRACE_REGRESS_MODE);
      for (;;) {
          PostgresPollingStatusType st = PQconnectPoll(conn);
          fd_set rs, ws;
          struct timeval tv;
          int sock;
          if (st == PGRES_POLLING_OK)
              break;
          if (st == PGRES_POLLING_FAILED) {
              fprintf(stderr, "connect failed: %s", PQerrorMessage(conn));
              PQfinish(conn);
              return 1;
          }
          sock = PQsocket(conn);
          FD_ZERO(&rs);
          FD_ZERO(&ws);
          if (st == PGRES_POLLING_READING)
              FD_SET(sock, &rs);
          else
              FD_SET(sock, &ws);
          tv.tv_sec = 5;
          tv.tv_usec = 0;
          if (select(sock + 1, &rs, &ws, NULL, &tv) <= 0) {
              fprintf(stderr, "timed out waiting for the server\n");
              PQfinish(conn);
              return 1;
          }
      }
      printf("= connected, protocol %d.%d\n",
             PQfullProtocolVersion(conn) / 10000,
             PQfullProtocolVersion(conn) % 10000);
      for (i = 2; i < argc; i++) {
          PGresult *r = PQexec(conn, argv[i]);
          ExecStatusType s = PQresultStatus(r);
          printf("= %s", PQresStatus(s));
          if (s == PGRES_TUPLES_OK)
              printf(", %d rows, %d columns", PQntuples(r), PQnfields(r));
          if (s == PGRES_COMMAND_OK && PQcmdTuples(r)[0] != '\0')
              printf(", %s rows affected", PQcmdTuples(r));
          if (s == PGRES_FATAL_ERROR || s == PGRES_NONFATAL_ERROR)
              printf(", sqlstate %s", PQresultErrorField(r, PG_DIAG_SQLSTATE));
          printf("\n");
          PQclear(r);
      }
      PQfinish(conn);
      printf("= closed\n");
      return 0;
  }
  CEOF
goal: |
  1. Build a cluster of your own in `pgd` on port 6128 with its socket in this folder, listening on `127.0.0.1`, with no log line prefix, autovacuum off, `log_connections` set to `all`, `log_disconnections` on and `log_statement` set to `all`, and start it. Compile `trace.c`, which this task has written for you, with `gcc -O2 -Wall -o trace trace.c -I"$(pg_config --includedir)" -lpq`. Stop the cluster and remove the directory at the end.
  2. Record in `flow.txt` the line the compile prints, then the port and the addresses the server listens on, then the whole trace of a connection that runs `select 1 as one` and nothing else, with the tracer's own lines, then a census of that trace counted by direction and message name, most frequent first.
  3. Record in `startup.txt` the fifteen settings the server volunteers, as one line of names in the order they arrived, then the startup packet and the row for a connection carrying `application_name=lab`, then the startup packet and the parameter status for one carrying `client_encoding=LATIN1`, then the startup packet and the row for one carrying `options='-c application_name=viaoptions'`, then the key data and the version at protocol 3.0, then the startup packet, the key data and the version with `max_protocol_version=3.2`, then how many `NegotiateProtocolVersion` messages arrive when 3.2 is both the floor and the ceiling, and the version that was negotiated.
  4. Record in `rows.txt` the row description and the data row for `select 1 as n, 'x'::text as t, '2026-01-01'::date as d`, then the object id, the name and the length of `int4`, `text` and `date` in the catalogue, then the row description, the data rows and the command complete for a three row select. Record in `tags.txt` the command completes and the tracer's readings for a create, an insert of two rows, an update, a delete, a select and a drop, then the last three lines of a one statement trace, then how many messages a connection that runs no statement at all produces, which of them the frontend sent, and how many lines of it mention authentication.
hints:
  - 'The tracer takes a connection string and then any number of statements, and prints a line starting with = after each one'
  - 'Nine message types do a simple query, and fifteen of the twenty-one the server sent are the same type'
  - 'The length field in a row description is two bytes and unsigned, which is why a variable length type reads 65535'
  - 'A connection that runs nothing still costs nineteen messages'
solution: |
  cd /home/learner/lab/mf-t1
  W=/home/learner/lab/mf-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 6128" "unix_socket_directories = '$W'" "listen_addresses = '127.0.0.1'" "log_line_prefix = ''" "autovacuum = off" "log_connections = 'all'" "log_disconnections = on" "log_statement = 'all'" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 6128 -d postgres -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 6128 -d postgres"
  C="host=127.0.0.1 port=6128 dbname=postgres user=learner sslmode=disable"
  gcc -O2 -Wall -o trace trace.c -I"$(pg_config --includedir)" -lpq && echo "compiled with no warnings" >> flow.txt
  $Q -tAc "select current_setting('port') as the_port, current_setting('listen_addresses') as listen_addresses" >> flow.txt
  ./trace "$C" "select 1 as one" > o.txt 2> e.txt
  cat o.txt >> flow.txt
  cat e.txt >> flow.txt
  awk -F'\t' 'NF >= 3 {print $1 "|" $3}' o.txt | sort | uniq -c | sort -rn >> flow.txt
  awk -F'\t' '$3 == "ParameterStatus" {print $4}' o.txt | tr -d '"' | awk '{print $1}' | paste -sd' ' - >> startup.txt
  ./trace "$C application_name=lab" "select current_setting('application_name') as application_name" > o.txt 2> e.txt
  grep -E "StartupMessage|DataRow" o.txt >> startup.txt
  ./trace "$C client_encoding=LATIN1" "select 1" > o.txt 2> e.txt
  grep -E "StartupMessage|client_encoding" o.txt >> startup.txt
  ./trace "$C options='-c application_name=viaoptions'" "select current_setting('application_name') as application_name" > o.txt 2> e.txt
  grep -E "StartupMessage|DataRow" o.txt >> startup.txt
  ./trace "$C" "select 1" > o.txt 2> e.txt
  grep -E "BackendKeyData|connected" o.txt >> startup.txt
  ./trace "$C max_protocol_version=3.2" "select 1" > o.txt 2> e.txt
  grep -E "StartupMessage|BackendKeyData|connected" o.txt >> startup.txt
  ./trace "$C min_protocol_version=3.2 max_protocol_version=3.2" "select 1" > o.txt 2> e.txt
  grep -cE "NegotiateProtocolVersion" o.txt >> startup.txt
  grep -E "connected" o.txt >> startup.txt
  ./trace "$C" "select 1 as n, 'x'::text as t, '2026-01-01'::date as d" > o.txt 2> e.txt
  grep -E "RowDescription|DataRow" o.txt >> rows.txt
  $Q -tAc "select oid, typname, typlen from pg_type where typname in ('int4', 'text', 'date') order by typname" >> rows.txt
  ./trace "$C" "select i as n from generate_series(1, 3) as i" > o.txt 2> e.txt
  grep -E "RowDescription|DataRow|CommandComplete" o.txt >> rows.txt
  ./trace "$C" "create table t (id int)" "insert into t values (1), (2)" "update t set id = id + 1" "delete from t where id = 2" "select * from t" "drop table t" > o.txt 2> e.txt
  grep -E "CommandComplete|= PGRES" o.txt >> tags.txt
  ./trace "$C" "select 1" > o.txt 2> e.txt
  tail -3 o.txt >> tags.txt
  ./trace "$C" > o.txt 2> e.txt
  grep -cE "^F|^B" o.txt >> tags.txt
  grep -E "^F" o.txt >> tags.txt
  grep -c Authentication o.txt >> tags.txt
  rm -f o.txt e.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "the whole flow of one query"
    run: cd /home/learner/lab/mf-t1 && test -s flow.txt && cat flow.txt
    expect: |
      compiled with no warnings
      6128|127.0.0.1
      F	40	StartupMessage	 3 0 "user" "learner" "database" "postgres"
      B	23	ParameterStatus	 "in_hot_standby" "off"
      B	25	ParameterStatus	 "integer_datetimes" "on"
      B	21	ParameterStatus	 "TimeZone" "Etc/UTC"
      B	27	ParameterStatus	 "IntervalStyle" "postgres"
      B	32	ParameterStatus	 "search_path" ""$user", public"
      B	20	ParameterStatus	 "is_superuser" "on"
      B	22	ParameterStatus	 "application_name" ""
      B	38	ParameterStatus	 "default_transaction_read_only" "off"
      B	26	ParameterStatus	 "scram_iterations" "4096"
      B	23	ParameterStatus	 "DateStyle" "ISO, MDY"
      B	35	ParameterStatus	 "standard_conforming_strings" "on"
      B	34	ParameterStatus	 "session_authorization" "learner"
      B	25	ParameterStatus	 "client_encoding" "UTF8"
      B	55	ParameterStatus	 "server_version" "18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)"
      B	25	ParameterStatus	 "server_encoding" "UTF8"
      B	12	BackendKeyData	 NNNN 'BBBB'
      B	5	ReadyForQuery	 I
      = connected, protocol 3.0
      F	20	Query	 "select 1 as one"
      B	28	RowDescription	 1 "one" NNNN 0 NNNN 4 -1 0
      B	11	DataRow	 1 1 '1'
      B	13	CommandComplete	 "SELECT 1"
      B	5	ReadyForQuery	 I
      = PGRES_TUPLES_OK, 1 rows, 1 columns
      F	4	Terminate
      = closed
           15 B|ParameterStatus
            2 B|ReadyForQuery
            1 F|Terminate
            1 F|StartupMessage
            1 F|Query
            1 B|RowDescription
            1 B|DataRow
            1 B|CommandComplete
            1 B|BackendKeyData
  - name: "the startup packet and what the server volunteers"
    run: cd /home/learner/lab/mf-t1 && test -s startup.txt && cat startup.txt
    expect: |
      in_hot_standby integer_datetimes TimeZone IntervalStyle search_path is_superuser application_name default_transaction_read_only scram_iterations DateStyle standard_conforming_strings session_authorization client_encoding server_version server_encoding
      F	61	StartupMessage	 3 0 "user" "learner" "database" "postgres" "application_name" "lab"
      B	13	DataRow	 1 3 'lab'
      F	63	StartupMessage	 3 0 "user" "learner" "database" "postgres" "client_encoding" "LATIN1"
      B	27	ParameterStatus	 "client_encoding" "LATIN1"
      F	79	StartupMessage	 3 0 "user" "learner" "database" "postgres" "options" "-c application_name=viaoptions"
      B	20	DataRow	 1 10 'viaoptions'
      B	12	BackendKeyData	 NNNN 'BBBB'
      = connected, protocol 3.0
      F	40	StartupMessage	 3 2 "user" "learner" "database" "postgres"
      B	40	BackendKeyData	 NNNN 'BBBB'
      = connected, protocol 3.2
      0
      = connected, protocol 3.2
  - name: "a row description read field by field"
    run: cd /home/learner/lab/mf-t1 && test -s rows.txt && cat rows.txt
    expect: |
      B	66	RowDescription	 3 "n" NNNN 0 NNNN 4 -1 0 "t" NNNN 0 NNNN 65535 -1 0 "d" NNNN 0 NNNN 4 -1 0
      B	30	DataRow	 3 1 '1' 1 'x' 10 '2026-01-01'
      1082|date|4
      23|int4|4
      25|text|-1
      B	26	RowDescription	 1 "n" NNNN 0 NNNN 4 -1 0
      B	11	DataRow	 1 1 '1'
      B	11	DataRow	 1 1 '2'
      B	11	DataRow	 1 1 '3'
      B	13	CommandComplete	 "SELECT 3"
  - name: "the tags, and a connection that asks nothing"
    run: cd /home/learner/lab/mf-t1 && test -s tags.txt && cat tags.txt
    expect: |
      B	17	CommandComplete	 "CREATE TABLE"
      = PGRES_COMMAND_OK
      B	15	CommandComplete	 "INSERT 0 2"
      = PGRES_COMMAND_OK, 2 rows affected
      B	13	CommandComplete	 "UPDATE 2"
      = PGRES_COMMAND_OK, 2 rows affected
      B	13	CommandComplete	 "DELETE 1"
      = PGRES_COMMAND_OK, 1 rows affected
      B	13	CommandComplete	 "SELECT 1"
      = PGRES_TUPLES_OK, 1 rows, 1 columns
      B	15	CommandComplete	 "DROP TABLE"
      = PGRES_COMMAND_OK
      = PGRES_TUPLES_OK, 1 rows, 1 columns
      F	4	Terminate
      = closed
      19
      F	40	StartupMessage	 3 0 "user" "learner" "database" "postgres"
      F	4	Terminate
      0
```

```task
id: p-mf-transaction-state-two-statements-and-the-fields
title: "Transaction state, two statements, and the fields of an error"
folder: /home/learner/lab/mf-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/mf-t2
  cd /home/learner/lab/mf-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f state.txt implicit.txt fields.txt drivers.txt o.txt e.txt trace initdb.log lab.log s.db s.db-journal s.db-wal s.db-shm
  cat > trace.c <<'CEOF'
  /* trace.c -- connect with libpq, trace every protocol message, run each
     statement given on the command line, then close the connection. */
  #include <stdio.h>
  #include <string.h>
  #include <sys/select.h>
  #include <libpq-fe.h>
  int main(int argc, char **argv)
  {
      PGconn *conn;
      int i;
      if (argc < 2) {
          fprintf(stderr, "usage: trace \"conninfo\" [statement ...]\n");
          return 2;
      }
      conn = PQconnectStart(argv[1]);
      if (conn == NULL) {
          fprintf(stderr, "out of memory\n");
          return 2;
      }
      PQtrace(conn, stdout);
      PQsetTraceFlags(conn, PQTRACE_SUPPRESS_TIMESTAMPS | PQTRACE_REGRESS_MODE);
      for (;;) {
          PostgresPollingStatusType st = PQconnectPoll(conn);
          fd_set rs, ws;
          struct timeval tv;
          int sock;
          if (st == PGRES_POLLING_OK)
              break;
          if (st == PGRES_POLLING_FAILED) {
              fprintf(stderr, "connect failed: %s", PQerrorMessage(conn));
              PQfinish(conn);
              return 1;
          }
          sock = PQsocket(conn);
          FD_ZERO(&rs);
          FD_ZERO(&ws);
          if (st == PGRES_POLLING_READING)
              FD_SET(sock, &rs);
          else
              FD_SET(sock, &ws);
          tv.tv_sec = 5;
          tv.tv_usec = 0;
          if (select(sock + 1, &rs, &ws, NULL, &tv) <= 0) {
              fprintf(stderr, "timed out waiting for the server\n");
              PQfinish(conn);
              return 1;
          }
      }
      printf("= connected, protocol %d.%d\n",
             PQfullProtocolVersion(conn) / 10000,
             PQfullProtocolVersion(conn) % 10000);
      for (i = 2; i < argc; i++) {
          PGresult *r = PQexec(conn, argv[i]);
          ExecStatusType s = PQresultStatus(r);
          printf("= %s", PQresStatus(s));
          if (s == PGRES_TUPLES_OK)
              printf(", %d rows, %d columns", PQntuples(r), PQnfields(r));
          if (s == PGRES_COMMAND_OK && PQcmdTuples(r)[0] != '\0')
              printf(", %s rows affected", PQcmdTuples(r));
          if (s == PGRES_FATAL_ERROR || s == PGRES_NONFATAL_ERROR)
              printf(", sqlstate %s", PQresultErrorField(r, PG_DIAG_SQLSTATE));
          printf("\n");
          PQclear(r);
      }
      PQfinish(conn);
      printf("= closed\n");
      return 0;
  }
  CEOF
goal: |
  1. Build a cluster of your own in `pgd` on port 6129 with its socket in this folder, listening on `127.0.0.1`, with no log line prefix, autovacuum off, `log_connections` set to `all`, `log_disconnections` on and `log_statement` set to `all`, and start it. Compile `trace.c`, which this task has written for you, with `gcc -O2 -Wall -o trace trace.c -I"$(pg_config --includedir)" -lpq`. Stop the cluster and remove the directory at the end.
  2. Record in `state.txt` the line the compile prints, then the port and the `log_statement` setting, then every ready for query message and every tracer reading for a connection that runs `begin`, a select, a select of a column that does not exist, another select and a `rollback`, then what the tracer printed on standard error.
  3. Record in `implicit.txt` the frontend messages, the row descriptions, the data rows, the command completes, the ready for queries and the tracer's reading for `select 1; select 2` sent as one query, then, for a connection that creates a table, sends `insert into t values (1); select nosuchcolumn` as one query, counts the rows and drops the table, every query, command complete, error response, data row and ready for query, with the error's file, line and routine fields collapsed.
  4. Record in `fields.txt` the error response for `select nosuchcolumn` with its fields collapsed the same way, then the notice responses and command completes for a `drop table if exists` of a table that is not there and a `do` block that raises a notice, and what the tracer printed on standard error. Record in `drivers.txt` every message of a connection that sends an empty query, leaving out the parameter statuses and the key data, then what Python's own driver reports for its protocol version, the server version, two parameter statuses, its transaction status and its own row in `pg_stat_activity`, then the last two statement or execute lines in the server's log.
hints:
  - 'The status byte on a ready for query is I when idle, T inside a transaction and E when the transaction has failed'
  - 'Two statements in one query message produce two of everything and one ready for query, and libpq keeps the last result'
  - 'An error in the middle of a multi statement query rolls back what came before it, and the status afterwards is I'
  - 'An error response and a notice response have the same fields, and the sqlstate is the one to match on'
solution: |
  cd /home/learner/lab/mf-t2
  W=/home/learner/lab/mf-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 6129" "unix_socket_directories = '$W'" "listen_addresses = '127.0.0.1'" "log_line_prefix = ''" "autovacuum = off" "log_connections = 'all'" "log_disconnections = on" "log_statement = 'all'" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 6129 -d postgres -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 6129 -d postgres"
  C="host=127.0.0.1 port=6129 dbname=postgres user=learner sslmode=disable"
  gcc -O2 -Wall -o trace trace.c -I"$(pg_config --includedir)" -lpq && echo "compiled with no warnings" >> state.txt
  $Q -tAc "select current_setting('port') as the_port, current_setting('log_statement') as log_statement" >> state.txt
  ./trace "$C" "begin" "select 1" "select nosuchcolumn" "select 1" "rollback" > o.txt 2> e.txt
  grep -E "ReadyForQuery|= PGRES" o.txt >> state.txt
  cat e.txt >> state.txt
  ./trace "$C" "select 1; select 2" > o.txt 2> e.txt
  grep -E "^F|RowDescription|DataRow|CommandComplete|ReadyForQuery|= PGRES" o.txt >> implicit.txt
  ./trace "$C" "create table t (id int)" "insert into t values (1); select nosuchcolumn" "select count(*) as rows_in_t from t" "drop table t" > o.txt 2> e.txt
  grep -E "^F.Query|CommandComplete|ErrorResponse|DataRow|ReadyForQuery" o.txt | sed -E 's/ F "SSSS".*$/ F "SSSS" L "SSSS" R "SSSS"/' >> implicit.txt
  ./trace "$C" "select nosuchcolumn" > o.txt 2> e.txt
  grep -E "ErrorResponse" o.txt | sed -E 's/ F "SSSS".*$/ F "SSSS" L "SSSS" R "SSSS"/' >> fields.txt
  ./trace "$C" "drop table if exists nosuchtable" "do \$\$ begin raise notice 'from the server'; end \$\$" > o.txt 2> e.txt
  grep -E "NoticeResponse|CommandComplete" o.txt | sed -E 's/ F "SSSS".*$/ F "SSSS" L "SSSS" R "SSSS"/' >> fields.txt
  cat e.txt >> fields.txt
  ./trace "$C" "" > o.txt 2> e.txt
  grep -E "^F|^B" o.txt | grep -vE "ParameterStatus|BackendKeyData" >> drivers.txt
  python3 -c "import psycopg; c = psycopg.connect('host=127.0.0.1 port=6129 dbname=postgres user=learner application_name=psycopg'); i = c.info; print('full_protocol_version', i.full_protocol_version); print('server_version', i.server_version); print('application_name', i.parameter_status('application_name')); print('server_encoding', i.parameter_status('server_encoding')); print('transaction_status', i.transaction_status); print('in the view', c.execute('select application_name, state from pg_stat_activity where pid = %s', (i.backend_pid,)).fetchone()); c.close()" >> drivers.txt
  grep -E "^LOG:  (statement|execute)" lab.log | tail -2 >> drivers.txt
  rm -f o.txt e.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "the transaction status byte"
    run: cd /home/learner/lab/mf-t2 && test -s state.txt && cat state.txt
    expect: |
      compiled with no warnings
      6129|all
      B	5	ReadyForQuery	 I
      B	5	ReadyForQuery	 T
      = PGRES_COMMAND_OK
      B	5	ReadyForQuery	 T
      = PGRES_TUPLES_OK, 1 rows, 1 columns
      B	5	ReadyForQuery	 E
      = PGRES_FATAL_ERROR, sqlstate 42703
      B	5	ReadyForQuery	 E
      = PGRES_FATAL_ERROR, sqlstate 25P02
      B	5	ReadyForQuery	 I
      = PGRES_COMMAND_OK
  - name: "two statements in one message"
    run: cd /home/learner/lab/mf-t2 && test -s implicit.txt && cat implicit.txt
    expect: |
      F	40	StartupMessage	 3 0 "user" "learner" "database" "postgres"
      B	5	ReadyForQuery	 I
      F	23	Query	 "select 1; select 2"
      B	33	RowDescription	 1 "?column?" NNNN 0 NNNN 4 -1 0
      B	11	DataRow	 1 1 '1'
      B	13	CommandComplete	 "SELECT 1"
      B	33	RowDescription	 1 "?column?" NNNN 0 NNNN 4 -1 0
      B	11	DataRow	 1 1 '2'
      B	13	CommandComplete	 "SELECT 1"
      B	5	ReadyForQuery	 I
      = PGRES_TUPLES_OK, 1 rows, 1 columns
      F	4	Terminate
      B	5	ReadyForQuery	 I
      B	17	CommandComplete	 "CREATE TABLE"
      B	5	ReadyForQuery	 I
      B	15	CommandComplete	 "INSERT 0 1"
      B	NN	ErrorResponse	 S "ERROR" V "ERROR" C "42703" M "column "nosuchcolumn" does not exist" P "34" F "SSSS" L "SSSS" R "SSSS"
      B	5	ReadyForQuery	 I
      B	11	DataRow	 1 1 '0'
      B	13	CommandComplete	 "SELECT 1"
      B	5	ReadyForQuery	 I
      B	15	CommandComplete	 "DROP TABLE"
      B	5	ReadyForQuery	 I
  - name: "the fields of an error and a notice"
    run: cd /home/learner/lab/mf-t2 && test -s fields.txt && cat fields.txt
    expect: |
      B	NN	ErrorResponse	 S "ERROR" V "ERROR" C "42703" M "column "nosuchcolumn" does not exist" P "8" F "SSSS" L "SSSS" R "SSSS"
      B	NN	NoticeResponse	 S "NOTICE" V "NOTICE" C "00000" M "table "nosuchtable" does not exist, skipping" F "SSSS" L "SSSS" R "SSSS"
      B	15	CommandComplete	 "DROP TABLE"
      B	NN	NoticeResponse	 S "NOTICE" V "NOTICE" C "00000" M "from the server" W "PL/pgSQL function inline_code_block line 1 at RAISE" F "SSSS" L "SSSS" R "SSSS"
      B	7	CommandComplete	 "DO"
      NOTICE:  table "nosuchtable" does not exist, skipping
      NOTICE:  from the server
  - name: "an empty query, and a second driver"
    run: cd /home/learner/lab/mf-t2 && test -s drivers.txt && cat drivers.txt
    expect: |
      F	40	StartupMessage	 3 0 "user" "learner" "database" "postgres"
      B	5	ReadyForQuery	 I
      F	5	Query	 ""
      B	4	EmptyQueryResponse
      B	5	ReadyForQuery	 I
      F	4	Terminate
      full_protocol_version 30000
      server_version 180006
      application_name psycopg
      server_encoding UTF8
      transaction_status 0
      in the view ('psycopg', 'active')
      LOG:  statement: BEGIN
      LOG:  execute <unnamed>: select application_name, state from pg_stat_activity where pid = $1
```

```task
id: p-mf-authentication-encryption-and-the-other-engines
title: "Authentication, encryption, and the other engines"
folder: /home/learner/lab/mf-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/mf-t3
  cd /home/learner/lab/mf-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f auth.txt refusals.txt logs.txt engines.txt o.txt e.txt trace initdb.log lab.log s.db s.db-journal s.db-wal s.db-shm
  cat > trace.c <<'CEOF'
  /* trace.c -- connect with libpq, trace every protocol message, run each
     statement given on the command line, then close the connection. */
  #include <stdio.h>
  #include <string.h>
  #include <sys/select.h>
  #include <libpq-fe.h>
  int main(int argc, char **argv)
  {
      PGconn *conn;
      int i;
      if (argc < 2) {
          fprintf(stderr, "usage: trace \"conninfo\" [statement ...]\n");
          return 2;
      }
      conn = PQconnectStart(argv[1]);
      if (conn == NULL) {
          fprintf(stderr, "out of memory\n");
          return 2;
      }
      PQtrace(conn, stdout);
      PQsetTraceFlags(conn, PQTRACE_SUPPRESS_TIMESTAMPS | PQTRACE_REGRESS_MODE);
      for (;;) {
          PostgresPollingStatusType st = PQconnectPoll(conn);
          fd_set rs, ws;
          struct timeval tv;
          int sock;
          if (st == PGRES_POLLING_OK)
              break;
          if (st == PGRES_POLLING_FAILED) {
              fprintf(stderr, "connect failed: %s", PQerrorMessage(conn));
              PQfinish(conn);
              return 1;
          }
          sock = PQsocket(conn);
          FD_ZERO(&rs);
          FD_ZERO(&ws);
          if (st == PGRES_POLLING_READING)
              FD_SET(sock, &rs);
          else
              FD_SET(sock, &ws);
          tv.tv_sec = 5;
          tv.tv_usec = 0;
          if (select(sock + 1, &rs, &ws, NULL, &tv) <= 0) {
              fprintf(stderr, "timed out waiting for the server\n");
              PQfinish(conn);
              return 1;
          }
      }
      printf("= connected, protocol %d.%d\n",
             PQfullProtocolVersion(conn) / 10000,
             PQfullProtocolVersion(conn) % 10000);
      for (i = 2; i < argc; i++) {
          PGresult *r = PQexec(conn, argv[i]);
          ExecStatusType s = PQresultStatus(r);
          printf("= %s", PQresStatus(s));
          if (s == PGRES_TUPLES_OK)
              printf(", %d rows, %d columns", PQntuples(r), PQnfields(r));
          if (s == PGRES_COMMAND_OK && PQcmdTuples(r)[0] != '\0')
              printf(", %s rows affected", PQcmdTuples(r));
          if (s == PGRES_FATAL_ERROR || s == PGRES_NONFATAL_ERROR)
              printf(", sqlstate %s", PQresultErrorField(r, PG_DIAG_SQLSTATE));
          printf("\n");
          PQclear(r);
      }
      PQfinish(conn);
      printf("= closed\n");
      return 0;
  }
  CEOF
goal: |
  1. Build a cluster of your own in `pgd` on port 6130 with its socket in this folder, listening on `127.0.0.1`, with no log line prefix, autovacuum off, `log_connections` set to `all`, `log_disconnections` on and `log_statement` set to `all`, and start it. Compile `trace.c`, which this task has written for you, with `gcc -O2 -Wall -o trace trace.c -I"$(pg_config --includedir)" -lpq`. Then replace `pgd/pg_hba.conf` with four rules - the socket trusted for everyone, `learner` trusted over `127.0.0.1`, `scramrole` on `scram-sha-256` and `rejectrole` rejected - create those two roles with the password `labpass`, and reload. Stop the cluster and remove the directory at the end.
  2. Record in `auth.txt` the line the compile prints, then the port and whether SSL is on, then both roles with whether they may log in, whether they have a verifier and the first thirteen characters of it, then every rule of the file as the catalogue reads it, then the direction and name of every message a SCRAM connection exchanges, leaving out the parameter statuses.
  3. Record in `refusals.txt` the error response and the client's own message for a wrong password, then the error response for the rejected role, then for a database that does not exist, then for a role no rule matches, each with the file, line and routine fields collapsed, then the first three lines of a trace at `sslmode=prefer`, then the first two lines and the client's message at `sslmode=require`, then how many messages are traced with `gssencmode=require` and what the client said.
  4. Record in `logs.txt` the four lines the server wrote about its last connection with the port and the durations masked, then the last two statements it logged, then the last disconnection with the session time and the port masked, then the row `pg_stat_activity` holds for a connection whose application name came from the environment. Record in `engines.txt` the other server's protocol version, port, socket, maximum packet size and secure transport setting, then its second protocol's port, socket and hello notice with how many settings that protocol has, then its three connection character set settings, then every setting whose name mentions the protocol, then the file based engine's version, a query answered with no server running, a table created in a new file with its row count, the database list of that connection, and every compile option that mentions threads.
hints:
  - 'Five messages pass between the startup packet and the key data on a SCRAM connection, and none of them is the password'
  - 'A refusal from the server arrives as an error response; a refusal from the client leaves the trace empty'
  - 'log_connections set to all writes four lines per connection, and the authenticated line names the rule that matched'
  - 'The other server has one protocol version and a second protocol on another port, and the file based engine has none'
solution: |
  cd /home/learner/lab/mf-t3
  W=/home/learner/lab/mf-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 6130" "unix_socket_directories = '$W'" "listen_addresses = '127.0.0.1'" "log_line_prefix = ''" "autovacuum = off" "log_connections = 'all'" "log_disconnections = on" "log_statement = 'all'" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 6130 -d postgres -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 6130 -d postgres"
  C="host=127.0.0.1 port=6130 dbname=postgres user=learner sslmode=disable"
  gcc -O2 -Wall -o trace trace.c -I"$(pg_config --includedir)" -lpq && echo "compiled with no warnings" >> auth.txt
  $Q -tAc "select current_setting('port') as the_port, current_setting('ssl') as ssl" >> auth.txt
  printf '%s\n' "local all all trust" "host all learner 127.0.0.1/32 trust" "host all scramrole 127.0.0.1/32 scram-sha-256" "host all rejectrole 127.0.0.1/32 reject" > pgd/pg_hba.conf
  $Q -q -c "create role scramrole login password 'labpass'" -c "create role rejectrole login password 'labpass'"
  pg_ctl -D pgd reload > /dev/null 2>&1
  sleep 1
  $Q -tAc "select rolname, rolcanlogin, rolpassword is not null as has_a_verifier, left(rolpassword, 13) as verifier_starts_with from pg_authid where rolname in ('scramrole', 'rejectrole') order by rolname" >> auth.txt
  $Q -tAc "select line_number, type, database, user_name, address, auth_method from pg_hba_file_rules order by line_number" >> auth.txt
  PGPASSWORD=labpass ./trace "host=127.0.0.1 port=6130 dbname=postgres user=scramrole sslmode=disable" "select current_user" > o.txt 2> e.txt
  awk -F'\t' 'NF >= 3 {print $1, $3}' o.txt | grep -vE "ParameterStatus" >> auth.txt
  PGPASSWORD=wrongpass ./trace "host=127.0.0.1 port=6130 dbname=postgres user=scramrole sslmode=disable" "select 1" > o.txt 2> e.txt
  grep -E "ErrorResponse" o.txt | sed -E 's/ F "SSSS".*$/ F "SSSS" L "SSSS" R "SSSS"/' >> refusals.txt
  cat e.txt >> refusals.txt
  PGPASSWORD=labpass ./trace "host=127.0.0.1 port=6130 dbname=postgres user=rejectrole sslmode=disable" "select 1" > o.txt 2> e.txt
  grep -E "ErrorResponse" o.txt | sed -E 's/ F "SSSS".*$/ F "SSSS" L "SSSS" R "SSSS"/' >> refusals.txt
  ./trace "host=127.0.0.1 port=6130 dbname=nosuchdb user=learner sslmode=disable" "select 1" > o.txt 2> e.txt
  grep -E "ErrorResponse" o.txt | sed -E 's/ F "SSSS".*$/ F "SSSS" L "SSSS" R "SSSS"/' >> refusals.txt
  ./trace "host=127.0.0.1 port=6130 dbname=postgres user=nosuchrole sslmode=disable" "select 1" > o.txt 2> e.txt
  grep -E "ErrorResponse" o.txt | sed -E 's/ F "SSSS".*$/ F "SSSS" L "SSSS" R "SSSS"/' >> refusals.txt
  ./trace "host=127.0.0.1 port=6130 dbname=postgres user=learner sslmode=prefer" "select 1" > o.txt 2> e.txt
  head -3 o.txt >> refusals.txt
  ./trace "host=127.0.0.1 port=6130 dbname=postgres user=learner sslmode=require" "select 1" > o.txt 2> e.txt
  head -2 o.txt >> refusals.txt
  cat e.txt >> refusals.txt
  ./trace "$C gssencmode=require" "select 1" > o.txt 2> e.txt
  grep -cE "^F|^B" o.txt >> refusals.txt
  cat e.txt >> refusals.txt
  ./trace "$C" "select 1" > o.txt 2> e.txt
  ./trace "$C" "select 1" > o.txt 2> e.txt
  grep -E "connection (received|authenticated|authorized|ready)" lab.log | tail -4 | sed -E "s/port=[0-9]+/port=N/; s/total=[0-9.]+ ms/total=N ms/; s/fork=[0-9.]+ ms/fork=N ms/; s/authentication=[0-9.]+ ms/authentication=N ms/" >> logs.txt
  grep -E "^LOG:  statement:" lab.log | tail -2 >> logs.txt
  grep -E "^LOG:  disconnection" lab.log | tail -1 | sed -E "s/session time: [0-9:.]+/session time: N/; s/port=[0-9]+/port=N/" >> logs.txt
  PGAPPNAME=lab psql -w -X -h 127.0.0.1 -p 6130 -d postgres -tAc "select application_name, usename, datname, backend_type, state, client_addr from pg_stat_activity where pid = pg_backend_pid()" >> logs.txt
  mysql learner -e "show variables where variable_name in ('protocol_version', 'port', 'socket', 'max_allowed_packet', 'require_secure_transport')" >> engines.txt
  mysql learner -e "show variables where variable_name in ('mysqlx_port', 'mysqlx_socket', 'mysqlx_enable_hello_notice')" >> engines.txt
  mysql learner -N -e "select count(*) as mysqlx_settings from performance_schema.global_variables where variable_name like 'mysqlx%'" >> engines.txt
  mysql learner -e "show variables where variable_name in ('character_set_client', 'character_set_connection', 'collation_connection')" >> engines.txt
  mysql learner -N -e "select variable_name from performance_schema.global_variables where variable_name like '%protocol%' order by 1" >> engines.txt
  sqlite3 --version | cut -d' ' -f1 >> engines.txt
  sqlite3 ":memory:" "select sqlite_version() as version, 1 as rows_with_no_server_running" >> engines.txt
  rm -f s.db
  sqlite3 s.db "create table a (id integer primary key); insert into a values (1); select count(*) as rows_in_a from a" >> engines.txt
  sqlite3 s.db "select seq, name, file from pragma_database_list" >> engines.txt
  sqlite3 ":memory:" "select compile_options from pragma_compile_options where compile_options like '%THREAD%' order by 1" >> engines.txt
  rm -f o.txt e.txt s.db
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "the five messages of SCRAM"
    run: cd /home/learner/lab/mf-t3 && test -s auth.txt && cat auth.txt
    expect: |
      compiled with no warnings
      6130|off
      rejectrole|t|t|SCRAM-SHA-256
      scramrole|t|t|SCRAM-SHA-256
      1|local|{all}|{all}||trust
      2|host|{all}|{learner}|127.0.0.1|trust
      3|host|{all}|{scramrole}|127.0.0.1|scram-sha-256
      4|host|{all}|{rejectrole}|127.0.0.1|reject
      F StartupMessage
      B AuthenticationSASL
      F SASLInitialResponse
      B AuthenticationSASLContinue
      F SASLResponse
      B AuthenticationSASLFinal
      B BackendKeyData
      B ReadyForQuery
      F Query
      B RowDescription
      B DataRow
      B CommandComplete
      B ReadyForQuery
      F Terminate
  - name: "four refusals and two kinds of encryption"
    run: cd /home/learner/lab/mf-t3 && test -s refusals.txt && cat refusals.txt
    expect: |
      B	NN	ErrorResponse	 S "FATAL" V "FATAL" C "28P01" M "password authentication failed for user "scramrole"" F "SSSS" L "SSSS" R "SSSS"
      connect failed: connection to server at "127.0.0.1", port 6130 failed: FATAL:  password authentication failed for user "scramrole"
      B	NN	ErrorResponse	 S "FATAL" V "FATAL" C "28000" M "pg_hba.conf rejects connection for host "127.0.0.1", user "rejectrole", database "postgres", no encryption" F "SSSS" L "SSSS" R "SSSS"
      B	NN	ErrorResponse	 S "FATAL" V "FATAL" C "3D000" M "database "nosuchdb" does not exist" F "SSSS" L "SSSS" R "SSSS"
      B	NN	ErrorResponse	 S "FATAL" V "FATAL" C "28000" M "no pg_hba.conf entry for host "127.0.0.1", user "nosuchrole", database "postgres", no encryption" F "SSSS" L "SSSS" R "SSSS"
      F	8	SSLRequest	 1234 5679
      B	1	SSLResponse	 N
      F	40	StartupMessage	 3 0 "user" "learner" "database" "postgres"
      F	8	SSLRequest	 1234 5679
      B	1	SSLResponse	 N
      connect failed: connection to server at "127.0.0.1", port 6130 failed: server does not support SSL, but SSL was required
      0
      connect failed: GSSAPI encryption required but no credential cache
  - name: "the server's own account of the connection"
    run: cd /home/learner/lab/mf-t3 && test -s logs.txt && cat logs.txt
    expect: |
      LOG:  connection received: host=127.0.0.1 port=N
      LOG:  connection authenticated: user="learner" method=trust (/home/learner/lab/mf-t3/pgd/pg_hba.conf:2)
      LOG:  connection authorized: user=learner database=postgres
      LOG:  connection ready: setup total=N ms, fork=N ms, authentication=N ms
      LOG:  statement: select 1
      LOG:  statement: select 1
      LOG:  disconnection: session time: N user=learner database=postgres host=127.0.0.1 port=N
      lab|learner|postgres|client backend|active|127.0.0.1
  - name: "one protocol version, two protocols, and none"
    run: cd /home/learner/lab/mf-t3 && test -s engines.txt && cat engines.txt
    expect: |
      Variable_name	Value
      max_allowed_packet	67108864
      port	3306
      protocol_version	10
      require_secure_transport	OFF
      socket	/var/run/mysqld/mysqld.sock
      Variable_name	Value
      mysqlx_enable_hello_notice	ON
      mysqlx_port	33060
      mysqlx_socket	/var/run/mysqld/mysqlx.sock
      29
      Variable_name	Value
      character_set_client	utf8mb4
      character_set_connection	utf8mb4
      collation_connection	utf8mb4_0900_ai_ci
      protocol_compression_algorithms
      protocol_version
      replica_compressed_protocol
      slave_compressed_protocol
      3.46.1
      3.46.1|1
      1
      0|main|/home/learner/lab/mf-t3/s.db
      DEFAULT_WORKER_THREADS=0
      MAX_WORKER_THREADS=8
      MUTEX_PTHREADS
      THREADSAFE=1
```
