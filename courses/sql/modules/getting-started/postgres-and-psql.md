---
id: postgres-and-psql
title: Postgres and psql
summary: "The engine the rest of this course runs on is a server, so the first job is finding it: asking whether it is accepting connections, reading what the distribution calls the cluster, and connecting with psql. Then the four prompts psql shows you, the backslash commands that answer where am I, and what the connection you just made actually went through."
minutes: 35
objectives:
  - Ask whether a PostgreSQL server is accepting connections and read what it answers
  - Read the cluster's version, port, status and data directory from pg_lsclusters
  - Connect with psql and read your position from \conninfo, \l, \dt and \d
  - Tell psql's four prompts apart and recover from an unfinished statement
  - Run the same queries without the shell, with -c, -t and -A
  - Say which path the connection took and why it needed no password
sources:
  - title: "PostgreSQL 1.2. Architectural Fundamentals"
    url: https://www.postgresql.org/docs/current/tutorial-arch.html
  - title: "PostgreSQL 1.4. Accessing a Database"
    url: https://www.postgresql.org/docs/current/tutorial-accessdb.html
  - title: "psql"
    url: https://www.postgresql.org/docs/current/app-psql.html
  - title: "PostgreSQL 20.3. Connections and Authentication"
    url: https://www.postgresql.org/docs/current/runtime-config-connection.html
resources:
  - title: "Debian wiki, PostgreSQL"
    url: https://wiki.debian.org/PostgreSql
    kind: docs
    note: "Where pg_lsclusters, pg_ctlcluster and /etc/postgresql come from. None of it is upstream PostgreSQL, and all of it is what you meet on an Ubuntu or Debian machine."
  - title: "pg_isready"
    url: https://www.postgresql.org/docs/current/app-pg-isready.html
    kind: reference
    note: "Three exit statuses and what each means. The thing to put in a health check instead of a connection attempt."
  - title: "psqlrc and prompt variables"
    url: https://www.postgresql.org/docs/current/app-psql.html#APP-PSQL-PROMPTING
    kind: reference
    note: "The prompt is a format string you control. Worth a look once the default has caught you out once."
---

## The engine is a server now

SQLite was a library and a file. PostgreSQL is a program that runs whether or not anyone is connected, owns its files, and accepts connections from clients. Nothing you type opens the data directly; you ask the server, and it answers. The first question is therefore whether it is there:

```console runnable
$ mkdir -p ~/lab/getting-started/postgres-and-psql

$ cd ~/lab/getting-started/postgres-and-psql

$ pg_isready
/var/run/postgresql:5432 - accepting connections
```

`pg_isready` makes a connection attempt and nothing else: it does not log in, run a query or need an account. The answer names **`/var/run/postgresql`**, the directory holding the socket file it tried, **`5432`**, the port, and the verdict, **`accepting connections`**. Its exit status is the part a script uses — 0 when accepting, 1 when the server rejects the connection, 2 when there is nothing there at all — and that is why a container health check or a CI step waits on this command rather than on `psql`.

This machine runs Ubuntu's packaging of PostgreSQL, which arranges servers as numbered **clusters**: one data directory, one port, one configuration file, one set of databases inside. Ubuntu's tools list them:

```console runnable
$ pg_lsclusters
Ver Cluster Port Status Owner    Data directory              Log file
18  main    5432 online postgres /var/lib/postgresql/18/main /var/log/postgresql/postgresql-18-main.log
```

One cluster, and column by column: **`Ver`** is the major version, 18, which decides which binaries and which on-disk format are used; **`Cluster`** is the name, `main`, the default for the first one; **`Port`** is 5432, the registered PostgreSQL port; **`Status`** is `online`, meaning running and accepting connections; **`Owner`** is the operating system user the server runs as, `postgres`, which owns the data directory too; **`Data directory`** is where the databases live; **`Log file`** is where the server writes what happens to it.

`pg_lsclusters`, `pg_ctlcluster` and the `/etc/postgresql` tree are Debian's, not PostgreSQL's. Upstream gives you `pg_ctl` and expects you to point it at a directory; Debian wraps that so several versions can be installed side by side and started at boot. Both sets of tools appear in this course, and [[the-command-line-programs]] sorts out which is which. The server's own view of the same facts:

```console runnable
$ sudo pg_ctlcluster 18 main status; echo "exit status $?"
pg_ctl: server is running (PID: 94932)
/usr/lib/postgresql/18/bin/postgres "-D" "/var/lib/postgresql/18/main" "-c" "config_file=/etc/postgresql/18/main/postgresql.conf"
exit status 0
```

`sudo` is needed because managing the service belongs to the system, not to your account. The answer gives the process id of the main server process, and then the command line it was started with: the program **`postgres`** from version 18's directory, **`-D`** naming the data directory, and **`-c config_file=...`** pointing at the configuration. That is the whole server: one program, one data directory, one configuration file. [[the-server]] is the module that takes it apart, and [[configuration]] the one about that file.

Starting something already running is refused, politely and usefully:

```console runnable
$ sudo pg_ctlcluster 18 main start; echo "exit status $?"
Cluster is already running.
exit status 2
```

In this sandbox the cluster is started for you when the machine starts, and started again from a clean copy between lessons, so you will rarely need that command. Knowing it exists matters when a server is not running and `pg_isready` says so.

```quiz
id: pg-psql-isready
question: A deployment script must wait for PostgreSQL before running migrations. Why is `pg_isready` the better wait than a `psql` query?
options:
  - It is faster, because it uses a lighter protocol
  - text: It reports readiness by exit status without needing an account, a database or a password
    correct: true
  - It starts the server if it is not running
  - It waits by itself until the server is ready
explain: "`pg_isready` attempts a connection and exits 0, 1 or 2. It needs no credentials and runs no query, so it answers *is the server accepting connections* and nothing else. It does not start anything, and it does not loop: the waiting is your `until` loop around it."
```

## psql, and where you are

`psql` is PostgreSQL's command-line client — the equivalent of the `sqlite3` shell, with its own set of commands spelled with a backslash. Started with no arguments it connects over the local socket, as your operating system user, to a database with the same name:

```console runnable
$ psql --version
psql (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

The version has two parts: upstream's **18.6**, and Ubuntu's package version in parentheses, which tells you this is the distribution's build. Now connect. This is an interactive session, so read along rather than pasting:

```console runnable
$ psql
psql (18.6 (Ubuntu 18.6-0ubuntu0.26.04.1))
Type "help" for help.

learner=# \conninfo
           Connection Information
      Parameter       |        Value        
----------------------+---------------------
 Database             | learner
 Client User          | learner
 Socket Directory     | /var/run/postgresql
 Server Port          | 5432
 Options              | 
 Protocol Version     | 3.0
 Password Used        | false
 GSSAPI Authenticated | false
 Backend PID          | 97913
 SSL Connection       | false
 Superuser            | on
 Hot Standby          | off
(12 rows)
```

The prompt is **`learner=#`**: the database you are connected to, then `=` meaning *ready for a new statement*, then `#` meaning *you are a superuser here*. A non-superuser gets `>` instead, so the character is worth a glance before you type a `DROP`.

`\conninfo` is psql's answer to *where am I*, and in version 18 it is a table. Row by row: **`Database`** and **`Client User`** are what you connected to and as; **`Socket Directory`** says the connection went through a Unix socket in that directory rather than over the network, which is why there is no host or address row; **`Server Port`** is 5432; **`Options`** would show connection options passed along; **`Protocol Version`** is 3.0, the wire protocol, which [[the-wire-protocol]] takes apart byte by byte; **`Password Used`** is false, and the last section of this lesson explains why none was needed; **`GSSAPI Authenticated`** and **`SSL Connection`** are false because neither Kerberos nor TLS is in play on a local socket; **`Backend PID`** is the process id of the server process serving *this* connection, which is how you find or cancel your own query in [[monitoring]]; **`Superuser`** is on, matching the `#` in the prompt; **`Hot Standby`** is off, meaning this server is not a read-only replica, a state [[replication]] is about.

