---
id: the-extended-query-protocol
title: "The extended query protocol"
objective: "Say what Parse, Bind, Describe, Execute and Sync each do, and how a prepared statement maps onto them."
objectives:
  - "Read one parameterized query as the five messages it is, field by field."
  - "Say what a named statement buys, and what Describe answers before any value is bound."
  - "Name the three places a statement can fail, and what the server sends for each."
  - "Explain the plan cache: five custom plans, then a generic one, and what the counters say."
---

The last lesson followed one connection from its first byte to its last, and every statement in it travelled the same way: one `Query` message carrying a string, and the string was the whole of what the client had to say. That protocol is called the simple query protocol, and it has two limits the previous lesson walked straight into. A value can only reach the server by being written into the text, so a client with a date in a variable has to turn that date into characters and paste it in. And a `Query` string can hold several statements, which run in one implicit transaction, produce several results, and leave `PQexec` returning only the last one.

The extended query protocol is the answer to both. It replaces that one message with five, each doing one job: `Parse` turns text into a statement, `Bind` attaches values to it and produces a portal, `Describe` asks what the result will look like, `Execute` runs the portal, and `Sync` closes the batch. Every parameterized query, every prepared statement, and almost everything a modern driver does is those five messages in some arrangement.

This lesson reads them the same way the last one read the simple protocol: as a trace printed by libpq itself, from a real connection to a real server, reproducing byte for byte.

## The program

The tracer is shorter than the last lesson's, because the handshake is not interesting here. It connects normally with `PQconnectdb`, turns tracing on afterwards, and so prints nothing but the messages of the extended query protocol. The modes are the arrangements of the five messages the lesson needs.

```c
/* xtrace.c -- drive the extended query protocol through libpq and trace it.
   The handshake is not traced: tracing starts once the connection is up,
   so every line below is a message of the extended query protocol.

   usage: xtrace "conninfo" <mode> [arguments ...]
   modes: params <sql> <value>            Parse, Bind, Describe, Execute, Sync
          ptypes <sql> <value> <oid>      the same, naming the parameter type
          prepare <name> <sql> <a> <b>    Parse once, Bind and Execute twice
          describe <name> <sql>           Parse, then Describe the statement
          binary <sql> <value>            results in the binary format
          error <sql> <value>             an error, then one simple query
          chunk <sql> <rows>              results handed up in chunks
          close <name> <sql>              Parse a named statement, then Close it
*/
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <libpq-fe.h>

static void show(PGresult *r)
{
    ExecStatusType s = PQresultStatus(r);
    printf("= %s", PQresStatus(s));
    if (s == PGRES_TUPLES_OK || s == PGRES_TUPLES_CHUNK)
        printf(", %d rows, %d columns", PQntuples(r), PQnfields(r));
    if (s == PGRES_COMMAND_OK && PQcmdTuples(r)[0] != '\0')
        printf(", %s rows affected", PQcmdTuples(r));
    if (s == PGRES_FATAL_ERROR)
        printf(", sqlstate %s", PQresultErrorField(r, PG_DIAG_SQLSTATE));
    printf("\n");
}

static PGconn *open_traced(const char *conninfo)
{
    PGconn *conn = PQconnectdb(conninfo);
    if (PQstatus(conn) != CONNECTION_OK) {
        fprintf(stderr, "connect failed: %s", PQerrorMessage(conn));
        PQfinish(conn);
        exit(1);
    }
    PQtrace(conn, stdout);
    PQsetTraceFlags(conn, PQTRACE_SUPPRESS_TIMESTAMPS | PQTRACE_REGRESS_MODE);
    printf("= connected, protocol %d.%d\n",
           PQfullProtocolVersion(conn) / 10000,
           PQfullProtocolVersion(conn) % 10000);
    return conn;
}

int main(int argc, char **argv)
{
    PGconn *conn;
    PGresult *r;
    const char *mode;
    const char *vals[1];

    if (argc < 4) {
        fprintf(stderr, "usage: xtrace \"conninfo\" <mode> [arguments ...]\n");
        return 2;
    }
    conn = open_traced(argv[1]);
    mode = argv[2];

    if (strcmp(mode, "params") == 0) {
        vals[0] = argv[4];
        r = PQexecParams(conn, argv[3], 1, NULL, vals, NULL, NULL, 0);
        show(r);
        PQclear(r);
    } else if (strcmp(mode, "ptypes") == 0) {
        Oid types[1];
        types[0] = (Oid) atoi(argv[5]);
        vals[0] = argv[4];
        r = PQexecParams(conn, argv[3], 1, types, vals, NULL, NULL, 0);
        show(r);
        PQclear(r);
    } else if (strcmp(mode, "prepare") == 0) {
        int i;
        r = PQprepare(conn, argv[3], argv[4], 1, NULL);
        show(r);
        PQclear(r);
        for (i = 5; i <= 6; i++) {
            vals[0] = argv[i];
            r = PQexecPrepared(conn, argv[3], 1, vals, NULL, NULL, 0);
            show(r);
            PQclear(r);
        }
    } else if (strcmp(mode, "describe") == 0) {
        r = PQprepare(conn, argv[3], argv[4], 0, NULL);
        show(r);
        PQclear(r);
        r = PQdescribePrepared(conn, argv[3]);
        show(r);
        printf("= %d parameters, %d columns\n", PQnparams(r), PQnfields(r));
        PQclear(r);
    } else if (strcmp(mode, "binary") == 0) {
        int i;
        vals[0] = argv[4];
        r = PQexecParams(conn, argv[3], 1, NULL, vals, NULL, NULL, 1);
        show(r);
        for (i = 0; i < PQnfields(r); i++)
            printf("= column %s format %d length %d\n", PQfname(r, i),
                   PQfformat(r, i), PQgetlength(r, 0, i));
        PQclear(r);
    } else if (strcmp(mode, "error") == 0) {
        vals[0] = argv[4];
        r = PQexecParams(conn, argv[3], 1, NULL, vals, NULL, NULL, 0);
        show(r);
        PQclear(r);
        r = PQexec(conn, "select 1 as after_the_error");
        show(r);
        PQclear(r);
    } else if (strcmp(mode, "chunk") == 0) {
        if (PQsendQueryParams(conn, argv[3], 0, NULL, NULL, NULL, NULL, 0) != 1
            || PQsetChunkedRowsMode(conn, atoi(argv[4])) != 1) {
            fprintf(stderr, "chunked mode refused: %s", PQerrorMessage(conn));
            PQfinish(conn);
            return 1;
        }
        while ((r = PQgetResult(conn)) != NULL) {
            show(r);
            PQclear(r);
        }
    } else if (strcmp(mode, "close") == 0) {
        r = PQprepare(conn, argv[3], argv[4], 0, NULL);
        show(r);
        PQclear(r);
        r = PQclosePrepared(conn, argv[3]);
        show(r);
        PQclear(r);
    } else {
        fprintf(stderr, "unknown mode %s\n", mode);
        PQfinish(conn);
        return 2;
    }

    PQfinish(conn);
    printf("= closed\n");
    return 0;
}
```

Save it as `xtrace.c` in `/home/learner/lab`. The two trace flags are the same two the last lesson used: `PQTRACE_SUPPRESS_TIMESTAMPS` drops the clock, and `PQTRACE_REGRESS_MODE` masks object ids as `NNNN`, variable lengths as `NN`, and the error fields for file and line and routine as `"SSSS"`. That is what makes a trace comparable between runs.

## The lab

A cluster of its own, on a port of its own, with `log_statement` on so that the server's view of every message is in the log beside the client's.

```console runnable
$ cd /home/learner/lab && if [ -d xq/pgd ]; then pg_ctl -D xq/pgd -m immediate stop > /dev/null 2>&1; fi; rm -rf xq && mkdir -p xq && cd xq && cp ../xtrace.c . && initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && printf '%s\n' "port = 6131" "unix_socket_directories = '/home/learner/lab/xq'" "listen_addresses = '127.0.0.1'" "log_line_prefix = ''" "autovacuum = off" "log_statement = 'all'" >> pgd/postgresql.conf && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h /home/learner/lab/xq -p 6131 -d postgres -q && break; sleep 1; done; psql -w -X -h /home/learner/lab/xq -p 6131 -d postgres -tAc "select current_setting('port') as the_port, current_setting('log_statement') as log_statement"
6131|all
```

The lab copies `xtrace.c` into its own directory on the way in.

## The table

A thousand rows, a primary key, a column with a hundred distinct values and a text column.

```console runnable
$ psql -w -X -h 127.0.0.1 -p 6131 -d postgres -c "create table t (id int primary key, v int, name text)" -c "insert into t select i, i % 100, 'row ' || i from generate_series(1, 1000) as i" -c "analyze t" -c "select count(*) as rows, (select relpages from pg_class where relname = 't') as pages from t"
CREATE TABLE
INSERT 0 1000
ANALYZE
 rows | pages 
------+-------
 1000 |     6
(1 row)
```

Six pages. `analyze` matters later, when the plan cache has to decide whether one plan fits every parameter.

Compile the tracer. It is a plain libpq program, so the include path comes from `pg_config` and the library is `-lpq`.

```console runnable
$ gcc -O2 -Wall -o xtrace xtrace.c -I"$(pg_config --includedir)" -lpq && echo "compiled with no warnings" && pg_config --version && ./xtrace; echo "[exit $?]"
compiled with no warnings
PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
usage: xtrace "conninfo" <mode> [arguments ...]
[exit 2]
```

Running it with no arguments prints the usage and exits 2, which is the fastest way to see the list of modes.

## One parameterized query, message by message

`PQexecParams` is libpq's parameterized query. It takes the statement with `$1` in it and the value separately, and it is the simplest possible use of the extended protocol.

```console runnable
$ C="host=127.0.0.1 port=6131 dbname=postgres user=learner sslmode=disable" && ./xtrace "$C" params "select id, name from t where id = \$1" 42
= connected, protocol 3.0
F	44	Parse	 "" "select id, name from t where id = $1" 0
F	20	Bind	 "" "" 0 1 2 '42' 1 0
F	6	Describe	 P ""
F	9	Execute	 "" 0
F	4	Sync
B	4	ParseComplete
B	4	BindComplete
B	50	RowDescription	 2 "id" NNNN 1 NNNN 4 -1 0 "name" NNNN 3 NNNN 65535 -1 0
B	22	DataRow	 2 2 '42' 6 'row 42'
B	13	CommandComplete	 "SELECT 1"
B	5	ReadyForQuery	 I
= PGRES_TUPLES_OK, 1 rows, 2 columns
F	4	Terminate
= closed
```

Five messages out, six back, and that is the whole protocol in one reading. Taking the frontend messages in order:

`Parse` carries three things: a statement name, the query text, and the number of parameter type object ids that follow. Here the name is `""`, the empty string, which is the *unnamed statement* -- a slot every connection has exactly one of. The text is the statement with `$1` left in it, which is the point: the value is not in the string. The trailing `0` says the client named no parameter types at all and is leaving the server to work them out from the statement.

`Bind` is the longest line, and every field matters:

- `""` -- the portal name. A portal is a bound statement, ready to run. The empty name is the unnamed portal, and libpq always uses it.
- `""` -- the statement name to bind, matching the `Parse` above.
- `0` -- how many parameter *format* codes follow. Zero means "all parameters are in the text format", which is why no codes follow.
- `1` -- how many parameters follow.
- `2 '42'` -- the one parameter, as a length in bytes and then the bytes. Two characters, `4` and `2`. The integer travelled as text, exactly as it would have in a simple query, but as its own field rather than as part of the statement.
- `1 0` -- how many result format codes follow, and then the code. One code for all columns, and `0` is text.

`Describe` takes a kind and a name. `P` means a portal, `S` means a statement. libpq describes the portal it just bound, and it has to: in the extended protocol `Execute` returns rows and nothing that says what the columns are. Without a `Describe` the client would get `DataRow` messages it could not label.

`Execute` takes a portal name and a maximum number of rows. The `0` means no maximum: run to completion.

`Sync` has no payload at all. It is the end of the batch, and it is what makes the server flush its replies and send a `ReadyForQuery`.

The replies answer in the same order: `ParseComplete` for the `Parse`, `BindComplete` for the `Bind`, `RowDescription` for the `Describe`, one `DataRow` for the row, `CommandComplete` with the tag, and `ReadyForQuery` with `I` for the `Sync`. The `RowDescription` is the same seven-field-per-column message the last lesson read: `65535` on the text column is a two-byte unsigned field holding the catalogue's `typlen` of `-1`.

## The census: five out, six back

```console runnable
$ ./xtrace "$C" params "select id, name from t where id = \$1" 42 2>&1 | grep -E "^(F|B)" | awk '{print $1"|"$3}' | sort | uniq -c
      1 B|BindComplete
      1 B|CommandComplete
      1 B|DataRow
      1 B|ParseComplete
      1 B|ReadyForQuery
      1 B|RowDescription
      1 F|Bind
      1 F|Describe
      1 F|Execute
      1 F|Parse
      1 F|Sync
      1 F|Terminate
```

Twelve messages for one query, against the simple protocol's four. The protocol is more expensive in messages and exactly the same in round trips, because all five frontend messages are written into one buffer and flushed once: the single `Sync` is the single wait.

That is the number to keep. **One `Sync` is one round trip.** Everything a pipelining driver does is an argument about how few of them it can get away with.

## Naming the parameter type

The `0` at the end of `Parse` was the client declining to say what `$1` is. It can say.

```console runnable
$ ./xtrace "$C" ptypes "select id from t where id = \$1" 42 23
= connected, protocol 3.0
F	42	Parse	 "" "select id from t where id = $1" 1 NNNN
F	20	Bind	 "" "" 0 1 2 '42' 1 0
F	6	Describe	 P ""
F	9	Execute	 "" 0
F	4	Sync
B	4	ParseComplete
B	4	BindComplete
B	27	RowDescription	 1 "id" NNNN 1 NNNN 4 -1 0
B	12	DataRow	 1 2 '42'
B	13	CommandComplete	 "SELECT 1"
B	5	ReadyForQuery	 I
= PGRES_TUPLES_OK, 1 rows, 1 columns
F	4	Terminate
= closed
```

`Parse ... 1 NNNN` -- one parameter type object id, masked by regress mode because an object id is not stable between clusters. The id passed in was 23.

```console runnable
$ psql -w -X -h 127.0.0.1 -p 6131 -d postgres -c "select oid, typname, typlen from pg_type where typname in ('int4', 'text') order by oid"
 oid | typname | typlen 
-----+---------+--------
  23 | int4    |      4
  25 | text    |     -1
(2 rows)
```

23 is `int4`. A client that knows its parameter is an integer can say so, and then the server does not have to infer it from context. This matters for a statement where the context is ambiguous: `select $1` on its own cannot be typed at all, and `select $1 + 1` would be typed from the `+`. Most drivers send no types and let the server decide, which is why almost every `Parse` in the wild ends in `0`.

## A named statement: parsed once, bound twice

Give `Parse` a name and the statement outlives the batch. `PQprepare` does exactly that, and `PQexecPrepared` binds and runs it by name.

