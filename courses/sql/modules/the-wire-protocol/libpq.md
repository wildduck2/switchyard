---
id: libpq
title: "libpq"
objective: "Connect, run a parameterized query and read the result with libpq, and say what every other driver is doing."
objectives:
  - "Build a connection string, a URI, a service entry and a password file, and say which of them the library resolves and when."
  - "Read a result whole -- status, columns, types, values, nulls and the command tag -- through the functions that return them."
  - "Send a parameter, prepare a statement, and escape a value that has to go into the text."
  - "Say what the client library is in the other two engines, and where it is missing here."
---

The three lessons before this one read the protocol. This one reads the program at the other end of it.

Every client in the course so far has been libpq wearing a different hat. `psql` is libpq with a command loop around it. `pg_dump` is libpq with a schema walker. The tracer of the last three lessons was libpq with its trace turned on. Even the Python driver two lessons back, which writes the protocol itself and does not link libpq at all, is written to the same shape, because the shape is what the protocol forces.

So the library is worth reading on its own terms, and it is small enough to read in one sitting. It exports 175 functions whose names begin with `PQ`, and about twenty of them are the whole of ordinary use: connect, run, read the result, free it, disconnect. The rest are the interesting part -- the options a connection has, the fields an error carries, the four ways to escape a value, and the two or three things the library does that nothing in the protocol made it do.

This lesson is a program in twelve modes and the readings each one gives.

## The lab

A cluster of its own, on a port of its own, with `log_statement` set to `all` so the server's own account of everything the program sent can be read at the end.

```console runnable
$ cd /home/learner/lab && if [ -d lpq/pgd ]; then pg_ctl -D lpq/pgd -m immediate stop > /dev/null 2>&1; fi; rm -rf lpq && mkdir -p lpq && cd lpq && cp ../lq.c . && initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && printf '%s\n' "port = 6139" "unix_socket_directories = '/home/learner/lab/lpq'" "listen_addresses = '127.0.0.1'" "log_line_prefix = ''" "autovacuum = off" "log_statement = 'all'" >> pgd/postgresql.conf && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h /home/learner/lab/lpq -p 6139 -d postgres -q && break; sleep 1; done; psql -w -X -h /home/learner/lab/lpq -p 6139 -d postgres -tAc "select current_setting('port') as the_port, current_setting('server_version') as version, current_setting('log_statement') as log_statement"
6139|18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)|all
```

Two tables. `t` is five rows to select from. `c` carries a primary key, a unique column that is also `not null`, and a check constraint, because three different constraint violations fill in three different sets of error fields and the lesson reads all of them.

```console runnable
$ psql -w -X -h /home/learner/lab/lpq -p 6139 -d postgres -c "create table t (id int primary key, v int, name text)" -c "insert into t select i, i * 10, 'row ' || i from generate_series(1, 5) as i" -c "create table c (id int primary key, email text unique not null, n int check (n > 0))" -c "insert into c values (1, 'one@lab', 5)" -c "select count(*) as rows_in_t from t"
CREATE TABLE
INSERT 0 5
CREATE TABLE
INSERT 0 1
 rows_in_t 
-----------
         5
(1 row)
```

## The program

One file, twelve modes, no library but libpq. Each mode exercises one part of the interface and prints what it found, and every line it prints begins with `= ` so that a reading of the library is never confused with output from the server.

The two things worth noticing before reading it: `open_conn` is three lines, because connecting is three lines and the rest of the file is what you do afterwards; and `show` is the whole of reading a result, which is seven functions for the metadata, three for each value and three for the command tag.

```c
/*
 * lq.c -- libpq by hand, for the lesson on the client library.
 *
 * Build: gcc -O2 -Wall -o lq lq.c -I"$(pg_config --includedir)" -lpq
 *
 * Modes:
 *   version                           what the library reports about itself
 *   defaults                          PQconndefaults: the options and their environment variables
 *   parse <conninfo|uri>              PQconninfoParse: what a string becomes
 *   ping <conninfo>                   PQping, without opening a session
 *   conn <conninfo>                   what the library knows about a live connection
 *   exec <conninfo> <sql>             PQexec, and every reading a PGresult offers
 *   params <conninfo> <sql> [arg...]  PQexecParams with text parameters
 *   binary <conninfo> <sql> <n>       one integer parameter and one result, in binary
 *   prep <conninfo> <sql> <arg>       PQprepare, PQdescribePrepared, PQexecPrepared
 *   err <conninfo> <sql>              every error field, and four verbosities
 *   escape <conninfo> <text>          the four escaping functions
 *   reset <conninfo>                  PQreset, and the backend it lands on
 *   pw <conninfo> <user> <password>   PQencryptPasswordConn, read without printing it
 *
 * Every line the program writes begins with "= ", so a reading of the
 * library is never confused with output from the server.
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <libpq-fe.h>

static const char *tf(int b)
{
    return b ? "yes" : "no";
}

/* A connection, or a printed reason there is none. */
static PGconn *open_conn(const char *info)
{
    PGconn *c = PQconnectdb(info);

    if (PQstatus(c) != CONNECTION_OK)
    {
        printf("= status CONNECTION_BAD\n");
        printf("= error %s", PQerrorMessage(c));
        PQfinish(c);
        return NULL;
    }
    return c;
}

/* One line per newline-free piece of a message libpq built. */
static void lines(const char *tag, const char *s)
{
    const char *p = s;

    if (s == NULL)
    {
        printf("= %s <null>\n", tag);
        return;
    }
    while (*p)
    {
        const char *nl = strchr(p, '\n');
        int n = nl ? (int) (nl - p) : (int) strlen(p);

        if (n > 0)
            printf("= %s %.*s\n", tag, n, p);
        if (!nl)
            break;
        p = nl + 1;
    }
}

/* Everything a PGresult will tell you. */
static void show(PGresult *r)
{
    int i, j;

    printf("= status %s\n", PQresStatus(PQresultStatus(r)));
    printf("= %d rows, %d columns\n", PQntuples(r), PQnfields(r));
    for (i = 0; i < PQnfields(r); i++)
        printf("= column %d name %s, type %u, modifier %d, size %d, format %d\n",
               i, PQfname(r, i), (unsigned) PQftype(r, i), PQfmod(r, i),
               PQfsize(r, i), PQfformat(r, i));
    for (i = 0; i < PQntuples(r); i++)
        for (j = 0; j < PQnfields(r); j++)
            printf("= row %d column %d value '%s', length %d, null %s\n",
                   i, j, PQgetvalue(r, i, j), PQgetlength(r, i, j),
                   tf(PQgetisnull(r, i, j)));
    printf("= command status '%s', tuples '%s', oid %u\n",
           PQcmdStatus(r), PQcmdTuples(r), (unsigned) PQoidValue(r));
}

static void bytes(const char *tag, const char *p, int n)
{
    int i;

    printf("= %s %d bytes:", tag, n);
    for (i = 0; i < n; i++)
        printf(" %02x", (unsigned char) p[i]);
    printf("\n");
}

static int do_defaults(void)
{
    PQconninfoOption *o, *opts = PQconndefaults();
    int all = 0, env = 0;

    if (opts == NULL)
    {
        printf("= PQconndefaults returned nothing\n");
        return 1;
    }
    for (o = opts; o->keyword; o++)
    {
        all++;
        if (o->envvar)
            env++;
    }
    printf("= %d options, %d of them with an environment variable\n", all, env);
    for (o = opts; o->keyword; o++)
        if (o->envvar)
            printf("= %s from %s, compiled '%s', dispchar '%s'\n",
                   o->keyword, o->envvar,
                   o->compiled ? o->compiled : "", o->dispchar);
    PQconninfoFree(opts);
    return 0;
}

static int do_parse(const char *s)
{
    char *err = NULL;
    PQconninfoOption *o, *opts = PQconninfoParse(s, &err);

    if (opts == NULL)
    {
        printf("= refused\n");
        lines("error", err);
        if (err)
            PQfreemem(err);
        return 1;
    }
    for (o = opts; o->keyword; o++)
        if (o->val)
            printf("= %s = %s\n", o->keyword, o->val);
    PQconninfoFree(opts);
    return 0;
}

static int do_ping(const char *info)
{
    const char *n;

    switch (PQping(info))
    {
        case PQPING_OK:
            n = "PQPING_OK";
            break;
        case PQPING_REJECT:
            n = "PQPING_REJECT";
            break;
        case PQPING_NO_RESPONSE:
            n = "PQPING_NO_RESPONSE";
            break;
        default:
            n = "PQPING_NO_ATTEMPT";
            break;
    }
    printf("= %s\n", n);
    return 0;
}

static int do_conn(PGconn *c)
{
    const char *names[] = {"server_encoding", "client_encoding", "DateStyle",
                           "is_superuser", "standard_conforming_strings"};
    size_t i;

    printf("= status CONNECTION_OK\n");
    printf("= db %s, user %s\n", PQdb(c), PQuser(c));
    printf("= host %s, port %s\n", PQhost(c), PQport(c));
    printf("= protocol major %d, full %d\n",
           PQprotocolVersion(c), PQfullProtocolVersion(c));
    printf("= server version %d\n", PQserverVersion(c));
    printf("= backend pid positive %s, socket open %s\n",
           tf(PQbackendPID(c) > 0), tf(PQsocket(c) >= 0));
    for (i = 0; i < sizeof(names) / sizeof(names[0]); i++)
        printf("= parameter %s = %s\n", names[i], PQparameterStatus(c, names[i]));
    printf("= transaction status %s\n",
           PQtransactionStatus(c) == PQTRANS_IDLE ? "PQTRANS_IDLE" : "not idle");
    printf("= ssl in use %s\n", tf(PQsslInUse(c)));
    printf("= error message empty %s\n", tf(PQerrorMessage(c)[0] == '\0'));
    return 0;
}

static int do_binary(PGconn *c, const char *sql, const char *n)
{
    unsigned int v = (unsigned int) strtoul(n, NULL, 10);
    unsigned char raw[4];
    const char *vals[1];
    int lens[1], fmts[1];
    PGresult *r;

    raw[0] = (v >> 24) & 0xff;
    raw[1] = (v >> 16) & 0xff;
    raw[2] = (v >> 8) & 0xff;
    raw[3] = v & 0xff;
    vals[0] = (const char *) raw;
    lens[0] = 4;
    fmts[0] = 1;
    bytes("parameter", (const char *) raw, 4);
    r = PQexecParams(c, sql, 1, NULL, vals, lens, fmts, 1);
    printf("= status %s\n", PQresStatus(PQresultStatus(r)));
    printf("= %d rows, %d columns\n", PQntuples(r), PQnfields(r));
    if (PQntuples(r) > 0 && PQnfields(r) > 0)
    {
        printf("= column 0 type %u, format %d\n",
               (unsigned) PQftype(r, 0), PQfformat(r, 0));
        bytes("value", PQgetvalue(r, 0, 0), PQgetlength(r, 0, 0));
    }
    else
        lines("error", PQresultErrorMessage(r));
    PQclear(r);
    return 0;
}

static int do_prep(PGconn *c, const char *sql, const char *arg)
{
    const char *vals[1];
    PGresult *r;
    int i;

    r = PQprepare(c, "s", sql, 0, NULL);
    printf("= prepare %s\n", PQresStatus(PQresultStatus(r)));
    PQclear(r);
    r = PQdescribePrepared(c, "s");
    printf("= describe %s\n", PQresStatus(PQresultStatus(r)));
    printf("= %d parameters, %d columns\n", PQnparams(r), PQnfields(r));
    for (i = 0; i < PQnparams(r); i++)
        printf("= parameter %d type %u\n", i, (unsigned) PQparamtype(r, i));
    for (i = 0; i < PQnfields(r); i++)
        printf("= column %d name %s, type %u\n",
               i, PQfname(r, i), (unsigned) PQftype(r, i));
    PQclear(r);
    vals[0] = arg;
    r = PQexecPrepared(c, "s", 1, vals, NULL, NULL, 0);
    show(r);
    PQclear(r);
    return 0;
}

static int do_err(PGconn *c, const char *sql)
{
    static const char letters[] = "SVCMDHPpqWstcdnFLR";
    PGresult *r = PQexec(c, sql);
    size_t i;

    printf("= status %s\n", PQresStatus(PQresultStatus(r)));
    for (i = 0; i < sizeof(letters) - 1; i++)
    {
        const char *v = PQresultErrorField(r, letters[i]);

        printf("= field %c %s\n", letters[i], v ? v : "<null>");
    }
    lines("terse", PQresultVerboseErrorMessage(r, PQERRORS_TERSE,
                                               PQSHOW_CONTEXT_ALWAYS));
    lines("sqlstate", PQresultVerboseErrorMessage(r, PQERRORS_SQLSTATE,
                                                  PQSHOW_CONTEXT_ALWAYS));
    lines("default", PQresultVerboseErrorMessage(r, PQERRORS_DEFAULT,
                                                 PQSHOW_CONTEXT_ALWAYS));
    lines("verbose", PQresultVerboseErrorMessage(r, PQERRORS_VERBOSE,
                                                 PQSHOW_CONTEXT_ALWAYS));
    PQclear(r);
    return 0;
}

static int do_escape(PGconn *c, const char *s)
{
    size_t n = strlen(s);
    char *lit = PQescapeLiteral(c, s, n);
    char *ident = PQescapeIdentifier(c, s, n);
    char *buf = malloc(2 * n + 1);
    size_t blen;
    unsigned char *enc;
    unsigned char *dec;
    size_t elen = 0, dlen = 0;
    int err = 0;

    printf("= literal %s\n", lit);
    printf("= identifier %s\n", ident);
    blen = PQescapeStringConn(c, buf, s, n, &err);
    printf("= string %s, length %lu, error %d\n", buf, (unsigned long) blen, err);
    enc = PQescapeByteaConn(c, (const unsigned char *) s, n, &elen);
    printf("= bytea %s, length %lu\n", enc, (unsigned long) elen);
    dec = PQunescapeBytea(enc, &dlen);
    printf("= back to %lu bytes, same as the input %s\n",
           (unsigned long) dlen, tf(dlen == n && memcmp(dec, s, n) == 0));
    PQfreemem(lit);
    PQfreemem(ident);
    PQfreemem(enc);
    PQfreemem(dec);
    free(buf);
    return 0;
}

/* A verifier is never printed: the shape of it is the reading. */
static int do_pw(PGconn *c, const char *user, const char *pass)
{
    static const char *algs[] = {"scram-sha-256", "md5"};
    size_t i;

    for (i = 0; i < sizeof(algs) / sizeof(algs[0]); i++)
    {
        char *v = PQencryptPasswordConn(c, pass, user, algs[i]);

        if (v == NULL)
        {
            printf("= %s refused\n", algs[i]);
            lines("error", PQerrorMessage(c));
            continue;
        }
        {
            const char *dollar = strchr(v, '$');
            const char *colon = dollar ? strchr(dollar, ':') : NULL;

            if (dollar && colon)
                printf("= %s names %.*s with %.*s iterations, total length %lu\n",
                       algs[i], (int) (dollar - v), v,
                       (int) (colon - dollar - 1), dollar + 1,
                       (unsigned long) strlen(v));
            else
                printf("= %s names %.3s, total length %lu\n",
                       algs[i], v, (unsigned long) strlen(v));
        }
        PQfreemem(v);
    }
    return 0;
}

static int do_reset(PGconn *c)
{
    int before = PQbackendPID(c);
    int after;

    printf("= before, backend pid positive %s\n", tf(before > 0));
    PQreset(c);
    after = PQbackendPID(c);
    printf("= after, status %s\n",
           PQstatus(c) == CONNECTION_OK ? "CONNECTION_OK" : "CONNECTION_BAD");
    printf("= a different backend %s\n", tf(after != before));
    printf("= db still %s, protocol still %d\n", PQdb(c), PQprotocolVersion(c));
    return 0;
}

int main(int argc, char **argv)
{
    const char *mode = argc > 1 ? argv[1] : "";
    PGconn *c;
    PGresult *r;
    int rc;

    if (strcmp(mode, "version") == 0)
    {
        printf("= PQlibVersion %d\n", PQlibVersion());
        return 0;
    }
    if (strcmp(mode, "defaults") == 0)
        return do_defaults();
    if (strcmp(mode, "parse") == 0 && argc == 3)
        return do_parse(argv[2]);
    if (strcmp(mode, "ping") == 0 && argc == 3)
        return do_ping(argv[2]);

    if (argc < 3)
    {
        fprintf(stderr, "usage: see the comment at the top of lq.c\n");
        return 2;
    }
    c = open_conn(argv[2]);
    if (c == NULL)
        return 1;

    rc = 0;
    if (strcmp(mode, "conn") == 0)
        rc = do_conn(c);
    else if (strcmp(mode, "exec") == 0 && argc == 4)
    {
        r = PQexec(c, argv[3]);
        show(r);
        if (PQresultStatus(r) != PGRES_TUPLES_OK &&
            PQresultStatus(r) != PGRES_COMMAND_OK)
            lines("error", PQresultErrorMessage(r));
        PQclear(r);
    }
    else if (strcmp(mode, "params") == 0 && argc >= 4)
    {
        r = PQexecParams(c, argv[3], argc - 4,
                         NULL, (const char **) &argv[4], NULL, NULL, 0);
        show(r);
        if (PQresultStatus(r) != PGRES_TUPLES_OK &&
            PQresultStatus(r) != PGRES_COMMAND_OK)
            lines("error", PQresultErrorMessage(r));
        PQclear(r);
    }
    else if (strcmp(mode, "binary") == 0 && argc == 5)
        rc = do_binary(c, argv[3], argv[4]);
    else if (strcmp(mode, "prep") == 0 && argc == 5)
        rc = do_prep(c, argv[3], argv[4]);
    else if (strcmp(mode, "err") == 0 && argc == 4)
        rc = do_err(c, argv[3]);
    else if (strcmp(mode, "escape") == 0 && argc == 4)
        rc = do_escape(c, argv[3]);
    else if (strcmp(mode, "pw") == 0 && argc == 5)
        rc = do_pw(c, argv[3], argv[4]);
    else if (strcmp(mode, "reset") == 0)
        rc = do_reset(c);
    else
    {
        fprintf(stderr, "usage: see the comment at the top of lq.c\n");
        rc = 2;
    }
    PQfinish(c);
    printf("= closed\n");
    return rc;
}
```

It compiles with no warnings against the headers `pg_config` points at, and running it with no arguments prints its usage and exits 2.

```console runnable
$ gcc -O2 -Wall -o lq lq.c -I"$(pg_config --includedir)" -lpq && echo "compiled with no warnings" && pg_config --version && ./lq version; ./lq 2>&1; echo "[exit $?]"
compiled with no warnings
PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
= PQlibVersion 180006
usage: see the comment at the top of lq.c
[exit 2]
```

`PQlibVersion` gives 180006, which is the same arithmetic as `PQserverVersion` on three parts -- major times ten thousand, then the minor. The library and the server happen to be the same version here. They need not be: libpq's whole reason for having that function is that a client may be older or newer than what it connects to.

## Where the library is

`pg_config` is the question "where did the packager put it", answered for the compiler.

```console runnable
$ pg_config --includedir --libdir; ls "$(pg_config --libdir)"/libpq.so*; pkg-config --modversion libpq; pkg-config --cflags --libs libpq; nm -D --defined-only "$(pg_config --libdir)/libpq.so.5" | grep -c " T PQ"
/usr/include/postgresql
/usr/lib/aarch64-linux-gnu
/usr/lib/aarch64-linux-gnu/libpq.so
/usr/lib/aarch64-linux-gnu/libpq.so.5
/usr/lib/aarch64-linux-gnu/libpq.so.5.18
18.6
-I/usr/include/postgresql -lpq
175
```

Four readings. The headers are in `/usr/include/postgresql`, which is where `libpq-fe.h` lives. The library is in `/usr/lib/aarch64-linux-gnu`, which is this machine's architecture directory. There are three names for one file -- `libpq.so` is the link the compiler follows, `libpq.so.5` is the soname the loader follows, and `libpq.so.5.18` is the file. The 5 has not changed since 2001, because the exported interface has only ever been added to.

`pkg-config` answers the same question in the form a build system wants: `-I/usr/include/postgresql -lpq` is literally the compile line this lesson uses. And 175 is the number of `PQ` functions the shared object exports, which is the size of the interface.

Everything in the course that talks to this server links that file.