The same facts are available as SQL, which matters because a program cannot read `\conninfo`:

```console
learner=# SELECT current_user, current_database(), inet_server_port();
 current_user | current_database | inet_server_port 
--------------+------------------+------------------
 learner      | learner          |                 
(1 row)
```

`current_user` and `current_database()` need no explanation; `inet_server_port()` is **empty**, not 5432, and that emptiness is the point. The function reports the port of the TCP connection, and there is no TCP connection: this session came in over a socket file. An empty cell in psql's aligned output is a `NULL`.

Three backslash commands answer *what is here*:

```console
learner=# \l
                                                 List of databases
   Name    |  Owner   | Encoding | Locale Provider | Collate |  Ctype  | Locale | ICU Rules |   Access privileges   
-----------+----------+----------+-----------------+---------+---------+--------+-----------+-----------------------
 learner   | learner  | UTF8     | libc            | C.UTF-8 | C.UTF-8 |        |           | 
 postgres  | postgres | UTF8     | libc            | C.UTF-8 | C.UTF-8 |        |           | 
 template0 | postgres | UTF8     | libc            | C.UTF-8 | C.UTF-8 |        |           | =c/postgres          +
           |          |          |                 |         |         |        |           | postgres=CTc/postgres
 template1 | postgres | UTF8     | libc            | C.UTF-8 | C.UTF-8 |        |           | =c/postgres          +
           |          |          |                 |         |         |        |           | postgres=CTc/postgres
(4 rows)
```

`\l` lists databases. There are four on a new cluster, and all four are worth knowing: **`learner`** is yours, created by this sandbox and owned by you; **`postgres`** is a database that exists so that tools have somewhere to connect when they do not care which database they are in; **`template1`** is the pattern every new database is copied from, so an extension or table installed there appears in every database made afterwards; **`template0`** is a pristine copy of `template1` that nobody is allowed to connect to, kept so there is always a known-good original.

The columns: **`Encoding`** is how text is stored, `UTF8`; **`Locale Provider`** is which library decides sorting and character classification, `libc` here, with `icu` the alternative; **`Collate`** and **`Ctype`** are the locales for sorting and for classifying characters, `C.UTF-8` meaning byte order with UTF-8 awareness; **`Locale`** and **`ICU Rules`** are empty because this cluster uses the libc provider; **`Access privileges`** is empty for the two ordinary databases, meaning default rights, while the templates carry explicit grants. The `+` at the end of a line means *this value continues on the next line* — psql's way of printing a multi-line value. All of this is the subject of [[localization]] and [[databases-and-tablespaces]].

```console
learner=# \dt
Did not find any tables.
learner=# \du
                             List of roles
 Role name |                         Attributes                         
-----------+------------------------------------------------------------
 learner   | Superuser
 postgres  | Superuser, Create role, Create DB, Replication, Bypass RLS
learner=# \dn
      List of schemas
  Name  |       Owner       
--------+-------------------
 public | pg_database_owner
(1 row)
```

**`\dt`** lists tables, and there are none: your database is empty, and the system's own tables are hidden from this list because they live in another schema. **`\du`** lists roles, which is what PostgreSQL calls users and groups: `learner`, a superuser because this is a teaching machine, and `postgres`, the cluster's original superuser with every attribute set. In a real deployment your application's role would have none of those attributes, and [[roles-and-security]] is where that is done properly. **`\dn`** lists schemas, the namespaces inside a database: one, `public`, owned by `pg_database_owner`, which is a role that means *whoever owns this database*. Schemas get their own lesson in [[databases-and-tablespaces]].

Make something, and watch the listings change:

```console
learner=# CREATE TABLE cities (name text PRIMARY KEY, country text NOT NULL);
CREATE TABLE
learner=# \dt
          List of tables
 Schema |  Name  | Type  |  Owner  
--------+--------+-------+---------
 public | cities | table | learner
(1 row)
learner=# \d cities
              Table "public.cities"
 Column  | Type | Collation | Nullable | Default 
---------+------+-----------+----------+---------
 name    | text |           | not null | 
 country | text |           | not null | 
Indexes:
    "cities_pkey" PRIMARY KEY, btree (name)
learner=# \q
```