```console runnable
$ ./xtrace "$C" prepare "st" "select id, name from t where id = \$1" 7 8
= connected, protocol 3.0
F	46	Parse	 "st" "select id, name from t where id = $1" 0
F	4	Sync
B	4	ParseComplete
B	5	ReadyForQuery	 I
= PGRES_COMMAND_OK
F	21	Bind	 "" "st" 0 1 1 '7' 1 0
F	6	Describe	 P ""
F	9	Execute	 "" 0
F	4	Sync
B	4	BindComplete
B	50	RowDescription	 2 "id" NNNN 1 NNNN 4 -1 0 "name" NNNN 3 NNNN 65535 -1 0
B	20	DataRow	 2 1 '7' 5 'row 7'
B	13	CommandComplete	 "SELECT 1"
B	5	ReadyForQuery	 I
= PGRES_TUPLES_OK, 1 rows, 2 columns
F	21	Bind	 "" "st" 0 1 1 '8' 1 0
F	6	Describe	 P ""
F	9	Execute	 "" 0
F	4	Sync
B	4	BindComplete
B	50	RowDescription	 2 "id" NNNN 1 NNNN 4 -1 0 "name" NNNN 3 NNNN 65535 -1 0
B	20	DataRow	 2 1 '8' 5 'row 8'
B	13	CommandComplete	 "SELECT 1"
B	5	ReadyForQuery	 I
= PGRES_TUPLES_OK, 1 rows, 2 columns
F	4	Terminate
= closed
```

Three batches, three `Sync` messages, three `ReadyForQuery` replies. The first batch is `Parse "st" ... ` and `Sync`, answered by `ParseComplete` alone -- the statement exists and nothing has run. The second and third are `Bind`, `Describe`, `Execute`, `Sync`, and the `Bind` lines now read `"" "st"`: the unnamed portal, bound to the named statement.

Note what did *not* happen: no second `Parse`. The text crossed the wire once and the server parsed it once.

```console runnable
$ ./xtrace "$C" prepare "st" "select id, name from t where id = \$1" 7 8 2>&1 | grep -E "^(F|B)" | awk '{print $1"|"$3}' | sort | uniq -c
      2 B|BindComplete
      2 B|CommandComplete
      2 B|DataRow
      1 B|ParseComplete
      3 B|ReadyForQuery
      2 B|RowDescription
      2 F|Bind
      2 F|Describe
      2 F|Execute
      1 F|Parse
      3 F|Sync
      1 F|Terminate
```

One `Parse` and one `ParseComplete`; two of everything else; three `Sync` and three `ReadyForQuery`. Three round trips for two executions, against the two round trips `PQexecParams` twice would have cost -- a named statement is not a saving in round trips, it is a saving in parsing and planning. The saving shows up on the fourth, tenth and thousandth execution, and in a server that is not re-planning the same statement for every request.

Each execution carries its own `Describe` and gets its own `RowDescription`. libpq asks every time, because the result shape of a statement can change under it -- the table could have been altered between two executions.

## Describe before you bind

`Describe` with `S` asks about a statement rather than a portal, and it can be sent before any value has ever been bound. It is how a driver finds out what a statement wants and what it will give back.

```console runnable
$ ./xtrace "$C" describe "ds" "select id, v, name from t where id = \$1 and v = \$2"
= connected, protocol 3.0
F	60	Parse	 "ds" "select id, v, name from t where id = $1 and v = $2" 0
F	4	Sync
B	4	ParseComplete
B	5	ReadyForQuery	 I
= PGRES_COMMAND_OK
F	8	Describe	 S "ds"
F	4	Sync
B	14	ParameterDescription	 2 NNNN NNNN
B	70	RowDescription	 3 "id" NNNN 1 NNNN 4 -1 0 "v" NNNN 2 NNNN 4 -1 0 "name" NNNN 3 NNNN 65535 -1 0
B	5	ReadyForQuery	 I
= PGRES_COMMAND_OK
= 2 parameters, 3 columns
F	4	Terminate
= closed
```

Two replies instead of one. `ParameterDescription 2 NNNN NNNN` is the list of parameter type object ids the server inferred -- two parameters, both integers here. `RowDescription` is the result shape, three columns, with no row having been fetched and no value bound. libpq reports both through `PQnparams` and `PQnfields`.

This is the message behind every driver that can tell you a statement's signature. It is also what a tool uses to validate a query without running it.

A statement with no parameters answers honestly:

```console runnable
$ ./xtrace "$C" describe "dn" "select 1 as always_one"
= connected, protocol 3.0
F	32	Parse	 "dn" "select 1 as always_one" 0
F	4	Sync
B	4	ParseComplete
B	5	ReadyForQuery	 I
= PGRES_COMMAND_OK
F	8	Describe	 S "dn"
F	4	Sync
B	6	ParameterDescription	 0
B	35	RowDescription	 1 "always_one" NNNN 0 NNNN 4 -1 0
B	5	ReadyForQuery	 I
= PGRES_COMMAND_OK
= 0 parameters, 1 columns
F	4	Terminate
= closed
```

`ParameterDescription 0` -- a list of length zero, not an absent message.

## A statement with no columns

`Describe` on a portal has to answer even when there are no columns to describe, and the answer is a message of its own.

```console runnable
$ ./xtrace "$C" params "insert into t values (\$1::int + 10000, 1, 'x')" 1
= connected, protocol 3.0
F	54	Parse	 "" "insert into t values ($1::int + 10000, 1, 'x')" 0
F	19	Bind	 "" "" 0 1 1 '1' 1 0
F	6	Describe	 P ""
F	9	Execute	 "" 0
F	4	Sync
B	4	ParseComplete
B	4	BindComplete
B	4	NoData
B	15	CommandComplete	 "INSERT 0 1"
B	5	ReadyForQuery	 I
= PGRES_COMMAND_OK, 1 rows affected
F	4	Terminate
= closed
```

`NoData`, four bytes, where `RowDescription` would have been. An insert without `returning` produces no columns, so the server says so rather than sending an empty `RowDescription`. The tag still carries the count, and `PQcmdTuples` still reads it.

## The binary format

The result format code in `Bind` was `0` for text. Make it `1`.

```console runnable
$ ./xtrace "$C" binary "select id, name from t where id = \$1" 42
= connected, protocol 3.0
F	44	Parse	 "" "select id, name from t where id = $1" 0
F	20	Bind	 "" "" 0 1 2 '42' 1 1
F	6	Describe	 P ""
F	9	Execute	 "" 0
F	4	Sync
B	4	ParseComplete
B	4	BindComplete
B	50	RowDescription	 2 "id" NNNN 1 NNNN 4 -1 1 "name" NNNN 3 NNNN 65535 -1 1
B	24	DataRow	 2 4 '\x00\x00\x00*' 6 'row 42'
B	13	CommandComplete	 "SELECT 1"
B	5	ReadyForQuery	 I
= PGRES_TUPLES_OK, 1 rows, 2 columns
= column id format 1 length 4
= column name format 1 length 6
F	4	Terminate
= closed
```

Three things changed. The `Bind` line ends `1 1` instead of `1 0`. Every column in `RowDescription` ends in `1` instead of `0`, which is the format code per column -- the server is telling the client how to read each one. And the `DataRow` carries `4 '\x00\x00\x00*'` for the integer: four bytes, big-endian, and the last byte is `0x2a`, which is 42, which libpq's trace prints as the character `*` because that is what that byte is in ASCII.

The text column is unchanged at `6 'row 42'`, because the binary format of `text` is the same bytes as the text format of `text`. Binary is a win for fixed-width types -- an integer is 4 bytes instead of up to 11 characters, a timestamp is 8 bytes instead of 29 -- and it costs the client a decoder for every type it asks for in binary.

That is why libpq's own `PQexecParams` defaults to text, and why a driver that supports binary keeps a table of which types it can decode. A client that asks for binary and meets an unfamiliar type gets bytes it cannot read.

## Three places a statement can fail

The five messages are five separate steps, and the error tells you which one it got to. First, a statement that cannot be parsed:

```console runnable
$ ./xtrace "$C" error "select *, from t where id = \$1" 1 2>&1 | grep -vE "^= (connected|closed)"
F	38	Parse	 "" "select *, from t where id = $1" 0
F	19	Bind	 "" "" 0 1 1 '1' 1 0
F	6	Describe	 P ""
F	9	Execute	 "" 0
F	4	Sync
B	NN	ErrorResponse	 S "ERROR" V "ERROR" C "42601" M "syntax error at or near "from"" P "11" F "SSSS" L "SSSS" R "SSSS" \x00
B	5	ReadyForQuery	 I
= PGRES_FATAL_ERROR, sqlstate 42601
F	32	Query	 "select 1 as after_the_error"
B	40	RowDescription	 1 "after_the_error" NNNN 0 NNNN 4 -1 0
B	11	DataRow	 1 1 '1'
B	13	CommandComplete	 "SELECT 1"
B	5	ReadyForQuery	 I
= PGRES_TUPLES_OK, 1 rows, 1 columns
F	4	Terminate
```

All five messages went out -- the client wrote them before the server had a chance to object. The reply is one `ErrorResponse` with sqlstate `42601` and nothing else: no `ParseComplete`, no `BindComplete`. Then `ReadyForQuery`.

That is the rule the extended protocol is built on. **After an error the server discards every message until the next `Sync`.** The `Bind`, the `Describe` and the `Execute` were all received and all skipped, which is the whole reason `Sync` exists as a separate message: it is the resynchronization point.

Second, a value the server cannot turn into the parameter's type:

```console runnable
$ ./xtrace "$C" error "select \$1::int as n" x 2>&1 | grep -vE "^= (connected|closed)"
F	27	Parse	 "" "select $1::int as n" 0
F	19	Bind	 "" "" 0 1 1 'x' 1 0
F	6	Describe	 P ""
F	9	Execute	 "" 0
F	4	Sync
B	4	ParseComplete
B	NN	ErrorResponse	 S "ERROR" V "ERROR" C "22P02" M "invalid input syntax for type integer: "x"" W "unnamed portal parameter $1 = '...'" F "SSSS" L "SSSS" R "SSSS" \x00
B	5	ReadyForQuery	 I
= PGRES_FATAL_ERROR, sqlstate 22P02
F	32	Query	 "select 1 as after_the_error"
B	40	RowDescription	 1 "after_the_error" NNNN 0 NNNN 4 -1 0
B	11	DataRow	 1 1 '1'
B	13	CommandComplete	 "SELECT 1"
B	5	ReadyForQuery	 I
= PGRES_TUPLES_OK, 1 rows, 1 columns
F	4	Terminate
```

`ParseComplete` arrived and then the error. The statement parsed; the string `x` is not an integer, and conversion happens at `Bind`. Sqlstate `22P02`. There is an extra field on this one, `W`, which is the context line, and it names which parameter went wrong.

Third, an error that only the data can cause:

```console runnable
$ ./xtrace "$C" error "select name::int from t where id = \$1" 42 2>&1 | grep -vE "^= (connected|closed)"
F	45	Parse	 "" "select name::int from t where id = $1" 0
F	20	Bind	 "" "" 0 1 2 '42' 1 0
F	6	Describe	 P ""
F	9	Execute	 "" 0
F	4	Sync
B	4	ParseComplete
B	4	BindComplete
B	29	RowDescription	 1 "name" NNNN 0 NNNN 4 -1 0
B	NN	ErrorResponse	 S "ERROR" V "ERROR" C "22P02" M "invalid input syntax for type integer: "row 42"" F "SSSS" L "SSSS" R "SSSS" \x00
B	5	ReadyForQuery	 I
= PGRES_FATAL_ERROR, sqlstate 22P02
F	32	Query	 "select 1 as after_the_error"
B	40	RowDescription	 1 "after_the_error" NNNN 0 NNNN 4 -1 0
B	11	DataRow	 1 1 '1'
B	13	CommandComplete	 "SELECT 1"
B	5	ReadyForQuery	 I
= PGRES_TUPLES_OK, 1 rows, 1 columns
F	4	Terminate
```

`ParseComplete`, `BindComplete`, `RowDescription`, and then the error. The statement parsed, the parameter converted, the result shape was settled, and the failure happened while rows were being produced: `row 42` is not an integer. Same sqlstate as the bind failure, `22P02`, and a different place on the wire.

In all three the recovery is identical -- the simple `Query` that follows works, because the `Sync` already resynchronized the connection.

## The parameter in the error, and the setting that hides it

Look again at the context line in the bind failure: `unnamed portal parameter $1 = '...'`. The value is not there. That is deliberate.

```console runnable
$ psql -w -X -h 127.0.0.1 -p 6131 -d postgres -c "select name, setting, unit, context from pg_settings where name like 'log_parameter%' order by name"
               name                | setting | unit |  context  
-----------------------------------+---------+------+-----------
 log_parameter_max_length          | -1      | B    | superuser
 log_parameter_max_length_on_error | 0       | B    | user
(2 rows)
```

`log_parameter_max_length_on_error` is zero by default, and zero means do not include parameter values in error messages at all. The `'...'` is the server saying there was a value and declining to repeat it, because a parameter is exactly where a password, a token or a customer's details would be. Raise it and the value appears:

```console runnable
$ ./xtrace "$C options='-c log_parameter_max_length_on_error=64'" error "select \$1::int as n" x 2>&1 | grep ErrorResponse
B	NN	ErrorResponse	 S "ERROR" V "ERROR" C "22P02" M "invalid input syntax for type integer: "x"" W "unnamed portal parameter $1 = 'x'" F "SSSS" L "SSSS" R "SSSS" \x00
```

`$1 = 'x'` now. The sibling setting, `log_parameter_max_length`, governs the same thing for ordinary statement logging and defaults to `-1`, which means log in full -- but only when a statement is being logged with its parameters in the first place, which the section below gets to. The contexts differ too: the error-time one is `user`, so a session can raise it for itself, and the other is `superuser`.

The default is the safe one. A cluster that turns it on is choosing debuggability over keeping values out of its logs.

## Closing a statement

A named statement occupies a slot on the server until something removes it. The protocol has a message for that.

```console runnable
$ ./xtrace "$C" close "cl" "select 1 as one"
= connected, protocol 3.0
F	25	Parse	 "cl" "select 1 as one" 0
F	4	Sync
B	4	ParseComplete
B	5	ReadyForQuery	 I
= PGRES_COMMAND_OK
F	8	Close	 S "cl"
F	4	Sync
B	4	CloseComplete
B	5	ReadyForQuery	 I
= PGRES_COMMAND_OK
F	4	Terminate
= closed
```

`Close` takes the same kind byte as `Describe`: `S` for a statement, `P` for a portal. The reply is `CloseComplete`. libpq exposes it as `PQclosePrepared`, added in version 17; before that the only way to drop a protocol-level statement was to send `DEALLOCATE` as SQL.

Closing something that does not exist is not an error -- the protocol defines `Close` as succeeding either way, so a driver cleaning up does not have to track what it has already dropped.

## Chunks, and the row limit libpq never sends

`Execute` carries a maximum row count, and the protocol has a reply for a portal that stops early. Ask libpq for results in chunks and watch what it actually sends.

```console runnable
$ ./xtrace "$C" chunk "select id from t where id <= 5" 2
= connected, protocol 3.0
F	38	Parse	 "" "select id from t where id <= 5" 0
F	14	Bind	 "" "" 0 0 1 0
F	6	Describe	 P ""
F	9	Execute	 "" 0
F	4	Sync
B	4	ParseComplete
B	4	BindComplete
B	27	RowDescription	 1 "id" NNNN 1 NNNN 4 -1 0
B	11	DataRow	 1 1 '1'
B	11	DataRow	 1 1 '2'
= PGRES_TUPLES_CHUNK, 2 rows, 1 columns
B	11	DataRow	 1 1 '3'
B	11	DataRow	 1 1 '4'
= PGRES_TUPLES_CHUNK, 2 rows, 1 columns
B	11	DataRow	 1 1 '5'
B	13	CommandComplete	 "SELECT 5"
= PGRES_TUPLES_CHUNK, 1 rows, 1 columns
= PGRES_TUPLES_OK, 0 rows, 1 columns
B	5	ReadyForQuery	 I
F	4	Terminate
= closed
```

