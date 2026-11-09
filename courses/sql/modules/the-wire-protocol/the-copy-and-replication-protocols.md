---
id: the-copy-and-replication-protocols
title: "Copy and replication"
objective: "Describe the copy subprotocol, and the physical and logical replication streams built on top of it."
objectives:
  - "Read a copy out and a copy in as the messages they are, in both directions."
  - "Say what the text, CSV and binary formats put on the wire, and who decides which."
  - "Explain what a replication connection is, and what CopyBoth buys that CopyOut does not."
  - "Follow one transaction from a logical slot's plugin to the bytes pgoutput sends."
---

The two lessons before this one read the protocol as request and reply. A statement goes out, a result comes back, and the connection returns to idle with a `ReadyForQuery`. The simple query protocol does that in two messages and the extended one in six, but the shape is the same: the client speaks, the server answers, and neither of them is in the middle of anything when it is over.

There is a third shape, and this lesson is about it. In the middle of an ordinary query the server can say *stop talking to me the normal way, I am about to hand you a stream*, and until that stream ends the usual rules are suspended. The server does this with one of three messages, and which one it sends says who gets to speak: `CopyOutResponse` means the server will send and the client will listen, `CopyInResponse` means the opposite, and `CopyBothResponse` means both at once, indefinitely.

That mode is called copy, and `COPY` the SQL command is only its first user. The third shape, `CopyBoth`, is the one worth the whole second half of the lesson, because a connection that never goes back to idle and carries bytes in both directions is exactly what replication needs. Physical replication is a byte-for-byte stream of the write-ahead log inside a `CopyBoth`. Logical replication is a stream of decoded changes inside the same thing. Neither has a message protocol of its own; both are payloads in the copy subprotocol.

So this lesson reads `COPY` as a protocol rather than as a bulk loader, and then reads the two streams that are built on top of it.

## The lab

A cluster of its own on a port of its own, as in the rest of this module, with four settings that are not the usual ones.

`wal_level = logical` is first because nothing in the second half of the lesson works below it: a logical slot cannot be created at `replica`, and the setting is `postmaster` context, so it has to be in the file before the server starts rather than set later from a session. `max_wal_senders = 4` is the number of streaming connections the cluster will accept at once, and every `START_REPLICATION`, every `pg_receivewal` and every `pg_basebackup` in the lesson takes one of them. `max_replication_slots = 8` is the number of slots that can exist, and slots are the one piece of state in this lesson that outlives the connection that made it, so a lesson that creates several needs room for them. `log_statement = 'all'` is there so that the log can be read at the end as the server's own account of everything the lesson sent, replication commands included.

The other two, `autovacuum = off` and an empty `log_line_prefix`, are the same as every lab in this module and for the same reason: they are what makes the numbers and the log reproduce.

```console runnable
$ cd /home/learner/lab && if [ -d cp/pgd ]; then pg_ctl -D cp/pgd -m immediate stop > /dev/null 2>&1; fi; rm -rf cp && mkdir -p cp && cd cp && cp ../ctrace.c . && initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && printf '%s\n' "port = 6135" "unix_socket_directories = '/home/learner/lab/cp'" "listen_addresses = '127.0.0.1'" "log_line_prefix = ''" "autovacuum = off" "log_statement = 'all'" "wal_level = logical" "max_wal_senders = 4" "max_replication_slots = 8" >> pgd/postgresql.conf && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h /home/learner/lab/cp -p 6135 -d postgres -q && break; sleep 1; done; psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -tAc "select current_setting('port') as the_port, current_setting('wal_level') as wal_level, current_setting('max_wal_senders') as senders, current_setting('max_replication_slots') as slots"
6135|logical|4|8
```

The reading back confirms all four. The table is small on purpose, because the point of every block below is the shape of the messages and not the volume.

```console runnable
$ psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -c "create table t (id int primary key, v int, name text)" -c "insert into t select i, i % 10, 'row ' || i from generate_series(1, 5) as i" -c "select count(*) as rows from t"
CREATE TABLE
INSERT 0 5
 rows 
------
    5
(1 row)
```

## The program

The tracer is the same idea as the previous two lessons': a short C program that connects, turns `PQtrace` on once the connection is up, and therefore prints nothing of the handshake. What it adds is the copy calls, because a copy cannot be driven by `PQexec` alone. Sending rows needs `PQputCopyData` and `PQputCopyEnd`, receiving them needs `PQgetCopyData`, and the replication modes need all of that plus the ability to stop reading at a count.

The last point is not a convenience. A replication stream has no end: the server sends what there is and then waits for more, forever. A program that loops until the data runs out never returns, so the `logical` and `phys` modes take the number of messages to read and stop there.

One detail in `drain` matters for the second half. For an ordinary copy it prints the size of each chunk. For a replication stream it also prints the chunk's first byte, because inside a replication `CopyData` the payload begins with a message type of its own.

```c
/* ctrace.c -- drive the copy and replication subprotocols through libpq and trace them.
   The handshake is not traced: tracing starts once the connection is up,
   so every line below belongs to the copy subprotocol or to replication.

   usage: ctrace "conninfo" <mode> [arguments ...]
   modes: out <sql>                   copy to stdout, read every CopyData
          binout <sql>                the same, in the binary format
          in <sql> <row> [row ...]    copy from stdin, send CopyData, then CopyDone
          fail <sql> <row>            copy from stdin, then CopyFail
          ident                       IDENTIFY_SYSTEM on a replication connection
          logical <slot> <n>          START_REPLICATION on a logical slot, read n messages
          phys <n>                    START_REPLICATION on the physical stream, read n messages

   A row is given without its newline: ctrace appends the one the format needs.
*/
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <libpq-fe.h>

static void show(PGresult *r)
{
    ExecStatusType s = PQresultStatus(r);
    printf("= %s", PQresStatus(s));
    if (s == PGRES_TUPLES_OK)
        printf(", %d rows, %d columns", PQntuples(r), PQnfields(r));
    if (s == PGRES_COMMAND_OK && PQcmdTuples(r)[0])
        printf(", %s rows affected", PQcmdTuples(r));
    if (s == PGRES_FATAL_ERROR)
        printf(", sqlstate %s", PQresultErrorField(r, PG_DIAG_SQLSTATE));
    printf("\n");
    fflush(stdout);
}

static PGconn *open_traced(const char *info)
{
    PGconn *c = PQconnectdb(info);
    if (PQstatus(c) != CONNECTION_OK) {
        printf("= not connected: %s", PQerrorMessage(c));
        fflush(stdout);
        exit(1);
    }
    PQtrace(c, stdout);
    PQsetTraceFlags(c, PQTRACE_SUPPRESS_TIMESTAMPS | PQTRACE_REGRESS_MODE);
    printf("= connected, protocol %d.%d\n", PQfullProtocolVersion(c) / 10000,
           PQfullProtocolVersion(c) % 10000);
    fflush(stdout);
    return c;
}

static int put_row(PGconn *c, const char *row)
{
    char buf[1024];
    int n = snprintf(buf, sizeof(buf), "%s\n", row);
    return PQputCopyData(c, buf, n);
}

static void drain(PGconn *c, int limit, int tag)
{
    char *buf = NULL;
    int n, got = 0;
    while ((n = PQgetCopyData(c, &buf, 0)) > 0) {
        got++;
        if (tag)
            printf("= CopyData '%c' of %d bytes\n", buf[0], n);
        else if (limit == 0)
            printf("= CopyData of %d bytes\n", n);
        PQfreemem(buf);
        buf = NULL;
        if (limit > 0 && got >= limit)
            break;
    }
    if (n == -1)
        printf("= end of copy data after %d messages\n", got);
    else if (n == -2)
        printf("= copy read failed: %s", PQerrorMessage(c));
    else
        printf("= stopped after %d messages\n", got);
    fflush(stdout);
}

int main(int argc, char **argv)
{
    PGconn *c;
    PGresult *r;
    int i;

    if (argc < 3) {
        printf("usage: ctrace \"conninfo\" <mode> [arguments ...]\n");
        return 2;
    }
    c = open_traced(argv[1]);

    if (strcmp(argv[2], "out") == 0 || strcmp(argv[2], "binout") == 0) {
        r = PQexec(c, argv[3]);
        show(r);
        PQclear(r);
        drain(c, 0, 0);
        r = PQgetResult(c);
        show(r);
        PQclear(r);
    } else if (strcmp(argv[2], "in") == 0) {
        r = PQexec(c, argv[3]);
        show(r);
        PQclear(r);
        for (i = 4; i < argc; i++)
            if (put_row(c, argv[i]) != 1)
                printf("= put failed: %s", PQerrorMessage(c));
        if (PQputCopyEnd(c, NULL) != 1)
            printf("= end failed: %s", PQerrorMessage(c));
        r = PQgetResult(c);
        show(r);
        PQclear(r);
    } else if (strcmp(argv[2], "fail") == 0) {
        r = PQexec(c, argv[3]);
        show(r);
        PQclear(r);
        put_row(c, argv[4]);
        if (PQputCopyEnd(c, "the loader gave up") != 1)
            printf("= end failed: %s", PQerrorMessage(c));
        r = PQgetResult(c);
        show(r);
        PQclear(r);
    } else if (strcmp(argv[2], "ident") == 0) {
        r = PQexec(c, "IDENTIFY_SYSTEM");
        show(r);
        if (PQntuples(r) == 1)
            printf("= timeline %s, database %s\n", PQgetvalue(r, 0, 1), PQgetvalue(r, 0, 3));
        PQclear(r);
    } else if (strcmp(argv[2], "logical") == 0) {
        char cmd[256];
        snprintf(cmd, sizeof(cmd), "START_REPLICATION SLOT %s LOGICAL 0/0", argv[3]);
        r = PQexec(c, cmd);
        show(r);
        PQclear(r);
        drain(c, atoi(argv[4]), 1);
    } else if (strcmp(argv[2], "phys") == 0) {
        char cmd[256];
        r = PQexec(c, "IDENTIFY_SYSTEM");
        snprintf(cmd, sizeof(cmd), "START_REPLICATION %s TIMELINE %s",
                 PQgetvalue(r, 0, 2), PQgetvalue(r, 0, 1));
        PQclear(r);
        r = PQexec(c, cmd);
        show(r);
        PQclear(r);
        drain(c, atoi(argv[3]), 1);
    } else {
        printf("= no such mode\n");
        PQfinish(c);
        return 2;
    }
    fflush(stdout);
    PQfinish(c);
    printf("= closed\n");
    return 0;
}
```

```console runnable
$ gcc -O2 -Wall -o ctrace ctrace.c -I"$(pg_config --includedir)" -lpq && echo "compiled with no warnings" && pg_config --version && ./ctrace; echo "[exit $?]"
compiled with no warnings
PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
usage: ctrace "conninfo" <mode> [arguments ...]
[exit 2]
```

Compiled with no warnings, against the server's own headers, and run with no arguments it prints its usage and exits 2. That `[exit 2]` is the program's own status echoed by the block, not a failure of the block.

## One copy out, message by message

The first copy is a `COPY (query) TO STDOUT` through the tracer, for three rows.

```console runnable
$ ./ctrace "host=127.0.0.1 port=6135 dbname=postgres user=learner sslmode=disable" out "copy (select id, name from t order by id limit 3) to stdout"
= connected, protocol 3.0
F	64	Query	 "copy (select id, name from t order by id limit 3) to stdout"
B	11	CopyOutResponse	 \x00 2 0 0
= PGRES_COPY_OUT
B	12	CopyData	 'BBBB'
= CopyData of 8 bytes
B	12	CopyData	 'BBBB'
= CopyData of 8 bytes
B	12	CopyData	 'BBBB'
= CopyData of 8 bytes
= end of copy data after 3 messages
B	4	CopyDone
B	11	CommandComplete	 "COPY 3"
= PGRES_COMMAND_OK, 3 rows affected
F	4	Terminate
= closed
```

Read it from the top.

`F 64 Query` is the first surprise, and it is the whole reason this is a subprotocol rather than a protocol. A copy starts as an ordinary simple query. There is no special message to begin one; the client sends the statement as text exactly as it would send a `select`, and the mode change happens in the reply.

`B 11 CopyOutResponse \x00 2 0 0` is that reply. Eleven bytes, and they account for themselves: four for the length field, one for the overall format, two for the column count, and two per column for that column's format. The fields read as an overall format of `\x00`, which is text, a column count of 2, and then a format code of 0 for each of the two columns. After this message the server will send nothing but copy messages until the copy ends, and libpq tells the program so by returning `PGRES_COPY_OUT`.

Then three `CopyData` messages of 12 bytes each. The payload prints as `'BBBB'` because the tracer was started with `PQTRACE_REGRESS_MODE`, which masks variable payloads so that a trace is comparable between runs; the program's own line underneath gives the real size, 8 bytes. Twelve on the wire is four bytes of length plus eight of data, and the eight is one row. One `CopyData` is one row here, but that is a property of this format and not of the protocol: the protocol says a `CopyData` carries some of the stream and nothing about where the rows fall inside it.

`= end of copy data after 3 messages` is `PQgetCopyData` returning -1, which is how libpq says the stream is over. The `B 4 CopyDone` on the next line is the four-byte message that ended it, traced as libpq finishes with it. The two lines are written by two different pieces of code, so their order tells you the program was told the data had ended at the same moment the message that ended it was being consumed, not that the data ended before the `CopyDone` arrived.

`B 11 CommandComplete "COPY 3"` closes the statement the way any statement is closed, and the tag carries the row count, so `PQcmdTuples` reports 3 rows affected. This is the same `CommandComplete` as in the two previous lessons, with the same rule about its tag being the only place a count lives.

One message is missing, and it is worth saying out loud rather than leaving as a puzzle. There is no `ReadyForQuery` in this trace. The server sent one, because the simple query protocol always does, but this program stopped calling `PQgetResult` after the command result and then closed the connection, so libpq never read it and the trace never printed it. A trace is a record of what the client processed, which is not quite the same as a record of what crossed the wire. The `IDENTIFY_SYSTEM` block further down, which runs a copy-free `PQexec` to completion, does show the `ReadyForQuery`.

The census of the same thing for the whole five-row table reads the same way with a bigger middle.

```console runnable
$ ./ctrace "host=127.0.0.1 port=6135 dbname=postgres user=learner sslmode=disable" out "copy t to stdout" | awk -F'\t' 'NF >= 3 {print $1 "|" $3}' | sort | uniq -c
      1 B|CommandComplete
      5 B|CopyData
      1 B|CopyDone
      1 B|CopyOutResponse
      1 F|Query
      1 F|Terminate
```

The `awk` keeps only lines with three or more tab-separated fields, which is how the trace's own lines are separated from the program's `=` lines, and prints the direction and the message name. Five rows, five `CopyData`, one of everything else. Every message is a `B` except the `Query` that started it and the `Terminate` that ended the connection: in a copy out the client says one thing and then listens.

## What CopyOutResponse says

The three numbers in the response are not decoration. Here is the same query in the text format and in the binary one, with the lines filtered down to the copy messages.

```console runnable
$ ./ctrace "host=127.0.0.1 port=6135 dbname=postgres user=learner sslmode=disable" out "copy (select id, name from t order by id limit 1) to stdout" | grep -E "CopyOutResponse|CopyData|CopyDone"; ./ctrace "host=127.0.0.1 port=6135 dbname=postgres user=learner sslmode=disable" binout "copy (select id from t order by id limit 1) to stdout with (format binary)" | grep -E "CopyOutResponse|CopyData|CopyDone"
B	11	CopyOutResponse	 \x00 2 0 0
B	12	CopyData	 'BBBB'
= CopyData of 8 bytes
B	4	CopyDone
B	9	CopyOutResponse	 \x01 1 1
B	33	CopyData	 'BBBB'
= CopyData of 29 bytes
B	6	CopyData	 'BBBB'
= CopyData of 2 bytes
B	4	CopyDone
```

The text response is the 11 bytes from above: overall format 0, two columns, format 0 and 0. The binary response is 9 bytes, with an overall format of `\x01` and a column count of 1 and one format code of 1 -- one column because the query selects one, and 9 because one column needs one two-byte format code rather than two.

The interesting part is the data. The text copy sends one 8-byte `CopyData` for the row. The binary copy sends two, of 29 and 2 bytes, for the same one row. Neither of those is a row length. The binary format is a file format: it begins with a fixed header and ends with a trailer, and both of them travel inside `CopyData` messages because `CopyData` is the only thing that can carry them. Twenty-nine is the 19-byte header plus a 10-byte row, and 2 is the trailer. The next pair of blocks shows those bytes.

## Copy in: the client sends the rows

A copy in is the same subprotocol with the direction reversed. The table `u` is created first, then the tracer runs `copy u from stdin` and supplies two rows.

