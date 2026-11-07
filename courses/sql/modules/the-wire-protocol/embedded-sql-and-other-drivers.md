---
id: embedded-sql-and-other-drivers
title: "Embedded SQL and the other drivers"
objective: "Say what embedded SQL in C looks like, and where the drivers for other languages come from."
objectives:
  - "Compile an embedded-SQL program, read why C refuses it, and find what a preprocessor would have needed."
  - "Read the whole module's message types out of one header, including the four messages that share a byte."
  - "Tell apart a driver that calls libpq, one that writes the protocol itself, and one that links the engine."
  - "Run the same query from three languages inside the server, and prove none of them is a client."
---
Five lessons of this module have read the protocol, and every one of them read it
through the same program: a C file that calls libpq and prints what libpq saw. That was
the honest way to do it, because libpq is the reference implementation and its trace is
the protocol's own account of itself. It leaves one question open, and it is the question
anybody writing an application actually has: a program that is not C, talking to a server
that speaks version 3 - where does the thing in the middle come from?

There are only four answers, and this node has an example of each:

- **A preprocessor.** You write SQL inside your C, a tool rewrites it into library calls,
  and the result compiles. This is embedded SQL, it is in the standard, and it is the
  oldest answer. It is also the only one of the four that is not installed here, which is
  itself a reading.
- **A wrapper.** The driver loads libpq and calls it. Python's `psycopg` does this, and it
  will hand you the `PGconn` to prove it.
- **A reimplementation.** The driver writes the protocol's bytes itself and never links a
  client library at all. Python's `pymysql` does this for the other server engine, and it
  will print the packets.
- **No protocol at all.** The driver links the engine. Python's `sqlite3` module does
  this, which is what it means for a database to be a library.

And then there is the direction nobody thinks of first, which this node also has three of:
a language that runs *inside* the server, where the question of a driver does not arise
because there is no connection to make.

## The lab

A cluster of its own, on a port of its own, with its socket in the folder it works in, an
empty `log_line_prefix` so the log reproduces, and `log_statement = 'all'`, because the
last readings of the lesson are the server's own account of what each driver sent it.

```console runnable
$ rm -rf /home/learner/lab/esq; mkdir -p /home/learner/lab/esq; cd /home/learner/lab/esq && initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && printf '%s\n' "port = 6151" "unix_socket_directories = '/home/learner/lab/esq'" "listen_addresses = '127.0.0.1'" "log_line_prefix = ''" "log_statement = 'all'" "autovacuum = off" >> pgd/postgresql.conf && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && i=0; until pg_isready -q -h /home/learner/lab/esq -p 6151 || [ $i -ge 2000 ]; do i=$((i+1)); done; psql -w -X -h /home/learner/lab/esq -p 6151 -d postgres -Atc "select current_setting('port'), version() ~ 'PostgreSQL 18'"
6151|t
```

The port is the one asked for and the server is 18.

## The program

One Python file, three drivers. The modes come out of the comment at the top of it, which
is where every program in this module has kept its own list.

```console runnable
$ cd /home/learner/lab/esq && cp /var/tmp/dr.py /var/tmp/fn.sql /var/tmp/bad.sql /var/tmp/es.pgc . && grep -c "" dr.py && grep -E "^#   [a-z]" dr.py | sed "s/^#   //"
296
version
pqinfo     <conninfo>
pqtrace    <conninfo> <path>
pqclient   <conninfo> <path>
pqpipe     <conninfo> <path>
pqerror    <conninfo>
myinfo
mypacket
mymogrify
myerror
slinfo
sltrace
slprogress
slerror
dbapi
```

Two hundred and ninety-six lines, and the modes divide three ways: `pq*` for `psycopg`
against this cluster, `my*` for `pymysql` against the course MySQL server, `sl*` for the
`sqlite3` module against an in-memory database, and `dbapi` for the three of them at once.

The three modules and what each of them is a driver for:

```console runnable
$ cd /home/learner/lab/esq && python3 dr.py version
= psycopg 3.3.2
= pymysql 1.4.6
= sqlite3 module for SQLite 3.46.1
```

`psycopg` reports its own version; the `sqlite3` module reports the version of the engine
it is linked against, because the module has no interesting version of its own.

## Embedded SQL, which is not C

Here is the program the standard describes. It is a C file with SQL statements written
directly into it, each one introduced by `EXEC SQL` and terminated by a semicolon, and the
host variable `n` is referred to from the SQL as `:n`.

```console runnable
$ cd /home/learner/lab/esq && cat es.pgc
EXEC SQL INCLUDE sqlca;

EXEC SQL BEGIN DECLARE SECTION;
int n;
EXEC SQL END DECLARE SECTION;

int
main(void)
{
    EXEC SQL CONNECT TO postgres;
    EXEC SQL SELECT 1 INTO :n;
    EXEC SQL DISCONNECT;
    return n == 1 ? 0 : 1;
}
```

Four things in it are not C. `EXEC SQL INCLUDE sqlca` asks for the SQL communication area,
a struct the standard defines for the result of the last statement. The declare section
marks which C variables the SQL is allowed to see. `EXEC SQL CONNECT TO` makes a
connection without naming a library. And `:n` is a host variable reference, which C has no
syntax for at all.

So the compiler cannot read it, and says so:

```console runnable
$ cd /home/learner/lab/esq && LC_ALL=C gcc -c -x c es.pgc -o /dev/null 2>&1 | head -9
es.pgc:1:1: error: unknown type name 'EXEC'
    1 | EXEC SQL INCLUDE sqlca;
      | ^~~~
es.pgc:1:10: error: expected '=', ',', ';', 'asm' or '__attribute__' before 'INCLUDE'
    1 | EXEC SQL INCLUDE sqlca;
      |          ^~~~~~~
es.pgc:1:10: error: unknown type name 'INCLUDE'
es.pgc:3:1: error: unknown type name 'EXEC'
    3 | EXEC SQL BEGIN DECLARE SECTION;
```

`unknown type name 'EXEC'` is the compiler doing the only thing it can: at the start of a
declaration it expects a type, and `EXEC` is not one. The second error is the parser
recovering badly from the first. There is nothing wrong with the file - it is simply not C
yet. Something has to turn it into C first, and that something is `ecpg`.

## The preprocessor that is not here

```console runnable
$ cd /home/learner/lab/esq && command -v ecpg || echo "ecpg: not on the path"; ls "$(pg_config --bindir)" | grep -c ""; ls "$(pg_config --bindir)" | grep -E "^(psql|pg_config|postgres)$"
ecpg: not on the path
38
pg_config
postgres
psql
```

`ecpg` is not on the path, and the server's own `bindir` holds thirty-eight programs that
are. `psql` is there, `pg_config` is there, `postgres` itself is there. The preprocessor is
not.

Nor are the headers it would have needed:

```console runnable
$ cd /home/learner/lab/esq && for h in ecpglib.h sqlca.h ecpgtype.h pgtypes_date.h pgtypes_numeric.h libpq-fe.h; do printf "%s: " $h; test -f "$(pg_config --includedir)"/$h && echo present || echo absent; done
ecpglib.h: absent
sqlca.h: absent
ecpgtype.h: absent
pgtypes_date.h: absent
pgtypes_numeric.h: absent
libpq-fe.h: present
```

Five absent, one present. The names of the absent ones are a map of the interface: `sqlca.h`
is the communication area the program asked to include, `ecpglib.h` is the runtime the
rewritten C would call, `ecpgtype.h` is how it describes a host variable's type, and the
`pgtypes_*.h` pair is the set of C types it offers for SQL types that C has no equivalent
for - a date, a numeric, an interval. That last pair is the whole reason embedded SQL needs
a runtime library at all rather than just a rewriting step.

And the libraries:

```console runnable
$ cd /home/learner/lab/esq && ls "$(pg_config --libdir)" | grep -E "^lib(pq|ecpg|pgtypes)"
libpq-oauth.a
libpq.a
libpq.so
libpq.so.5
libpq.so.5.18
```

One client library, in four files: the shared object and its two symbolic links, the static
archive, and a small separate archive for OAuth. No `libecpg` and no `libpgtypes`. So on
this machine a C program can link the protocol, and cannot link the preprocessor's runtime,
because the runtime is not here.

## What the packaging says

The distribution splits Postgres into packages, and which ones are installed says what this
image is for.

```console runnable
$ cd /home/learner/lab/esq && dpkg -l 2>/dev/null | awk '/^ii  (libpq|postgresql|libecpg)/ {print $2, $3}'
libpq-dev 18.6-0ubuntu0.26.04.1
libpq5:arm64 18.6-0ubuntu0.26.04.1
postgresql 18+290ubuntu1
postgresql-18 18.6-0ubuntu0.26.04.1
postgresql-18-jit 18.6-0ubuntu0.26.04.1
postgresql-client-18 18.6-0ubuntu0.26.04.1
postgresql-client-common 290ubuntu1
postgresql-common 290ubuntu1
postgresql-plperl-18 18.6-0ubuntu0.26.04.1
postgresql-plpython3-18 18.6-0ubuntu0.26.04.1
postgresql-pltcl-18 18.6-0ubuntu0.26.04.1
postgresql-server-dev-18 18.6-0ubuntu0.26.04.1
```

Twelve packages. The client library and its headers, the server and its three procedural
languages, the JIT module, the common tooling, and the server development package. Nothing
named `ecpg`: in this distribution the preprocessor and its runtime are separate packages
that nobody has installed, and the reason is that almost nobody uses them. Embedded SQL is
in the lesson because it is in the standard and because a program written in 1994 may still
be in production, not because you would start there today.

Which package owns the library, and what the development package put on disk:

```console runnable
$ cd /home/learner/lab/esq && dpkg -S "$(pg_config --libdir)/libpq.so.5" 2>/dev/null; dpkg -L libpq-dev 2>/dev/null | grep -c ""; dpkg -L libpq-dev 2>/dev/null | grep -E "\.(h|so|a)$" | sed "s|/usr/include/postgresql/||" | tr "\n" " "; echo
libpq5:arm64: /usr/lib/aarch64-linux-gnu/libpq.so.5
40
internal/c.h internal/fe-auth-sasl.h internal/libpq/pqcomm.h internal/libpq/protocol.h internal/libpq-int.h internal/port.h internal/postgres_fe.h internal/pqexpbuffer.h libpq/libpq-fs.h libpq-events.h libpq-fe.h pg_config.h pg_config_manual.h pg_config_os.h postgres_ext.h /usr/lib/aarch64-linux-gnu/libpq-oauth.a /usr/lib/aarch64-linux-gnu/libpq.a /usr/lib/aarch64-linux-gnu/libpq.so 
```

`libpq5` owns the shared object; `libpq-dev` owns forty files, of which fifteen are headers
and three are link-time libraries. Read the header list: `libpq-fe.h` is the one every
program in this module included, and under `internal/` there are seven more that the
package ships without promising anything about. One of them is `libpq/protocol.h`, and it
is worth the next section.

The server side of the same question:

```console runnable
$ cd /home/learner/lab/esq && dpkg -L postgresql-server-dev-18 2>/dev/null | grep -c ""; dpkg -L postgresql-server-dev-18 2>/dev/null | grep -c "\.h$"; grep -c "^extern" "$(pg_config --includedir)"/libpq-fe.h; grep -c "^extern" "$(pg_config --includedir-server)"/executor/spi.h
977
902
188
67
```

Nine hundred and seventy-seven files, nine hundred and two of them headers: that is the
whole server's internal interface, which is what a C extension compiles against. And the
two numbers at the end are the two interfaces side by side - a hundred and eighty-eight
`extern` declarations in the client header, sixty-seven in the server's `spi.h`. The second
of those is where this lesson ends up.

## The module, in one header

```console runnable
$ cd /home/learner/lab/esq && H=/usr/include/postgresql/internal/libpq/protocol.h; grep -c "" $H; grep -c "^#define PqMsg_" $H
89
40
```

Eighty-nine lines, forty definitions. Every message type this module has traced is one of
them, and the file is organised by who may send it.

```console runnable
$ cd /home/learner/lab/esq && H=/usr/include/postgresql/internal/libpq/protocol.h; awk '/codes sent by the frontend/,/codes sent by the backend/' $H | grep '^#define PqMsg_' | expand -t 4; echo "frontend defines: $(awk '/codes sent by the frontend/,/codes sent by the backend/' $H | grep -c '^#define PqMsg_')"; echo "distinct bytes: $(awk '/codes sent by the frontend/,/codes sent by the backend/' $H | awk '/^#define PqMsg_/ {print $3}' | sort -u | grep -c .)"
#define PqMsg_Bind                  'B'
#define PqMsg_Close                 'C'
#define PqMsg_Describe              'D'
#define PqMsg_Execute               'E'
#define PqMsg_FunctionCall          'F'
#define PqMsg_Flush                 'H'
#define PqMsg_Parse                 'P'
#define PqMsg_Query                 'Q'
#define PqMsg_Sync                  'S'
#define PqMsg_Terminate             'X'
#define PqMsg_CopyFail              'f'
#define PqMsg_GSSResponse           'p'
#define PqMsg_PasswordMessage       'p'
#define PqMsg_SASLInitialResponse   'p'
#define PqMsg_SASLResponse          'p'
frontend defines: 15
distinct bytes: 12
```

Fifteen definitions and twelve distinct bytes. Every one of them has appeared in this
module: `Query` from the first lesson, `Parse` and `Bind` and `Describe` and `Execute` and
`Sync` from the second, `CopyFail` from the third, `Flush` from the fifth, `Close` from the
second, `Terminate` from the first. `FunctionCall` is the one the module never used - it is
the old fast-path interface for calling a function by object id, which nothing recommends
any more.

```console runnable
$ cd /home/learner/lab/esq && H=/usr/include/postgresql/internal/libpq/protocol.h; awk '/codes sent by the backend/,/sent by both the frontend/' $H | grep '^#define PqMsg_' | expand -t 4; echo "backend defines: $(awk '/codes sent by the backend/,/sent by both the frontend/' $H | grep -c '^#define PqMsg_')"; echo "distinct bytes: $(awk '/codes sent by the backend/,/sent by both the frontend/' $H | awk '/^#define PqMsg_/ {print $3}' | sort -u | grep -c .)"
#define PqMsg_ParseComplete         '1'
#define PqMsg_BindComplete          '2'
#define PqMsg_CloseComplete         '3'
#define PqMsg_NotificationResponse  'A'
#define PqMsg_CommandComplete       'C'
#define PqMsg_DataRow               'D'
#define PqMsg_ErrorResponse         'E'
#define PqMsg_CopyInResponse        'G'
#define PqMsg_CopyOutResponse       'H'
#define PqMsg_EmptyQueryResponse    'I'
#define PqMsg_BackendKeyData        'K'
#define PqMsg_NoticeResponse        'N'
#define PqMsg_AuthenticationRequest 'R'
#define PqMsg_ParameterStatus       'S'
#define PqMsg_RowDescription        'T'
#define PqMsg_FunctionCallResponse  'V'
#define PqMsg_CopyBothResponse      'W'
#define PqMsg_ReadyForQuery         'Z'
#define PqMsg_NoData                'n'
#define PqMsg_PortalSuspended       's'
#define PqMsg_ParameterDescription  't'
#define PqMsg_NegotiateProtocolVersion 'v'
backend defines: 22
distinct bytes: 22
```