Three chunks of 2, 2 and 1, then a final empty result -- and on the wire, `Execute "" 0`. The row limit is still zero. libpq asked the server for everything, read the `DataRow` messages as they arrived, and handed them up in chunks of two. The chunking is entirely on the client side.

So the message the protocol defines for a row-limited `Execute` -- `PortalSuspended`, which the server sends when a portal has more rows than the limit asked for -- does not appear anywhere in this lesson, because libpq never sends a limit. It is reachable only from a driver that writes the protocol itself. Saying so is more useful than pretending otherwise: what the trace shows is libpq's view, not the protocol's full surface.

The SQL-level way to stop a result early is a cursor, and it is a different mechanism entirely:

```console runnable
$ psql -w -X -h 127.0.0.1 -p 6131 -d postgres -c "declare c cursor for select id from t order by id; fetch 2 from c; fetch 2 from c; select name, is_holdable, is_scrollable from pg_cursors; close c;"
DECLARE CURSOR
 id 
----
  1
  2
(2 rows)

 id 
----
  3
  4
(2 rows)

 name | is_holdable | is_scrollable 
------+-------------+---------------
 c    | f           | t
(1 row)

CLOSE CURSOR
```

`DECLARE` creates a named portal on the server, `FETCH` takes rows from it, `pg_cursors` lists it, and none of that needs a row limit on `Execute`. The cursor is not holdable -- it dies at the end of the transaction -- and it is scrollable, because a simple query over an ordered scan can go backwards.

## psql drives the protocol

The extended protocol is not only for C programs. psql has had backslash commands for it since version 16, and they are the quickest way to try something.

```console runnable
$ printf '%s\n' 'select $1::int + 1 as answer \bind 41' '\g' | psql -w -X -h 127.0.0.1 -p 6131 -d postgres
 answer 
--------
     42
(1 row)
```

`\bind` takes the values and arranges for the next `\g` to send `Parse`, `Bind`, `Describe`, `Execute`, `Sync` -- the unnamed-statement form, exactly the `params` trace above. These commands do not work through `-c`, because `-c` takes either one SQL string or one backslash command; from a file or standard input they do.

`\parse` names the statement instead, and `\bind_named` binds it:

```console runnable
$ printf '%s\n' 'select $1::int * 2 as doubled \parse ps' '\bind_named ps 21' '\g' 'select name, statement, parameter_types, result_types, from_sql from pg_prepared_statements;' | psql -w -X -h 127.0.0.1 -p 6131 -d postgres

 doubled 
---------
      42
(1 row)

 name |           statement            | parameter_types | result_types | from_sql 
------+--------------------------------+-----------------+--------------+----------
 ps   | select $1::int * 2 as doubled  | {integer}       | {integer}    | f
(1 row)
```

And there it is in a catalogue view. `pg_prepared_statements` lists the prepared statements of the current session, and `from_sql` is `f`: this one was created by a `Parse` message, not by a SQL `PREPARE`. `statement` is the text that was parsed. `parameter_types` and `result_types` are the two halves of what `Describe` would have answered.

## One namespace

A statement made by `Parse` and a statement made by `PREPARE` go in the same place, which the next reading proves in the bluntest way available:

```console runnable
$ printf '%s\n' 'select $1::int * 2 as doubled \parse ps' 'select count(*) as prepared from pg_prepared_statements;' 'deallocate ps;' 'select count(*) as prepared from pg_prepared_statements;' | psql -w -X -h 127.0.0.1 -p 6131 -d postgres

 prepared 
----------
        1
(1 row)

DEALLOCATE
 prepared 
----------
        0
(1 row)
```

`DEALLOCATE`, which is SQL, removed a statement that was created by a protocol message. There is one per-session namespace and two doors into it.

The matching protocol door is `Close`, which psql spells `\close_prepared`:

```console runnable
$ printf '%s\n' 'select 1 \parse zz' 'select count(*) as prepared from pg_prepared_statements;' '\close_prepared zz' 'select count(*) as prepared from pg_prepared_statements;' '\close zz' | psql -w -X -h 127.0.0.1 -p 6131 -d postgres 2>&1

 prepared 
----------
        1
(1 row)


 prepared 
----------
        0
(1 row)

invalid command \close
```

The last line is worth having. `\close` is not a psql command -- it was renamed before release, so a half-remembered name gets `invalid command \close` rather than something subtler.

## PREPARE, from the SQL side

```console runnable
$ psql -w -X -h 127.0.0.1 -p 6131 -d postgres -c "prepare pq (int) as select id, name from t where id = \$1" -c "execute pq(42)" -c "select name, statement, parameter_types, result_types, from_sql from pg_prepared_statements"
PREPARE
 id |  name  
----+--------
 42 | row 42
(1 row)

 name |                        statement                         | parameter_types |  result_types  | from_sql 
------+----------------------------------------------------------+-----------------+----------------+----------
 pq   | prepare pq (int) as select id, name from t where id = $1 | {integer}       | {integer,text} | t
(1 row)
```

Same view, different `from_sql`. Two things differ from the `\parse` row. `from_sql` is `t`. And `statement` holds the whole `PREPARE` command, not the inner select, because that is the text the server was given.

A statement created this way can be driven over the wire by name, which is the other half of one namespace:

```console runnable
$ printf '%s\n' 'prepare pn (int) as select id, name from t where id = $1;' '\bind_named pn 42' '\g' 'select name, from_sql from pg_prepared_statements;' | psql -w -X -h 127.0.0.1 -p 6131 -d postgres
PREPARE
 id |  name  
----+--------
 42 | row 42
(1 row)

 name | from_sql 
------+----------
 pn   | t
(1 row)
```

`\bind_named` sent a `Bind` naming `pn`, and it worked. A `PREPARE` is a protocol-level prepared statement that happens to have been created with SQL.

## A statement lives in one session

```console runnable
$ psql -w -X -h 127.0.0.1 -p 6131 -d postgres -c "prepare ps1 as select 1" -c "select count(*) as prepared from pg_prepared_statements"; psql -w -X -h 127.0.0.1 -p 6131 -d postgres -tAc "select count(*) as prepared_in_a_new_session from pg_prepared_statements"
PREPARE
 prepared 
----------
        1
(1 row)

0
```

One in the session that made it, zero in a new one. Prepared statements are per-connection state, and that is the single most important operational fact about them: a connection pooler that hands a connection to a different client is handing over its prepared statements, and a driver that assumes its statement is still there after the pooler reset it gets `prepared statement "..." does not exist`.

## Five custom plans, then a generic one

A prepared statement is parsed once. Whether it is also *planned* once is a separate question, and the server decides it by watching.

```console runnable
$ printf '%s\n' 'prepare pc (int) as select count(*) from t where v = $1;' '\o /dev/null' 'execute pc(1); execute pc(1); execute pc(1); execute pc(1); execute pc(1);' '\o' 'select name, generic_plans, custom_plans from pg_prepared_statements;' '\o /dev/null' 'execute pc(1);' '\o' 'select name, generic_plans, custom_plans from pg_prepared_statements;' '\o /dev/null' 'execute pc(1);' '\o' 'select name, generic_plans, custom_plans from pg_prepared_statements;' | psql -w -X -h 127.0.0.1 -p 6131 -d postgres
PREPARE
 name | generic_plans | custom_plans 
------+---------------+--------------
 pc   |             0 |            5
(1 row)

 name | generic_plans | custom_plans 
------+---------------+--------------
 pc   |             1 |            5
(1 row)

 name | generic_plans | custom_plans 
------+---------------+--------------
 pc   |             2 |            5
(1 row)
```

Five executions, five custom plans, no generic plan. Then the sixth: one generic plan. Then the seventh: two.

The rule is this. The first five executions of a prepared statement get a *custom plan* -- planned with the actual parameter values, as if they were constants. The server records what those plans cost. On the sixth execution it builds a *generic plan*, one that treats the parameters as unknowns, and compares its cost against the average of the five custom ones. If the generic plan is no worse, it is kept and reused for every execution after that, and the planner stops running.

That is the trade. Planning is not free, and for a statement run thousands of times with similar parameters the generic plan is a large saving. For a statement whose best plan depends on the value -- a condition on a column where one value matches ten rows and another matches a million -- a generic plan is a performance cliff.

```console runnable
$ psql -w -X -h 127.0.0.1 -p 6131 -d postgres -c "show plan_cache_mode" -c "select context, vartype, enumvals from pg_settings where name = 'plan_cache_mode'"
 plan_cache_mode 
-----------------
 auto
(1 row)

 context | vartype |                  enumvals                   
---------+---------+---------------------------------------------
 user    | enum    | {auto,force_generic_plan,force_custom_plan}
(1 row)
```

`plan_cache_mode` is the override, it is `user` context so a session can set it, and it has three values. `auto` is the behaviour above. The other two take the decision away from the server.

## What the plan looks like either way

```console runnable
$ psql -w -X -h 127.0.0.1 -p 6131 -d postgres -c "prepare gp (int) as select id, name from t where id = \$1; set plan_cache_mode = 'force_generic_plan'; explain (costs off) execute gp(5); set plan_cache_mode = 'force_custom_plan'; explain (costs off) execute gp(5); select generic_plans, custom_plans from pg_prepared_statements where name = 'gp';"
PREPARE
SET
          QUERY PLAN          
------------------------------
 Index Scan using t_pkey on t
   Index Cond: (id = $1)
(2 rows)

SET
          QUERY PLAN          
------------------------------
 Index Scan using t_pkey on t
   Index Cond: (id = 5)
(2 rows)

 generic_plans | custom_plans 
---------------+--------------
             1 |            1
(1 row)
```

The difference is visible in one line. The generic plan reads `Index Cond: (id = $1)` -- the parameter is still a parameter inside the plan. The custom plan reads `Index Cond: (id = 5)`, with the value planned in as a constant. The counters afterwards show one of each, because `explain execute` counts as an execution for this purpose.

Here both plans are the same shape, and that is the common case:

```console runnable
$ psql -w -X -h 127.0.0.1 -p 6131 -d postgres -c "prepare sc (int) as select count(*) from t where v = \$1; set plan_cache_mode = 'force_generic_plan'; explain execute sc(1); set plan_cache_mode = 'force_custom_plan'; explain execute sc(1);"
PREPARE
SET
                       QUERY PLAN                        
---------------------------------------------------------
 Aggregate  (cost=18.52..18.54 rows=1 width=8)
   ->  Seq Scan on t  (cost=0.00..18.50 rows=10 width=0)
         Filter: (v = $1)
(3 rows)

SET
                       QUERY PLAN                        
---------------------------------------------------------
 Aggregate  (cost=18.52..18.54 rows=1 width=8)
   ->  Seq Scan on t  (cost=0.00..18.50 rows=10 width=0)
         Filter: (v = 1)
(3 rows)
```

Same node, same cost, same row estimate, and the only difference is `Filter: (v = $1)` against `Filter: (v = 1)`. On a column with a hundred evenly-spread values the estimate does not depend on which value, so the generic plan loses nothing -- which is exactly why `auto` keeps it.

## Throwing them away

```console runnable
$ psql -w -X -h 127.0.0.1 -p 6131 -d postgres -c "prepare a1 as select 1; prepare a2 as select 2; select count(*) as prepared from pg_prepared_statements; deallocate all; select count(*) as prepared from pg_prepared_statements; prepare a3 as select 3; discard plans; select count(*) as prepared from pg_prepared_statements;" -c "discard all" -c "select count(*) as prepared from pg_prepared_statements"
PREPARE
PREPARE
 prepared 
----------
        2
(1 row)

DEALLOCATE ALL
 prepared 
----------
        0
(1 row)

PREPARE
DISCARD PLANS
 prepared 
----------
        1
(1 row)

DISCARD ALL
 prepared 
----------
        0
(1 row)
```

`DEALLOCATE ALL` empties the namespace. `DISCARD PLANS` does something different and the count proves it: the statement is still there. It throws away the cached *plans* and keeps the statements, so the next execution plans afresh. `DISCARD ALL` is the big hammer -- prepared statements, plans, temporary tables, sequence state, session settings -- and it is what a connection pooler runs between clients. It cannot run inside a transaction block, which is why it needs a statement of its own.

## Four refusals

```console runnable
$ for S in "execute nosuch(1)" "prepare dup as select 1; prepare dup as select 2" "prepare py (int) as select \$1; execute py('x')" "deallocate nosuch"; do psql -w -X -h 127.0.0.1 -p 6131 -d postgres -c "$S" 2>&1 | grep -E "^ERROR" | head -1; done
ERROR:  prepared statement "nosuch" does not exist
ERROR:  prepared statement "dup" already exists
ERROR:  invalid input syntax for type integer: "x"
ERROR:  prepared statement "nosuch" does not exist
```

Four readings in four lines. A statement that does not exist and a statement that already exists are the two halves of a namespace with no overwriting -- `PREPARE` will not replace a name, which is why `\parse` with a name you have used fails the same way and why drivers generate names like `_pg3_0`. The third is a value that will not convert, arriving at execution time with the data type's own error, not a prepared-statement error. The fourth is `DEALLOCATE` on a name that is not there -- the SQL door, unlike the protocol's `Close`, does complain.

## What the server logged

```console runnable
$ grep -E "^LOG:  execute" lab.log | grep -E "where id = " | tail -6
LOG:  execute st: select id, name from t where id = $1
LOG:  execute st: select id, name from t where id = $1
LOG:  execute st: select id, name from t where id = $1
LOG:  execute <unnamed>: select id, name from t where id = $1
LOG:  execute <unnamed>: select name::int from t where id = $1
LOG:  execute pn: prepare pn (int) as select id, name from t where id = $1;
```

This is the server's side of everything above, and the shape of these lines is how you tell the two protocols apart in a log. A simple query logs as `statement: <the text>`. An extended-protocol execution logs as `execute <name>: <the text>`, and the name is `<unnamed>` when the statement had none.

The text still has `$1` in it. The server is logging the statement as parsed, not as executed, so the log does not tell you which row was fetched.

The last line is the one to look twice at: `execute pn: prepare pn (int) as select ...`. That statement was created with SQL `PREPARE` and executed over the wire, so the name is the one from the protocol and the text is the one the `PREPARE` carried -- the whole `PREPARE` command, including the word `prepare`.

## The parameters line

The values are available, under a different setting.

```console runnable
$ ./xtrace "$C options='-c log_min_duration_statement=0'" params "select id, name from t where id = \$1" 42 > /dev/null 2>&1; grep -E "^(LOG:  execute|DETAIL:  Parameters)" lab.log | tail -2
LOG:  execute <unnamed>: select id, name from t where id = $1
DETAIL:  Parameters: $1 = '42'
```

`DETAIL:  Parameters: $1 = '42'`, on a line of its own after the statement. That line comes from `log_min_duration_statement`, not from `log_statement`: parameters are logged with duration-logged statements, which is why every `execute` line earlier in the log had no `DETAIL` under it. `log_parameter_max_length` trims the values, and setting it to zero turns them off while leaving the statements logged.

A log with that line in it is a log with your parameter values in it. That is the whole of the cost, and it is the reason the setting is not on by default.

## A driver that does it for you

Nothing above required a C program. Drivers do all of it, and the interesting part is when they decide to.

```console runnable
$ python3 -c "import psycopg; c = psycopg.connect('host=127.0.0.1 port=6131 dbname=postgres user=learner'); print('prepare_threshold', c.prepare_threshold); print('prepared_max', c.prepared_max); cur = c.cursor(); [cur.execute('select id, name from t where id = %s', (i + 1,)) for i in range(6)]; cur.execute('select name, statement, from_sql from pg_prepared_statements'); print(cur.fetchall()); c.close()"
prepare_threshold 5
prepared_max 100
[('_pg3_0', 'select id, name from t where id = $1', False)]
```