```console runnable
$ psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -q -c "create table u (id int, name text)" && ./ctrace "host=127.0.0.1 port=6135 dbname=postgres user=learner sslmode=disable" in "copy u from stdin with (format csv)" "1,one" "2,two" && psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -tAc "select count(*) as rows_in_u from u"
= connected, protocol 3.0
F	40	Query	 "copy u from stdin with (format csv)"
B	11	CopyInResponse	 \x00 2 0 0
= PGRES_COPY_IN
F	10	CopyData	 'BBBB'
F	10	CopyData	 'BBBB'
F	4	CopyDone
B	11	CommandComplete	 "COPY 2"
= PGRES_COMMAND_OK, 2 rows affected
F	4	Terminate
= closed
2
```

`B 11 CopyInResponse \x00 2 0 0` has exactly the fields `CopyOutResponse` has and the same lengths: format 0, two columns because `u` has two columns, format 0 for each. The difference is who speaks next, and libpq says so with `PGRES_COPY_IN`.

The two `CopyData` messages are `F` lines. The client is sending now, 10 bytes each, which is four of length and six of data, and `1,one\n` is six bytes. The `F 4 CopyDone` says the client has finished, and only then does the server answer, with a `CommandComplete` whose tag is `COPY 2`. The row count comes from the server because the server is the one that counted them.

A copy in has a second way to end, and it is the only message in the subprotocol that exists purely to abandon something.

```console runnable
$ ./ctrace "host=127.0.0.1 port=6135 dbname=postgres user=learner sslmode=disable" fail "copy u from stdin with (format csv)" "9,nine"; psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -tAc "select count(*) as rows_in_u_afterwards from u"
= connected, protocol 3.0
F	40	Query	 "copy u from stdin with (format csv)"
B	11	CopyInResponse	 \x00 2 0 0
= PGRES_COPY_IN
F	11	CopyData	 'BBBB'
F	23	CopyFail	 "the loader gave up"
B	NN	ErrorResponse	 S "ERROR" V "ERROR" C "57014" M "COPY from stdin failed: the loader gave up" W "COPY u, line 2" F "SSSS" L "SSSS" R "SSSS" \x00
= PGRES_FATAL_ERROR, sqlstate 57014
F	4	Terminate
= closed
2
```

The client sent one row and then `F 23 CopyFail "the loader gave up"` -- twenty-three bytes being four of length, eighteen of text and the terminating zero. The server's answer is an `ErrorResponse` with the same field layout as any other error in this protocol: `S` and `V` for the localised and unlocalised severity, `C` for the five-character sqlstate, `M` for the message, `W` for the context, and `F`, `L` and `R` for the server's own file, line and routine, masked here as `"SSSS"` by the regress flag.

Two of those fields are worth reading. The sqlstate is `57014`, which is `query_canceled` -- the server is not reporting a problem it found, it is reporting that it was told to stop. And `W` reads `COPY u, line 2`, the line the copy had reached, which is where a loader gets the information it needs to report what it gave up on.

The count afterwards is 2, which is the two rows the previous copy loaded. The row this copy sent before failing is not there. A copy is one statement, so abandoning it rolls back everything it had done, and `CopyFail` is how a client abandons one without closing the connection.

## The text format and CSV

The default format is called text, and it is the one `pg_dump` writes. It is a line per row, a tab between columns, and three escapes, which a table with awkward values shows directly.

```console runnable
$ psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -q -c "create table e (a text, b text)" -c "insert into e values (E'has\ta tab', E'has\na newline'), (null, 'plain')" && psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -c "copy e to stdout"
has\ta tab	has\na newline
\N	plain
```

The tab inside the first value came out as the two characters backslash and `t`, and the newline inside the second as backslash and `n`. They have to, because a literal tab would look like a column boundary and a literal newline like the end of the row. The null in the second row came out as `\N`, which is how the format distinguishes a null from an empty string: an empty string is simply nothing between two tabs.

CSV is a different set of trade-offs for the same job.

```console runnable
$ psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -c "copy e to stdout with (format csv, header)"; echo "--- with a null marker and a delimiter of its own ---"; psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -c "copy e to stdout with (format csv, delimiter ';', null 'EMPTY')"
a,b
has	a tab,"has
a newline"
,plain
--- with a null marker and a delimiter of its own ---
has	a tab;"has
a newline"
EMPTY;plain
```

With `header` the first line is the column names. The tab in the first value is now a literal tab, because a tab means nothing in CSV. The newline is still a real newline, and the value is wrapped in double quotes, so one CSV row can span several lines of the file -- which is why a CSV reader cannot be written as a loop over lines. The null is an empty field, which means CSV cannot tell a null from an empty string unless you give it a marker.

Both of those are settable, and the second run sets them. `null 'EMPTY'` gives the null a spelling of its own, and `delimiter ';'` changes the separator, and the output changes in both places at once because the same options govern reading and writing.

## The bytes of one row

Here is the single text row with nothing interpreting it.

```console runnable
$ psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -c "copy (select id, name from t order by id limit 1) to stdout" | od -An -c
   1  \t   r   o   w       1  \n
```

Eight bytes. The character `1`, a tab, the five characters `row 1`, a newline. The integer did not travel as four bytes of integer; it travelled as the character `1`, because the text format is characters, and the same is true of a date or a numeric or anything else. Eight bytes is exactly the `CopyData` size from the first trace.

The binary format for one integer is the other half of that 29-and-2.

```console runnable
$ psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -c "copy (select id from t order by id limit 1) to stdout with (format binary)" | od -An -c
   P   G   C   O   P   Y  \n 377  \r  \n  \0  \0  \0  \0  \0  \0
  \0  \0  \0  \0 001  \0  \0  \0 004  \0  \0  \0 001 377 377
```

The first eleven bytes are the signature, `PGCOPY`, a newline, `\377`, a carriage return, a newline and a zero byte. That mixture is deliberate: a program or a file transfer that converts line endings or strips the top bit of every byte will damage it, so the signature is built to be unrecognisable afterwards rather than to be subtly wrong.

Then four zero bytes of flags, and four more that are the length of a header extension there is none of, which makes nineteen bytes of header. Then the row: `\0 001` is the number of fields, one; `\0\0\0 004` is the length of the first field, four bytes; and `\0\0\0 001` is the value, the integer 1 in four big-endian bytes. That is ten bytes, and nineteen plus ten is the 29 the trace reported. The last two bytes, `377 377`, are a field count of -1, which is the file trailer, and that is the 2.

So the binary format sends an integer as an integer and a text value as its bytes, with a length in front of each, and no escaping at all because nothing needs to be distinguished from a delimiter. The price is that the reader has to know every type's binary layout, and that the layout is the server's and not a standard.

## A file at each end

`COPY` can read and write a file instead of the connection, and then no copy messages are involved at all. Writing one and reading it back proves the round trip, and a deliberate mistake proves something about who decides the format.

```console runnable
$ psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -q -c "create table t2 (id int primary key, v int, name text)" && psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -c "copy t to '/home/learner/lab/cp/t.bin' with (format binary)" -c "copy t2 from '/home/learner/lab/cp/t.bin' with (format binary)" -c "select count(*) as rows_in_t2 from t2"; psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -c "copy t2 from '/home/learner/lab/cp/t.bin' with (format csv)" 2>&1 | head -2
COPY 5
COPY 5
 rows_in_t2 
------------
          5
(1 row)

ERROR:  invalid input syntax for type integer: "PGCOPY"
CONTEXT:  COPY t2, line 1, column id: "PGCOPY"
```

The first `copy t to '<path>'` wrote five rows and the second read five back into `t2`, so the binary format survives a round trip through a file, which is what it is for. Then the same file is read with `format csv`, and the error is `invalid input syntax for type integer: "PGCOPY"`, with a context line naming line 1, column `id`, and the offending value.

That error is the lesson. The file begins with a signature that says, in as many ways as it can, *this is a binary copy file*, and the server did not look at it. The format is a claim the client makes in the statement, and the server parses the bytes according to the claim. It read `PGCOPY` as the first CSV field of the first line and tried to make an integer of it. Nothing in `COPY` reconciles the two, in either direction, which is why a loader that gets the option wrong gets a type error about its own data rather than a message about the format.

The file itself belongs to the server, and that is not a figure of speech.

```console runnable
$ ls -l /home/learner/lab/cp/t.bin | awk '{print $1, $3, $9}'; psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -c "copy u to '/home/learner/lab/cp/server.txt'" && psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -tAc "select pg_read_file('/home/learner/lab/cp/server.txt')"
-rw-r--r-- learner /home/learner/lab/cp/t.bin
COPY 2
1	one
2	two
```

`t.bin` is owned by `learner` because the learner started this cluster, so the backend process that wrote it runs as `learner`. On a deployment where the server runs as `postgres` on another machine, that is where the file lands and that is who owns it, which is why `COPY ... TO '<file>'` is restricted to superusers and to roles granted `pg_write_server_files`.

The second half proves it from the other side. `copy u to '<path>'` wrote the file, and `pg_read_file` read it back -- a server-side function, reading a server-side file, returning its contents as a value. The content is the text format of the two rows, ending in a newline, which is the trailing blank line in the output.

## The client's own copy

psql has a command that looks almost the same and is a different thing entirely.

```console runnable
$ printf '500\t5\tfive hundred\n' > client.tsv && psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -c "\\copy t from client.tsv" -c "select name from t where id = 500"; psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -c "\\copy (select id from t order by id limit 2) to stdout"
COPY 1
     name     
--------------
 five hundred
(1 row)

1
2
```

`\copy t from client.tsv` loaded the row, and the path was resolved on the client. psql opens the file itself, sends `copy t from stdin`, and feeds the bytes as `CopyData` messages -- which is to say it does by hand exactly what the tracer did two sections ago. `\copy (query) to stdout` is the same in reverse.

The consequence is the one that matters in practice: `\copy` needs no server privilege, because the server only ever sees a copy from stdin, and it reads and writes files the client can see rather than files the server can see. The backslash is the whole difference between a statement the server executes against its own filesystem and a statement psql executes against yours.

## Rows the server is allowed to skip

A copy in is one statement, so by default one bad row loses the whole load. Two options change that.

```console runnable
$ psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -q -c "create table w (id int)" && printf '1\nx\n3\n' | psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -c "copy w from stdin with (on_error ignore, log_verbosity verbose)" && psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -tAc "select count(*) as rows_in_w from w"; printf 'x\ny\n' | psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -c "copy w from stdin with (on_error ignore, reject_limit 1)" 2>&1 | head -3
NOTICE:  skipping row due to data type incompatibility at line 2 for column "id": "x"
NOTICE:  1 row was skipped due to data type incompatibility
COPY 2
2
ERROR:  skipped more than REJECT_LIMIT (1) rows due to data type incompatibility
CONTEXT:  COPY w, line 2, column id: "y"
```

Three lines go in, the second of which is not an integer. With `on_error ignore` the copy skips it and loads the other two, and with `log_verbosity verbose` it says so twice: once naming the line, the column and the value, and once summarising the count. The tag is `COPY 2`, so the count in the tag is rows loaded and not rows read, and the table has 2.

`reject_limit` is the cap on that tolerance. With two bad rows and a limit of 1, the first is skipped and the second produces `ERROR: skipped more than REJECT_LIMIT (1) rows due to data type incompatibility`, with a context line naming line 2 and the value. So `on_error ignore` on its own will load whatever it can out of any file at all, and `reject_limit` is how a loader says *tolerate a few bad rows but not a bad file*.

One more option changes what the rows cost rather than which of them arrive.

```console runnable
$ psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -c "begin; truncate t2; copy t2 from '/home/learner/lab/cp/t.bin' with (format binary, freeze); commit;" | tail -2; psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -c "copy t2 from '/home/learner/lab/cp/t.bin' with (format binary, freeze)" 2>&1 | head -2
COPY 5
COMMIT
ERROR:  cannot perform COPY FREEZE because the table was not created or truncated in the current subtransaction
```

`freeze` marks the rows it writes as already visible to every transaction, so a later vacuum does not have to come back and do it. The server allows it only when the table was created or truncated in the same transaction, which the first statement arranges with `begin; truncate; copy; commit;`. Run outside such a transaction the same copy is refused, and the message says exactly which condition was not met. The condition is not arbitrary: freezing rows means asserting that no transaction anywhere could need to see the table's older state, and that is only safe when there is no older state to see.

## Watching a copy, and the dump that is one

A long copy is the kind of thing you want to look at while it runs, and there is a view for exactly that.

```console runnable
$ psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -tAc "select string_agg(column_name, ' ' order by ordinal_position) as columns from information_schema.columns where table_name = 'pg_stat_progress_copy'"; psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -tAc "select count(*) as a_copy_in_progress from pg_stat_progress_copy"
pid datid datname relid command type bytes_processed bytes_total tuples_processed tuples_excluded tuples_skipped
0
```

Eleven columns. `pid`, `datid`, `datname` and `relid` say who and what, `command` says whether it is a copy from or a copy to, `type` says where the data is coming from or going to, and the five counters say how far it has got: bytes done against bytes total, tuples processed, tuples excluded by a `WHERE` clause on the copy, and tuples skipped by `on_error`.

The count of rows is 0, and that is the shape of the view rather than a failure. It holds a row per copy that is running at the moment you look, so watching one means querying it from a second session while the first is still going.

The reason to know the text format in detail is that the most common copy on any server is not one you typed.

```console runnable
$ pg_dump -h /home/learner/lab/cp -p 6135 -d postgres -t u --data-only | grep -nE "COPY|^1|^2|^\\\\\\." 
26:COPY public.u (id, name) FROM stdin;
27:1	one
28:2	two
29:\.
```

A plain `pg_dump` writes its data as `COPY public.u (id, name) FROM stdin;`, the rows in the text format, and `\.` to end them. The column list is spelled out so that the dump still loads into a table whose columns were added in a different order. The `\.` is psql's end marker for data that arrives in the same stream as the script, which is how the whole file can be fed to `psql` as one input. So the text format, its escapes and its `\N` are not a corner of the protocol -- they are the format every backup in this course has been written in.

## Replication is a connection parameter

Everything from here on needs a different kind of connection, and the way you ask for one is not a command.

```console runnable
$ psql -w -X "host=127.0.0.1 port=6135 dbname=postgres user=learner replication=database sslmode=disable" -c "select 1 as sql_on_a_logical_replication_connection" 2>&1 | head -4; psql -w -X "host=127.0.0.1 port=6135 dbname=postgres user=learner replication=true sslmode=disable" -c "select 1" 2>&1 | head -2
 sql_on_a_logical_replication_connection 
-----------------------------------------
                                       1
(1 row)
ERROR:  cannot execute SQL commands in WAL sender for physical replication
```

`replication=database` is a startup parameter, sent in the startup packet with the others as the first lesson of this module showed, and it gives you a walsender backend that is connected to a database and accepts both SQL and replication commands. `replication=true` gives you a physical walsender, and the `select` is refused with `cannot execute SQL commands in WAL sender for physical replication`.

That is one of the sharper edges in the protocol. The connection is up, authenticated and working; it simply does not have a SQL parser attached. Which of the two you get is decided before the first statement, by a pair in the startup packet, and cannot be changed afterwards.

The first replication command shows what that grammar looks like on the wire.

```console runnable
$ ./ctrace "host=127.0.0.1 port=6135 dbname=postgres user=learner replication=database sslmode=disable" ident 2>&1 | sed -E "s/19 '[0-9]+'/19 'SYSTEMID'/; s#[0-9A-F]+/[0-9A-F]+#LSN#g"
= connected, protocol 3.0
F	20	Query	 "IDENTIFY_SYSTEM"
B	111	RowDescription	 4 "systemid" NNNN 0 NNNN 65535 -1 0 "timeline" NNNN 0 NNNN 8 -1 0 "xlogpos" NNNN 0 NNNN 65535 -1 0 "dbname" NNNN 0 NNNN 65535 -1 0
B	59	DataRow	 4 19 'SYSTEMID' 1 '1' 9 'LSN' 8 'postgres'
B	20	CommandComplete	 "IDENTIFY_SYSTEM"
B	5	ReadyForQuery	 I
= PGRES_TUPLES_OK, 1 rows, 4 columns
= timeline 1, database postgres
F	4	Terminate
= closed
```

`IDENTIFY_SYSTEM` travels as `F 20 Query "IDENTIFY_SYSTEM"`. It is an ordinary `Query` message. The replication commands are not a separate message type or a separate protocol; they are a separate grammar reached through the same message, which is why the whole of the rest of this lesson can be traced with the same tool.

The reply is also ordinary: a `RowDescription` of four columns, a `DataRow` with four values, a `CommandComplete`, and -- because this program ran the result to completion -- the `ReadyForQuery` the copy traces were missing. The four columns are `systemid`, `timeline`, `xlogpos` and `dbname`, each with a table object id of 0, meaning an expression rather than a column of a table, and with the type lengths the previous lesson explained: 8 for the timeline, which is an 8-byte integer, and 65535 for the three text columns, which is a two-byte unsigned field holding -1.