Twenty-two definitions and twenty-two distinct bytes. `NoticeResponse` and
`NotificationResponse` were the previous lesson; `ParameterStatus` and `BackendKeyData` and
`AuthenticationRequest` and `ReadyForQuery` were the first; `CopyInResponse` and
`CopyOutResponse` and `CopyBothResponse` were the third; `PortalSuspended` is the one the
module could never produce, because libpq never sends a row limit.

```console runnable
$ cd /home/learner/lab/esq && H=/usr/include/postgresql/internal/libpq/protocol.h; awk '/sent by both the frontend/,/sent by parallel workers/' $H | grep '^#define PqMsg_' | expand -t 4; grep '^#define PqMsg_Progress' $H | expand -t 4
#define PqMsg_CopyDone              'c'
#define PqMsg_CopyData              'd'
#define PqMsg_Progress              'P'
```

Two bytes either side may send, which is the copy subprotocol of the third lesson, and one
more that is not on a client connection at all: parallel workers send progress to their
leader down the same framing, which is why it is in this file and why it may reuse `'P'`.

## The one byte that is ambiguous

```console runnable
$ cd /home/learner/lab/esq && H=/usr/include/postgresql/internal/libpq/protocol.h; grep '^#define PqMsg_' $H | awk '{print $3}' | sort | uniq -c | awk '$1 > 1 {print $1, $2}'; grep "^#define PqMsg_" $H | grep "'p'" | expand -t 4
2 'C'
2 'D'
2 'E'
2 'H'
2 'P'
2 'S'
4 'p'
#define PqMsg_GSSResponse           'p'
#define PqMsg_PasswordMessage       'p'
#define PqMsg_SASLInitialResponse   'p'
#define PqMsg_SASLResponse          'p'
```

Six bytes are defined twice, and five of those six are harmless: `'C'` is `Close` from the
client and `CommandComplete` from the server, `'D'` is `Describe` and `DataRow`, `'E'` is
`Execute` and `ErrorResponse`, `'H'` is `Flush` and `CopyOutResponse`, `'S'` is `Sync` and
`ParameterStatus`. The direction settles it: a reader always knows which side wrote the
byte it is looking at, so the two namespaces are independent and the protocol gets to use
the alphabet twice.

`'p'` is the exception, and the four definitions that share it are the four
authentication responses. All four travel from client to server, so direction does not
separate them. Nothing in the message says which one it is. What separates them is the
state the connection is in: the server knows what it asked for, so it knows what the
answer must be. That is why the SCRAM exchange in the first lesson of this module showed
four messages whose type byte was identical, and it is why a client that loses track of
the authentication state cannot recover by reading harder.

The codes the server asks with are in the same file:

```console runnable
$ cd /home/learner/lab/esq && grep "^#define AUTH_REQ_" /usr/include/postgresql/internal/libpq/protocol.h | expand -t 4
#define AUTH_REQ_OK         0   /* User is authenticated  */
#define AUTH_REQ_KRB4       1   /* Kerberos V4. Not supported any more. */
#define AUTH_REQ_KRB5       2   /* Kerberos V5. Not supported any more. */
#define AUTH_REQ_PASSWORD   3   /* Password */
#define AUTH_REQ_CRYPT      4   /* crypt password. Not supported any more. */
#define AUTH_REQ_MD5        5   /* md5 password */
#define AUTH_REQ_GSS        7   /* GSSAPI without wrap() */
#define AUTH_REQ_GSS_CONT   8   /* Continue GSS exchanges */
#define AUTH_REQ_SSPI       9   /* SSPI negotiate without wrap() */
#define AUTH_REQ_SASL      10   /* Begin SASL authentication */
#define AUTH_REQ_SASL_CONT 11   /* Continue SASL authentication */
#define AUTH_REQ_SASL_FIN  12   /* Final SASL message */
#define AUTH_REQ_MAX       AUTH_REQ_SASL_FIN    /* maximum AUTH_REQ_* value */
```

Thirteen definitions for twelve codes, since the last is the maximum rather than a code.
Four of them say "not supported any more" - Kerberos 4 and 5, the old `crypt` password, and
the gap at 6 where a credentials mechanism used to be. Three are the SASL exchange of the
first lesson: begin, continue, final. `AUTH_REQ_OK` is 0, which is the one the module never
printed, because libpq's trace does not render `AuthenticationOk` and the only evidence of
it was the parameter statuses that followed.
## Where psycopg comes from

That is the C side. Now the second answer: a driver that loads the client library and
calls it. Python's `psycopg` will tell you so itself.

```console runnable
$ cd /home/learner/lab/esq && python3 dr.py pqinfo "host=127.0.0.1 port=6151 dbname=postgres user=learner application_name=lab"
= psycopg.pq.__impl__ python
= the module that implements it: /usr/lib/python3/dist-packages/psycopg/pq/pq_ctypes.py
= ctypes.util.find_library('pq') libpq.so.5
= psycopg.pq.version() 180006
= psycopg.pq.__build_version__ 180006
= the connection object exposes PGconn
=   protocol_version 3
=   server_version 180006
=   socket is a real descriptor: yes
=   transaction_status 0
=   parameter_status client_encoding UTF8
=   parameter_status server_encoding UTF8
=   parameter_status application_name lab
```

Read the first three lines. `psycopg.pq.__impl__` is `python`, the module behind it is
`pq_ctypes.py`, and `ctypes.util.find_library('pq')` found `libpq.so.5` - the same file
`dpkg -S` said belongs to `libpq5`, the same one every C program in this module linked.
So this driver is Python code that calls the library through `ctypes`: no C of its own,
no protocol of its own.

The versions prove it from the other side. `psycopg.pq.version()` is 180006, which is the
*runtime* version - what the loaded library reports. `__build_version__` is also 180006,
which is the version the bindings were generated against. Those two being the same is the
happy case; a driver that was built against 16 and loaded 18 would show two different
numbers, and that is exactly the comparison a driver does to decide whether a function
exists.

Then the connection object hands over a `PGconn`, and every reading on it is a libpq
function from the fourth lesson of this module: `protocol_version` is 3,
`server_version` is 180006, the socket is a real file descriptor,
`transaction_status` is 0 which is idle, and three parameter statuses come straight out of
what the server volunteered during the handshake - including the `application_name` this
program set in its connection string. That is not an imitation of libpq's interface. It
is libpq's interface, reached from Python.

## Three implementations, one library

The `python` in `__impl__` is one of three, and the module says so in its own comments:

```console runnable
$ cd /home/learner/lab/esq && grep -nE "^    # (The best|Second best|Pure Python)|^            from " /usr/lib/python3/dist-packages/psycopg/pq/__init__.py
74:    # The best implementation: fast but requires the system libpq installed
77:            from psycopg_c import pq as module  # type: ignore
81:    # Second best implementation: fast and stand-alone
84:            from psycopg_binary import pq as module  # type: ignore
88:    # Pure Python implementation, slow and requires the system libpq installed.
91:            from . import pq_ctypes as module  # type: ignore[assignment]
```

Three branches, tried in order, and the comments are the whole design. The first is
`psycopg_c`, a compiled extension: fast, and it needs the system `libpq` installed. The
second is `psycopg_binary`, which is the same compiled extension shipped with a copy of
`libpq` inside it: fast and stand-alone, which is what you get from a wheel on a machine
with no Postgres packages. The third is `pq_ctypes`, the pure-Python one: slow, and it
still needs the system `libpq`.

Which one is here:

```console runnable
$ cd /home/learner/lab/esq && for m in psycopg_c psycopg_binary; do printf "%s: " $m; python3 -c "import $m" 2>/dev/null && echo present || echo absent; done; ls /usr/lib/python3/dist-packages/psycopg/pq/ | grep -v __pycache__
psycopg_c: absent
psycopg_binary: absent
__init__.py
_debug.py
_enums.py
_pq_ctypes.py
_pq_ctypes.pyi
abc.py
misc.py
pq_ctypes.py
```

Both compiled implementations are absent, so this node is running the third branch. The
directory is six Python files and a type stub - no shared object anywhere - which is the
same evidence from the filesystem.

Note what is *not* among the three: an implementation that speaks the protocol in Python.
All three call libpq. The choice is only how the call is made, and that is a deliberate
decision by the driver's author: version 3 of the protocol is stable and documented, but
SCRAM, TLS, GSSAPI, the service file, the password file, failover and `target_session_attrs`
are all libpq behaviour that a reimplementation would have to write again.

## A libpq trace, from Python

Because the driver *is* libpq, it can turn on libpq's trace - the same trace the five C
programs of this module printed, with the same two flags.

```console runnable
$ cd /home/learner/lab/esq && python3 dr.py pqtrace "host=127.0.0.1 port=6151 dbname=postgres user=learner application_name=lab" tr.txt && cat tr.txt
= rows [(7,)]
= cursor class Cursor
= the trace is in tr.txt
F	10	Query	 "BEGIN"
B	10	CommandComplete	 "BEGIN"
B	5	ReadyForQuery	 T
F	31	Parse	 "" "select $1::int as n" 1 NNNN
F	22	Bind	 "" "" 1 1 1 2 '\x00\x07' 1 0
F	6	Describe	 P ""
F	9	Execute	 "" 0
F	4	Sync
B	4	ParseComplete
B	4	BindComplete
B	26	RowDescription	 1 "n" NNNN 0 NNNN 4 -1 0
B	11	DataRow	 1 1 '7'
B	13	CommandComplete	 "SELECT 1"
B	5	ReadyForQuery	 T
```

Fourteen lines, and every one of them is a message this module has already read. The
`BEGIN` goes out as a simple `Query`, because psycopg opens a transaction on the first
statement by default. Then the statement itself is the extended query protocol: `Parse`
with the SQL as the driver rewrote it, `Bind` with one parameter, `Describe` for the
portal, `Execute` with a row limit of 0, `Sync`.

Look at what the `Parse` carries: `"select $1::int as n"`. The program wrote `%s`, and
the driver turned it into `$1`. And look at the `Bind`: the parameter went out as two
bytes, `'\x00\x07'`, with a format code of 1 - the binary format of the fourth lesson, not
the characters `7`. That is a choice the driver made for an `int`, and it is the reason
psycopg's placeholder is not string substitution.

```console runnable
$ cd /home/learner/lab/esq && echo "lines $(grep -c . tr.txt)"; echo "F $(grep -c '^F' tr.txt)"; echo "B $(grep -c '^B' tr.txt)"; for m in Query Parse Bind Describe Execute Sync; do echo "$m $(awk -F'\t' -v m=$m '$3 == m' tr.txt | grep -c .)"; done
lines 14
F 6
B 8
Query 1
Parse 1
Bind 1
Describe 1
Execute 1
Sync 1
```

Six frontend messages and eight backend, with exactly one each of `Query`, `Parse`,
`Bind`, `Describe`, `Execute` and `Sync`. This is the second lesson's census, produced by
a Python program that never saw a byte.

## The same statement, bound in the client

The driver has a second cursor class that does the substitution in the client instead, and
the trace tells them apart with no ambiguity at all.

```console runnable
$ cd /home/learner/lab/esq && python3 dr.py pqclient "host=127.0.0.1 port=6151 dbname=postgres user=learner application_name=lab" trc.txt && cat trc.txt
= rows [(7,)]
= cursor class ClientCursor
= mogrify select 7::int as n
= the trace is in trc.txt
F	10	Query	 "BEGIN"
B	10	CommandComplete	 "BEGIN"
B	5	ReadyForQuery	 T
F	23	Query	 "select 7::int as n"
B	26	RowDescription	 1 "n" NNNN 0 NNNN 4 -1 0
B	11	DataRow	 1 1 '7'
B	13	CommandComplete	 "SELECT 1"
B	5	ReadyForQuery	 T
```

`ClientCursor` mogrifies - that is the name the interface uses for building the final SQL -
and the statement it produced is `select 7::int as n` with the 7 already in it. The trace
has no `Parse` and no `Bind`: the statement went out as a simple `Query`, because once the
parameter is in the text there is nothing left to send separately.

```console runnable
$ cd /home/learner/lab/esq && for f in tr.txt trc.txt; do echo "$f: $(grep -c '' $f) lines, $(grep -c '	Query	' $f) Query, $(grep -c '	Parse	' $f) Parse, $(grep -c '	Bind	' $f) Bind"; done
tr.txt: 14 lines, 1 Query, 1 Parse, 1 Bind
trc.txt: 8 lines, 2 Query, 0 Parse, 0 Bind
```

Fourteen lines against eight, one `Query` against two, and one `Parse` and one `Bind`
against none. Same Python, same result, two different protocols. Which one a driver uses
is a per-cursor decision here, and the reason the second exists at all is that some
statements cannot be parameterized - a table name, a `LIMIT` in some older servers, a
`COPY` - and some proxies in front of a server do not support the extended protocol.

## A pipeline from Python

The fifth lesson of this module measured what pipeline mode saves. Here is the same thing
from the driver, in three lines of Python.

```console runnable
$ cd /home/learner/lab/esq && python3 dr.py pqpipe "host=127.0.0.1 port=6151 dbname=postgres user=learner application_name=lab" trp.txt && cat trp.txt
= pipeline status while inside: see the trace
= the trace is in trp.txt
F	26	Parse	 "" "select $1::int" 1 NNNN
F	22	Bind	 "" "" 1 1 1 2 '\x00\x01' 1 0
F	6	Describe	 P ""
F	9	Execute	 "" 0
F	26	Parse	 "" "select $1::int" 1 NNNN
F	22	Bind	 "" "" 1 1 1 2 '\x00\x02' 1 0
F	6	Describe	 P ""
F	9	Execute	 "" 0
F	26	Parse	 "" "select $1::int" 1 NNNN
F	22	Bind	 "" "" 1 1 1 2 '\x00\x03' 1 0
F	6	Describe	 P ""
F	9	Execute	 "" 0
F	4	Sync
F	4	Flush
B	4	ParseComplete
B	4	BindComplete
B	29	RowDescription	 1 "int4" NNNN 0 NNNN 4 -1 0
B	11	DataRow	 1 1 '1'
B	13	CommandComplete	 "SELECT 1"
B	4	ParseComplete
B	4	BindComplete
B	29	RowDescription	 1 "int4" NNNN 0 NNNN 4 -1 0
B	11	DataRow	 1 1 '2'
B	13	CommandComplete	 "SELECT 1"
B	4	ParseComplete
B	4	BindComplete
B	29	RowDescription	 1 "int4" NNNN 0 NNNN 4 -1 0
B	11	DataRow	 1 1 '3'
B	13	CommandComplete	 "SELECT 1"
B	5	ReadyForQuery	 I
```

Twelve consecutive frontend messages, then `Sync`, then `Flush`, and only then the first
backend line. Three statements went out before any answer came back, which is the whole of
what pipeline mode is.

```console runnable
$ cd /home/learner/lab/esq && echo "lines $(grep -c . trp.txt)"; echo "F $(grep -c '^F' trp.txt)"; for m in Parse Bind Execute Sync Flush ReadyForQuery; do echo "$m $(awk -F'\t' -v m=$m '$3 == m' trp.txt | grep -c .)"; done
lines 30
F 14
Parse 3
Bind 3
Execute 3
Sync 1
Flush 1
ReadyForQuery 1
```