psycopg sent six executions of one statement. `prepare_threshold` is 5, so the first five went as unnamed statements and the sixth made a named one, `_pg3_0`, with `from_sql` false. The driver counted, exactly as the server counts for the plan cache, and for the same reason: a statement seen once is probably not worth a name, and a statement seen six times probably is.

`prepared_max` is 100: the driver keeps at most a hundred named statements per connection and closes the least recently used one beyond that, because every name it leaves behind is memory in a backend it does not own.

You can take the decision yourself:

```console runnable
$ python3 -c "import psycopg; c = psycopg.connect('host=127.0.0.1 port=6131 dbname=postgres user=learner'); cur = c.cursor(); cur.execute('select id from t where id = %s', (1,), prepare=True); print(cur.fetchall()); cur.execute('select name, from_sql from pg_prepared_statements'); print(cur.fetchall()); c.close()"
[(1,)]
[('_pg3_0', False)]
```

`prepare=True` named it on the first execution. The mirror image, `prepare=False`, keeps a statement unnamed forever, which is what you want for a query that will run once with an unusual parameter and would poison a cached plan.

Setting `prepare_threshold` to `None` turns the whole mechanism off, which is what you do behind a connection pooler in transaction mode: the driver's named statements would not survive being handed to the next client.

## MySQL: the same idea, a different protocol

MySQL has `PREPARE`, `EXECUTE` and `DEALLOCATE PREPARE` as SQL, and they look familiar.

```console runnable
$ mysql learner -N -B -e "prepare s from 'select ? + 1 as n'; set @a = 41; execute s using @a; deallocate prepare s;"
42
```

Two differences from this server, and both are visible. The placeholder is `?` and nothing else -- there is no `$1`, no numbering, no names, so the values go in positional order and `USING` takes the variables. And the values must be user variables: `EXECUTE s USING 41` is not legal, which is why `set @a = 41` comes first.

Underneath, MySQL's prepared statements are a different protocol rather than extra messages in the same one. The client protocol has commands of its own -- `COM_STMT_PREPARE`, `COM_STMT_EXECUTE`, `COM_STMT_CLOSE` -- and the server counts them:

```console runnable
$ mysql learner -t -e "show session status where variable_name in ('Com_stmt_prepare', 'Com_stmt_execute', 'Com_stmt_close', 'Prepared_stmt_count'); prepare s from 'select ? + 1 as n'; set @a = 41; execute s using @a; show session status where variable_name in ('Com_stmt_prepare', 'Com_stmt_execute', 'Com_stmt_close', 'Prepared_stmt_count'); deallocate prepare s; show session status where variable_name in ('Com_stmt_prepare', 'Com_stmt_execute', 'Com_stmt_close', 'Prepared_stmt_count');"
+---------------------+-------+
| Variable_name       | Value |
+---------------------+-------+
| Com_stmt_close      | 0     |
| Com_stmt_execute    | 0     |
| Com_stmt_prepare    | 0     |
| Prepared_stmt_count | 0     |
+---------------------+-------+
+------+
| n    |
+------+
|   42 |
+------+
+---------------------+-------+
| Variable_name       | Value |
+---------------------+-------+
| Com_stmt_close      | 0     |
| Com_stmt_execute    | 1     |
| Com_stmt_prepare    | 1     |
| Prepared_stmt_count | 1     |
+---------------------+-------+
+---------------------+-------+
| Variable_name       | Value |
+---------------------+-------+
| Com_stmt_close      | 1     |
| Com_stmt_execute    | 1     |
| Com_stmt_prepare    | 1     |
| Prepared_stmt_count | 0     |
+---------------------+-------+
```

The counters move for SQL `PREPARE` too. `Com_stmt_prepare` goes to one when the statement is prepared, `Com_stmt_execute` to one when it runs, and `Com_stmt_close` to one on `DEALLOCATE`. `Prepared_stmt_count` is the gauge rather than the counter: it goes up to one and back to zero.

So the SQL statements are implemented on top of the same machinery the binary protocol uses. The text form is a door into it, exactly as `PREPARE` is a door into this server's protocol-level namespace.

```console runnable
$ mysql learner -N -B -e "select @@max_prepared_stmt_count as max_prepared_stmt_count"; mysql learner -t -e "show session status like 'Com_stmt_%'"
16382
+-------------------------+-------+
| Variable_name           | Value |
+-------------------------+-------+
| Com_stmt_execute        | 0     |
| Com_stmt_close          | 0     |
| Com_stmt_fetch          | 0     |
| Com_stmt_prepare        | 0     |
| Com_stmt_reset          | 0     |
| Com_stmt_send_long_data | 0     |
| Com_stmt_reprepare      | 0     |
+-------------------------+-------+
```

`max_prepared_stmt_count` is 16382, and it is a limit this server has no equivalent of: there is no cap on how many prepared statements a Postgres session may hold, only the memory they take. Seven `Com_stmt_%` counters in all -- the four already seen plus `fetch`, `reset`, `send_long_data` and `reprepare`, which are the parts of that protocol with no counterpart here at all. `COM_STMT_SEND_LONG_DATA` streams one huge parameter across several packets, which exists because that protocol has a maximum packet size.

```console runnable
$ for S in "prepare s from 'select ? + 1'; execute s" "execute nosuch" "deallocate prepare nosuch" "prepare s from 'select :name'"; do mysql learner -N -B -e "$S" 2>&1 | head -1; done
ERROR 1210 (HY000) at line 1: Incorrect arguments to EXECUTE
ERROR 1243 (HY000) at line 1: Unknown prepared statement handler (nosuch) given to EXECUTE
ERROR 1243 (HY000) at line 1: Unknown prepared statement handler (nosuch) given to DEALLOCATE PREPARE
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near ':name' at line 1
```

Four refusals. Missing `USING` is `Incorrect arguments to EXECUTE` rather than a parameter-count error. An unknown name is error 1243 for both `EXECUTE` and `DEALLOCATE PREPARE`, with the word *handler* in it -- that engine calls the name a handler. And a named placeholder is a plain syntax error: `:name` is not a thing this protocol can express.

One thing it can do that the other cannot:

```console runnable
$ mysql learner -N -B -e "set @s = 'select ? as n'; prepare d from @s; set @v = 7; execute d using @v; deallocate prepare d;"
7
```

The statement text came out of a variable. `PREPARE ... FROM @s` takes a string expression, so a MySQL stored procedure can build a statement at run time and prepare it -- the standard way to do dynamic SQL in that engine, and a thing this server does with `EXECUTE` inside `plpgsql` instead.

## SQLite: everything is prepared

There is no protocol here and no handshake, but prepared statements are not a missing feature -- they are the only feature. The C API has exactly one way to run a statement: `sqlite3_prepare_v2` turns text into a statement object, `sqlite3_bind_*` attaches values, `sqlite3_step` runs it. Every query in every SQLite program goes through those three, including the ones in the shell.

```console runnable
$ rm -f xq.db && sqlite3 xq.db "create table t(id integer primary key, v int); insert into t values (1, 10), (2, 20);" && printf '%s\n' ".parameter set \$id 2" "select v from t where id = \$id;" ".parameter list" | sqlite3 xq.db
20
$id 2
```

`.parameter set` is the shell's binding. The value is attached to the name, and the next statement that mentions `$id` gets it.

```console runnable
$ printf '%s\n' ".parameter set ?1 1" ".parameter set :a 2" ".parameter set @b 3" ".parameter set \$c 4" ".parameter list" "select ?1, :a, @b, \$c;" | sqlite3 xq.db
$c 4
:a 2
?1 1
@b 3
1|2|3|4
```

Four placeholder spellings, all working in one statement: `?1` is positional, and `:a`, `@b` and `$c` are three syntaxes for named parameters. The engine accepts all of them because three different host languages wanted three different conventions. That is a wider surface than either server engine: Postgres has `$1` and nothing else, MySQL has `?` and nothing else.

```console runnable
$ printf '%s\n' ".parameter set \$id 2" "select v as before_clear from t where id = \$id;" ".parameter clear" "select v as after_clear from t where id = \$id;" "select count(*) as rows_after_clear from t where id = \$id;" | sqlite3 -header xq.db
before_clear
20
rows_after_clear
0
```

And an unbound parameter is not an error. Clear the binding and the same statement runs, matches nothing, and returns zero rows -- because an unbound parameter is `NULL`, and `id = NULL` is never true. A missing parameter in the other two engines is a refusal; here it is a silent `NULL`, which is the sharpest edge in this lesson.

```console runnable
$ sqlite3 xq.db "explain select v from t where id = 2;" | head -9; sqlite3 xq.db "explain query plan select v from t where id = 2;"
addr  opcode         p1    p2    p3    p4             p5  comment      
----  -------------  ----  ----  ----  -------------  --  -------------
0     Init           0     7     0                    0   
1     OpenRead       0     2     0     2              0   
2     Integer        2     1     0                    0   
3     SeekRowid      0     6     1                    0   
4     Column         0     1     2                    0   
5     ResultRow      2     1     0                    0   
6     Halt           0     0     0                    0   
QUERY PLAN
`--SEARCH t USING INTEGER PRIMARY KEY (rowid=?)
```

This is what a prepared statement *is* in this engine: a bytecode program. `explain` prints it -- seven instructions to open the table, seek to a rowid, read a column and return it. `explain query plan` prints the summary a human wants, and the `rowid=?` in it is the parameter. Preparing a statement in SQLite means compiling that program; binding means filling in its constants; stepping means running it.

```console runnable
$ printf '%s\n' "select sql, busy, run from sqlite_stmt;" | sqlite3 -header xq.db; printf '%s\n' ".limit variable_number" ".limit sql_length" | sqlite3 xq.db; sqlite3 --version
sql|busy|run
select sql, busy, run from sqlite_stmt;|1|1
     variable_number 250000
          sql_length 1000000000
3.46.1 2024-08-13 09:16:08 c9c2ab54ba1f5f46360f1b4f35d849cd3f080e6fc2b6c60e91b16c63f69aalt1 (64-bit)
```

`sqlite_stmt` is the nearest thing to `pg_prepared_statements`: a virtual table listing the prepared statements of this connection, with `busy` and `run` counters. In the shell there is exactly one, because the shell prepares a statement, runs it and finalizes it before reading the next line -- so the only statement open when the query runs is the query itself. A long-running program would show a list.

`variable_number` is the limit on how many parameters one statement may have, and the default has been raised in this build. The version is the whole of what there is to negotiate.

## The three engines side by side

This server has one protocol with two halves. The simple half is one message carrying text. The extended half is five messages -- `Parse` to compile, `Bind` to attach values and make a portal, `Describe` to ask the shape, `Execute` to run, `Sync` to close the batch -- with an error discarding everything up to the next `Sync`, a named statement living in a per-session namespace that SQL `PREPARE` shares, and a plan cache that takes five custom plans before it tries a generic one.

MySQL has the same idea as a second protocol rather than a second half: distinct client commands with their own counters, a server-side cap on how many statements a connection may hold, one placeholder spelling, and a `PREPARE` that can take its text from a variable.

SQLite has no protocol and therefore no choice: preparing is the only way to run anything, the prepared statement is a bytecode program you can print, four placeholder spellings are accepted, and an unbound parameter is `NULL` rather than an error.

What is the same in all three is the division. The thing that compiles a statement is separate from the thing that supplies its values, and that separation is the whole reason parameterized queries are not string concatenation. The value never passes through the parser. That is one message in this server, one protocol command in MySQL and one function call in SQLite, and in none of them can a value change what the statement means.

## Clearing up

```console runnable
$ pg_ctl -D pgd -m fast stop && cd /home/learner/lab && rm -rf xq && ls -A /home/learner/lab; ps -eo pid,args | awk '/[p]ostgres -D/ {print}' | wc -l
waiting for server to shut down.... done
server stopped
xq-t1
xq-t2
xq-t3
xtrace.c
1
```

The lab cluster is gone and the course cluster's nine processes are the only thing left running. `xtrace.c` stays in `/home/learner/lab`, because the tasks need it.

```quiz
id: q-xq-what-one-round-trip-is
question: In the extended query protocol, what makes one round trip?
options:
  - text: One `Sync`, because the client writes the other messages into the same buffer and waits only for the reply to the `Sync`
    correct: true
    explain: The `params` trace sent `Parse`, `Bind`, `Describe`, `Execute` and `Sync` and waited once, so a parameterized query costs the same single wait as a simple query. The named statement trace sent three `Sync` messages for one parse and two executions, which is three waits.
  - text: One message, so five frontend messages are five round trips
    why: All five went out before anything was read back. The trace shows them as five consecutive `F` lines with no `B` line between them.
  - text: One `Execute`, because that is the message that makes the server do work
    why: The `Execute` message does not flush the server's output buffer or produce a `ReadyForQuery`. A batch with two `Execute` messages and one `Sync` is still one round trip.
  - text: One `Parse`, because parsing is the expensive step
    why: Parsing is a cost on the server, not a wait on the wire. A named statement is parsed once and still costs a round trip for every execution.
```

```quiz
id: q-xq-why-describe-the-portal
question: Why does libpq send a `Describe` on the portal before every `Execute`?
options:
  - text: Because `Execute` returns `DataRow` messages and nothing that names the columns, so the client has to ask
    correct: true
    explain: In the simple protocol `RowDescription` arrives unasked. In the extended protocol it is the answer to a `Describe`, and `NoData` is the answer when the statement has no result columns. libpq asks on every execution because a statement's result shape can change between them.
  - text: Because the server refuses an `Execute` on a portal that has not been described
    why: Nothing in the protocol requires it. A driver that already knows the shape can skip the `Describe` and read the `DataRow` messages directly.
  - text: To learn how many rows the portal will return
    why: No message says that in advance. The count arrives afterwards, in the `CommandComplete` tag.
  - text: Because `Bind` does not report the parameter types
    why: Parameter types are what `Describe` with `S` answers, as a `ParameterDescription`. The portal `Describe` is about the result, not the parameters.
```

```quiz
id: q-xq-skip-to-sync
question: After a parse error the trace showed one `ErrorResponse` and then `ReadyForQuery`, although `Bind`, `Describe` and `Execute` had all been sent. Why?
options:
  - text: The server discards every message after an error until it reaches a `Sync`
    correct: true
    explain: That rule is the reason `Sync` exists as a message of its own. It is the resynchronization point, which is why the simple query sent straight afterwards worked without any further recovery.
  - text: libpq noticed the error and never sent them
    why: They are in the trace as `F` lines, written before the server had a chance to object. libpq sends the whole batch in one write.
  - text: The server replied to all three and libpq hid the replies
    why: The trace prints every message in both directions. There is no `BindComplete` and no `RowDescription` in that reading at all.
  - text: An error ends the connection, so nothing after it could be answered
    why: The connection was fine. The `Query` message sent afterwards got its rows and its `ReadyForQuery`.
```

```quiz
id: q-xq-which-step-failed
question: A trace shows `ParseComplete` and then an `ErrorResponse` with sqlstate `22P02`, with no `BindComplete`. Which step failed?
options:
  - text: The `Bind`, because the value supplied could not be converted to the parameter's type
    correct: true
    explain: Conversion of a parameter happens at `Bind`. The reading that sent `x` for an integer parameter got exactly this shape, with a `W` context field naming the parameter.
  - text: The `Parse`, because the statement was not valid
    why: A `ParseComplete` had already arrived, so the statement parsed. A parse failure has no `ParseComplete` before the error at all.
  - text: The `Execute`, because a value in the table could not be converted
    why: An execute time failure has `BindComplete` and a `RowDescription` before the error, as the `name::int` reading showed.
  - text: The `Sync`, because the batch was malformed
    why: A `Sync` has no payload and nothing in it to be wrong. It is four bytes.