**`CREATE TABLE`** is the server's acknowledgement: statements that change things answer with their own name, and `INSERT`, `UPDATE` and `DELETE` add counts to theirs. The type is `text`, PostgreSQL's ordinary string type, with no length to choose; [[data-types]] explains why `varchar(50)` is usually a worse answer than `text`.

**`\dt`** now shows one row: the schema it is in, its name, its type — `table`, as against a view or a sequence — and its owner.

**`\d cities`** describes one table, and three things in it were never typed by you. The **`Nullable`** column says `not null` for `name` as well as `country`, because a primary key cannot be null. The **`Indexes`** section lists `cities_pkey`, a unique btree index the server created to enforce that key: a primary key is a constraint, and the index is how it is enforced, which is why [[indexes]] and [[constraints]] keep meeting. **`Default`** and **`Collation`** are empty for both columns.

## Four prompts

The prompt changes shape to tell you what psql is waiting for. All four appear in this session:

```console runnable
$ psql
psql (18.6 (Ubuntu 18.6-0ubuntu0.26.04.1))
Type "help" for help.

learner=# SELECT name
learner-# FROM cities
learner-# WHERE country = 'NG';
 name  
-------
 Lagos
(1 row)

learner=# SELECT 'oops
learner'# ' AS recovered;
 recovered 
-----------
 oops     +

(1 row)

learner=# SELECT count(*) FROM cities
learner-# \r
Query buffer reset (cleared).
learner=# \q
```

- **`learner=#`** — ready for a new statement.
- **`learner-#`** — the statement is unfinished, because no semicolon has arrived. Exactly like SQLite's `...>`, and the same cure.
- **`learner'#`** — you are inside a single-quoted string. Everything typed, including semicolons and newlines, is part of that string until a closing `'`. The result shows what that did: the value is `oops` followed by a newline, and psql marks the wrapped line with `+`.
- **`\r`** — not a prompt but the way out: it throws away whatever has been typed so far. The `\r` command works at any of these prompts, and `Ctrl-C` does the same.

A fourth form, **`learner(#`**, appears when a parenthesis is open, and **`learner"#`** when a double-quoted name is. The letter before the `=` is always the database, which is how you avoid running a statement against the wrong one.

```quiz
id: pg-psql-prompt
question: Your prompt reads `learner'#` and `\q` does nothing but add a line. What is going on?
options:
  - The connection dropped and psql is reconnecting
  - text: An opened single quote makes everything, including `\q`, part of a string literal
    correct: true
  - The server is waiting for a lock
  - psql is in transaction mode and needs a COMMIT
explain: "Inside a string literal, nothing is a command. Close the quote, or type `Ctrl-C`, or use `\\r` once the quote is closed. A prompt ending in `'#` always means a string is open; `(#` means a parenthesis is."
```

## The same answers without the shell

Everything above has a non-interactive form, and this is the form that goes in scripts, in checks, and in the rest of this course when the output is what matters:

```console runnable
$ psql -c "SELECT version()"
                                                                version                                                                
---------------------------------------------------------------------------------------------------------------------------------------
 PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1) on aarch64-unknown-linux-gnu, compiled by gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0, 64-bit
(1 row)

$ psql -tAc "SELECT current_user"
learner
```

**`-c`** runs one statement and exits, printing the result in the same aligned format the interactive session uses. **`-t`** turns off the header and the row count, and **`-A`** turns off alignment, so `-tAc` gives you one bare value with no padding — the form to use when a shell variable or a check is going to read it. The `version()` string is worth reading once: upstream version, distribution build, the machine's architecture, and the compiler the package was built with.

```console runnable
$ psql -c "\dt"
          List of tables
 Schema |  Name  | Type  |  Owner  
--------+--------+-------+---------
 public | cities | table | learner
(1 row)

$ psql -l
                                                 List of databases
   Name    |  Owner   | Encoding | Locale Provider | Collate |  Ctype  | Locale | ICU Rules |   Access privileges   