The masking in the command is part of the lesson rather than housekeeping. The system id is a different number in every cluster and the log position is different every time anything is written, so the block replaces them, and what is left is the shape. The program's own line reads the timeline and the database name out of the result: timeline 1, database `postgres`.

## The commands a replication connection takes

Four commands and one refusal, through psql rather than the tracer, because here the answers are what matter.

```console runnable
$ psql -w -X "host=127.0.0.1 port=6135 dbname=postgres user=learner replication=database sslmode=disable" -c "CREATE_REPLICATION_SLOT ps1 PHYSICAL" -c "READ_REPLICATION_SLOT ps1" -c "SHOW wal_level" -c "DROP_REPLICATION_SLOT ps1" 2>&1; psql -w -X "host=127.0.0.1 port=6135 dbname=postgres user=learner replication=database sslmode=disable" -c "nosuchcommand" 2>&1 | head -3
 slot_name | consistent_point | snapshot_name | output_plugin 
-----------+------------------+---------------+---------------
 ps1       | 0/0              |               | 
(1 row)

 slot_type | restart_lsn | restart_tli 
-----------+-------------+-------------
 physical  |             |            
(1 row)

 wal_level 
-----------
 logical
(1 row)

DROP_REPLICATION_SLOT
ERROR:  syntax error at or near "nosuchcommand"
LINE 1: nosuchcommand
        ^
```

`CREATE_REPLICATION_SLOT ps1 PHYSICAL` returns one row with four columns. The slot name, a consistent point of `0/0`, an empty snapshot name and an empty output plugin. A physical slot has no plugin because nothing decodes a physical stream, and no snapshot because there is no transactional view to hand anybody, and `0/0` because this slot has not reserved any WAL yet.

`READ_REPLICATION_SLOT ps1` is the command a standby uses to ask about a slot before streaming from it, and it says the same thing from the other side: type `physical`, no restart position, no timeline, because nothing has been reserved.

`SHOW wal_level` is the third, and it is there to make a point. `SHOW` is in the replication grammar, so a replication connection can read settings even when it cannot run a `select`. `DROP_REPLICATION_SLOT` removes the slot and reports itself as a command tag.

Then `nosuchcommand`, which gets `ERROR: syntax error at or near "nosuchcommand"` with the usual `LINE 1` and a caret under the offending word. That is the replication grammar refusing a word that is not in it, formatted exactly like a SQL syntax error, because the error reporting is the server's and is shared.

## CopyBoth, and the physical stream

Now the third response. The block switches the log first, so that there is a complete segment to stream, and then starts the physical stream and reads two messages.

```console runnable
$ psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -qtAc "select pg_switch_wal()" > /dev/null; ./ctrace "host=127.0.0.1 port=6135 dbname=postgres user=learner replication=true sslmode=disable" phys 2 2>&1 | sed -E "s/19 '[0-9]+'/19 'SYSTEMID'/; s#[0-9A-F]+/[0-9A-F]+#LSN#g" | grep -vE "RowDescription|CommandComplete|ReadyForQuery"
= connected, protocol 3.0
F	20	Query	 "IDENTIFY_SYSTEM"
B	51	DataRow	 4 19 'SYSTEMID' 1 '1' 9 'LSN' -1
F	43	Query	 "START_REPLICATION LSN TIMELINE 1"
B	7	CopyBothResponse	 \x00 0
= PGRES_COPY_BOTH
B	125	CopyData	 'BBBB'
= CopyData 'w' of 121 bytes
B	22	CopyData	 'BBBB'
= CopyData 'k' of 18 bytes
= stopped after 2 messages
F	4	Terminate
= closed
```

The `IDENTIFY_SYSTEM` on this connection has one difference from the one above: the fourth value's length is `-1`, which is how this protocol spells a null. A physical connection has no database, so there is no name to report. The program uses the other two values to build `START_REPLICATION <lsn> TIMELINE 1`, so the stream starts where the server currently is.

`B 7 CopyBothResponse \x00 0` is the answer. Seven bytes: four of length, one of overall format, two of column count, and the column count is zero because there are no columns. This is not a result set being streamed; it is a byte stream with no shape the protocol knows about. libpq reports `PGRES_COPY_BOTH`, and from here both sides may send `CopyData` whenever they like, for as long as the connection lives.

The two messages that arrive are the reason `drain` prints a first byte. `CopyData 'w' of 121 bytes` and `CopyData 'k' of 18 bytes` -- the payloads start with a type byte of their own. `w` is a block of WAL, and `k` is a keepalive from the primary. There is a second framing inside the copy stream, defined by the replication protocol rather than the message protocol, and every byte of a replication stream travels inside a `CopyData` of the subprotocol this lesson started with.

`= stopped after 2 messages` is the count doing its job. The stream does not end, so nothing would have returned if the program had asked for more than the server had. The client's half of the `CopyBoth` is where that is normally solved: a real standby sends a status update back, saying how far it has written and flushed, and the server uses that to know the connection is alive and to advance what it can discard. This program never sends one, which is why it must stop at a count -- a sender whose client never replies is eventually ended by the server, after the `wal_sender_timeout` the settings block below reports as 60 seconds.

## A logical slot and its plugin

Physical replication streams the log. Logical replication streams what the log *meant*, which needs something to turn one into the other, and that something is a plugin named when the slot is created.

```console runnable
$ psql -w -X -tA "host=127.0.0.1 port=6135 dbname=postgres user=learner replication=database sslmode=disable" -c "CREATE_REPLICATION_SLOT s1 LOGICAL test_decoding" 2>&1 | sed -E "s#[0-9A-F]+/[0-9A-F]+#LSN#" | sed -E "s/[0-9A-F]{8}-[0-9A-F]{8}-[0-9]+/SNAPSHOT/"; psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -c "select slot_name, plugin, slot_type, database, temporary, active from pg_replication_slots"
s1|LSN|SNAPSHOT|test_decoding
 slot_name |    plugin     | slot_type | database | temporary | active 
-----------+---------------+-----------+----------+-----------+--------
 s1        | test_decoding | logical   | postgres | f         | f
(1 row)
```

`CREATE_REPLICATION_SLOT s1 LOGICAL test_decoding` fills in the three columns the physical slot left empty: a consistent point, a snapshot name, and the plugin. The snapshot is the important one. Creating a logical slot gives you a point in the log and a transaction snapshot that matches it exactly, so a client can copy the current contents of a table in one transaction and then start streaming from the slot, with nothing missed and nothing applied twice.

The catalogue view shows the rest. `test_decoding` is the plugin, the type is `logical`, and the database is `postgres` -- a logical slot belongs to one database, because decoding needs that database's catalogue to know what a change to a relation means. It is not temporary, so it survives the session that made it, and it is not active, because nothing is streaming from it yet.

Two rows go in, and then the tracer streams five messages from the slot.

```console runnable
$ psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -q -c "insert into t values (10, 0, 'ten'), (11, 1, 'eleven')" && ./ctrace "host=127.0.0.1 port=6135 dbname=postgres user=learner replication=database sslmode=disable" logical s1 5
= connected, protocol 3.0
F	42	Query	 "START_REPLICATION SLOT s1 LOGICAL 0/0"
B	7	CopyBothResponse	 \x00 0
= PGRES_COPY_BOTH
B	22	CopyData	 'BBBB'
= CopyData 'k' of 18 bytes
B	38	CopyData	 'BBBB'
= CopyData 'w' of 34 bytes
B	97	CopyData	 'BBBB'
= CopyData 'w' of 93 bytes
B	100	CopyData	 'BBBB'
= CopyData 'w' of 96 bytes
B	39	CopyData	 'BBBB'
= CopyData 'w' of 35 bytes
= stopped after 5 messages
F	4	Terminate
= closed
```

`START_REPLICATION SLOT s1 LOGICAL 0/0` is answered with the same `CopyBothResponse \x00 0`, because the transport is the same. Then a `k` keepalive, and then four `w` messages of 34, 93, 96 and 35 bytes.

Four, for a transaction with two inserts in it. The plugin produced a begin, a line per row, and a commit. The sizes say the same thing arithmetically: an `XLogData` payload is the `w` byte plus three eight-byte fields -- the start position, the end position, and the server's clock -- so 25 bytes of frame, and the rest is the plugin's own output. Thirty-four is 25 plus nine, and the next block shows what those nine characters are. The keepalive's 18 is its own type byte plus two eight-byte fields plus one byte that says whether a reply is wanted.

## What the payloads say

The same slot, read with the tool built for it.

```console runnable
$ psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -q -c "insert into t values (12, 2, 'twelve')" && EP=$(psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -tAc "select pg_current_wal_lsn()") && pg_recvlogical -h 127.0.0.1 -p 6135 -d postgres -S s1 --start --endpos "$EP" -f - 2>&1 | tail -8
BEGIN 764
table public.t: INSERT: id[integer]:10 v[integer]:0 name[text]:'ten'
table public.t: INSERT: id[integer]:11 v[integer]:1 name[text]:'eleven'
COMMIT 764
BEGIN 765
table public.t: INSERT: id[integer]:12 v[integer]:2 name[text]:'twelve'
COMMIT 765
```

`pg_recvlogical` is a client that speaks the replication protocol and prints the payloads. `--endpos` is what makes it stop; without it, it streams for as long as the server is up. What it prints is the text `test_decoding` produced, and it is readable on purpose: a begin with the transaction id, a line per row naming the table, the operation and each column with its type and value, and a commit.

Two things in this output are worth more than the text. The first is that transaction 764 is here at all. The tracer read those same messages a moment ago and this tool read them again, because the tracer never told the server it had them. A slot's position moves only when a client confirms a flush, so an unconfirmed read changes nothing and the data is still there for the next reader. That is the whole durability guarantee of logical replication in one block.

The second is that the stream carries two transactions, 764 and 765, in commit order, each complete -- which is the other thing decoding buys over reading the log, where one transaction's changes are interleaved with every other's.

The plugin takes options, and a second slot shows what they do and what an update and a delete look like.

```console runnable
$ psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -q -c "select pg_create_logical_replication_slot('s2', 'test_decoding')" > /dev/null && psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -q -c "insert into t values (13, 3, 'thirteen')" -c "update t set v = 4 where id = 13" -c "delete from t where id = 13" && psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -c "select data from pg_logical_slot_peek_changes('s2', null, null, 'skip-empty-xacts', '1', 'include-xids', '0')"
                                   data                                    
---------------------------------------------------------------------------
 BEGIN
 table public.t: INSERT: id[integer]:13 v[integer]:3 name[text]:'thirteen'
 COMMIT
 BEGIN
 table public.t: UPDATE: id[integer]:13 v[integer]:4 name[text]:'thirteen'
 COMMIT
 BEGIN
 table public.t: DELETE: id[integer]:13
 COMMIT
(9 rows)
```

`skip-empty-xacts` set to 1 drops transactions that produced no visible change, and `include-xids` set to 0 leaves the transaction ids out, so the begins and commits are bare. Three statements produced three transactions of three rows each.

The insert line names every column. The update line names every column too, with `v` at its new value, because an update is the new version of the row. The delete line names only `id`, and that is not a shortcut: the default replica identity is the primary key, so the key is all the log records for a delete, and all a subscriber needs in order to find the row at its end. A table with no primary key and no replica identity set has nothing to put there, which is why such a table cannot be replicated without being told what to use.

Reading a slot through these functions has two forms, and the difference is exactly the one from the previous block.

```console runnable
$ psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -tAc "select count(*) as after_a_peek from pg_logical_slot_peek_changes('s2', null, null)"; psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -tAc "select count(*) as a_get_returns from pg_logical_slot_get_changes('s2', null, null)"; psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -tAc "select count(*) as after_the_get from pg_logical_slot_get_changes('s2', null, null)"
9
9
0
```

`pg_logical_slot_peek_changes` returns nine rows and leaves the slot where it was, so asking again returns the same nine. `pg_logical_slot_get_changes` returns nine and consumes them, so asking again returns none. Peek is how you look at a slot without affecting a consumer; get is how you are the consumer.

## pgoutput, and the publication it reads

`test_decoding` prints text for people to read. The plugin the server's own logical replication uses prints bytes for a subscriber to apply, and it is worth seeing them.

```console runnable
$ psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -q -c "create publication p1 for table t" -c "select pg_create_logical_replication_slot('s3', 'pgoutput')" > /dev/null && psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -q -c "insert into t values (14, 4, 'fourteen')" && EP=$(psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -tAc "select pg_current_wal_lsn()") && pg_recvlogical -h 127.0.0.1 -p 6135 -d postgres -S s3 --start -o proto_version=4 -o publication_names=p1 --endpos "$EP" -f - 2>&1 | tail -c +23 | od -An -c | head -4
   R  \0  \0   @  \0   p   u   b   l   i   c  \0   t  \0   d  \0
 003 001   i   d  \0  \0  \0  \0 027 377 377 377 377  \0   v  \0
  \0  \0  \0 027 377 377 377 377  \0   n   a   m   e  \0  \0  \0
  \0 031 377 377 377 377  \n   I  \0  \0   @  \0   N  \0 003   t
```

The command creates a publication, creates a slot with the `pgoutput` plugin, inserts a row, and streams with the two options that plugin requires: a protocol version and the publications to send. The output is piped through `od` after skipping the first 22 bytes, which is a begin message of 21 bytes and the newline `pg_recvlogical` writes after each one. The begin is skipped because it carries the commit's timestamp, which is different in every run.

What is left starts with `R`, which is a relation message. The next four bytes read 0, 0, 64, 0 -- a relation object id of 16384 -- and then two zero-terminated strings, `public` and `t`, and then `d`, the replica identity, default. Then `\0 003`, three columns, and then one entry per column: a flags byte, the name, a four-byte type object id and a four-byte type modifier. The first column's flags byte is `001`, which marks it as part of the key, and the other two are `\0`. The type object ids are 23 for `id` and `v` and 25 for `name`, which are `int4` and `text` -- the same two numbers the previous lesson read out of `pg_type`. The modifiers are all `377 377 377 377`, which is -1, meaning none.

After the `\n` separator comes `I`, an insert, with the same four bytes of relation object id -- which is how you know those four bytes identify the relation rather than describing it -- then `N` saying a new tuple follows, then a column count of three, then `t` saying the first value is in the text format.

So `pgoutput` sends the shape of the table once and then refers to it by number, and it marks the key columns, because the receiving end needs to find rows. That is why a subscriber can apply changes without ever reading the publisher's catalogue.

The publication those options named is a catalogue object of its own.

```console runnable
$ psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -c "select pubname, puballtables, pubinsert, pubupdate, pubdelete, pubtruncate from pg_publication" -c "select pubname, schemaname, tablename from pg_publication_tables"
 pubname | puballtables | pubinsert | pubupdate | pubdelete | pubtruncate 
---------+--------------+-----------+-----------+-----------+-------------
 p1      | f            | t         | t         | t         | t
(1 row)

 pubname | schemaname | tablename 
---------+------------+-----------
 p1      | public     | t
(1 row)
```

`puballtables` is false, because this one names a table. The four action columns are all true, so this publication carries inserts, updates, deletes and truncates. `pg_publication_tables` resolves the membership into a row per table. A publication is a named set of tables plus the set of actions to send for them, and `pgoutput` reads it to decide what to put in the stream -- which makes it the one piece of logical replication configuration that lives entirely on the sending side.

## A subscription that does not connect

The other end is a subscription, and it can be created without one.

```console runnable
$ psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -c "create subscription sub1 connection 'host=127.0.0.1 port=6135 dbname=postgres' publication p1 with (connect = false)" 2>&1 | head -3; psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -c "select subname, subenabled, subslotname, subpublications, subbinary, substream from pg_subscription" -c "select count(*) as rels from pg_subscription_rel"
WARNING:  subscription was created, but is not connected
HINT:  To initiate replication, you must manually create the replication slot, enable the subscription, and refresh the subscription.
CREATE SUBSCRIPTION
 subname | subenabled | subslotname | subpublications | subbinary | substream 
---------+------------+-------------+-----------------+-----------+-----------
 sub1    | f          | sub1        | {p1}            | f         | p
(1 row)

 rels 
------
    0
(1 row)
```

`with (connect = false)` is a deliberate half-creation, and the server says so: a warning that the subscription is not connected, and a hint listing the three things left to do. The catalogue row shows what was recorded anyway. It is not enabled, its slot name defaults to the subscription's own name, it carries one publication, it is not binary, and its streaming mode is `p`. `pg_subscription_rel` has no rows, because the list of tables comes from asking the publisher what the publication holds, and this subscription never asked.

Taking it away again exposes what a subscription actually is.

```console runnable
$ psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -c "drop subscription sub1" 2>&1 | head -2; psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -c "alter subscription sub1 set (slot_name = none)" -c "drop subscription sub1" -c "select count(*) as subscriptions from pg_subscription"
ERROR:  could not drop replication slot "sub1" on publisher: ERROR:  replication slot "sub1" does not exist
ALTER SUBSCRIPTION
DROP SUBSCRIPTION
 subscriptions 
---------------
             0
(1 row)
```