```console runnable
$ file /usr/bin/psql | sed -E "s#^/usr/bin/psql: ##"; ldd /usr/lib/postgresql/18/bin/psql | grep -E "libpq|libssl" | sed -E "s/ \(0x[0-9a-f]+\)//"; for X in pg_dump pg_isready psql; do printf '%s %s\n' "$X" "$(ldd /usr/lib/postgresql/18/bin/$X | grep -c libpq)"; done
symbolic link to ../share/postgresql-common/pg_wrapper
	libpq.so.5 => /usr/lib/aarch64-linux-gnu/libpq.so.5
	libssl.so.3 => /usr/lib/aarch64-linux-gnu/libssl.so.3
pg_dump 1
pg_isready 1
psql 1
```

`/usr/bin/psql` is not a program at all. It is a symbolic link to `pg_wrapper`, a script this distribution puts in front of every client so that `psql` on a machine with three major versions installed runs the right one. That is why `ldd /usr/bin/psql` says "not a dynamic executable" -- there is nothing dynamic about a script. The real binary is under the version's own directory, and it links `libpq.so.5` and `libssl.so.3`.

`pg_dump`, `pg_isready` and `psql` each link it exactly once. There is no second client library in the distribution and no static copy inside each tool.

## Fifty options, and the environment

A connection in libpq is not a host and a port. It is a set of fifty named options, and `PQconndefaults` returns the whole set with the environment variable and compiled-in default of each.

```console runnable
$ ./lq defaults
= 50 options, 35 of them with an environment variable
= service from PGSERVICE, compiled '', dispchar ''
= user from PGUSER, compiled '', dispchar ''
= password from PGPASSWORD, compiled '', dispchar '*'
= passfile from PGPASSFILE, compiled '', dispchar ''
= channel_binding from PGCHANNELBINDING, compiled 'prefer', dispchar ''
= connect_timeout from PGCONNECT_TIMEOUT, compiled '', dispchar ''
= dbname from PGDATABASE, compiled '', dispchar ''
= host from PGHOST, compiled '', dispchar ''
= hostaddr from PGHOSTADDR, compiled '', dispchar ''
= port from PGPORT, compiled '5432', dispchar ''
= client_encoding from PGCLIENTENCODING, compiled '', dispchar ''
= options from PGOPTIONS, compiled '', dispchar ''
= application_name from PGAPPNAME, compiled '', dispchar ''
= sslmode from PGSSLMODE, compiled 'prefer', dispchar ''
= sslnegotiation from PGSSLNEGOTIATION, compiled 'postgres', dispchar ''
= sslcompression from PGSSLCOMPRESSION, compiled '0', dispchar ''
= sslcert from PGSSLCERT, compiled '', dispchar ''
= sslkey from PGSSLKEY, compiled '', dispchar ''
= sslcertmode from PGSSLCERTMODE, compiled '', dispchar ''
= sslrootcert from PGSSLROOTCERT, compiled '', dispchar ''
= sslcrl from PGSSLCRL, compiled '', dispchar ''
= sslcrldir from PGSSLCRLDIR, compiled '', dispchar ''
= sslsni from PGSSLSNI, compiled '1', dispchar ''
= requirepeer from PGREQUIREPEER, compiled '', dispchar ''
= require_auth from PGREQUIREAUTH, compiled '', dispchar ''
= min_protocol_version from PGMINPROTOCOLVERSION, compiled '', dispchar ''
= max_protocol_version from PGMAXPROTOCOLVERSION, compiled '', dispchar ''
= ssl_min_protocol_version from PGSSLMINPROTOCOLVERSION, compiled 'TLSv1.2', dispchar ''
= ssl_max_protocol_version from PGSSLMAXPROTOCOLVERSION, compiled '', dispchar ''
= gssencmode from PGGSSENCMODE, compiled 'prefer', dispchar ''
= krbsrvname from PGKRBSRVNAME, compiled 'postgres', dispchar ''
= gsslib from PGGSSLIB, compiled '', dispchar ''
= gssdelegation from PGGSSDELEGATION, compiled '0', dispchar ''
= target_session_attrs from PGTARGETSESSIONATTRS, compiled 'any', dispchar ''
= load_balance_hosts from PGLOADBALANCEHOSTS, compiled 'disable', dispchar ''
```

Thirty-five of the fifty have an environment variable. That is the mechanism behind every `PGHOST` and `PGPORT` in the course: there is no code in `psql` reading them, there is a table in libpq saying that `host` comes from `PGHOST`, and the library reads it when the option was not given.

Three things in that list are worth stopping on.

The compiled-in default of `port` is `5432`, and it is the only port anything ever assumes. Every lesson in this course has passed one explicitly because of that line.

`sslmode` defaults to `prefer` and `gssencmode` to `prefer`, which is why the message-flow lesson saw an `SSLRequest` go out on a connection that never asked for encryption: the library asks by default and accepts being told no.

And `password` is the only option whose `dispchar` is `*`. A `dispchar` exists for one reason -- a program building a connection dialog out of this list needs to know which box to draw as a password box. The library has no interface of its own, so it describes its options and lets the caller draw them.

The environment is not a convenience layer on top. It is the same table, read by the same code.

```console runnable
$ env | grep -c "^PG"; PGHOST=/home/learner/lab/lpq PGPORT=6139 PGDATABASE=postgres ./lq conn "" | head -3
0
= status CONNECTION_OK
= db postgres, user learner
= host /home/learner/lab/lpq, port 6139
```

No `PG` variables are set in this shell, and the program connected with an empty connection string. Every option came from the environment, and `PQhost` reports the socket directory it was given.

Two options do more than name a server.

```console runnable
$ PGAPPNAME=lesson PGOPTIONS="-c statement_timeout=5s" ./lq exec "host=127.0.0.1 port=6139 dbname=postgres user=learner sslmode=disable" "select current_setting('application_name') as name, current_setting('statement_timeout') as timeout" | grep -E "^= row"
= row 0 column 0 value 'lesson', length 6, null no
= row 0 column 1 value '5s', length 2, null no
```

`PGAPPNAME` became the connection's `application_name`, which is the startup-packet pair the message-flow lesson read, arriving here from an environment variable the program never looked at. `PGOPTIONS` is the escape hatch -- a string of command-line switches handed to the backend at startup -- and `statement_timeout` came out as `5s` on a connection that ran no `set`.

## A string, a URI, and what parsing is not

`PQconninfoParse` takes a connection string and hands back the options it found. It is what the library does to its own first argument, exposed so a program can do it too.

```console runnable
$ ./lq parse "host=127.0.0.1 port=6139 dbname=postgres user=learner sslmode=disable"
= user = learner
= dbname = postgres
= host = 127.0.0.1
= port = 6139
= sslmode = disable
```

The keyword form is five `keyword=value` pairs separated by spaces, and parsing them gives five options back in the library's own order rather than the order they were written.

The same connection can be written as a URI.

```console runnable
$ ./lq parse "postgresql://learner@127.0.0.1:6139/postgres?sslmode=disable&application_name=lab"; echo "--- the shorter scheme ---"; ./lq parse "postgres://learner@127.0.0.1:6139/postgres" 
= user = learner
= dbname = postgres
= host = 127.0.0.1
= port = 6139
= application_name = lab
= sslmode = disable
--- the shorter scheme ---
= user = learner
= dbname = postgres
= host = 127.0.0.1
= port = 6139
```

A URI gives exactly the same options. `learner@` is the `user`, the path is the `dbname`, and the query string carries anything else -- `sslmode` and `application_name` here, and any of the other forty-eight. The shorter `postgres://` scheme is accepted identically; both spellings have been valid since the URI form was added.

That is worth more than it looks. A URI is not a second kind of connection string with its own rules; it is a surface syntax that resolves to the same option list, which is why a driver in any language can accept one without implementing anything.

Parsing refuses two kinds of nonsense.

```console runnable
$ ./lq parse "host=127.0.0.1 nosuchkeyword=1"; echo "[exit $?]"; ./lq parse "host=127.0.0.1 port"; echo "[exit $?]"
= refused
= error invalid connection option "nosuchkeyword"
[exit 1]
= refused
= error missing "=" after "port" in connection info string
[exit 1]
```

An option that does not exist is `invalid connection option "nosuchkeyword"`, and that list of fifty is what "exists" means. A keyword with no value is `missing "=" after "port"`. Both come back through the `errmsg` argument rather than as a return value, and the function returns a null pointer, which is the C convention and the reason the program has to free that message itself.

And now the one that is easy to get wrong.

```console runnable
$ printf '%s\n' "[lab]" "host=127.0.0.1" "port=6139" "dbname=postgres" "user=learner" "sslmode=disable" > svc.conf && PGSERVICEFILE=/home/learner/lab/lpq/svc.conf ./lq parse "service=lab"; echo "--- and the same string connected ---"; PGSERVICEFILE=/home/learner/lab/lpq/svc.conf ./lq conn "service=lab" | head -3; PGSERVICEFILE=/home/learner/lab/lpq/svc.conf ./lq conn "service=nosuch" 2>&1 | head -2
= service = lab
--- and the same string connected ---
= status CONNECTION_OK
= db postgres, user learner
= host 127.0.0.1, port 6139
= status CONNECTION_BAD
= error definition of service "nosuch" not found
```

A service entry is a block in a file naming a set of options, so that a connection string can be one word. Parsing `service=lab` gave back one option, `service = lab`, and not the five the file holds. Connecting with the identical string reached host 127.0.0.1 on port 6139, which is the file being read.

So parsing a string is not resolving a connection. `PQconninfoParse` reports what the string says; the service file, the environment and the compiled-in defaults are applied when the connection is made. A service that does not exist proves the file was read at all -- `definition of service "nosuch" not found` is the library looking and not finding.

## A password the program never sees

The lab cluster trusts every connection, which is why nothing so far has needed a password. One role and one line of `pg_hba.conf` change that.

```console runnable
$ psql -w -X -h /home/learner/lab/lpq -p 6139 -d postgres -q -c "create role pw login password 'labpass'" && printf '%s\n' "host all pw 127.0.0.1/32 scram-sha-256" > pgd/pg_hba.conf.new && cat pgd/pg_hba.conf >> pgd/pg_hba.conf.new && mv pgd/pg_hba.conf.new pgd/pg_hba.conf && psql -w -X -h /home/learner/lab/lpq -p 6139 -d postgres -qtAc "select pg_reload_conf()" > /dev/null && sleep 1 && ./lq conn "host=127.0.0.1 port=6139 dbname=postgres user=pw sslmode=disable" 2>&1 | head -2
= status CONNECTION_BAD
= error connection to server at "127.0.0.1", port 6139 failed: fe_sendauth: no password supplied
```

`create role pw login password 'labpass'` and a `scram-sha-256` rule for that role from 127.0.0.1, reloaded. The connection is now refused, and the refusal is a client-side one: `fe_sendauth: no password supplied` is libpq saying it was asked for a password and had none to give. The connection reached the server, the server asked, and the library gave up before answering.

There are three ways to supply one and only one of them is any good. `password=labpass` in the connection string puts it in whatever built that string. `PGPASSWORD` puts it in the environment, where anything that can read `/proc` can read it. The third is a file.

```console runnable
$ printf '%s\n' "127.0.0.1:6139:postgres:pw:labpass" > pgpass && chmod 600 pgpass && PGPASSFILE=/home/learner/lab/lpq/pgpass ./lq conn "host=127.0.0.1 port=6139 dbname=postgres user=pw sslmode=disable" | head -3; echo "--- at the wrong mode ---"; chmod 644 pgpass && PGPASSFILE=/home/learner/lab/lpq/pgpass ./lq conn "host=127.0.0.1 port=6139 dbname=postgres user=pw sslmode=disable" 2>&1 | head -3; chmod 600 pgpass
= status CONNECTION_OK
= db postgres, user pw
= host 127.0.0.1, port 6139
--- at the wrong mode ---
WARNING: password file "/home/learner/lab/lpq/pgpass" has group or world access; permissions should be u=rw (0600) or less
= status CONNECTION_BAD
= error connection to server at "127.0.0.1", port 6139 failed: fe_sendauth: no password supplied
```

A line of `host:port:database:user:password`, at mode 600, named by `PGPASSFILE`, and the connection succeeds as `pw`. The library read the file, matched the line against the connection it was making, and sent the password; the program contains no password and no code about passwords.

At mode 644 it refuses to use the file, says so, and then fails exactly as it did with no file at all: `password file ... has group or world access`. That is the library enforcing something no part of the protocol asked it to -- a file that anyone can read is not a secret, and libpq declines to pretend otherwise. A driver in another language that implements `.pgpass` has to implement that check too, or it is not implementing `.pgpass`.

## Asking before connecting

`PQping` makes a connection, learns whether a server is there, and throws it away. It exists because the question "is the server up" is not the same as the question "can I log in".

```console runnable
$ ./lq ping "host=127.0.0.1 port=6139 dbname=postgres user=learner sslmode=disable"; ./lq ping "host=127.0.0.1 port=6999 dbname=postgres user=learner connect_timeout=2 sslmode=disable"; ./lq ping "host=127.0.0.1 nosuchkeyword=1"
= PQPING_OK
= PQPING_NO_RESPONSE
= PQPING_NO_ATTEMPT
```

Three answers from the four it has. `PQPING_OK` is a server that answered. `PQPING_NO_RESPONSE` is nothing listening on the port -- note that this took the `connect_timeout` to establish, because there is no faster way to learn it. `PQPING_NO_ATTEMPT` is the interesting one: the connection string was invalid, so the library never opened a socket, and it reports that as a different answer from a server that did not reply. The fourth, `PQPING_REJECT`, is a server that answered and refused -- too many connections, or still starting up -- which is also the server being up.

`pg_isready`, used in every lab in this course to wait for a cluster, is this function with a command line around it.

## What the library knows about a connection

```console runnable
$ ./lq conn "host=127.0.0.1 port=6139 dbname=postgres user=learner sslmode=disable"
= status CONNECTION_OK
= db postgres, user learner
= host 127.0.0.1, port 6139
= protocol major 3, full 30000
= server version 180006
= backend pid positive yes, socket open yes
= parameter server_encoding = UTF8
= parameter client_encoding = UTF8
= parameter DateStyle = ISO, MDY
= parameter is_superuser = on
= parameter standard_conforming_strings = on
= transaction status PQTRANS_IDLE
= ssl in use no
= error message empty yes
= closed
```

Fourteen readings from one connection, and every one of them is a question a driver has to be able to answer.

`PQdb`, `PQuser`, `PQhost` and `PQport` give back the connection's resolved options -- not what was passed in, but what was used. On the environment-only connection above, `PQhost` reported the socket directory; here it reports the address.

`PQprotocolVersion` is 3 and `PQfullProtocolVersion` is 30000, the second being major times ten thousand plus minor. Two lessons ago the Python driver reported the same 30000 for the same reason.

`PQserverVersion` is 180006, which is 18.0.6 in the same arithmetic. This is how a driver decides whether a feature exists: not by asking the server what it supports, but by comparing a number.

`PQbackendPID` is the process id of the backend on the other side, and the lesson prints only that it is positive, because it is different in every run. It matters for exactly one thing, which is the subject of a later lesson: a cancel request has to name the backend it wants to interrupt.

`PQsocket` is the file descriptor. A program that wants to wait on several connections at once needs it, and that is the next lesson.

`PQparameterStatus` answers from the `ParameterStatus` messages the server volunteered during the handshake -- fifteen of them, as the message-flow lesson counted. The library cached them; nothing was asked. `client_encoding` says how to decode every string that arrives, `DateStyle` how to parse a date, and `standard_conforming_strings` whether a backslash in a literal is an escape, which is about to matter.

`PQtransactionStatus` is the byte from the last `ReadyForQuery`, which is how a driver knows it is not inside a transaction without asking.

`PQsslInUse` is false, and `PQerrorMessage` on a healthy connection is the empty string -- which is why the program checks it with a comparison rather than printing it.

A connection that failed is the same object with a different status.

```console runnable
$ ./lq conn "host=127.0.0.1 port=6139 dbname=nosuch user=learner sslmode=disable"; echo "[exit $?]"
= status CONNECTION_BAD
= error connection to server at "127.0.0.1", port 6139 failed: FATAL:  database "nosuch" does not exist
[exit 1]
```

`PQconnectdb` returns a connection object whether or not it connected. `PQstatus` is `CONNECTION_BAD`, `PQerrorMessage` holds the reason, and that object still has to be passed to `PQfinish` or it leaks. The error here is the server's own `FATAL` prefixed by the library's account of where it was trying to connect -- which is the shape every connection failure takes, and why the host and port appear in a message about a missing database.

## Which server, and how long to wait

Two options turn the connection string into something more like a policy.

```console runnable
$ ./lq conn "host=127.0.0.1 port=6139 dbname=postgres user=learner sslmode=disable target_session_attrs=read-write" | head -2; ./lq conn "host=127.0.0.1 port=6139 dbname=postgres user=learner sslmode=disable target_session_attrs=read-only" | head -2; psql -w -X -h /home/learner/lab/lpq -p 6139 -d postgres -tAc "select name, setting from pg_settings where name in ('default_transaction_read_only', 'transaction_read_only') order by name"
= status CONNECTION_OK
= db postgres, user learner
= status CONNECTION_BAD
= error connection to server at "127.0.0.1", port 6139 failed: session is not read-only
default_transaction_read_only|off
transaction_read_only|off
```

`target_session_attrs=read-write` connected. `target_session_attrs=read-only` failed with `session is not read-only`, and the decision was the library's: it connected, authenticated, asked the server, and dropped the connection because the answer did not match. The server has no idea the requirement existed -- `default_transaction_read_only` and `transaction_read_only` are both `off`, which is simply the truth it reported when asked.

That matters because of the next thing.

```console runnable
$ ./lq conn "host=127.0.0.1,127.0.0.1 port=6999,6139 dbname=postgres user=learner sslmode=disable" | head -4; ./lq conn "host=127.0.0.1 port=6139 dbname=postgres user=learner sslmode=disable load_balance_hosts=random" | head -2
= status CONNECTION_OK
= db postgres, user learner
= host 127.0.0.1, port 6139
= protocol major 3, full 30000
= status CONNECTION_OK
= db postgres, user learner
```

`host` and `port` are lists. The first host here is a port nothing listens on, the second is the lab cluster, and the connection succeeded with `PQport` reporting 6139. The library tried them in order and stopped at the first that worked.

Put the two options together and you have failover with no proxy: a connection string naming three servers and `target_session_attrs=read-write` finds the primary among them, because a standby answers that it is read-only and the library moves on. `load_balance_hosts` is the other half -- `disable` by default, meaning try them in the order written, and `random` meaning shuffle first.

And a list of hosts is only useful if a dead one fails quickly.

```console runnable
$ S=$(date +%s); ./lq conn "host=10.255.255.1 port=6139 dbname=postgres user=learner connect_timeout=2 sslmode=disable" 2>&1 | head -2; E=$(date +%s); echo "gave up within five seconds: $([ $((E - S)) -le 5 ] && echo yes || echo no)"
= status CONNECTION_BAD
= error connection to server at "10.255.255.1", port 6139 failed: timeout expired
gave up within five seconds: yes
```

An address with nothing on it, with `connect_timeout=2`, gives `timeout expired` and gives it within the timeout. Without the option the default is to wait as long as the operating system's TCP stack does, which is tens of seconds, and a client with three hosts to try would spend minutes on the first.

## A result, read whole

```console runnable
$ ./lq exec "host=127.0.0.1 port=6139 dbname=postgres user=learner sslmode=disable" "select id, name from t where id <= 3 order by id"
= status PGRES_TUPLES_OK
= 3 rows, 2 columns
= column 0 name id, type 23, modifier -1, size 4, format 0
= column 1 name name, type 25, modifier -1, size -1, format 0
= row 0 column 0 value '1', length 1, null no
= row 0 column 1 value 'row 1', length 5, null no
= row 1 column 0 value '2', length 1, null no
= row 1 column 1 value 'row 2', length 5, null no
= row 2 column 0 value '3', length 1, null no
= row 2 column 1 value 'row 3', length 5, null no
= command status 'SELECT 3', tuples '3', oid 0
= closed
```

`PQexec` sends one statement and returns one result, and that result is the twelve lines above.

`PQresultStatus` is `PGRES_TUPLES_OK`, printed through `PQresStatus`, which exists to turn the enum into the name. A driver switches on the enum; a human reads the name.

`PQntuples` and `PQnfields` are the shape. Then seven per column, of which the program prints five: `PQfname` the name, `PQftype` the type's object id, `PQfmod` the type modifier, `PQfsize` the type's internal length, and `PQfformat` the format, 0 for text. These are the fields of the `RowDescription` message the message-flow lesson read, one function each.

