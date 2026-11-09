---
id: the-pg-hba-file
title: "The pg_hba file"
summary: "The file that decides who may connect, read field by field, where the first line that matches is the only one that counts."
minutes: 50
objectives:
  - "Read a pg_hba record field by field, and write one that matches the connection you mean."
  - "Say what each of the six record types matches, and what happens to a record that cannot match at all."
  - "Use the keywords and list forms the database and user fields accept, including a group and a file of names."
  - "Explain why the first matching line decides, and tell the two refusals apart from the log and the client error."
  - "Read the file through the server's own view, including included files and the errors a bad line produces."
---

Everything in the previous module was about how a running server behaves. This module is about the question that comes before any of it, which is whether a client is allowed to open a connection in the first place, and the whole of the answer lives in one file.

That file is `pg_hba.conf`, and the three letters stand for host based authentication. It holds an ordered list of records, one per line, and when a connection request arrives the server walks the list from the top and stops at the first record whose type, database, user and address all match the request. The method named on that one line is the only method tried. If it fails the connection fails, and the server does not go on looking for a kinder line further down.

That last sentence is the whole file in one idea and it is the thing people get wrong. A `pg_hba.conf` is not a set of permissions that add up. It is a sequence of patterns, and a line that would have let somebody in is irrelevant if a line above it matched first.

This lesson is about the shape of the file and about reading it. The methods themselves, which is the last field of every record, get the rest of the module. The cluster is its own, on port 5601, and it logs with no line prefix at all so that every log line quoted here is exactly what the server wrote.

```console runnable
$ initdb -D pg -U learner --locale=C --encoding=UTF8 2>&1 | tail -2
    pg_ctl -D pg -l logfile start
```

```console runnable
$ printf 'autovacuum = off\nlog_line_prefix = %s\nlog_connections = %s\n' "''" "'authentication,authorization'" >> pg/postgresql.conf
```

## The file as it ships

A file made by `initdb` is a hundred and twenty six lines of which a hundred and sixteen are comments. Six lines are rules. The comments are worth reading once in your life because they are the only documentation that travels with the cluster, and then they are worth never reading again.

```console runnable
$ wc -l pg/pg_hba.conf
126 pg/pg_hba.conf
```

```console runnable
$ grep -c '^#' pg/pg_hba.conf
116
```

```console runnable
$ grep -vE '^[[:space:]]*#|^[[:space:]]*$' pg/pg_hba.conf
local   all             all                                     trust
host    all             all             127.0.0.1/32            trust
host    all             all             ::1/128                 trust
local   replication     all                                     trust
host    replication     all             127.0.0.1/32            trust
host    replication     all             ::1/128                 trust
```

Those six are the defaults and they are the reason a fresh cluster lets its own owner straight in. Line one covers Unix socket connections for every database and every user with the method `trust`, which means no credential is asked for at all. Lines two and three do the same for TCP connections from the machine itself, on IPv4 and on IPv6. Lines four to six repeat the pattern for replication connections, which are a separate thing the database field has a keyword for.

`trust` on all six is safe only because the cluster has just been created and has no port open to anywhere but this machine. It is not a configuration anybody should run with, and the first thing the next lesson does is replace it.

The commented header above the rules is the field order, and it is worth keeping in mind while writing a line by hand, because the fields are positional and nothing but whitespace separates them.

```console runnable
$ grep -n 'TYPE  DATABASE' pg/pg_hba.conf
114:# TYPE  DATABASE        USER            ADDRESS                 METHOD
```

A cluster installed from the Debian or Ubuntu packages, which is what the `switchyard` sandbox has, ships a different file. The package replaces `trust` with `peer` for socket connections and `scram-sha-256` for TCP ones, which is the configuration a server should actually start life with, and it adds a first line for the `postgres` role.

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

The difference matters when reading somebody else's cluster, because the defaults depend on who made it. A file with six `trust` lines was made by `initdb` and never touched. A file with `peer` and `scram-sha-256` came from a package.

```console runnable
$ pg_ctl -D pg -l pg.log -o "-p 5601 -k /home/learner/lab/hb" start | tail -1
server started
```

```console runnable
$ export PGHOST=/home/learner/lab/hb PGPORT=5601 PGDATABASE=postgres
```

## The view that parses the file for you

The server exposes its own parse of the file as a view, and reading the view rather than the file is the right habit for two reasons. The view shows the file as the server understood it, with each field separated out and each keyword left as it was written, and it shows the parse errors that a reload wrote into the log and nowhere else.

```console runnable
$ psql -c "select attname, format_type(atttypid, null) as type from pg_attribute where attrelid = 'pg_hba_file_rules'::regclass and attnum > 0 order by attnum"
   attname   |  type   
-------------+---------
 rule_number | integer
 file_name   | text
 line_number | integer
 type        | text
 database    | text[]
 user_name   | text[]
 address     | text
 netmask     | text
 auth_method | text
 options     | text[]
 error       | text
(11 rows)
```

Eleven columns. The first three say where the record came from, which is the file name and the line number, with a rule number that counts only the records that parsed. The next five are the fields, with `database` and `user_name` being arrays because both fields take comma separated lists. `options` is the method's own options, which are the key equals value pairs after the method name. `error` is null for a record that parsed and holds the complaint for one that did not.

Both views that read these files are restricted. An ordinary role asking for `pg_hba_file_rules` gets a permission error, because the file names roles and networks and is therefore information about the shape of the deployment. A superuser may read it, and so may a role granted `pg_read_all_settings`.

```console runnable
$ psql -c "select rule_number, type, database, user_name, address, netmask, auth_method from pg_hba_file_rules"
 rule_number | type  |   database    | user_name |  address  |                 netmask                 | auth_method 
-------------+-------+---------------+-----------+-----------+-----------------------------------------+-------------
           1 | local | {all}         | {all}     |           |                                         | trust
           2 | host  | {all}         | {all}     | 127.0.0.1 | 255.255.255.255                         | trust
           3 | host  | {all}         | {all}     | ::1       | ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff | trust
           4 | local | {replication} | {all}     |           |                                         | trust
           5 | host  | {replication} | {all}     | 127.0.0.1 | 255.255.255.255                         | trust
           6 | host  | {replication} | {all}     | ::1       | ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff | trust
(6 rows)
```

The six default records, now with the fields apart. Two things in that output are not in the file. The `database` and `user_name` values are arrays, printed in the array syntax with braces, so a field holding the single keyword `all` reads as a one element array. And the CIDR address on lines two and three has been split into an address and a netmask, with the prefix length expanded into the mask it means. That expansion is the clue that the view is showing a parse and not a transcription.

The companion view reads the user name map file, which is empty on a fresh cluster because nothing in the default file uses a map. That file and that view get their own lesson later in this module.