`drop subscription` fails, and the error has an error nested inside it: `could not drop replication slot "sub1" on publisher`, and then the publisher's own complaint that there is no such slot. A subscription is two things -- rows in the local catalogue and a slot on the publisher -- and dropping it tries to take both. Here the slot never existed, so the drop cannot finish, and the local rows stay.

`alter subscription sub1 set (slot_name = none)` is how you tell it there is nothing out there to clean up, and then the drop succeeds. The same sequence is what you run when a publisher is gone for good, and the reason the step exists is the reason the error happened: the server will not quietly leave a slot behind on another cluster, because a slot nobody reads holds log files forever.

## The settings, a sender and a base backup

Six settings govern everything above.

```console runnable
$ psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -c "select name, setting, unit, context from pg_settings where name in ('wal_level','wal_sender_timeout','wal_receiver_status_interval','max_wal_senders','max_replication_slots','max_slot_wal_keep_size') order by name"
             name             | setting | unit |  context   
------------------------------+---------+------+------------
 max_replication_slots        | 8       |      | postmaster
 max_slot_wal_keep_size       | -1      | MB   | sighup
 max_wal_senders              | 4       |      | postmaster
 wal_level                    | logical |      | postmaster
 wal_receiver_status_interval | 10      | s    | sighup
 wal_sender_timeout           | 60000   | ms   | user
(6 rows)
```

Three are `postmaster` and need a restart: `wal_level`, which decides whether logical decoding is possible at all, `max_wal_senders`, which caps the streaming connections, and `max_replication_slots`, which caps the slots. `max_slot_wal_keep_size` is `sighup` and is -1 here, meaning no limit, so a slot that nobody reads will keep log segments until the disk is full; setting it is how an administrator chooses to break a dead subscriber rather than the primary. `wal_receiver_status_interval` is how often a receiver reports back, and `wal_sender_timeout` is how long a sender waits before giving up on one -- the 60 seconds the physical stream above would have run into.

A real streaming client shows what the server makes of it.

```console runnable
$ mkdir -p wal; pg_receivewal -h 127.0.0.1 -p 6135 -D wal -n > /dev/null 2>&1 & RW=$!; for I in 1 2 3 4 5 6 7 8 9 10; do psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -tAc "select count(*) from pg_stat_replication" | grep -qx 1 && break; sleep 1; done; psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -c "select usename, application_name, state, sync_state from pg_stat_replication"; ls wal | sed -E "s/[0-9A-F]{24}/SEGMENT/"; kill $RW; for I in 1 2 3 4 5 6 7 8 9 10; do psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -tAc "select count(*) from pg_stat_replication" | grep -qx 0 && break; sleep 1; done; psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -tAc "select count(*) as senders_left from pg_stat_replication"
 usename | application_name |   state   | sync_state 
---------+------------------+-----------+------------
 learner | pg_receivewal    | streaming | async
(1 row)

SEGMENT.partial
0
```

`pg_receivewal` connects, starts a physical stream and writes the log to files. While it runs, `pg_stat_replication` has a row for it: the role, the application name, a state of `streaming` and a sync state of `async`. That view is the server's side of every `CopyBoth` in this lesson.

The file it is writing is named for the segment with `.partial` on the end, because the segment is not complete, and the suffix is how the tool and anything reading its output can tell. When the client is signalled the sender goes with it, and the count afterwards is 0.

The other client built on the same protocol copies the whole cluster.

```console runnable
$ rm -rf bb && pg_basebackup -h 127.0.0.1 -p 6135 -D bb -X none 2>&1 | head -2; ls bb | head -6; test -f bb/backup_label && echo "backup_label is there"; rm -rf bb wal
NOTICE:  WAL archiving is not enabled; you must ensure that all required WAL segments are copied through other means to complete the backup
PG_VERSION
backup_label
backup_manifest
base
global
pg_commit_ts
backup_label is there
```

`pg_basebackup` runs the `BASE_BACKUP` command on a replication connection and receives the data directory as copy data. With `-X none` the log is not included, and the server says so in a notice, because a backup without the log needs those segments found some other way before it can be restored. The directory it produced has the shape of a data directory -- `PG_VERSION`, `base`, `global`, `pg_commit_ts` -- plus two files that only a backup has: `backup_label`, which says where recovery must start, and `backup_manifest`, which lists what was copied.

## What the server logged, and the slots left

`log_statement = 'all'` has been on since the first block, so the log is a complete account.

```console runnable
$ grep -cE "^LOG:  statement: copy " lab.log; grep -E "^(LOG|STATEMENT):" lab.log | grep -E "START_REPLICATION|logical decoding|BASE_BACKUP|IDENTIFY_SYSTEM" | sed -E "s#[0-9A-F]+/[0-9A-F]+#LSN#g" | sort | uniq -c | sort -rn | head -5
18
     10 LOG:  logical decoding found consistent point at LSN
      4 LOG:  starting logical decoding for slot "s2"
      2 STATEMENT:  START_REPLICATION SLOT s1 LOGICAL LSN
      2 STATEMENT:  START_REPLICATION SLOT "s3" LOGICAL LSN ("proto_version" '4', "publication_names" 'p1')
      2 STATEMENT:  START_REPLICATION SLOT "s1" LOGICAL LSN
```

Eighteen statements beginning with `copy`. That is the lesson's copies as the server saw them, psql's `\copy` among them, because what reaches the server there is a copy from stdin and is logged exactly like one.

The roll-up underneath is the replication half. Ten lines saying logical decoding found a consistent point, which is one per decoding start: three slot creations and seven reads. Four of them name slot `s2` by itself, which are its two peeks and its two gets. And the replication commands appear in the log as statements, with the slot name and the options exactly as sent -- including `START_REPLICATION SLOT "s3" LOGICAL <lsn> ("proto_version" '4', "publication_names" 'p1')`, which is the whole of what `pg_recvlogical` asked for in one line. A log with `log_statement` on records replication commands as readily as it records a `select`.

What is left behind is the one thing in this lesson that outlived its connection.

```console runnable
$ psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -c "select slot_name, plugin, slot_type, active from pg_replication_slots order by slot_name"; psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -q -tAc "select pg_drop_replication_slot(slot_name) from pg_replication_slots" > /dev/null; psql -w -X -h /home/learner/lab/cp -p 6135 -d postgres -tAc "select count(*) as slots_left from pg_replication_slots"
 slot_name |    plugin     | slot_type | active 
-----------+---------------+-----------+--------
 s1        | test_decoding | logical   | f
 s2        | test_decoding | logical   | f
 s3        | pgoutput      | logical   | f
(3 rows)

0
```

Three slots, all inactive. Every client that used them has gone, and the slots are still there with their positions, because that is what a slot is for: server-side state that remembers how far a consumer got, so the consumer can leave and come back. It is also why they have to be dropped, and why `max_slot_wal_keep_size` exists, and why the drop at the end of the block leaves 0.

## MySQL, where the log is the stream

The other server engine solves the same two problems and shares no vocabulary with this one.

```console runnable
$ mysql learner -t -e "select @@log_bin as log_bin, @@binlog_format as binlog_format, @@server_id as server_id, @@binlog_row_image as row_image"
+---------+---------------+-----------+-----------+
| log_bin | binlog_format | server_id | row_image |
+---------+---------------+-----------+-----------+
|       1 | ROW           |         1 | FULL      |
+---------+---------------+-----------+-----------+
```

There is no copy subprotocol and no replication slot. What there is is the binary log, which is on by default here, and four settings describe it: `log_bin` is 1, the format is `ROW`, the server id is 1, and `binlog_row_image` is `FULL`. Those map onto this server roughly as *the log exists*, *it carries rows rather than statements*, *the server has an identity in a replication topology*, and *a row event carries every column rather than only the changed ones* -- which is the same decision as a replica identity, made globally instead of per table.

The log is a file, and its contents are readable as rows.

```console runnable
$ F=$(mysql learner -N -B -e "show binary logs" | head -1 | cut -f1); mysql learner -N -B -e "show binlog events in '$F' limit 2" | cut -f2-; mysql learner -N -B -e "show binary log status" | sed -E "s/binlog\.[0-9]+/binlog.NNNNNN/; s/\t[0-9]+/\tNNN/"
4	Format_desc	1	127	Server ver: 8.4.11-0ubuntu0.26.04.1, Binlog ver: 4
127	Previous_gtids	1	158	
binlog.NNNNNN	NNN			
```

`show binlog events` reads the file through the server, and the first two events of the first log are a `Format_desc` carrying the server version and the log format version, and a `Previous_gtids`. Every event has a position and an end position, and the positions chain. `show binary log status` says which file is being written and at what offset, masked here because both change constantly.

So the difference is not a detail of naming. Here a change becomes a WAL record that a plugin may decode on request into whatever a consumer wants; there a change becomes an event in a log whose format is the replication format, written whether or not anyone will read it.

The monitoring side is a set of tables rather than a view.

```console runnable
$ mysql learner -N -B -e "select count(*) as replication_tables from information_schema.tables where table_schema = 'performance_schema' and table_name like 'replication%'"; mysql learner -N -B -e "select table_name from information_schema.tables where table_schema = 'performance_schema' and table_name like 'replication%' order by table_name" | head -6; mysql learner -N -B -e "select count(*) as connection_status_rows from performance_schema.replication_connection_status"; mysql learner -N -B -e "show replicas" | wc -l
12
replication_applier_configuration
replication_applier_filters
replication_applier_global_filters
replication_applier_status
replication_applier_status_by_coordinator
replication_applier_status_by_worker
0
0
```

Twelve tables under `performance_schema` whose names begin with `replication`, split between the applier and the connection -- the two halves of being a replica. `replication_connection_status` has no rows, because this server replicates from nobody, and `show replicas` lists nothing, because nobody replicates from it. The equivalent reading on this server is the single `pg_stat_replication` view, with one row per sender.

## MySQL, loading and unloading

The bulk loading half has an equivalent, and it is where the two engines' security models show.

```console runnable
$ printf '1\tone\n2\ttwo\n' > load.tsv; mysql learner -N -B -e "select @@secure_file_priv as secure_file_priv, @@local_infile as local_infile"; mysql learner -N -B -e "create table cpu (id int, name varchar(10)); load data local infile '/home/learner/lab/cp/load.tsv' into table cpu;" 2>&1 | head -1; mysql learner -N -B -e "select * from cpu into outfile '/tmp/out.tsv'" 2>&1 | head -1; mysql learner -N -B -e "drop table cpu"; mysql learner -N -B -e "select count(*) as tables_left from information_schema.tables where table_schema = 'learner'"
/var/lib/mysql-files/	0
ERROR 3948 (42000) at line 1: Loading local data is disabled; this must be enabled on both the client and server sides
ERROR 1290 (HY000) at line 1: The MySQL server is running with the --secure-file-priv option so it cannot execute this statement
0
```

`secure_file_priv` is a directory, and it is the only place the server will read or write a file for `LOAD DATA` and `INTO OUTFILE`. `local_infile` is 0, which governs the other variant, where the client reads the file and sends it -- the same division as `COPY ... FROM '<file>'` against psql's `\copy`.

Both are refused here, and the errors say which rule stopped them. `LOAD DATA LOCAL INFILE` gets error 3948, saying the capability must be enabled on both the client and the server, so a client cannot turn it on alone. `INTO OUTFILE` gets error 1290, naming `--secure-file-priv`, because the path is not the permitted one. The defaults are closed in both directions, which is a different choice from a privilege a role can be granted.

The tooling around the log is a pair of programs.

```console runnable
$ ls /usr/bin/mysqlbinlog /usr/bin/mysqldump 2>&1; [ -r /var/lib/mysql/binlog.000001 ] && echo "the binlog is readable" || echo "the binlog is not readable by learner"; mysql learner -N -B -e "select count(*) as binlog_variables from performance_schema.global_variables where variable_name like '%binlog%'"
/usr/bin/mysqlbinlog
/usr/bin/mysqldump
the binlog is not readable by learner
29
```

`mysqlbinlog` reads a binary log file and prints it, and `mysqldump` writes a logical dump -- the counterparts of `pg_waldump` and `pg_dump`. The log file itself is not readable by the learner, which is the point of checking: the log is the server's, and getting at it means going through the server or being the user it runs as. Twenty-nine variables mention the log, which is the size of the configuration surface.

## SQLite, dot commands and a backup

The file-based engine has no protocol, so it has no copy subprotocol and no replication. What it has instead is worth seeing, because it is the same jobs done without a server.

```console runnable
$ rm -f s.db s.csv b.db && sqlite3 s.db "create table t(id integer primary key, name text); insert into t values (1, 'one'), (2, 'two');" && printf '%s\n' ".mode csv" ".headers on" ".output s.csv" "select * from t;" ".output stdout" ".shell cat s.csv" | sqlite3 s.db
id,name
1,one
2,two
```

Writing a CSV is three dot commands: the output mode, whether to write a header, and where to send it. These are the shell's, not the engine's -- `.mode` and `.output` change what the program prints, and the `select` is an ordinary query. There is no `COPY` statement because there is nothing to copy to or from except the program's own output.

Reading one back is one command, and it has a sharp edge.

```console runnable
$ printf '%s\n' ".import --csv s.csv u" "select count(*) as imported from u;" ".schema u" | sqlite3 s.db
2
CREATE TABLE IF NOT EXISTS "u"(
"id" TEXT, "name" TEXT);
```

`.import --csv s.csv u` created the table and loaded two rows, and the schema it created is two `TEXT` columns. A CSV has no types, so every column arrives as text, and the only reason the names are right is that the file had a header and `--csv` used it. Importing into a table that already exists keeps that table's types; importing into one that does not gets you text, which is the difference between this and a binary copy file that carries its types in it.

The other two ways to get data out are a dump and a backup.

```console runnable
$ sqlite3 s.db ".dump" | head -5; printf '%s\n' ".backup b.db" | sqlite3 s.db && ls -l b.db | awk '{print $5, $9}' && sqlite3 b.db "select count(*) as rows_in_the_backup from t;"
PRAGMA foreign_keys=OFF;
BEGIN TRANSACTION;
CREATE TABLE t(id integer primary key, name text);
INSERT INTO t VALUES(1,'one');
INSERT INTO t VALUES(2,'two');
12288 b.db
2
```

`.dump` writes SQL: a pragma, a transaction, the schema, and an `INSERT` per row. That is the equivalent of `pg_dump`, and it is text and portable and slow for large data. `.backup` writes a database file, byte for byte, 12288 bytes here, and the copy answers queries immediately because it is a database rather than a script.

And the nearest thing to replication is a compile option.

```console runnable
$ sqlite3 s.db "pragma compile_options;" | grep -cE "SESSION|RBU"; sqlite3 s.db "pragma compile_options;" | grep -E "SESSION|RBU"; printf '%s\n' ".help backup" | sqlite3 s.db 2>&1 | head -4; sqlite3 --version
1
ENABLE_SESSION
.backup ?DB? FILE        Backup DB (default "main") to FILE
   Options:
       --append            Use the appendvfs
       --async             Write to FILE without journal and fsync()
3.46.1 2024-08-13 09:16:08 c9c2ab54ba1f5f46360f1b4f35d849cd3f080e6fc2b6c60e91b16c63f69aalt1 (64-bit)
```

One of the two names searched for is compiled in: `ENABLE_SESSION`, which is the session extension -- the thing that records changes to a database and produces a changeset another database can apply. That is logical replication's idea without a protocol, a slot or a connection: a changeset is an object you move however you like. `.help backup` shows the two options worth knowing, `--append` and `--async`, and the version is the build everything in this lesson ran on.

## The three engines side by side

This server has a copy subprotocol with three doors. `CopyOut` hands the client a stream, `CopyIn` takes one, and `CopyBoth` opens a connection that never returns to idle and carries bytes in both directions. The whole of replication lives in that third door: physical replication is log bytes in `CopyData`, logical replication is a plugin's output in `CopyData`, and both are framed a second time inside the payload with a type byte of their own. What a consumer gets is decided by a slot it created and a plugin it named, and the slot is server-side state that outlives every connection to it.

The other server engine has no such mode. Bulk loading is a statement that reads a file, under a server-wide directory setting rather than a privilege, and replication is the binary log -- one format, written always, read by a replica or by a tool. There is no plugin and no choice of representation, because the log *is* the representation.

The file-based engine has neither, because it has no connection and no server. Its import and export are commands in the program that happens to be reading the file, and its answer to *send my changes somewhere else* is an extension that packages them as an object.

What is the same in all three is the division of labour that `CopyOutResponse` makes visible in nine bytes. Something has to agree where the rows stop and start, and something else has to agree what the rows mean, and they are never the same thing. The protocol that frames a copy does not know whether it is carrying a CSV file, a binary file, a block of log or a decoded transaction -- which is why one subprotocol can carry all four.

## Clearing up

```console runnable
$ cd /home/learner/lab/cp && pg_ctl -D pgd -m fast stop > /dev/null 2>&1; cd /home/learner/lab && rm -rf cp && ls -A; ps -eo args | grep -c "[p]ostgres -D"
ctrace.c
1
```