Then `PQgetvalue`, `PQgetlength` and `PQgetisnull` per value, and the values are all strings because this is the text format and nothing asked for anything else. The integer `1` arrived as the character `1` with a length of 1.

Then the command tag, three ways. `PQcmdStatus` is the tag as the server sent it, `SELECT 3`. `PQcmdTuples` is the count parsed out of it. `PQoidValue` is 0, and is only ever not 0 for an insert into a table with object ids, which no table has had since version 12 -- it is a function that outlived its reason.

The tag is different for every kind of statement.

```console runnable
$ for S in "create table z (a int)" "insert into z values (1), (2)" "update z set a = a + 1" "delete from z where a = 2" "drop table z"; do ./lq exec "host=127.0.0.1 port=6139 dbname=postgres user=learner sslmode=disable" "$S" | grep -E "^= status|^= command"; done
= status PGRES_COMMAND_OK
= command status 'CREATE TABLE', tuples '', oid 0
= status PGRES_COMMAND_OK
= command status 'INSERT 0 2', tuples '2', oid 0
= status PGRES_COMMAND_OK
= command status 'UPDATE 2', tuples '2', oid 0
= status PGRES_COMMAND_OK
= command status 'DELETE 1', tuples '1', oid 0
= status PGRES_COMMAND_OK
= command status 'DROP TABLE', tuples '', oid 0
```

Five statements, five tags. `CREATE TABLE` and `DROP TABLE` carry no count, so `PQcmdTuples` is the empty string rather than zero -- a distinction a driver has to decide what to do with. `INSERT 0 2` carries an always-zero object id and then the count. `UPDATE 2` and `DELETE 1` carry the count alone. All five are `PGRES_COMMAND_OK`, which is the status for a statement that returned no rows, against `PGRES_TUPLES_OK` for one that did -- including one that returned zero rows.

And one distinction the interface makes awkwardly.

```console runnable
$ ./lq exec "host=127.0.0.1 port=6139 dbname=postgres user=learner sslmode=disable" "select null::text as a_null, '' as an_empty_string" | grep -E "^= row|^= column"
= column 0 name a_null, type 25, modifier -1, size -1, format 0
= column 1 name an_empty_string, type 25, modifier -1, size -1, format 0
= row 0 column 0 value '', length 0, null yes
= row 0 column 1 value '', length 0, null no
```

A null and an empty string are both `value ''` with `length 0`. The only difference is `PQgetisnull`, and there is no way around it: libpq has one buffer per field and no spare value that could mean absent. On the wire a null is a length of -1, which the library turns into an empty buffer and a flag.

A driver that maps a result into another language's types has to call `PQgetisnull` on every field it reads. One that forgets turns every null in the database into an empty string, silently, and that is a real class of bug in real drivers.

## The type behind every column

`PQftype` returns a number, and the number is a row in a catalogue the client cannot see without asking.

```console runnable
$ ./lq exec "host=127.0.0.1 port=6139 dbname=postgres user=learner sslmode=disable" "select 1::int as i, 'x'::text as t, current_date as d, 1.5::numeric as n, true as b" | grep "^= column"; psql -w -X -h /home/learner/lab/lpq -p 6139 -d postgres -c "select oid, typname, typlen from pg_type where oid in (16, 23, 25, 1082, 1700) order by oid"
= column 0 name i, type 23, modifier -1, size 4, format 0
= column 1 name t, type 25, modifier -1, size -1, format 0
= column 2 name d, type 1082, modifier -1, size 4, format 0
= column 3 name n, type 1700, modifier -1, size -1, format 0
= column 4 name b, type 16, modifier -1, size 1, format 0
 oid  | typname | typlen 
------+---------+--------
   16 | bool    |      1
   23 | int4    |      4
   25 | text    |     -1
 1082 | date    |      4
 1700 | numeric |     -1
(5 rows)
```

Five columns, five object ids, and the catalogue confirms each: 16 is `bool` with a length of 1, 23 is `int4` with 4, 25 is `text` with -1 meaning variable, 1082 is `date` with 4, and 1700 is `numeric` with -1.

The small ones are fixed in the server's own headers and will never change, which is why a driver can hard-code 23 for an integer and why `pgoutput` could send 23 and 25 in the last lesson without explaining them. An extension's type gets an object id allocated when it is installed, which is why a driver that wants to decode a `postgis` geometry has to look its type up at runtime.

`PQfsize` is the type's internal length, not the value's. The `text` column read -1 while the value in it had a length of 1.

```console runnable
$ ./lq exec "host=127.0.0.1 port=6139 dbname=postgres user=learner sslmode=disable" "select 'x'::varchar(10) as v, 1.5::numeric(8,2) as n" | grep "^= column"; psql -w -X -h /home/learner/lab/lpq -p 6139 -d postgres -q -c "create table m (v varchar(10), n numeric(8,2))" && psql -w -X -h /home/learner/lab/lpq -p 6139 -d postgres -c "select attname, atttypid, atttypmod from pg_attribute where attrelid = 'm'::regclass and attnum > 0 order by attnum"; psql -w -X -h /home/learner/lab/lpq -p 6139 -d postgres -tAc "select 524294 - 4 as stripped, (524294 - 4) >> 16 as precision, (524294 - 4) & 65535 as scale"
= column 0 name v, type 1043, modifier 14, size -1, format 0
= column 1 name n, type 1700, modifier 524294, size -1, format 0
 attname | atttypid | atttypmod 
---------+----------+-----------
 v       |     1043 |        14
 n       |     1700 |    524294
(2 rows)

524290|8|2
```

The modifier is the other half of a type. `varchar(10)` reports 1043 with a modifier of 14, and `numeric(8,2)` reports 1700 with a modifier of 524294. The same numbers are in `pg_attribute.atttypmod` for a real table's columns, because it is the same value.

Strip the four bytes of varlena header and 524290 is left; shift it right sixteen and the precision 8 appears, mask the low half and the scale 2 does. A `varchar(10)` is 10 plus the same four.

The point is not the arithmetic, which is `numeric`'s own and nobody else's. The point is that the protocol carries a four-byte integer it does not understand, the library passes it through untouched, and only code that knows the type can take it apart. A driver that wants to report "this column is a `varchar(10)`" has to implement one function per type to do it.

## A parameter, and the same query prepared

```console runnable
$ ./lq params "host=127.0.0.1 port=6139 dbname=postgres user=learner sslmode=disable" 'select id, name from t where id = $1' 3
= status PGRES_TUPLES_OK
= 1 rows, 2 columns
= column 0 name id, type 23, modifier -1, size 4, format 0
= column 1 name name, type 25, modifier -1, size -1, format 0
= row 0 column 0 value '3', length 1, null no
= row 0 column 1 value 'row 3', length 5, null no
= command status 'SELECT 1', tuples '1', oid 0
= closed
```

`PQexecParams` is the extended query protocol with a C signature. The statement text holds `$1`, the value is passed separately, and the result is read with exactly the same functions as a `PQexec` result -- which is the point of the design: the parameter changed how the statement travelled and nothing about how its answer is read.

The two lessons back read the five messages this makes. From here it is one function call.

```console runnable
$ ./lq params "host=127.0.0.1 port=6139 dbname=postgres user=learner sslmode=disable" 'select id, name from t where id > $1 and v < $2 order by id' 1 50 | grep -E "^= status|^= [0-9]|^= row"
= status PGRES_TUPLES_OK
= 3 rows, 2 columns
= row 0 column 0 value '2', length 1, null no
= row 0 column 1 value 'row 2', length 5, null no
= row 1 column 0 value '3', length 1, null no
= row 1 column 1 value 'row 3', length 5, null no
= row 2 column 0 value '4', length 1, null no
= row 2 column 1 value 'row 4', length 5, null no
```

Two parameters, passed as an array of strings, with the count as the second argument and null for the type array -- which means "let the server infer the types". The extended-query lesson read what naming them instead buys.

Parameters do not have to be text.

```console runnable
$ ./lq binary "host=127.0.0.1 port=6139 dbname=postgres user=learner sslmode=disable" 'select v from t where id = $1' 4
= parameter 4 bytes: 00 00 00 04
= status PGRES_TUPLES_OK
= 1 rows, 1 columns
= column 0 type 23, format 1
= value 4 bytes: 00 00 00 28
= closed
```

One format code of 1 on the parameter and one on the result, and the bytes are raw. The parameter 4 went out as `00 00 00 04`, four bytes big-endian, and the value came back as `00 00 00 28`, which is 40 -- the `v` column of row 4, which is 4 times 10.

That is the binary format of the extended-query lesson, from the client's side. The cost is that the program now needs a decoder per type, which is why the default is text and why `libpq` asks for text unless told otherwise.

```console runnable
$ ./lq prep "host=127.0.0.1 port=6139 dbname=postgres user=learner sslmode=disable" 'select id, name from t where id = $1' 2
= prepare PGRES_COMMAND_OK
= describe PGRES_COMMAND_OK
= 1 parameters, 2 columns
= parameter 0 type 23
= column 0 name id, type 23
= column 1 name name, type 25
= status PGRES_TUPLES_OK
= 1 rows, 2 columns
= column 0 name id, type 23, modifier -1, size 4, format 0
= column 1 name name, type 25, modifier -1, size -1, format 0
= row 0 column 0 value '2', length 1, null no
= row 0 column 1 value 'row 2', length 5, null no
= command status 'SELECT 1', tuples '1', oid 0
= closed
```

`PQprepare` names a statement, `PQdescribePrepared` reads its signature, and `PQexecPrepared` runs it.

The describe is the reading worth having. `PQnparams` is 1 and `PQparamtype(0)` is 23, which the server inferred from `id = $1` on an integer column. `PQnfields` is 2 with names and types, and none of this needed a value to be bound or a row to be returned. A driver that wants to know the shape of a statement before running it -- to allocate buffers, or to check it against what the application expects -- does it with this call.

## Every field of an error

```console runnable
$ ./lq err "host=127.0.0.1 port=6139 dbname=postgres user=learner sslmode=disable" "select nosuch from pg_class"
= status PGRES_FATAL_ERROR
= field S ERROR
= field V ERROR
= field C 42703
= field M column "nosuch" does not exist
= field D <null>
= field H <null>
= field P 8
= field p <null>
= field q <null>
= field W <null>
= field s <null>
= field t <null>
= field c <null>
= field d <null>
= field n <null>
= field F parse_relation.c
= field L 3854
= field R errorMissingColumn
= terse ERROR:  column "nosuch" does not exist at character 8
= sqlstate ERROR:  42703
= default ERROR:  column "nosuch" does not exist
= default LINE 1: select nosuch from pg_class
= default                ^
= verbose ERROR:  42703: column "nosuch" does not exist
= verbose LINE 1: select nosuch from pg_class
= verbose                ^
= verbose LOCATION:  errorMissingColumn, parse_relation.c:3854
= closed
```

A failed statement returns a result like any other, with `PGRES_FATAL_ERROR` and eighteen fields, each named by a single letter.

Six are populated here. `S` is the severity, localized; `V` is the same severity never localized, so a program can compare it. `C` is the five-character sqlstate, `42703`, and it is the only field in the list that is a contract -- the message text is translated and rewritten between versions, the sqlstate is not. `M` is the message. `P` is the position in characters, 8, which is what lets psql draw its caret. And `F`, `L` and `R` are the server's own source file, line and function, which is a detail about the server's code rather than about the query.

Twelve are null, and which ones are null is itself information, as the next block shows.

Underneath, four messages for the same error. `PQresultVerboseErrorMessage` builds each on demand, so a program can log one verbosity and show another.

`terse` is one line with the position folded into it as `at character 8`. `sqlstate` is the severity and the code and nothing else, for a log that is going to be parsed. `default` is what psql prints -- the message, the offending line, and the caret built from `P`. `verbose` is the default plus the code at the front and a `LOCATION` line built from `F`, `L` and `R`.

Those are four renderings of the same eighteen fields. Nothing was fetched again.

```console runnable
$ ./lq err "host=127.0.0.1 port=6139 dbname=postgres user=learner sslmode=disable" "insert into c values (2, null, 1)" | grep -vE "^= field (p|q|P|H) "
= status PGRES_FATAL_ERROR
= field S ERROR
= field V ERROR
= field C 23502
= field M null value in column "email" of relation "c" violates not-null constraint
= field D Failing row contains (2, null, 1).
= field W <null>
= field s public
= field t c
= field c email
= field d <null>
= field n <null>
= field F execMain.c
= field L 2213
= field R ReportNotNullViolationError
= terse ERROR:  null value in column "email" of relation "c" violates not-null constraint
= sqlstate ERROR:  23502
= default ERROR:  null value in column "email" of relation "c" violates not-null constraint
= default DETAIL:  Failing row contains (2, null, 1).
= verbose ERROR:  23502: null value in column "email" of relation "c" violates not-null constraint
= verbose DETAIL:  Failing row contains (2, null, 1).
= verbose SCHEMA NAME:  public
= verbose TABLE NAME:  c
= verbose COLUMN NAME:  email
= verbose LOCATION:  ReportNotNullViolationError, execMain.c:2213
= closed
```

A different failure fills in different fields. A not-null violation has `C` of `23502`, a `D` detail naming the failing row, and -- the new part -- `s`, `t` and `c`, the schema, table and column. The server knows which column, so it says which column, and a program that wants to attach an error to a form field has it without parsing the message.

The verbose rendering shows the same three as `SCHEMA NAME`, `TABLE NAME` and `COLUMN NAME` lines. It is the same data, printed.

## Three constraints, three codes

```console runnable
$ ./lq err "host=127.0.0.1 port=6139 dbname=postgres user=learner sslmode=disable" "insert into c values (1, 'two@lab', 1)" | grep -E "^= field (C|M|D|n|s|t) "; echo "--- and a check ---"; ./lq err "host=127.0.0.1 port=6139 dbname=postgres user=learner sslmode=disable" "insert into c values (3, 'three@lab', 0)" | grep -E "^= field (C|M|D|n|s|t) "
= field C 23505
= field M duplicate key value violates unique constraint "c_pkey"
= field D Key (id)=(1) already exists.
= field s public
= field t c
= field n c_pkey
--- and a check ---
= field C 23514
= field M new row for relation "c" violates check constraint "c_n_check"
= field D Failing row contains (3, three@lab, 0).
= field s public
= field t c
= field n c_n_check
```

A unique violation is `23505`, names the constraint `c_pkey` in `n`, and puts the conflicting key in `D`. A check violation is `23514`, names `c_n_check`, and puts the whole failing row in `D`. Both fill in `s` and `t`.

Three constraints, three codes, three sets of fields, and in every case the code and the constraint name are machine-readable while the message is not. An application that wants to say "that email is already taken" matches `23505` and the constraint name, never the English.

## Escaping, and the three functions that do it

Sometimes a value cannot be a parameter -- an identifier, or a fragment going into a statement that is being built. The library has four functions for it and they are not interchangeable.

```console runnable
$ ./lq escape "host=127.0.0.1 port=6139 dbname=postgres user=learner sslmode=disable" "O'Reilly" | grep -E "^= literal|^= identifier|^= string"
= literal 'O''Reilly'
= identifier "O'Reilly"
= string O''Reilly, length 9, error 0
```

For the input `O'Reilly`: `PQescapeLiteral` returns `'O''Reilly'`, a complete token with its quotes, the inner quote doubled. `PQescapeIdentifier` returns `"O'Reilly"`, a complete name in double quotes with the single quote untouched, because a single quote means nothing inside a quoted name. `PQescapeStringConn` returns `O''Reilly` with no quotes at all, and a length, having written into a buffer the caller allocated.

That last one is the trap. It escapes the contents and leaves the quoting to you, which is the older interface and the one that produces an injectable statement when somebody forgets a quote. The two that return a whole token are the ones to reach for.

```console runnable
$ ./lq escape "host=127.0.0.1 port=6139 dbname=postgres user=learner sslmode=disable" 'a \ backslash' | grep -E "^= literal|^= string"; ./lq escape "host=127.0.0.1 port=6139 dbname=postgres user=learner sslmode=disable" "plain" | grep -E "^= literal|^= string"
= literal  E'a \\ backslash'
= string a \ backslash, length 13, error 0
= literal 'plain'
= string plain, length 5, error 0
```

A backslash makes the difference visible. `PQescapeLiteral` returned ` E'a \\ backslash'` -- an `E` prefix, the backslash doubled, and a leading space. The space is there because an `E` is a token and a token cannot be glued to whatever the program wrote before it.

`PQescapeStringConn` returned the backslash unchanged, because `standard_conforming_strings` is on and a plain quoted string does not treat a backslash as an escape. Same input, same connection, two different answers -- because one is producing a literal and choosing its own quoting, and the other is producing contents for quotes it knows nothing about.

The plain string got neither an `E` nor a space. The library adds them only when the value needs them, which means the output of these functions depends on the value, the encoding, and a server setting, and none of that is something a program should be reimplementing.

```console runnable
$ ./lq escape "host=127.0.0.1 port=6139 dbname=postgres user=learner sslmode=disable" "two words" | grep -E "^= bytea|^= back"
= bytea \x74776f20776f726473, length 21
= back to 9 bytes, same as the input yes
```

`bytea` is the fourth. `PQescapeByteaConn` turns nine bytes into the 21-character hex form, and `PQunescapeBytea` turns it back, giving the same nine bytes. The round trip is the test, because a `bytea` is the one type where a client holding bytes has to get them through a text protocol without a parameter.

## A verifier the client computes

```console runnable
$ ./lq pw "host=127.0.0.1 port=6139 dbname=postgres user=learner sslmode=disable" pwuser labpass; psql -w -X -h /home/learner/lab/lpq -p 6139 -d postgres -tAc "select rolname, left(rolpassword, 13) as method, length(rolpassword) as len from pg_authid where rolname = 'pw'"
= scram-sha-256 names SCRAM-SHA-256 with 4096 iterations, total length 133
= md5 names md5, total length 35
= closed
pw|SCRAM-SHA-256|133
```

`PQencryptPasswordConn` is the only function in libpq that does cryptography on the client's behalf, and it exists for one reason: `alter role ... password 'something'` sends the password to the server in the clear, inside a statement that the server may well log. Computing the verifier locally and sending that instead means the password never leaves the machine it was typed on.

The lesson prints the shape and not the value. The SCRAM answer names `SCRAM-SHA-256` with 4096 iterations in a 133-character string -- the method, the iteration count, a salt and two keys. The md5 answer is 35 characters, which is `md5` and 32 hex digits, and is there only for servers old enough to want it.

The role created earlier has a verifier of exactly that shape, 133 characters beginning with `SCRAM-SHA-256`, because `create role ... password 'labpass'` had the server do the same computation. Reading the first thirteen characters and the length is the whole of what should ever be read of one.

## Reconnecting on the same handle

```console runnable
$ ./lq reset "host=127.0.0.1 port=6139 dbname=postgres user=learner sslmode=disable"
= before, backend pid positive yes
= after, status CONNECTION_OK
= a different backend yes
= db still postgres, protocol still 3
= closed
```

`PQreset` closes the connection and opens a new one with the same options, in place. The handle the program holds stays valid, which is why it exists: a long-running program that holds a connection in a structure somewhere does not want every pointer to it invalidated by a network blip.

What comes back is a new session on a different backend -- a different process id, and therefore no temporary tables, no prepared statements, no session settings and no transaction. The options are unchanged, so the database and the protocol version are the same. Reconnecting is cheap to ask for and expensive in what it discards, and the nineteen messages of the message-flow lesson are what it costs on the wire.

## What psql says about itself

```console runnable
$ psql -w -X -h /home/learner/lab/lpq -p 6139 -d postgres -c "\\conninfo" 2>&1 | sed -E "s/^( Backend PID +\| )[0-9]+/\1MASKED/"; psql -w -X -h /home/learner/lab/lpq -p 6139 -d postgres -tAc "select version()" | cut -c1-40
            Connection Information
      Parameter       |         Value         
----------------------+-----------------------
 Database             | postgres
 Client User          | learner
 Socket Directory     | /home/learner/lab/lpq
 Server Port          | 6139
 Options              | 
 Protocol Version     | 3.0
 Password Used        | false
 GSSAPI Authenticated | false
 Backend PID          | MASKED
 SSL Connection       | false
 Superuser            | on
 Hot Standby          | off
(12 rows)

PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26
```

`\conninfo` is psql printing its own `PQ` readings, and every row of it has appeared above under a function name: the database from `PQdb`, the client user from `PQuser`, the socket directory from `PQhost`, the port from `PQport`, the protocol version from `PQprotocolVersion`, the backend process id from `PQbackendPID`, the SSL state from `PQsslInUse`.