Fourteen frontend messages: three `Parse`, three `Bind`, three `Describe`, three `Execute`,
one `Sync`, one `Flush`. One `ReadyForQuery` at the end, and its transaction status is `I`
for idle, because this program never opened a transaction. The driver exposes pipeline mode
as a context manager, and `with c.pipeline():` is doing exactly what `PQenterPipelineMode`
and `PQpipelineSync` did in C.

## What the server logged for the three runs

```console runnable
$ cd /home/learner/lab/esq && grep -E "^LOG:  (statement|execute)" lab.log | sort | uniq -c | sed "s/^ *//"
3 LOG:  execute <unnamed>: select $1::int
1 LOG:  execute <unnamed>: select $1::int as n
2 LOG:  statement: BEGIN
1 LOG:  statement: select 7::int as n
1 LOG:  statement: select current_setting('port'), version() ~ 'PostgreSQL 18'
```

Four lines, and the split is the protocol's. Three `execute <unnamed>` lines for
`select $1::int` are the pipeline's three statements; one more for `select $1::int as n`
is the ordinary parameterized run. Two `statement: BEGIN` lines are the two runs that
opened a transaction. And one `statement: select 7::int as n` is the client-side cursor -
logged with the 7 in it, because by the time the server saw it, the 7 was in it.

So the log can tell you which cursor class a driver used, and it cannot tell you which
driver it was.

## Where pymysql comes from

The third answer: a driver that writes the protocol itself. For the other server engine,
the Python driver in this node does exactly that.

```console runnable
$ cd /home/learner/lab/esq && python3 dr.py myinfo
= pymysql file /usr/lib/python3/dist-packages/pymysql/__init__.py
= paramstyle pyformat, apilevel 2.0, threadsafety 1
= server_version 8.4.11-0ubuntu0.26.04.1
= protocol_version 10
= client_flag has PROTOCOL_41: True
= select version() 8.4.11-0ubuntu0.26.04.1
```

A DB-API driver like the first one - `pyformat` placeholders, API level 2.0 - and it
reports the server's version as 8.4 and the protocol version as 10. That 10 is the number
the fourth lesson of this module read out of the other engine's own client: its protocol
version has not changed since 2001, and the capability negotiation happens in a flags
bitmask instead, of which `PROTOCOL_41` is one bit.

```console runnable
$ cd /home/learner/lab/esq && ls /usr/lib/python3/dist-packages/pymysql/ | grep -v __pycache__; find /usr/lib/python3/dist-packages/pymysql -name "*.so" | grep -c "" 
__init__.py
_auth.py
charset.py
connections.py
constants
converters.py
cursors.py
err.py
optionfile.py
protocol.py
times.py
0
```

Eleven modules, one package of constants, and **no shared objects at all**. There is
nothing here to link. Compare the first driver, which needed `libpq.so.5` on disk before it
could do anything.

So where do the bytes come from?

```console runnable
$ cd /home/learner/lab/esq && grep -c "struct.pack\|struct.unpack" /usr/lib/python3/dist-packages/pymysql/connections.py /usr/lib/python3/dist-packages/pymysql/protocol.py
/usr/lib/python3/dist-packages/pymysql/connections.py:13
/usr/lib/python3/dist-packages/pymysql/protocol.py:4
```

`struct.pack` and `struct.unpack`, seventeen times across two files. That is the Python
standard library's byte-layout function, and it is the whole of this driver's protocol
layer. `connections.py` holds thirteen of them - the handshake, the command packets, the
packet header - and `protocol.py` the other four.

## The packets it writes itself

The driver has a debug flag, and turning it on after the connection is made prints every
packet it reads.

```console runnable
$ cd /home/learner/lab/esq && python3 dr.py mypacket 2>&1 | grep -E "^packet length|^[0-9A-F]{2} |^DEBUG|^= " 
packet length: 18
0E 00 00 00 03 73 65 6C 65 63 74 20 37 20 61 73  .....select 7 as
20 6E                                             n
packet length: 1
01                                               .
packet length: 23
03 64 65 66 00 00 00 01 6E 00 0C 3F 00 02 00 00  .def....n..?....
00 08 81 00 00 00 00                             .......
DEBUG: field=<class 'pymysql.protocol.FieldDescriptorPacket'> b''.''.'n', type=8, flags=81, converter=<class 'int'>
packet length: 5
FE 00 00 00 00                                   .....
packet length: 2
01 37                                            .7
DEBUG: DATA =  7
packet length: 5
FE 00 00 00 00                                   .....
= rows (7,)
```

Read the first one. `packet length: 18`, and the bytes begin `0E 00 00 00 03`. That is the
engine's packet header: three bytes of payload length (`0E 00 00` is 14, little-endian)
and one byte of sequence number (`00`), then the payload, whose first byte `03` is the
command type for a query. The rest is the statement in ASCII, and the hex dump's right
column spells it out: `select 7 as n`.

Then the reply, as four more packets. A one-byte packet holding `01`, which is the column
count. A twenty-three-byte field packet beginning `03 64 65 66`, which is a
length-prefixed `def` - the catalog name, as a length-encoded string, and the driver's own
`DEBUG` line parses it out for us: the field is called `n`, its type is 8, its flags are
`0x81`, and the converter chosen for it is Python's `int`. A five-byte packet beginning
`FE`, which is the end-of-fields marker. A two-byte packet `01 37`, which is a
length-prefixed `7` - the value, as a string, one byte long. And one more `FE` to end the
rows.

Compare the shape with this server's: there the row description is a `RowDescription`
message with five fields per column, here it is a field packet with a length-prefixed
string per piece of metadata. There the value came back as four binary bytes when asked;
here it came back as the character `7`. Two protocols, the same job, and the only reason
this one is readable in a hex dump is that someone wrote the `struct.pack` calls that
produce it.

## The same placeholder, the other way

```console runnable
$ cd /home/learner/lab/esq && python3 dr.py mymogrify
= mogrify select 7 as n, 'o\'brien' as t
```

The driver interpolated. `select 7 as n, 'o\'brien' as t` is the complete statement with
both values already in it, the quote in the name escaped by the driver's own escaping
function. That is not a cursor class you opt into, as it was with the first driver: it is
what this driver always does, because the protocol it speaks has no `Bind` message to put
a parameter in.

Which means the `%s` in `pymysql` and the `%s` in `psycopg` look identical and are not the
same thing at all. One is a request to send a parameter; the other is a request to build a
string. Both are safe against injection when you pass the values as arguments, and only
one of them is still safe if you build the string yourself first.

```console runnable
$ cd /home/learner/lab/esq && ldd "$(command -v mysql)" | grep -c mysqlclient; for c in mysql_config mariadb_config; do printf "%s: " $c; command -v $c > /dev/null && echo present || echo absent; done
0
mysql_config: absent
mariadb_config: absent
```

And the proof that this driver needs nothing installed: the engine's own `mysql` client
does not link a client library by that name in this image at all, and neither
configuration program is on the path - the two things you would need to compile a C
program against it. The Python driver works anyway, because it has no C to compile.

## Where the sqlite3 module comes from

The fourth answer: no protocol, because there is nothing to talk to.

```console runnable
$ cd /home/learner/lab/esq && python3 dr.py slinfo
= sqlite3.sqlite_version 3.46.1
= the module that implements it: /usr/lib/python3.14/lib-dynload/_sqlite3.cpython-314-aarch64-linux-gnu.so
= paramstyle qmark, apilevel 2.0, threadsafety 3
= complete_statement('select 1;') True
= complete_statement('select 1') False
= a connection object is Connection
= it has no socket attribute: True
= qmark [(1,)]
= named [(2,)]
```

`qmark` placeholders rather than `pyformat`, which is the DB-API's other spelling, and
`threadsafety 3` where the first driver said 2 and the second said 1. Those numbers are the
standard's: 1 means threads may share the module, 2 means they may share a connection, 3
means they may share a cursor.

Then the two readings that matter. `complete_statement` answers whether a string is a
finished statement - `'select 1;'` yes, `'select 1'` no - which is a function no
client-server driver has, because it is the question a shell asks before deciding whether
to send. It exists here because the engine is linked in and its tokenizer is right there.

And the connection object **has no socket attribute**. The first driver handed over a file
descriptor. There is nothing to hand over here.

```console runnable
$ cd /home/learner/lab/esq && ldd /usr/lib/python3.14/lib-dynload/_sqlite3.cpython-314-aarch64-linux-gnu.so | grep -E "sqlite|libc\.so" | sed -E "s/ \(0x[0-9a-f]+\)//"
	libsqlite3.so.0 => /usr/lib/aarch64-linux-gnu/libsqlite3.so.0
	libc.so.6 => /usr/lib/aarch64-linux-gnu/libc.so.6
```

A C extension in the standard library's dynamic-load directory, linked against
`libsqlite3.so.0` and libc. So this is the same arrangement as the engine's own shell,
which the third lesson of this module read: a program with the database inside its own
address space. The difference between the shell and your program is not a difference in
kind.

## A trace with no protocol in it

This engine has a trace too, and what it traces is the answer to the whole lesson.

```console runnable
$ cd /home/learner/lab/esq && python3 dr.py sltrace
traced: create table t (i int)
traced: BEGIN 
traced: insert into t values (7)
traced: select i from t where i = 7
= rows [(7,)]
= and once the callback is off, nothing is printed
= rows [(7,)]
```

Four lines, and every one of them is **SQL**, not a message. The callback is handed the
statement the library is about to run, after parameter expansion - which is why the fourth
line reads `select i from t where i = 7` although the program passed the 7 as a parameter.
And there is a `BEGIN` in there that the program never wrote, exactly as psycopg sent one,
because this library also opens a transaction on the first write.

So all three drivers can show you what they are doing, and the unit differs: libpq traces
*messages*, `pymysql` dumps *packets*, and this one reports *statements*. The unit is the
interface.

## The progress handler, again

```console runnable
$ cd /home/learner/lab/esq && python3 dr.py slprogress
= count 2000
= progress callbacks 34
```

Thirty-four callbacks for one statement, at one callback per thousand virtual-machine
instructions. That is the same thirty-four the previous lesson got from the engine's shell
with `.progress 1000`, which is the point: the shell's dot-command is a thin wrapper over
the function this Python program just registered. In the previous lesson it was the only
place where the thing deciding whether to stop lived in the same process as the thing being
stopped. Here it is the same function, called from Python.

## One standard, three vocabularies

All three drivers implement the same specification, and it is worth seeing how much of
their agreement is real.

```console runnable
$ cd /home/learner/lab/esq && python3 dr.py dbapi
= psycopg  paramstyle pyformat apilevel 2.0 threadsafety 2
= pymysql  paramstyle pyformat apilevel 2.0 threadsafety 1
= sqlite3  paramstyle qmark    apilevel 2.0 threadsafety 3
= psycopg  has 10 of the standard's 10 exception names
= pymysql  has 10 of the standard's 10 exception names
= sqlite3  has 10 of the standard's 10 exception names
```

Three drivers, three paramstyles, the same API level, three different thread-safety
levels - and all three implement all ten of the standard's exception names. So the
*shape* is shared: `Error`, `DatabaseError`, `IntegrityError` and the rest of the
hierarchy exist in all three, and a program can catch `IntegrityError` without knowing
which engine it is talking to.

What is not shared is everything inside the exception. The same unique-key violation,
three times:

```console runnable
$ cd /home/learner/lab/esq && python3 dr.py pqerror "host=127.0.0.1 port=6151 dbname=postgres user=learner application_name=lab"
= exception class UniqueViolation
=   it is a psycopg.IntegrityError: True
=   it is a psycopg.Error: True
=   sqlstate 23505
=   first line duplicate key value violates unique constraint "u_pkey"
```

```console runnable
$ cd /home/learner/lab/esq && python3 dr.py myerror
= exception class IntegrityError
=   it is a pymysql.IntegrityError: True
=   it is a pymysql.Error: True
=   args (1062, "Duplicate entry '1' for key 'u.PRIMARY'")
```

```console runnable
$ cd /home/learner/lab/esq && python3 dr.py slerror
= exception class IntegrityError
=   it is a sqlite3.IntegrityError: True
=   it is a sqlite3.Error: True
=   args ('UNIQUE constraint failed: u.id',)
=   sqlite_errorname SQLITE_CONSTRAINT_PRIMARYKEY
```

Read the three together. All three raise something that is an `IntegrityError` and an
`Error`, so the catch works. After that:

- The first gives a more specific class, `UniqueViolation`, and an sqlstate of `23505` -
  the five-character code from the eleventh section of the libpq lesson, which is the only
  part of a Postgres error that is a contract.
- The second gives `args` of `(1062, "Duplicate entry '1' for key 'u.PRIMARY'")`. A
  number, not a code: 1062 is that engine's own error number, and it has no relation to
  23505 or to anything in the standard.
- The third gives `args` of a message alone, and then a separate attribute,
  `sqlite_errorname`, holding `SQLITE_CONSTRAINT_PRIMARYKEY` - a symbolic name from that
  library's own list, which is more specific than either of the others and shares a
  namespace with neither.

Which is the honest state of the DB-API: it standardises the class hierarchy and the
connect-cursor-execute-fetch shape, and nothing about what went wrong. A program that
wants to know *why* a constraint failed has to speak the engine's own vocabulary, and that
is why portable code catches the base classes and engine-specific code reads the codes.
## The other direction: a language inside the server

Everything so far has been a program outside the server, reaching in. There is a direction
nobody thinks of first, and this cluster already has one of them installed.

```console runnable
$ cd /home/learner/lab/esq && psql -w -X -h /home/learner/lab/esq -p 6151 -d postgres -c "select lanname, lanpltrusted, lanplcallfoid::regprocedure as call_handler from pg_language order by oid"
 lanname  | lanpltrusted |      call_handler      
----------+--------------+------------------------
 internal | f            | -
 c        | f            | -
 sql      | t            | -
 plpgsql  | t            | plpgsql_call_handler()
(4 rows)
```

Four languages, and the columns say what each one is. `internal` and `c` are not
procedural languages at all - they are how the server describes a function that is built in
or that lives in a shared object, and both have no call handler because there is nothing to
dispatch to. `sql` is the language of a function whose body is SQL. And `plpgsql` is the
first real one: it is *trusted*, and it has a call handler, `plpgsql_call_handler()`, which
is a C function in a shared object that the server calls with the function's body and
arguments.

Trusted is the word to hold on to. It means an unprivileged role may create functions in
that language, because the language cannot reach outside the server.

What else could be installed:

```console runnable
$ cd /home/learner/lab/esq && psql -w -X -h /home/learner/lab/esq -p 6151 -d postgres -c "select name, default_version, comment from pg_available_extensions where name like 'pl%' order by name"
    name    | default_version |                  comment                  
------------+-----------------+-------------------------------------------
 plperl     | 1.0             | PL/Perl procedural language
 plperlu    | 1.0             | PL/PerlU untrusted procedural language
 plpgsql    | 1.0             | PL/pgSQL procedural language
 plpython3u | 1.0             | PL/Python3U untrusted procedural language
 pltcl      | 1.0             | PL/Tcl procedural language
 pltclu     | 1.0             | PL/TclU untrusted procedural language
(6 rows)
```