The cluster is stopped, the folder is gone, and the only `postgres -D` process left is the course cluster's own.

```quiz
id: q-cp-what-copyoutresponse-says
question: What do the fields of a `CopyOutResponse` tell a client before any data arrives?
options:
  - text: The overall format, the number of columns, and a format code per column, which is why the text response was 11 bytes for two columns and the binary one 9 bytes for one
    correct: true
    explain: The text copy answered `\x00 2 0 0` and the binary copy `\x01 1 1`. Four bytes of length, one of overall format, two of column count and two per column account for both lengths exactly.
  - text: How many rows will follow, so that a client can size a buffer
    why: No count is sent at the start. The row count arrives at the end, in the `CommandComplete` tag, which read `COPY 3`.
  - text: The number of bytes the stream will carry
    why: Nothing in the response is a size. The stream ends with a `CopyDone`, and the client finds out then.
  - text: Nothing a client needs, since the format was already in the statement it sent
    why: The statement says what was asked for and the response says what will arrive. A driver that did not write the statement itself has only the response to read.
```

```quiz
id: q-cp-the-missing-ready-for-query
question: The first copy trace ends with a `CommandComplete` and no `ReadyForQuery`. Why?
options:
  - text: The program stopped calling `PQgetResult` and closed the connection, so libpq never read the message and the trace never printed it
    correct: true
    explain: A trace records what the client processed, which is not the same as what crossed the wire. The `IDENTIFY_SYSTEM` block ran its result to completion, and its trace does show `B 5 ReadyForQuery I`.
  - text: A copy ends the statement without one, because the `CopyDone` takes its place
    why: A `CopyDone` ends the data, not the statement. The simple query protocol sends a ready message after every statement, copies included.
  - text: The copy failed, and a failed statement gets no ready message
    why: The copy succeeded. Its tag was `COPY 3` and libpq reported three rows affected.
  - text: The regress trace flag suppresses it along with the variable payloads
    why: That flag masks object ids, lengths and payloads. It does not drop whole messages, and it was on for the trace that shows one.
```

```quiz
id: q-cp-two-copydata-for-one-binary-row
question: One binary row arrived as two `CopyData` messages, of 29 bytes and 2 bytes. What are they?
options:
  - text: A 19-byte file header plus a 10-byte row, and then the two-byte trailer, because the binary format is a file format rather than a row format
    correct: true
    explain: The dump shows eleven signature bytes, four of flags and four of header extension length, then a field count, a field length and four bytes of value, and `377 377` at the end, which is a field count of -1.
  - text: Two rows, since the query returned two
    why: The query had a `limit 1`. One row went out, and the text version of the same query sent one `CopyData` of 8 bytes.
  - text: The row, and then a checksum of it
    why: There is no checksum anywhere in the format. The last two bytes are a field count of -1, which marks the end of the file.
  - text: The row split because it crossed a buffer boundary
    why: Ten bytes crosses nothing. The split belongs to the format, and the same header and trailer arrive for a file of any size.
```

```quiz
id: q-cp-what-copyfail-left-behind
question: A copy in sent one row and then a `CopyFail`. How many rows did the table have afterwards?
options:
  - text: Two, which were the rows an earlier copy had loaded, because the abandoned copy was one statement and rolled back
    correct: true
    explain: The count read 2 both before and after. The server answered the `CopyFail` with sqlstate 57014, which is `query_canceled` rather than a complaint about the data.
  - text: Three, since the row had already been sent and accepted
    why: Sending is not committing. That row belonged to the copy's own statement, and abandoning the statement discarded it.
  - text: Zero, because the failure rolled back the session's earlier work as well
    why: Only the copy was in flight. The earlier copy had committed, and its two rows were untouched.
  - text: Two, because the server rejected the row's contents
    why: The count is right and the reason is not. The row was valid CSV for that table, and the client chose to stop.
```

```quiz
id: q-cp-the-format-is-a-claim
question: A binary copy file read back with `(format csv)` failed with `invalid input syntax for type integer` on the value `PGCOPY`. What does that prove?
options:
  - text: The format is a claim the client makes in the statement, and the server parses the bytes according to the claim without checking them against it
    correct: true
    explain: The file begins with a signature that says it is a binary copy file, and the server read that signature as the first CSV field of the first line.
  - text: The file was damaged by the round trip through disk
    why: The same file loaded five rows when it was read as binary, in the statement immediately before.
  - text: CSV cannot represent an integer
    why: CSV carries integers as characters, exactly as the text format does. The error is about the signature bytes, not about the type.
  - text: The server detects the format and refuses a mismatch
    why: It detected nothing. Had it looked at the signature it would have known, and the error would have named the format rather than a column.
```

```quiz
id: q-cp-copy-against-backslash-copy
question: What is the difference between `copy t from '<file>'` and psql's `\copy t from <file>`?
options:
  - text: The first is read by the server from its own filesystem, and the second is read by psql, which then sends the bytes as a copy from stdin
    correct: true
    explain: Writing with `copy u to '<path>'` produced a file the server owned and `pg_read_file` could read, while `\copy t from client.tsv` resolved the path on the client and needed no server privilege.
  - text: The second is faster, because it skips the protocol
    why: It uses more of the protocol, not less. psql sends `CopyData` messages exactly as the tracer did.
  - text: They are the same statement, and the backslash is psql's spelling of it
    why: One is a SQL statement the server executes and the other is a psql command. Only the first needs `pg_write_server_files` or superuser.
  - text: The first works on any table and the second only on tables psql can describe
    why: Both take any table or query. The difference is whose filesystem the path belongs to.
```

```quiz
id: q-cp-the-byte-inside-copydata
question: In a replication stream, what is the first byte of each `CopyData` payload?
options:
  - text: A message type belonging to the replication protocol, so `w` is a block of log and `k` is a keepalive from the primary
    correct: true
    explain: The physical stream returned `CopyData 'w' of 121 bytes` and then `CopyData 'k' of 18 bytes`, which is a second framing inside the payload of the first.
  - text: The first byte of the log record itself
    why: The record starts after the frame. An `XLogData` payload carries the type byte and three eight-byte fields before anything from the log.
  - text: A length prefix for the rest of the payload
    why: The length is already in the `CopyData` header, which is why the trace printed the size before the payload was read.
  - text: Nothing in particular, since the copy subprotocol treats the payload as opaque bytes
    why: The subprotocol does treat it as opaque, which is exactly why the replication protocol has to put a type byte there itself.
```

```quiz
id: q-cp-why-the-transaction-was-still-there
question: The tracer read five messages from slot `s1`, and `pg_recvlogical` then read the same transaction again. Why was it still there?
options:
  - text: A slot's position moves only when a client confirms a flush, and the tracer confirmed nothing
    correct: true
    explain: Transaction 764 was the tracer's two inserts, and `pg_recvlogical` printed it along with 765. An unconfirmed read changes no server-side state at all.
  - text: The slot was peeked rather than read, and a peek never consumes
    why: Peek and get are the SQL functions. The tracer used `START_REPLICATION`, which is the streaming path, and it consumed nothing either.
  - text: pg_recvlogical re-decoded the log from the beginning because it was given `0/0`
    why: It was given no start position at all. It streamed from where the slot stood, which was still before 764.
  - text: Both clients were reading a transaction that had not committed yet
    why: Decoding only hands up committed transactions. That one had committed before the tracer ever connected.
```

```quiz
id: q-cp-why-the-delete-named-one-column
question: The plugin `test_decoding` printed every column for an insert and an update, and only `id` for a delete. Why?
options:
  - text: The default replica identity is the primary key, so the key is all the log records for a delete
    correct: true
    explain: The relation message `pgoutput` sent says the same thing, with a replica identity of `d` and the key flag set on the first column only.
  - text: The plugin abbreviates a delete, because the other values are not interesting
    why: It prints what it is given. The log record for a delete carries the row's identity and nothing else.
  - text: The other columns were already null by the time the change was decoded
    why: They had values. The update immediately before it printed all three.
  - text: The option `skip-empty-xacts` dropped the rest of the line
    why: That option drops transactions with no visible change. It does not alter what a change prints.
```

## What to remember

- A copy starts as an ordinary query. There is no message that begins one; the client sends `copy ...` as text, and the mode change is in the reply. `CopyOutResponse` means the server will send, `CopyInResponse` means the client will, and `CopyBothResponse` means both, for as long as the connection lives.
- All three responses carry the same three fields: an overall format byte, a column count, and a format code per column. `\x00 2 0 0` is text with two text columns and is 11 bytes; `\x01 1 1` is binary with one binary column and is 9. A `CopyBothResponse` has zero columns, because a replication stream is bytes and not a result set.
- The stream itself is `CopyData` messages. One `CopyData` is one row in the text format here, but the protocol says only that a `CopyData` carries some of the stream - where the rows fall inside it is the format's business, not the protocol's.
- A copy out ends with `CopyDone` from the server and then the statement's own `CommandComplete`, whose tag carries the row count. A copy in ends with `CopyDone` from the client, and the server replies with the tag. The count comes from whichever side counted.
- `CopyFail` is the only way to abandon a copy in without closing the connection. The server answers with an `ErrorResponse` whose sqlstate is `57014`, `query_canceled`, and whose `W` field names the line reached. The copy is one statement, so everything it had loaded is rolled back.
- The text format is a line per row, a tab between columns, `\t` and `\n` for a tab and a newline inside a value, and `\N` for a null. It is what `pg_dump` writes, with the column list spelled out and `\.` to end the data.
- CSV keeps a literal tab, quotes a value containing a newline so that one row can span lines, and writes a null as an empty field - so CSV cannot tell a null from an empty string unless `null` gives it a marker. `delimiter` and `null` govern reading and writing alike.
- The binary format is a file format. Nineteen bytes of header - an eleven-byte signature built to be damaged visibly by any line-ending or high-bit mangling, four of flags, four of header extension length - then a field count, a length and the raw bytes per field, then a two-byte trailer of -1. One row of one integer is 29 bytes plus a 2-byte trailer.
- The format is a claim the client makes, not something the server detects. A binary file read with `(format csv)` fails with `invalid input syntax for type integer` on the value `PGCOPY`, because the signature was parsed as the first CSV field.
- `copy ... to '<file>'` and `copy ... from '<file>'` are the server's filesystem, written and read by the backend process as the user the server runs as, which is why they need superuser or `pg_write_server_files`. psql's `\copy` is the client's filesystem, and it works by sending a copy from stdin, so it needs no privilege at all.
- `on_error ignore` skips rows the server cannot parse and reports them with `log_verbosity verbose`; the tag then counts rows loaded rather than rows read. `reject_limit` caps the tolerance, and exceeding it is an error naming the line and the value.
- `freeze` marks copied rows as visible to everyone so that no later vacuum has to, and the server allows it only when the table was created or truncated in the same transaction - which is the only time there is no older state anyone could need to see.
- `pg_stat_progress_copy` holds a row per copy that is running, with `bytes_processed` against `bytes_total` and counters for tuples processed, excluded by a `WHERE` and skipped by `on_error`. It is empty unless you look while a copy is in flight, from another session.
- Replication is asked for in the startup packet, not with a command. `replication=true` gives a physical walsender that refuses SQL outright, and `replication=database` gives a logical one attached to a database that accepts both SQL and replication commands. Neither can be changed after the connection is up.
- The replication commands travel as ordinary `Query` messages into a different grammar. `IDENTIFY_SYSTEM`, `CREATE_REPLICATION_SLOT`, `READ_REPLICATION_SLOT`, `START_REPLICATION`, `SHOW`, `BASE_BACKUP` and `DROP_REPLICATION_SLOT` are in it, and a word that is not gets a syntax error with a caret, exactly like a SQL one.
- A physical slot has no plugin, no snapshot and a consistent point of `0/0` until it reserves WAL. A logical slot has all three, and the exported snapshot is what lets a client copy a table's current contents and then stream from the slot with nothing missed and nothing applied twice.
- Inside a replication `CopyData` the payload has a type byte of its own. `w` is an `XLogData` message - the type byte plus a start position, an end position and the server's clock, 25 bytes of frame, then the payload - and `k` is a primary keepalive of 18 bytes. The protocol frames the copy; the replication protocol frames what is inside it.
- A slot's position moves only when a client confirms a flush. A client that reads messages and confirms nothing leaves the slot exactly where it was, which is why the tracer's five messages were still there for `pg_recvlogical` to read again.
- The plugin decides what a logical stream looks like. `test_decoding` prints text for people; `pgoutput` sends a relation message naming the schema, the table, the replica identity and each column with its type object id and key flag, and then refers to that relation by its four-byte object id in every change. 23 and 25 are `int4` and `text`, as they were in the previous lesson.
- A delete carries only the replica identity, which by default is the primary key. That is why `test_decoding` printed one column for a delete and all three for an update, and why a table with no primary key cannot be replicated until it is told what to use.
- `pg_logical_slot_peek_changes` reads without consuming and `pg_logical_slot_get_changes` consumes, so a peek twice gives the same nine rows and a get twice gives nine and then none. Plugin options go in the same call, and `skip-empty-xacts` and `include-xids` change what the text looks like, not what was decoded.
- A publication is a named set of tables plus the actions to send for them, read by `pgoutput` on the sending side. A subscription is two things at once - local catalogue rows and a slot on the publisher - so `drop subscription` tries to drop that slot, and `alter subscription ... set (slot_name = none)` is how you drop one whose publisher is gone.
- `wal_level`, `max_wal_senders` and `max_replication_slots` are `postmaster` and need a restart. `max_slot_wal_keep_size` is -1 by default, so a slot nobody reads keeps log segments until the disk fills; setting it chooses to break the subscriber instead. `wal_sender_timeout` is 60 seconds, which is how long a sender waits for a client that never replies.
- `pg_receivewal` and `pg_basebackup` are clients of the same protocol. The first appears in `pg_stat_replication` as a streaming async sender and writes the segment it is filling with a `.partial` suffix; the second runs `BASE_BACKUP` and receives a data directory as copy data, adding `backup_label` and `backup_manifest` to it.
- A slot is the one thing in all of this that outlives its connection. Three slots were still there, inactive, after every client had gone, holding their positions so a consumer can come back - which is both the point of a slot and the reason one has to be dropped.
- The other server engine has no copy subprotocol and no slots. Bulk loading is `LOAD DATA`, governed by a server-wide `secure_file_priv` directory and by `local_infile` for the client-side variant, both closed by default rather than granted to a role. Replication is the binary log, one format, written always, with `binlog_format` and `binlog_row_image` deciding what a row event carries.
- The file based engine has neither, because it has no connection. Its import and export are shell commands - `.mode csv` with `.output`, `.import --csv`, `.dump` for SQL and `.backup` for a byte copy - and an imported CSV gives every column the type `TEXT`, because a CSV carries no types. Its nearest answer to replication is the session extension, which packages changes as an object instead of a stream.
- In all three engines the thing that frames the bytes is separate from the thing that knows what they mean. That is why one subprotocol with three doors can carry a CSV file, a binary file, a block of log and a decoded transaction without knowing the difference between them.

## Practical tasks