```

```quiz
id: q-xq-the-masked-parameter
question: The bind error's context field read `unnamed portal parameter $1 = '...'`. What is the `'...'`?
options:
  - text: The server declining to repeat the value, because `log_parameter_max_length_on_error` is zero by default
    correct: true
    explain: Raising that setting to 64 on one connection printed `$1 = 'x'` in the same field. A parameter is exactly where a password, a token or a customer's details would be, so the default keeps it out of the message.
  - text: The value masked by `PQTRACE_REGRESS_MODE`
    why: Regress mode masks object ids, variable lengths and the `F`, `L` and `R` fields. This masking is the server's, and the raised setting proved it by making the value appear.
  - text: A value too long for the error message
    why: It was the single character `x`. Length was not the reason.
  - text: A null parameter, which has no text to print
    why: A null parameter is sent as a length of minus one and would be reported as null, not as an elision.
```

```quiz
id: q-xq-the-row-limit-libpq-never-sends
question: Chunked rows mode asked libpq for results two at a time. What did `Execute` carry on the wire?
options:
  - text: A row limit of zero, so the chunking happened in libpq after all the rows had arrived
    correct: true
    explain: The trace reads `Execute "" 0`, and all five `DataRow` messages and the `CommandComplete` arrived in one stream. That is why `PortalSuspended` appears nowhere in this lesson, and why reaching it needs a driver that writes the protocol itself.
  - text: A row limit of two, answered with `PortalSuspended` between the chunks
    why: That is what the protocol allows, and it is not what libpq does. The trace shows a limit of zero and no `PortalSuspended`.
  - text: A row limit of two, answered with one `CommandComplete` per chunk
    why: There is exactly one `CommandComplete` in that trace, carrying the tag for the whole statement.
  - text: Nothing, because chunked mode replaces `Execute` with a cursor
    why: A cursor is the SQL level mechanism, with `DECLARE` and `FETCH` and a row in `pg_cursors`. Chunked mode is an ordinary extended query batch.
```

```quiz
id: q-xq-the-sixth-execution
question: What is different about the sixth execution of a prepared statement?
options:
  - text: The server builds a generic plan and weighs its cost against the average of the five custom plans it has recorded
    correct: true
    explain: The counters read zero generic and five custom, then one generic and five custom, then two generic and five custom. Once the generic plan is kept, later executions reuse it and the planner stops running.
  - text: Nothing changes, because a prepared statement is planned once when it is parsed
    why: Parsing and planning are separate. The first five executions are planned with the actual values, which is what the `custom_plans` counter counts.
  - text: The statement is re-parsed, which is what the `generic_plans` counter counts
    why: The text crosses the wire once and is parsed once. The named statement trace has one `Parse` and one `ParseComplete` for two executions.
  - text: The driver gives the statement a name, because its threshold is five
    why: That is a driver's counter, not the server's. psycopg's `prepare_threshold` of 5 names a statement on the sixth execution, but the plan cache counts independently and would count the same way for a statement named from the first.
```

```quiz
id: q-xq-one-namespace
question: The view `pg_prepared_statements` shows `from_sql` as `f` for one row and `t` for another. What does that column distinguish?
options:
  - text: Which door created the statement, and nothing about which door can remove or run it
    correct: true
    explain: A `DEALLOCATE`, which is SQL, removed a statement created by a `Parse` message, and `\bind_named`, which sends a `Bind`, executed one created by `PREPARE`. There is one per session namespace with two ways in.
  - text: Whether the statement can be executed with `EXECUTE`
    why: Both can. The namespace is shared, so a protocol level statement is reachable from SQL by name.
  - text: Whether the statement survives the end of the transaction
    why: Neither kind is affected by a commit or a rollback. Both live until the session ends or something removes them.
  - text: Whether the statement has a cached plan
    why: Both get one, and both are counted in `generic_plans` and `custom_plans` by the same rule.
```

```quiz
id: q-xq-sqlite-unbound-parameter
question: In the file based engine, a parameter was bound, used, cleared, and the same statement run again. What happened on the second run?
options:
  - text: The statement ran, matched nothing and returned zero rows, because an unbound parameter is null
    correct: true
    explain: Clearing the binding left `$id` as null, and `id = null` is never true. Neither server engine allows this, which makes it the sharpest edge in the lesson.
  - text: The statement failed, because the parameter had no value
    why: That is what the other two engines do. Here it is not an error at all, which is why a missing binding is a bug you find in the results rather than in an error message.
  - text: The statement reused the previous value, because the binding is remembered until it is replaced
    why: The clear removed it. The first run returned a row and the second returned none, from the same statement text.
  - text: The statement returned every row, because an unbound parameter matches anything
    why: Null does not match anything, including itself. The count after the clear was zero.
```

## What to remember

- The extended query protocol replaces one `Query` message with five. `Parse` compiles text into a statement, `Bind` attaches values to it and produces a portal, `Describe` asks what the result will look like, `Execute` runs the portal, `Sync` ends the batch. The value never passes through the parser, which is the whole reason a parameterized query is not string concatenation.
- `Parse` carries a statement name, the text, and the count of parameter type object ids that follow. The empty name is the unnamed statement, one slot per connection, replaced by the next `Parse` that uses it. A trailing `0` means the client named no types and left the server to infer them.
- `Bind` carries the portal name, the statement name, the parameter format codes, the parameters as a length and bytes each, and the result format codes. `0 1 2 '42' 1 0` is no parameter format codes, one parameter of two bytes, and one result format code of text.
- `Describe` takes `P` for a portal or `S` for a statement. On a portal it answers `RowDescription`, or `NoData` when there are no result columns. On a statement it answers both `ParameterDescription` and `RowDescription`, before any value has been bound - which is how a driver reads a statement's signature without running it.
- `Execute` carries a portal name and a maximum row count. libpq always sends `0`, meaning no maximum, even in chunked rows mode - so `PortalSuspended` never appears in a libpq trace and chunking is done on the client side.
- One `Sync` is one round trip. Five frontend messages go out in one write and one `ReadyForQuery` comes back, so a parameterized query costs the same single wait as a simple query. A named statement parsed once and executed twice costs three.
- After an error the server discards every message until the next `Sync`. That is why a parse failure answers with one `ErrorResponse` although `Bind`, `Describe` and `Execute` were all received, and why the connection needs no other recovery.
- The error shape says which step failed. No `ParseComplete` means `Parse`; `ParseComplete` alone means `Bind`, where parameters are converted; `ParseComplete`, `BindComplete` and a `RowDescription` before the error means `Execute`, where the data is read.
- `log_parameter_max_length_on_error` is zero by default, so a bind failure's context reads `$1 = '...'` with the value elided. It is `user` context, so a session can raise it - and then the value is in the error message and in the log.
- A result format code of `1` is binary. `RowDescription` reports the format per column and `DataRow` carries the raw bytes, so a four byte integer replaces up to eleven characters. The cost is a decoder per type in the client, which is why libpq defaults to text.
- A named `Parse` creates a prepared statement that outlives the batch, listed in `pg_prepared_statements` with `from_sql` false. `PREPARE` creates one with `from_sql` true and the whole `PREPARE` text as its statement. There is one per session namespace and two doors into it, so `DEALLOCATE` removes a statement made by `Parse` and a `Bind` can execute one made by `PREPARE`.
- `Close` with `S` drops a prepared statement and is answered with `CloseComplete`. libpq exposes it as `PQclosePrepared` from version 17; psql spells it `\close_prepared`.
- psql drives the protocol directly. `\bind` binds the unnamed statement, `\parse` names one, `\bind_named` binds a named one, and `\g` sends the batch. None of them works through `-c`, which takes one SQL string or one backslash command.
- Prepared statements are per connection. A new session sees none of them, which is why a pooler in transaction mode breaks a driver that caches statement names, and why `DISCARD ALL` is what a pooler runs between clients.
- `DEALLOCATE ALL` removes the statements. `DISCARD PLANS` keeps them and throws away their cached plans. `DISCARD ALL` does both and more, and cannot run inside a transaction block.
- The plan cache takes five custom plans before it tries a generic one. A custom plan is planned with the actual values; on the sixth execution the server builds a generic plan and keeps it if its cost is no worse than the average of the five. `generic_plans` and `custom_plans` in `pg_prepared_statements` are the two counters, and `plan_cache_mode` is the override, with `auto`, `force_generic_plan` and `force_custom_plan`.
- A generic plan shows the parameter in the plan - `Index Cond: (id = $1)` - and a custom plan shows the value - `Index Cond: (id = 5)`. On a column where every value matches about the same number of rows the two plans are identical, which is why `auto` keeps the generic one.
- The server log tells the two protocols apart. A simple query logs as `statement:` and an extended one as `execute <name>:`, with `<unnamed>` for the unnamed statement. The text still has `$1` in it, because the statement is logged as parsed. The values arrive on a `DETAIL:  Parameters:` line, and that line comes from `log_min_duration_statement`, not from `log_statement`.
- Drivers decide when to name a statement. psycopg's `prepare_threshold` is 5, so the sixth execution of a query creates `_pg3_0`; `prepared_max` is 100 and it closes the least recently used beyond that. `prepare=True` names one immediately, `prepare=False` never does, and `None` turns the mechanism off, which is what you want behind a pooler.
- The other server engine has the same idea as a second protocol rather than a second half of one. `COM_STMT_PREPARE`, `COM_STMT_EXECUTE` and `COM_STMT_CLOSE` have counters of their own, `Prepared_stmt_count` is the gauge, `max_prepared_stmt_count` caps a connection at 16382, the only placeholder is `?`, values come from user variables through `USING`, and `PREPARE ... FROM @s` can take its text from a variable.
- The file based engine has no protocol and no alternative - `sqlite3_prepare_v2` is the only way to run anything, so every statement is a prepared statement and a prepared statement is a bytecode program that `explain` will print. Four placeholder spellings are accepted, `sqlite_stmt` lists the connection's open statements, and an unbound parameter is null rather than an error.
- In all three engines the thing that compiles a statement is separate from the thing that supplies its values. That separation is what a parameterized query buys, and it is the same guarantee whether it costs five messages, one protocol command or one function call.

## Practical tasks

```task
id: p-xq-five-messages-and-a-named-statement
title: "Five messages, and a named statement"
folder: /home/learner/lab/xq-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/xq-t1
  cd /home/learner/lab/xq-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f five.txt named.txt shapes.txt limits.txt o.txt e.txt xtrace initdb.log lab.log s.db s.db-journal s.db-wal s.db-shm
  cat > xtrace.c <<'CEOF'
  /* xtrace.c -- drive the extended query protocol through libpq and trace it.
     The handshake is not traced: tracing starts once the connection is up,
     so every line below is a message of the extended query protocol.
     usage: xtrace "conninfo" <mode> [arguments ...]
     modes: params <sql> <value>            Parse, Bind, Describe, Execute, Sync
            ptypes <sql> <value> <oid>      the same, naming the parameter type
            prepare <name> <sql> <a> <b>    Parse once, Bind and Execute twice
            describe <name> <sql>           Parse, then Describe the statement
            binary <sql> <value>            results in the binary format
            error <sql> <value>             an error, then one simple query
            chunk <sql> <rows>              results handed up in chunks
            close <name> <sql>              Parse a named statement, then Close it
  */
  #include <stdio.h>
  #include <string.h>
  #include <stdlib.h>
  #include <libpq-fe.h>
  static void show(PGresult *r)
  {
      ExecStatusType s = PQresultStatus(r);
      printf("= %s", PQresStatus(s));
      if (s == PGRES_TUPLES_OK || s == PGRES_TUPLES_CHUNK)
          printf(", %d rows, %d columns", PQntuples(r), PQnfields(r));
      if (s == PGRES_COMMAND_OK && PQcmdTuples(r)[0] != '\0')
          printf(", %s rows affected", PQcmdTuples(r));
      if (s == PGRES_FATAL_ERROR)
          printf(", sqlstate %s", PQresultErrorField(r, PG_DIAG_SQLSTATE));
      printf("\n");
  }
  static PGconn *open_traced(const char *conninfo)
  {
      PGconn *conn = PQconnectdb(conninfo);
      if (PQstatus(conn) != CONNECTION_OK) {
          fprintf(stderr, "connect failed: %s", PQerrorMessage(conn));
          PQfinish(conn);
          exit(1);
      }
      PQtrace(conn, stdout);
      PQsetTraceFlags(conn, PQTRACE_SUPPRESS_TIMESTAMPS | PQTRACE_REGRESS_MODE);
      printf("= connected, protocol %d.%d\n",
             PQfullProtocolVersion(conn) / 10000,
             PQfullProtocolVersion(conn) % 10000);
      return conn;
  }
  int main(int argc, char **argv)
  {
      PGconn *conn;
      PGresult *r;
      const char *mode;
      const char *vals[1];
      if (argc < 4) {
          fprintf(stderr, "usage: xtrace \"conninfo\" <mode> [arguments ...]\n");
          return 2;
      }
      conn = open_traced(argv[1]);
      mode = argv[2];
      if (strcmp(mode, "params") == 0) {
          vals[0] = argv[4];
          r = PQexecParams(conn, argv[3], 1, NULL, vals, NULL, NULL, 0);
          show(r);
          PQclear(r);
      } else if (strcmp(mode, "ptypes") == 0) {
          Oid types[1];
          types[0] = (Oid) atoi(argv[5]);
          vals[0] = argv[4];
          r = PQexecParams(conn, argv[3], 1, types, vals, NULL, NULL, 0);
          show(r);
          PQclear(r);
      } else if (strcmp(mode, "prepare") == 0) {
          int i;
          r = PQprepare(conn, argv[3], argv[4], 1, NULL);
          show(r);
          PQclear(r);
          for (i = 5; i <= 6; i++) {
              vals[0] = argv[i];
              r = PQexecPrepared(conn, argv[3], 1, vals, NULL, NULL, 0);
              show(r);
              PQclear(r);
          }
      } else if (strcmp(mode, "describe") == 0) {
          r = PQprepare(conn, argv[3], argv[4], 0, NULL);
          show(r);
          PQclear(r);
          r = PQdescribePrepared(conn, argv[3]);
          show(r);
          printf("= %d parameters, %d columns\n", PQnparams(r), PQnfields(r));
          PQclear(r);
      } else if (strcmp(mode, "binary") == 0) {
          int i;
          vals[0] = argv[4];
          r = PQexecParams(conn, argv[3], 1, NULL, vals, NULL, NULL, 1);
          show(r);
          for (i = 0; i < PQnfields(r); i++)
              printf("= column %s format %d length %d\n", PQfname(r, i),
                     PQfformat(r, i), PQgetlength(r, 0, i));
          PQclear(r);
      } else if (strcmp(mode, "error") == 0) {
          vals[0] = argv[4];
          r = PQexecParams(conn, argv[3], 1, NULL, vals, NULL, NULL, 0);
          show(r);
          PQclear(r);
          r = PQexec(conn, "select 1 as after_the_error");
          show(r);
          PQclear(r);
      } else if (strcmp(mode, "chunk") == 0) {
          if (PQsendQueryParams(conn, argv[3], 0, NULL, NULL, NULL, NULL, 0) != 1
              || PQsetChunkedRowsMode(conn, atoi(argv[4])) != 1) {
              fprintf(stderr, "chunked mode refused: %s", PQerrorMessage(conn));
              PQfinish(conn);
              return 1;
          }
          while ((r = PQgetResult(conn)) != NULL) {
              show(r);
              PQclear(r);
          }
      } else if (strcmp(mode, "close") == 0) {
          r = PQprepare(conn, argv[3], argv[4], 0, NULL);
          show(r);
          PQclear(r);
          r = PQclosePrepared(conn, argv[3]);
          show(r);
          PQclear(r);
      } else {
          fprintf(stderr, "unknown mode %s\n", mode);
          PQfinish(conn);
          return 2;
      }
      PQfinish(conn);
      printf("= closed\n");
      return 0;
  }
  CEOF