```console runnable
$ psql -c "select count(*) as mappings from pg_ident_file_mappings"
 mappings 
----------
        0
(1 row)
```

Four roles and one extra database, for the demonstrations below. The role `team` exists only to be a group, so it has `nologin`, and `rep` is a member of it.

```console runnable
$ psql -q -c "create role app login password 'labpass'" -c "create role rep login password 'labpass'" -c "create role other login password 'labpass'" -c "create role team nologin" -c "grant team to rep" -c "create database app"
```

## Six kinds of record

The first field is the record type and there are six of them. `local` matches a connection over the Unix domain socket. The other five all match TCP connections and differ in what they demand about encryption.

```console runnable
$ printf 'local        all all                trust\nhost         all all 127.0.0.1/32  trust\nhostssl      all all 127.0.0.1/32  trust\nhostnossl    all all 127.0.0.1/32  trust\nhostgssenc   all all 127.0.0.1/32  trust\nhostnogssenc all all 127.0.0.1/32  trust\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload | tail -1
server signaled
```

```console runnable
$ psql -c "select rule_number, line_number, type, error from pg_hba_file_rules"
 rule_number | line_number |     type     |                        error                        
-------------+-------------+--------------+-----------------------------------------------------
           1 |           1 | local        | 
           2 |           2 | host         | 
             |           3 | hostssl      | hostssl record cannot match because SSL is disabled
           3 |           4 | hostnossl    | 
           4 |           5 | hostgssenc   | 
           5 |           6 | hostnogssenc | 
(6 rows)
```

Five rules parsed and one did not, and the one that did not is the `hostssl` line. The error says it plainly, which is that a record requiring SSL cannot ever match on a server built or configured without it, so the server refuses to treat the line as a rule at all. Note the rule number on that row is empty while the line number is still three, which is the pattern for every unparseable record, and note that the five rules below it kept their numbering as though the bad line were not there.

The same complaint went to the log when the file was read, with a hint and a line reference attached.

```console runnable
$ grep -A2 'hostssl record' pg.log | head -3
LOG:  hostssl record cannot match because SSL is disabled
HINT:  Set "ssl = on" in postgresql.conf.
CONTEXT:  line 3 of configuration file "/home/learner/lab/hb/pg/pg_hba.conf"
```

That is the general shape of a configuration complaint from this file. The `LOG` line says what is wrong, the `HINT` says what to do about it, and the `CONTEXT` says which line of which file produced it. When a rule is not behaving, the log at the moment of the reload is the first place to look.

The five TCP types divide the world twice over. `host` matches a TCP connection whether or not it is encrypted. `hostssl` matches only an encrypted one and `hostnossl` only an unencrypted one. `hostgssenc` and `hostnogssenc` are the same pair for GSSAPI encryption rather than TLS. With TLS off on this server, an ordinary TCP connection is unencrypted, so a `hostnossl` record matches it.

```console runnable
$ printf 'local     all all              trust\nhostnossl all all 127.0.0.1/32 trust\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.4; psql -w -h 127.0.0.1 -U app -tAq -c "select current_user"
app
```

And the same connection against a file whose only TCP record is `hostssl`. The record cannot match, so nothing matches, and the error says so and ends by naming the encryption state of the connection it was judging.

```console runnable
$ printf 'local   all all              trust\nhostssl all all 127.0.0.1/32 trust\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.4; psql -w -h 127.0.0.1 -U app -tAq -c "select 1" 2>&1 | head -1
psql: error: connection to server at "127.0.0.1", port 5601 failed: FATAL:  no pg_hba.conf entry for host "127.0.0.1", user "app", database "postgres", no encryption
```

## The database field

The second field names which databases the record covers. It takes a database name, a comma separated list of names, or one of five keywords, and the keywords are where the interesting behaviour is.

```console runnable
$ printf 'local sameuser      all     trust\nlocal samerole      all     trust\nlocal replication   all     trust\nlocal app,postgres  app,rep trust\nlocal all           +team   trust\nlocal all           learner trust\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.4; psql -c "select rule_number, database, user_name from pg_hba_file_rules"
 rule_number |    database    | user_name 
-------------+----------------+-----------
           1 | {sameuser}     | {all}
           2 | {samerole}     | {all}
           3 | {replication}  | {all}
           4 | {app,postgres} | {app,rep}
           5 | {all}          | {+team}
           6 | {all}          | {learner}
(6 rows)
```

`all` matches every database. `sameuser` matches when the database name equals the connecting role name, which is the pattern for a cluster where every tenant has a database of their own named after them. `samerole` matches when the connecting role is a member of a role whose name equals the database name. `replication` matches a physical replication connection and nothing else, which is why the default file has separate lines for it. And a name beginning with a slash is a file holding names, the same form the user field takes.

`sameuser` is worth proving because it is the one keyword whose match depends on two halves of the request at once.

```console runnable
$ printf 'local sameuser all trust\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.4; psql -w -U app -d app -tAq -c "select current_user || ' in ' || current_database()"
app in app
```

The role `app` connecting to the database `app` matches. The same role connecting to `postgres` does not, and since that was the only record in the file, nothing matched at all.

```console runnable
$ psql -w -U app -d postgres -tAq -c "select 1" 2>&1 | head -1
psql: error: connection to server on socket "/home/learner/lab/hb/.s.PGSQL.5601" failed: FATAL:  no pg_hba.conf entry for host "[local]", user "app", database "postgres", no encryption
```

The `replication` keyword is narrower than it looks. A physical replication connection, the kind a standby or `pg_basebackup` makes, asks for it in the connection request and is matched only by a record whose database field is `replication`. The keyword `all` does not cover it. A logical replication connection, which asks for a named database instead, is an ordinary connection as far as this file is concerned and `all` covers it perfectly.

```console runnable
$ printf 'local all all trust\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.4; psql -w "replication=database" -tAq -c "IDENTIFY_SYSTEM" 2>&1 | cut -d'|' -f2,4
1|postgres
```

A file holding only `local all all trust` let the logical form through, since `replication=database` names a database. The physical form, which is `replication=true`, was refused, and the refusal has a wording of its own that mentions neither a database nor a record type.

```console runnable
$ psql -w "replication=true" -tAq -c "IDENTIFY_SYSTEM" 2>&1 | head -1
psql: error: connection to server on socket "/home/learner/lab/hb/.s.PGSQL.5601" failed: FATAL:  no pg_hba.conf entry for replication connection from host "[local]", user "learner", no encryption
```

Add the line and the physical connection is in. The `IDENTIFY_SYSTEM` reply has an empty database field for a physical connection, which is the difference showing from the other side.