```task
id: p-cp-one-copy-in-each-direction
title: "One copy in each direction"
folder: /home/learner/lab/cp-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/cp-t1
  cd /home/learner/lab/cp-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd bb
  rm -f out.txt in.txt formats.txt files.txt o.txt e.txt ctrace initdb.log lab.log t.bin server.txt client.tsv load.tsv dump.sql s.db s.csv b.db
  cat > ctrace.c <<'CEOF'
  /* ctrace.c -- drive the copy and replication subprotocols through libpq and trace them.
     The handshake is not traced: tracing starts once the connection is up,
     so every line below belongs to the copy subprotocol or to replication.
     usage: ctrace "conninfo" <mode> [arguments ...]
     modes: out <sql>                   copy to stdout, read every CopyData
            binout <sql>                the same, in the binary format
            in <sql> <row> [row ...]    copy from stdin, send CopyData, then CopyDone
            fail <sql> <row>            copy from stdin, then CopyFail
            ident                       IDENTIFY_SYSTEM on a replication connection
            logical <slot> <n>          START_REPLICATION on a logical slot, read n messages
            phys <n>                    START_REPLICATION on the physical stream, read n messages
     A row is given without its newline: ctrace appends the one the format needs.
  */
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>
  #include <libpq-fe.h>
  static void show(PGresult *r)
  {
      ExecStatusType s = PQresultStatus(r);
      printf("= %s", PQresStatus(s));
      if (s == PGRES_TUPLES_OK)
          printf(", %d rows, %d columns", PQntuples(r), PQnfields(r));
      if (s == PGRES_COMMAND_OK && PQcmdTuples(r)[0])
          printf(", %s rows affected", PQcmdTuples(r));
      if (s == PGRES_FATAL_ERROR)
          printf(", sqlstate %s", PQresultErrorField(r, PG_DIAG_SQLSTATE));
      printf("\n");
      fflush(stdout);
  }
  static PGconn *open_traced(const char *info)
  {
      PGconn *c = PQconnectdb(info);
      if (PQstatus(c) != CONNECTION_OK) {
          printf("= not connected: %s", PQerrorMessage(c));
          fflush(stdout);
          exit(1);
      }
      PQtrace(c, stdout);
      PQsetTraceFlags(c, PQTRACE_SUPPRESS_TIMESTAMPS | PQTRACE_REGRESS_MODE);
      printf("= connected, protocol %d.%d\n", PQfullProtocolVersion(c) / 10000,
             PQfullProtocolVersion(c) % 10000);
      fflush(stdout);
      return c;
  }
  static int put_row(PGconn *c, const char *row)
  {
      char buf[1024];
      int n = snprintf(buf, sizeof(buf), "%s\n", row);
      return PQputCopyData(c, buf, n);
  }
  static void drain(PGconn *c, int limit, int tag)
  {
      char *buf = NULL;
      int n, got = 0;
      while ((n = PQgetCopyData(c, &buf, 0)) > 0) {
          got++;
          if (tag)
              printf("= CopyData '%c' of %d bytes\n", buf[0], n);
          else if (limit == 0)
              printf("= CopyData of %d bytes\n", n);
          PQfreemem(buf);
          buf = NULL;
          if (limit > 0 && got >= limit)
              break;
      }
      if (n == -1)
          printf("= end of copy data after %d messages\n", got);
      else if (n == -2)
          printf("= copy read failed: %s", PQerrorMessage(c));
      else
          printf("= stopped after %d messages\n", got);
      fflush(stdout);
  }
  int main(int argc, char **argv)
  {
      PGconn *c;
      PGresult *r;
      int i;
      if (argc < 3) {
          printf("usage: ctrace \"conninfo\" <mode> [arguments ...]\n");
          return 2;
      }
      c = open_traced(argv[1]);
      if (strcmp(argv[2], "out") == 0 || strcmp(argv[2], "binout") == 0) {
          r = PQexec(c, argv[3]);
          show(r);
          PQclear(r);
          drain(c, 0, 0);
          r = PQgetResult(c);
          show(r);
          PQclear(r);
      } else if (strcmp(argv[2], "in") == 0) {
          r = PQexec(c, argv[3]);
          show(r);
          PQclear(r);
          for (i = 4; i < argc; i++)
              if (put_row(c, argv[i]) != 1)
                  printf("= put failed: %s", PQerrorMessage(c));
          if (PQputCopyEnd(c, NULL) != 1)
              printf("= end failed: %s", PQerrorMessage(c));
          r = PQgetResult(c);
          show(r);
          PQclear(r);
      } else if (strcmp(argv[2], "fail") == 0) {
          r = PQexec(c, argv[3]);
          show(r);
          PQclear(r);
          put_row(c, argv[4]);
          if (PQputCopyEnd(c, "the loader gave up") != 1)
              printf("= end failed: %s", PQerrorMessage(c));
          r = PQgetResult(c);
          show(r);
          PQclear(r);
      } else if (strcmp(argv[2], "ident") == 0) {
          r = PQexec(c, "IDENTIFY_SYSTEM");
          show(r);
          if (PQntuples(r) == 1)
              printf("= timeline %s, database %s\n", PQgetvalue(r, 0, 1), PQgetvalue(r, 0, 3));
          PQclear(r);
      } else if (strcmp(argv[2], "logical") == 0) {
          char cmd[256];
          snprintf(cmd, sizeof(cmd), "START_REPLICATION SLOT %s LOGICAL 0/0", argv[3]);
          r = PQexec(c, cmd);
          show(r);
          PQclear(r);
          drain(c, atoi(argv[4]), 1);
      } else if (strcmp(argv[2], "phys") == 0) {
          char cmd[256];
          r = PQexec(c, "IDENTIFY_SYSTEM");
          snprintf(cmd, sizeof(cmd), "START_REPLICATION %s TIMELINE %s",
                   PQgetvalue(r, 0, 2), PQgetvalue(r, 0, 1));
          PQclear(r);
          r = PQexec(c, cmd);
          show(r);
          PQclear(r);
          drain(c, atoi(argv[3]), 1);
      } else {
          printf("= no such mode\n");
          PQfinish(c);
          return 2;
      }
      fflush(stdout);
      PQfinish(c);
      printf("= closed\n");
      return 0;
  }
  CEOF
goal: |
  1. Build a cluster of your own in `pgd` on port 6136 with its socket in this folder, listening on `127.0.0.1`, with no log line prefix, autovacuum off, `log_statement` set to `all`, `wal_level` set to `logical`, four WAL senders and eight replication slots, and start it. Compile `ctrace.c`, which this task has written for you, with `gcc -O2 -Wall -o ctrace ctrace.c -I"$(pg_config --includedir)" -lpq`. Create `t (id int primary key, v int, name text)` and fill it with five rows where `v` is `i % 10` and `name` is `row` and the number. Stop the cluster and remove the directory at the end.
  2. Record in `out.txt` the line the compile prints, then the port and the `wal_level` setting, then the rows in the table, then the whole trace of an `out` run of a copy of three rows to stdout with the tracer's own lines, then a census by direction and message name of an `out` run of the whole table, then the copy messages of an `out` run of one row, then the copy messages of a `binout` run of one row in the binary format.
  3. Record in `in.txt` the whole trace of an `in` run that sends two CSV rows into `u`, then the rows the table holds, then the whole trace of a `fail` run that sends one row and then gives up, then the rows the table holds afterwards.
  4. Record in `formats.txt` a table holding a tab, a newline and a null copied to stdout in the text format, then in CSV with a header, then in CSV with a delimiter and a null marker of its own, then the bytes of one text row and of one binary row. Record in `files.txt` the result of writing the table to a server side file in the binary format, reading it back into another table and counting it, then the first two lines of reading the same file as CSV, then the mode, owner and name of that file, then a copy of `u` to a server side file and what `pg_read_file` makes of it, then a `\copy` of a row in from a client side file with the row read back, then a `\copy` of two ids out to stdout.
hints:
  - 'A copy starts as an ordinary Query, and the mode change is in the reply'
  - 'The three numbers in a CopyOutResponse are the overall format, the column count and a format code per column'
  - 'In a copy in the CopyData messages are the ones the frontend sends'
  - 'The binary format is a file format, so the header and the trailer travel as copy data too'
solution: |
  cd /home/learner/lab/cp-t1
  W=/home/learner/lab/cp-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 6136" "unix_socket_directories = '$W'" "listen_addresses = '127.0.0.1'" "log_line_prefix = ''" "autovacuum = off" "log_statement = 'all'" "wal_level = logical" "max_wal_senders = 4" "max_replication_slots = 8" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 6136 -d postgres -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 6136 -d postgres"
  C="host=127.0.0.1 port=6136 dbname=postgres user=learner sslmode=disable"
  R="host=127.0.0.1 port=6136 dbname=postgres user=learner replication=database sslmode=disable"
  P="host=127.0.0.1 port=6136 dbname=postgres user=learner replication=true sslmode=disable"
  gcc -O2 -Wall -o ctrace ctrace.c -I"$(pg_config --includedir)" -lpq && echo "compiled with no warnings" >> out.txt
  $Q -q -c "create table t (id int primary key, v int, name text)" -c "insert into t select i, i % 10, 'row ' || i from generate_series(1, 5) as i"
  $Q -tAc "select current_setting('port') as the_port, current_setting('wal_level') as wal_level" >> out.txt
  $Q -tAc "select count(*) as rows from t" >> out.txt
  ./ctrace "$C" out "copy (select id, name from t order by id limit 3) to stdout" > o.txt 2> e.txt
  cat o.txt >> out.txt
  ./ctrace "$C" out "copy t to stdout" > o.txt 2> e.txt
  awk -F'\t' 'NF >= 3 {print $1 "|" $3}' o.txt | sort | uniq -c >> out.txt
  ./ctrace "$C" out "copy (select id, name from t order by id limit 1) to stdout" > o.txt 2> e.txt
  grep -E "CopyOutResponse|CopyData|CopyDone" o.txt >> out.txt
  ./ctrace "$C" binout "copy (select id from t order by id limit 1) to stdout with (format binary)" > o.txt 2> e.txt
  grep -E "CopyOutResponse|CopyData|CopyDone" o.txt >> out.txt
  $Q -q -c "create table u (id int, name text)"
  ./ctrace "$C" in "copy u from stdin with (format csv)" "1,one" "2,two" >> in.txt 2>&1
  $Q -tAc "select count(*) as rows_in_u from u" >> in.txt
  ./ctrace "$C" fail "copy u from stdin with (format csv)" "9,nine" >> in.txt 2>&1
  $Q -tAc "select count(*) as rows_in_u_afterwards from u" >> in.txt
  $Q -q -c "create table e (a text, b text)" -c "insert into e values (E'has\ta tab', E'has\na newline'), (null, 'plain')"
  $Q -c "copy e to stdout" >> formats.txt
  $Q -c "copy e to stdout with (format csv, header)" >> formats.txt
  $Q -c "copy e to stdout with (format csv, delimiter ';', null 'EMPTY')" >> formats.txt
  $Q -c "copy (select id, name from t order by id limit 1) to stdout" | od -An -c >> formats.txt
  $Q -c "copy (select id from t order by id limit 1) to stdout with (format binary)" | od -An -c >> formats.txt
  $Q -q -c "create table t2 (id int primary key, v int, name text)"
  $Q -c "copy t to '$W/t.bin' with (format binary)" -c "copy t2 from '$W/t.bin' with (format binary)" -c "select count(*) as rows_in_t2 from t2" >> files.txt
  $Q -c "copy t2 from '$W/t.bin' with (format csv)" 2>&1 | head -2 >> files.txt
  ls -l $W/t.bin | awk '{print $1, $3, $9}' >> files.txt
  $Q -c "copy u to '$W/server.txt'" >> files.txt
  $Q -tAc "select pg_read_file('$W/server.txt')" >> files.txt
  printf '500\t5\tfive hundred\n' > client.tsv
  $Q -c "\copy t from client.tsv" -c "select name from t where id = 500" >> files.txt
  $Q -c "\copy (select id from t order by id limit 2) to stdout" >> files.txt
  rm -f o.txt e.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "a copy out, message by message"
    run: cd /home/learner/lab/cp-t1 && test -s out.txt && cat out.txt
    expect: |
      compiled with no warnings
      6136|logical
      5
      = connected, protocol 3.0
      F	64	Query	 "copy (select id, name from t order by id limit 3) to stdout"
      B	11	CopyOutResponse	 \x00 2 0 0
      = PGRES_COPY_OUT
      B	12	CopyData	 'BBBB'
      = CopyData of 8 bytes
      B	12	CopyData	 'BBBB'
      = CopyData of 8 bytes
      B	12	CopyData	 'BBBB'
      = CopyData of 8 bytes
      = end of copy data after 3 messages
      B	4	CopyDone
      B	11	CommandComplete	 "COPY 3"
      = PGRES_COMMAND_OK, 3 rows affected
      F	4	Terminate
      = closed
            1 B|CommandComplete
            5 B|CopyData
            1 B|CopyDone
            1 B|CopyOutResponse
            1 F|Query
            1 F|Terminate
      B	11	CopyOutResponse	 \x00 2 0 0
      B	12	CopyData	 'BBBB'
      = CopyData of 8 bytes
      B	4	CopyDone
      B	9	CopyOutResponse	 \x01 1 1
      B	33	CopyData	 'BBBB'
      = CopyData of 29 bytes
      B	6	CopyData	 'BBBB'
      = CopyData of 2 bytes
      B	4	CopyDone
  - name: "a copy in, and one abandoned"
    run: cd /home/learner/lab/cp-t1 && test -s in.txt && cat in.txt
    expect: |
      = connected, protocol 3.0
      F	40	Query	 "copy u from stdin with (format csv)"
      B	11	CopyInResponse	 \x00 2 0 0
      = PGRES_COPY_IN
      F	10	CopyData	 'BBBB'
      F	10	CopyData	 'BBBB'
      F	4	CopyDone
      B	11	CommandComplete	 "COPY 2"
      = PGRES_COMMAND_OK, 2 rows affected
      F	4	Terminate
      = closed
      2
      = connected, protocol 3.0
      F	40	Query	 "copy u from stdin with (format csv)"
      B	11	CopyInResponse	 \x00 2 0 0
      = PGRES_COPY_IN
      F	11	CopyData	 'BBBB'
      F	23	CopyFail	 "the loader gave up"
      B	NN	ErrorResponse	 S "ERROR" V "ERROR" C "57014" M "COPY from stdin failed: the loader gave up" W "COPY u, line 2" F "SSSS" L "SSSS" R "SSSS" \x00
      = PGRES_FATAL_ERROR, sqlstate 57014
      F	4	Terminate
      = closed
      2
  - name: "the three formats, byte for byte"
    run: cd /home/learner/lab/cp-t1 && test -s formats.txt && cat formats.txt
    expect: |
      has\ta tab	has\na newline
      \N	plain
      a,b
      has	a tab,"has
      a newline"
      ,plain
      has	a tab;"has
      a newline"
      EMPTY;plain
         1  \t   r   o   w       1  \n
         P   G   C   O   P   Y  \n 377  \r  \n  \0  \0  \0  \0  \0  \0
        \0  \0  \0  \0 001  \0  \0  \0 004  \0  \0  \0 001 377 377
  - name: "a file at each end"
    run: cd /home/learner/lab/cp-t1 && test -s files.txt && cat files.txt
    expect: |
      COPY 5
      COPY 5
       rows_in_t2 
      ------------
                5
      (1 row)
      
      ERROR:  invalid input syntax for type integer: "PGCOPY"
      CONTEXT:  COPY t2, line 1, column id: "PGCOPY"
      -rw-r--r-- learner /home/learner/lab/cp-t1/t.bin
      COPY 2
      1	one
      2	two
      
      COPY 1
           name     
      --------------
       five hundred
      (1 row)
      
      1
      2
```