-----------+----------+----------+-----------------+---------+---------+--------+-----------+-----------------------
 learner   | learner  | UTF8     | libc            | C.UTF-8 | C.UTF-8 |        |           | 
 postgres  | postgres | UTF8     | libc            | C.UTF-8 | C.UTF-8 |        |           | 
 template0 | postgres | UTF8     | libc            | C.UTF-8 | C.UTF-8 |        |           | =c/postgres          +
           |          |          |                 |         |         |        |           | postgres=CTc/postgres
 template1 | postgres | UTF8     | libc            | C.UTF-8 | C.UTF-8 |        |           | =c/postgres          +
           |          |          |                 |         |         |        |           | postgres=CTc/postgres
(4 rows)

$ psql -d postgres -c "SELECT count(*) FROM pg_database"
 count 
-------
     4
(1 row)
```

A backslash command works after `-c` too, which is how a script asks for a listing. **`-l`** is a shortcut for `-c "\l"` that does not even need a database to connect to. **`-d postgres`** chooses the database, and the first bare argument does the same thing, so `psql postgres -tAc "select 1"` is the shortest form of all. The count comes from `pg_database`, a table in the catalog: `\l` is a query against it with nicer formatting, and [[the-catalogs]] is the module where you stop needing the backslash commands at all.

## What the connection went through

No password was typed anywhere above, and that deserves an explanation rather than a shrug. Look at the socket directory, including the names starting with a dot:

```console runnable
$ ls -la /var/run/postgresql/
total 20
drwxrwsr-x 2 postgres postgres 4096 Oct 24 18:22 .
drwxr-xr-x 1 root     root     4096 Oct 24 18:11 ..
srwxrwxrwx 1 postgres postgres    0 Oct 24 18:22 .s.PGSQL.5432
-rw------- 1 postgres postgres   70 Oct 24 18:22 .s.PGSQL.5432.lock
-rw-r--r-- 1 postgres postgres    6 Oct 24 18:22 18-main.pid
```

**`.s.PGSQL.5432`** is the socket, and the `s` at the start of its permissions is the file type: a Unix domain socket, not a regular file. Its name starts with a dot, so plain `ls` hides it, which is why the `-a` matters here. **`.s.PGSQL.5432.lock`** holds the server's identity so a second server cannot claim the same socket, and **`18-main.pid`** holds the main process id. The directory is owned by `postgres`, and the socket is readable and writable by everyone, so any account on this machine may *attempt* a connection.

What happens next is authentication, and on this socket it is **peer** authentication: the server asks the kernel which operating system user is at the other end of the socket, and lets them in as the PostgreSQL role of the same name. Nothing is typed, nothing is sent, and nothing can be stolen, because the answer comes from the kernel rather than from the client. `whoami` says `learner`, and that is why `learner` is who you were:

```console runnable
$ whoami
learner

$ psql -tAc "select inet_server_addr() is null as over_the_socket"
t
```

Ask for the same database over TCP instead, and the welcome is different:

```console runnable
$ psql -w "host=127.0.0.1 dbname=learner" -tAc "select 1"; echo "exit status $?"
psql: error: connection to server at "127.0.0.1", port 5432 failed: fe_sendauth: no password supplied
exit status 2
```

**`host=127.0.0.1 dbname=learner`** is a connection string, the other way to say where to connect; **`-w`** means *never prompt me for a password*, which is what you want in a script and what keeps this fence from hanging. The server accepted the TCP connection and then asked for a password, because the rules for network connections are not the rules for the socket, and **`fe_sendauth: no password supplied`** is the client saying it had none to send. The exit status is **2**, psql's code for *could not connect*, as against 1 for a failed statement and 3 for a script error.

Those rules live in a file called `pg_hba.conf`, one line per *who may connect from where, to what, and how*. Reading and writing it is a module of its own, [[client-authentication]]; what to take from here is that a connection has a path and a method, that the local socket is the path with no password on most machines, and that the same role can be allowed one way and refused another.

The server's own settings answer where all this comes from:

```console runnable
$ psql -tAc "show data_directory"
/var/lib/postgresql/18/main