```console runnable
$ printf 'local all         all trust\nlocal replication all trust\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.4; psql -w "replication=true" -tAq -c "IDENTIFY_SYSTEM" 2>&1 | cut -d'|' -f2,4
1|
```

## The user field

The third field names the roles. It takes a role name, a comma separated list, `all`, a group with a plus in front of it, or a file of names with a slash in front of it.

The plus form is the one to know, because it is the only place in this file where something is looked up in the database rather than matched as text. A record whose user field is `+team` matches any role that is a member of `team`, directly or through another group, which means adding a role to a group changes who may connect without the file changing at all.

```console runnable
$ printf 'local all +team trust\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.4; psql -w -U rep -tAq -c "select current_user"
rep
```

```console runnable
$ psql -w -U app -tAq -c "select 1" 2>&1 | head -1
psql: error: connection to server on socket "/home/learner/lab/hb/.s.PGSQL.5601" failed: FATAL:  no pg_hba.conf entry for host "[local]", user "app", database "postgres", no encryption
```

The role `rep` is a member of `team`, so it matched. The role `app` is not, so nothing matched. The refusal is the ordinary no entry wording again.

The file form is the other way of writing a list, and it exists so that a long list of names can live somewhere a configuration manager can generate it. The name after the at sign is resolved relative to the directory holding `pg_hba.conf`, and the view shows the expanded list rather than the file name, which is the single most useful thing about reading this through the view.

```console runnable
$ printf 'app\nrep\n' > pg/users.txt
```

```console runnable
$ printf 'local all @users.txt trust\nlocal all learner    trust\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.4; psql -c "select rule_number, user_name, auth_method from pg_hba_file_rules"
 rule_number | user_name | auth_method 
-------------+-----------+-------------
           1 | {app,rep} | trust
           2 | {learner} | trust
(2 rows)
```

The first record's user field reads as the two names from the file. Nothing in that output says a file was involved, which cuts both ways, since the expansion is what you want to see when checking who is covered and the file name is what you want to see when wondering why.

```console runnable
$ psql -w -U app -tAq -c "select current_user"
app
```

```console runnable
$ psql -w -U other -tAq -c "select 1" 2>&1 | head -1
psql: error: connection to server on socket "/home/learner/lab/hb/.s.PGSQL.5601" failed: FATAL:  no pg_hba.conf entry for host "[local]", user "other", database "postgres", no encryption
```

## The address field

The fourth field is present only on the five TCP record types, and a `local` record does not have one at all. It takes a CIDR block, an address with a separate netmask as a sixth field, a host name, a domain suffix beginning with a dot, or one of three keywords.

```console runnable
$ printf 'local all all                     trust\nhost  all all all                 trust\nhost  all all samehost            trust\nhost  all all samenet             trust\nhost  all all 10.0.0.0/8          trust\nhost  all all 192.168.1.1 255.255.255.0 trust\nhost  all all localhost           trust\nhost  all all .example.org        trust\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.4; psql -c "select rule_number, address, netmask from pg_hba_file_rules"
 rule_number |   address    |    netmask    
-------------+--------------+---------------
           1 |              | 
           2 | all          | 
           3 | samehost     | 
           4 | samenet      | 
           5 | 10.0.0.0     | 255.0.0.0
           6 | 192.168.1.1  | 255.255.255.0
           7 | localhost    | 
           8 | .example.org | 
(8 rows)
```

Eight records and five shapes of address. The `local` record has no address at all, so both columns are empty. The keywords `all`, `samehost` and `samenet` are stored as written, since there is nothing to expand. `all` matches any address. `samehost` matches any of the server's own addresses and `samenet` any address in any subnet the server is directly attached to, which means both of those depend on the machine's interfaces at the moment the connection arrives rather than on anything in the file.

The CIDR form is expanded into an address and a mask, which is the parse worth checking by eye, because a prefix length that is one digit out produces a block that is a hundred and twenty eight times too big and the file looks perfectly reasonable. Writing the address and the mask as two fields is the older form and is stored as written. A host name, or a domain suffix beginning with a dot, is resolved by a reverse lookup of the connecting address at connection time, which is a network round trip on every connection attempt and the reason the documentation steers people away from it.

## First match wins

The ordering rule is the one thing in this file that cannot be worked out from a single line. Two files with the same two records in opposite orders behave differently, and there is no warning for the order that cannot be reached.

```console runnable
$ printf 'local all app trust\nlocal all all reject\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.4; psql -w -U app -tAq -c "select current_user"
app
```

```console runnable
$ psql -w -U rep -tAq -c "select 1" 2>&1 | head -1
psql: error: connection to server on socket "/home/learner/lab/hb/.s.PGSQL.5601" failed: FATAL:  pg_hba.conf rejects connection for host "[local]", user "rep", database "postgres", no encryption
```

The role `app` matched the first record and got in. The role `rep` fell through to the second, which is a `reject`, and was refused. Now the same two records the other way around.

```console runnable
$ printf 'local all all reject\nlocal all app  trust\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.4; psql -w -U app -tAq -c "select 1" 2>&1 | head -1
psql: error: connection to server on socket "/home/learner/lab/hb/.s.PGSQL.5601" failed: FATAL:  pg_hba.conf rejects connection for host "[local]", user "app", database "postgres", no encryption
```

The `reject` matched first, and the `trust` line below it is unreachable. Nothing in the view marks it, nothing in the log complains, and the file reads like a file that permits `app`.

That is the argument for putting narrow records above broad ones as a habit rather than as a rule to be remembered, and for reading a file from the top as the server does rather than searching it for the name you care about.

## The two refusals

There are two ways for this file to say no and they are different events worth telling apart. A connection that matched a `reject` record was refused by a decision somebody wrote down. A connection that matched nothing at all fell off the end of the file.

```console runnable
$ printf 'local all learner trust\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.4; psql -w -U app -tAq -c "select 1" 2>&1 | head -1
psql: error: connection to server on socket "/home/learner/lab/hb/.s.PGSQL.5601" failed: FATAL:  no pg_hba.conf entry for host "[local]", user "app", database "postgres", no encryption
```

The second wording, the no entry one, is the one almost everybody sees, and it names the four things the server was matching on, which are the host, the user, the database and the encryption state. Those four are exactly the fields of a record, so the error is a description of the record you are missing. Reading it as a shopping list is the fastest way to fix it.

The `[local]` in place of a host is how a Unix socket connection prints itself. A TCP connection prints the address instead, which is the first thing to check when a rule that looks right is not matching, since a client connecting to `localhost` over TCP is matched by a `host` record and not by the `local` one.

## The log line that names the rule

Working out which record matched by reading the file is guesswork. The server will tell you, and the setting that makes it tell you is one the module on [[configuration]] met as a client default, which is `log_connections`. Given the value `authentication` it writes a line per successful authentication naming the method and the file and line number of the record that was used.