`Password Used` is `false`, which is `PQconnectionUsedPassword` -- a function that exists because a program that was given a password and connected without needing one may want to know.

There is nothing in psql's view that the library did not hand it.

## What the server logged

```console runnable
$ grep -cE "^(LOG|STATEMENT):" lab.log; grep -cE "^LOG:  statement: " lab.log; grep -cE "^LOG:  execute " lab.log; grep -E "^LOG:  statement: " lab.log | tail -3
43
29
4
LOG:  statement: insert into c values (3, 'three@lab', 0)
LOG:  statement: select rolname, left(rolpassword, 13) as method, length(rolpassword) as len from pg_authid where rolname = 'pw'
LOG:  statement: select version()
```

Forty-three logged lines for the whole lesson, of which 29 are `statement:` and 4 are `execute:`.

The split is exactly the protocol split. Every `PQexec` and every psql command is a simple `Query`, logged as `statement:`. Every `PQexecParams` and `PQexecPrepared` is the extended protocol, logged as `execute:`.

```console runnable
$ grep -E "^LOG:  execute" lab.log | tail -3; grep -cE "^DETAIL:  parameters" lab.log
LOG:  execute <unnamed>: select id, name from t where id > $1 and v < $2 order by id
LOG:  execute <unnamed>: select v from t where id = $1
LOG:  execute s: select id, name from t where id = $1
0
```

The four execute lines name the statement. Three are `<unnamed>` -- the two `PQexecParams` calls and the binary one, which all parse into the unnamed statement. The fourth is `s`, which is the name `PQprepare` gave it, and the line is the `PQexecPrepared` that followed.

The logged text still holds `$1`, because the statement is logged as parsed and the values travelled separately. There are no `parameters:` lines, because those come from `log_min_duration_statement` and not from `log_statement` -- which the extended-query lesson established, and which is still true when the client is a C program instead of psql.

So the log, read from this side, is a census of which half of the protocol each call used. That is the whole of what choosing `PQexec` over `PQexecParams` does.

## MySQL, where the library is in the program

The other server engine has a client library with the same job and a different history. In this node you cannot write a program against it, and the reason is worth reading rather than asserting.

```console runnable
$ for X in mysql_config mariadb_config; do printf '%s %s\n' "$X" "$(command -v $X || echo MISSING)"; done; ls /usr/include/mysql/mysql.h 2>&1 | head -1; ls "$(pg_config --libdir)"/libmysqlclient.so* 2>&1 | head -1; ldd /usr/bin/mysql | grep -icE "mysqlclient"; ldd /usr/bin/mysql | grep -iE "ssl" | sed -E "s/ \(0x[0-9a-f]+\)//"
mysql_config MISSING
mariadb_config MISSING
ls: cannot access '/usr/include/mysql/mysql.h': No such file or directory
ls: cannot access '/usr/lib/aarch64-linux-gnu/libmysqlclient.so*': No such file or directory
0
	libssl.so.3 => /usr/lib/aarch64-linux-gnu/libssl.so.3
```

No `mysql_config`, no `mariadb_config`, no `mysql.h`, no `libmysqlclient.so`, and the `mysql` client program itself links no such library -- only `libssl`.

That adds up to one fact: the client program has the library built into it statically, and the development package that would let you compile your own is not installed. A client library and a client program are different deliverables, and here one is present and the other is not. There is no honest way to show that engine's C API in this sandbox, so the lesson does not pretend to.

What can be read is what the client reports about itself, which is the same set of questions `PQ` functions answer.

```console runnable
$ mysql learner -e "status" 2>&1 | sed -E "s/^(Uptime|Threads|Connection id|Current pager|Using delimiter|TCP port).*/\1 MASKED/" | grep -vE "^--------------|^$|^mysql  Ver"; mysql --version
Connection id MASKED
Current database:	learner
Current user:		learner@localhost
SSL:			Not in use
Current pager MASKED
Using outfile:		''
Using delimiter MASKED
Server version:		8.4.11-0ubuntu0.26.04.1 (Ubuntu)
Protocol version:	10
Connection:		Localhost via UNIX socket
Server characterset:	utf8mb4
Db     characterset:	utf8mb4
Client characterset:	utf8mb4
Conn.  characterset:	utf8mb4
UNIX socket:		/var/run/mysqld/mysqld.sock
Uptime MASKED
Threads MASKED
mysql  Ver 8.4.11-0ubuntu0.26.04.1 for Linux on aarch64 ((Ubuntu))
```

`status` is that client's `\conninfo`. The current database and user, the SSL state, the server version, the protocol version 10, the connection as `Localhost via UNIX socket`, and the socket path.

Two differences from the readings above stand out. The protocol version is 10 and has been since 2001, because that protocol negotiates capabilities as a bitmask rather than versioning itself -- so there is no `PQfullProtocolVersion` equivalent to read, and no minor version to compare.

And there are four character sets rather than one `client_encoding`: the server's, the database's, the client's, and the connection's. Three of them are separately settable, because the encoding of what you send, the encoding the server converts it to, and the collation it compares with are three decisions there and one here.

## SQLite, where the library is the engine

```console runnable
$ sqlite3 :memory: "select sqlite_version() as version, sqlite_source_id() as source_id" -cmd ".mode line" | head -4; ls /usr/include/sqlite3.h 2>&1 | head -1; ls "$(pg_config --libdir)"/libsqlite3.so* ; ldd /usr/bin/sqlite3 | grep sqlite3 | sed -E "s/ \(0x[0-9a-f]+\)//"; sqlite3 :memory: "pragma compile_options" | wc -l; sqlite3 :memory: "pragma compile_options" | head -6
  version = 3.46.1
source_id = 2024-08-13 09:16:08 c9c2ab54ba1f5f46360f1b4f35d849cd3f080e6fc2b6c60e91b16c63f69aalt1
ls: cannot access '/usr/include/sqlite3.h': No such file or directory
/usr/lib/aarch64-linux-gnu/libsqlite3.so.0
/usr/lib/aarch64-linux-gnu/libsqlite3.so.0.8.6
	libsqlite3.so.0 => /usr/lib/aarch64-linux-gnu/libsqlite3.so.0
59
ALLOW_ROWID_IN_VIEW
ATOMIC_INTRINSICS=1
COMPILER=gcc-15.2.0
DEFAULT_AUTOVACUUM
DEFAULT_CACHE_SIZE=-2000
DEFAULT_FILE_FORMAT=4
```

The file based engine has no client library, because the library is the whole engine. `sqlite3_open`, `sqlite3_prepare_v2`, `sqlite3_step`, `sqlite3_column_*` and `sqlite3_finalize` are not a client of anything; they are the database.

The same package split shows up: `libsqlite3.so.0` is installed, `sqlite3.h` is not, and the `sqlite3` shell links the shared object. So the shell is a program with the engine loaded into its own address space, which is exactly what any other program using that engine is. There is no difference in kind between the shell and an application, where here there is all the difference in the world between `psql` and the server.

59 compile options are the configuration, baked in at build time rather than read from a file, because there is no server process to have a configuration.

## The three engines side by side

This server has a client library that is a client: it speaks a versioned protocol to a separate process, it carries a table of fifty options with environment variables and defaults, it resolves service files and password files on the caller's behalf, and it hands back a result object with eighteen error fields and three functions per value. Everything it does is in service of the gap between two processes.

The other server engine has a client library with the same shape and a different division -- one protocol version for twenty-five years, capabilities as bits, three character sets instead of one encoding -- and in this node it exists only inside the client program.

The file based engine has no gap to bridge. Its library is the engine, so a connection is opening a file, a statement is a function call, and there is nothing to version.

What is the same in all three is the division of labour inside the client. In every one of them, the thing that frames a statement and its answer is separate from the thing that knows what the values mean -- which is why libpq can hand you a type object id it has never heard of, a type modifier it cannot take apart, and a `bytea` in hex, and still be a complete interface. The library's job is to get the bytes across correctly. Knowing what they are is yours.

## Clearing up

```console runnable
$ cd /home/learner/lab/lpq && pg_ctl -D pgd -m fast stop > /dev/null 2>&1; cd /home/learner/lab && rm -rf lpq && ls -A /home/learner/lab; ps -eo args | grep -c "[p]ostgres -D"
lq.c
1
```

The lab cluster is stopped and its directory is gone. Only the source file is left in the lab directory, and the course cluster's postmaster is the one `postgres -D` still running.

```quiz
id: q-lq-parse-is-not-resolve
question: With `PGSERVICEFILE` set and the service defined, `PQconninfoParse("service=lab")` printed one option, `service = lab`. Why not the five options the file holds?
options:
  - text: Parsing a string is not resolving a connection, and the service file is read when the connection is made
    correct: true
    explain: The same string handed to `PQconnectdb` connected to host 127.0.0.1 on port 6139, so the file was read - just later. `PQconninfoParse` reports the string, and a missing service is not an error until a connection asks for it.
  - text: The service file was not found, so the option was left as written
    why: A missing file is reported. `service=nosuch` with the same `PGSERVICEFILE` failed with `definition of service "nosuch" not found`, which is the file being read and the entry not being in it.
  - text: A service entry is expanded only by psql, not by the library
    why: psql has no connection logic of its own; it calls the same `PQconnectdb`. The expansion is in the library, which is why a C program three lines long gets it for free.
  - text: Service expansion needs `PGSERVICE` rather than a `service=` keyword
    why: Both work, and both are in the defaults list as the same option under its environment variable. The keyword was accepted; it was simply not expanded at parse time.
```
```quiz
id: q-lq-the-leading-space
question: For a plain string `PQescapeLiteral` returned `'plain'`, but for one holding a backslash it returned a literal beginning with a space, ` E'a \\ backslash'`. What is the space for?
options:
  - text: An `E` prefix is a token, and a token cannot be glued to whatever the program wrote before it, so the library puts a space in front of its own output
    correct: true
    explain: Concatenating `where x=` with `E'...'` would give `where x=E'...'`, which parses, but concatenating an identifier or a keyword with it would not. The space makes the returned text safe to paste anywhere a value goes.
  - text: It separates the quotes from the value, which an escaped string needs
    why: The quotes are already around the value in both cases. The only difference between the two returns is the `E` and the space, and the plain string got neither.
  - text: It marks the string as having been escaped, so a second call can skip it
    why: Nothing reads it back. `PQescapeLiteral` has no way to tell an escaped string from an unescaped one and would escape its own output again.
  - text: The connection had `standard_conforming_strings` on, and the space is how libpq signals that
    why: The setting decided that an `E` was needed at all, since a plain quoted string no longer treats a backslash as an escape. It does not explain a space, which is there for the text around the value.
```
```quiz
id: q-lq-three-escaping-functions
question: For the input `O'Reilly`, `PQescapeLiteral` gave `'O''Reilly'`, `PQescapeIdentifier` gave `"O'Reilly"` and `PQescapeStringConn` gave `O''Reilly`. What distinguishes the third?
options:
  - text: It escapes the contents and nothing else, so the caller supplies the quotes, which is why its output has none
    correct: true
    explain: The other two return a complete token, quotes included, and choose the quoting rule - single quotes with doubling for a value, double quotes for a name. `PQescapeStringConn` writes into a buffer you own and leaves the quoting to you, which is the older interface and the easier one to get wrong.
  - text: It escapes for an identifier rather than a value
    why: That is `PQescapeIdentifier`, which returned the name in double quotes with the single quote left alone, because a single quote means nothing inside a double-quoted name.
  - text: It is the only one of the three that depends on the connection
    why: All three take the connection, because all three need its encoding and its `standard_conforming_strings` setting. The name `Conn` is on the oldest one; it is not the distinction.
  - text: It returns a length rather than a string
    why: It returns the length of what it wrote, which is 9 here, but what it wrote is the escaped contents. The length is a convenience, not the difference.
```
```quiz
id: q-lq-dispchar-star
question: In the fifty options `PQconndefaults` reports, `password` is the only one with `dispchar` set to `*`. What does that tell a program?
options:
  - text: That the option's value should not be shown on screen if the program is asking a person for it
    correct: true
    explain: The field exists for exactly one purpose - a program that builds a connection dialog from the defaults list needs to know which box to turn into a password box. The library has no interface of its own, so it describes its options and lets the caller draw them.
  - text: That the option accepts a wildcard, so one value can match several servers
    why: That is the password file's syntax, where a `*` in a field matches anything. It has nothing to do with the option's `dispchar`.
  - text: That the value is required and must be supplied
    why: Nothing in the list is required; a connection with no password works whenever the server does not ask for one. There is no required flag in a `PQconninfoOption`.
  - text: That the library will never read it from the environment
    why: It reads it from `PGPASSWORD`, which is in the same row. That is in fact the discouraged way to pass one, and the password file exists because of it.
```
```quiz
id: q-lq-execute-names-in-the-log
question: The log held four `execute` lines - three for `<unnamed>` and one for a statement named `s`. Which calls produced which?
options:
  - text: Each `PQexecParams` and `PQexecPrepared` on an unnamed statement logged `<unnamed>`, and `PQprepare` with the name `s` is what put a name in the fourth
    correct: true
    explain: The three unnamed lines come from the two `PQexecParams` calls and the `binary` run, which all parse into the unnamed statement. `PQprepare(c, "s", ...)` names one, and the `PQexecPrepared` that follows is logged with that name.
  - text: psql produced the unnamed ones and the C program the named one
    why: psql's statements are logged as `statement:`, not `execute:`. All 29 statement lines are psql's and the four execute lines are the program's.
  - text: The unnamed ones are failures, retried under a name
    why: All four succeeded. An error would appear as an `ERROR` line with a `STATEMENT` line after it, and the counts of both are in the log census.
  - text: Every libpq call uses the extended protocol, so a `PQexec` logs an execute line too
    why: A `PQexec` sends a simple `Query` and is logged as `statement:`. Only the parameterized and prepared calls use the extended protocol, which is why exactly four lines say `execute`.
```
```quiz
id: q-lq-null-against-empty
question: A select of `null::text` and `''` gave two columns that both read `value '', length 0`. One had `null yes` and the other `null no`. What follows for a program?
options:
  - text: That `PQgetvalue` cannot distinguish them, and only `PQgetisnull` can, because a null is represented by an empty string in the result buffer
    correct: true
    explain: The library has one buffer per field and no spare value to mean absent, so it answers the question separately. A driver that maps results to a language's own types has to call `PQgetisnull` for every field or it will turn every null into an empty string.
  - text: That a null column is not sent at all, so the program must count columns carefully
    why: The column is there, with a name and a type and a format, and the row has a value for it. What the wire carries for a null is a length of -1, which the library turns into an empty buffer.
  - text: That the two are the same value in this server, and the distinction is in the client
    why: The server distinguishes them completely - `is null` is true for one and false for the other. The flattening happens in the result buffer, and `PQgetisnull` is how the library undoes it.
  - text: That `PQgetlength` of 0 means null, and of more than 0 means a value
    why: Both read 0 here, which is the whole problem. An empty string and a null have the same length in this interface.
```
```quiz
id: q-lq-the-type-modifier
question: A `varchar(10)` column reported `type 1043, modifier 14`. Where does 14 come from, and who is meant to read it?
options:
  - text: The declared length plus four bytes of overhead, and only code that knows the type can take it apart, which is why the library passes it through untouched
    correct: true
    explain: The catalogue holds the same 14 in `pg_attribute.atttypmod`, and `numeric(8,2)` holds 524294 in the same column - strip four and the high half is the precision 8, the low half the scale 2. A modifier is a type-private integer; the protocol and the library only carry it.
  - text: The number of bytes the value will occupy on the wire
    why: The `size` field is that one, and it read -1 here, meaning variable. The value `x` arrived with a length of 1.
  - text: The maximum number of characters, which libpq adjusts by four for the length word
    why: libpq adjusts nothing. 14 is the number the server stored when the column was declared, and the four bytes are the varlena header the type's own code accounts for.
  - text: A code identifying the collation, since a `varchar` has one
    why: Collation is not in a row description at all. The seven fields are name, table, column number, type, length, modifier and format.
```
```quiz
id: q-lq-who-refused-read-only
question: A connection with `target_session_attrs=read-only` failed with `session is not read-only`. Which side made that decision?
options:
  - text: The client library, after connecting and asking the server whether the session was read-only
    correct: true
    explain: The connection was made, authenticated, and then dropped by libpq because the answer did not match what the caller asked for. The server has no idea the requirement existed - `default_transaction_read_only` and `transaction_read_only` are both `off`, which is simply the truth it reported.
  - text: The server, which refuses a connection whose requested attributes it cannot satisfy
    why: Nothing in the startup packet names the attribute. It is a client option, which is why it appears in the defaults list under `PGTARGETSESSIONATTRS` and not in `pg_settings`.
  - text: The connection never reached the server, because the option is checked locally
    why: It cannot be checked locally. The library has to connect to find out, which is why the same option with several hosts is how a client finds a primary among them.
  - text: The pooler between them, which routes read-only sessions elsewhere
    why: There is no pooler here. The program connects straight to the port the lab cluster listens on.
```
```quiz
id: q-lq-no-mysql-client-library
question: The node has the `mysql` client program but no `mysql_config`, no `mysql.h` and no `libmysqlclient.so`, while `ldd` shows the client linking only `libssl`. What does that add up to?
options:
  - text: The client program has the library built into it, and the files needed to write your own client are a separate package that is not installed
    correct: true
    explain: A client library and a client program are different deliverables. Here the program is complete and the development files are absent, so a C program against that engine cannot be compiled in this node at all - which is the honest state of it, and the reason the lesson reads the client's own `status` output instead.
  - text: That engine has no client library, and every client speaks the protocol itself
    why: It has one, and it is what the `mysql` program is built on. It is simply linked statically here, so there is no shared object to find.
  - text: The library is there but under a name `ldd` does not report
    why: The search covered both the header and the shared object by name and found neither, and the count of `mysqlclient` lines in the client's own linkage is 0.
  - text: The `mysql_config` program is only shipped on the server side, so its absence says nothing
    why: It is shipped with the development package, alongside the header, and its job is to print the flags a compiler needs. All three are missing together, which is the single fact.