Six, and they come in pairs: `plperl` and `plperlu`, `pltcl` and `pltclu`. The `u` is
untrusted, and the comments say so. `plpython3u` has no trusted twin at all, because
Python's sandboxing was never considered good enough for one.

## Five extensions and seven functions

```console runnable
$ cd /home/learner/lab/esq && cat fn.sql
create extension plpython3u;
create extension plperl;
create extension plperlu;
create extension pltcl;
create extension pltclu;

create function py_rows() returns int language plpython3u as $fn$
r = plpy.execute("select 1 as a union all select 2 as a")
return len(r)
$fn$;

create function py_ver() returns text language plpython3u as $fn$
import sys
return sys.version.split()[0]
$fn$;

create function pl_rows() returns int language plperl as $fn$
my $r = spi_exec_query("select 1 union all select 2");
return $r->{processed};
$fn$;

create function pl_ver() returns text language plperl as $fn$
return $];
$fn$;

create function tcl_rows() returns int language pltcl as $fn$
set n [spi_exec "select 1 union all select 2"]
return $n
$fn$;

create function tcl_ver() returns text language pltcl as $fn$
return [info patchlevel]
$fn$;

create function plu_os() returns text language plperlu as $fn$
return $^O;
$fn$;
```

Five `create extension` lines and seven functions. Three of them run the same query -
`select 1 union all select 2` - through each language's own interface to the server:
`plpy.execute` in Python, `spi_exec_query` in Perl, `spi_exec` in Tcl. Three report the
version of the runtime they are running in. And one, in untrusted Perl, asks the operating
system what it is.

```console runnable
$ cd /home/learner/lab/esq && psql -w -X -h /home/learner/lab/esq -p 6151 -d postgres -f fn.sql
CREATE EXTENSION
CREATE EXTENSION
CREATE EXTENSION
CREATE EXTENSION
CREATE EXTENSION
CREATE FUNCTION
CREATE FUNCTION
CREATE FUNCTION
CREATE FUNCTION
CREATE FUNCTION
CREATE FUNCTION
CREATE FUNCTION
```

```console runnable
$ cd /home/learner/lab/esq && psql -w -X -h /home/learner/lab/esq -p 6151 -d postgres -c "select lanname, lanpltrusted, lanplcallfoid::regprocedure as call_handler from pg_language order by oid"
  lanname   | lanpltrusted |       call_handler       
------------+--------------+--------------------------
 internal   | f            | -
 c          | f            | -
 sql        | t            | -
 plpgsql    | t            | plpgsql_call_handler()
 plpython3u | f            | plpython3_call_handler()
 plperl     | t            | plperl_call_handler()
 plperlu    | f            | plperlu_call_handler()
 pltcl      | t            | pltcl_call_handler()
 pltclu     | f            | pltclu_call_handler()
(9 rows)
```

Nine languages now, and the `lanpltrusted` column is the reading: `plperl` and `pltcl` are
trusted, `plperlu`, `pltclu` and `plpython3u` are not. Each has its own call handler, and
`plperl` and `plperlu` have *different* handlers although they are the same interpreter -
because the trusted one has to install the restrictions before it runs anything, and the
untrusted one does not.

## The same two rows, three ways

```console runnable
$ cd /home/learner/lab/esq && psql -w -X -h /home/learner/lab/esq -p 6151 -d postgres -c "select py_rows(), pl_rows(), tcl_rows()"
 py_rows | pl_rows | tcl_rows 
---------+---------+----------
       2 |       2 |        2
(1 row)
```

Two, two, two. The same query, run three times from inside the server, through three
different languages' interfaces.

```console runnable
$ cd /home/learner/lab/esq && psql -w -X -h /home/learner/lab/esq -p 6151 -d postgres -c "select py_ver() as python, pl_ver() as perl, tcl_ver() as tcl, plu_os() as untrusted_perl_os"
 python |   perl   |  tcl   | untrusted_perl_os 
--------+----------+--------+-------------------
 3.14.4 | 5.040001 | 8.6.17 | linux
(1 row)
```

Python 3.14.4, Perl 5.040001, Tcl 8.6.17 - the real runtimes, reporting their own versions
from inside the server process. And the untrusted Perl answers `linux`, which is Perl's
`$^O`: the operating system the server is running on. A trusted language could not have
answered that question.

## None of them is a client

Here is the claim the whole lesson has been building to, and it is one line of `ldd`.

```console runnable
$ cd /home/learner/lab/esq && for f in plpgsql plperl plpython3 pltcl; do echo "--- $f.so"; ldd "$(pg_config --pkglibdir)/$f.so" | grep -vE "linux-vdso|ld-linux" | sed -E "s/ \(0x[0-9a-f]+\)//" | head -3; done; ldd "$(pg_config --pkglibdir)"/plperl.so "$(pg_config --pkglibdir)"/plpython3.so "$(pg_config --pkglibdir)"/pltcl.so | grep -c libpq
--- plpgsql.so
	libc.so.6 => /usr/lib/aarch64-linux-gnu/libc.so.6
--- plperl.so
	libperl.so.5.40 => /usr/lib/aarch64-linux-gnu/libperl.so.5.40
	libc.so.6 => /usr/lib/aarch64-linux-gnu/libc.so.6
	libm.so.6 => /usr/lib/aarch64-linux-gnu/libm.so.6
--- plpython3.so
	libpython3.14.so.1.0 => /usr/lib/aarch64-linux-gnu/libpython3.14.so.1.0
	libc.so.6 => /usr/lib/aarch64-linux-gnu/libc.so.6
	libm.so.6 => /usr/lib/aarch64-linux-gnu/libm.so.6
--- pltcl.so
	libtcl8.6.so => /usr/lib/aarch64-linux-gnu/libtcl8.6.so
	libc.so.6 => /usr/lib/aarch64-linux-gnu/libc.so.6
	libz.so.1 => /usr/lib/aarch64-linux-gnu/libz.so.1
0
```

`plpgsql.so` links libc and nothing else. `plperl.so` links `libperl.so.5.40`.
`plpython3.so` links `libpython3.14.so.1.0`. `pltcl.so` links `libtcl8.6.so`. Each one is
the interpreter, loaded into the server process.

And the count at the end: **zero** of the three mentions `libpq`.

That is the whole difference. A driver links the client library and opens a socket; a
procedural language links an interpreter and is already inside. When `plpy.execute` runs a
query, nothing is framed, nothing is written to a socket, and nothing is parsed back out of
a byte stream. It calls a C function:

```console runnable
$ cd /home/learner/lab/esq && grep -nE "^extern .*SPI_(connect|execute|finish|getvalue)\(" "$(pg_config --includedir-server)"/executor/spi.h
108:extern int	SPI_connect(void);
110:extern int	SPI_finish(void);
111:extern int	SPI_execute(const char *src, bool read_only, long tcount);
161:extern char *SPI_getvalue(HeapTuple tuple, TupleDesc tupdesc, int fnumber);
```

The server programming interface, four declarations out of the sixty-seven: `SPI_connect`
to begin, `SPI_execute` with the SQL and a read-only flag and a row count,
`SPI_getvalue` to pull a value out of a returned tuple, `SPI_finish` to end. `plpy.execute`
is a thin Python wrapper over `SPI_execute`, `spi_exec_query` is a thin Perl one, `spi_exec`
is a thin Tcl one. Three languages, one C function, no protocol.

```console runnable
$ cd /home/learner/lab/esq && for c in python3 perl tclsh; do printf "%s: " $c; command -v $c || echo absent; done; ls /usr/lib/aarch64-linux-gnu/ | grep -E "^libtcl8|^libperl\.so\.5\.40$|^libpython3.14.so.1.0$"
python3: /usr/bin/python3
perl: /usr/bin/perl
tclsh: absent
libperl.so.5.40
libpython3.14.so.1.0
libtcl8.6.so
libtcl8.6.so.0
```

And the last piece of evidence: `python3` and `perl` are on the path as programs, and
`tclsh` is **not** - although `libtcl8.6.so` is right there on disk. The library is
installed because `pltcl.so` needs it; the shell is not, because nothing does. Which is the
cleanest possible statement of what a procedural language is: the interpreter is a library
the server loads, and whether you can also run it from a terminal is beside the point.

## What a trusted language will not do

```console runnable
$ cd /home/learner/lab/esq && psql -w -X -h /home/learner/lab/esq -p 6151 -d postgres -v ON_ERROR_STOP=0 -f bad.sql; psql -w -X -h /home/learner/lab/esq -p 6151 -d postgres -tAc "select count(*) from pg_proc where proname = 'pl_open'"
psql:bad.sql:4: ERROR:  'open' trapped by operation mask at line 2.
CONTEXT:  compilation of PL/Perl function "pl_open"
0
```

Refused, and read where it was refused: `'open' trapped by operation mask`, with a
`CONTEXT` line saying `compilation of PL/Perl function "pl_open"`. The function was never
created - `pg_proc` has no row for it - so this is not a runtime check that fires when the
function is called. The trusted interpreter has an operation mask that removes the
dangerous opcodes, and `open` is one of them, so the body would not even compile.

That is what trusted means, concretely, and it is why `plperl` may be used by an
unprivileged role while `plperlu` needs a superuser. The untrusted one is the same
interpreter with the mask off, which is how `plu_os()` could read `$^O` two sections ago.

## What the server logged for the languages

```console runnable
$ cd /home/learner/lab/esq && grep -c "" lab.log; grep -c "^LOG:  statement:" lab.log; grep -c "^LOG:  execute" lab.log; grep -c "^LOG:  statement: select 1 union all select 2" lab.log; grep -c "select 1 union all select 2" lab.log; grep -o "create function [a-z_]*" lab.log | sort -u | tr "\n" " "; echo
73
29
4
0
2
create function pl_open create function pl_rows create function pl_ver create function plu_os create function py_rows create function py_ver create function tcl_rows create function tcl_ver 
```

Seventy-three lines, twenty-nine statements, four executes - and then the number the whole
section rests on. `select 1 union all select 2` ran three times, from three languages
inside the server, and the count of **statement** log lines for it is **zero**. The two
lines that mention it are the `create function` bodies, where it is just text inside a
string, and the eight function names are there to show which statements those were.

So a query from inside the server is not a statement the server logged, because it never
arrived as one. It was never a `Query` message and never a `Parse`: it went straight into
the executor through `SPI_execute`. Set `log_statement = 'all'` on a system that does all
its work in `plpgsql` and the log will tell you almost nothing about what ran - which is a
real operational surprise, and the reason `log_min_duration_statement` and
`pg_stat_statements` exist as separate mechanisms.

## The three engines side by side

This server has one client library, and four different ways to reach it: a preprocessor
that rewrites SQL embedded in C into calls on it, a driver that loads it and calls it, a
driver that could reimplement it but does not, and a procedural language that does not use
it at all because it runs inside the server.

The other server engine has a client library too, but the driver in this node ignores it
and writes the protocol's packets with `struct.pack` - which is practical there because the
protocol has not changed since 2001 and its authentication is simpler. It also has
procedural code inside the server, as stored procedures in its own SQL dialect, but no
mechanism for loading another language's interpreter into the server process.

The file-based engine has no client library and no protocol, so for it the question has no
content: every program that uses it links the engine, and the shell is just another such
program. What corresponds to a procedural language there is a function you register from
your own process, which the engine then calls - the progress handler of two sections ago is
exactly that.

What is the same is the thing being decided in all three: **where the boundary between your
code and the engine falls, and what has to be serialized across it**. Put the boundary at
a socket and you need a protocol, a framing library and a driver, and every value crosses
as bytes. Put it at a function call in the same process and you need none of those, and a
value crosses as a pointer. Embedded SQL, a wrapper driver, a reimplemented driver, a
procedural language, and a linked-in engine are five points on that one axis, and each of
them buys less serialization at the cost of less separation.

## Clearing up

```console runnable
$ cd /home/learner/lab/esq && pg_ctl -D pgd -m fast stop > /dev/null 2>&1; cd /home/learner/lab && rm -rf esq && ls -A /home/learner/lab | wc -l && ps -eo args | grep -c "[p]ostgres -D /var/lib/postgresql/18/main" && ps -eo args | grep -c "[p]ostgres"
0
1
9
```

The lab folder is gone, and the course cluster is the only thing still running.