```console runnable
$ printf '# a comment, which still takes a line number\nlocal all learner trust\nlocal all all     trust\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.4; psql -w -U app -tAq -c "select 1" > /dev/null
```

```console runnable
$ grep 'connection authenticated' pg.log | tail -1
LOG:  connection authenticated: user="app" method=trust (/home/learner/lab/hb/pg/pg_hba.conf:3)
```

```console runnable
$ psql -w -U learner -tAq -c "select 1" > /dev/null
```

```console runnable
$ grep 'connection authenticated' pg.log | tail -1
LOG:  connection authenticated: user="learner" method=trust (/home/learner/lab/hb/pg/pg_hba.conf:2)
```

Two connections, two different records, and the server named each one by line number. The file's first line is a comment, so the record for `learner` is at line two and the one for `all` at line three, which is the detail to notice, because comment lines and blank lines consume line numbers while rule numbers skip them. A log line saying `pg_hba.conf:3` means the third line of the file, not the third rule.

The `authorization` value is the second half of the same setting and writes a line after the authentication succeeded and the database connection was established, which is where the database name and the application name appear.

```console runnable
$ grep 'connection authorized' pg.log | tail -1
LOG:  connection authorized: user=learner database=postgres application_name=psql
```

On a server where authentication is going wrong, those two lines together are the whole diagnosis. If neither appears, the connection never got as far as a matching record. If the first appears and the second does not, the file let the client in and something after it, usually a database that does not exist or a role without the connect privilege, refused.

## Includes

The file takes the same three include directives the configuration file does, which are `include`, `include_if_exists` and `include_dir`. They behave the way they do in `postgresql.conf` with one important difference, which is that order matters here, so an include is not merely a way of splitting a file up but a decision about where in the sequence the included records sit.

```console runnable
$ mkdir -p pg/hba.d
```

```console runnable
$ printf 'local all rep reject\n' > pg/hba.d/90-deny.conf
```

```console runnable
$ printf 'local all app trust\ninclude_dir hba.d\nlocal all all trust\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.4; psql -c "select rule_number, regexp_replace(file_name, '^.*/', '') as file, line_number, user_name, auth_method from pg_hba_file_rules"
 rule_number |     file     | line_number | user_name | auth_method 
-------------+--------------+-------------+-----------+-------------
           1 | pg_hba.conf  |           1 | {app}     | trust
           2 | 90-deny.conf |           1 | {rep}     | reject
           3 | pg_hba.conf  |           3 | {all}     | trust
(3 rows)
```

The included record landed between the two records of the main file, exactly where the directive sits, and the rule numbers run continuously across the two files while each line number counts within its own file. The `file_name` column is the only thing that says which file a record came from, and on a cluster with an include directory it is the column to select first.

```console runnable
$ psql -w -U rep -tAq -c "select 1" 2>&1 | head -1
psql: error: connection to server on socket "/home/learner/lab/hb/.s.PGSQL.5601" failed: FATAL:  pg_hba.conf rejects connection for host "[local]", user "rep", database "postgres", no encryption
```

```console runnable
$ psql -w -U learner -tAq -c "select current_user"
learner
```

`rep` was refused by the record in the included file and `learner` matched the record below the include. The sequence is one sequence.

A missing `include` target is where this file differs most sharply from `postgresql.conf`, and the difference is worth knowing before it happens. A parse failure anywhere in the file means the whole file is rejected, and the rules that were in force before the reload stay in force.

```console runnable
$ printf 'local all all trust\ninclude nope.conf\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.6; psql -c "select line_number, error from pg_hba_file_rules where error is not null"
 line_number |                                       error                                        
-------------+------------------------------------------------------------------------------------
           2 | could not open file "/home/learner/lab/hb/pg/nope.conf": No such file or directory
(1 row)
```

```console runnable
$ grep 'was not reloaded' pg.log | tail -1
LOG:  /home/learner/lab/hb/pg/pg_hba.conf was not reloaded
```

```console runnable
$ psql -w -U rep -tAq -c "select 1" 2>&1 | head -1
psql: error: connection to server on socket "/home/learner/lab/hb/.s.PGSQL.5601" failed: FATAL:  pg_hba.conf rejects connection for host "[local]", user "rep", database "postgres", no encryption
```

The view shows the error, because the view parses the file at the moment it is queried and is therefore reporting the file on disk. The log says the file was not reloaded. And the connection test shows the old rules still deciding, which is the `reject` from the include directory that the new file does not contain at all.

That combination is a trap in both directions. A reload that silently keeps the old rules is a mercy when the mistake would have locked everybody out, and it is a liability when somebody has edited a file, seen no error on the command line, and believes the change is live. The reload is not silent, but it is only in the log.

```console runnable
$ printf 'local all all trust\ninclude_if_exists nope.conf\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.6; psql -tAq -c "select count(*) || ' rules and ' || count(error) || ' errors' from pg_hba_file_rules"
1 rules and 0 errors
```

```console runnable
$ psql -w -U rep -tAq -c "select current_user"
rep
```

`include_if_exists` treats a missing file as nothing to include, so the file parsed, one rule is in force, and the connection the old rules rejected now succeeds.

## Three lines the server will not take

Three mistakes account for most parse errors in this file, and each one produces a message that names the field it could not make sense of.

```console runnable
$ printf 'hostfoo all all 127.0.0.1/32 trust\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.6; psql -c "select line_number, type, error from pg_hba_file_rules where error is not null"
 line_number | type |               error               
-------------+------+-----------------------------------
           1 |      | invalid connection type "hostfoo"
(1 row)
```

A misspelled record type, with no rule number and no type in the row, since the type was the thing that could not be parsed.

```console runnable
$ printf 'local all all nosuchmethod\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.6; psql -tAq -c "select error from pg_hba_file_rules where error is not null"
invalid authentication method "nosuchmethod"
```

A method name the server does not know. The list of methods it does know is the subject of the rest of this module.

```console runnable
$ printf 'local all all trust map=m1\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.6; psql -tAq -c "select error from pg_hba_file_rules where error is not null" | fold -s -w 92
authentication option "map" is only valid for authentication methods ident, peer, gssapi, 
sspi, cert, and oauth
```

And an option that is valid but not here. The `map` option attaches a user name map to a record, and the error names the six methods that accept one, which between them are every method where the name the client proves is not already a role name. Reading that list is a good way to learn which methods those are.

## What the file does not control

Two things people expect this file to do, it does not do.

It does not care about its own permissions. A `pg_hba.conf` that anybody on the machine can write is parsed and obeyed without a word, unlike a server key file, which the server refuses to use unless it is tightly held. Protecting the file is the operating system's job and nothing in the server will remind you.