```

## What to remember

- libpq exports 175 functions whose names begin with `PQ`, and about twenty of them are ordinary use. `psql`, `pg_dump` and `pg_isready` each link `libpq.so.5` exactly once; there is no second client library in the distribution and no static copy inside each tool.
- `/usr/bin/psql` on this distribution is a symbolic link to `pg_wrapper`, a script that picks the right version's binary, which is why `ldd` on it says "not a dynamic executable". The real binary is under the version's own directory.
- `pg_config --includedir --libdir` is where the packager put the headers and the library, and `pkg-config --cflags --libs libpq` prints the compile line directly. Three names -- `libpq.so`, `libpq.so.5`, `libpq.so.5.18` -- are the compiler's link, the loader's soname and the file.
- A connection is not a host and a port but a set of fifty named options. `PQconndefaults` returns all of them with each one's environment variable and compiled-in default; 35 of the 50 have an environment variable, and that table is the whole mechanism behind `PGHOST` and `PGPORT`.
- The compiled-in default of `port` is 5432, `sslmode` and `gssencmode` default to `prefer` -- which is why an `SSLRequest` goes out on a connection that never asked for encryption -- and `password` is the only option whose `dispchar` is `*`, so that a program building a dialog knows which box to hide.
- A URI and a keyword string resolve to the same option list. `postgresql://user@host:port/db?sslmode=disable` and the five `keyword=value` pairs produce identical output from `PQconninfoParse`, and `postgres://` is accepted identically.
- Parsing a string is not resolving a connection. `PQconninfoParse("service=lab")` gives back one option, `service = lab`; the service file, the environment and the defaults are applied when the connection is made. A service that is not in the file fails at connection time with `definition of service ... not found`.
- `fe_sendauth: no password supplied` is a client-side refusal, not a server one. The connection reached the server, the server asked for a password, and the library had none.
- A password file is a line of `host:port:database:user:password` named by `PGPASSFILE`, and libpq refuses to use one that is group or world readable, warns, and then fails as if there were no file. Nothing in the protocol asked it to check that; a driver that implements `.pgpass` has to implement the check too.
- `PQping` answers four ways, and two of them are not about the server. `PQPING_NO_ATTEMPT` means the connection string was invalid so no socket was opened, and `PQPING_REJECT` means the server answered and refused, which is still the server being up. `pg_isready` is this function with a command line.
- `PQhost` and `PQport` report the options that were used, not the ones that were passed. On a connection made entirely from the environment, `PQhost` reports the socket directory it found there.
- `PQprotocolVersion` is 3, `PQfullProtocolVersion` is 30000 and `PQserverVersion` is 180006 -- major times ten thousand plus the rest. A driver decides whether a feature exists by comparing that number, not by asking the server.
- `PQparameterStatus` answers out of the fifteen `ParameterStatus` messages the server volunteered during the handshake. The library cached them; nothing is asked at call time.
- `PQconnectdb` returns a connection object whether or not it connected. A failed one has `PQstatus` of `CONNECTION_BAD`, the reason in `PQerrorMessage`, and still has to be passed to `PQfinish`.
- `target_session_attrs=read-only` was refused by the library, not the server, after connecting and asking. The server has no idea the requirement existed. Combined with a `host` and `port` list tried in order, that is failover with no proxy -- and `connect_timeout` is what makes a dead host in the list cheap.
- One result object answers everything about a statement. `PQresultStatus` and `PQresStatus` for the status, `PQntuples` and `PQnfields` for the shape, five functions per column for the `RowDescription` fields, three per value, and `PQcmdStatus`, `PQcmdTuples` and `PQoidValue` for the tag.
- `PGRES_COMMAND_OK` is a statement that returned no rows and `PGRES_TUPLES_OK` one that did, including one that returned zero. `CREATE TABLE` leaves `PQcmdTuples` an empty string rather than zero, because its tag carries no count.
- A null and an empty string are both `value ''` with `length 0`. Only `PQgetisnull` separates them, because libpq has one buffer per field and no spare value meaning absent. A driver that forgets turns every null into an empty string, silently.
- `PQftype` is a type's object id -- 16, 23, 25, 1082 and 1700 are `bool`, `int4`, `text`, `date` and `numeric` -- and the small ones are fixed in the server's headers, which is why a driver can hard-code them. An extension's type gets its id at install time and has to be looked up.
- A type modifier is a type-private integer the protocol carries and the library passes through. 14 on a `varchar(10)` is the length plus four; 524294 on a `numeric(8,2)` is the same four plus the precision in the high half and the scale in the low half. Only code that knows the type can take it apart.
- `PQexecParams` is the extended query protocol with a C signature, and its result is read with exactly the same functions as a `PQexec` result. Passing null for the type array means the server infers the types.
- `PQprepare`, `PQdescribePrepared` and `PQexecPrepared` are the named-statement path. The describe answers `PQnparams`, `PQparamtype` and the result columns with nothing bound and no row returned, which is how a driver reads a statement's signature before running it.
- An error result carries eighteen single-letter fields. `C`, the five-character sqlstate, is the only one that is a contract; the message text is translated and rewritten between versions. `V` is the severity never localized, `P` the character position psql's caret is built from, and `F`, `L` and `R` the server's own source location.
- Which fields are null is information. A not-null violation fills in `s`, `t` and `c` -- schema, table and column -- a unique violation fills in `n` with the constraint name and `D` with the conflicting key, and a check violation fills in `n` and the whole failing row. `23502`, `23505` and `23514` are the three codes.
- `PQresultVerboseErrorMessage` builds a message at any of four verbosities from the fields already in hand. Terse, sqlstate, default and verbose are four renderings of the same eighteen fields, and nothing is fetched again.
- The three escaping functions are not interchangeable. `PQescapeLiteral` and `PQescapeIdentifier` return a complete token with its own quoting; `PQescapeStringConn` escapes only the contents and leaves the quoting to the caller, which is the older interface and the one that produces an injectable statement when somebody forgets a quote.
- `PQescapeLiteral` returns ` E'...'` with a leading space when the value needs the `E` prefix, because an `E` is a token that cannot be glued to whatever the program wrote before it. `PQescapeStringConn` leaves a backslash alone under `standard_conforming_strings`, so the same input gives two different answers on the same connection.
- `PQescapeByteaConn` and `PQunescapeBytea` are the round trip for bytes, because `bytea` is the one type where a client holding bytes has to get them through a text protocol without a parameter.
- `PQencryptPasswordConn` is the only cryptography libpq does for the caller, and it exists so that `alter role ... password` need not send a password the server may log. The SCRAM answer is 133 characters naming the method and 4096 iterations; the shape and the length are all that should ever be read of a verifier.
- `PQreset` reconnects in place with the same options, so the handle stays valid. What comes back is a new session on a different backend -- no temporary tables, no prepared statements, no session settings -- at the cost of the nineteen messages a handshake takes.
- psql's `\conninfo` is psql printing its own `PQ` readings, row for row. `Password Used` is `PQconnectionUsedPassword`, which exists because a program given a password may want to know it was not needed.
- The log's split is the protocol's split. Every `PQexec` and every psql command is logged as `statement:`; every `PQexecParams` and `PQexecPrepared` as `execute:`, with `<unnamed>` for the unnamed statement and the name `PQprepare` gave for a named one. The logged text still holds `$1`, and parameters appear only with `log_min_duration_statement`.
- The other server engine's client library has the same job and a different division -- protocol version 10 unchanged since 2001, capabilities as a bitmask rather than a version, and four character sets where this one has a single `client_encoding`. In this node it exists only statically inside the client program, with no header and no `mysql_config`, so a C program cannot be compiled against it here.
- The file based engine has no client library because the library is the engine. The shell links `libsqlite3.so.0` and is therefore a program with the engine in its own address space, which is what any other program using it is -- there is no difference in kind between the shell and an application, where there is every difference between `psql` and the server.
- In all three the division inside the client is the same. The thing that frames a statement and its answer is separate from the thing that knows what the values mean, which is why libpq can hand back a type object id it has never heard of, a modifier it cannot take apart and a `bytea` in hex, and still be a complete interface.

## Practical tasks

```task
id: p-lq-connecting-and-what-the-library-knows
title: "Connecting, and what the library knows"
folder: /home/learner/lab/lq-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/lq-t1
  cd /home/learner/lab/lq-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f conn.txt parse.txt pass.txt where.txt lq initdb.log lab.log svc.conf pgpass
  cat > lq.c <<'CEOF'
  /*
   * lq.c -- libpq by hand, for the lesson on the client library.
   *
   * Build: gcc -O2 -Wall -o lq lq.c -I"$(pg_config --includedir)" -lpq
   *
   * Modes:
   *   version                           what the library reports about itself
   *   defaults                          PQconndefaults: the options and their environment variables
   *   parse <conninfo|uri>              PQconninfoParse: what a string becomes
   *   ping <conninfo>                   PQping, without opening a session
   *   conn <conninfo>                   what the library knows about a live connection
   *   exec <conninfo> <sql>             PQexec, and every reading a PGresult offers
   *   params <conninfo> <sql> [arg...]  PQexecParams with text parameters
   *   binary <conninfo> <sql> <n>       one integer parameter and one result, in binary
   *   prep <conninfo> <sql> <arg>       PQprepare, PQdescribePrepared, PQexecPrepared
   *   err <conninfo> <sql>              every error field, and four verbosities
   *   escape <conninfo> <text>          the four escaping functions
   *   reset <conninfo>                  PQreset, and the backend it lands on
   *   pw <conninfo> <user> <password>   PQencryptPasswordConn, read without printing it
   *
   * Every line the program writes begins with "= ", so a reading of the
   * library is never confused with output from the server.
   */
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>
  #include <libpq-fe.h>
  static const char *tf(int b)
  {
      return b ? "yes" : "no";
  }
  /* A connection, or a printed reason there is none. */
  static PGconn *open_conn(const char *info)
  {
      PGconn *c = PQconnectdb(info);
      if (PQstatus(c) != CONNECTION_OK)
      {
          printf("= status CONNECTION_BAD\n");
          printf("= error %s", PQerrorMessage(c));
          PQfinish(c);
          return NULL;
      }
      return c;
  }
  /* One line per newline-free piece of a message libpq built. */
  static void lines(const char *tag, const char *s)
  {
      const char *p = s;
      if (s == NULL)
      {
          printf("= %s <null>\n", tag);
          return;
      }
      while (*p)
      {
          const char *nl = strchr(p, '\n');
          int n = nl ? (int) (nl - p) : (int) strlen(p);
          if (n > 0)
              printf("= %s %.*s\n", tag, n, p);
          if (!nl)
              break;
          p = nl + 1;
      }
  }
  /* Everything a PGresult will tell you. */
  static void show(PGresult *r)
  {
      int i, j;
      printf("= status %s\n", PQresStatus(PQresultStatus(r)));
      printf("= %d rows, %d columns\n", PQntuples(r), PQnfields(r));
      for (i = 0; i < PQnfields(r); i++)
          printf("= column %d name %s, type %u, modifier %d, size %d, format %d\n",
                 i, PQfname(r, i), (unsigned) PQftype(r, i), PQfmod(r, i),
                 PQfsize(r, i), PQfformat(r, i));
      for (i = 0; i < PQntuples(r); i++)
          for (j = 0; j < PQnfields(r); j++)
              printf("= row %d column %d value '%s', length %d, null %s\n",
                     i, j, PQgetvalue(r, i, j), PQgetlength(r, i, j),
                     tf(PQgetisnull(r, i, j)));
      printf("= command status '%s', tuples '%s', oid %u\n",
             PQcmdStatus(r), PQcmdTuples(r), (unsigned) PQoidValue(r));
  }
  static void bytes(const char *tag, const char *p, int n)
  {
      int i;
      printf("= %s %d bytes:", tag, n);
      for (i = 0; i < n; i++)
          printf(" %02x", (unsigned char) p[i]);
      printf("\n");
  }
  static int do_defaults(void)
  {
      PQconninfoOption *o, *opts = PQconndefaults();
      int all = 0, env = 0;
      if (opts == NULL)
      {
          printf("= PQconndefaults returned nothing\n");
          return 1;
      }
      for (o = opts; o->keyword; o++)
      {
          all++;
          if (o->envvar)
              env++;
      }
      printf("= %d options, %d of them with an environment variable\n", all, env);
      for (o = opts; o->keyword; o++)
          if (o->envvar)
              printf("= %s from %s, compiled '%s', dispchar '%s'\n",
                     o->keyword, o->envvar,
                     o->compiled ? o->compiled : "", o->dispchar);
      PQconninfoFree(opts);
      return 0;
  }
  static int do_parse(const char *s)
  {
      char *err = NULL;
      PQconninfoOption *o, *opts = PQconninfoParse(s, &err);
      if (opts == NULL)
      {
          printf("= refused\n");
          lines("error", err);
          if (err)
              PQfreemem(err);
          return 1;
      }
      for (o = opts; o->keyword; o++)
          if (o->val)
              printf("= %s = %s\n", o->keyword, o->val);
      PQconninfoFree(opts);
      return 0;
  }
  static int do_ping(const char *info)
  {
      const char *n;
      switch (PQping(info))
      {
          case PQPING_OK:
              n = "PQPING_OK";
              break;
          case PQPING_REJECT:
              n = "PQPING_REJECT";
              break;
          case PQPING_NO_RESPONSE:
              n = "PQPING_NO_RESPONSE";
              break;
          default:
              n = "PQPING_NO_ATTEMPT";
              break;
      }
      printf("= %s\n", n);
      return 0;
  }
  static int do_conn(PGconn *c)
  {
      const char *names[] = {"server_encoding", "client_encoding", "DateStyle",
                             "is_superuser", "standard_conforming_strings"};
      size_t i;
      printf("= status CONNECTION_OK\n");
      printf("= db %s, user %s\n", PQdb(c), PQuser(c));
      printf("= host %s, port %s\n", PQhost(c), PQport(c));
      printf("= protocol major %d, full %d\n",
             PQprotocolVersion(c), PQfullProtocolVersion(c));
      printf("= server version %d\n", PQserverVersion(c));
      printf("= backend pid positive %s, socket open %s\n",
             tf(PQbackendPID(c) > 0), tf(PQsocket(c) >= 0));
      for (i = 0; i < sizeof(names) / sizeof(names[0]); i++)
          printf("= parameter %s = %s\n", names[i], PQparameterStatus(c, names[i]));
      printf("= transaction status %s\n",
             PQtransactionStatus(c) == PQTRANS_IDLE ? "PQTRANS_IDLE" : "not idle");
      printf("= ssl in use %s\n", tf(PQsslInUse(c)));
      printf("= error message empty %s\n", tf(PQerrorMessage(c)[0] == '\0'));
      return 0;
  }
  static int do_binary(PGconn *c, const char *sql, const char *n)
  {
      unsigned int v = (unsigned int) strtoul(n, NULL, 10);
      unsigned char raw[4];
      const char *vals[1];
      int lens[1], fmts[1];
      PGresult *r;
      raw[0] = (v >> 24) & 0xff;
      raw[1] = (v >> 16) & 0xff;
      raw[2] = (v >> 8) & 0xff;
      raw[3] = v & 0xff;
      vals[0] = (const char *) raw;
      lens[0] = 4;
      fmts[0] = 1;
      bytes("parameter", (const char *) raw, 4);
      r = PQexecParams(c, sql, 1, NULL, vals, lens, fmts, 1);
      printf("= status %s\n", PQresStatus(PQresultStatus(r)));
      printf("= %d rows, %d columns\n", PQntuples(r), PQnfields(r));
      if (PQntuples(r) > 0 && PQnfields(r) > 0)
      {
          printf("= column 0 type %u, format %d\n",
                 (unsigned) PQftype(r, 0), PQfformat(r, 0));
          bytes("value", PQgetvalue(r, 0, 0), PQgetlength(r, 0, 0));
      }
      else
          lines("error", PQresultErrorMessage(r));
      PQclear(r);
      return 0;
  }
  static int do_prep(PGconn *c, const char *sql, const char *arg)
  {
      const char *vals[1];
      PGresult *r;
      int i;
      r = PQprepare(c, "s", sql, 0, NULL);
      printf("= prepare %s\n", PQresStatus(PQresultStatus(r)));
      PQclear(r);
      r = PQdescribePrepared(c, "s");
      printf("= describe %s\n", PQresStatus(PQresultStatus(r)));
      printf("= %d parameters, %d columns\n", PQnparams(r), PQnfields(r));
      for (i = 0; i < PQnparams(r); i++)
          printf("= parameter %d type %u\n", i, (unsigned) PQparamtype(r, i));
      for (i = 0; i < PQnfields(r); i++)
          printf("= column %d name %s, type %u\n",
                 i, PQfname(r, i), (unsigned) PQftype(r, i));
      PQclear(r);
      vals[0] = arg;
      r = PQexecPrepared(c, "s", 1, vals, NULL, NULL, 0);
      show(r);
      PQclear(r);
      return 0;
  }
  static int do_err(PGconn *c, const char *sql)
  {
      static const char letters[] = "SVCMDHPpqWstcdnFLR";
      PGresult *r = PQexec(c, sql);
      size_t i;
      printf("= status %s\n", PQresStatus(PQresultStatus(r)));
      for (i = 0; i < sizeof(letters) - 1; i++)
      {
          const char *v = PQresultErrorField(r, letters[i]);
          printf("= field %c %s\n", letters[i], v ? v : "<null>");
      }
      lines("terse", PQresultVerboseErrorMessage(r, PQERRORS_TERSE,
                                                 PQSHOW_CONTEXT_ALWAYS));
      lines("sqlstate", PQresultVerboseErrorMessage(r, PQERRORS_SQLSTATE,
                                                    PQSHOW_CONTEXT_ALWAYS));
      lines("default", PQresultVerboseErrorMessage(r, PQERRORS_DEFAULT,
                                                   PQSHOW_CONTEXT_ALWAYS));
      lines("verbose", PQresultVerboseErrorMessage(r, PQERRORS_VERBOSE,
                                                   PQSHOW_CONTEXT_ALWAYS));
      PQclear(r);
      return 0;
  }
  static int do_escape(PGconn *c, const char *s)
  {
      size_t n = strlen(s);
      char *lit = PQescapeLiteral(c, s, n);
      char *ident = PQescapeIdentifier(c, s, n);
      char *buf = malloc(2 * n + 1);
      size_t blen;
      unsigned char *enc;
      unsigned char *dec;
      size_t elen = 0, dlen = 0;
      int err = 0;
      printf("= literal %s\n", lit);
      printf("= identifier %s\n", ident);
      blen = PQescapeStringConn(c, buf, s, n, &err);
      printf("= string %s, length %lu, error %d\n", buf, (unsigned long) blen, err);
      enc = PQescapeByteaConn(c, (const unsigned char *) s, n, &elen);
      printf("= bytea %s, length %lu\n", enc, (unsigned long) elen);
      dec = PQunescapeBytea(enc, &dlen);
      printf("= back to %lu bytes, same as the input %s\n",
             (unsigned long) dlen, tf(dlen == n && memcmp(dec, s, n) == 0));
      PQfreemem(lit);
      PQfreemem(ident);
      PQfreemem(enc);
      PQfreemem(dec);
      free(buf);
      return 0;
  }
  /* A verifier is never printed: the shape of it is the reading. */
  static int do_pw(PGconn *c, const char *user, const char *pass)
  {
      static const char *algs[] = {"scram-sha-256", "md5"};
      size_t i;
      for (i = 0; i < sizeof(algs) / sizeof(algs[0]); i++)
      {
          char *v = PQencryptPasswordConn(c, pass, user, algs[i]);
          if (v == NULL)
          {
              printf("= %s refused\n", algs[i]);
              lines("error", PQerrorMessage(c));
              continue;
          }
          {
              const char *dollar = strchr(v, '$');
              const char *colon = dollar ? strchr(dollar, ':') : NULL;
              if (dollar && colon)
                  printf("= %s names %.*s with %.*s iterations, total length %lu\n",
                         algs[i], (int) (dollar - v), v,
                         (int) (colon - dollar - 1), dollar + 1,
                         (unsigned long) strlen(v));
              else
                  printf("= %s names %.3s, total length %lu\n",
                         algs[i], v, (unsigned long) strlen(v));
          }
          PQfreemem(v);
      }
      return 0;
  }
  static int do_reset(PGconn *c)
  {
      int before = PQbackendPID(c);
      int after;
      printf("= before, backend pid positive %s\n", tf(before > 0));
      PQreset(c);
      after = PQbackendPID(c);
      printf("= after, status %s\n",
             PQstatus(c) == CONNECTION_OK ? "CONNECTION_OK" : "CONNECTION_BAD");
      printf("= a different backend %s\n", tf(after != before));
      printf("= db still %s, protocol still %d\n", PQdb(c), PQprotocolVersion(c));
      return 0;
  }
  int main(int argc, char **argv)
  {
      const char *mode = argc > 1 ? argv[1] : "";
      PGconn *c;
      PGresult *r;
      int rc;
      if (strcmp(mode, "version") == 0)
      {
          printf("= PQlibVersion %d\n", PQlibVersion());
          return 0;
      }
      if (strcmp(mode, "defaults") == 0)
          return do_defaults();
      if (strcmp(mode, "parse") == 0 && argc == 3)
          return do_parse(argv[2]);
      if (strcmp(mode, "ping") == 0 && argc == 3)
          return do_ping(argv[2]);
      if (argc < 3)
      {
          fprintf(stderr, "usage: see the comment at the top of lq.c\n");
          return 2;
      }
      c = open_conn(argv[2]);
      if (c == NULL)
          return 1;
      rc = 0;
      if (strcmp(mode, "conn") == 0)
          rc = do_conn(c);
      else if (strcmp(mode, "exec") == 0 && argc == 4)
      {
          r = PQexec(c, argv[3]);
          show(r);
          if (PQresultStatus(r) != PGRES_TUPLES_OK &&
              PQresultStatus(r) != PGRES_COMMAND_OK)
              lines("error", PQresultErrorMessage(r));
          PQclear(r);
      }
      else if (strcmp(mode, "params") == 0 && argc >= 4)
      {
          r = PQexecParams(c, argv[3], argc - 4,
                           NULL, (const char **) &argv[4], NULL, NULL, 0);
          show(r);
          if (PQresultStatus(r) != PGRES_TUPLES_OK &&
              PQresultStatus(r) != PGRES_COMMAND_OK)
              lines("error", PQresultErrorMessage(r));
          PQclear(r);
      }
      else if (strcmp(mode, "binary") == 0 && argc == 5)
          rc = do_binary(c, argv[3], argv[4]);
      else if (strcmp(mode, "prep") == 0 && argc == 5)
          rc = do_prep(c, argv[3], argv[4]);
      else if (strcmp(mode, "err") == 0 && argc == 4)
          rc = do_err(c, argv[3]);
      else if (strcmp(mode, "escape") == 0 && argc == 4)
          rc = do_escape(c, argv[3]);
      else if (strcmp(mode, "pw") == 0 && argc == 5)
          rc = do_pw(c, argv[3], argv[4]);
      else if (strcmp(mode, "reset") == 0)
          rc = do_reset(c);
      else
      {
          fprintf(stderr, "usage: see the comment at the top of lq.c\n");
          rc = 2;
      }
      PQfinish(c);
      printf("= closed\n");
      return rc;
  }
  CEOF
goal: |
  Build the program, connect four ways, and read what the library knows.
  
  Write four files in this folder.
  
  In `conn.txt`, after the compile line: the port the cluster is on, what `PQlibVersion`
  reports, the first line of the options census, the five options named `host`, `port`,
  `password`, `sslmode` and `target_session_attrs` from that census, the whole of what
  `conn` reports for a live connection, the first three lines of a connection made from
  `PGHOST`, `PGPORT` and `PGDATABASE` alone, the two rows a query gets with `PGAPPNAME`
  and `PGOPTIONS` set, and what a connection to a database that does not exist reports.
  
  In `parse.txt`: the options `PQconninfoParse` finds in the keyword string, the ones it
  finds in the equivalent URI, the two refusals an unknown keyword and a keyword with no
  value get, the options it finds in `service=task` with a service file in place, the
  first three lines of connecting with that same string, and the first two lines of
  connecting to a service that is not in the file.
  
  In `pass.txt`: what `PQping` answers for the live cluster, for a port nothing listens
  on, and for an invalid string; the first two lines a role that needs a password gets
  with none supplied; the first three with a password file at mode 600; the first three
  with the same file at mode 644; the first two lines of `target_session_attrs` set to
  `read-write` and then to `read-only`; the first three lines of a connection whose host
  list begins with a dead port; and the first two lines of a connection to an address
  that does not answer, with a `connect_timeout` of 2.
  
  In `where.txt`: the include and library directories, every `libpq.so` name in that
  directory, the version and the compile flags `pkg-config` reports, how many `PQ`
  functions the shared object exports, what `/usr/bin/psql` actually is, the `libpq` and
  `libssl` lines the real binary links, and how many `libpq` lines each of `pg_dump`,
  `pg_isready` and `psql` links.
  
hints:
  - 'The program''s modes are listed in the comment at the top of `lq.c`.'
  - 'A mode that takes a connection string takes it as its second argument, so `./lq conn "$C"` is the shape.'
  - '`PGSERVICEFILE` has to be set on the same command, since the library reads it when it connects.'
  - '`chmod 644` on the password file is enough to make libpq refuse it; put the mode back afterwards.'
solution: |
  cd /home/learner/lab/lq-t1
  W=/home/learner/lab/lq-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 6140" "unix_socket_directories = '$W'" "listen_addresses = '127.0.0.1'" "log_line_prefix = ''" "autovacuum = off" "log_statement = 'all'" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 6140 -d postgres -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 6140 -d postgres"
  C="host=127.0.0.1 port=6140 dbname=postgres user=learner sslmode=disable"
  gcc -O2 -Wall -o lq lq.c -I"$(pg_config --includedir)" -lpq && echo "compiled with no warnings" >> conn.txt
  $Q -q -c "create table t (id int primary key, v int, name text)" -c "insert into t select i, i * 10, 'row ' || i from generate_series(1, 5) as i"
  $Q -q -c "create table c (id int primary key, email text unique not null, n int check (n > 0))" -c "insert into c values (1, 'one@lab', 5)"
  $Q -tAc "select current_setting('port') as the_port" >> conn.txt
  ./lq version >> conn.txt
  ./lq defaults | head -1 >> conn.txt
  ./lq defaults | grep -E "^= (host|port|password|sslmode|target_session_attrs) " >> conn.txt
  ./lq conn "$C" >> conn.txt
  PGHOST=/home/learner/lab/lq-t1 PGPORT=6140 PGDATABASE=postgres ./lq conn "" | head -3 >> conn.txt
  PGAPPNAME=task PGOPTIONS="-c statement_timeout=7s" ./lq exec "$C" "select current_setting('application_name') as name, current_setting('statement_timeout') as timeout" | grep "^= row" >> conn.txt
  ./lq conn "host=127.0.0.1 port=6140 dbname=nosuch user=learner sslmode=disable" >> conn.txt
  ./lq parse "$C" >> parse.txt
  ./lq parse "postgresql://learner@127.0.0.1:6140/postgres?sslmode=disable&application_name=task" >> parse.txt
  ./lq parse "host=127.0.0.1 nosuchkeyword=1" >> parse.txt
  ./lq parse "host=127.0.0.1 port" >> parse.txt
  printf '%s\n' "[task]" "host=127.0.0.1" "port=6140" "dbname=postgres" "user=learner" "sslmode=disable" > svc.conf
  PGSERVICEFILE=/home/learner/lab/lq-t1/svc.conf ./lq parse "service=task" >> parse.txt
  PGSERVICEFILE=/home/learner/lab/lq-t1/svc.conf ./lq conn "service=task" | head -3 >> parse.txt
  PGSERVICEFILE=/home/learner/lab/lq-t1/svc.conf ./lq conn "service=nosuch" 2>&1 | head -2 >> parse.txt
  ./lq ping "$C" >> pass.txt
  ./lq ping "host=127.0.0.1 port=6998 dbname=postgres user=learner connect_timeout=2 sslmode=disable" >> pass.txt
  ./lq ping "host=127.0.0.1 nosuchkeyword=1" >> pass.txt
  $Q -q -c "create role pw login password 'labpass'"
  printf '%s\n' "host all pw 127.0.0.1/32 scram-sha-256" > pgd/pg_hba.conf.new
  cat pgd/pg_hba.conf >> pgd/pg_hba.conf.new
  mv pgd/pg_hba.conf.new pgd/pg_hba.conf
  $Q -qtAc "select pg_reload_conf()" > /dev/null
  sleep 1
  ./lq conn "host=127.0.0.1 port=6140 dbname=postgres user=pw sslmode=disable" 2>&1 | head -2 >> pass.txt
  printf '%s\n' "127.0.0.1:6140:postgres:pw:labpass" > pgpass
  chmod 600 pgpass
  PGPASSFILE=/home/learner/lab/lq-t1/pgpass ./lq conn "host=127.0.0.1 port=6140 dbname=postgres user=pw sslmode=disable" | head -3 >> pass.txt
  chmod 644 pgpass
  PGPASSFILE=/home/learner/lab/lq-t1/pgpass ./lq conn "host=127.0.0.1 port=6140 dbname=postgres user=pw sslmode=disable" 2>&1 | head -3 >> pass.txt
  chmod 600 pgpass
  ./lq conn "$C target_session_attrs=read-write" | head -2 >> pass.txt
  ./lq conn "$C target_session_attrs=read-only" | head -2 >> pass.txt
  ./lq conn "host=127.0.0.1,127.0.0.1 port=6998,6140 dbname=postgres user=learner sslmode=disable" | head -3 >> pass.txt
  ./lq conn "host=10.255.255.1 port=6140 dbname=postgres user=learner connect_timeout=2 sslmode=disable" 2>&1 | head -2 >> pass.txt
  pg_config --includedir --libdir >> where.txt
  ls "$(pg_config --libdir)"/libpq.so* >> where.txt
  pkg-config --modversion libpq >> where.txt
  pkg-config --cflags --libs libpq >> where.txt
  nm -D --defined-only "$(pg_config --libdir)/libpq.so.5" | grep -c " T PQ" >> where.txt
  file /usr/bin/psql | sed -E "s#^/usr/bin/psql: ##" >> where.txt
  ldd /usr/lib/postgresql/18/bin/psql | grep -E "libpq|libssl" | sed -E "s/ \(0x[0-9a-f]+\)//" >> where.txt
  for X in pg_dump pg_isready psql; do printf '%s %s\n' "$X" "$(ldd /usr/lib/postgresql/18/bin/$X | grep -c libpq)" >> where.txt; done
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "the program and a connection"
    run: cd /home/learner/lab/lq-t1 && test -s conn.txt && cat conn.txt
    expect: |
      compiled with no warnings
      6140
      = PQlibVersion 180006
      = 50 options, 35 of them with an environment variable
      = password from PGPASSWORD, compiled '', dispchar '*'
      = host from PGHOST, compiled '', dispchar ''
      = port from PGPORT, compiled '5432', dispchar ''
      = sslmode from PGSSLMODE, compiled 'prefer', dispchar ''
      = target_session_attrs from PGTARGETSESSIONATTRS, compiled 'any', dispchar ''
      = status CONNECTION_OK
      = db postgres, user learner
      = host 127.0.0.1, port 6140
      = protocol major 3, full 30000
      = server version 180006
      = backend pid positive yes, socket open yes
      = parameter server_encoding = UTF8
      = parameter client_encoding = UTF8
      = parameter DateStyle = ISO, MDY
      = parameter is_superuser = on
      = parameter standard_conforming_strings = on
      = transaction status PQTRANS_IDLE
      = ssl in use no
      = error message empty yes
      = closed
      = status CONNECTION_OK
      = db postgres, user learner
      = host /home/learner/lab/lq-t1, port 6140
      = row 0 column 0 value 'task', length 4, null no
      = row 0 column 1 value '7s', length 2, null no
      = status CONNECTION_BAD
      = error connection to server at "127.0.0.1", port 6140 failed: FATAL:  database "nosuch" does not exist
  - name: "a string, a URI and a service"
    run: cd /home/learner/lab/lq-t1 && test -s parse.txt && cat parse.txt
    expect: |
      = user = learner
      = dbname = postgres
      = host = 127.0.0.1
      = port = 6140
      = sslmode = disable
      = user = learner
      = dbname = postgres
      = host = 127.0.0.1
      = port = 6140
      = application_name = task
      = sslmode = disable
      = refused
      = error invalid connection option "nosuchkeyword"
      = refused
      = error missing "=" after "port" in connection info string
      = service = task
      = status CONNECTION_OK
      = db postgres, user learner
      = host 127.0.0.1, port 6140
      = status CONNECTION_BAD
      = error definition of service "nosuch" not found
  - name: "a password, a ping and which server"
    run: cd /home/learner/lab/lq-t1 && test -s pass.txt && cat pass.txt
    expect: |
      = PQPING_OK
      = PQPING_NO_RESPONSE
      = PQPING_NO_ATTEMPT
      = status CONNECTION_BAD
      = error connection to server at "127.0.0.1", port 6140 failed: fe_sendauth: no password supplied
      = status CONNECTION_OK
      = db postgres, user pw
      = host 127.0.0.1, port 6140
      WARNING: password file "/home/learner/lab/lq-t1/pgpass" has group or world access; permissions should be u=rw (0600) or less
      = status CONNECTION_BAD
      = error connection to server at "127.0.0.1", port 6140 failed: fe_sendauth: no password supplied
      = status CONNECTION_OK
      = db postgres, user learner
      = status CONNECTION_BAD
      = error connection to server at "127.0.0.1", port 6140 failed: session is not read-only
      = status CONNECTION_OK
      = db postgres, user learner
      = host 127.0.0.1, port 6140
      = status CONNECTION_BAD
      = error connection to server at "10.255.255.1", port 6140 failed: timeout expired
  - name: "where the library is"
    run: cd /home/learner/lab/lq-t1 && test -s where.txt && cat where.txt
    expect: |
      /usr/include/postgresql
      /usr/lib/aarch64-linux-gnu
      /usr/lib/aarch64-linux-gnu/libpq.so
      /usr/lib/aarch64-linux-gnu/libpq.so.5
      /usr/lib/aarch64-linux-gnu/libpq.so.5.18
      18.6
      -I/usr/include/postgresql -lpq
      175
      symbolic link to ../share/postgresql-common/pg_wrapper
      	libpq.so.5 => /usr/lib/aarch64-linux-gnu/libpq.so.5
      	libssl.so.3 => /usr/lib/aarch64-linux-gnu/libssl.so.3
      pg_dump 1
      pg_isready 1
      psql 1
```