goal: |
  1. Build a cluster of your own in `pgd` on port 6132 with its socket in this folder, listening on `127.0.0.1`, with no log line prefix, autovacuum off and `log_statement` set to `all`, and start it. Compile `xtrace.c`, which this task has written for you, with `gcc -O2 -Wall -o xtrace xtrace.c -I"$(pg_config --includedir)" -lpq`. Create `t (id int primary key, v int, name text)`, fill it with a thousand rows where `v` is `i % 100` and `name` is `row` and the number, and analyze it. Stop the cluster and remove the directory at the end.
  2. Record in `five.txt` the line the compile prints, then the port and the `log_statement` setting, then the rows and pages of the table, then the whole trace of one `params` run of `select id, name from t where id = $1` with 42, with the tracer's own lines, then a census of that trace by direction and message name, then the `Parse` and `Bind` lines of a `ptypes` run of `select id from t where id = $1` with 42 and the object id 23, then the object id, name and length of `int4` and `text` in the catalogue.
  3. Record in `named.txt` the whole trace of a `prepare` run of the same statement bound to 7 and then 8, then its census by direction and name, then how many of its lines are `Sync` messages. Then add the `Describe`, `ParameterDescription`, `RowDescription` and parameter count lines of a `describe` run of a statement with two parameters and three columns, then the `ParameterDescription` and parameter count lines of one with no parameters.
  4. Record in `shapes.txt` the `NoData`, `CommandComplete` and tracer lines of a `params` run of an insert, then the `Bind`, `RowDescription`, `DataRow` and column lines of a `binary` run of the select, then the `Bind`, `RowDescription` and `DataRow` lines of the same select in the text format. Record in `limits.txt` the `Execute`, `DataRow`, `CommandComplete` and tracer lines of a `chunk` run of `select id from t where id <= 5` at two rows a chunk, then how many of its lines are `PortalSuspended`, then the `Close` and tracer lines of a `close` run, then two fetches of two rows from a cursor and the row `pg_cursors` holds for it.
hints:
  - 'The tracer takes a connection string, a mode, and then the arguments that mode wants'
  - 'Five frontend messages do one parameterized query, and one of them is the round trip'
  - 'A named statement is parsed once and bound twice, which is three batches and three Sync messages'
  - 'The row limit on Execute is always zero, whatever the client asked libpq for'
solution: |
  cd /home/learner/lab/xq-t1
  W=/home/learner/lab/xq-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 6132" "unix_socket_directories = '$W'" "listen_addresses = '127.0.0.1'" "log_line_prefix = ''" "autovacuum = off" "log_statement = 'all'" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 6132 -d postgres -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 6132 -d postgres"
  C="host=127.0.0.1 port=6132 dbname=postgres user=learner sslmode=disable"
  gcc -O2 -Wall -o xtrace xtrace.c -I"$(pg_config --includedir)" -lpq && echo "compiled with no warnings" >> five.txt
  $Q -q -c "create table t (id int primary key, v int, name text)" -c "insert into t select i, i % 100, 'row ' || i from generate_series(1, 1000) as i" -c "analyze t"
  $Q -tAc "select current_setting('port') as the_port, current_setting('log_statement') as log_statement" >> five.txt
  $Q -tAc "select count(*) as rows, (select relpages from pg_class where relname = 't') as pages from t" >> five.txt
  ./xtrace "$C" params "select id, name from t where id = \$1" 42 > o.txt 2> e.txt
  cat o.txt >> five.txt
  awk -F'\t' 'NF >= 3 {print $1 "|" $3}' o.txt | sort | uniq -c >> five.txt
  ./xtrace "$C" ptypes "select id from t where id = \$1" 42 23 > o.txt 2> e.txt
  grep -E "Parse|Bind" o.txt >> five.txt
  $Q -tAc "select oid, typname, typlen from pg_type where typname in ('int4', 'text') order by oid" >> five.txt
  ./xtrace "$C" prepare "st" "select id, name from t where id = \$1" 7 8 > o.txt 2> e.txt
  cat o.txt >> named.txt
  awk -F'\t' 'NF >= 3 {print $1 "|" $3}' o.txt | sort | uniq -c >> named.txt
  grep -cE "Sync" o.txt >> named.txt
  ./xtrace "$C" describe "ds" "select id, v, name from t where id = \$1 and v = \$2" > o.txt 2> e.txt
  grep -E "Describe|ParameterDescription|RowDescription|parameters" o.txt >> named.txt
  ./xtrace "$C" describe "dn" "select 1 as always_one" > o.txt 2> e.txt
  grep -E "ParameterDescription|parameters" o.txt >> named.txt
  ./xtrace "$C" params "insert into t values (\$1::int + 10000, 1, 'x')" 1 > o.txt 2> e.txt
  grep -E "NoData|CommandComplete|= PGRES" o.txt >> shapes.txt
  ./xtrace "$C" binary "select id, name from t where id = \$1" 42 > o.txt 2> e.txt
  grep -E "Bind|RowDescription|DataRow|= column" o.txt >> shapes.txt
  ./xtrace "$C" params "select id, name from t where id = \$1" 42 > o.txt 2> e.txt
  grep -E "Bind|RowDescription|DataRow" o.txt >> shapes.txt
  ./xtrace "$C" chunk "select id from t where id <= 5" 2 > o.txt 2> e.txt
  grep -E "Execute|DataRow|CommandComplete|= PGRES" o.txt >> limits.txt
  grep -c PortalSuspended o.txt >> limits.txt
  ./xtrace "$C" close "cl" "select 1 as one" > o.txt 2> e.txt
  grep -E "Close|= PGRES" o.txt >> limits.txt
  $Q -c "declare c cursor for select id from t order by id; fetch 2 from c; fetch 2 from c; select name, is_holdable, is_scrollable from pg_cursors; close c;" >> limits.txt
  rm -f o.txt e.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "one query as five messages"
    run: cd /home/learner/lab/xq-t1 && test -s five.txt && cat five.txt
    expect: |
      compiled with no warnings
      6132|all
      1000|6
      = connected, protocol 3.0
      F	44	Parse	 "" "select id, name from t where id = $1" 0
      F	20	Bind	 "" "" 0 1 2 '42' 1 0
      F	6	Describe	 P ""
      F	9	Execute	 "" 0
      F	4	Sync
      B	4	ParseComplete
      B	4	BindComplete
      B	50	RowDescription	 2 "id" NNNN 1 NNNN 4 -1 0 "name" NNNN 3 NNNN 65535 -1 0
      B	22	DataRow	 2 2 '42' 6 'row 42'
      B	13	CommandComplete	 "SELECT 1"
      B	5	ReadyForQuery	 I
      = PGRES_TUPLES_OK, 1 rows, 2 columns
      F	4	Terminate
      = closed
            1 B|BindComplete
            1 B|CommandComplete
            1 B|DataRow
            1 B|ParseComplete
            1 B|ReadyForQuery
            1 B|RowDescription
            1 F|Bind
            1 F|Describe
            1 F|Execute
            1 F|Parse
            1 F|Sync
            1 F|Terminate
      F	42	Parse	 "" "select id from t where id = $1" 1 NNNN
      F	20	Bind	 "" "" 0 1 2 '42' 1 0
      B	4	ParseComplete
      B	4	BindComplete
      23|int4|4
      25|text|-1
  - name: "a named statement and what Describe answers"
    run: cd /home/learner/lab/xq-t1 && test -s named.txt && cat named.txt
    expect: |
      = connected, protocol 3.0
      F	46	Parse	 "st" "select id, name from t where id = $1" 0
      F	4	Sync
      B	4	ParseComplete
      B	5	ReadyForQuery	 I
      = PGRES_COMMAND_OK
      F	21	Bind	 "" "st" 0 1 1 '7' 1 0
      F	6	Describe	 P ""
      F	9	Execute	 "" 0
      F	4	Sync
      B	4	BindComplete
      B	50	RowDescription	 2 "id" NNNN 1 NNNN 4 -1 0 "name" NNNN 3 NNNN 65535 -1 0
      B	20	DataRow	 2 1 '7' 5 'row 7'
      B	13	CommandComplete	 "SELECT 1"
      B	5	ReadyForQuery	 I
      = PGRES_TUPLES_OK, 1 rows, 2 columns
      F	21	Bind	 "" "st" 0 1 1 '8' 1 0
      F	6	Describe	 P ""
      F	9	Execute	 "" 0
      F	4	Sync
      B	4	BindComplete
      B	50	RowDescription	 2 "id" NNNN 1 NNNN 4 -1 0 "name" NNNN 3 NNNN 65535 -1 0
      B	20	DataRow	 2 1 '8' 5 'row 8'
      B	13	CommandComplete	 "SELECT 1"
      B	5	ReadyForQuery	 I
      = PGRES_TUPLES_OK, 1 rows, 2 columns
      F	4	Terminate
      = closed
            2 B|BindComplete
            2 B|CommandComplete
            2 B|DataRow
            1 B|ParseComplete
            3 B|ReadyForQuery
            2 B|RowDescription
            2 F|Bind
            2 F|Describe
            2 F|Execute
            1 F|Parse
            3 F|Sync
            1 F|Terminate
      3
      F	8	Describe	 S "ds"
      B	14	ParameterDescription	 2 NNNN NNNN
      B	70	RowDescription	 3 "id" NNNN 1 NNNN 4 -1 0 "v" NNNN 2 NNNN 4 -1 0 "name" NNNN 3 NNNN 65535 -1 0
      = 2 parameters, 3 columns
      B	6	ParameterDescription	 0
      = 0 parameters, 1 columns
  - name: "no columns, and the binary format"
    run: cd /home/learner/lab/xq-t1 && test -s shapes.txt && cat shapes.txt
    expect: |
      B	4	NoData
      B	15	CommandComplete	 "INSERT 0 1"
      = PGRES_COMMAND_OK, 1 rows affected
      F	20	Bind	 "" "" 0 1 2 '42' 1 1
      B	4	BindComplete
      B	50	RowDescription	 2 "id" NNNN 1 NNNN 4 -1 1 "name" NNNN 3 NNNN 65535 -1 1
      B	24	DataRow	 2 4 '\x00\x00\x00*' 6 'row 42'
      = column id format 1 length 4
      = column name format 1 length 6
      F	20	Bind	 "" "" 0 1 2 '42' 1 0
      B	4	BindComplete
      B	50	RowDescription	 2 "id" NNNN 1 NNNN 4 -1 0 "name" NNNN 3 NNNN 65535 -1 0
      B	22	DataRow	 2 2 '42' 6 'row 42'
  - name: "chunks, Close, and a cursor"
    run: cd /home/learner/lab/xq-t1 && test -s limits.txt && cat limits.txt
    expect: |
      F	9	Execute	 "" 0
      B	11	DataRow	 1 1 '1'
      B	11	DataRow	 1 1 '2'
      = PGRES_TUPLES_CHUNK, 2 rows, 1 columns
      B	11	DataRow	 1 1 '3'
      B	11	DataRow	 1 1 '4'
      = PGRES_TUPLES_CHUNK, 2 rows, 1 columns
      B	11	DataRow	 1 1 '5'
      B	13	CommandComplete	 "SELECT 5"
      = PGRES_TUPLES_CHUNK, 1 rows, 1 columns
      = PGRES_TUPLES_OK, 0 rows, 1 columns
      0
      = PGRES_COMMAND_OK
      F	8	Close	 S "cl"
      B	4	CloseComplete
      = PGRES_COMMAND_OK
      DECLARE CURSOR
       id 
      ----
        1
        2
      (2 rows)
      
       id 
      ----
        3
        4
      (2 rows)
      
       name | is_holdable | is_scrollable 
      ------+-------------+---------------
       c    | f           | t
      (1 row)
      
      CLOSE CURSOR
```

```task
id: p-xq-where-a-statement-fails-and-the-catalogue
title: "Where a statement fails, and the catalogue"
folder: /home/learner/lab/xq-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/xq-t2
  cd /home/learner/lab/xq-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f fails.txt masked.txt catalogue.txt logs.txt o.txt e.txt xtrace initdb.log lab.log s.db s.db-journal s.db-wal s.db-shm
  cat > xtrace.c <<'CEOF'
  /* xtrace.c -- drive the extended query protocol through libpq and trace it.
     The handshake is not traced: tracing starts once the connection is up,
     so every line below is a message of the extended query protocol.
     usage: xtrace "conninfo" <mode> [arguments ...]
     modes: params <sql> <value>            Parse, Bind, Describe, Execute, Sync
            ptypes <sql> <value> <oid>      the same, naming the parameter type
            prepare <name> <sql> <a> <b>    Parse once, Bind and Execute twice
            describe <name> <sql>           Parse, then Describe the statement
            binary <sql> <value>            results in the binary format
            error <sql> <value>             an error, then one simple query
            chunk <sql> <rows>              results handed up in chunks
            close <name> <sql>              Parse a named statement, then Close it
  */
  #include <stdio.h>
  #include <string.h>
  #include <stdlib.h>
  #include <libpq-fe.h>
  static void show(PGresult *r)
  {
      ExecStatusType s = PQresultStatus(r);
      printf("= %s", PQresStatus(s));
      if (s == PGRES_TUPLES_OK || s == PGRES_TUPLES_CHUNK)
          printf(", %d rows, %d columns", PQntuples(r), PQnfields(r));
      if (s == PGRES_COMMAND_OK && PQcmdTuples(r)[0] != '\0')
          printf(", %s rows affected", PQcmdTuples(r));
      if (s == PGRES_FATAL_ERROR)
          printf(", sqlstate %s", PQresultErrorField(r, PG_DIAG_SQLSTATE));
      printf("\n");
  }
  static PGconn *open_traced(const char *conninfo)
  {
      PGconn *conn = PQconnectdb(conninfo);
      if (PQstatus(conn) != CONNECTION_OK) {
          fprintf(stderr, "connect failed: %s", PQerrorMessage(conn));
          PQfinish(conn);
          exit(1);
      }
      PQtrace(conn, stdout);
      PQsetTraceFlags(conn, PQTRACE_SUPPRESS_TIMESTAMPS | PQTRACE_REGRESS_MODE);
      printf("= connected, protocol %d.%d\n",
             PQfullProtocolVersion(conn) / 10000,
             PQfullProtocolVersion(conn) % 10000);
      return conn;
  }
  int main(int argc, char **argv)
  {
      PGconn *conn;
      PGresult *r;
      const char *mode;
      const char *vals[1];
      if (argc < 4) {
          fprintf(stderr, "usage: xtrace \"conninfo\" <mode> [arguments ...]\n");
          return 2;
      }
      conn = open_traced(argv[1]);
      mode = argv[2];
      if (strcmp(mode, "params") == 0) {
          vals[0] = argv[4];
          r = PQexecParams(conn, argv[3], 1, NULL, vals, NULL, NULL, 0);
          show(r);
          PQclear(r);
      } else if (strcmp(mode, "ptypes") == 0) {
          Oid types[1];
          types[0] = (Oid) atoi(argv[5]);
          vals[0] = argv[4];
          r = PQexecParams(conn, argv[3], 1, types, vals, NULL, NULL, 0);
          show(r);
          PQclear(r);
      } else if (strcmp(mode, "prepare") == 0) {
          int i;
          r = PQprepare(conn, argv[3], argv[4], 1, NULL);
          show(r);
          PQclear(r);
          for (i = 5; i <= 6; i++) {
              vals[0] = argv[i];
              r = PQexecPrepared(conn, argv[3], 1, vals, NULL, NULL, 0);
              show(r);
              PQclear(r);
          }
      } else if (strcmp(mode, "describe") == 0) {
          r = PQprepare(conn, argv[3], argv[4], 0, NULL);
          show(r);
          PQclear(r);
          r = PQdescribePrepared(conn, argv[3]);
          show(r);
          printf("= %d parameters, %d columns\n", PQnparams(r), PQnfields(r));
          PQclear(r);
      } else if (strcmp(mode, "binary") == 0) {
          int i;
          vals[0] = argv[4];
          r = PQexecParams(conn, argv[3], 1, NULL, vals, NULL, NULL, 1);
          show(r);
          for (i = 0; i < PQnfields(r); i++)
              printf("= column %s format %d length %d\n", PQfname(r, i),
                     PQfformat(r, i), PQgetlength(r, 0, i));
          PQclear(r);
      } else if (strcmp(mode, "error") == 0) {
          vals[0] = argv[4];
          r = PQexecParams(conn, argv[3], 1, NULL, vals, NULL, NULL, 0);
          show(r);
          PQclear(r);
          r = PQexec(conn, "select 1 as after_the_error");
          show(r);
          PQclear(r);
      } else if (strcmp(mode, "chunk") == 0) {
          if (PQsendQueryParams(conn, argv[3], 0, NULL, NULL, NULL, NULL, 0) != 1
              || PQsetChunkedRowsMode(conn, atoi(argv[4])) != 1) {
              fprintf(stderr, "chunked mode refused: %s", PQerrorMessage(conn));
              PQfinish(conn);
              return 1;
          }
          while ((r = PQgetResult(conn)) != NULL) {
              show(r);
              PQclear(r);
          }
      } else if (strcmp(mode, "close") == 0) {
          r = PQprepare(conn, argv[3], argv[4], 0, NULL);
          show(r);
          PQclear(r);
          r = PQclosePrepared(conn, argv[3]);
          show(r);
          PQclear(r);
      } else {
          fprintf(stderr, "unknown mode %s\n", mode);
          PQfinish(conn);
          return 2;
      }
      PQfinish(conn);
      printf("= closed\n");
      return 0;
  }
  CEOF