```console runnable
$ printf 'local all all trust\nhost  all all 127.0.0.1/32 trust\nlocal replication all trust\n' > pg/pg_hba.conf
```

```console runnable
$ chmod 666 pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.4; psql -tAq -c "select count(*) || ' rules from a file of mode ' || '666' from pg_hba_file_rules"
3 rules from a file of mode 666
```

```console runnable
$ chmod 600 pg/pg_hba.conf
```

And it does not grant anything. A record that matches and whose method succeeds produces an authenticated connection and nothing more. Whether that role may then connect to that database is a privilege question, which the module on [[roles-and-security]] covers, and a role can pass this file and still be refused at the next step.

## The same job in MySQL

MySQL answers the same question with a table rather than a file. An account is a row in `mysql.user`, the name of an account is a user name and a host pattern together, and the pattern in the row is what a `pg_hba.conf` record's address field would be.

```console runnable
$ mysql -NB -e "select ordinal_position, column_name from information_schema.columns where table_schema = 'mysql' and table_name = 'user' and column_name in ('User', 'Host', 'plugin', 'ssl_type', 'account_locked', 'password_expired') order by ordinal_position"
1	Host
2	User
32	ssl_type
40	plugin
42	password_expired
45	account_locked
```

The columns that correspond to a `pg_hba.conf` record are spread across a wide table. `Host` and `User` are the first two columns and together they are the account's identity. `plugin` is the authentication method, which is the last field of a Postgres record. `ssl_type` is the encryption requirement, which is the choice between `host` and `hostssl`. The password itself is in that table too and is never worth selecting.

```console runnable
$ mysql -NB -e "select user, host, plugin from mysql.user order by user, host"
debian-sys-maint	localhost	auth_socket
learner	localhost	auth_socket
mysql.infoschema	localhost	caching_sha2_password
mysql.session	localhost	caching_sha2_password
mysql.sys	localhost	caching_sha2_password
root	localhost	auth_socket
```

Six accounts on a stock server, of which three are reserved internal accounts and three are real. Every one of them is restricted to `localhost`, and the method is in the `plugin` column rather than in a separate file.

The difference from Postgres that matters is the matching rule. Two rows may have the same user name and different host patterns, and MySQL does not take the first one it finds. It sorts the candidates and takes the most specific host, with a literal host beating a pattern and a pattern beating `%`.

```console runnable
$ mysql -e "create user 'hb'@'%' identified by 'labpass'; create user 'hb'@'localhost' identified by 'labpass2'" 2>&1 | tail -1
```

```console runnable
$ mysql -NB -e "select user, host from mysql.user where user = 'hb' order by host"
hb	%
hb	localhost
```

```console runnable
$ mysql -h 127.0.0.1 -u hb -plabpass2 -NB -e "select current_user(), user()" 2>&1 | grep -v Warning
hb@localhost	hb@localhost
```

Two accounts named `hb`, with different passwords, and a connection from the local machine. The specific account won, which `current_user` confirms, and the password that belongs to the other account is therefore refused.

```console runnable
$ mysql -h 127.0.0.1 -u hb -plabpass -NB -e "select 1" 2>&1 | grep -v Warning | head -1
ERROR 1045 (28000): Access denied for user 'hb'@'localhost' (using password: YES)
```

That is the behaviour to hold next to first match wins, because it is the opposite habit. In Postgres a broad record placed above a narrow one hides the narrow one. In MySQL a broad account never hides a narrow one, and the two broadest things you can write, which are `%` as a host and a user name that is empty, are the two that bite people, because an account nobody remembers creating can still be the one that does not get chosen.

A host pattern that does not match the connection is simply not a candidate, and the error then names the host the server saw rather than the pattern that failed.

```console runnable
$ mysql -e "create user 'hb2'@'10.0.0.%' identified by 'labpass'" 2>&1 | tail -1
```

```console runnable
$ mysql -NB -e "select user, host from mysql.user where user like 'hb%' order by user, host"
hb	%
hb	localhost
hb2	10.0.0.%
```

```console runnable
$ mysql -h 127.0.0.1 -u hb2 -plabpass -NB -e "select 1" 2>&1 | grep -v Warning | head -1
ERROR 1045 (28000): Access denied for user 'hb2'@'localhost' (using password: YES)
```

```console runnable
$ mysql -e "drop user 'hb'@'%'; drop user 'hb'@'localhost'; drop user 'hb2'@'10.0.0.%'" 2>&1 | tail -1
```

```console runnable
$ mysql -NB -e "select plugin, count(*) from mysql.user group by plugin order by plugin"
auth_socket	3
caching_sha2_password	3
```

## And in SQLite

SQLite has no authentication at all. There is no server to connect to, no account, no method, and nothing in the library that corresponds to any field of a `pg_hba.conf` record. A process that can open the file can read and write every table in it.

```console runnable
$ sqlite3 s.db "create table t (x int);"
```

```console runnable
$ stat -c '%a %U %n' s.db
644 learner s.db
```

```console runnable
$ sqlite3 s.db "select count(*) from pragma_function_list where name like '%auth%';"
0
```

```console runnable
$ sqlite3 s.db "select count(*) from pragma_pragma_list where name like '%auth%';"
0
```

There is no function and no pragma with the word in its name, which is the honest answer to the question. The access control on a SQLite database is the file's mode and owner, and that is the whole of it.

```console runnable
$ chmod 600 s.db
```

```console runnable
$ stat -c '%a %n' s.db
600 s.db
```

```console runnable
$ rm -f s.db
```

Which is worth stating rather than glossing over, because it changes how a SQLite file should be treated. A Postgres cluster's data directory being readable is a problem but not an immediate breach, since the server is still between a client and the data. A SQLite file being readable is the breach. The design that follows from that is to keep the file in a directory only the application's own account can enter, and to treat anything that can run as that account as having full access to the data.

## What to remember

The server reads `pg_hba.conf` from the top and stops at the first record whose type, database, user and address all match the request, and the method on that line is the only one tried.

A record that would have let a client in is unreachable if a broader record sits above it, and nothing in the server warns about it.

The six record types are `local` for the Unix socket and `host`, `hostssl`, `hostnossl`, `hostgssenc` and `hostnogssenc` for TCP, where the pairs differ only in what they demand about encryption.

A `hostssl` record on a server with SSL off cannot match anything, so the server rejects the line as a rule and says so in the view and in the log.

The database field takes names, lists, `all`, `sameuser`, `samerole`, `replication` and a file, and the `replication` keyword matches only a physical replication connection, which `all` does not cover.

A logical replication connection asks for a named database, so it is an ordinary connection as far as this file is concerned.

The user field takes names, lists, `all`, a group with a plus in front of it and a file with an at sign in front of it, and the plus form is resolved against role membership in the database.