```task
id: p-lq-a-result-its-types-and-its-parameters
title: "A result, its types and its parameters"
folder: /home/learner/lab/lq-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/lq-t2
  cd /home/learner/lab/lq-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f result.txt types.txt params.txt log.txt lq initdb.log lab.log svc.conf pgpass
  cat > lq.c <<'CEOF'
  /*
   * lq.c -- libpq by hand, for the lesson on the client library.
   *
   * Build: gcc -O2 -Wall -o lq lq.c -I"$(pg_config --includedir)" -lpq
   *
   * Modes:
   *   version                           what the library reports about itself
   *   defaults                          PQconndefaults: the options and their environment variables
   *   parse <conninfo|uri>              PQconninfoParse: what a string becomes
   *   ping <conninfo>                   PQping, without opening a session
   *   conn <conninfo>                   what the library knows about a live connection
   *   exec <conninfo> <sql>             PQexec, and every reading a PGresult offers
   *   params <conninfo> <sql> [arg...]  PQexecParams with text parameters
   *   binary <conninfo> <sql> <n>       one integer parameter and one result, in binary
   *   prep <conninfo> <sql> <arg>       PQprepare, PQdescribePrepared, PQexecPrepared
   *   err <conninfo> <sql>              every error field, and four verbosities
   *   escape <conninfo> <text>          the four escaping functions
   *   reset <conninfo>                  PQreset, and the backend it lands on
   *   pw <conninfo> <user> <password>   PQencryptPasswordConn, read without printing it
   *
   * Every line the program writes begins with "= ", so a reading of the
   * library is never confused with output from the server.
   */
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>
  #include <libpq-fe.h>
  static const char *tf(int b)
  {
      return b ? "yes" : "no";
  }
  /* A connection, or a printed reason there is none. */
  static PGconn *open_conn(const char *info)
  {
      PGconn *c = PQconnectdb(info);
      if (PQstatus(c) != CONNECTION_OK)
      {
          printf("= status CONNECTION_BAD\n");
          printf("= error %s", PQerrorMessage(c));
          PQfinish(c);
          return NULL;
      }
      return c;
  }
  /* One line per newline-free piece of a message libpq built. */
  static void lines(const char *tag, const char *s)
  {
      const char *p = s;
      if (s == NULL)
      {
          printf("= %s <null>\n", tag);
          return;
      }
      while (*p)
      {
          const char *nl = strchr(p, '\n');
          int n = nl ? (int) (nl - p) : (int) strlen(p);
          if (n > 0)
              printf("= %s %.*s\n", tag, n, p);
          if (!nl)
              break;
          p = nl + 1;
      }
  }
  /* Everything a PGresult will tell you. */
  static void show(PGresult *r)
  {
      int i, j;
      printf("= status %s\n", PQresStatus(PQresultStatus(r)));
      printf("= %d rows, %d columns\n", PQntuples(r), PQnfields(r));
      for (i = 0; i < PQnfields(r); i++)
          printf("= column %d name %s, type %u, modifier %d, size %d, format %d\n",
                 i, PQfname(r, i), (unsigned) PQftype(r, i), PQfmod(r, i),
                 PQfsize(r, i), PQfformat(r, i));
      for (i = 0; i < PQntuples(r); i++)
          for (j = 0; j < PQnfields(r); j++)
              printf("= row %d column %d value '%s', length %d, null %s\n",
                     i, j, PQgetvalue(r, i, j), PQgetlength(r, i, j),
                     tf(PQgetisnull(r, i, j)));
      printf("= command status '%s', tuples '%s', oid %u\n",
             PQcmdStatus(r), PQcmdTuples(r), (unsigned) PQoidValue(r));
  }
  static void bytes(const char *tag, const char *p, int n)
  {
      int i;
      printf("= %s %d bytes:", tag, n);
      for (i = 0; i < n; i++)
          printf(" %02x", (unsigned char) p[i]);
      printf("\n");
  }
  static int do_defaults(void)
  {
      PQconninfoOption *o, *opts = PQconndefaults();
      int all = 0, env = 0;
      if (opts == NULL)
      {
          printf("= PQconndefaults returned nothing\n");
          return 1;
      }
      for (o = opts; o->keyword; o++)
      {
          all++;
          if (o->envvar)
              env++;
      }
      printf("= %d options, %d of them with an environment variable\n", all, env);
      for (o = opts; o->keyword; o++)
          if (o->envvar)
              printf("= %s from %s, compiled '%s', dispchar '%s'\n",
                     o->keyword, o->envvar,
                     o->compiled ? o->compiled : "", o->dispchar);
      PQconninfoFree(opts);
      return 0;
  }
  static int do_parse(const char *s)
  {
      char *err = NULL;
      PQconninfoOption *o, *opts = PQconninfoParse(s, &err);
      if (opts == NULL)
      {
          printf("= refused\n");
          lines("error", err);
          if (err)
              PQfreemem(err);
          return 1;
      }
      for (o = opts; o->keyword; o++)
          if (o->val)
              printf("= %s = %s\n", o->keyword, o->val);
      PQconninfoFree(opts);
      return 0;
  }
  static int do_ping(const char *info)
  {
      const char *n;
      switch (PQping(info))
      {
          case PQPING_OK:
              n = "PQPING_OK";
              break;
          case PQPING_REJECT:
              n = "PQPING_REJECT";
              break;
          case PQPING_NO_RESPONSE:
              n = "PQPING_NO_RESPONSE";
              break;
          default:
              n = "PQPING_NO_ATTEMPT";
              break;
      }
      printf("= %s\n", n);
      return 0;
  }
  static int do_conn(PGconn *c)
  {
      const char *names[] = {"server_encoding", "client_encoding", "DateStyle",
                             "is_superuser", "standard_conforming_strings"};
      size_t i;
      printf("= status CONNECTION_OK\n");
      printf("= db %s, user %s\n", PQdb(c), PQuser(c));
      printf("= host %s, port %s\n", PQhost(c), PQport(c));
      printf("= protocol major %d, full %d\n",
             PQprotocolVersion(c), PQfullProtocolVersion(c));
      printf("= server version %d\n", PQserverVersion(c));
      printf("= backend pid positive %s, socket open %s\n",
             tf(PQbackendPID(c) > 0), tf(PQsocket(c) >= 0));
      for (i = 0; i < sizeof(names) / sizeof(names[0]); i++)
          printf("= parameter %s = %s\n", names[i], PQparameterStatus(c, names[i]));
      printf("= transaction status %s\n",
             PQtransactionStatus(c) == PQTRANS_IDLE ? "PQTRANS_IDLE" : "not idle");
      printf("= ssl in use %s\n", tf(PQsslInUse(c)));
      printf("= error message empty %s\n", tf(PQerrorMessage(c)[0] == '\0'));
      return 0;
  }
  static int do_binary(PGconn *c, const char *sql, const char *n)
  {
      unsigned int v = (unsigned int) strtoul(n, NULL, 10);
      unsigned char raw[4];
      const char *vals[1];
      int lens[1], fmts[1];
      PGresult *r;
      raw[0] = (v >> 24) & 0xff;
      raw[1] = (v >> 16) & 0xff;
      raw[2] = (v >> 8) & 0xff;
      raw[3] = v & 0xff;
      vals[0] = (const char *) raw;
      lens[0] = 4;
      fmts[0] = 1;
      bytes("parameter", (const char *) raw, 4);
      r = PQexecParams(c, sql, 1, NULL, vals, lens, fmts, 1);
      printf("= status %s\n", PQresStatus(PQresultStatus(r)));
      printf("= %d rows, %d columns\n", PQntuples(r), PQnfields(r));
      if (PQntuples(r) > 0 && PQnfields(r) > 0)
      {
          printf("= column 0 type %u, format %d\n",
                 (unsigned) PQftype(r, 0), PQfformat(r, 0));
          bytes("value", PQgetvalue(r, 0, 0), PQgetlength(r, 0, 0));
      }
      else
          lines("error", PQresultErrorMessage(r));
      PQclear(r);
      return 0;
  }
  static int do_prep(PGconn *c, const char *sql, const char *arg)
  {
      const char *vals[1];
      PGresult *r;
      int i;
      r = PQprepare(c, "s", sql, 0, NULL);
      printf("= prepare %s\n", PQresStatus(PQresultStatus(r)));
      PQclear(r);
      r = PQdescribePrepared(c, "s");
      printf("= describe %s\n", PQresStatus(PQresultStatus(r)));
      printf("= %d parameters, %d columns\n", PQnparams(r), PQnfields(r));
      for (i = 0; i < PQnparams(r); i++)
          printf("= parameter %d type %u\n", i, (unsigned) PQparamtype(r, i));
      for (i = 0; i < PQnfields(r); i++)
          printf("= column %d name %s, type %u\n",
                 i, PQfname(r, i), (unsigned) PQftype(r, i));
      PQclear(r);
      vals[0] = arg;
      r = PQexecPrepared(c, "s", 1, vals, NULL, NULL, 0);
      show(r);
      PQclear(r);
      return 0;
  }
  static int do_err(PGconn *c, const char *sql)
  {
      static const char letters[] = "SVCMDHPpqWstcdnFLR";
      PGresult *r = PQexec(c, sql);
      size_t i;
      printf("= status %s\n", PQresStatus(PQresultStatus(r)));
      for (i = 0; i < sizeof(letters) - 1; i++)
      {
          const char *v = PQresultErrorField(r, letters[i]);
          printf("= field %c %s\n", letters[i], v ? v : "<null>");
      }
      lines("terse", PQresultVerboseErrorMessage(r, PQERRORS_TERSE,
                                                 PQSHOW_CONTEXT_ALWAYS));
      lines("sqlstate", PQresultVerboseErrorMessage(r, PQERRORS_SQLSTATE,
                                                    PQSHOW_CONTEXT_ALWAYS));
      lines("default", PQresultVerboseErrorMessage(r, PQERRORS_DEFAULT,
                                                   PQSHOW_CONTEXT_ALWAYS));
      lines("verbose", PQresultVerboseErrorMessage(r, PQERRORS_VERBOSE,
                                                   PQSHOW_CONTEXT_ALWAYS));
      PQclear(r);
      return 0;
  }
  static int do_escape(PGconn *c, const char *s)
  {
      size_t n = strlen(s);
      char *lit = PQescapeLiteral(c, s, n);
      char *ident = PQescapeIdentifier(c, s, n);
      char *buf = malloc(2 * n + 1);
      size_t blen;
      unsigned char *enc;
      unsigned char *dec;
      size_t elen = 0, dlen = 0;
      int err = 0;
      printf("= literal %s\n", lit);
      printf("= identifier %s\n", ident);
      blen = PQescapeStringConn(c, buf, s, n, &err);
      printf("= string %s, length %lu, error %d\n", buf, (unsigned long) blen, err);
      enc = PQescapeByteaConn(c, (const unsigned char *) s, n, &elen);
      printf("= bytea %s, length %lu\n", enc, (unsigned long) elen);
      dec = PQunescapeBytea(enc, &dlen);
      printf("= back to %lu bytes, same as the input %s\n",
             (unsigned long) dlen, tf(dlen == n && memcmp(dec, s, n) == 0));
      PQfreemem(lit);
      PQfreemem(ident);
      PQfreemem(enc);
      PQfreemem(dec);
      free(buf);
      return 0;
  }
  /* A verifier is never printed: the shape of it is the reading. */
  static int do_pw(PGconn *c, const char *user, const char *pass)
  {
      static const char *algs[] = {"scram-sha-256", "md5"};
      size_t i;
      for (i = 0; i < sizeof(algs) / sizeof(algs[0]); i++)
      {
          char *v = PQencryptPasswordConn(c, pass, user, algs[i]);
          if (v == NULL)
          {
              printf("= %s refused\n", algs[i]);
              lines("error", PQerrorMessage(c));
              continue;
          }
          {
              const char *dollar = strchr(v, '$');
              const char *colon = dollar ? strchr(dollar, ':') : NULL;
              if (dollar && colon)
                  printf("= %s names %.*s with %.*s iterations, total length %lu\n",
                         algs[i], (int) (dollar - v), v,
                         (int) (colon - dollar - 1), dollar + 1,
                         (unsigned long) strlen(v));
              else
                  printf("= %s names %.3s, total length %lu\n",
                         algs[i], v, (unsigned long) strlen(v));
          }
          PQfreemem(v);
      }
      return 0;
  }
  static int do_reset(PGconn *c)
  {
      int before = PQbackendPID(c);
      int after;
      printf("= before, backend pid positive %s\n", tf(before > 0));
      PQreset(c);
      after = PQbackendPID(c);
      printf("= after, status %s\n",
             PQstatus(c) == CONNECTION_OK ? "CONNECTION_OK" : "CONNECTION_BAD");
      printf("= a different backend %s\n", tf(after != before));
      printf("= db still %s, protocol still %d\n", PQdb(c), PQprotocolVersion(c));
      return 0;
  }
  int main(int argc, char **argv)
  {
      const char *mode = argc > 1 ? argv[1] : "";
      PGconn *c;
      PGresult *r;
      int rc;
      if (strcmp(mode, "version") == 0)
      {
          printf("= PQlibVersion %d\n", PQlibVersion());
          return 0;
      }
      if (strcmp(mode, "defaults") == 0)
          return do_defaults();
      if (strcmp(mode, "parse") == 0 && argc == 3)
          return do_parse(argv[2]);
      if (strcmp(mode, "ping") == 0 && argc == 3)
          return do_ping(argv[2]);
      if (argc < 3)
      {
          fprintf(stderr, "usage: see the comment at the top of lq.c\n");
          return 2;
      }
      c = open_conn(argv[2]);
      if (c == NULL)
          return 1;
      rc = 0;
      if (strcmp(mode, "conn") == 0)
          rc = do_conn(c);
      else if (strcmp(mode, "exec") == 0 && argc == 4)
      {
          r = PQexec(c, argv[3]);
          show(r);
          if (PQresultStatus(r) != PGRES_TUPLES_OK &&
              PQresultStatus(r) != PGRES_COMMAND_OK)
              lines("error", PQresultErrorMessage(r));
          PQclear(r);
      }
      else if (strcmp(mode, "params") == 0 && argc >= 4)
      {
          r = PQexecParams(c, argv[3], argc - 4,
                           NULL, (const char **) &argv[4], NULL, NULL, 0);
          show(r);
          if (PQresultStatus(r) != PGRES_TUPLES_OK &&
              PQresultStatus(r) != PGRES_COMMAND_OK)
              lines("error", PQresultErrorMessage(r));
          PQclear(r);
      }
      else if (strcmp(mode, "binary") == 0 && argc == 5)
          rc = do_binary(c, argv[3], argv[4]);
      else if (strcmp(mode, "prep") == 0 && argc == 5)
          rc = do_prep(c, argv[3], argv[4]);
      else if (strcmp(mode, "err") == 0 && argc == 4)
          rc = do_err(c, argv[3]);
      else if (strcmp(mode, "escape") == 0 && argc == 4)
          rc = do_escape(c, argv[3]);
      else if (strcmp(mode, "pw") == 0 && argc == 5)
          rc = do_pw(c, argv[3], argv[4]);
      else if (strcmp(mode, "reset") == 0)
          rc = do_reset(c);
      else
      {
          fprintf(stderr, "usage: see the comment at the top of lq.c\n");
          rc = 2;
      }
      PQfinish(c);
      printf("= closed\n");
      return rc;
  }
  CEOF
goal: |
  Read a result whole, and read the types and the parameters behind it.
  
  Write four files in this folder.
  
  In `result.txt`: the whole of what `exec` reports for a select of three rows and two
  columns, then the status and command lines of a create, an insert of two rows, an
  update, a delete and a drop, then the column and row lines of a select of a null and
  an empty string, and then the status, shape and row lines of a count that matches
  nothing.
  
  In `types.txt`: the column lines of a select of five types, the object id, name and
  length of those five types in the catalogue, the column lines of a `varchar(10)` and a
  `numeric(8,2)`, the same two columns as `pg_attribute` holds them for a real table, and
  the modifier 524294 with four taken off, shifted right sixteen, and masked to its low
  half.
  
  In `params.txt`: the whole of a parameterized query with one parameter, then the status,
  shape and row lines of one with two, then the whole of a run with the parameter and the
  result both in binary, then the whole of a statement prepared, described and executed.
  
  In `log.txt`: how many lines the server logged, how many of them are statements, how
  many are executes, every execute line, how many parameter detail lines there are, and
  the last statement line that begins with a select of the same two columns.
  
hints:
  - 'A statement holding `$1` has to be in single quotes, or the shell will try to expand it.'
  - 'The `binary` mode takes the parameter as a decimal number and sends it as four bytes.'
  - 'The server''s log is `lab.log` in this folder.'
  - 'An execute line names the statement, and an unnamed one is written `<unnamed>`.'
solution: |
  cd /home/learner/lab/lq-t2
  W=/home/learner/lab/lq-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 6141" "unix_socket_directories = '$W'" "listen_addresses = '127.0.0.1'" "log_line_prefix = ''" "autovacuum = off" "log_statement = 'all'" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 6141 -d postgres -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 6141 -d postgres"
  C="host=127.0.0.1 port=6141 dbname=postgres user=learner sslmode=disable"
  gcc -O2 -Wall -o lq lq.c -I"$(pg_config --includedir)" -lpq && echo "compiled with no warnings" >> result.txt
  $Q -q -c "create table t (id int primary key, v int, name text)" -c "insert into t select i, i * 10, 'row ' || i from generate_series(1, 5) as i"
  $Q -q -c "create table c (id int primary key, email text unique not null, n int check (n > 0))" -c "insert into c values (1, 'one@lab', 5)"
  ./lq exec "$C" "select id, name from t where id <= 3 order by id" >> result.txt
  for S in "create table z (a int)" "insert into z values (1), (2)" "update z set a = a + 1" "delete from z where a = 2" "drop table z"; do ./lq exec "$C" "$S" | grep -E "^= status|^= command" >> result.txt; done
  ./lq exec "$C" "select null::text as a_null, '' as an_empty_string" | grep -E "^= row|^= column" >> result.txt
  ./lq exec "$C" "select count(*) from t where id > 100" | grep -E "^= status|^= [0-9]|^= row" >> result.txt
  ./lq exec "$C" "select 1::int as i, 'x'::text as t, current_date as d, 1.5::numeric as n, true as b" | grep "^= column" >> types.txt
  $Q -c "select oid, typname, typlen from pg_type where oid in (16, 23, 25, 1082, 1700) order by oid" >> types.txt
  ./lq exec "$C" "select 'x'::varchar(10) as v, 1.5::numeric(8,2) as n" | grep "^= column" >> types.txt
  $Q -q -c "create table m (v varchar(10), n numeric(8,2))"
  $Q -c "select attname, atttypid, atttypmod from pg_attribute where attrelid = 'm'::regclass and attnum > 0 order by attnum" >> types.txt
  $Q -tAc "select 524294 - 4 as stripped, (524294 - 4) >> 16 as precision, (524294 - 4) & 65535 as scale" >> types.txt
  ./lq params "$C" 'select id, name from t where id = $1' 3 >> params.txt
  ./lq params "$C" 'select id, name from t where id > $1 and v < $2 order by id' 1 50 | grep -E "^= status|^= [0-9]|^= row" >> params.txt
  ./lq binary "$C" 'select v from t where id = $1' 4 >> params.txt
  ./lq prep "$C" 'select id, name from t where id = $1' 2 >> params.txt
  grep -cE "^(LOG|STATEMENT):" lab.log >> log.txt
  grep -cE "^LOG:  statement: " lab.log >> log.txt
  grep -cE "^LOG:  execute " lab.log >> log.txt
  grep -E "^LOG:  execute " lab.log >> log.txt
  grep -cE "^DETAIL:  parameters" lab.log >> log.txt
  grep -E "^LOG:  statement: select id, name" lab.log | tail -1 >> log.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "a result, read whole"
    run: cd /home/learner/lab/lq-t2 && test -s result.txt && cat result.txt
    expect: |
      compiled with no warnings
      = status PGRES_TUPLES_OK
      = 3 rows, 2 columns
      = column 0 name id, type 23, modifier -1, size 4, format 0
      = column 1 name name, type 25, modifier -1, size -1, format 0
      = row 0 column 0 value '1', length 1, null no
      = row 0 column 1 value 'row 1', length 5, null no
      = row 1 column 0 value '2', length 1, null no
      = row 1 column 1 value 'row 2', length 5, null no
      = row 2 column 0 value '3', length 1, null no
      = row 2 column 1 value 'row 3', length 5, null no
      = command status 'SELECT 3', tuples '3', oid 0
      = closed
      = status PGRES_COMMAND_OK
      = command status 'CREATE TABLE', tuples '', oid 0
      = status PGRES_COMMAND_OK
      = command status 'INSERT 0 2', tuples '2', oid 0
      = status PGRES_COMMAND_OK
      = command status 'UPDATE 2', tuples '2', oid 0
      = status PGRES_COMMAND_OK
      = command status 'DELETE 1', tuples '1', oid 0
      = status PGRES_COMMAND_OK
      = command status 'DROP TABLE', tuples '', oid 0
      = column 0 name a_null, type 25, modifier -1, size -1, format 0
      = column 1 name an_empty_string, type 25, modifier -1, size -1, format 0
      = row 0 column 0 value '', length 0, null yes
      = row 0 column 1 value '', length 0, null no
      = status PGRES_TUPLES_OK
      = 1 rows, 1 columns
      = row 0 column 0 value '0', length 1, null no
  - name: "the type behind every column"
    run: cd /home/learner/lab/lq-t2 && test -s types.txt && cat types.txt
    expect: |
      = column 0 name i, type 23, modifier -1, size 4, format 0
      = column 1 name t, type 25, modifier -1, size -1, format 0
      = column 2 name d, type 1082, modifier -1, size 4, format 0
      = column 3 name n, type 1700, modifier -1, size -1, format 0
      = column 4 name b, type 16, modifier -1, size 1, format 0
       oid  | typname | typlen 
      ------+---------+--------
         16 | bool    |      1
         23 | int4    |      4
         25 | text    |     -1
       1082 | date    |      4
       1700 | numeric |     -1
      (5 rows)
      
      = column 0 name v, type 1043, modifier 14, size -1, format 0
      = column 1 name n, type 1700, modifier 524294, size -1, format 0
       attname | atttypid | atttypmod 
      ---------+----------+-----------
       v       |     1043 |        14
       n       |     1700 |    524294
      (2 rows)
      
      524290|8|2
  - name: "a parameter and a prepared statement"
    run: cd /home/learner/lab/lq-t2 && test -s params.txt && cat params.txt
    expect: |
      = status PGRES_TUPLES_OK
      = 1 rows, 2 columns
      = column 0 name id, type 23, modifier -1, size 4, format 0
      = column 1 name name, type 25, modifier -1, size -1, format 0
      = row 0 column 0 value '3', length 1, null no
      = row 0 column 1 value 'row 3', length 5, null no
      = command status 'SELECT 1', tuples '1', oid 0
      = closed
      = status PGRES_TUPLES_OK
      = 3 rows, 2 columns
      = row 0 column 0 value '2', length 1, null no
      = row 0 column 1 value 'row 2', length 5, null no
      = row 1 column 0 value '3', length 1, null no
      = row 1 column 1 value 'row 3', length 5, null no
      = row 2 column 0 value '4', length 1, null no
      = row 2 column 1 value 'row 4', length 5, null no
      = parameter 4 bytes: 00 00 00 04
      = status PGRES_TUPLES_OK
      = 1 rows, 1 columns
      = column 0 type 23, format 1
      = value 4 bytes: 00 00 00 28
      = closed
      = prepare PGRES_COMMAND_OK
      = describe PGRES_COMMAND_OK
      = 1 parameters, 2 columns
      = parameter 0 type 23
      = column 0 name id, type 23
      = column 1 name name, type 25
      = status PGRES_TUPLES_OK
      = 1 rows, 2 columns
      = column 0 name id, type 23, modifier -1, size 4, format 0
      = column 1 name name, type 25, modifier -1, size -1, format 0
      = row 0 column 0 value '2', length 1, null no
      = row 0 column 1 value 'row 2', length 5, null no
      = command status 'SELECT 1', tuples '1', oid 0
      = closed
  - name: "what the server logged"
    run: cd /home/learner/lab/lq-t2 && test -s log.txt && cat log.txt
    expect: |
      27
      18
      4
      LOG:  execute <unnamed>: select id, name from t where id = $1
      LOG:  execute <unnamed>: select id, name from t where id > $1 and v < $2 order by id
      LOG:  execute <unnamed>: select v from t where id = $1
      LOG:  execute s: select id, name from t where id = $1
      0
      LOG:  statement: select id, name from t where id <= 3 order by id
```