```task
id: p-cp-skipped-rows-and-a-replication-connection
title: "Skipped rows, and a replication connection"
folder: /home/learner/lab/cp-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/cp-t2
  cd /home/learner/lab/cp-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd bb
  rm -f skip.txt watch.txt conn.txt cmds.txt o.txt e.txt ctrace initdb.log lab.log t.bin server.txt client.tsv load.tsv dump.sql s.db s.csv b.db
  cat > ctrace.c <<'CEOF'
  /* ctrace.c -- drive the copy and replication subprotocols through libpq and trace them.
     The handshake is not traced: tracing starts once the connection is up,
     so every line below belongs to the copy subprotocol or to replication.
     usage: ctrace "conninfo" <mode> [arguments ...]
     modes: out <sql>                   copy to stdout, read every CopyData
            binout <sql>                the same, in the binary format
            in <sql> <row> [row ...]    copy from stdin, send CopyData, then CopyDone
            fail <sql> <row>            copy from stdin, then CopyFail
            ident                       IDENTIFY_SYSTEM on a replication connection
            logical <slot> <n>          START_REPLICATION on a logical slot, read n messages
            phys <n>                    START_REPLICATION on the physical stream, read n messages
     A row is given without its newline: ctrace appends the one the format needs.
  */
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>
  #include <libpq-fe.h>
  static void show(PGresult *r)
  {
      ExecStatusType s = PQresultStatus(r);
      printf("= %s", PQresStatus(s));
      if (s == PGRES_TUPLES_OK)
          printf(", %d rows, %d columns", PQntuples(r), PQnfields(r));
      if (s == PGRES_COMMAND_OK && PQcmdTuples(r)[0])
          printf(", %s rows affected", PQcmdTuples(r));
      if (s == PGRES_FATAL_ERROR)
          printf(", sqlstate %s", PQresultErrorField(r, PG_DIAG_SQLSTATE));
      printf("\n");
      fflush(stdout);
  }
  static PGconn *open_traced(const char *info)
  {
      PGconn *c = PQconnectdb(info);
      if (PQstatus(c) != CONNECTION_OK) {
          printf("= not connected: %s", PQerrorMessage(c));
          fflush(stdout);
          exit(1);
      }
      PQtrace(c, stdout);
      PQsetTraceFlags(c, PQTRACE_SUPPRESS_TIMESTAMPS | PQTRACE_REGRESS_MODE);
      printf("= connected, protocol %d.%d\n", PQfullProtocolVersion(c) / 10000,
             PQfullProtocolVersion(c) % 10000);
      fflush(stdout);
      return c;
  }
  static int put_row(PGconn *c, const char *row)
  {
      char buf[1024];
      int n = snprintf(buf, sizeof(buf), "%s\n", row);
      return PQputCopyData(c, buf, n);
  }
  static void drain(PGconn *c, int limit, int tag)
  {
      char *buf = NULL;
      int n, got = 0;
      while ((n = PQgetCopyData(c, &buf, 0)) > 0) {
          got++;
          if (tag)
              printf("= CopyData '%c' of %d bytes\n", buf[0], n);
          else if (limit == 0)
              printf("= CopyData of %d bytes\n", n);
          PQfreemem(buf);
          buf = NULL;
          if (limit > 0 && got >= limit)
              break;
      }
      if (n == -1)
          printf("= end of copy data after %d messages\n", got);
      else if (n == -2)
          printf("= copy read failed: %s", PQerrorMessage(c));
      else
          printf("= stopped after %d messages\n", got);
      fflush(stdout);
  }
  int main(int argc, char **argv)
  {
      PGconn *c;
      PGresult *r;
      int i;
      if (argc < 3) {
          printf("usage: ctrace \"conninfo\" <mode> [arguments ...]\n");
          return 2;
      }
      c = open_traced(argv[1]);
      if (strcmp(argv[2], "out") == 0 || strcmp(argv[2], "binout") == 0) {
          r = PQexec(c, argv[3]);
          show(r);
          PQclear(r);
          drain(c, 0, 0);
          r = PQgetResult(c);
          show(r);
          PQclear(r);
      } else if (strcmp(argv[2], "in") == 0) {
          r = PQexec(c, argv[3]);
          show(r);
          PQclear(r);
          for (i = 4; i < argc; i++)
              if (put_row(c, argv[i]) != 1)
                  printf("= put failed: %s", PQerrorMessage(c));
          if (PQputCopyEnd(c, NULL) != 1)
              printf("= end failed: %s", PQerrorMessage(c));
          r = PQgetResult(c);
          show(r);
          PQclear(r);
      } else if (strcmp(argv[2], "fail") == 0) {
          r = PQexec(c, argv[3]);
          show(r);
          PQclear(r);
          put_row(c, argv[4]);
          if (PQputCopyEnd(c, "the loader gave up") != 1)
              printf("= end failed: %s", PQerrorMessage(c));
          r = PQgetResult(c);
          show(r);
          PQclear(r);
      } else if (strcmp(argv[2], "ident") == 0) {
          r = PQexec(c, "IDENTIFY_SYSTEM");
          show(r);
          if (PQntuples(r) == 1)
              printf("= timeline %s, database %s\n", PQgetvalue(r, 0, 1), PQgetvalue(r, 0, 3));
          PQclear(r);
      } else if (strcmp(argv[2], "logical") == 0) {
          char cmd[256];
          snprintf(cmd, sizeof(cmd), "START_REPLICATION SLOT %s LOGICAL 0/0", argv[3]);
          r = PQexec(c, cmd);
          show(r);
          PQclear(r);
          drain(c, atoi(argv[4]), 1);
      } else if (strcmp(argv[2], "phys") == 0) {
          char cmd[256];
          r = PQexec(c, "IDENTIFY_SYSTEM");
          snprintf(cmd, sizeof(cmd), "START_REPLICATION %s TIMELINE %s",
                   PQgetvalue(r, 0, 2), PQgetvalue(r, 0, 1));
          PQclear(r);
          r = PQexec(c, cmd);
          show(r);
          PQclear(r);
          drain(c, atoi(argv[3]), 1);
      } else {
          printf("= no such mode\n");
          PQfinish(c);
          return 2;
      }
      fflush(stdout);
      PQfinish(c);
      printf("= closed\n");
      return 0;
  }
  CEOF
goal: |
  1. Build a cluster of your own in `pgd` on port 6137 with the same nine settings as the first task, and start it. Compile `ctrace.c` and fill `t` with five rows exactly as in the first task. Stop the cluster and remove the directory at the end.
  2. Record in `skip.txt` the line the compile prints, then the port and the `log_statement` setting, then what three lines with one bad value among them produce on a copy in with `on_error ignore` and `log_verbosity verbose`, then the rows the table holds, then the first three lines two bad values produce at a reject limit of one, then the last two lines of a `freeze` copy inside a transaction that truncates first, then the first two lines of the same copy outside one.
  3. Record in `watch.txt` the columns of `pg_stat_progress_copy` as one line and how many rows it holds, then the numbered `COPY` line, data lines and end marker of a data only dump of `u`.
  4. Record in `conn.txt` the `wal_level` setting, then the first four lines a `select` gets on a connection carrying `replication=database`, then the first two lines it gets on one carrying `replication=true`, then the whole trace of an `ident` run with the system id and the log positions masked. Record in `cmds.txt` the slots the cluster starts with, then what `CREATE_REPLICATION_SLOT ... PHYSICAL`, `READ_REPLICATION_SLOT`, `SHOW wal_level` and `DROP_REPLICATION_SLOT` answer on a replication connection, then the first three lines a command that does not exist gets, then the trace of a `phys` run reading two messages with the row description, command completes and ready messages filtered out, then the first two lines of a base backup taken with no WAL, the first six names in the directory it made, and whether it has a backup label.
hints:
  - 'The tag on a copy with on_error counts the rows that were loaded, not the rows that were read'
  - 'A freeze is only allowed when the table was created or truncated in the same transaction'
  - 'Replication is asked for in the connection string, and the two spellings behave differently'
  - 'The replication commands travel as ordinary Query messages into a grammar of their own'
solution: |
  cd /home/learner/lab/cp-t2
  W=/home/learner/lab/cp-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 6137" "unix_socket_directories = '$W'" "listen_addresses = '127.0.0.1'" "log_line_prefix = ''" "autovacuum = off" "log_statement = 'all'" "wal_level = logical" "max_wal_senders = 4" "max_replication_slots = 8" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 6137 -d postgres -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 6137 -d postgres"
  C="host=127.0.0.1 port=6137 dbname=postgres user=learner sslmode=disable"
  R="host=127.0.0.1 port=6137 dbname=postgres user=learner replication=database sslmode=disable"
  P="host=127.0.0.1 port=6137 dbname=postgres user=learner replication=true sslmode=disable"
  gcc -O2 -Wall -o ctrace ctrace.c -I"$(pg_config --includedir)" -lpq && echo "compiled with no warnings" >> skip.txt
  $Q -q -c "create table t (id int primary key, v int, name text)" -c "insert into t select i, i % 10, 'row ' || i from generate_series(1, 5) as i"
  $Q -tAc "select current_setting('port') as the_port, current_setting('log_statement') as log_statement" >> skip.txt
  $Q -q -c "create table w (id int)"
  printf '1\nx\n3\n' | $Q -c "copy w from stdin with (on_error ignore, log_verbosity verbose)" >> skip.txt 2>&1
  $Q -tAc "select count(*) as rows_in_w from w" >> skip.txt
  printf 'x\ny\n' | $Q -c "copy w from stdin with (on_error ignore, reject_limit 1)" 2>&1 | head -3 >> skip.txt
  $Q -q -c "create table t2 (id int primary key, v int, name text)"
  $Q -qc "copy t to '$W/t.bin' with (format binary)" > /dev/null
  $Q -c "begin; truncate t2; copy t2 from '$W/t.bin' with (format binary, freeze); commit;" | tail -2 >> skip.txt
  $Q -c "copy t2 from '$W/t.bin' with (format binary, freeze)" 2>&1 | head -2 >> skip.txt
  $Q -q -c "create table u (id int, name text)"
  printf '1,one\n2,two\n' | $Q -q -c "copy u from stdin with (format csv)"
  $Q -tAc "select string_agg(column_name, ' ' order by ordinal_position) as columns from information_schema.columns where table_name = 'pg_stat_progress_copy'" >> watch.txt
  $Q -tAc "select count(*) as a_copy_in_progress from pg_stat_progress_copy" >> watch.txt
  pg_dump -h $W -p 6137 -d postgres -t u --data-only > dump.sql
  grep -nE "^(COPY public|1|2)" dump.sql >> watch.txt
  grep -nxF '\.' dump.sql >> watch.txt
  rm -f dump.sql
  $Q -tAc "select current_setting('wal_level') as wal_level" >> conn.txt
  psql -w -X "$R" -c "select 1 as sql_on_a_logical_replication_connection" 2>&1 | head -4 >> conn.txt
  psql -w -X "$P" -c "select 1" 2>&1 | head -2 >> conn.txt
  ./ctrace "$R" ident 2>&1 | sed -E "s/19 '[0-9]+'/19 'SYSTEMID'/; s#[0-9A-F]+/[0-9A-F]+#LSN#g" >> conn.txt
  $Q -tAc "select count(*) as slots_at_the_start from pg_replication_slots" >> cmds.txt
  psql -w -X "$R" -c "CREATE_REPLICATION_SLOT ps1 PHYSICAL" -c "READ_REPLICATION_SLOT ps1" -c "SHOW wal_level" -c "DROP_REPLICATION_SLOT ps1" >> cmds.txt 2>&1
  psql -w -X "$R" -c "nosuchcommand" 2>&1 | head -3 >> cmds.txt
  $Q -qtAc "select pg_switch_wal()" > /dev/null
  ./ctrace "$P" phys 2 2>&1 | sed -E "s/19 '[0-9]+'/19 'SYSTEMID'/; s#[0-9A-F]+/[0-9A-F]+#LSN#g" | grep -vE "RowDescription|CommandComplete|ReadyForQuery" >> cmds.txt
  rm -rf bb
  pg_basebackup -h 127.0.0.1 -p 6137 -D bb -X none 2>&1 | head -2 >> cmds.txt
  ls bb | head -6 >> cmds.txt
  test -f bb/backup_label && echo "backup_label is there" >> cmds.txt
  rm -rf bb
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "rows the server was allowed to skip"
    run: cd /home/learner/lab/cp-t2 && test -s skip.txt && cat skip.txt
    expect: |
      compiled with no warnings
      6137|all
      NOTICE:  skipping row due to data type incompatibility at line 2 for column "id": "x"
      NOTICE:  1 row was skipped due to data type incompatibility
      COPY 2
      2
      ERROR:  skipped more than REJECT_LIMIT (1) rows due to data type incompatibility
      CONTEXT:  COPY w, line 2, column id: "y"
      COPY 5
      COMMIT
      ERROR:  cannot perform COPY FREEZE because the table was not created or truncated in the current subtransaction
  - name: "watching a copy, and the dump that is one"
    run: cd /home/learner/lab/cp-t2 && test -s watch.txt && cat watch.txt
    expect: |
      pid datid datname relid command type bytes_processed bytes_total tuples_processed tuples_excluded tuples_skipped
      0
      26:COPY public.u (id, name) FROM stdin;
      27:1	one
      28:2	two
      29:\.
  - name: "two kinds of replication connection"
    run: cd /home/learner/lab/cp-t2 && test -s conn.txt && cat conn.txt
    expect: |
      logical
       sql_on_a_logical_replication_connection 
      -----------------------------------------
                                             1
      (1 row)
      ERROR:  cannot execute SQL commands in WAL sender for physical replication
      = connected, protocol 3.0
      F	20	Query	 "IDENTIFY_SYSTEM"
      B	111	RowDescription	 4 "systemid" NNNN 0 NNNN 65535 -1 0 "timeline" NNNN 0 NNNN 8 -1 0 "xlogpos" NNNN 0 NNNN 65535 -1 0 "dbname" NNNN 0 NNNN 65535 -1 0
      B	59	DataRow	 4 19 'SYSTEMID' 1 '1' 9 'LSN' 8 'postgres'
      B	20	CommandComplete	 "IDENTIFY_SYSTEM"
      B	5	ReadyForQuery	 I
      = PGRES_TUPLES_OK, 1 rows, 4 columns
      = timeline 1, database postgres
      F	4	Terminate
      = closed
  - name: "the commands, the stream and a base backup"
    run: cd /home/learner/lab/cp-t2 && test -s cmds.txt && cat cmds.txt
    expect: |
      0
       slot_name | consistent_point | snapshot_name | output_plugin 
      -----------+------------------+---------------+---------------
       ps1       | 0/0              |               | 
      (1 row)
      
       slot_type | restart_lsn | restart_tli 
      -----------+-------------+-------------
       physical  |             |            
      (1 row)
      
       wal_level 
      -----------
       logical
      (1 row)
      
      DROP_REPLICATION_SLOT
      ERROR:  syntax error at or near "nosuchcommand"
      LINE 1: nosuchcommand
              ^
      = connected, protocol 3.0
      F	20	Query	 "IDENTIFY_SYSTEM"
      B	51	DataRow	 4 19 'SYSTEMID' 1 '1' 9 'LSN' -1
      F	43	Query	 "START_REPLICATION LSN TIMELINE 1"
      B	7	CopyBothResponse	 \x00 0
      = PGRES_COPY_BOTH
      B	125	CopyData	 'BBBB'
      = CopyData 'w' of 121 bytes
      B	22	CopyData	 'BBBB'
      = CopyData 'k' of 18 bytes
      = stopped after 2 messages
      F	4	Terminate
      = closed
      NOTICE:  WAL archiving is not enabled; you must ensure that all required WAL segments are copied through other means to complete the backup
      PG_VERSION
      backup_label
      backup_manifest
      base
      global
      pg_commit_ts
      backup_label is there
```