The view shows the expanded contents of a user file rather than the file name, so a record's user list can be checked without reading the file.

A CIDR address is parsed into an address and a netmask, which is the one field worth checking by eye because a prefix length one digit out is invisible in the file.

The keywords `all`, `samehost` and `samenet` are stored as written, and the last two depend on the machine's own interfaces at the moment a connection arrives.

Two refusals exist. A matched `reject` record says the file rejects the connection, and nothing matching at all says there is no entry for it.

The no entry message names the host, the user, the database and the encryption state, which are exactly the fields of the record you are missing.

A socket connection prints itself as `[local]`, so a client reaching the server over TCP on localhost is matched by a `host` record and never by the `local` one.

A physical replication refusal has a wording of its own that names neither a database nor a record type.

With `log_connections` set to include `authentication`, the server names the file and the line number of the record it used, which beats reading the file by hand.

Comment and blank lines consume line numbers while rule numbers skip them, so a log line naming line three means the third line of the file.

The three include directives behave as they do in the configuration file, except that the position of the directive decides where the included records sit in the sequence.

Rule numbers run continuously across included files while line numbers count within each file, and the `file_name` column is the only thing that says which file a record came from.

Any parse error rejects the whole file, the old rules stay in force, and the only sign is a line in the log saying the file was not reloaded.

The view parses the file when it is queried, so it shows the error even while the server is still running on the previous rules.

The server does not care about the mode of this file, so protecting it is entirely the operating system's job.

Passing this file grants nothing. Whether the role may use that database is a separate privilege question answered after authentication succeeds.

MySQL keeps the same information in `mysql.user`, where an account is a user name and a host pattern together and the method is the `plugin` column.

MySQL picks the most specific matching host rather than the first one, which is the opposite habit from first match wins, so a broad account never hides a narrow one.

SQLite has no authentication of any kind, and the mode and owner of the file are the whole of its access control.

```quiz
id: hb-q1
question: Two records in pg_hba.conf could both match a connection. Which one decides?
options:
  - text: The first one in the file, counting from the top
    correct: true
  - text: The more specific of the two
    why: That is how MySQL chooses between accounts. This file has no notion of specificity.
  - text: The one with the stronger authentication method
    why: The method is not considered while matching. It is used only after a record has been chosen.
  - text: The last one in the file, so later records override earlier ones
    why: Later records never override. A record below a matching one is unreachable.
explain: The server walks the records in order and stops at the first whose type, database, user and address all match, and the method on that line is the only method tried.
```

```quiz
id: hb-q2
question: A connection matched a record whose method failed. What does the server do next?
options:
  - text: It refuses the connection without looking at any further records
    correct: true
  - text: It tries the next matching record in the file
    why: There is no fallback. A failed method on the matched record is the end of the attempt.
  - text: It falls back to the method of the last record in the file
    why: No record is special, and nothing is tried after the matched one.
  - text: It retries the same record once in case the failure was transient
    why: No retry happens. The client is free to try again but the server does nothing on its own.
explain: Matching chooses exactly one record. If its method fails the connection fails, which is why a broad record above a narrow one is a problem rather than a harmless duplicate.
```

```quiz
id: hb-q3
question: What does a hostssl record match on a server where SSL is off?
options:
  - text: Nothing, and the server refuses to treat the line as a rule at all
    correct: true
  - text: Every TCP connection, since there is no encryption to require
    why: The requirement does not lapse. A record demanding encryption cannot match an unencrypted connection.
  - text: Only connections from the server's own machine
    why: The address field decides that, and it is unrelated to the SSL requirement.
  - text: Every TCP connection, with a warning written per connection
    why: The complaint is written once when the file is read, and the record matches nothing.
explain: The record gets no rule number, the view holds an error saying it cannot match because SSL is disabled, and the log carries the same complaint with a hint and the line it came from.
```

```quiz
id: hb-q4
question: Which connection is matched by a record whose database field is the keyword replication?
options:
  - text: A physical replication connection, and nothing else
    correct: true
  - text: Any connection to a database that is being replicated
    why: The file knows nothing about which databases are replicated. The keyword is about the kind of connection.
  - text: Both physical and logical replication connections
    why: A logical connection asks for a named database and is matched by an ordinary record.
  - text: Any connection made by a role with the replication attribute
    why: The role attribute is a privilege. This field matches on what the connection asked for.
explain: A physical replication connection asks for replication in the connection request and only a record whose database field is replication matches it, which is why the keyword all does not cover it and the default file has separate lines.
```

```quiz
id: hb-q5
question: A record's user field is written as a group with a plus in front of it. Where is the membership looked up?
options:
  - text: In the database, so adding a role to the group changes who may connect with no file change
    correct: true
  - text: In a file beside pg_hba.conf named after the group
    why: That is the at sign form, which reads a file of names. The plus form reads role membership.
  - text: In the operating system's group database
    why: Nothing in this field consults the host's groups. The names are database roles.
  - text: In the user name map file
    why: Maps translate an external name into a role name and are a different mechanism entirely.
explain: The plus form is the only place in this file where something is looked up in the database rather than matched as text, and membership through another group counts.
```

```quiz
id: hb-q6
question: A client is refused with a message saying there is no pg_hba.conf entry for the host. What does that tell you?
options:
  - text: No record matched the request at all, so the file fell off the end
    correct: true
  - text: A record matched and rejected the connection deliberately
    why: That produces the other wording, which says the file rejects the connection.
  - text: The file could not be parsed, so no records were in force
    why: A parse failure keeps the previous rules in force rather than emptying them.
  - text: The record matched but the role has no privilege on the database
    why: That failure happens after authentication and does not mention this file.
explain: The message names the host, the user, the database and the encryption state, which are the fields of a record, so it reads as a description of the record that is missing.
```

```quiz
id: hb-q7
question: You edit pg_hba.conf, reload, and the new rules do not seem to apply. What should you suspect first?
options:
  - text: A parse error anywhere in the file, which makes the server keep the old rules
    correct: true
  - text: That a reload does not reread this file and a restart is needed
    why: A reload rereads it. The default file is reread on every reload like the configuration file.
  - text: That the edited file needs to be in the configuration directory rather than the data directory
    why: The server reads the path its own setting names, and editing that file is the right thing.
  - text: That the running sessions hold the old rules until they disconnect
    why: Rules are consulted when a connection is made, so the next new connection sees the new file.
explain: Any error in the file rejects the whole file and the previous rules stay in force, with the only sign being a log line saying the file was not reloaded, which is why the view and the log are the two things to read after a reload.
```