```task
id: p-lq-errors-escaping-and-the-other-engines
title: "Errors, escaping and the other engines"
folder: /home/learner/lab/lq-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/lq-t3
  cd /home/learner/lab/lq-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f err.txt cons.txt esc.txt other.txt lq initdb.log lab.log svc.conf pgpass
  cat > lq.c <<'CEOF'
  /*
   * lq.c -- libpq by hand, for the lesson on the client library.
   *
   * Build: gcc -O2 -Wall -o lq lq.c -I"$(pg_config --includedir)" -lpq
   *
   * Modes:
   *   version                           what the library reports about itself
   *   defaults                          PQconndefaults: the options and their environment variables
   *   parse <conninfo|uri>              PQconninfoParse: what a string becomes
   *   ping <conninfo>                   PQping, without opening a session
   *   conn <conninfo>                   what the library knows about a live connection
   *   exec <conninfo> <sql>             PQexec, and every reading a PGresult offers
   *   params <conninfo> <sql> [arg...]  PQexecParams with text parameters
   *   binary <conninfo> <sql> <n>       one integer parameter and one result, in binary
   *   prep <conninfo> <sql> <arg>       PQprepare, PQdescribePrepared, PQexecPrepared
   *   err <conninfo> <sql>              every error field, and four verbosities
   *   escape <conninfo> <text>          the four escaping functions
   *   reset <conninfo>                  PQreset, and the backend it lands on
   *   pw <conninfo> <user> <password>   PQencryptPasswordConn, read without printing it
   *
   * Every line the program writes begins with "= ", so a reading of the
   * library is never confused with output from the server.
   */
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>
  #include <libpq-fe.h>
  static const char *tf(int b)
  {
      return b ? "yes" : "no";
  }
  /* A connection, or a printed reason there is none. */
  static PGconn *open_conn(const char *info)
  {
      PGconn *c = PQconnectdb(info);
      if (PQstatus(c) != CONNECTION_OK)
      {
          printf("= status CONNECTION_BAD\n");
          printf("= error %s", PQerrorMessage(c));
          PQfinish(c);
          return NULL;
      }
      return c;
  }
  /* One line per newline-free piece of a message libpq built. */
  static void lines(const char *tag, const char *s)
  {
      const char *p = s;
      if (s == NULL)
      {
          printf("= %s <null>\n", tag);
          return;
      }
      while (*p)
      {
          const char *nl = strchr(p, '\n');
          int n = nl ? (int) (nl - p) : (int) strlen(p);
          if (n > 0)
              printf("= %s %.*s\n", tag, n, p);
          if (!nl)
              break;
          p = nl + 1;
      }
  }
  /* Everything a PGresult will tell you. */
  static void show(PGresult *r)
  {
      int i, j;
      printf("= status %s\n", PQresStatus(PQresultStatus(r)));
      printf("= %d rows, %d columns\n", PQntuples(r), PQnfields(r));
      for (i = 0; i < PQnfields(r); i++)
          printf("= column %d name %s, type %u, modifier %d, size %d, format %d\n",
                 i, PQfname(r, i), (unsigned) PQftype(r, i), PQfmod(r, i),
                 PQfsize(r, i), PQfformat(r, i));
      for (i = 0; i < PQntuples(r); i++)
          for (j = 0; j < PQnfields(r); j++)
              printf("= row %d column %d value '%s', length %d, null %s\n",
                     i, j, PQgetvalue(r, i, j), PQgetlength(r, i, j),
                     tf(PQgetisnull(r, i, j)));
      printf("= command status '%s', tuples '%s', oid %u\n",
             PQcmdStatus(r), PQcmdTuples(r), (unsigned) PQoidValue(r));
  }
  static void bytes(const char *tag, const char *p, int n)
  {
      int i;
      printf("= %s %d bytes:", tag, n);
      for (i = 0; i < n; i++)
          printf(" %02x", (unsigned char) p[i]);
      printf("\n");
  }
  static int do_defaults(void)
  {
      PQconninfoOption *o, *opts = PQconndefaults();
      int all = 0, env = 0;
      if (opts == NULL)
      {
          printf("= PQconndefaults returned nothing\n");
          return 1;
      }
      for (o = opts; o->keyword; o++)
      {
          all++;
          if (o->envvar)
              env++;
      }
      printf("= %d options, %d of them with an environment variable\n", all, env);
      for (o = opts; o->keyword; o++)
          if (o->envvar)
              printf("= %s from %s, compiled '%s', dispchar '%s'\n",
                     o->keyword, o->envvar,
                     o->compiled ? o->compiled : "", o->dispchar);
      PQconninfoFree(opts);
      return 0;
  }
  static int do_parse(const char *s)
  {
      char *err = NULL;
      PQconninfoOption *o, *opts = PQconninfoParse(s, &err);
      if (opts == NULL)
      {
          printf("= refused\n");
          lines("error", err);
          if (err)
              PQfreemem(err);
          return 1;
      }
      for (o = opts; o->keyword; o++)
          if (o->val)
              printf("= %s = %s\n", o->keyword, o->val);
      PQconninfoFree(opts);
      return 0;
  }
  static int do_ping(const char *info)
  {
      const char *n;
      switch (PQping(info))
      {
          case PQPING_OK:
              n = "PQPING_OK";
              break;
          case PQPING_REJECT:
              n = "PQPING_REJECT";
              break;
          case PQPING_NO_RESPONSE:
              n = "PQPING_NO_RESPONSE";
              break;
          default:
              n = "PQPING_NO_ATTEMPT";
              break;
      }
      printf("= %s\n", n);
      return 0;
  }
  static int do_conn(PGconn *c)
  {
      const char *names[] = {"server_encoding", "client_encoding", "DateStyle",
                             "is_superuser", "standard_conforming_strings"};
      size_t i;
      printf("= status CONNECTION_OK\n");
      printf("= db %s, user %s\n", PQdb(c), PQuser(c));
      printf("= host %s, port %s\n", PQhost(c), PQport(c));
      printf("= protocol major %d, full %d\n",
             PQprotocolVersion(c), PQfullProtocolVersion(c));
      printf("= server version %d\n", PQserverVersion(c));
      printf("= backend pid positive %s, socket open %s\n",
             tf(PQbackendPID(c) > 0), tf(PQsocket(c) >= 0));
      for (i = 0; i < sizeof(names) / sizeof(names[0]); i++)
          printf("= parameter %s = %s\n", names[i], PQparameterStatus(c, names[i]));
      printf("= transaction status %s\n",
             PQtransactionStatus(c) == PQTRANS_IDLE ? "PQTRANS_IDLE" : "not idle");
      printf("= ssl in use %s\n", tf(PQsslInUse(c)));
      printf("= error message empty %s\n", tf(PQerrorMessage(c)[0] == '\0'));
      return 0;
  }
  static int do_binary(PGconn *c, const char *sql, const char *n)
  {
      unsigned int v = (unsigned int) strtoul(n, NULL, 10);
      unsigned char raw[4];
      const char *vals[1];
      int lens[1], fmts[1];
      PGresult *r;
      raw[0] = (v >> 24) & 0xff;
      raw[1] = (v >> 16) & 0xff;
      raw[2] = (v >> 8) & 0xff;
      raw[3] = v & 0xff;
      vals[0] = (const char *) raw;
      lens[0] = 4;
      fmts[0] = 1;
      bytes("parameter", (const char *) raw, 4);
      r = PQexecParams(c, sql, 1, NULL, vals, lens, fmts, 1);
      printf("= status %s\n", PQresStatus(PQresultStatus(r)));
      printf("= %d rows, %d columns\n", PQntuples(r), PQnfields(r));
      if (PQntuples(r) > 0 && PQnfields(r) > 0)
      {
          printf("= column 0 type %u, format %d\n",
                 (unsigned) PQftype(r, 0), PQfformat(r, 0));
          bytes("value", PQgetvalue(r, 0, 0), PQgetlength(r, 0, 0));
      }
      else
          lines("error", PQresultErrorMessage(r));
      PQclear(r);
      return 0;
  }
  static int do_prep(PGconn *c, const char *sql, const char *arg)
  {
      const char *vals[1];
      PGresult *r;
      int i;
      r = PQprepare(c, "s", sql, 0, NULL);
      printf("= prepare %s\n", PQresStatus(PQresultStatus(r)));
      PQclear(r);
      r = PQdescribePrepared(c, "s");
      printf("= describe %s\n", PQresStatus(PQresultStatus(r)));
      printf("= %d parameters, %d columns\n", PQnparams(r), PQnfields(r));
      for (i = 0; i < PQnparams(r); i++)
          printf("= parameter %d type %u\n", i, (unsigned) PQparamtype(r, i));
      for (i = 0; i < PQnfields(r); i++)
          printf("= column %d name %s, type %u\n",
                 i, PQfname(r, i), (unsigned) PQftype(r, i));
      PQclear(r);
      vals[0] = arg;
      r = PQexecPrepared(c, "s", 1, vals, NULL, NULL, 0);
      show(r);
      PQclear(r);
      return 0;
  }
  static int do_err(PGconn *c, const char *sql)
  {
      static const char letters[] = "SVCMDHPpqWstcdnFLR";
      PGresult *r = PQexec(c, sql);
      size_t i;
      printf("= status %s\n", PQresStatus(PQresultStatus(r)));
      for (i = 0; i < sizeof(letters) - 1; i++)
      {
          const char *v = PQresultErrorField(r, letters[i]);
          printf("= field %c %s\n", letters[i], v ? v : "<null>");
      }
      lines("terse", PQresultVerboseErrorMessage(r, PQERRORS_TERSE,
                                                 PQSHOW_CONTEXT_ALWAYS));
      lines("sqlstate", PQresultVerboseErrorMessage(r, PQERRORS_SQLSTATE,
                                                    PQSHOW_CONTEXT_ALWAYS));
      lines("default", PQresultVerboseErrorMessage(r, PQERRORS_DEFAULT,
                                                   PQSHOW_CONTEXT_ALWAYS));
      lines("verbose", PQresultVerboseErrorMessage(r, PQERRORS_VERBOSE,
                                                   PQSHOW_CONTEXT_ALWAYS));
      PQclear(r);
      return 0;
  }
  static int do_escape(PGconn *c, const char *s)
  {
      size_t n = strlen(s);
      char *lit = PQescapeLiteral(c, s, n);
      char *ident = PQescapeIdentifier(c, s, n);
      char *buf = malloc(2 * n + 1);
      size_t blen;
      unsigned char *enc;
      unsigned char *dec;
      size_t elen = 0, dlen = 0;
      int err = 0;
      printf("= literal %s\n", lit);
      printf("= identifier %s\n", ident);
      blen = PQescapeStringConn(c, buf, s, n, &err);
      printf("= string %s, length %lu, error %d\n", buf, (unsigned long) blen, err);
      enc = PQescapeByteaConn(c, (const unsigned char *) s, n, &elen);
      printf("= bytea %s, length %lu\n", enc, (unsigned long) elen);
      dec = PQunescapeBytea(enc, &dlen);
      printf("= back to %lu bytes, same as the input %s\n",
             (unsigned long) dlen, tf(dlen == n && memcmp(dec, s, n) == 0));
      PQfreemem(lit);
      PQfreemem(ident);
      PQfreemem(enc);
      PQfreemem(dec);
      free(buf);
      return 0;
  }
  /* A verifier is never printed: the shape of it is the reading. */
  static int do_pw(PGconn *c, const char *user, const char *pass)
  {
      static const char *algs[] = {"scram-sha-256", "md5"};
      size_t i;
      for (i = 0; i < sizeof(algs) / sizeof(algs[0]); i++)
      {
          char *v = PQencryptPasswordConn(c, pass, user, algs[i]);
          if (v == NULL)
          {
              printf("= %s refused\n", algs[i]);
              lines("error", PQerrorMessage(c));
              continue;
          }
          {
              const char *dollar = strchr(v, '$');
              const char *colon = dollar ? strchr(dollar, ':') : NULL;
              if (dollar && colon)
                  printf("= %s names %.*s with %.*s iterations, total length %lu\n",
                         algs[i], (int) (dollar - v), v,
                         (int) (colon - dollar - 1), dollar + 1,
                         (unsigned long) strlen(v));
              else
                  printf("= %s names %.3s, total length %lu\n",
                         algs[i], v, (unsigned long) strlen(v));
          }
          PQfreemem(v);
      }
      return 0;
  }
  static int do_reset(PGconn *c)
  {
      int before = PQbackendPID(c);
      int after;
      printf("= before, backend pid positive %s\n", tf(before > 0));
      PQreset(c);
      after = PQbackendPID(c);
      printf("= after, status %s\n",
             PQstatus(c) == CONNECTION_OK ? "CONNECTION_OK" : "CONNECTION_BAD");
      printf("= a different backend %s\n", tf(after != before));
      printf("= db still %s, protocol still %d\n", PQdb(c), PQprotocolVersion(c));
      return 0;
  }
  int main(int argc, char **argv)
  {
      const char *mode = argc > 1 ? argv[1] : "";
      PGconn *c;
      PGresult *r;
      int rc;
      if (strcmp(mode, "version") == 0)
      {
          printf("= PQlibVersion %d\n", PQlibVersion());
          return 0;
      }
      if (strcmp(mode, "defaults") == 0)
          return do_defaults();
      if (strcmp(mode, "parse") == 0 && argc == 3)
          return do_parse(argv[2]);
      if (strcmp(mode, "ping") == 0 && argc == 3)
          return do_ping(argv[2]);
      if (argc < 3)
      {
          fprintf(stderr, "usage: see the comment at the top of lq.c\n");
          return 2;
      }
      c = open_conn(argv[2]);
      if (c == NULL)
          return 1;
      rc = 0;
      if (strcmp(mode, "conn") == 0)
          rc = do_conn(c);
      else if (strcmp(mode, "exec") == 0 && argc == 4)
      {
          r = PQexec(c, argv[3]);
          show(r);
          if (PQresultStatus(r) != PGRES_TUPLES_OK &&
              PQresultStatus(r) != PGRES_COMMAND_OK)
              lines("error", PQresultErrorMessage(r));
          PQclear(r);
      }
      else if (strcmp(mode, "params") == 0 && argc >= 4)
      {
          r = PQexecParams(c, argv[3], argc - 4,
                           NULL, (const char **) &argv[4], NULL, NULL, 0);
          show(r);
          if (PQresultStatus(r) != PGRES_TUPLES_OK &&
              PQresultStatus(r) != PGRES_COMMAND_OK)
              lines("error", PQresultErrorMessage(r));
          PQclear(r);
      }
      else if (strcmp(mode, "binary") == 0 && argc == 5)
          rc = do_binary(c, argv[3], argv[4]);
      else if (strcmp(mode, "prep") == 0 && argc == 5)
          rc = do_prep(c, argv[3], argv[4]);
      else if (strcmp(mode, "err") == 0 && argc == 4)
          rc = do_err(c, argv[3]);
      else if (strcmp(mode, "escape") == 0 && argc == 4)
          rc = do_escape(c, argv[3]);
      else if (strcmp(mode, "pw") == 0 && argc == 5)
          rc = do_pw(c, argv[3], argv[4]);
      else if (strcmp(mode, "reset") == 0)
          rc = do_reset(c);
      else
      {
          fprintf(stderr, "usage: see the comment at the top of lq.c\n");
          rc = 2;
      }
      PQfinish(c);
      printf("= closed\n");
      return rc;
  }
  CEOF
goal: |
  Read every field of an error, the three escaping functions, and the other engines.
  
  Write four files in this folder.
  
  In `err.txt`: the whole of what `err` reports for a column that does not exist, which
  is the status, all eighteen fields and the four verbosities; then, for a statement that
  does not parse, the code, message and position fields and the terse and sqlstate
  renderings.
  
  In `cons.txt`: for a not-null violation, the code, message, detail, schema, table,
  column and constraint fields and every verbose line; then the same seven fields, minus
  the column, for a primary key violation, a check violation and a unique violation on a
  column that is not the key.
  
  In `esc.txt`: the literal, identifier and string forms of a name holding a quote; the
  literal and string forms of a value holding a backslash; the same two for a value that
  needs neither; the hex form of nine bytes and what unescaping it gives back; the shape
  of the two verifiers the client can compute; and the method and length of the verifier
  the server stored for a role created with a password.
  
  In `other.txt`: the whole of what `reset` reports; what psql's own `\conninfo` prints
  with the backend process id masked; whether the other server's `mysql_config` and
  `mariadb_config` and header are present; how many lines of its client's linkage mention
  its client library; the server version, protocol version, connection and two character
  set lines its client reports; its client's version; the file based engine's version;
  whether its header is present; the shared objects that are; the line the shell links;
  and how many compile options it has.
  
hints:
  - 'The `err` mode prints every field by its letter, so a `grep` on `^= field (C|M)` picks two of them.'
  - 'A value holding a backslash has to be in single quotes so the shell passes the backslash through.'
  - 'Never print a verifier. `left(rolpassword, 13)` and `length(rolpassword)` are the whole of what to read.'
  - '`mysql -e "status"` is that client''s `\conninfo`.'
solution: |
  cd /home/learner/lab/lq-t3
  W=/home/learner/lab/lq-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 6142" "unix_socket_directories = '$W'" "listen_addresses = '127.0.0.1'" "log_line_prefix = ''" "autovacuum = off" "log_statement = 'all'" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 6142 -d postgres -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 6142 -d postgres"
  C="host=127.0.0.1 port=6142 dbname=postgres user=learner sslmode=disable"
  gcc -O2 -Wall -o lq lq.c -I"$(pg_config --includedir)" -lpq && echo "compiled with no warnings" >> err.txt
  $Q -q -c "create table t (id int primary key, v int, name text)" -c "insert into t select i, i * 10, 'row ' || i from generate_series(1, 5) as i"
  $Q -q -c "create table c (id int primary key, email text unique not null, n int check (n > 0))" -c "insert into c values (1, 'one@lab', 5)"
  ./lq err "$C" "select nosuch from pg_class" >> err.txt
  ./lq err "$C" "select 1 +" | grep -E "^= field (C|M|P) |^= terse|^= sqlstate" >> err.txt
  ./lq err "$C" "insert into c values (2, null, 1)" | grep -E "^= field (C|M|D|s|t|c|n) |^= verbose" >> cons.txt
  ./lq err "$C" "insert into c values (1, 'two@lab', 1)" | grep -E "^= field (C|M|D|n|s|t) " >> cons.txt
  ./lq err "$C" "insert into c values (3, 'three@lab', 0)" | grep -E "^= field (C|M|D|n|s|t) " >> cons.txt
  ./lq err "$C" "insert into c values (4, 'one@lab', 1)" | grep -E "^= field (C|M|D|n) " >> cons.txt
  ./lq escape "$C" "O'Reilly" | grep -E "^= literal|^= identifier|^= string" >> esc.txt
  ./lq escape "$C" 'a \ backslash' | grep -E "^= literal|^= string" >> esc.txt
  ./lq escape "$C" "plain" | grep -E "^= literal|^= string" >> esc.txt
  ./lq escape "$C" "two words" | grep -E "^= bytea|^= back" >> esc.txt
  ./lq pw "$C" pwuser labpass | grep -E "^= scram|^= md5" >> esc.txt
  $Q -q -c "create role v login password 'labpass2'"
  $Q -tAc "select rolname, left(rolpassword, 13) as method, length(rolpassword) as len from pg_authid where rolname = 'v'" >> esc.txt
  ./lq reset "$C" >> other.txt
  $Q -c "\conninfo" 2>&1 | sed -E "s/^( Backend PID +\| )[0-9]+/\1MASKED/" >> other.txt
  for X in mysql_config mariadb_config; do printf '%s %s\n' "$X" "$(command -v $X || echo MISSING)" >> other.txt; done
  ls /usr/include/mysql/mysql.h >> other.txt 2>&1
  ldd /usr/bin/mysql | grep -icE "mysqlclient" >> other.txt
  mysql learner -e "status" 2>&1 | grep -E "^(Server version|Protocol version|Connection:|Client characterset|Conn\.  characterset)" >> other.txt
  mysql --version >> other.txt
  sqlite3 :memory: "select sqlite_version() as version" >> other.txt
  ls /usr/include/sqlite3.h >> other.txt 2>&1
  ls "$(pg_config --libdir)"/libsqlite3.so* >> other.txt
  ldd /usr/bin/sqlite3 | grep sqlite3 | sed -E "s/ \(0x[0-9a-f]+\)//" >> other.txt
  sqlite3 :memory: "pragma compile_options" | wc -l >> other.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "every field of an error"
    run: cd /home/learner/lab/lq-t3 && test -s err.txt && cat err.txt
    expect: |
      compiled with no warnings
      = status PGRES_FATAL_ERROR
      = field S ERROR
      = field V ERROR
      = field C 42703
      = field M column "nosuch" does not exist
      = field D <null>
      = field H <null>
      = field P 8
      = field p <null>
      = field q <null>
      = field W <null>
      = field s <null>
      = field t <null>
      = field c <null>
      = field d <null>
      = field n <null>
      = field F parse_relation.c
      = field L 3854
      = field R errorMissingColumn
      = terse ERROR:  column "nosuch" does not exist at character 8
      = sqlstate ERROR:  42703
      = default ERROR:  column "nosuch" does not exist
      = default LINE 1: select nosuch from pg_class
      = default                ^
      = verbose ERROR:  42703: column "nosuch" does not exist
      = verbose LINE 1: select nosuch from pg_class
      = verbose                ^
      = verbose LOCATION:  errorMissingColumn, parse_relation.c:3854
      = closed
      = field C 42601
      = field M syntax error at end of input
      = field P 11
      = terse ERROR:  syntax error at end of input at character 11
      = sqlstate ERROR:  42601
  - name: "three constraints, three codes"
    run: cd /home/learner/lab/lq-t3 && test -s cons.txt && cat cons.txt
    expect: |
      = field C 23502
      = field M null value in column "email" of relation "c" violates not-null constraint
      = field D Failing row contains (2, null, 1).
      = field s public
      = field t c
      = field c email
      = field n <null>
      = verbose ERROR:  23502: null value in column "email" of relation "c" violates not-null constraint
      = verbose DETAIL:  Failing row contains (2, null, 1).
      = verbose SCHEMA NAME:  public
      = verbose TABLE NAME:  c
      = verbose COLUMN NAME:  email
      = verbose LOCATION:  ReportNotNullViolationError, execMain.c:2213
      = field C 23505
      = field M duplicate key value violates unique constraint "c_pkey"
      = field D Key (id)=(1) already exists.
      = field s public
      = field t c
      = field n c_pkey
      = field C 23514
      = field M new row for relation "c" violates check constraint "c_n_check"
      = field D Failing row contains (3, three@lab, 0).
      = field s public
      = field t c
      = field n c_n_check
      = field C 23505
      = field M duplicate key value violates unique constraint "c_email_key"
      = field D Key (email)=(one@lab) already exists.
      = field n c_email_key
  - name: "escaping, and a verifier"
    run: cd /home/learner/lab/lq-t3 && test -s esc.txt && cat esc.txt
    expect: |
      = literal 'O''Reilly'
      = identifier "O'Reilly"
      = string O''Reilly, length 9, error 0
      = literal  E'a \\ backslash'
      = string a \ backslash, length 13, error 0
      = literal 'plain'
      = string plain, length 5, error 0
      = bytea \x74776f20776f726473, length 21
      = back to 9 bytes, same as the input yes
      = scram-sha-256 names SCRAM-SHA-256 with 4096 iterations, total length 133
      = md5 names md5, total length 35
      v|SCRAM-SHA-256|133
  - name: "reset, psql and the other engines"
    run: cd /home/learner/lab/lq-t3 && test -s other.txt && cat other.txt
    expect: |
      = before, backend pid positive yes
      = after, status CONNECTION_OK
      = a different backend yes
      = db still postgres, protocol still 3
      = closed
                   Connection Information
            Parameter       |          Value          
      ----------------------+-------------------------
       Database             | postgres
       Client User          | learner
       Socket Directory     | /home/learner/lab/lq-t3
       Server Port          | 6142
       Options              | 
       Protocol Version     | 3.0
       Password Used        | false
       GSSAPI Authenticated | false
       Backend PID          | MASKED
       SSL Connection       | false
       Superuser            | on
       Hot Standby          | off
      (12 rows)
      
      mysql_config MISSING
      mariadb_config MISSING
      ls: cannot access '/usr/include/mysql/mysql.h': No such file or directory
      0
      Server version:		8.4.11-0ubuntu0.26.04.1 (Ubuntu)
      Protocol version:	10
      Connection:		Localhost via UNIX socket
      Client characterset:	utf8mb4
      Conn.  characterset:	utf8mb4
      mysql  Ver 8.4.11-0ubuntu0.26.04.1 for Linux on aarch64 ((Ubuntu))
      3.46.1
      ls: cannot access '/usr/include/sqlite3.h': No such file or directory
      /usr/lib/aarch64-linux-gnu/libsqlite3.so.0
      /usr/lib/aarch64-linux-gnu/libsqlite3.so.0.8.6
      	libsqlite3.so.0 => /usr/lib/aarch64-linux-gnu/libsqlite3.so.0
      59
```