goal: |
  1. Build a cluster of your own in `pgd` on port 6133 with its socket in this folder, listening on `127.0.0.1`, with no log line prefix, autovacuum off and `log_statement` set to `all`, and start it. Compile `xtrace.c` and fill `t` with a thousand rows exactly as in the first task. Stop the cluster and remove the directory at the end.
  2. Record in `fails.txt` the line the compile prints, then the port and the `log_statement` setting, then every backend message and tracer line of an `error` run of `select *, from t where id = $1`, then of one of `select $1::int as n` given the value `x`, then of one of `select name::int from t where id = $1` given 42.
  3. Record in `masked.txt` both settings whose names begin with `log_parameter`, with their value, unit and context, then the `ErrorResponse` line of the bind failure above, then the `ErrorResponse` line of the same failure on a connection carrying `options='-c log_parameter_max_length_on_error=64'`.
  4. Record in `catalogue.txt` what psql prints for a statement parsed with `\parse`, bound with `\bind_named`, read back from `pg_prepared_statements` with its text and types, deallocated, and counted again; then for one parsed with `\parse`, counted, closed with `\close_prepared`, counted again, and then given to `\close`; then the catalogue row a SQL `PREPARE` creates; then what `\bind_named` does to a statement that `PREPARE` created, with the catalogue row afterwards; then the count in the session that prepared one and the count in a new session. Record in `logs.txt` the last three `execute` lines the server wrote about this table, then the `execute` line and the parameters line a connection carrying `options='-c log_min_duration_statement=0'` produces, then how many lines the server logged as a `statement` for one simple query.
hints:
  - 'No ParseComplete means the Parse failed; ParseComplete alone means the Bind did'
  - 'The server elides a parameter value in an error message until a setting says otherwise'
  - 'A statement made by Parse and one made by PREPARE live in the same per session namespace'
  - 'A simple query logs as statement and an extended one as execute, with the name in between'
solution: |
  cd /home/learner/lab/xq-t2
  W=/home/learner/lab/xq-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 6133" "unix_socket_directories = '$W'" "listen_addresses = '127.0.0.1'" "log_line_prefix = ''" "autovacuum = off" "log_statement = 'all'" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 6133 -d postgres -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 6133 -d postgres"
  C="host=127.0.0.1 port=6133 dbname=postgres user=learner sslmode=disable"
  gcc -O2 -Wall -o xtrace xtrace.c -I"$(pg_config --includedir)" -lpq && echo "compiled with no warnings" >> fails.txt
  $Q -q -c "create table t (id int primary key, v int, name text)" -c "insert into t select i, i % 100, 'row ' || i from generate_series(1, 1000) as i" -c "analyze t"
  $Q -tAc "select current_setting('port') as the_port, current_setting('log_statement') as log_statement" >> fails.txt
  ./xtrace "$C" error "select *, from t where id = \$1" 1 > o.txt 2> e.txt
  grep -E "^B|= PGRES" o.txt >> fails.txt
  ./xtrace "$C" error "select \$1::int as n" x > o.txt 2> e.txt
  grep -E "^B|= PGRES" o.txt >> fails.txt
  ./xtrace "$C" error "select name::int from t where id = \$1" 42 > o.txt 2> e.txt
  grep -E "^B|= PGRES" o.txt >> fails.txt
  $Q -tAc "select setting as on_error_default from pg_settings where name = 'log_parameter_max_length_on_error'" >> masked.txt
  $Q -c "select name, setting, unit, context from pg_settings where name like 'log_parameter%' order by name" >> masked.txt
  ./xtrace "$C" error "select \$1::int as n" x > o.txt 2> e.txt
  grep ErrorResponse o.txt >> masked.txt
  ./xtrace "$C options='-c log_parameter_max_length_on_error=64'" error "select \$1::int as n" x > o.txt 2> e.txt
  grep ErrorResponse o.txt >> masked.txt
  $Q -tAc "select count(*) as prepared_at_the_start from pg_prepared_statements" >> catalogue.txt
  printf '%s\n' 'select $1::int * 2 as doubled \parse ps' '\bind_named ps 21' '\g' 'select name, statement, parameter_types, result_types, from_sql from pg_prepared_statements;' 'deallocate ps;' 'select count(*) as prepared from pg_prepared_statements;' | $Q >> catalogue.txt
  printf '%s\n' 'select 1 \parse zz' 'select count(*) as prepared from pg_prepared_statements;' '\close_prepared zz' 'select count(*) as prepared from pg_prepared_statements;' '\close zz' | $Q >> catalogue.txt 2>&1
  $Q -c "prepare pq (int) as select id, name from t where id = \$1" -c "select name, statement, from_sql from pg_prepared_statements" >> catalogue.txt
  printf '%s\n' 'prepare pn (int) as select id, name from t where id = $1;' '\bind_named pn 42' '\g' 'select name, from_sql from pg_prepared_statements;' | $Q >> catalogue.txt
  $Q -c "prepare ps1 as select 1" -c "select count(*) as prepared from pg_prepared_statements" >> catalogue.txt
  $Q -tAc "select count(*) as prepared_in_a_new_session from pg_prepared_statements" >> catalogue.txt
  ./xtrace "$C" params "select id, name from t where id = \$1" 42 > o.txt 2> e.txt
  ./xtrace "$C" prepare "st" "select id, name from t where id = \$1" 7 8 > o.txt 2> e.txt
  grep -E "^LOG:  execute" lab.log | grep "where id = " | tail -3 >> logs.txt
  ./xtrace "$C options='-c log_min_duration_statement=0'" params "select id, name from t where id = \$1" 42 > o.txt 2> e.txt
  grep -E "^(LOG:  execute|DETAIL:  Parameters)" lab.log | tail -2 >> logs.txt
  $Q -tAc "select 1 as simple_query" > /dev/null
  grep -cE "^LOG:  statement: select 1 as simple_query" lab.log >> logs.txt
  rm -f o.txt e.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "three places a statement can fail"
    run: cd /home/learner/lab/xq-t2 && test -s fails.txt && cat fails.txt
    expect: |
      compiled with no warnings
      6133|all
      B	NN	ErrorResponse	 S "ERROR" V "ERROR" C "42601" M "syntax error at or near "from"" P "11" F "SSSS" L "SSSS" R "SSSS" \x00
      B	5	ReadyForQuery	 I
      = PGRES_FATAL_ERROR, sqlstate 42601
      B	40	RowDescription	 1 "after_the_error" NNNN 0 NNNN 4 -1 0
      B	11	DataRow	 1 1 '1'
      B	13	CommandComplete	 "SELECT 1"
      B	5	ReadyForQuery	 I
      = PGRES_TUPLES_OK, 1 rows, 1 columns
      B	4	ParseComplete
      B	NN	ErrorResponse	 S "ERROR" V "ERROR" C "22P02" M "invalid input syntax for type integer: "x"" W "unnamed portal parameter $1 = '...'" F "SSSS" L "SSSS" R "SSSS" \x00
      B	5	ReadyForQuery	 I
      = PGRES_FATAL_ERROR, sqlstate 22P02
      B	40	RowDescription	 1 "after_the_error" NNNN 0 NNNN 4 -1 0
      B	11	DataRow	 1 1 '1'
      B	13	CommandComplete	 "SELECT 1"
      B	5	ReadyForQuery	 I
      = PGRES_TUPLES_OK, 1 rows, 1 columns
      B	4	ParseComplete
      B	4	BindComplete
      B	29	RowDescription	 1 "name" NNNN 0 NNNN 4 -1 0
      B	NN	ErrorResponse	 S "ERROR" V "ERROR" C "22P02" M "invalid input syntax for type integer: "row 42"" F "SSSS" L "SSSS" R "SSSS" \x00
      B	5	ReadyForQuery	 I
      = PGRES_FATAL_ERROR, sqlstate 22P02
      B	40	RowDescription	 1 "after_the_error" NNNN 0 NNNN 4 -1 0
      B	11	DataRow	 1 1 '1'
      B	13	CommandComplete	 "SELECT 1"
      B	5	ReadyForQuery	 I
      = PGRES_TUPLES_OK, 1 rows, 1 columns
  - name: "the parameter the error would not repeat"
    run: cd /home/learner/lab/xq-t2 && test -s masked.txt && cat masked.txt
    expect: |
      0
                     name                | setting | unit |  context  
      -----------------------------------+---------+------+-----------
       log_parameter_max_length          | -1      | B    | superuser
       log_parameter_max_length_on_error | 0       | B    | user
      (2 rows)
      
      B	NN	ErrorResponse	 S "ERROR" V "ERROR" C "22P02" M "invalid input syntax for type integer: "x"" W "unnamed portal parameter $1 = '...'" F "SSSS" L "SSSS" R "SSSS" \x00
      B	NN	ErrorResponse	 S "ERROR" V "ERROR" C "22P02" M "invalid input syntax for type integer: "x"" W "unnamed portal parameter $1 = 'x'" F "SSSS" L "SSSS" R "SSSS" \x00
  - name: "one namespace, two doors"
    run: cd /home/learner/lab/xq-t2 && test -s catalogue.txt && cat catalogue.txt
    expect: |
      0
      
       doubled 
      ---------
            42
      (1 row)
      
       name |           statement            | parameter_types | result_types | from_sql 
      ------+--------------------------------+-----------------+--------------+----------
       ps   | select $1::int * 2 as doubled  | {integer}       | {integer}    | f
      (1 row)
      
      DEALLOCATE
       prepared 
      ----------
              0
      (1 row)
      
      
       prepared 
      ----------
              1
      (1 row)
      
      
       prepared 
      ----------
              0
      (1 row)
      
      invalid command \close
      PREPARE
       name |                        statement                         | from_sql 
      ------+----------------------------------------------------------+----------
       pq   | prepare pq (int) as select id, name from t where id = $1 | t
      (1 row)
      
      PREPARE
       id |  name  
      ----+--------
       42 | row 42
      (1 row)
      
       name | from_sql 
      ------+----------
       pn   | t
      (1 row)
      
      PREPARE
       prepared 
      ----------
              1
      (1 row)
      
      0
  - name: "what the server logged"
    run: cd /home/learner/lab/xq-t2 && test -s logs.txt && cat logs.txt
    expect: |
      LOG:  execute <unnamed>: select id, name from t where id = $1
      LOG:  execute st: select id, name from t where id = $1
      LOG:  execute st: select id, name from t where id = $1
      LOG:  execute <unnamed>: select id, name from t where id = $1
      DETAIL:  Parameters: $1 = '42'
      1