```quiz
id: q-es-gcc-refused
question: A C file holding `EXEC SQL SELECT 1 INTO :n;` was handed to gcc, which reported `unknown type name 'EXEC'`. What does that error tell you about embedded SQL?
options:
  - text: That an embedded-SQL file is not C until a preprocessor has rewritten it, because `EXEC SQL` and `:n` are syntax the C grammar has no rule for
    correct: true
    explain: At the start of a declaration the compiler expects a type name, and `EXEC` is not one, so it reports the only thing it can. Nothing is wrong with the file - `ecpg` is what turns it into C that calls a runtime library, and the compile step comes after that.
  - text: That the file is missing an include, and `EXEC` is a macro defined in one of the headers
    why: No header defines it, and no header could - a macro cannot introduce a statement form that spans a semicolon and carries a host-variable reference. The rewriting is a separate program, not a macro expansion.
  - text: That embedded SQL needs a C++ compiler rather than a C one
    why: The same file fails the same way in either language. Neither grammar has `EXEC SQL`.
  - text: That the file has to be linked against the client library before it will compile
    why: Linking happens after compilation and cannot change what the parser accepts. The compiler never got as far as needing a symbol.
```
```quiz
id: q-es-psycopg-impl
question: A Python driver reported `psycopg.pq.__impl__` as `python`, with `find_library('pq')` answering `libpq.so.5` and `pq_ctypes.py` as the implementing module. Where does this driver's version-3 protocol come from?
options:
  - text: From libpq, which the driver loads through `ctypes` and calls rather than framing any messages of its own
    correct: true
    explain: The implementation named `python` is the pure-Python one, and pure here means no compiled extension - not no C library. It still needs `libpq.so.5` on disk, which is why the module's own comment says it requires the system libpq installed, and why the connection hands over a real `PGconn`.
  - text: From Python code in the driver that writes version-3 messages with the `struct` module
    why: That is the other driver in the same node, for the other engine. All three of this driver's implementations call libpq, and none of them speaks the protocol - the choice between them is only how the call is made.
  - text: From a compiled extension shipped inside the driver's wheel
    why: That is the implementation named `binary`, which bundles its own copy of libpq. Here it was absent, and `__impl__` would have read `binary` rather than `python`.
  - text: From the server, which sends the driver a description of the protocol during the handshake
    why: The handshake carries authentication requests, parameter statuses and a backend key. There is no mechanism by which a server describes its own wire format to a client.
```
```quiz
id: q-es-pymysql-source
question: A driver for the other server engine had eleven Python modules, no shared object anywhere in its package, and seventeen `struct.pack` or `struct.unpack` calls across two files. What follows?
options:
  - text: That this driver reimplements the engine's protocol in Python and links no client library at all
    correct: true
    explain: With no shared object there is nothing compiled to call, and `struct` is the standard library's byte-layout function - so the packet headers and command bytes are built in Python. The engine's own `mysql` client in the same node links no library by that name either, and both of its configuration programs are absent, so a C program could not be compiled against it here. The Python driver works anyway.
  - text: That it loads the engine's client library through `ctypes`, as the other driver does
    why: A `ctypes` driver would need the library present, and would have no reason to pack packet headers itself. The seventeen `struct` calls are the protocol layer.
  - text: That the seventeen `struct` calls are for converting column values, not for framing
    why: Thirteen of them are in the connections module, which is where the handshake and the command packets live. The debug output shows the three-byte length and one-byte sequence number of each packet, which is what those calls produce.
  - text: That it cannot connect without the engine's own client installed
    why: Nothing of the engine's client is required. That is the point of a reimplementation, and it is why this driver installs from a wheel with no system dependency.
```
```quiz
id: q-es-two-placeholders
question: Both Python drivers report a paramstyle of `pyformat`, so both take `%s`. What is different about what each one does with it?
options:
  - text: The Postgres driver turns it into `$1` and sends the value as a `Bind` parameter, while the other driver escapes the value and builds the final SQL text
    correct: true
    explain: The trace proves the first - the `Parse` carried `select $1::int as n` and the `Bind` carried two binary bytes. The second driver's own mogrify output was the complete statement with the value already in it and a quote escaped by hand, because its protocol has no `Bind` message to put a parameter in.
  - text: Nothing is different - both build the final SQL text in the client
    why: The first driver has a separate cursor class for that, and choosing it changes the trace from one `Query`, one `Parse` and one `Bind` to two `Query` messages and no `Parse` at all. Its default cursor parameterizes.
  - text: Nothing is different - both send the value separately from the statement
    why: The other engine's protocol has one command packet carrying one complete statement. There is nowhere to put a parameter, which is why that driver interpolates.
  - text: The other driver sends the values in a second packet after the statement
    why: The packet dump shows one command packet holding the whole statement and then the reply. No second packet goes out.
```
```quiz
id: q-es-p-byte
question: In `protocol.h`, six message bytes are defined twice and one of those, `'p'`, is defined four times. Why is the first group harmless and the second not?
options:
  - text: Because the five doubled bytes are one frontend message and one backend message each, so direction separates them, while all four `'p'` messages travel from the client and only the connection's authentication state tells them apart
    correct: true
    explain: A reader always knows which side wrote the byte it is looking at, so the two directions are independent namespaces and the alphabet gets used twice. The four `'p'` definitions are `GSSResponse`, `PasswordMessage`, `SASLInitialResponse` and `SASLResponse`, all frontend, all identical on the wire. The server knows which one it is because it knows what it asked for.
  - text: Because the four `'p'` messages carry no length prefix, so a reader cannot find their boundaries
    why: Every message in version 3 carries a four-byte length. Finding the boundary is never the problem - knowing what is inside it is.
  - text: Because the five doubled bytes are distinguished by their length, and the `'p'` messages all have the same length
    why: Length is not used to disambiguate any of them, and the four authentication responses have different lengths from each other anyway. Direction does the work for the five.
  - text: Because `'p'` is also used by the backend, for a sixth collision the file does not mark
    why: The file lists twenty-two backend definitions over twenty-two distinct bytes, so no backend byte is reused, and `'p'` is not among them.
```
```quiz
id: q-es-no-socket
question: The standard library's SQLite driver reported no socket attribute on its connection object, and its C extension linked `libsqlite3.so.0`. What is the consequence for the rest of this module?
options:
  - text: That none of the module applies to it, because the engine is in the program's own address space and there is no connection for a protocol to exist on
    correct: true
    explain: A driver for a server frames statements into messages and parses answers back out of a byte stream. Here a statement is a C function call and a value is a pointer, so there is nothing to frame. The same arrangement holds for that engine's own shell, which is why the shell and an application are not different in kind.
  - text: That it uses a unix-domain socket, which the driver simply does not expose as an attribute
    why: There is no server process to connect to. The database is a file the library reads and writes directly.
  - text: That the protocol exists but is internal to the shared object
    why: A protocol is what two processes agree on. One process calling a function in a library it has loaded has nothing to agree with.
  - text: That it has a protocol only when the database file is on a network filesystem
    why: A network filesystem changes how the bytes of the file are fetched, not what the library does with them. There is still no second process running the SQL.
```
```quiz
id: q-es-spi-log
question: Three functions in three procedural languages ran `select 1 union all select 2` from inside the server, with `log_statement` set to `all`. The log held zero statement lines for that query. Why?
options:
  - text: Because a query run through the server programming interface never arrives as a protocol message, so there is no statement for the server to log as one
    correct: true
    explain: The three calls `plpy.execute`, `spi_exec_query` and `spi_exec` are thin wrappers over `SPI_execute`, a C function in the server. The query goes straight into the executor - it was never a `Query` message and never a `Parse` - and `log_statement` logs what arrived on a connection. The two lines that do mention the query are the `create function` bodies, where it is text inside a string.
  - text: Because the three functions were created but the log was written before they ran
    why: The log was read after all three ran, and the `create function` lines that mention the query text are in the same file.
  - text: Because `log_statement` set to `all` excludes queries in procedural code by design, and a different value would include them
    why: There is no value that would. The setting logs statements the server received, and this one was never received.
  - text: Because the three languages cache the query after the first execution
    why: Caching would change how many times it ran, not whether any of them was logged. The count of statement lines was zero, not one.
```
```quiz
id: q-es-trusted
question: A PL/Perl function whose body called `open` was refused with `'open' trapped by operation mask`, in a `CONTEXT` line naming the compilation of the function, and `pg_proc` held no row for it. What does that establish about a trusted language?
options:
  - text: That the restriction is applied by the interpreter when the body is compiled, so a trusted language refuses the dangerous operation before the function can even be created
    correct: true
    explain: The `CONTEXT` line says compilation, and the function does not exist afterwards, so this is not a check that fires when something is called. The trusted interpreter runs with an operation mask that removes those opcodes. It is why an unprivileged role may create functions in `plperl` and needs a superuser for `plperlu` - and why the two have different call handlers although they are the same interpreter.
  - text: That the server checks the function body for forbidden words before handing it to the interpreter
    why: The server has no idea what Perl means. The error text and the opcode name come from the interpreter, which is the only thing that could produce them.
  - text: That the function was created and would have failed when called
    why: The count from `pg_proc` was zero. Nothing was created.
  - text: That the operation mask can be turned off with a setting on the trusted language
    why: The untrusted variant is how you get the mask off, and installing it is a separate extension that an unprivileged role may not use. There is no setting.
```
```quiz
id: q-es-three-errors
question: The same duplicate-key violation raised an `IntegrityError` in all three drivers, with the first reporting sqlstate `23505`, the second reporting a number 1062, and the third reporting `SQLITE_CONSTRAINT_PRIMARYKEY`. What does the DB-API actually standardise here?
options:
  - text: The exception hierarchy and the connect-cursor-execute-fetch shape, and nothing about what went wrong
    correct: true
    explain: All three implement all ten of the standard's exception names, so catching `IntegrityError` works against any of them without knowing the engine. Past that the vocabularies share no namespace - a five-character sqlstate, an engine-specific integer and a symbolic constant - so code that wants to know which constraint failed has to speak the engine's own language.
  - text: The error codes, which all three report in the same form
    why: One is a string of five characters defined by the standard, one is an integer defined by that engine, and one is a symbolic name defined by that library. No two of them could be compared.
  - text: Nothing - the three drivers have no interface in common
    why: Paramstyles differ and thread-safety levels differ, but the exception hierarchy, the connection and cursor objects and the execute-and-fetch sequence are shared, which is what makes portable code possible at all.
  - text: The exception messages, which all describe a duplicate key
    why: The three messages name different things - a constraint, a key in a table, and a column - and a message is the one part of an error that is translated and rewritten between versions.
```

## What to remember

- A program that is not C reaches a version-3 server one of four ways, and this node has
  an example of each. A preprocessor rewrites SQL embedded in C into library calls. A
  wrapper driver loads the client library and calls it. A reimplementation writes the
  protocol's bytes itself. Or there is no connection at all, because the code runs inside
  the server.
- Embedded SQL is not C. `EXEC SQL` and `:n` have no rule in the C grammar, so gcc reports
  `unknown type name 'EXEC'` and stops. `ecpg` is what turns such a file into C, and
  neither it nor its five headers nor its runtime library is installed here - which is the
  honest state of a part of the standard that almost nobody starts from today.
- `psycopg` is the second kind. Its `__impl__` reads `python`, which means no compiled
  extension rather than no C library - it still loads `libpq.so.5` through `ctypes`, and
  hands you a real `PGconn` whose `protocol_version`, `server_version`, socket, transaction
  status and parameter statuses are the libpq functions of the fourth lesson of this module.
  All three of its implementations call libpq; none of them speaks the protocol.
- Because the driver is libpq, it can print libpq's trace. The default cursor sends `Parse`,
  `Bind`, `Describe`, `Execute` and `Sync`, with `%s` rewritten to `$1` and an integer
  parameter sent as binary bytes. Its client-side cursor class sends one simple `Query` with
  the value already in the text, and `with c.pipeline():` sends twelve frontend messages
  before reading anything. Three protocols, one driver, same Python.
- `pymysql` is the third kind. Eleven Python modules, no shared object, seventeen
  `struct.pack` and `struct.unpack` calls, and a debug mode that prints each packet's
  three-byte length and one-byte sequence number. Nothing of the engine's own client needs
  to be installed, and in this node nothing of it is.
- Both drivers report a paramstyle of `pyformat`, and `%s` means two different things. One
  sends the value as a `Bind` parameter; the other escapes it and builds the final SQL,
  because its protocol has one command packet with nowhere to put a parameter.
- The DB-API standardises the exception hierarchy and the connect-cursor-execute-fetch
  shape, and nothing about what went wrong. All three drivers have all ten exception names,
  and the same duplicate key reports sqlstate `23505`, the integer 1062, and
  `SQLITE_CONSTRAINT_PRIMARYKEY`. Catch the base classes for portable code; read the codes
  for engine-specific code.
- `protocol.h` is the whole module in eighty-nine lines - forty `PqMsg_` definitions, fifteen
  frontend over twelve distinct bytes, twenty-two backend over twenty-two, two either side
  may send, one for parallel workers. Six bytes are defined twice and direction separates
  five of them harmlessly. `'p'` is defined four times for four frontend authentication
  responses, and only the connection's state tells those apart.
- The standard library's SQLite driver links the engine and has no socket attribute at all,
  so none of this module applies to it. Its trace reports statements rather than messages,
  and its progress handler is the same function the shell's dot-command wraps.
- A procedural language is the fourth kind, and the proof is one `ldd`. `plperl.so` links
  `libperl`, `plpython3.so` links `libpython3`, `pltcl.so` links `libtcl`, and none of the
  three mentions `libpq`. A query from one of them goes through `SPI_execute`, which is why
  three such queries produced zero statement lines in a log with `log_statement` set to
  `all`.
- Trusted means the interpreter refuses the dangerous operation when the body is compiled.
  A PL/Perl function calling `open` is rejected with `'open' trapped by operation mask` and
  is never created, which is why an unprivileged role may use `plperl` and needs a superuser
  for `plperlu` - and why the two have different call handlers although they are one
  interpreter.
- The one axis behind all of it is where the boundary between your code and the engine
  falls, and what has to be serialized across it. At a socket you need a protocol, a framing
  library and a driver, and every value crosses as bytes. At a function call in the same
  process you need none of them, and a value crosses as a pointer.

## Practical tasks