```quiz
id: hb-q8
question: An include directory contributes three records. How are they numbered in pg_hba_file_rules?
options:
  - text: Rule numbers run continuously across the files while line numbers count within each file
    correct: true
  - text: Each file restarts the rule numbering from one
    why: Rule number counts the records in force across the whole sequence, not within a file.
  - text: Line numbers run continuously across the files
    why: The line number is the line of the file it came from, which is why the file name column exists.
  - text: Included records are numbered after every record of the main file
    why: The records sit where the directive sits, so the sequence interleaves.
explain: The included records take their place in the sequence at the position of the directive, which is why order matters for an include in this file in a way it does not in the configuration file.
```

```quiz
id: hb-q9
question: Two MySQL accounts have the same user name and different host patterns. Which is used for a local connection?
options:
  - text: The most specific host, so a literal localhost beats the percent pattern
    correct: true
  - text: The first row found in mysql.user
    why: Rows have no order. MySQL sorts the candidates rather than taking one as it comes.
  - text: The broadest pattern, since it covers more cases
    why: It is the other way round, which is what makes a forgotten specific account surprising.
  - text: Whichever row's password the client sent
    why: The account is chosen before the password is checked, and the wrong password is then refused.
explain: MySQL sorts matching accounts by how specific the host is and takes the most specific, which is the opposite habit from first match wins, so a broad account never hides a narrow one.
```