```

```task
id: p-xq-the-plan-cache-a-driver-and-the-other-engines
title: "The plan cache, a driver, and the other engines"
folder: /home/learner/lab/xq-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/xq-t3
  cd /home/learner/lab/xq-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f plans.txt driver.txt other.txt file.txt o.txt e.txt xtrace initdb.log lab.log s.db s.db-journal s.db-wal s.db-shm
  cat > xtrace.c <<'CEOF'
  /* xtrace.c -- drive the extended query protocol through libpq and trace it.
     The handshake is not traced: tracing starts once the connection is up,
     so every line below is a message of the extended query protocol.
     usage: xtrace "conninfo" <mode> [arguments ...]
     modes: params <sql> <value>            Parse, Bind, Describe, Execute, Sync
            ptypes <sql> <value> <oid>      the same, naming the parameter type
            prepare <name> <sql> <a> <b>    Parse once, Bind and Execute twice
            describe <name> <sql>           Parse, then Describe the statement
            binary <sql> <value>            results in the binary format
            error <sql> <value>             an error, then one simple query
            chunk <sql> <rows>              results handed up in chunks
            close <name> <sql>              Parse a named statement, then Close it
  */
  #include <stdio.h>
  #include <string.h>
  #include <stdlib.h>
  #include <libpq-fe.h>
  static void show(PGresult *r)
  {
      ExecStatusType s = PQresultStatus(r);
      printf("= %s", PQresStatus(s));
      if (s == PGRES_TUPLES_OK || s == PGRES_TUPLES_CHUNK)
          printf(", %d rows, %d columns", PQntuples(r), PQnfields(r));
      if (s == PGRES_COMMAND_OK && PQcmdTuples(r)[0] != '\0')
          printf(", %s rows affected", PQcmdTuples(r));
      if (s == PGRES_FATAL_ERROR)
          printf(", sqlstate %s", PQresultErrorField(r, PG_DIAG_SQLSTATE));
      printf("\n");
  }
  static PGconn *open_traced(const char *conninfo)
  {
      PGconn *conn = PQconnectdb(conninfo);
      if (PQstatus(conn) != CONNECTION_OK) {
          fprintf(stderr, "connect failed: %s", PQerrorMessage(conn));
          PQfinish(conn);
          exit(1);
      }
      PQtrace(conn, stdout);
      PQsetTraceFlags(conn, PQTRACE_SUPPRESS_TIMESTAMPS | PQTRACE_REGRESS_MODE);
      printf("= connected, protocol %d.%d\n",
             PQfullProtocolVersion(conn) / 10000,
             PQfullProtocolVersion(conn) % 10000);
      return conn;
  }
  int main(int argc, char **argv)
  {
      PGconn *conn;
      PGresult *r;
      const char *mode;
      const char *vals[1];
      if (argc < 4) {
          fprintf(stderr, "usage: xtrace \"conninfo\" <mode> [arguments ...]\n");
          return 2;
      }
      conn = open_traced(argv[1]);
      mode = argv[2];
      if (strcmp(mode, "params") == 0) {
          vals[0] = argv[4];
          r = PQexecParams(conn, argv[3], 1, NULL, vals, NULL, NULL, 0);
          show(r);
          PQclear(r);
      } else if (strcmp(mode, "ptypes") == 0) {
          Oid types[1];
          types[0] = (Oid) atoi(argv[5]);
          vals[0] = argv[4];
          r = PQexecParams(conn, argv[3], 1, types, vals, NULL, NULL, 0);
          show(r);
          PQclear(r);
      } else if (strcmp(mode, "prepare") == 0) {
          int i;
          r = PQprepare(conn, argv[3], argv[4], 1, NULL);
          show(r);
          PQclear(r);
          for (i = 5; i <= 6; i++) {
              vals[0] = argv[i];
              r = PQexecPrepared(conn, argv[3], 1, vals, NULL, NULL, 0);
              show(r);
              PQclear(r);
          }
      } else if (strcmp(mode, "describe") == 0) {
          r = PQprepare(conn, argv[3], argv[4], 0, NULL);
          show(r);
          PQclear(r);
          r = PQdescribePrepared(conn, argv[3]);
          show(r);
          printf("= %d parameters, %d columns\n", PQnparams(r), PQnfields(r));
          PQclear(r);
      } else if (strcmp(mode, "binary") == 0) {
          int i;
          vals[0] = argv[4];
          r = PQexecParams(conn, argv[3], 1, NULL, vals, NULL, NULL, 1);
          show(r);
          for (i = 0; i < PQnfields(r); i++)
              printf("= column %s format %d length %d\n", PQfname(r, i),
                     PQfformat(r, i), PQgetlength(r, 0, i));
          PQclear(r);
      } else if (strcmp(mode, "error") == 0) {
          vals[0] = argv[4];
          r = PQexecParams(conn, argv[3], 1, NULL, vals, NULL, NULL, 0);
          show(r);
          PQclear(r);
          r = PQexec(conn, "select 1 as after_the_error");
          show(r);
          PQclear(r);
      } else if (strcmp(mode, "chunk") == 0) {
          if (PQsendQueryParams(conn, argv[3], 0, NULL, NULL, NULL, NULL, 0) != 1
              || PQsetChunkedRowsMode(conn, atoi(argv[4])) != 1) {
              fprintf(stderr, "chunked mode refused: %s", PQerrorMessage(conn));
              PQfinish(conn);
              return 1;
          }
          while ((r = PQgetResult(conn)) != NULL) {
              show(r);
              PQclear(r);
          }
      } else if (strcmp(mode, "close") == 0) {
          r = PQprepare(conn, argv[3], argv[4], 0, NULL);
          show(r);
          PQclear(r);
          r = PQclosePrepared(conn, argv[3]);
          show(r);
          PQclear(r);
      } else {
          fprintf(stderr, "unknown mode %s\n", mode);
          PQfinish(conn);
          return 2;
      }
      PQfinish(conn);
      printf("= closed\n");
      return 0;
  }
  CEOF
goal: |
  1. Build a cluster of your own in `pgd` on port 6134 with its socket in this folder, listening on `127.0.0.1`, with no log line prefix, autovacuum off and `log_statement` set to `all`, and start it. Compile `xtrace.c` and fill `t` with a thousand rows exactly as in the first task. Stop the cluster and remove the directory at the end.
  2. Record in `plans.txt` the line the compile prints, then the port and the `log_statement` setting, then the generic and custom plan counters of a prepared statement after five executions and after a sixth, with the executions themselves sent to `/dev/null`, then `plan_cache_mode` with its context, type and allowed values, then the plan one statement gets under `force_generic_plan` and under `force_custom_plan` with the counters afterwards, then the count of prepared statements after two are prepared, after `deallocate all`, after a third is prepared and `discard plans`, and after `discard all`, then the first error line of a missing name, a duplicate name and a `deallocate` of a name that is not there.
  3. Record in `driver.txt` what the Python driver reports for its prepare threshold and its maximum number of prepared statements, and the catalogue rows after it has run one statement six times; then the row one execution with the preparation forced returns, and the catalogue row afterwards.
  4. Record in `other.txt` the answer the other server gives to a prepared statement with one placeholder, then its four prepared statement status variables before preparing, after executing and after deallocating, then its maximum prepared statement count, then all of its `Com_stmt_` status variables, then the first line of four refusals, then the answer to a statement prepared from a variable. Record in `file.txt` the row a bound parameter returns in the file based engine with the parameter list, then four placeholder spellings bound and read back in one statement, then the counts before and after the bindings are cleared, then the first nine lines of the bytecode program for one statement and its query plan, then the open prepared statements of that connection, then the limits on parameters and statement length, then the version.
hints:
  - 'The first five executions get custom plans, and the sixth is where a generic plan is tried'
  - 'DISCARD PLANS keeps the statements and DEALLOCATE ALL removes them'
  - 'The driver names a statement when it has seen it as many times as its threshold says'
  - 'The file based engine treats an unbound parameter as null rather than as an error'
solution: |
  cd /home/learner/lab/xq-t3
  W=/home/learner/lab/xq-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 6134" "unix_socket_directories = '$W'" "listen_addresses = '127.0.0.1'" "log_line_prefix = ''" "autovacuum = off" "log_statement = 'all'" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 6134 -d postgres -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 6134 -d postgres"
  C="host=127.0.0.1 port=6134 dbname=postgres user=learner sslmode=disable"
  gcc -O2 -Wall -o xtrace xtrace.c -I"$(pg_config --includedir)" -lpq && echo "compiled with no warnings" >> plans.txt
  $Q -q -c "create table t (id int primary key, v int, name text)" -c "insert into t select i, i % 100, 'row ' || i from generate_series(1, 1000) as i" -c "analyze t"
  $Q -tAc "select current_setting('port') as the_port, current_setting('log_statement') as log_statement" >> plans.txt
  printf '%s\n' 'prepare pc (int) as select count(*) from t where v = $1;' '\o /dev/null' 'execute pc(1); execute pc(1); execute pc(1); execute pc(1); execute pc(1);' '\o' 'select name, generic_plans, custom_plans from pg_prepared_statements;' '\o /dev/null' 'execute pc(1);' '\o' 'select name, generic_plans, custom_plans from pg_prepared_statements;' | $Q >> plans.txt
  $Q -c "show plan_cache_mode" -c "select context, vartype, enumvals from pg_settings where name = 'plan_cache_mode'" >> plans.txt
  $Q -c "prepare gp (int) as select id, name from t where id = \$1; set plan_cache_mode = 'force_generic_plan'; explain (costs off) execute gp(5); set plan_cache_mode = 'force_custom_plan'; explain (costs off) execute gp(5); select generic_plans, custom_plans from pg_prepared_statements where name = 'gp';" >> plans.txt
  $Q -c "prepare a1 as select 1; prepare a2 as select 2; select count(*) as prepared from pg_prepared_statements; deallocate all; select count(*) as prepared from pg_prepared_statements; prepare a3 as select 3; discard plans; select count(*) as prepared from pg_prepared_statements;" -c "discard all" -c "select count(*) as prepared from pg_prepared_statements" >> plans.txt
  for S in "execute nosuch(1)" "prepare dup as select 1; prepare dup as select 2" "deallocate nosuch"; do $Q -c "$S" 2>&1 | grep -E "^ERROR" | head -1 >> plans.txt; done
  python3 -c "import psycopg; c = psycopg.connect('host=127.0.0.1 port=6134 dbname=postgres user=learner'); print('prepare_threshold', c.prepare_threshold); print('prepared_max', c.prepared_max); cur = c.cursor(); [cur.execute('select id, name from t where id = %s', (i + 1,)) for i in range(6)]; cur.execute('select name, statement, from_sql from pg_prepared_statements'); print(cur.fetchall()); c.close()" >> driver.txt
  python3 -c "import psycopg; c = psycopg.connect('host=127.0.0.1 port=6134 dbname=postgres user=learner'); cur = c.cursor(); cur.execute('select id from t where id = %s', (1,), prepare=True); print(cur.fetchall()); cur.execute('select name, from_sql from pg_prepared_statements'); print(cur.fetchall()); c.close()" >> driver.txt
  mysql learner -N -B -e "prepare s from 'select ? + 1 as n'; set @a = 41; execute s using @a; deallocate prepare s;" >> other.txt
  mysql learner -t -e "show session status where variable_name in ('Com_stmt_prepare', 'Com_stmt_execute', 'Com_stmt_close', 'Prepared_stmt_count'); prepare s from 'select ? + 1 as n'; set @a = 41; execute s using @a; show session status where variable_name in ('Com_stmt_prepare', 'Com_stmt_execute', 'Com_stmt_close', 'Prepared_stmt_count'); deallocate prepare s; show session status where variable_name in ('Com_stmt_prepare', 'Com_stmt_execute', 'Com_stmt_close', 'Prepared_stmt_count');" >> other.txt
  mysql learner -N -B -e "select @@max_prepared_stmt_count as max_prepared_stmt_count" >> other.txt
  mysql learner -N -B -e "show session status like 'Com_stmt_%'" >> other.txt
  for S in "prepare s from 'select ? + 1'; execute s" "execute nosuch" "deallocate prepare nosuch" "prepare s from 'select :name'"; do mysql learner -N -B -e "$S" 2>&1 | head -1 >> other.txt; done
  mysql learner -N -B -e "set @s = 'select ? as n'; prepare d from @s; set @v = 7; execute d using @v; deallocate prepare d;" >> other.txt
  rm -f s.db
  sqlite3 s.db "create table t(id integer primary key, v int); insert into t values (1, 10), (2, 20);"
  printf '%s\n' ".parameter set \$id 2" "select v from t where id = \$id;" ".parameter list" | sqlite3 s.db >> file.txt
  printf '%s\n' ".parameter set ?1 1" ".parameter set :a 2" ".parameter set @b 3" ".parameter set \$c 4" ".parameter list" "select ?1, :a, @b, \$c;" | sqlite3 s.db >> file.txt
  printf '%s\n' ".parameter set \$id 2" "select count(*) as before_clear from t where id = \$id;" ".parameter clear" "select count(*) as after_clear from t where id = \$id;" | sqlite3 s.db >> file.txt
  sqlite3 s.db "explain select v from t where id = 2;" | head -9 >> file.txt
  sqlite3 s.db "explain query plan select v from t where id = 2;" >> file.txt
  printf '%s\n' "select sql, busy, run from sqlite_stmt;" | sqlite3 s.db >> file.txt
  printf '%s\n' ".limit variable_number" ".limit sql_length" | sqlite3 s.db >> file.txt
  sqlite3 --version >> file.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "five custom plans, then a generic one"
    run: cd /home/learner/lab/xq-t3 && test -s plans.txt && cat plans.txt
    expect: |
      compiled with no warnings
      6134|all
      PREPARE
       name | generic_plans | custom_plans 
      ------+---------------+--------------
       pc   |             0 |            5
      (1 row)
      
       name | generic_plans | custom_plans 
      ------+---------------+--------------
       pc   |             1 |            5
      (1 row)
      
       plan_cache_mode 
      -----------------
       auto
      (1 row)
      
       context | vartype |                  enumvals                   
      ---------+---------+---------------------------------------------
       user    | enum    | {auto,force_generic_plan,force_custom_plan}
      (1 row)
      
      PREPARE
      SET
                QUERY PLAN          
      ------------------------------
       Index Scan using t_pkey on t
         Index Cond: (id = $1)
      (2 rows)
      
      SET
                QUERY PLAN          
      ------------------------------
       Index Scan using t_pkey on t
         Index Cond: (id = 5)
      (2 rows)
      
       generic_plans | custom_plans 
      ---------------+--------------
                   1 |            1
      (1 row)
      
      PREPARE
      PREPARE
       prepared 
      ----------
              2
      (1 row)
      
      DEALLOCATE ALL
       prepared 
      ----------
              0
      (1 row)
      
      PREPARE
      DISCARD PLANS
       prepared 
      ----------
              1
      (1 row)
      
      DISCARD ALL
       prepared 
      ----------
              0
      (1 row)
      
      ERROR:  prepared statement "nosuch" does not exist
      ERROR:  prepared statement "dup" already exists
      ERROR:  prepared statement "nosuch" does not exist
  - name: "a driver that names statements for you"
    run: cd /home/learner/lab/xq-t3 && test -s driver.txt && cat driver.txt
    expect: |
      prepare_threshold 5
      prepared_max 100
      [('_pg3_0', 'select id, name from t where id = $1', False)]
      [(1,)]
      [('_pg3_0', False)]
  - name: "prepared statements in the other server"
    run: cd /home/learner/lab/xq-t3 && test -s other.txt && cat other.txt
    expect: |
      42
      +---------------------+-------+
      | Variable_name       | Value |
      +---------------------+-------+
      | Com_stmt_close      | 0     |
      | Com_stmt_execute    | 0     |
      | Com_stmt_prepare    | 0     |
      | Prepared_stmt_count | 0     |
      +---------------------+-------+
      +------+
      | n    |
      +------+
      |   42 |
      +------+
      +---------------------+-------+
      | Variable_name       | Value |
      +---------------------+-------+
      | Com_stmt_close      | 0     |
      | Com_stmt_execute    | 1     |
      | Com_stmt_prepare    | 1     |
      | Prepared_stmt_count | 1     |
      +---------------------+-------+
      +---------------------+-------+
      | Variable_name       | Value |
      +---------------------+-------+
      | Com_stmt_close      | 1     |
      | Com_stmt_execute    | 1     |
      | Com_stmt_prepare    | 1     |
      | Prepared_stmt_count | 0     |
      +---------------------+-------+
      16382
      Com_stmt_execute	0
      Com_stmt_close	0
      Com_stmt_fetch	0
      Com_stmt_prepare	0
      Com_stmt_reset	0
      Com_stmt_send_long_data	0
      Com_stmt_reprepare	0
      ERROR 1210 (HY000) at line 1: Incorrect arguments to EXECUTE
      ERROR 1243 (HY000) at line 1: Unknown prepared statement handler (nosuch) given to EXECUTE
      ERROR 1243 (HY000) at line 1: Unknown prepared statement handler (nosuch) given to DEALLOCATE PREPARE
      ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near ':name' at line 1
      7
  - name: "a bytecode program and four placeholders"
    run: cd /home/learner/lab/xq-t3 && test -s file.txt && cat file.txt
    expect: |
      20
      $id 2
      $c 4
      :a 2
      ?1 1
      @b 3
      1|2|3|4
      1
      0
      addr  opcode         p1    p2    p3    p4             p5  comment      
      ----  -------------  ----  ----  ----  -------------  --  -------------
      0     Init           0     7     0                    0   
      1     OpenRead       0     2     0     2              0   
      2     Integer        2     1     0                    0   
      3     SeekRowid      0     6     1                    0   
      4     Column         0     1     2                    0   
      5     ResultRow      2     1     0                    0   
      6     Halt           0     0     0                    0   
      QUERY PLAN
      `--SEARCH t USING INTEGER PRIMARY KEY (rowid=?)
      select sql, busy, run from sqlite_stmt;|1|1
           variable_number 250000
                sql_length 1000000000
      3.46.1 2024-08-13 09:16:08 c9c2ab54ba1f5f46360f1b4f35d849cd3f080e6fc2b6c60e91b16c63f69aalt1 (64-bit)
```