```task
id: p-es-embedded-sql-and-the-header
title: "Embedded SQL, and the header"
folder: /home/learner/lab/es-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/es-t1
  cd /home/learner/lab/es-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f pgc.txt pkg.txt proto.txt bytes.txt fe.txt be.txt bo.txt
  cat > es.pgc <<'XEOF'
  EXEC SQL INCLUDE sqlca;
  EXEC SQL BEGIN DECLARE SECTION;
  int n;
  EXEC SQL END DECLARE SECTION;
  int
  main(void)
  {
      EXEC SQL CONNECT TO postgres;
      EXEC SQL SELECT 1 INTO :n;
      EXEC SQL DISCONNECT;
      return n == 1 ? 0 : 1;
  }
  XEOF
goal: |
  Try to compile embedded SQL, find out what is missing, and read the whole module out of
  one header.
  
  Write four files in this folder.
  
  In `pgc.txt`: the embedded-SQL program, the errors gcc gives it, whether `ecpg` is on the
  path, how many programs the server's `bindir` holds and which three of them are `psql`,
  `pg_config` and `postgres`, then which of six headers are present, then the client
  libraries on disk.
  
  In `pkg.txt`: the installed packages whose names begin with `libpq`, `postgresql` or
  `libecpg`; which package owns `libpq.so.5`; how many files `libpq-dev` installed and which
  of them are headers or libraries; how many files and headers the server development
  package installed; and the count of `extern` declarations in the client header and in the
  server's `spi.h`.
  
  In `proto.txt`: the line count and the count of `PqMsg_` definitions in
  `internal/libpq/protocol.h`, then the frontend definitions with their count and their
  count of distinct bytes, then the same for the backend, then the definitions either side
  may send and the one for parallel workers.
  
  In `bytes.txt`: every byte that is defined more than once with how many times, then the
  definitions that share `'p'`, then the count of `AUTH_REQ_` definitions and all of them.
hints:
  - 'Run gcc as `LC_ALL=C gcc` so its quotes come out as plain ASCII.'
  - 'The sections of the header are separated by comments, so an `awk` range between two of those comments is one direction of the protocol.'
  - 'The byte each definition expands to is the third field of the line, so `sort` and `uniq -c` over that field finds the collisions.'
  - 'The header lives under `/usr/include/postgresql/internal/`, which `dpkg -L libpq-dev` will show you.'
solution: |
  cd /home/learner/lab/es-t1
  cat es.pgc >> pgc.txt
  LC_ALL=C gcc -c -x c es.pgc -o /dev/null >> pgc.txt 2>&1
  command -v ecpg >> pgc.txt 2>&1 || echo "ecpg: not on the path" >> pgc.txt
  ls "$(pg_config --bindir)" | grep -c "" >> pgc.txt
  ls "$(pg_config --bindir)" | grep -E '^(psql|pg_config|postgres)$' >> pgc.txt
  for h in ecpglib.h sqlca.h ecpgtype.h pgtypes_date.h pgtypes_numeric.h libpq-fe.h; do printf "%s: " "$h" >> pgc.txt; test -f "$(pg_config --includedir)/$h" && echo present >> pgc.txt || echo absent >> pgc.txt; done
  ls "$(pg_config --libdir)" | grep -E '^lib(pq|ecpg|pgtypes)' >> pgc.txt
  dpkg -l 2>/dev/null | awk '/^ii  (libpq|postgresql|libecpg)/ {print $2, $3}' >> pkg.txt
  dpkg -S "$(pg_config --libdir)/libpq.so.5" 2>/dev/null >> pkg.txt
  dpkg -L libpq-dev 2>/dev/null | grep -c "" >> pkg.txt
  dpkg -L libpq-dev 2>/dev/null | grep -E '\.(h|so|a)$' | sed "s|/usr/include/postgresql/||" | tr "\n" " " >> pkg.txt
  echo >> pkg.txt
  dpkg -L postgresql-server-dev-18 2>/dev/null | grep -c "" >> pkg.txt
  dpkg -L postgresql-server-dev-18 2>/dev/null | grep -c '\.h$' >> pkg.txt
  grep -c "^extern" "$(pg_config --includedir)/libpq-fe.h" >> pkg.txt
  grep -c "^extern" "$(pg_config --includedir-server)/executor/spi.h" >> pkg.txt
  H=/usr/include/postgresql/internal/libpq/protocol.h
  grep -c "" "$H" >> proto.txt
  grep -c "^#define PqMsg_" "$H" >> proto.txt
  awk '/codes sent by the frontend/,/codes sent by the backend/' "$H" | grep '^#define PqMsg_' > fe.txt
  awk '/codes sent by the backend/,/sent by both the frontend/' "$H" | grep '^#define PqMsg_' > be.txt
  awk '/sent by both the frontend/,/sent by parallel workers/' "$H" | grep '^#define PqMsg_' > bo.txt
  expand -t 4 fe.txt >> proto.txt
  echo "frontend defines: $(grep -c . fe.txt)" >> proto.txt
  echo "distinct bytes: $(awk '{print $3}' fe.txt | sort -u | grep -c .)" >> proto.txt
  expand -t 4 be.txt >> proto.txt
  echo "backend defines: $(grep -c . be.txt)" >> proto.txt
  echo "distinct bytes: $(awk '{print $3}' be.txt | sort -u | grep -c .)" >> proto.txt
  expand -t 4 bo.txt >> proto.txt
  grep '^#define PqMsg_Progress' "$H" | expand -t 4 >> proto.txt
  grep '^#define PqMsg_' "$H" | awk '{print $3}' | sort | uniq -c | awk '$1 > 1 {print $1, $2}' >> bytes.txt
  grep "^#define PqMsg_" "$H" | grep "'p'" | expand -t 4 >> bytes.txt
  grep -c "^#define AUTH_REQ_" "$H" >> bytes.txt
  grep "^#define AUTH_REQ_" "$H" | expand -t 4 >> bytes.txt
checks:
  - name: "the program that is not C"
    run: cd /home/learner/lab/es-t1 && test -s pgc.txt && cat pgc.txt
    expect: |
      EXEC SQL INCLUDE sqlca;
      EXEC SQL BEGIN DECLARE SECTION;
      int n;
      EXEC SQL END DECLARE SECTION;
      int
      main(void)
      {
          EXEC SQL CONNECT TO postgres;
          EXEC SQL SELECT 1 INTO :n;
          EXEC SQL DISCONNECT;
          return n == 1 ? 0 : 1;
      }
      es.pgc:1:1: error: unknown type name 'EXEC'
          1 | EXEC SQL INCLUDE sqlca;
            | ^~~~
      es.pgc:1:10: error: expected '=', ',', ';', 'asm' or '__attribute__' before 'INCLUDE'
          1 | EXEC SQL INCLUDE sqlca;
            |          ^~~~~~~
      es.pgc:1:10: error: unknown type name 'INCLUDE'
      es.pgc:2:1: error: unknown type name 'EXEC'
          2 | EXEC SQL BEGIN DECLARE SECTION;
            | ^~~~
      es.pgc:2:10: error: expected '=', ',', ';', 'asm' or '__attribute__' before 'BEGIN'
          2 | EXEC SQL BEGIN DECLARE SECTION;
            |          ^~~~~
      es.pgc:2:10: error: unknown type name 'BEGIN'
      es.pgc:4:1: error: unknown type name 'EXEC'
          4 | EXEC SQL END DECLARE SECTION;
            | ^~~~
      es.pgc:4:10: error: expected '=', ',', ';', 'asm' or '__attribute__' before 'END'
          4 | EXEC SQL END DECLARE SECTION;
            |          ^~~
      es.pgc:4:10: error: unknown type name 'END'
      es.pgc: In function 'main':
      es.pgc:8:5: error: unknown type name 'EXEC'
          8 |     EXEC SQL CONNECT TO postgres;
            |     ^~~~
      es.pgc:8:14: error: expected '=', ',', ';', 'asm' or '__attribute__' before 'CONNECT'
          8 |     EXEC SQL CONNECT TO postgres;
            |              ^~~~~~~
      es.pgc:9:5: error: unknown type name 'EXEC'
          9 |     EXEC SQL SELECT 1 INTO :n;
            |     ^~~~
      es.pgc:9:14: error: expected '=', ',', ';', 'asm' or '__attribute__' before 'SELECT'
          9 |     EXEC SQL SELECT 1 INTO :n;
            |              ^~~~~~
      es.pgc:10:5: error: unknown type name 'EXEC'
         10 |     EXEC SQL DISCONNECT;
            |     ^~~~
      es.pgc:10:14: error: expected '=', ',', ';', 'asm' or '__attribute__' before 'DISCONNECT'
         10 |     EXEC SQL DISCONNECT;
            |              ^~~~~~~~~~
      ecpg: not on the path
      38
      pg_config
      postgres
      psql
      ecpglib.h: absent
      sqlca.h: absent
      ecpgtype.h: absent
      pgtypes_date.h: absent
      pgtypes_numeric.h: absent
      libpq-fe.h: present
      libpq-oauth.a
      libpq.a
      libpq.so
      libpq.so.5
      libpq.so.5.18
  - name: "what the packaging says"
    run: cd /home/learner/lab/es-t1 && test -s pkg.txt && cat pkg.txt
    expect: |
      libpq-dev 18.6-0ubuntu0.26.04.1
      libpq5:arm64 18.6-0ubuntu0.26.04.1
      postgresql 18+290ubuntu1
      postgresql-18 18.6-0ubuntu0.26.04.1
      postgresql-18-jit 18.6-0ubuntu0.26.04.1
      postgresql-client-18 18.6-0ubuntu0.26.04.1
      postgresql-client-common 290ubuntu1
      postgresql-common 290ubuntu1
      postgresql-plperl-18 18.6-0ubuntu0.26.04.1
      postgresql-plpython3-18 18.6-0ubuntu0.26.04.1
      postgresql-pltcl-18 18.6-0ubuntu0.26.04.1
      postgresql-server-dev-18 18.6-0ubuntu0.26.04.1
      libpq5:arm64: /usr/lib/aarch64-linux-gnu/libpq.so.5
      40
      internal/c.h internal/fe-auth-sasl.h internal/libpq/pqcomm.h internal/libpq/protocol.h internal/libpq-int.h internal/port.h internal/postgres_fe.h internal/pqexpbuffer.h libpq/libpq-fs.h libpq-events.h libpq-fe.h pg_config.h pg_config_manual.h pg_config_os.h postgres_ext.h /usr/lib/aarch64-linux-gnu/libpq-oauth.a /usr/lib/aarch64-linux-gnu/libpq.a /usr/lib/aarch64-linux-gnu/libpq.so 
      977
      902
      188
      67
  - name: "the module in one header"
    run: cd /home/learner/lab/es-t1 && test -s proto.txt && cat proto.txt
    expect: |
      89
      40
      #define PqMsg_Bind                  'B'
      #define PqMsg_Close                 'C'
      #define PqMsg_Describe              'D'
      #define PqMsg_Execute               'E'
      #define PqMsg_FunctionCall          'F'
      #define PqMsg_Flush                 'H'
      #define PqMsg_Parse                 'P'
      #define PqMsg_Query                 'Q'
      #define PqMsg_Sync                  'S'
      #define PqMsg_Terminate             'X'
      #define PqMsg_CopyFail              'f'
      #define PqMsg_GSSResponse           'p'
      #define PqMsg_PasswordMessage       'p'
      #define PqMsg_SASLInitialResponse   'p'
      #define PqMsg_SASLResponse          'p'
      frontend defines: 15
      distinct bytes: 12
      #define PqMsg_ParseComplete         '1'
      #define PqMsg_BindComplete          '2'
      #define PqMsg_CloseComplete         '3'
      #define PqMsg_NotificationResponse  'A'
      #define PqMsg_CommandComplete       'C'
      #define PqMsg_DataRow               'D'
      #define PqMsg_ErrorResponse         'E'
      #define PqMsg_CopyInResponse        'G'
      #define PqMsg_CopyOutResponse       'H'
      #define PqMsg_EmptyQueryResponse    'I'
      #define PqMsg_BackendKeyData        'K'
      #define PqMsg_NoticeResponse        'N'
      #define PqMsg_AuthenticationRequest 'R'
      #define PqMsg_ParameterStatus       'S'
      #define PqMsg_RowDescription        'T'
      #define PqMsg_FunctionCallResponse  'V'
      #define PqMsg_CopyBothResponse      'W'
      #define PqMsg_ReadyForQuery         'Z'
      #define PqMsg_NoData                'n'
      #define PqMsg_PortalSuspended       's'
      #define PqMsg_ParameterDescription  't'
      #define PqMsg_NegotiateProtocolVersion 'v'
      backend defines: 22
      distinct bytes: 22
      #define PqMsg_CopyDone              'c'
      #define PqMsg_CopyData              'd'
      #define PqMsg_Progress              'P'
  - name: "the bytes used twice"
    run: cd /home/learner/lab/es-t1 && test -s bytes.txt && cat bytes.txt
    expect: |
      2 'C'
      2 'D'
      2 'E'
      2 'H'
      2 'P'
      2 'S'
      4 'p'
      #define PqMsg_GSSResponse           'p'
      #define PqMsg_PasswordMessage       'p'
      #define PqMsg_SASLInitialResponse   'p'
      #define PqMsg_SASLResponse          'p'
      13
      #define AUTH_REQ_OK         0   /* User is authenticated  */
      #define AUTH_REQ_KRB4       1   /* Kerberos V4. Not supported any more. */
      #define AUTH_REQ_KRB5       2   /* Kerberos V5. Not supported any more. */
      #define AUTH_REQ_PASSWORD   3   /* Password */
      #define AUTH_REQ_CRYPT      4   /* crypt password. Not supported any more. */
      #define AUTH_REQ_MD5        5   /* md5 password */
      #define AUTH_REQ_GSS        7   /* GSSAPI without wrap() */
      #define AUTH_REQ_GSS_CONT   8   /* Continue GSS exchanges */
      #define AUTH_REQ_SSPI       9   /* SSPI negotiate without wrap() */
      #define AUTH_REQ_SASL      10   /* Begin SASL authentication */
      #define AUTH_REQ_SASL_CONT 11   /* Continue SASL authentication */
      #define AUTH_REQ_SASL_FIN  12   /* Final SASL message */
      #define AUTH_REQ_MAX       AUTH_REQ_SASL_FIN    /* maximum AUTH_REQ_* value */
```