```task
id: hb-fields
title: "Reading the fields"
goal: |
  Build a cluster of your own on port 5602 and write four files, each holding one or two lines.

  1. `ship.txt` -- the number of lines in the file as initdb wrote it and the number of records the view reports, separated by a space.
  2. `addr.txt` -- the address and the netmask the view shows for a record written with the block 10.0.0.0/8, separated by a space.
  3. `kinds.txt` -- the error the view holds for a hostssl record on this server.
  4. `users.txt` -- the user field of two records as the view prints it, the first written as a file of the names a1 and a2 and the second as the group g1, one per line.
folder: /home/learner/lab/hb-lab/fields
setup: |
  mkdir -p /home/learner/lab/hb-lab/fields
  rm -f /home/learner/lab/hb-lab/fields/ship.txt /home/learner/lab/hb-lab/fields/addr.txt /home/learner/lab/hb-lab/fields/kinds.txt /home/learner/lab/hb-lab/fields/users.txt
hints:
  - 'Count the lines of pg_hba.conf before replacing it, because every later step overwrites the file.'
  - 'The view is restricted, so read it as learner and keep a record in the file that lets learner in.'
  - 'A file of user names is named after an at sign in the user field and is resolved beside pg_hba.conf.'
  - 'The user_name column is an array, so cast it to text to print it with its braces.'
checks:
  - name: the file as it shipped
    run: cd /home/learner/lab/hb-lab/fields && test -s ship.txt && cat ship.txt
    expect: |
      126 6
  - name: the block expanded
    run: cd /home/learner/lab/hb-lab/fields && test -s addr.txt && cat addr.txt
    expect: |
      10.0.0.0 255.0.0.0
  - name: a record that cannot match
    run: cd /home/learner/lab/hb-lab/fields && test -s kinds.txt && cat kinds.txt
    expect: |
      hostssl record cannot match because SSL is disabled
  - name: a file of names and a group
    run: cd /home/learner/lab/hb-lab/fields && test -s users.txt && cat users.txt
    expect: |
      {a1,a2}
      {+g1}
timeout: 300
solution: |
  cd /home/learner/lab/hb-lab/fields
  rm -f ship.txt addr.txt kinds.txt users.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/hb-lab/fields
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\n" >> pg/postgresql.conf
  L=$(wc -l < pg/pg_hba.conf)
  pg_ctl -D pg -l pg.log -o "-p 5602 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5602 PGDATABASE=postgres
  printf '%s %s\n' "$L" "$(psql -w -tAq -c 'select count(*) from pg_hba_file_rules')" > ship.txt
  psql -w -q -c "create role a1 login" -c "create role a2 login" -c "create role g1 nologin" -c "grant g1 to a2"
  printf 'local all learner trust\nhost all all 10.0.0.0/8 trust\nhostssl all all 127.0.0.1/32 trust\n' > pg/pg_hba.conf
  pg_ctl -D pg reload > /dev/null; sleep 0.4
  psql -w -tAq -c "select address || ' ' || netmask from pg_hba_file_rules where address = '10.0.0.0'" > addr.txt
  psql -w -tAq -c "select error from pg_hba_file_rules where error is not null" > kinds.txt
  printf 'a1\na2\n' > pg/users.txt
  printf 'local all @users.txt trust\nlocal all +g1 trust\nlocal all learner trust\n' > pg/pg_hba.conf
  pg_ctl -D pg reload > /dev/null; sleep 0.4
  psql -w -tAq -c "select user_name::text from pg_hba_file_rules order by rule_number limit 2" > users.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: hb-refuse
title: "The ways it says no"
goal: |
  Build a cluster of your own on port 5603 with two roles b1 and b2, and write four files, each holding one line.

  1. `reject.txt` -- the FATAL line b2 gets when the file lets b1 in and rejects everybody else.
  2. `noentry.txt` -- the FATAL line b2 gets when the file names only b1 and learner.
  3. `repl.txt` -- the FATAL line a physical replication connection gets against that same file.
  4. `named.txt` -- the part of the log line from user onwards that names the record b1 authenticated against, with the directory removed from the path so only the file name and the line number are left, where the file begins with a comment line.
folder: /home/learner/lab/hb-lab/refuse
setup: |
  mkdir -p /home/learner/lab/hb-lab/refuse
  rm -f /home/learner/lab/hb-lab/refuse/reject.txt /home/learner/lab/hb-lab/refuse/noentry.txt /home/learner/lab/hb-lab/refuse/repl.txt /home/learner/lab/hb-lab/refuse/named.txt
hints:
  - 'Pass -w to psql everywhere so a method that wants a password fails rather than waiting for one.'
  - 'The FATAL text can be cut out of the client error with grep -o and a pattern starting at FATAL.'
  - 'A physical replication connection is asked for with the conninfo replication=true.'
  - 'Set log_connections to authentication and log_line_prefix to the empty string so the log line is exactly the sentence the server wrote.'
checks:
  - name: a record that refused on purpose
    run: cd /home/learner/lab/hb-lab/refuse && test -s reject.txt && cat reject.txt
    expect: |
      FATAL:  pg_hba.conf rejects connection for host "[local]", user "b2", database "postgres", no encryption
  - name: and a file with nothing for it
    run: cd /home/learner/lab/hb-lab/refuse && test -s noentry.txt && cat noentry.txt
    expect: |
      FATAL:  no pg_hba.conf entry for host "[local]", user "b2", database "postgres", no encryption
  - name: the third wording
    run: cd /home/learner/lab/hb-lab/refuse && test -s repl.txt && cat repl.txt
    expect: |
      FATAL:  no pg_hba.conf entry for replication connection from host "[local]", user "learner", no encryption
  - name: the record the server used
    run: cd /home/learner/lab/hb-lab/refuse && test -s named.txt && cat named.txt
    expect: |
      user="b1" method=trust (pg_hba.conf:2)
timeout: 300
solution: |
  cd /home/learner/lab/hb-lab/refuse
  rm -f reject.txt noentry.txt repl.txt named.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/hb-lab/refuse
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\nlog_connections = 'authentication'\n" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5603 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5603 PGDATABASE=postgres
  psql -w -q -c "create role b1 login" -c "create role b2 login"
  printf 'local all b1 trust\nlocal all all reject\n' > pg/pg_hba.conf
  pg_ctl -D pg reload > /dev/null; sleep 0.4
  psql -w -U b2 -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*' > reject.txt
  printf 'local all b1      trust\nlocal all learner trust\n' > pg/pg_hba.conf
  pg_ctl -D pg reload > /dev/null; sleep 0.4
  psql -w -U b2 -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*' > noentry.txt
  psql -w "replication=true" -tAq -c "IDENTIFY_SYSTEM" 2>&1 | grep -o 'FATAL.*' > repl.txt
  printf '# one comment line\nlocal all b1      trust\nlocal all learner trust\n' > pg/pg_hba.conf
  pg_ctl -D pg reload > /dev/null; sleep 0.4
  psql -w -U b1 -tAq -c "select 1" > /dev/null
  grep 'connection authenticated' pg.log | tail -1 | grep -o 'user=.*' | sed 's|(/.*/|(|' > named.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: hb-includes
title: "Included files, and the other two engines"
goal: |
  Build a cluster of your own on port 5604 with a role c1, and write four files.

  1. `inc.txt` -- three lines, one per record, each holding the rule number, then a space, then the file name with the directory removed, then a colon, then the line number, for a file whose second line includes a directory holding one record that rejects c1.
  2. `missing.txt` -- three lines, being the error the view holds after the file is given an include of a file that does not exist with the directory removed from the path, then the part of the log line that says the file was not reloaded, then the first five words of the FATAL line c1 still gets, which proves the old rules are still in force.
  3. `mysql.txt` -- two lines, being what MySQL reports as the current user for a local connection when accounts hb3 at percent and hb3 at localhost both exist with different passwords, then the error the other account's password gives. Drop both accounts afterwards.
  4. `sqlite.txt` -- three lines, being the mode of a new SQLite file, the mode after it is tightened to owner only, and the number of pragmas with the word auth in the name.
folder: /home/learner/lab/hb-lab/inc
setup: |
  mkdir -p /home/learner/lab/hb-lab/inc
  rm -f /home/learner/lab/hb-lab/inc/inc.txt /home/learner/lab/hb-lab/inc/missing.txt /home/learner/lab/hb-lab/inc/mysql.txt /home/learner/lab/hb-lab/inc/sqlite.txt
hints:
  - 'The regexp_replace function with the pattern for everything up to the last slash turns a path into a file name.'
  - 'The log line for a file that was not reloaded can be cut out with grep -o.'
  - 'MySQL creates an account with a host pattern as part of its name, so two accounts can differ only in the host.'
  - 'Filter the MySQL client warning about the password on the command line out of the output with grep -v.'
checks:
  - name: one sequence across two files
    run: cd /home/learner/lab/hb-lab/inc && test -s inc.txt && cat inc.txt
    expect: |
      1 pg_hba.conf:1
      2 10-extra.conf:1
      3 pg_hba.conf:3
  - name: rejected, and the old rules still deciding
    run: cd /home/learner/lab/hb-lab/inc && test -s missing.txt && cat missing.txt
    expect: |
      could not open file "nope.conf": No such file or directory
      pg_hba.conf was not reloaded
      FATAL:  pg_hba.conf rejects
  - name: the most specific host wins
    run: cd /home/learner/lab/hb-lab/inc && test -s mysql.txt && cat mysql.txt
    expect: |
      hb3@localhost
      ERROR 1045 (28000): Access denied for user 'hb3'@'localhost' (using password: YES)
  - name: a file and nothing else
    run: cd /home/learner/lab/hb-lab/inc && test -s sqlite.txt && cat sqlite.txt
    expect: |
      644
      600
      0
timeout: 300
solution: |
  cd /home/learner/lab/hb-lab/inc
  rm -f inc.txt missing.txt mysql.txt sqlite.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log s.db
  T=/home/learner/lab/hb-lab/inc
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\n" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5604 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5604 PGDATABASE=postgres
  psql -w -q -c "create role c1 login"
  mkdir -p pg/hba.d
  printf 'local all c1 reject\n' > pg/hba.d/10-extra.conf
  printf 'local all learner trust\ninclude_dir hba.d\nlocal all all trust\n' > pg/pg_hba.conf
  pg_ctl -D pg reload > /dev/null; sleep 0.4
  psql -w -tAq -c "select rule_number || ' ' || regexp_replace(file_name, '^.*/', '') || ':' || line_number from pg_hba_file_rules order by rule_number" > inc.txt
  printf 'local all all trust\ninclude nope.conf\n' > pg/pg_hba.conf
  pg_ctl -D pg reload > /dev/null; sleep 0.6
  psql -w -tAq -c "select regexp_replace(error, '/[^ ]*/', '') from pg_hba_file_rules where error is not null" > missing.txt
  grep -o 'pg_hba.conf was not reloaded' pg.log | tail -1 >> missing.txt
  psql -w -U c1 -tAq -c "select 1" 2>&1 | grep -o 'FATAL:  pg_hba.conf rejects' >> missing.txt
  pg_ctl -D pg -m fast stop > /dev/null
  mysql -e "drop user if exists 'hb3'@'%'; drop user if exists 'hb3'@'localhost'" > /dev/null 2>&1
  mysql -e "create user 'hb3'@'%' identified by 'labpass'; create user 'hb3'@'localhost' identified by 'labpass2'" > /dev/null 2>&1
  mysql -h 127.0.0.1 -u hb3 -plabpass2 -NB -e "select current_user()" 2>&1 | grep -v Warning > mysql.txt
  mysql -h 127.0.0.1 -u hb3 -plabpass -NB -e "select 1" 2>&1 | grep -v Warning | head -1 >> mysql.txt
  mysql -e "drop user 'hb3'@'%'; drop user 'hb3'@'localhost'" > /dev/null 2>&1
  sqlite3 s.db "create table t (x int);"
  stat -c '%a' s.db > sqlite.txt
  chmod 600 s.db
  stat -c '%a' s.db >> sqlite.txt
  sqlite3 s.db "select count(*) from pragma_pragma_list where name like '%auth%';" >> sqlite.txt
  rm -f s.db
```