$ psql -tAc "show unix_socket_directories"
/var/run/postgresql

$ psql -tAc "show port"
5432
```

`SHOW` prints one server setting, and these three are the ones you just saw from outside: where the data is, where the socket is, which port it listens on. `pg_lsclusters` read the same values from Debian's configuration; the server is the authority. There are about 350 of these settings, and [[configuration]] is the module about the ones that matter.

```quiz
id: pg-psql-no-password
question: Why did `psql` with no arguments need no password, while the same user over `host=127.0.0.1` was asked for one?
options:
  - The socket connection is encrypted, so a password is unnecessary
  - text: The two paths are matched by different rules, and the socket's rule authenticates by asking the kernel who you are
    correct: true
  - PostgreSQL only asks for a password when the database is not your own
  - The first connection used a cached password from an earlier session
explain: "`pg_hba.conf` matches a connection by its type — local socket or host — and applies that line's method. The local line here uses peer, which trusts the kernel's answer about the connecting user; the host line asks for a password, which psql had none of. Nothing was cached and nothing was encrypted."
```

```mistakes
- **Reading `psql` as a server command.** It is a client. Starting it does not start a server, and a refused connection is usually a server that is not running, not a broken client.
- **Expecting `inet_server_port()` to show 5432 on a local connection.** Over a socket there is no TCP connection, so it and `inet_server_addr()` are null. `show port` is the question you meant.
- **Hunting for the socket with plain `ls`.** Its name begins with a dot. Use `ls -a`, or ask the server with `show unix_socket_directories`.
- **Taking the empty cell in psql's output for an empty string.** It is `NULL`. Set `\pset null '(null)'` once and the difference becomes visible everywhere.
- **Typing a statement and waiting at `learner-#`.** The semicolon is the end of a statement. Until it arrives, nothing has been sent.
- **Using `\dt` in a script.** It works after `-c`, but the format is for people. A script should query the catalog, which [[the-catalogs]] covers, or ask for `-tA` output.
- **Trusting that the sandbox's superuser `learner` resembles production.** It does not. An application role should own its tables and nothing else.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each task can be done on its own.

```task
id: pg-psql-where-am-i
title: Write down where you are
goal: |
  Work in `~/lab/getting-started/postgres-and-psql`.

  Write a file named `where.txt` with exactly four lines, each a bare value from the server, in this order: the current database, the current user, the port, and the data directory. No headers, no padding, no quotes.

  Get every value from the server itself rather than typing what this lesson showed.
setup: |
  mkdir -p /home/learner/lab/getting-started/postgres-and-psql
hints:
  - '`-t` drops the header and the footer, `-A` drops the alignment, and `-c` takes the statement.'
  - 'A single statement can return one row of four values, but the file wants four lines, so four commands appended to the file is the simpler route.'
  - '`show port` and `show data_directory` are settings; `current_database()` and `current_user` are functions.'
checks:
  - name: The file has four lines
    run: cd /home/learner/lab/getting-started/postgres-and-psql && wc -l < where.txt
    expect: "4"
  - name: The first two lines are this connection's database and user
    run: cd /home/learner/lab/getting-started/postgres-and-psql && head -2 where.txt
    expect: |
      learner
      learner
  - name: The last two lines match what the server reports now
    run: cd /home/learner/lab/getting-started/postgres-and-psql && test "$(sed -n 3p where.txt)" = "$(psql -tAc 'show port')" && test "$(sed -n 4p where.txt)" = "$(psql -tAc 'show data_directory')" && echo matches
    expect: matches
solution: |
  cd ~/lab/getting-started/postgres-and-psql
  psql -tAc "select current_database()" > where.txt
  psql -tAc "select current_user" >> where.txt
  psql -tAc "show port" >> where.txt
  psql -tAc "show data_directory" >> where.txt
  cat where.txt
```