```task
id: p-es-three-drivers
title: "Three drivers, three answers"
folder: /home/learner/lab/es-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/es-t2
  cd /home/learner/lab/es-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f pq.txt my.txt sl.txt api.txt tr.txt trc.txt trp.txt trpf.txt initdb.log lab.log
  cat > dr.py <<'XEOF'
  # dr.py -- three drivers for three engines, one program.
  #
  # modes:
  #   version
  #   pqinfo     <conninfo>
  #   pqtrace    <conninfo> <path>
  #   pqclient   <conninfo> <path>
  #   pqpipe     <conninfo> <path>
  #   pqerror    <conninfo>
  #   myinfo
  #   mypacket
  #   mymogrify
  #   myerror
  #   slinfo
  #   sltrace
  #   slprogress
  #   slerror
  #   dbapi
  import sys
  def out(s):
      print("= " + s)
  def mode_version():
      import psycopg
      import pymysql
      import sqlite3
      out("psycopg %s" % psycopg.__version__)
      out("pymysql %s" % pymysql.__version__)
      out("sqlite3 module for SQLite %s" % sqlite3.sqlite_version)
  def mode_pqinfo(info):
      import ctypes.util
      import psycopg
      import psycopg.pq
      from psycopg.pq import pq_ctypes
      out("psycopg.pq.__impl__ %s" % psycopg.pq.__impl__)
      out("the module that implements it: %s" % pq_ctypes.__file__)
      out("ctypes.util.find_library('pq') %s" % ctypes.util.find_library("pq"))
      out("psycopg.pq.version() %d" % psycopg.pq.version())
      out("psycopg.pq.__build_version__ %d" % psycopg.pq.__build_version__)
      c = psycopg.connect(info)
      g = c.pgconn
      out("the connection object exposes %s" % type(g).__name__)
      out("  protocol_version %d" % g.protocol_version)
      out("  server_version %d" % g.server_version)
      out("  socket is a real descriptor: %s" % ("yes" if g.socket >= 0 else "no"))
      out("  transaction_status %d" % g.transaction_status)
      for k in (b"client_encoding", b"server_encoding", b"application_name"):
          v = g.parameter_status(k)
          out("  parameter_status %s %s" % (k.decode(), v.decode() if v else "(null)"))
      c.close()
  def trace_pq(info, path, client):
      import psycopg
      from psycopg.pq import Trace
      c = psycopg.connect(info)
      f = open(path, "w")
      c.pgconn.trace(f.fileno())
      c.pgconn.set_trace_flags(Trace.SUPPRESS_TIMESTAMPS | Trace.REGRESS_MODE)
      cur = psycopg.ClientCursor(c) if client else c.cursor()
      cur.execute("select %s::int as n", (7,))
      out("rows %s" % cur.fetchall())
      out("cursor class %s" % type(cur).__name__)
      if client:
          out("mogrify %s" % cur.mogrify("select %s::int as n", (7,)))
      c.pgconn.untrace()
      f.close()
      c.close()
      out("the trace is in %s" % path)
  def mode_pqpipe(info, path):
      import psycopg
      from psycopg.pq import Trace
      c = psycopg.connect(info, autocommit=True)
      f = open(path, "w")
      c.pgconn.trace(f.fileno())
      c.pgconn.set_trace_flags(Trace.SUPPRESS_TIMESTAMPS | Trace.REGRESS_MODE)
      cur = c.cursor()
      with c.pipeline():
          cur.execute("select %s::int", (1,))
          cur.execute("select %s::int", (2,))
          cur.execute("select %s::int", (3,))
      out("pipeline status while inside: see the trace")
      c.pgconn.untrace()
      f.close()
      c.close()
      out("the trace is in %s" % path)
  def mode_pqerror(info):
      import psycopg
      c = psycopg.connect(info)
      cur = c.cursor()
      cur.execute("create table if not exists u (id int primary key)")
      cur.execute("insert into u values (1)")
      c.commit()
      try:
          cur.execute("insert into u values (1)")
      except Exception as e:
          out("exception class %s" % type(e).__name__)
          out("  it is a psycopg.IntegrityError: %s" % isinstance(e, psycopg.IntegrityError))
          out("  it is a psycopg.Error: %s" % isinstance(e, psycopg.Error))
          out("  sqlstate %s" % e.sqlstate)
          out("  first line %s" % str(e).split("\n")[0])
      c.close()
  def mode_myinfo():
      import pymysql
      out("pymysql file %s" % pymysql.__file__)
      out("paramstyle %s, apilevel %s, threadsafety %d"
          % (pymysql.paramstyle, pymysql.apilevel, pymysql.threadsafety))
      c = pymysql.connect(unix_socket="/var/run/mysqld/mysqld.sock",
                          user="learner", database="learner")
      out("server_version %s" % c.server_version)
      out("protocol_version %d" % c.protocol_version)
      out("client_flag has PROTOCOL_41: %s"
          % bool(c.client_flag & pymysql.constants.CLIENT.PROTOCOL_41))
      cur = c.cursor()
      cur.execute("select version()")
      out("select version() %s" % cur.fetchone()[0])
      cur.close()
      c.close()
  def mode_mypacket():
      import pymysql
      import pymysql.connections
      c = pymysql.connect(unix_socket="/var/run/mysqld/mysqld.sock",
                          user="learner", database="learner")
      cur = c.cursor()
      pymysql.connections.DEBUG = True
      cur.execute("select %s as n", (7,))
      pymysql.connections.DEBUG = False
      out("rows %s" % cur.fetchall())
      cur.close()
      c.close()
  def mode_mymogrify():
      import pymysql
      c = pymysql.connect(unix_socket="/var/run/mysqld/mysqld.sock",
                          user="learner", database="learner")
      cur = c.cursor()
      out("mogrify %s" % cur.mogrify("select %s as n, %s as t", (7, "o'brien")))
      cur.close()
      c.close()
  def mode_myerror():
      import pymysql
      c = pymysql.connect(unix_socket="/var/run/mysqld/mysqld.sock",
                          user="learner", database="learner")
      cur = c.cursor()
      cur.execute("create temporary table u (id int primary key)")
      cur.execute("insert into u values (1)")
      try:
          cur.execute("insert into u values (1)")
      except Exception as e:
          out("exception class %s" % type(e).__name__)
          out("  it is a pymysql.IntegrityError: %s" % isinstance(e, pymysql.IntegrityError))
          out("  it is a pymysql.Error: %s" % isinstance(e, pymysql.Error))
          out("  args %s" % (e.args,))
      cur.close()
      c.close()
  def mode_slinfo():
      import sqlite3
      import _sqlite3
      out("sqlite3.sqlite_version %s" % sqlite3.sqlite_version)
      out("the module that implements it: %s" % _sqlite3.__file__)
      out("paramstyle %s, apilevel %s, threadsafety %d"
          % (sqlite3.paramstyle, sqlite3.apilevel, sqlite3.threadsafety))
      out("complete_statement('select 1;') %s" % sqlite3.complete_statement("select 1;"))
      out("complete_statement('select 1') %s" % sqlite3.complete_statement("select 1"))
      c = sqlite3.connect(":memory:")
      out("a connection object is %s" % type(c).__name__)
      out("it has no socket attribute: %s" % (not hasattr(c, "socket")))
      cur = c.cursor()
      cur.execute("select ? as q", (1,))
      out("qmark %s" % cur.fetchall())
      cur.execute("select :n as named", {"n": 2})
      out("named %s" % cur.fetchall())
      c.close()
  def mode_sltrace():
      import sqlite3
      c = sqlite3.connect(":memory:")
      c.set_trace_callback(lambda s: print("traced: " + s))
      cur = c.cursor()
      cur.execute("create table t (i int)")
      cur.execute("insert into t values (?)", (7,))
      cur.execute("select i from t where i = ?", (7,))
      out("rows %s" % cur.fetchall())
      out("and once the callback is off, nothing is printed")
      c.set_trace_callback(None)
      cur.execute("select i from t where i = ?", (7,))
      out("rows %s" % cur.fetchall())
      c.close()
  def mode_slprogress():
      import sqlite3
      c = sqlite3.connect(":memory:")
      n = [0]
      def prog():
          n[0] += 1
          return 0
      c.set_progress_handler(prog, 1000)
      cur = c.cursor()
      cur.execute("with recursive r(i) as (select 1 union all select i+1 "
                  "from r where i<2000) select count(*) from r")
      out("count %d" % cur.fetchone()[0])
      out("progress callbacks %d" % n[0])
      c.set_progress_handler(None, 0)
      c.close()
  def mode_slerror():
      import sqlite3
      c = sqlite3.connect(":memory:")
      cur = c.cursor()
      cur.execute("create table u (id int primary key)")
      cur.execute("insert into u values (1)")
      try:
          cur.execute("insert into u values (1)")
      except Exception as e:
          out("exception class %s" % type(e).__name__)
          out("  it is a sqlite3.IntegrityError: %s" % isinstance(e, sqlite3.IntegrityError))
          out("  it is a sqlite3.Error: %s" % isinstance(e, sqlite3.Error))
          out("  args %s" % (e.args,))
          out("  sqlite_errorname %s" % e.sqlite_errorname)
      c.close()
  def mode_dbapi():
      import psycopg
      import pymysql
      import sqlite3
      for name, m in (("psycopg", psycopg), ("pymysql", pymysql), ("sqlite3", sqlite3)):
          out("%-8s paramstyle %-8s apilevel %s threadsafety %s"
              % (name, m.paramstyle, m.apilevel, m.threadsafety))
      names = ("Warning", "Error", "InterfaceError", "DatabaseError", "DataError",
               "OperationalError", "IntegrityError", "InternalError",
               "ProgrammingError", "NotSupportedError")
      for name, m in (("psycopg", psycopg), ("pymysql", pymysql), ("sqlite3", sqlite3)):
          have = [x for x in names if hasattr(m, x)]
          out("%-8s has %d of the standard's %d exception names" % (name, len(have), len(names)))
  if __name__ == "__main__":
      a = sys.argv
      m = a[1] if len(a) > 1 else "version"
      if m == "version":
          mode_version()
      elif m == "pqinfo":
          mode_pqinfo(a[2])
      elif m == "pqtrace":
          trace_pq(a[2], a[3], False)
      elif m == "pqclient":
          trace_pq(a[2], a[3], True)
      elif m == "pqpipe":
          mode_pqpipe(a[2], a[3])
      elif m == "pqerror":
          mode_pqerror(a[2])
      elif m == "myinfo":
          mode_myinfo()
      elif m == "mypacket":
          mode_mypacket()
      elif m == "mymogrify":
          mode_mymogrify()
      elif m == "myerror":
          mode_myerror()
      elif m == "slinfo":
          mode_slinfo()
      elif m == "sltrace":
          mode_sltrace()
      elif m == "slprogress":
          mode_slprogress()
      elif m == "slerror":
          mode_slerror()
      elif m == "dbapi":
          mode_dbapi()
      else:
          print("unknown mode " + m)
          sys.exit(2)
  XEOF
goal: |
  Read where each of three Python drivers gets its protocol from, and then the one thing
  all three agree on.
  
  Write four files in this folder.
  
  In `pq.txt`: the port, the three module versions, the whole of what `pqinfo` reports, the
  three implementations as the driver's own comments name them and which of the two compiled
  ones are present, then the trace of a parameterized statement, the trace of the same
  statement through the client-side cursor, a line per trace with its length and its
  `Query`, `Parse` and `Bind` counts, then the trace of a pipeline with its length and its
  frontend count and a count per message type with the flush request filtered out of all
  three, and finally the statement and execute lines the server logged.
  
  In `my.txt`: the whole of what `myinfo` reports, the driver's own files, how many shared
  objects it has, how many `struct.pack` or `struct.unpack` calls its two protocol files
  hold, the packets it printed for one statement, what it mogrified, how many times the
  engine's own client links a library by that name, and whether either of its configuration
  programs is on the path.
  
  In `sl.txt`: the whole of what `slinfo` reports, what the extension module links, the four
  statements the trace callback was handed, and the progress callback count.
  
  In `api.txt`: the three drivers' paramstyle, API level, thread safety and exception-name
  count, then the same unique violation as each of the three drivers reports it.
hints:
  - 'The driver reports its own implementation through `psycopg.pq.__impl__`, and the module behind it has a `__file__`.'
  - 'A trace line has its message name in the third tab-separated field, so `awk -F` with a tab both counts one type and drops one.'
  - 'The other driver prints its packets only when its debug flag is set, and setting it after the connection is made keeps the handshake out of the output.'
  - 'The extension module for the file-based engine is under the dynamic-load directory of the standard library, and a glob will find it without naming the version.'
solution: |
  cd /home/learner/lab/es-t2
  W=/home/learner/lab/es-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 6152" "unix_socket_directories = '$W'" "listen_addresses = '127.0.0.1'" "log_line_prefix = ''" "autovacuum = off" "log_statement = 'all'" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 6152 -d postgres -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 6152 -d postgres"
  C="host=127.0.0.1 port=6152 dbname=postgres user=learner application_name=lab"
  $Q -tAc "select current_setting('port') as the_port" >> pq.txt
  python3 dr.py version >> pq.txt
  python3 dr.py pqinfo "$C" >> pq.txt
  grep -nE "^    # (The best|Second best|Pure Python)|^            from " /usr/lib/python3/dist-packages/psycopg/pq/__init__.py >> pq.txt
  for m in psycopg_c psycopg_binary; do printf "%s: " "$m" >> pq.txt; python3 -c "import $m" 2>/dev/null && echo present >> pq.txt || echo absent >> pq.txt; done
  python3 dr.py pqtrace "$C" tr.txt >> pq.txt
  cat tr.txt >> pq.txt
  python3 dr.py pqclient "$C" trc.txt >> pq.txt
  cat trc.txt >> pq.txt
  for f in tr.txt trc.txt; do echo "$f has $(grep -c . $f) lines" >> pq.txt; for m in Query Parse Bind; do echo "  $m $(awk -F'\t' -v m="$m" '$3 == m' $f | grep -c .)" >> pq.txt; done; done
  python3 dr.py pqpipe "$C" trp.txt >> pq.txt
  awk -F'\t' '$3 != "Flush"' trp.txt > trpf.txt
  cat trpf.txt >> pq.txt
  echo "trpf.txt has $(grep -c . trpf.txt) lines, $(grep -c '^F' trpf.txt) of them frontend" >> pq.txt
  for m in Parse Bind Execute Sync ReadyForQuery; do echo "$m $(awk -F'\t' -v m="$m" '$3 == m' trpf.txt | grep -c .)" >> pq.txt; done
  grep -E "^LOG:  (statement|execute)" lab.log | sort | uniq -c | sed "s/^ *//" >> pq.txt
  python3 dr.py myinfo >> my.txt
  ls /usr/lib/python3/dist-packages/pymysql/ | grep -v __pycache__ >> my.txt
  find /usr/lib/python3/dist-packages/pymysql -name "*.so" | grep -c "" >> my.txt
  grep -c "struct.pack\|struct.unpack" /usr/lib/python3/dist-packages/pymysql/connections.py /usr/lib/python3/dist-packages/pymysql/protocol.py >> my.txt
  python3 dr.py mypacket 2>&1 | grep -E "^packet length|^[0-9A-F]{2} |^DEBUG|^= " >> my.txt
  python3 dr.py mymogrify >> my.txt
  ldd "$(command -v mysql)" | grep -c mysqlclient >> my.txt
  for c in mysql_config mariadb_config; do printf "%s: " "$c" >> my.txt; command -v "$c" > /dev/null && echo present >> my.txt || echo absent >> my.txt; done
  python3 dr.py slinfo >> sl.txt
  ldd /usr/lib/python3.14/lib-dynload/_sqlite3*.so | grep -E "sqlite|libc\.so" | sed -E "s/ \(0x[0-9a-f]+\)//" >> sl.txt
  python3 dr.py sltrace >> sl.txt
  python3 dr.py slprogress >> sl.txt
  python3 dr.py dbapi >> api.txt
  python3 dr.py pqerror "$C" >> api.txt
  python3 dr.py myerror >> api.txt
  python3 dr.py slerror >> api.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "a driver that calls libpq"
    run: cd /home/learner/lab/es-t2 && test -s pq.txt && cat pq.txt
    expect: |
      6152
      = psycopg 3.3.2
      = pymysql 1.4.6
      = sqlite3 module for SQLite 3.46.1
      = psycopg.pq.__impl__ python
      = the module that implements it: /usr/lib/python3/dist-packages/psycopg/pq/pq_ctypes.py
      = ctypes.util.find_library('pq') libpq.so.5
      = psycopg.pq.version() 180006
      = psycopg.pq.__build_version__ 180006
      = the connection object exposes PGconn
      =   protocol_version 3
      =   server_version 180006
      =   socket is a real descriptor: yes
      =   transaction_status 0
      =   parameter_status client_encoding UTF8
      =   parameter_status server_encoding UTF8
      =   parameter_status application_name lab
      74:    # The best implementation: fast but requires the system libpq installed
      77:            from psycopg_c import pq as module  # type: ignore
      81:    # Second best implementation: fast and stand-alone
      84:            from psycopg_binary import pq as module  # type: ignore
      88:    # Pure Python implementation, slow and requires the system libpq installed.
      91:            from . import pq_ctypes as module  # type: ignore[assignment]
      psycopg_c: absent
      psycopg_binary: absent
      = rows [(7,)]
      = cursor class Cursor
      = the trace is in tr.txt
      F	10	Query	 "BEGIN"
      B	10	CommandComplete	 "BEGIN"
      B	5	ReadyForQuery	 T
      F	31	Parse	 "" "select $1::int as n" 1 NNNN
      F	22	Bind	 "" "" 1 1 1 2 '\x00\x07' 1 0
      F	6	Describe	 P ""
      F	9	Execute	 "" 0
      F	4	Sync
      B	4	ParseComplete
      B	4	BindComplete
      B	26	RowDescription	 1 "n" NNNN 0 NNNN 4 -1 0
      B	11	DataRow	 1 1 '7'
      B	13	CommandComplete	 "SELECT 1"
      B	5	ReadyForQuery	 T
      = rows [(7,)]
      = cursor class ClientCursor
      = mogrify select 7::int as n
      = the trace is in trc.txt
      F	10	Query	 "BEGIN"
      B	10	CommandComplete	 "BEGIN"
      B	5	ReadyForQuery	 T
      F	23	Query	 "select 7::int as n"
      B	26	RowDescription	 1 "n" NNNN 0 NNNN 4 -1 0
      B	11	DataRow	 1 1 '7'
      B	13	CommandComplete	 "SELECT 1"
      B	5	ReadyForQuery	 T
      tr.txt has 14 lines
        Query 1
        Parse 1
        Bind 1
      trc.txt has 8 lines
        Query 2
        Parse 0
        Bind 0
      = pipeline status while inside: see the trace
      = the trace is in trp.txt
      F	26	Parse	 "" "select $1::int" 1 NNNN
      F	22	Bind	 "" "" 1 1 1 2 '\x00\x01' 1 0
      F	6	Describe	 P ""
      F	9	Execute	 "" 0
      F	26	Parse	 "" "select $1::int" 1 NNNN
      F	22	Bind	 "" "" 1 1 1 2 '\x00\x02' 1 0
      F	6	Describe	 P ""
      F	9	Execute	 "" 0
      F	26	Parse	 "" "select $1::int" 1 NNNN
      F	22	Bind	 "" "" 1 1 1 2 '\x00\x03' 1 0
      F	6	Describe	 P ""
      F	9	Execute	 "" 0
      F	4	Sync
      B	4	ParseComplete
      B	4	BindComplete
      B	29	RowDescription	 1 "int4" NNNN 0 NNNN 4 -1 0
      B	11	DataRow	 1 1 '1'
      B	13	CommandComplete	 "SELECT 1"
      B	4	ParseComplete
      B	4	BindComplete
      B	29	RowDescription	 1 "int4" NNNN 0 NNNN 4 -1 0
      B	11	DataRow	 1 1 '2'
      B	13	CommandComplete	 "SELECT 1"
      B	4	ParseComplete
      B	4	BindComplete
      B	29	RowDescription	 1 "int4" NNNN 0 NNNN 4 -1 0
      B	11	DataRow	 1 1 '3'
      B	13	CommandComplete	 "SELECT 1"
      B	5	ReadyForQuery	 I
      trpf.txt has 29 lines, 13 of them frontend
      Parse 3
      Bind 3
      Execute 3
      Sync 1
      ReadyForQuery 1
      3 LOG:  execute <unnamed>: select $1::int
      1 LOG:  execute <unnamed>: select $1::int as n
      2 LOG:  statement: BEGIN
      1 LOG:  statement: select 7::int as n
      1 LOG:  statement: select current_setting('port') as the_port
  - name: "a driver that writes the packets"
    run: cd /home/learner/lab/es-t2 && test -s my.txt && cat my.txt
    expect: |
      = pymysql file /usr/lib/python3/dist-packages/pymysql/__init__.py
      = paramstyle pyformat, apilevel 2.0, threadsafety 1
      = server_version 8.4.11-0ubuntu0.26.04.1
      = protocol_version 10
      = client_flag has PROTOCOL_41: True
      = select version() 8.4.11-0ubuntu0.26.04.1
      __init__.py
      _auth.py
      charset.py
      connections.py
      constants
      converters.py
      cursors.py
      err.py
      optionfile.py
      protocol.py
      times.py
      0
      /usr/lib/python3/dist-packages/pymysql/connections.py:13
      /usr/lib/python3/dist-packages/pymysql/protocol.py:4
      packet length: 18
      0E 00 00 00 03 73 65 6C 65 63 74 20 37 20 61 73  .....select 7 as
      20 6E                                             n
      packet length: 1
      01                                               .
      packet length: 23
      03 64 65 66 00 00 00 01 6E 00 0C 3F 00 02 00 00  .def....n..?....
      00 08 81 00 00 00 00                             .......
      DEBUG: field=<class 'pymysql.protocol.FieldDescriptorPacket'> b''.''.'n', type=8, flags=81, converter=<class 'int'>
      packet length: 5
      FE 00 00 00 00                                   .....
      packet length: 2
      01 37                                            .7
      DEBUG: DATA =  7
      packet length: 5
      FE 00 00 00 00                                   .....
      = rows (7,)
      = mogrify select 7 as n, 'o\'brien' as t
      0
      mysql_config: absent
      mariadb_config: absent
  - name: "a driver with no protocol"
    run: cd /home/learner/lab/es-t2 && test -s sl.txt && cat sl.txt
    expect: |
      = sqlite3.sqlite_version 3.46.1
      = the module that implements it: /usr/lib/python3.14/lib-dynload/_sqlite3.cpython-314-aarch64-linux-gnu.so
      = paramstyle qmark, apilevel 2.0, threadsafety 3
      = complete_statement('select 1;') True
      = complete_statement('select 1') False
      = a connection object is Connection
      = it has no socket attribute: True
      = qmark [(1,)]
      = named [(2,)]
      	libsqlite3.so.0 => /usr/lib/aarch64-linux-gnu/libsqlite3.so.0
      	libc.so.6 => /usr/lib/aarch64-linux-gnu/libc.so.6
      traced: create table t (i int)
      traced: BEGIN 
      traced: insert into t values (7)
      traced: select i from t where i = 7
      = rows [(7,)]
      = and once the callback is off, nothing is printed
      = rows [(7,)]
      = count 2000
      = progress callbacks 34
  - name: "one standard, three vocabularies"
    run: cd /home/learner/lab/es-t2 && test -s api.txt && cat api.txt
    expect: |
      = psycopg  paramstyle pyformat apilevel 2.0 threadsafety 2
      = pymysql  paramstyle pyformat apilevel 2.0 threadsafety 1
      = sqlite3  paramstyle qmark    apilevel 2.0 threadsafety 3
      = psycopg  has 10 of the standard's 10 exception names
      = pymysql  has 10 of the standard's 10 exception names
      = sqlite3  has 10 of the standard's 10 exception names
      = exception class UniqueViolation
      =   it is a psycopg.IntegrityError: True
      =   it is a psycopg.Error: True
      =   sqlstate 23505
      =   first line duplicate key value violates unique constraint "u_pkey"
      = exception class IntegrityError
      =   it is a pymysql.IntegrityError: True
      =   it is a pymysql.Error: True
      =   args (1062, "Duplicate entry '1' for key 'u.PRIMARY'")
      = exception class IntegrityError
      =   it is a sqlite3.IntegrityError: True
      =   it is a sqlite3.Error: True
      =   args ('UNIQUE constraint failed: u.id',)
      =   sqlite_errorname SQLITE_CONSTRAINT_PRIMARYKEY
```