```task
id: p-cp-a-logical-slot-a-plugin-and-the-other-engines
title: "A logical slot, a plugin, and the other engines"
folder: /home/learner/lab/cp-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/cp-t3
  cd /home/learner/lab/cp-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd bb
  rm -f slot.txt decode.txt pgout.txt other.txt o.txt e.txt ctrace initdb.log lab.log t.bin server.txt client.tsv load.tsv dump.sql s.db s.csv b.db
  cat > ctrace.c <<'CEOF'
  /* ctrace.c -- drive the copy and replication subprotocols through libpq and trace them.
     The handshake is not traced: tracing starts once the connection is up,
     so every line below belongs to the copy subprotocol or to replication.
     usage: ctrace "conninfo" <mode> [arguments ...]
     modes: out <sql>                   copy to stdout, read every CopyData
            binout <sql>                the same, in the binary format
            in <sql> <row> [row ...]    copy from stdin, send CopyData, then CopyDone
            fail <sql> <row>            copy from stdin, then CopyFail
            ident                       IDENTIFY_SYSTEM on a replication connection
            logical <slot> <n>          START_REPLICATION on a logical slot, read n messages
            phys <n>                    START_REPLICATION on the physical stream, read n messages
     A row is given without its newline: ctrace appends the one the format needs.
  */
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>
  #include <libpq-fe.h>
  static void show(PGresult *r)
  {
      ExecStatusType s = PQresultStatus(r);
      printf("= %s", PQresStatus(s));
      if (s == PGRES_TUPLES_OK)
          printf(", %d rows, %d columns", PQntuples(r), PQnfields(r));
      if (s == PGRES_COMMAND_OK && PQcmdTuples(r)[0])
          printf(", %s rows affected", PQcmdTuples(r));
      if (s == PGRES_FATAL_ERROR)
          printf(", sqlstate %s", PQresultErrorField(r, PG_DIAG_SQLSTATE));
      printf("\n");
      fflush(stdout);
  }
  static PGconn *open_traced(const char *info)
  {
      PGconn *c = PQconnectdb(info);
      if (PQstatus(c) != CONNECTION_OK) {
          printf("= not connected: %s", PQerrorMessage(c));
          fflush(stdout);
          exit(1);
      }
      PQtrace(c, stdout);
      PQsetTraceFlags(c, PQTRACE_SUPPRESS_TIMESTAMPS | PQTRACE_REGRESS_MODE);
      printf("= connected, protocol %d.%d\n", PQfullProtocolVersion(c) / 10000,
             PQfullProtocolVersion(c) % 10000);
      fflush(stdout);
      return c;
  }
  static int put_row(PGconn *c, const char *row)
  {
      char buf[1024];
      int n = snprintf(buf, sizeof(buf), "%s\n", row);
      return PQputCopyData(c, buf, n);
  }
  static void drain(PGconn *c, int limit, int tag)
  {
      char *buf = NULL;
      int n, got = 0;
      while ((n = PQgetCopyData(c, &buf, 0)) > 0) {
          got++;
          if (tag)
              printf("= CopyData '%c' of %d bytes\n", buf[0], n);
          else if (limit == 0)
              printf("= CopyData of %d bytes\n", n);
          PQfreemem(buf);
          buf = NULL;
          if (limit > 0 && got >= limit)
              break;
      }
      if (n == -1)
          printf("= end of copy data after %d messages\n", got);
      else if (n == -2)
          printf("= copy read failed: %s", PQerrorMessage(c));
      else
          printf("= stopped after %d messages\n", got);
      fflush(stdout);
  }
  int main(int argc, char **argv)
  {
      PGconn *c;
      PGresult *r;
      int i;
      if (argc < 3) {
          printf("usage: ctrace \"conninfo\" <mode> [arguments ...]\n");
          return 2;
      }
      c = open_traced(argv[1]);
      if (strcmp(argv[2], "out") == 0 || strcmp(argv[2], "binout") == 0) {
          r = PQexec(c, argv[3]);
          show(r);
          PQclear(r);
          drain(c, 0, 0);
          r = PQgetResult(c);
          show(r);
          PQclear(r);
      } else if (strcmp(argv[2], "in") == 0) {
          r = PQexec(c, argv[3]);
          show(r);
          PQclear(r);
          for (i = 4; i < argc; i++)
              if (put_row(c, argv[i]) != 1)
                  printf("= put failed: %s", PQerrorMessage(c));
          if (PQputCopyEnd(c, NULL) != 1)
              printf("= end failed: %s", PQerrorMessage(c));
          r = PQgetResult(c);
          show(r);
          PQclear(r);
      } else if (strcmp(argv[2], "fail") == 0) {
          r = PQexec(c, argv[3]);
          show(r);
          PQclear(r);
          put_row(c, argv[4]);
          if (PQputCopyEnd(c, "the loader gave up") != 1)
              printf("= end failed: %s", PQerrorMessage(c));
          r = PQgetResult(c);
          show(r);
          PQclear(r);
      } else if (strcmp(argv[2], "ident") == 0) {
          r = PQexec(c, "IDENTIFY_SYSTEM");
          show(r);
          if (PQntuples(r) == 1)
              printf("= timeline %s, database %s\n", PQgetvalue(r, 0, 1), PQgetvalue(r, 0, 3));
          PQclear(r);
      } else if (strcmp(argv[2], "logical") == 0) {
          char cmd[256];
          snprintf(cmd, sizeof(cmd), "START_REPLICATION SLOT %s LOGICAL 0/0", argv[3]);
          r = PQexec(c, cmd);
          show(r);
          PQclear(r);
          drain(c, atoi(argv[4]), 1);
      } else if (strcmp(argv[2], "phys") == 0) {
          char cmd[256];
          r = PQexec(c, "IDENTIFY_SYSTEM");
          snprintf(cmd, sizeof(cmd), "START_REPLICATION %s TIMELINE %s",
                   PQgetvalue(r, 0, 2), PQgetvalue(r, 0, 1));
          PQclear(r);
          r = PQexec(c, cmd);
          show(r);
          PQclear(r);
          drain(c, atoi(argv[3]), 1);
      } else {
          printf("= no such mode\n");
          PQfinish(c);
          return 2;
      }
      fflush(stdout);
      PQfinish(c);
      printf("= closed\n");
      return 0;
  }
  CEOF
goal: |
  1. Build a cluster of your own in `pgd` on port 6138 with the same nine settings as the first task, and start it. Compile `ctrace.c` and fill `t` with five rows exactly as in the first task. Stop the cluster and remove the directory at the end.
  2. Record in `slot.txt` the line the compile prints, then the row `CREATE_REPLICATION_SLOT ... LOGICAL test_decoding` returns with its log position and snapshot name masked, then the slot as `pg_replication_slots` holds it with its plugin, type, database, temporariness and activity, then the whole trace of a `logical` run reading five messages from that slot after two rows have been inserted.
  3. Record in `decode.txt` the last eight lines `pg_recvlogical` prints for that same slot after one more row, then what a peek at a second slot prints for an insert, an update and a delete with empty transactions skipped and transaction ids left out, then the rows a peek returns, the rows a get returns, and the rows a second get returns.
  4. Record in `pgout.txt` the publications the cluster starts with, then the first four lines of the raw bytes `pgoutput` sends with the begin message skipped, then the publication and its table as the catalogue holds them, then the first three lines a subscription created with `connect = false` prints, then its catalogue row and the count of its relations, then the first two lines `drop subscription` prints, then what the drop prints once the slot name is set to none and how many subscriptions are left. Record in `other.txt` the slots that exist, then the six replication settings with their value, unit and context, then every slot with its plugin, type and activity, then the slots left once they are dropped; then the other server's four binary log settings, the first two events of its first log, how many replication tables and connection status rows it has, its file privilege settings and the first line of the two refusals they produce, and the tables left; then the file based engine's CSV written and read back with the schema the import creates, the first five lines of a dump, the size of a backup and the rows in it, the compile options that mention sessions, and the version.
hints:
  - 'A logical slot names a plugin, and the plugin decides what the stream looks like'
  - 'Reading a slot without confirming a flush leaves it exactly where it was'
  - 'A peek does not consume and a get does'
  - 'A subscription is local catalogue rows and a slot on the publisher, which is why dropping one can fail'
solution: |
  cd /home/learner/lab/cp-t3
  W=/home/learner/lab/cp-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 6138" "unix_socket_directories = '$W'" "listen_addresses = '127.0.0.1'" "log_line_prefix = ''" "autovacuum = off" "log_statement = 'all'" "wal_level = logical" "max_wal_senders = 4" "max_replication_slots = 8" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 6138 -d postgres -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 6138 -d postgres"
  C="host=127.0.0.1 port=6138 dbname=postgres user=learner sslmode=disable"
  R="host=127.0.0.1 port=6138 dbname=postgres user=learner replication=database sslmode=disable"
  P="host=127.0.0.1 port=6138 dbname=postgres user=learner replication=true sslmode=disable"
  gcc -O2 -Wall -o ctrace ctrace.c -I"$(pg_config --includedir)" -lpq && echo "compiled with no warnings" >> slot.txt
  $Q -q -c "create table t (id int primary key, v int, name text)" -c "insert into t select i, i % 10, 'row ' || i from generate_series(1, 5) as i"
  psql -w -X -tA "$R" -c "CREATE_REPLICATION_SLOT s1 LOGICAL test_decoding" 2>&1 | sed -E "s#[0-9A-F]+/[0-9A-F]+#LSN#" | sed -E "s/[0-9A-F]{8}-[0-9A-F]{8}-[0-9]+/SNAPSHOT/" >> slot.txt
  $Q -c "select slot_name, plugin, slot_type, database, temporary, active from pg_replication_slots" >> slot.txt
  $Q -q -c "insert into t values (10, 0, 'ten'), (11, 1, 'eleven')"
  ./ctrace "$R" logical s1 5 >> slot.txt 2>&1
  $Q -q -c "insert into t values (12, 2, 'twelve')"
  EP=$($Q -tAc "select pg_current_wal_lsn()")
  pg_recvlogical -h 127.0.0.1 -p 6138 -d postgres -S s1 --start --endpos "$EP" -f - 2>&1 | tail -8 >> decode.txt
  $Q -q -c "select pg_create_logical_replication_slot('s2', 'test_decoding')" > /dev/null
  $Q -q -c "insert into t values (13, 3, 'thirteen')" -c "update t set v = 4 where id = 13" -c "delete from t where id = 13"
  $Q -c "select data from pg_logical_slot_peek_changes('s2', null, null, 'skip-empty-xacts', '1', 'include-xids', '0')" >> decode.txt
  $Q -tAc "select count(*) as after_a_peek from pg_logical_slot_peek_changes('s2', null, null)" >> decode.txt
  $Q -tAc "select count(*) as a_get_returns from pg_logical_slot_get_changes('s2', null, null)" >> decode.txt
  $Q -tAc "select count(*) as after_the_get from pg_logical_slot_get_changes('s2', null, null)" >> decode.txt
  $Q -tAc "select count(*) as publications_at_the_start from pg_publication" >> pgout.txt
  $Q -q -c "create publication p1 for table t" -c "select pg_create_logical_replication_slot('s3', 'pgoutput')" > /dev/null
  $Q -q -c "insert into t values (14, 4, 'fourteen')"
  EP=$($Q -tAc "select pg_current_wal_lsn()")
  pg_recvlogical -h 127.0.0.1 -p 6138 -d postgres -S s3 --start -o proto_version=4 -o publication_names=p1 --endpos "$EP" -f - 2>&1 | tail -c +23 | od -An -c | head -4 >> pgout.txt
  $Q -c "select pubname, puballtables, pubinsert, pubupdate, pubdelete, pubtruncate from pg_publication" -c "select pubname, schemaname, tablename from pg_publication_tables" >> pgout.txt
  $Q -c "create subscription sub1 connection 'host=127.0.0.1 port=6138 dbname=postgres' publication p1 with (connect = false)" 2>&1 | head -3 >> pgout.txt
  $Q -c "select subname, subenabled, subslotname, subpublications, subbinary, substream from pg_subscription" -c "select count(*) as rels from pg_subscription_rel" >> pgout.txt
  $Q -c "drop subscription sub1" 2>&1 | head -2 >> pgout.txt
  $Q -c "alter subscription sub1 set (slot_name = none)" -c "drop subscription sub1" -c "select count(*) as subscriptions from pg_subscription" >> pgout.txt
  $Q -tAc "select count(*) as slots_now from pg_replication_slots" >> other.txt
  $Q -c "select name, setting, unit, context from pg_settings where name in ('wal_level','wal_sender_timeout','wal_receiver_status_interval','max_wal_senders','max_replication_slots','max_slot_wal_keep_size') order by name" >> other.txt
  $Q -c "select slot_name, plugin, slot_type, active from pg_replication_slots order by slot_name" >> other.txt
  $Q -q -tAc "select pg_drop_replication_slot(slot_name) from pg_replication_slots" > /dev/null
  $Q -tAc "select count(*) as slots_left from pg_replication_slots" >> other.txt
  mysql learner -t -e "select @@log_bin as log_bin, @@binlog_format as binlog_format, @@server_id as server_id, @@binlog_row_image as row_image" >> other.txt
  F=$(mysql learner -N -B -e "show binary logs" | head -1 | cut -f1)
  mysql learner -N -B -e "show binlog events in '$F' limit 2" | cut -f2- >> other.txt
  mysql learner -N -B -e "select count(*) as replication_tables from information_schema.tables where table_schema = 'performance_schema' and table_name like 'replication%'" >> other.txt
  mysql learner -N -B -e "select count(*) as connection_status_rows from performance_schema.replication_connection_status" >> other.txt
  mysql learner -N -B -e "select @@secure_file_priv as secure_file_priv, @@local_infile as local_infile" >> other.txt
  printf '1\tone\n2\ttwo\n' > load.tsv
  mysql learner -N -B -e "create table cpu (id int, name varchar(10)); load data local infile '$W/load.tsv' into table cpu;" 2>&1 | head -1 >> other.txt
  mysql learner -N -B -e "select * from cpu into outfile '/tmp/out.tsv'" 2>&1 | head -1 >> other.txt
  mysql learner -N -B -e "drop table cpu"
  mysql learner -N -B -e "select count(*) as tables_left from information_schema.tables where table_schema = 'learner'" >> other.txt
  rm -f s.db s.csv b.db
  sqlite3 s.db "create table t(id integer primary key, name text); insert into t values (1, 'one'), (2, 'two');"
  printf '%s\n' ".mode csv" ".headers on" ".output s.csv" "select * from t;" ".output stdout" ".shell cat s.csv" | sqlite3 s.db >> other.txt
  printf '%s\n' ".import --csv s.csv u" "select count(*) as imported from u;" ".schema u" | sqlite3 s.db >> other.txt
  sqlite3 s.db ".dump" | head -5 >> other.txt
  printf '%s\n' ".backup b.db" | sqlite3 s.db
  ls -l b.db | awk '{print $5, $9}' >> other.txt
  sqlite3 b.db "select count(*) as rows_in_the_backup from t;" >> other.txt
  sqlite3 s.db "pragma compile_options;" | grep -E "SESSION|RBU" >> other.txt
  sqlite3 --version >> other.txt
  rm -f s.db s.csv b.db
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "a slot and its plugin"
    run: cd /home/learner/lab/cp-t3 && test -s slot.txt && cat slot.txt
    expect: |
      compiled with no warnings
      s1|LSN|SNAPSHOT|test_decoding
       slot_name |    plugin     | slot_type | database | temporary | active 
      -----------+---------------+-----------+----------+-----------+--------
       s1        | test_decoding | logical   | postgres | f         | f
      (1 row)
      
      = connected, protocol 3.0
      F	42	Query	 "START_REPLICATION SLOT s1 LOGICAL 0/0"
      B	7	CopyBothResponse	 \x00 0
      = PGRES_COPY_BOTH
      B	22	CopyData	 'BBBB'
      = CopyData 'k' of 18 bytes
      B	38	CopyData	 'BBBB'
      = CopyData 'w' of 34 bytes
      B	97	CopyData	 'BBBB'
      = CopyData 'w' of 93 bytes
      B	100	CopyData	 'BBBB'
      = CopyData 'w' of 96 bytes
      B	39	CopyData	 'BBBB'
      = CopyData 'w' of 35 bytes
      = stopped after 5 messages
      F	4	Terminate
      = closed
  - name: "what the payloads say"
    run: cd /home/learner/lab/cp-t3 && test -s decode.txt && cat decode.txt
    expect: |
      BEGIN 754
      table public.t: INSERT: id[integer]:10 v[integer]:0 name[text]:'ten'
      table public.t: INSERT: id[integer]:11 v[integer]:1 name[text]:'eleven'
      COMMIT 754
      BEGIN 755
      table public.t: INSERT: id[integer]:12 v[integer]:2 name[text]:'twelve'
      COMMIT 755
                                         data                                    
      ---------------------------------------------------------------------------
       BEGIN
       table public.t: INSERT: id[integer]:13 v[integer]:3 name[text]:'thirteen'
       COMMIT
       BEGIN
       table public.t: UPDATE: id[integer]:13 v[integer]:4 name[text]:'thirteen'
       COMMIT
       BEGIN
       table public.t: DELETE: id[integer]:13
       COMMIT
      (9 rows)
      
      9
      9
      0
  - name: "pgoutput, a publication and a subscription"
    run: cd /home/learner/lab/cp-t3 && test -s pgout.txt && cat pgout.txt
    expect: |
      0
         R  \0  \0   @  \0   p   u   b   l   i   c  \0   t  \0   d  \0
       003 001   i   d  \0  \0  \0  \0 027 377 377 377 377  \0   v  \0
        \0  \0  \0 027 377 377 377 377  \0   n   a   m   e  \0  \0  \0
        \0 031 377 377 377 377  \n   I  \0  \0   @  \0   N  \0 003   t
       pubname | puballtables | pubinsert | pubupdate | pubdelete | pubtruncate 
      ---------+--------------+-----------+-----------+-----------+-------------
       p1      | f            | t         | t         | t         | t
      (1 row)
      
       pubname | schemaname | tablename 
      ---------+------------+-----------
       p1      | public     | t
      (1 row)
      
      WARNING:  subscription was created, but is not connected
      HINT:  To initiate replication, you must manually create the replication slot, enable the subscription, and refresh the subscription.
      CREATE SUBSCRIPTION
       subname | subenabled | subslotname | subpublications | subbinary | substream 
      ---------+------------+-------------+-----------------+-----------+-----------
       sub1    | f          | sub1        | {p1}            | f         | p
      (1 row)
      
       rels 
      ------
          0
      (1 row)
      
      ERROR:  could not drop replication slot "sub1" on publisher: ERROR:  replication slot "sub1" does not exist
      ALTER SUBSCRIPTION
      DROP SUBSCRIPTION
       subscriptions 
      ---------------
                   0
      (1 row)
  - name: "the settings and the other engines"
    run: cd /home/learner/lab/cp-t3 && test -s other.txt && cat other.txt
    expect: |
      3
                   name             | setting | unit |  context   
      ------------------------------+---------+------+------------
       max_replication_slots        | 8       |      | postmaster
       max_slot_wal_keep_size       | -1      | MB   | sighup
       max_wal_senders              | 4       |      | postmaster
       wal_level                    | logical |      | postmaster
       wal_receiver_status_interval | 10      | s    | sighup
       wal_sender_timeout           | 60000   | ms   | user
      (6 rows)
      
       slot_name |    plugin     | slot_type | active 
      -----------+---------------+-----------+--------
       s1        | test_decoding | logical   | f
       s2        | test_decoding | logical   | f
       s3        | pgoutput      | logical   | f
      (3 rows)
      
      0
      +---------+---------------+-----------+-----------+
      | log_bin | binlog_format | server_id | row_image |
      +---------+---------------+-----------+-----------+
      |       1 | ROW           |         1 | FULL      |
      +---------+---------------+-----------+-----------+
      4	Format_desc	1	127	Server ver: 8.4.11-0ubuntu0.26.04.1, Binlog ver: 4
      127	Previous_gtids	1	158	
      12
      0
      /var/lib/mysql-files/	0
      ERROR 3948 (42000) at line 1: Loading local data is disabled; this must be enabled on both the client and server sides
      ERROR 1290 (HY000) at line 1: The MySQL server is running with the --secure-file-priv option so it cannot execute this statement
      0
      id,name
      1,one
      2,two
      2
      CREATE TABLE IF NOT EXISTS "u"(
      "id" TEXT, "name" TEXT);
      PRAGMA foreign_keys=OFF;
      BEGIN TRANSACTION;
      CREATE TABLE t(id integer primary key, name text);
      INSERT INTO t VALUES(1,'one');
      INSERT INTO t VALUES(2,'two');
      12288 b.db
      2
      ENABLE_SESSION
      3.46.1 2024-08-13 09:16:08 c9c2ab54ba1f5f46360f1b4f35d849cd3f080e6fc2b6c60e91b16c63f69aalt1 (64-bit)
```