```task
id: pg-psql-first-table
title: Make a table and describe it
goal: |
  In your `learner` database, create a table named `airports` with three columns: `code` as `text`, the primary key; `city` as `text`, not null; and `elevation` as `integer`, which may be null. Insert at least three rows.

  Then save the description psql gives for that table — the output of `\d airports` — to `airports.txt` in this lesson's directory.
setup: |
  mkdir -p /home/learner/lab/getting-started/postgres-and-psql
hints:
  - 'A backslash command works after `-c`, so `psql -c "\d airports"` can be redirected to a file.'
  - 'The primary key gives you `not null` on `code` without asking for it.'
  - 'Leaving `elevation` without `NOT NULL` is what makes it nullable; no keyword is needed.'
checks:
  - name: The table exists with the three columns, typed as asked
    run: psql -tAc "select format('%s/%s/%s', (select count(*) from information_schema.columns where table_name = 'airports' and column_name = 'code' and data_type = 'text' and is_nullable = 'NO'), (select count(*) from information_schema.columns where table_name = 'airports' and column_name = 'city' and data_type = 'text' and is_nullable = 'NO'), (select count(*) from information_schema.columns where table_name = 'airports' and column_name = 'elevation' and data_type = 'integer' and is_nullable = 'YES'))"
    expect: 1/1/1
  - name: code is the primary key
    run: psql -tAc "select count(*) from pg_index i join pg_class c on c.oid = i.indrelid where c.relname = 'airports' and i.indisprimary and i.indkey::text = (select attnum::text from pg_attribute where attrelid = c.oid and attname = 'code')"
    expect: "1"
  - name: There are at least three rows
    run: psql -tAc "select count(*) >= 3 from airports"
    expect: t
  - name: The saved description is psql's, for this table
    run: cd /home/learner/lab/getting-started/postgres-and-psql && grep -q 'Table "public.airports"' airports.txt && grep -q 'airports_pkey' airports.txt && echo saved
    expect: saved
solution: |
  cd ~/lab/getting-started/postgres-and-psql
  psql -c "CREATE TABLE airports (code text PRIMARY KEY, city text NOT NULL, elevation integer)"
  psql -c "INSERT INTO airports VALUES ('CAI', 'Cairo', 74), ('LOS', 'Lagos', 41), ('NBO', 'Nairobi', 1624)"
  psql -c "\d airports" > airports.txt
  cat airports.txt
```

```task
id: pg-psql-two-paths
title: Keep both answers from both paths
goal: |
  Prove to yourself that the socket and the network are different doors.

  In this lesson's directory, write `socket.txt` with the single value `t` or `f` that the server gives for `select inet_server_addr() is null` over the default local connection, and `tcp.txt` with whatever `psql` prints when you ask for the same thing over `host=127.0.0.1` without letting it prompt for a password.

  Both files must contain what the commands actually produced, including the error.
setup: |
  mkdir -p /home/learner/lab/getting-started/postgres-and-psql
hints:
  - 'The default connection needs no host at all; `-tAc` gives the bare value.'
  - 'For the second one, a connection string as the first argument works: `psql -w "host=127.0.0.1 dbname=learner" -tAc "..."`.'
  - 'The error arrives on the standard error stream, so redirect it with `2>` or fold it in with `2>&1`.'
checks:
  - name: The socket answer is the server's own
    run: cd /home/learner/lab/getting-started/postgres-and-psql && test "$(cat socket.txt)" = "$(psql -tAc 'select inet_server_addr() is null')" && cat socket.txt
    expect: t
  - name: The TCP attempt was refused for want of a password
    run: cd /home/learner/lab/getting-started/postgres-and-psql && grep -c "no password supplied" tcp.txt
    expect: "1"
  - name: That refusal names the host and the port it tried
    run: cd /home/learner/lab/getting-started/postgres-and-psql && grep -q '127.0.0.1' tcp.txt && grep -q '5432' tcp.txt && echo named
    expect: named
solution: |
  cd ~/lab/getting-started/postgres-and-psql
  psql -tAc "select inet_server_addr() is null" > socket.txt
  psql -w "host=127.0.0.1 dbname=learner" -tAc "select inet_server_addr() is null" > tcp.txt 2>&1
  cat socket.txt
  cat tcp.txt
```