```task
id: p-es-a-language-inside-the-server
title: "A language inside the server"
folder: /home/learner/lab/es-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/es-t3
  cd /home/learner/lab/es-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f lang.txt run.txt inside.txt trusted.txt initdb.log lab.log
  cat > fn.sql <<'XEOF'
  create extension plpython3u;
  create extension plperl;
  create extension plperlu;
  create extension pltcl;
  create extension pltclu;
  create function py_rows() returns int language plpython3u as $fn$
  r = plpy.execute("select 1 as a union all select 2 as a")
  return len(r)
  $fn$;
  create function py_ver() returns text language plpython3u as $fn$
  import sys
  return sys.version.split()[0]
  $fn$;
  create function pl_rows() returns int language plperl as $fn$
  my $r = spi_exec_query("select 1 union all select 2");
  return $r->{processed};
  $fn$;
  create function pl_ver() returns text language plperl as $fn$
  return $];
  $fn$;
  create function tcl_rows() returns int language pltcl as $fn$
  set n [spi_exec "select 1 union all select 2"]
  return $n
  $fn$;
  create function tcl_ver() returns text language pltcl as $fn$
  return [info patchlevel]
  $fn$;
  create function plu_os() returns text language plperlu as $fn$
  return $^O;
  $fn$;
  XEOF
  cat > bad.sql <<'XEOF'
  create function pl_open() returns text language plperl as $fn$
  open(my $f, "<", "/etc/hostname");
  return "opened";
  $fn$;
  XEOF
goal: |
  Install three procedural languages, run the same query through each of them, and prove
  that none of them is a client.
  
  Write four files in this folder.
  
  In `lang.txt`: the port, the languages the cluster starts with as `pg_language` holds them
  with their trusted flag and call handler, and the available extensions whose names begin
  with `pl`.
  
  In `run.txt`: what running `fn.sql` prints, then `pg_language` again, then the row count
  each of the three languages gets for the same query, then the three runtime versions and
  what untrusted Perl says the operating system is.
  
  In `inside.txt`: the first three libraries each of the four language modules links, then
  how many of three of them mention `libpq` at all, then the four `SPI_` declarations out of
  `executor/spi.h`, then whether `python3`, `perl` and `tclsh` are on the path, and then the
  three interpreter libraries on disk.
  
  In `trusted.txt`: what `bad.sql` is refused with and whether the function it tried to
  create exists, then the log's line count, its statement count, how many statement lines
  are the query the three functions ran, how many lines mention that query at all, and the
  names of every function the log saw created.
hints:
  - 'The trusted flag is `lanpltrusted`, and casting `lanplcallfoid` to `regprocedure` prints the handler with its argument list.'
  - 'The language modules are shared objects under `pg_config --pkglibdir`, one per language.'
  - 'A query run from inside the server never arrives as a statement, so compare a count anchored to the start of a statement log line with a count that matches the text anywhere.'
  - 'The refusal happens while the body is compiled, so `psql` needs `ON_ERROR_STOP` turned off only if you want the next command to run.'
solution: |
  cd /home/learner/lab/es-t3
  W=/home/learner/lab/es-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 6153" "unix_socket_directories = '$W'" "listen_addresses = '127.0.0.1'" "log_line_prefix = ''" "autovacuum = off" "log_statement = 'all'" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 6153 -d postgres -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 6153 -d postgres"
  C="host=127.0.0.1 port=6153 dbname=postgres user=learner application_name=lab"
  $Q -tAc "select current_setting('port') as the_port" >> lang.txt
  $Q -c "select lanname, lanpltrusted, lanplcallfoid::regprocedure as call_handler from pg_language order by oid" >> lang.txt
  $Q -c "select name, default_version, comment from pg_available_extensions where name like 'pl%' order by name" >> lang.txt
  $Q -f fn.sql >> run.txt
  $Q -c "select lanname, lanpltrusted, lanplcallfoid::regprocedure as call_handler from pg_language order by oid" >> run.txt
  $Q -c "select py_rows(), pl_rows(), tcl_rows()" >> run.txt
  $Q -c "select py_ver() as python, pl_ver() as perl, tcl_ver() as tcl, plu_os() as untrusted_perl_os" >> run.txt
  for f in plpgsql plperl plpython3 pltcl; do echo "== $f.so" >> inside.txt; ldd "$(pg_config --pkglibdir)/$f.so" | grep -vE "linux-vdso|ld-linux" | sed -E "s/ \(0x[0-9a-f]+\)//" | head -3 >> inside.txt; done
  ldd "$(pg_config --pkglibdir)/plperl.so" "$(pg_config --pkglibdir)/plpython3.so" "$(pg_config --pkglibdir)/pltcl.so" | grep -c libpq >> inside.txt
  grep -nE "^extern .*SPI_(connect|execute|finish|getvalue)\(" "$(pg_config --includedir-server)/executor/spi.h" >> inside.txt
  for c in python3 perl tclsh; do printf "%s: " "$c" >> inside.txt; command -v "$c" >> inside.txt || echo absent >> inside.txt; done
  ls "/usr/lib/$(uname -m)-linux-gnu/" | grep -E '^libtcl8|^libperl\.so|^libpython3\.14\.so\.1\.0$' >> inside.txt
  $Q -v ON_ERROR_STOP=0 -f bad.sql >> trusted.txt 2>&1
  $Q -tAc "select count(*) as the_function_was_created from pg_proc where proname = 'pl_open'" >> trusted.txt
  echo "log lines: $(grep -c "" lab.log)" >> trusted.txt
  echo "statement lines: $(grep -c "^LOG:  statement:" lab.log)" >> trusted.txt
  echo "the SPI query as a statement: $(grep -c "^LOG:  statement: select 1 union all select 2" lab.log)" >> trusted.txt
  echo "lines mentioning it at all: $(grep -c "select 1 union all select 2" lab.log)" >> trusted.txt
  grep -o "create function [a-z_]*" lab.log | sort -u >> trusted.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "the languages"
    run: cd /home/learner/lab/es-t3 && test -s lang.txt && cat lang.txt
    expect: |
      6153
       lanname  | lanpltrusted |      call_handler      
      ----------+--------------+------------------------
       internal | f            | -
       c        | f            | -
       sql      | t            | -
       plpgsql  | t            | plpgsql_call_handler()
      (4 rows)
      
          name    | default_version |                  comment                  
      ------------+-----------------+-------------------------------------------
       plperl     | 1.0             | PL/Perl procedural language
       plperlu    | 1.0             | PL/PerlU untrusted procedural language
       plpgsql    | 1.0             | PL/pgSQL procedural language
       plpython3u | 1.0             | PL/Python3U untrusted procedural language
       pltcl      | 1.0             | PL/Tcl procedural language
       pltclu     | 1.0             | PL/TclU untrusted procedural language
      (6 rows)
  - name: "the same query three ways"
    run: cd /home/learner/lab/es-t3 && test -s run.txt && cat run.txt
    expect: |
      CREATE EXTENSION
      CREATE EXTENSION
      CREATE EXTENSION
      CREATE EXTENSION
      CREATE EXTENSION
      CREATE FUNCTION
      CREATE FUNCTION
      CREATE FUNCTION
      CREATE FUNCTION
      CREATE FUNCTION
      CREATE FUNCTION
      CREATE FUNCTION
        lanname   | lanpltrusted |       call_handler       
      ------------+--------------+--------------------------
       internal   | f            | -
       c          | f            | -
       sql        | t            | -
       plpgsql    | t            | plpgsql_call_handler()
       plpython3u | f            | plpython3_call_handler()
       plperl     | t            | plperl_call_handler()
       plperlu    | f            | plperlu_call_handler()
       pltcl      | t            | pltcl_call_handler()
       pltclu     | f            | pltclu_call_handler()
      (9 rows)
      
       py_rows | pl_rows | tcl_rows 
      ---------+---------+----------
             2 |       2 |        2
      (1 row)
      
       python |   perl   |  tcl   | untrusted_perl_os 
      --------+----------+--------+-------------------
       3.14.4 | 5.040001 | 8.6.17 | linux
      (1 row)
  - name: "none of them is a client"
    run: cd /home/learner/lab/es-t3 && test -s inside.txt && cat inside.txt
    expect: |
      == plpgsql.so
      	libc.so.6 => /usr/lib/aarch64-linux-gnu/libc.so.6
      == plperl.so
      	libperl.so.5.40 => /usr/lib/aarch64-linux-gnu/libperl.so.5.40
      	libc.so.6 => /usr/lib/aarch64-linux-gnu/libc.so.6
      	libm.so.6 => /usr/lib/aarch64-linux-gnu/libm.so.6
      == plpython3.so
      	libpython3.14.so.1.0 => /usr/lib/aarch64-linux-gnu/libpython3.14.so.1.0
      	libc.so.6 => /usr/lib/aarch64-linux-gnu/libc.so.6
      	libm.so.6 => /usr/lib/aarch64-linux-gnu/libm.so.6
      == pltcl.so
      	libtcl8.6.so => /usr/lib/aarch64-linux-gnu/libtcl8.6.so
      	libc.so.6 => /usr/lib/aarch64-linux-gnu/libc.so.6
      	libz.so.1 => /usr/lib/aarch64-linux-gnu/libz.so.1
      0
      108:extern int	SPI_connect(void);
      110:extern int	SPI_finish(void);
      111:extern int	SPI_execute(const char *src, bool read_only, long tcount);
      161:extern char *SPI_getvalue(HeapTuple tuple, TupleDesc tupdesc, int fnumber);
      python3: /usr/bin/python3
      perl: /usr/bin/perl
      tclsh: absent
      libperl.so.5.40
      libperl.so.5.40.1
      libpython3.14.so.1.0
      libtcl8.6.so
      libtcl8.6.so.0
  - name: "what trusted means"
    run: cd /home/learner/lab/es-t3 && test -s trusted.txt && cat trusted.txt
    expect: |
      psql:bad.sql:4: ERROR:  'open' trapped by operation mask at line 2.
      CONTEXT:  compilation of PL/Perl function "pl_open"
      0
      log lines: 52
      statement lines: 20
      the SPI query as a statement: 0
      lines mentioning it at all: 2
      create function pl_open
      create function pl_rows
      create function pl_ver
      create function plu_os
      create function py_rows
      create function py_ver
      create function tcl_rows
      create function tcl_ver
```
