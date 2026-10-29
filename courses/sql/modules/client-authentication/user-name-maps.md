---
id: user-name-maps
title: "User name maps"
summary: "The second file, where an external name becomes a role name, and the one line of it that most deployments need."
minutes: 45
objectives:
  - "Write a pg_ident entry and attach it to a record, and read the view that parses the file."
  - "Say what a map replaces, which is the comparison the method would otherwise have made."
  - "Use the keyword, the group reference and the regular expression forms of the third field."
  - "Read the log line that says a name did not match, and the three errors the file itself can hold."
  - "Map a certificate name onto a role, and compare the arrangement with the two other engines."
---

The previous lesson left three methods that compare a name. `peer` compares an operating system user name with the role name the client asked for, `cert` compares a certificate subject with it, and `ident` compares whatever a daemon on the client's machine said. In each case the comparison is equality, and equality is not usually what you want, because the name outside the database and the name inside it are rarely the same string.

A certificate subject is `app@example.com` and the role is `app`. The operating system account is a service account named after the application and the role is named after the schema it owns. A Kerberos principal has a realm on the end of it. In every one of those cases the two names correspond perfectly and are not equal, and comparing them for equality fails.

The second configuration file exists for exactly that. It holds entries that say which external names may be used for which role names, and a record opts into it by naming one. This lesson is that file.

The cluster is its own, on port 5631, and it listens on the loopback address as well as its socket, because the last part of the lesson needs a certificate.

```console runnable
$ initdb -D pg -U learner --locale=C --encoding=UTF8 2>&1 | tail -2
    pg_ctl -D pg -l logfile start
```

The file `initdb` writes is the same shape as the one in the first lesson of this module. Seventy two lines, seventy of them comments, and no entries at all, which is the right default because an entry is a permission and there is nothing yet to permit.

```console runnable
$ printf 'lines %s comments %s records %s\n' "$(wc -l < pg/pg_ident.conf)" "$(grep -c '^#' pg/pg_ident.conf)" "$(grep -vc '^#\|^$' pg/pg_ident.conf)"
lines 72 comments 70 records 0
```

The last line of the comments is the field header, and the three fields are all there is to the format. The name of the map, the name outside the database, and the name inside it.

```console runnable
$ tail -3 pg/pg_ident.conf
# ----------------------------------

# MAPNAME       SYSTEM-USERNAME         DATABASE-USERNAME
```

```console runnable
$ printf 'autovacuum = off\nlog_line_prefix = %s\n' "''" >> pg/postgresql.conf
```

```console runnable
$ pg_ctl -D pg -l pg.log -o "-p 5631 -k /home/learner/lab/um -h 127.0.0.1" start | tail -1
server started
```

```console runnable
$ export PGHOST=/home/learner/lab/um PGPORT=5631 PGDATABASE=postgres
```

The view that parses this file has seven columns, and they are the three fields plus where the entry came from plus an error, which is the same arrangement the view for the other file has.

```console runnable
$ psql -w -tAq -c "select string_agg(attname, ' ' order by attnum) from pg_attribute where attrelid = 'pg_ident_file_mappings'::regclass and attnum > 0"
map_number file_name line_number map_name sys_name pg_username error
```

```console runnable
$ psql -w -tAq -c "select count(*) from pg_ident_file_mappings"
0
```

Four roles to map onto, of which one is a group.

```console runnable
$ psql -q -c "create role app login" -c "create role lear login" -c "create role other login" -c "create role team"
```

```console runnable
$ psql -q -c "grant team to app" -c "grant team to other"
```

## A map with one entry

A map is attached to a record by an option in its last field, and the name in that option is the first field of the entries that belong to it. The file here has a record that lets the learner role in without one, so the view can be read, and a second record using `peer` with a map.

```console runnable
$ printf 'local all learner trust\nlocal all all     peer map=m1\n' > pg/pg_hba.conf
```

```console runnable
$ printf '%s\n' 'm1 learner app' > pg/pg_ident.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.6; psql -w -c "select * from pg_ident_file_mappings"
 map_number |               file_name               | line_number | map_name | sys_name | pg_username | error 
------------+---------------------------------------+-------------+----------+----------+-------------+-------
          1 | /home/learner/lab/um/pg/pg_ident.conf |           1 | m1       | learner  | app         | 
(1 row)
```

The entry says that the operating system user `learner` may connect as the role `app`. So it may.

```console runnable
$ psql -w -U app -tAq -c "select current_user"
app
```

A role the map does not name is refused, with the wording of the method rather than of the map.

```console runnable
$ psql -w -U other -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*'
FATAL:  Peer authentication failed for user "other"
```

The map does appear in the log, in a line of its own that names the map, the role that was asked for, and the name the client actually authenticated as. It is the single most useful line in this lesson, because it is the only place all three of those appear together.

```console runnable
$ grep 'usermap' pg.log | tail -1
LOG:  no match in usermap "m1" for user "other" authenticated as "learner"
```

That line is a LOG rather than a DETAIL, so it is written whether or not the connection goes on to fail, and it comes before the failure rather than under it. On a cluster where a map is not doing what somebody expected, this is the line to search for.

The view is restricted the way the other one is, to a superuser or a role granted `pg_read_all_settings`, since between them the two files describe who may connect from where.

```console runnable
$ psql -w -U app -tAq -c "select count(*) from pg_ident_file_mappings" 2>&1 | head -1
ERROR:  permission denied for view pg_ident_file_mappings
```

## What a map replaces

Here is the thing to learn before anything else in this file, because it is the one that locks people out. A map does not add permitted names to the comparison the method would have made. It replaces that comparison entirely.

With the map in force and no entry for it, the operating system user cannot connect as the role of its own name, which worked perfectly in the previous lesson and works perfectly without the map. The record that let `learner` in without a map has been taken out of the file so that nothing else is in the way.

```console runnable
$ printf 'local all all peer map=m1\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.6; psql -w -U learner -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*'
FATAL:  Peer authentication failed for user "learner"
```

```console runnable
$ grep 'usermap' pg.log | tail -1
LOG:  no match in usermap "m1" for user "learner" authenticated as "learner"
```

The log line says it exactly. The user asked for was `learner`, the name authenticated as was `learner`, and there was no match, because the map's only entry says `app` and the map is the whole of the decision.

The fix is an entry for it, which is why a real map file very often has a line mapping a name to itself as well as the lines that do the mapping.

```console runnable
$ printf '%s\n' 'm1 learner app' 'm1 learner learner' > pg/pg_ident.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.6; psql -w -U learner -tAq -c "select current_user"
learner
```

```console runnable
$ psql -w -U app -tAq -c "select current_user"
app
```

A map file with one entry is a map file that has silently taken away every identity it does not mention. On a cluster where the socket is the only way in and the administrator's own account is the one that stops working, that is a serious mistake, and it is why the record letting the learner role in without a map goes back into the file now and stays there for the rest of the lesson.

```console runnable
$ printf 'local all learner trust\nlocal all all     peer map=m1\n' > pg/pg_hba.conf
```

## Every entry is an alternative

The other file in this module is a sequence, where the first matching record decides and anything below it is unreachable. This file is not. Every entry whose map name matches is tried, in any order, and one match is enough.

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.4; printf '%s\n' 'm1 learner app' 'm1 learner other' > pg/pg_ident.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.6; psql -w -c "select map_number, line_number, map_name, sys_name, pg_username from pg_ident_file_mappings"
 map_number | line_number | map_name | sys_name | pg_username 
------------+-------------+----------+----------+-------------
          1 |           1 | m1       | learner  | app
          2 |           2 | m1       | learner  | other
(2 rows)
```

The numbering is a count of entries, exactly as the other file's rule numbers are a count of records, and two entries with the same map name are two entries rather than a conflict.

```console runnable
$ psql -w -U app -tAq -c "select current_user"
app
```

```console runnable
$ psql -w -U other -tAq -c "select current_user"
other
```

So a map is a set of permitted pairs, and the reason the distinction matters is that an entry further down a file can never be shadowed by one above it. Nothing in this file needs to be read in order, and nothing in it can be made unreachable by accident.

## The third field

The third field is usually a role name, and there are three other things it can be.

A group reference, written with a leading plus, permits any role that is a member of that group, which is the same `+` the other file's user field takes and means the same thing, with membership being the relation the module on [[roles-and-security]] built. Two of the four roles are members.

```console runnable
$ printf '%s\n' 'm1 learner +team' > pg/pg_ident.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.6; psql -w -U app -tAq -c "select current_user"
app
```

```console runnable
$ psql -w -U other -tAq -c "select current_user"
other
```

```console runnable
$ psql -w -U lear -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*'
FATAL:  Peer authentication failed for user "lear"
```

The keyword `all` permits every role, which turns the map into a statement that this external name may be anybody.

```console runnable
$ printf '%s\n' 'm1 learner all' > pg/pg_ident.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.6; psql -w -U lear -tAq -c "select current_user"
lear
```

That is a thing to write deliberately and almost never by accident, and it has a trap in it worth the three commands it costs. The keyword is a keyword only when it is bare. Quoted, it is an ordinary role name, and there is no role called `all`.

```console runnable
$ printf '%s\n' 'm1 learner "all"' > pg/pg_ident.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.6; psql -w -c "select sys_name, pg_username, error from pg_ident_file_mappings"
 sys_name | pg_username | error 
----------+-------------+-------
 learner  | all         | 
(1 row)
```

```console runnable
$ psql -w -U lear -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*'
FATAL:  Peer authentication failed for user "lear"
```

The view prints the same four characters either way, with no quotes and no error, so the difference between a map that permits every role and a map that permits nothing at all is invisible in the view and visible only in whether connections work.

The keyword belongs to the third field and not to the second. A bare `all` in the second field is an ordinary external name, matched as text, and nothing authenticates under that name.

```console runnable
$ printf '%s\n' 'm1 all app' > pg/pg_ident.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.6; psql -w -U app -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*'
FATAL:  Peer authentication failed for user "app"
```

And the second field is matched exactly, which includes its case.

```console runnable
$ printf '%s\n' 'm1 LEARNER app' > pg/pg_ident.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.6; psql -w -U app -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*'
FATAL:  Peer authentication failed for user "app"
```

## A regular expression

If the second field begins with a slash, the rest of it is a regular expression matched against the external name, and the third field may then refer back to what the expression captured. The reference is a backslash and a one, and it stands for the first parenthesised group.

```console runnable
$ printf '%s\n' 'm1 /^(.+)ner$ \1' > pg/pg_ident.conf
```

```console runnable
$ cat pg/pg_ident.conf
m1 /^(.+)ner$ \1
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.6; psql -w -c "select sys_name, pg_username, error from pg_ident_file_mappings"
  sys_name  | pg_username | error 
------------+-------------+-------
 /^(.+)ner$ | \1          | 
(1 row)
```

The expression here matches any external name ending in those three letters and captures everything before them, so the operating system user `learner` is permitted to connect as the role `lear`.

```console runnable
$ psql -w -U lear -tAq -c "select current_user"
lear
```

```console runnable
$ psql -w -U app -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*'
FATAL:  Peer authentication failed for user "app"
```

A capture is not required to be used. The third field can be any of the forms above, in which case the expression is only a filter on which external names the entry applies to.

```console runnable
$ printf '%s\n' 'm1 /^(.+)ner$ +team' > pg/pg_ident.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.6; psql -w -U app -tAq -c "select current_user"
app
```

What the file will not do is notice that a reference has nothing to refer to. An entry whose second field is not an expression and whose third field is a reference parses perfectly.

```console runnable
$ printf '%s\n' 'm1 learner \1' > pg/pg_ident.conf
```

```console runnable
$ psql -w -c "select sys_name, pg_username, error from pg_ident_file_mappings"
 sys_name | pg_username | error 
----------+-------------+-------
 learner  | \1          | 
(1 row)
```

At connection time it is an ordinary role name, consisting of a backslash and a one, which no role is called.

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.6; psql -w -U app -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*'
FATAL:  Peer authentication failed for user "app"
```

```console runnable
$ grep 'usermap' pg.log | tail -1
LOG:  no match in usermap "m1" for user "app" authenticated as "learner"
```

So the view's empty error column means the line was understood, not that the line will work, which is the same thing the previous lesson's unreachable record showed about the other file.

## Three lines the server will not take

The expression is compiled when the file is read, so a mistake in it is reported before any connection depends on it, with the complaint coming from the regular expression engine rather than from the configuration parser.

```console runnable
$ printf '%s\n' 'm1 /^(.+ner$ \1' > pg/pg_ident.conf
```

```console runnable
$ psql -w -c "select line_number, error from pg_ident_file_mappings"
 line_number |                               error                                
-------------+--------------------------------------------------------------------
           1 | invalid regular expression "^(.+ner$": parentheses () not balanced
(1 row)
```

A line with a field missing has an error of its own, and it is the clearest message in either file.

```console runnable
$ printf '%s\n' 'm1 learner' > pg/pg_ident.conf
```

```console runnable
$ psql -w -tAq -c "select line_number || ' ' || error from pg_ident_file_mappings"
1 missing entry at end of line
```

And the option that attaches a map belongs only to the methods that compare a name. The previous lesson met this error from the other direction, and it is worth reading once more now that all six of the methods it lists mean something, because between them they are every method where the name the client proves is not already a role name.

```console runnable
$ printf 'local all learner trust\nlocal all all     trust map=m1\n' > pg/pg_hba.conf
```

```console runnable
$ psql -w -tAq -c "select error from pg_hba_file_rules where error is not null" | fold -s -w 92
authentication option "map" is only valid for authentication methods ident, peer, gssapi, 
sspi, cert, and oauth
```

## Where the entries come from

The file takes the same three include directives as the other two configuration files, and they behave here the way they behave in the other file in this module rather than the way the module on [[configuration]] showed for `postgresql.conf`. A relative path is resolved against the directory holding the file that contains the directive, which is the data directory here and is not the current directory.

```console runnable
$ mkdir -p pg/idt
```

```console runnable
$ printf '%s\n' 'm1 learner other' > pg/idt/a.conf
```

```console runnable
$ printf '%s\n' 'm1 learner app' 'include idt/a.conf' 'm1 learner learner' > pg/pg_ident.conf
```

```console runnable
$ printf 'local all learner trust\nlocal all all     peer map=m1\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.6; psql -w -c "select map_number, file_name, line_number, pg_username from pg_ident_file_mappings"
 map_number |               file_name               | line_number | pg_username 
------------+---------------------------------------+-------------+-------------
          1 | /home/learner/lab/um/pg/pg_ident.conf |           1 | app
          2 | /home/learner/lab/um/pg/idt/a.conf    |           1 | other
          3 | /home/learner/lab/um/pg/pg_ident.conf |           3 | learner
(3 rows)
```

The entries run as one sequence across the files, with the map numbers continuous and each line number counted within its own file, so the file name column is the only thing that says where an entry came from. The entry in the included file works exactly as the ones around it do.

```console runnable
$ psql -w -U other -tAq -c "select current_user"
other
```

The directory form reads every file in the directory whose name ends in the right four characters, in name order, which is how a configuration manager generates one file per external account.

```console runnable
$ printf '%s\n' 'm1 learner lear' > pg/idt/b.conf
```

```console runnable
$ printf '%s\n' 'm1 learner learner' 'include_dir idt' > pg/pg_ident.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.6; psql -w -tAq -c "select map_number || ' ' || replace(file_name, '/home/learner/lab/um/pg/', '') || ' ' || pg_username from pg_ident_file_mappings"
1 pg_ident.conf learner
2 idt/a.conf other
3 idt/b.conf lear
```

A missing include target is the same trap it is in the other file, and worth seeing in this one too because the consequence is different in a way that matters. A parse failure anywhere means the whole file is rejected, and the mappings that were in force before the reload stay in force.

```console runnable
$ printf '%s\n' 'm1 learner app' > pg/pg_ident.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.6; psql -w -U app -tAq -c "select current_user"
app
```

```console runnable
$ printf '%s\n' 'm1 learner other' 'include nope.conf' > pg/pg_ident.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 1; psql -w -c "select map_number, line_number, pg_username, error from pg_ident_file_mappings"
 map_number | line_number | pg_username |                                       error                                        
------------+-------------+-------------+------------------------------------------------------------------------------------
          1 |           1 | other       | 
            |           2 |             | could not open file "/home/learner/lab/um/pg/nope.conf": No such file or directory
(2 rows)
```

```console runnable
$ grep -m1 'not reloaded' pg.log
LOG:  /home/learner/lab/um/pg/pg_ident.conf was not reloaded
```

The view holds the error, because it parses the file at the moment it is queried. The log says the file was not reloaded. And the connections say which mappings are actually deciding, which is the only one of the three that answers the question an administrator is really asking.

```console runnable
$ psql -w -U other -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*'
FATAL:  Peer authentication failed for user "other"
```

```console runnable
$ psql -w -U app -tAq -c "select current_user"
app
```

So a map that has been edited and reloaded with no error on the command line may be doing nothing at all, and the role that stopped working is not the role whose line was changed. The forgiving spelling treats the missing file as nothing to include, and the rest of the file applies.

```console runnable
$ printf '%s\n' 'm1 learner other' 'include_if_exists nope.conf' > pg/pg_ident.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.6; psql -w -tAq -c "select count(*) || ' mappings and ' || count(error) || ' errors' from pg_ident_file_mappings"
1 mappings and 0 errors
```

## The map a certificate needs

Now the case the file is really for. A client certificate's subject is a name issued by an authority, and an authority issues names in its own namespace, which is almost never a list of database role names. The lesson before this one used a certificate whose subject was exactly a role name, which is realistic only in a lab.

This certificate's subject is an address at a domain, which is what a real one looks like.

```console runnable
$ openssl req -new -x509 -days 365 -noenc -keyout ca.key -out ca.crt -subj "/CN=lab-ca" 2> /dev/null
```

```console runnable
$ openssl req -new -noenc -keyout server.key -out server.csr -subj "/CN=localhost" 2> /dev/null && openssl x509 -req -in server.csr -CA ca.crt -CAkey ca.key -days 365 -out server.crt 2> /dev/null
```

```console runnable
$ openssl req -new -noenc -keyout cli.key -out cli.csr -subj "/CN=app@example.com" 2> /dev/null && openssl x509 -req -in cli.csr -CA ca.crt -CAkey ca.key -days 365 -out cli.crt 2> /dev/null
```

```console runnable
$ chmod 600 ca.key server.key cli.key
```

```console runnable
$ openssl x509 -in cli.crt -noout -subject
subject=CN=app@example.com
```

```console runnable
$ pg_ctl -D pg -m fast stop | tail -1
server stopped
```

```console runnable
$ printf "ssl = on\nssl_cert_file = '/home/learner/lab/um/server.crt'\nssl_key_file = '/home/learner/lab/um/server.key'\nssl_ca_file = '/home/learner/lab/um/ca.crt'\n" >> pg/postgresql.conf
```

```console runnable
$ printf 'local all learner trust\nhostssl all all 127.0.0.1/32 cert\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg -l pg.log -o "-p 5631 -k /home/learner/lab/um -h 127.0.0.1" start | tail -1
server started
```

```console runnable
$ export C="host=127.0.0.1 sslmode=verify-ca sslrootcert=ca.crt sslcert=cli.crt sslkey=cli.key"
```

Without a map, the `cert` method compares the whole subject with the role name, and they are not equal, so the connection is refused. This is the failure that sends people looking for a problem with the certificate, which is in perfect order.

```console runnable
$ psql -w "$C user=app" -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*'
FATAL:  certificate authentication failed for user "app"
```

The map is the answer, and this is the entry that most deployments using certificates have some version of. The expression anchors both ends, captures everything before the domain, and the third field is the capture.

```console runnable
$ printf 'local all learner trust\nhostssl all all 127.0.0.1/32 cert map=m2\n' > pg/pg_hba.conf
```

```console runnable
$ printf '%s\n' 'm2 /^(.*)@example\.com$ \1' > pg/pg_ident.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.6; psql -w -c "select map_name, sys_name, pg_username from pg_ident_file_mappings"
 map_name |       sys_name       | pg_username 
----------+----------------------+-------------
 m2       | /^(.*)@example\.com$ | \1
(1 row)
```

```console runnable
$ psql -w "$C user=app" -tAq -c "select current_user, client_dn from pg_stat_ssl where pid = pg_backend_pid()"
app|/CN=app@example.com
```

The server reports the full subject as the certificate's distinguished name while the role is the captured part of it, which is the map doing its work and is the clearest view of it anywhere in the lesson.

A certificate that maps to one role is still refused for another, because the map is a set of permitted pairs and that pair is not in it.

```console runnable
$ psql -w "$C user=other" -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*'
FATAL:  certificate authentication failed for user "other"
```

```console runnable
$ grep 'usermap' pg.log | tail -1
LOG:  no match in usermap "m2" for user "other" authenticated as "app@example.com"
```

The log line names the authenticated name as the certificate's subject rather than as an operating system user, which is the general shape of it. Whatever the method proved, that is the name the map matches against.

```console runnable
$ pg_ctl -D pg -m fast stop | tail -1
server stopped
```

## The same job in MySQL

MySQL has no file of this kind and does not need one, because the method lives in the account and the account can simply be told which external name it accepts. For the plugin that is MySQL's equivalent of `peer`, the external name is given in a clause of the `create user` statement, and it is stored in the column that holds a verifier for a password account.

```console runnable
$ mysql -e "create user 'ms'@'localhost' identified with auth_socket as 'learner'"
```

```console runnable
$ mysql -NB -e "select user, host, plugin, authentication_string = 'learner' as names_learner from mysql.user where user = 'ms'"
ms	localhost	auth_socket	1
```

So the account `ms` accepts a connection from the operating system user `learner`, which is the whole of what an entry in the Postgres file does, written in one statement and stored in one row.

```console runnable
$ id -un
learner
```

```console runnable
$ mysql -u ms -NB -e "select current_user(), user()"
ms@localhost	ms@localhost
```

The connection authenticated as the operating system user and is the account `ms`, which is the mapping. Both of the functions that report an account agree, which is worth noticing because it means nothing downstream has to know that a mapping happened.

Changing the name changes who may use the account, and a name that is not the connecting operating system user is refused with the error from the previous lesson.

```console runnable
$ mysql -e "alter user 'ms'@'localhost' identified with auth_socket as 'other'"
```

```console runnable
$ mysql -u ms -NB -e "select 1" 2>&1 | head -1
ERROR 1698 (28000): Access denied for user 'ms'@'localhost'
```

```console runnable
$ mysql -e "drop user 'ms'@'localhost'"
```

The difference from Postgres is the one this module keeps finding. There is one place to look and no second file, and the cost is that the mapping is a property of each account rather than a set of rules that applies across many, so a thousand accounts mapped the same way is a thousand statements rather than one regular expression.

## And in SQLite

There is no external name, because there is nothing that authenticates, so there is nothing to map onto anything. The two pragmas whose names contain the word are about neither users nor mapping.

```console runnable
$ sqlite3 :memory: "select name from pragma_pragma_list where name like '%user%' or name like '%map%';"
mmap_size
user_version
```

The second of those is a number the application may store in the file header for its own purposes, usually a schema version. There is no function of the kind either.

```console runnable
$ sqlite3 :memory: "select count(*) from pragma_function_list where name like '%user%' or name like '%ident%';"
0
```

Nothing in the library has anything to say about an identity, which is consistent with every other lesson in this module. The parallel to this lesson in an application built on SQLite is the layer that decides which of its own users is making a request, which is code the application has to contain, because the engine has nowhere to put it.

## What to remember

The three methods that compare a name compare it for equality, and the name outside the database is rarely equal to the name inside it, which is what this file is for.

An entry has three fields, being the name of the map, the external name, and the role name, and a record opts into a map by naming it in an option.

A map replaces the comparison the method would have made rather than adding to it, so a map with one entry takes away every identity it does not mention.

That includes the external name's own role name, which is why a real map file often has a line mapping a name to itself.

Every entry whose map name matches is tried and one match is enough, so this file is a set of pairs and not a sequence, and nothing in it can be shadowed.

The log line that names the map, the role asked for, and the name authenticated as is written as a LOG before the failure, and is the only place all three appear together.

The view that parses the file is restricted to a superuser or a role granted `pg_read_all_settings`, like the one for the other file.

A leading plus in the third field permits any member of that group, and the bare keyword `all` permits every role.

Quoted, `all` is an ordinary role name that nothing is called, and the view prints the same four characters either way.

The keyword belongs to the third field only. In the second field `all` is an external name matched as text, and the second field is matched exactly, case included.

A second field beginning with a slash is a regular expression, and the third field may then be a backslash and a one, standing for the first captured group.

A reference with no expression to refer to parses without an error and is treated as a role name, so an empty error column means the line was understood and not that it will work.

A bad expression is reported when the file is read, by the regular expression engine, and a line with a field missing says so in as many words.

The option that attaches a map is valid only on the six methods where the name the client proves is not already a role name.

The include directives resolve a relative path against the directory of the file holding the directive, and the entries run as one sequence across every included file.

A parse failure anywhere means the whole file is rejected and the mappings already in force stay in force, which is why the connections are the only reliable answer to which mappings are deciding.

A certificate subject is a name in the authority's namespace, so an entry capturing the part before the domain is the version of this file most deployments using certificates have.

The map matches against whatever the method proved, which is an operating system user for `peer` and the certificate subject for `cert`.

MySQL puts the external name in a clause of the account rather than in a file, which means one place to look and one statement per account.

SQLite has nothing that authenticates, so it has no external name and nothing to map.

```quiz
id: um-q1
question: What does attaching a map to a peer record do to the comparison the method would have made?
options:
  - text: It replaces it, so only the pairs in the map are permitted
    correct: true
  - text: It adds the mapped names to it, so the role of the same name still works
    why: That is the assumption that locks people out. The map is the whole of the decision once a record names one.
  - text: It is tried first, and the name comparison is the fallback
    why: There is no fallback. A map with no matching entry is a failure.
  - text: It has no effect unless the names differ
    why: The map is consulted for every connection matched by that record, including one whose names are equal.
explain: A map with one entry takes away every identity it does not mention, which is why a real map file often has a line mapping a name to itself as well.
```

```quiz
id: um-q2
question: Two entries in pg_ident.conf have the same map name and different role names. What happens?
options:
  - text: Both are permitted, because every entry whose map name matches is tried
    correct: true
  - text: The first one wins and the second is unreachable
    why: That is how the other file in this module works. This one is a set of pairs rather than a sequence.
  - text: The file is rejected for holding a duplicate map name
    why: Several entries per map name is the normal way to write one, not a conflict.
  - text: The last one wins, since the file is read from the top
    why: Nothing in this file is overridden by anything else in it. Order does not matter here at all.
explain: Nothing in this file needs to be read in order and nothing in it can be made unreachable by accident, which is the opposite of the habit pg_hba.conf teaches.
```

```quiz
id: um-q3
question: Where does the line naming the map, the role asked for and the name authenticated as appear?
options:
  - text: In the server log, as a LOG line written before the failure
    correct: true
  - text: In the client error, which names all three
    why: The client gets the method's own wording and learns nothing about the map.
  - text: As a DETAIL line under the failure, like the record that matched
    why: It is a LOG in its own right, written whether or not the connection goes on to fail.
  - text: In the error column of pg_ident_file_mappings
    why: That column reports problems with the file, not the outcome of a connection.
explain: It is the only place the three names appear together, which makes it the line to search for on a cluster where a map is not doing what somebody expected.
```

```quiz
id: um-q4
question: An entry's third field is the word all in double quotes. What does it permit?
options:
  - text: Only a role actually named all, so in practice nothing
    correct: true
  - text: Every role, since quoting a keyword changes nothing
    why: Quoting is exactly what stops it being a keyword, which is the trap worth remembering here.
  - text: Nothing, and the file is rejected with an error
    why: It parses perfectly. The view shows no error at all.
  - text: Every role whose name can be quoted
    why: There is no such category. The field is one role name once it is quoted.
explain: The view prints the same four characters with or without the quotes, so the difference between permitting everybody and permitting nobody is invisible there and visible only in whether connections work.
```

```quiz
id: um-q5
question: What does a second field of all match?
options:
  - text: An external name that is literally all, because the keyword belongs to the third field
    correct: true
  - text: Every external name, as it does in the pg_hba user field
    why: The keyword has no meaning in this field, which is an asymmetry between the two files worth knowing.
  - text: Nothing, and the entry is reported as an error
    why: It parses and is matched as ordinary text, which is why it quietly matches nobody.
  - text: Every operating system user that exists on the machine
    why: The server never enumerates users. It compares the one name the method proved.
explain: A connection authenticating as learner is not matched by an entry whose external name is all, and the second field is matched exactly including its case.
```

```quiz
id: um-q6
question: An entry reads m1 learner backslash one, with no regular expression anywhere in it. What does the view report?
options:
  - text: No error, and the connection then fails because no role has that name
    correct: true
  - text: An error saying the reference has nothing to refer to
    why: Nothing checks that. The field is simply taken as a role name.
  - text: No error, and the connection succeeds for the role learner
    why: A reference is expanded only when the second field is an expression. Here it is two literal characters.
  - text: An error from the regular expression engine
    why: There is no expression to compile, since the second field does not begin with a slash.
explain: An empty error column means the line was understood, not that the line will work, which is the same lesson the unreachable record in the previous lesson taught about the other file.
```

```quiz
id: um-q7
question: A client certificate's subject is app@example.com and the record's method is cert with no map. What happens?
options:
  - text: The connection is refused, because the subject is compared with the role name for equality
    correct: true
  - text: The part before the at sign is used as the role name
    why: Nothing is stripped or parsed. Without a map the comparison is on the whole subject.
  - text: The connection succeeds for any role signed by the same authority
    why: The authority decides whether the certificate is valid. The name comparison is a separate step and still happens.
  - text: The server consults pg_ident.conf anyway, since cert always maps
    why: A record uses a map only when it names one in the map option.
explain: This is the failure that sends people looking for a problem with a certificate that is in perfect order, and the entry capturing the part before the domain is the answer.
```

```quiz
id: um-q8
question: A reload of a pg_ident.conf whose include names a file that does not exist. What is in force afterwards?
options:
  - text: The mappings from before the reload, because the whole file was rejected
    correct: true
  - text: The entries that parsed, with the missing include skipped
    why: One failure rejects the file. Nothing in it is applied piecemeal.
  - text: No mappings at all, so every record with a map refuses everybody
    why: The server keeps what it had rather than discarding it, which is a mercy and a liability at once.
  - text: The new file, with an error written to the log
    why: The log says the file was not reloaded, which means exactly that it was not applied.
explain: The view shows the error because it parses the file when queried, the log says the file was not reloaded, and only the connections say which mappings are actually deciding.
```

```quiz
id: um-q9
question: How does MySQL say that an operating system user may use a given account?
options:
  - text: In a clause of the account's own statement, stored in the column that holds a password verifier
    correct: true
  - text: In a mapping file read at startup, like pg_ident.conf
    why: There is no such file. Everything about an account is in its row.
  - text: By giving the account the same name as the operating system user
    why: The account here is named ms and the operating system user is learner, which is the whole point of the clause.
  - text: With a grant of a role named after the operating system user
    why: Grants decide what an account may do once connected, not which external name may use it.
explain: One place to look and no second file, at the cost of the mapping being a property of each account, so a thousand accounts mapped alike is a thousand statements rather than one expression.
```

```task
id: um-peer
title: "One pair, and everything it takes away"
goal: |
  Build a cluster of your own on port 5632 whose only record uses `peer` with a map named mp, with a map file holding the single entry that lets the operating system user connect as a role named ap, and write four files.

  1. `view.txt` -- the map name, the external name and the role name the view reports, separated by single spaces.
  2. `who.txt` -- two lines, being what ap reports as the current user, and the FATAL line a connection asking for a role named ot gets.
  3. `log.txt` -- the log line that says there was no match for that attempt.
  4. `self.txt` -- the FATAL line the operating system user gets asking for its own role name, while mp holds only that one entry.
folder: /home/learner/lab/um-lab/peer
setup: |
  mkdir -p /home/learner/lab/um-lab/peer
  rm -f /home/learner/lab/um-lab/peer/view.txt /home/learner/lab/um-lab/peer/who.txt /home/learner/lab/um-lab/peer/log.txt /home/learner/lab/um-lab/peer/self.txt
hints:
  - 'Write the map file with printf and a %s format, so that nothing in the line is treated as an escape.'
  - 'Set log_line_prefix to an empty string so the log lines are exactly what the server wrote.'
  - 'The view parses the file when it is queried, but a connection needs the server to have reloaded.'
  - 'Read the view before the record that has no map is taken out of the file, or there will be no way in.'
checks:
  - name: the pair in the file
    run: cd /home/learner/lab/um-lab/peer && test -s view.txt && cat view.txt
    expect: |
      mp learner ap
  - name: the role in the map and the one not in it
    run: cd /home/learner/lab/um-lab/peer && test -s who.txt && cat who.txt
    expect: |
      ap
      FATAL:  Peer authentication failed for user "ot"
  - name: the line that names all three
    run: cd /home/learner/lab/um-lab/peer && test -s log.txt && cat log.txt
    expect: |
      LOG:  no match in usermap "mp" for user "ot" authenticated as "learner"
  - name: what the map took away
    run: cd /home/learner/lab/um-lab/peer && test -s self.txt && cat self.txt
    expect: |
      FATAL:  Peer authentication failed for user "learner"
timeout: 300
solution: |
  cd /home/learner/lab/um-lab/peer
  rm -f view.txt who.txt log.txt self.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/um-lab/peer
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\n" >> pg/postgresql.conf
  printf 'local all learner trust\nlocal all all peer map=mp\n' > pg/pg_hba.conf
  printf '%s\n' 'mp learner ap' > pg/pg_ident.conf
  pg_ctl -D pg -l pg.log -o "-p 5632 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5632 PGDATABASE=postgres
  psql -w -q -c "create role ap login" -c "create role ot login"
  psql -w -tAq -c "select map_name || ' ' || sys_name || ' ' || pg_username from pg_ident_file_mappings" > view.txt
  psql -w -U ap -tAq -c "select current_user" > who.txt
  psql -w -U ot -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*' >> who.txt
  grep 'usermap' pg.log | tail -1 > log.txt
  printf 'local all all peer map=mp\n' > pg/pg_hba.conf
  pg_ctl -D pg reload > /dev/null; sleep 0.6
  psql -w -U learner -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*' > self.txt
  pg_ctl -D pg -m immediate stop > /dev/null
```

```task
id: um-cert
title: "A certificate name that is not a role name"
goal: |
  Build a cluster of your own on port 5633 with TLS on, an authority of your own named task-ca, a server certificate, and a client certificate whose subject is the name rep at the domain example.net, with roles rep and oth and a single encrypted TCP record whose method is cert, and write four files.

  1. `subject.txt` -- the subject of the client certificate, as `openssl x509` prints it.
  2. `nomap.txt` -- the FATAL line a connection asking for rep gets while that record has no map.
  3. `who.txt` -- two lines, being what rep reports as the current user once a map named mx captures the part of the subject before the domain, and the distinguished name the server reports for the certificate it accepted.
  4. `log.txt` -- the log line for a connection asking for oth with the same certificate.
folder: /home/learner/lab/um-lab/cert
setup: |
  mkdir -p /home/learner/lab/um-lab/cert
  rm -f /home/learner/lab/um-lab/cert/subject.txt /home/learner/lab/um-lab/cert/nomap.txt /home/learner/lab/um-lab/cert/who.txt /home/learner/lab/um-lab/cert/log.txt
hints:
  - 'The expression needs both ends anchored and the dot of the domain escaped, and the third field is a backslash and a one.'
  - 'Give every key mode 600, and keep a local trust record so the cluster can be set up over the socket.'
  - 'A connection needs sslrootcert as well as sslcert and sslkey, and the role is asked for with user in the connection string.'
  - 'The distinguished name of an accepted certificate is a column of pg_stat_ssl.'
checks:
  - name: the name the authority issued
    run: cd /home/learner/lab/um-lab/cert && test -s subject.txt && cat subject.txt
    expect: |
      subject=CN=rep@example.net
  - name: compared whole, it is not a role name
    run: cd /home/learner/lab/um-lab/cert && test -s nomap.txt && cat nomap.txt
    expect: |
      FATAL:  certificate authentication failed for user "rep"
  - name: the role and the certificate it came from
    run: cd /home/learner/lab/um-lab/cert && test -s who.txt && cat who.txt
    expect: |
      rep
      /CN=rep@example.net
  - name: one pair, and not the other
    run: cd /home/learner/lab/um-lab/cert && test -s log.txt && cat log.txt
    expect: |
      LOG:  no match in usermap "mx" for user "oth" authenticated as "rep@example.net"
timeout: 300
solution: |
  cd /home/learner/lab/um-lab/cert
  rm -f subject.txt nomap.txt who.txt log.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/um-lab/cert
  openssl req -new -x509 -days 365 -noenc -keyout ca.key -out ca.crt -subj "/CN=task-ca" 2> /dev/null
  openssl req -new -noenc -keyout server.key -out server.csr -subj "/CN=localhost" 2> /dev/null
  openssl x509 -req -in server.csr -CA ca.crt -CAkey ca.key -days 365 -out server.crt 2> /dev/null
  openssl req -new -noenc -keyout cli.key -out cli.csr -subj "/CN=rep@example.net" 2> /dev/null
  openssl x509 -req -in cli.csr -CA ca.crt -CAkey ca.key -days 365 -out cli.crt 2> /dev/null
  chmod 600 ca.key server.key cli.key
  openssl x509 -in cli.crt -noout -subject > subject.txt
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\nssl = on\n" >> pg/postgresql.conf
  printf "ssl_cert_file = '$T/server.crt'\nssl_key_file = '$T/server.key'\nssl_ca_file = '$T/ca.crt'\n" >> pg/postgresql.conf
  printf 'local all learner trust\nhostssl all all 127.0.0.1/32 cert\n' > pg/pg_hba.conf
  pg_ctl -D pg -l pg.log -o "-p 5633 -k $T -h 127.0.0.1" start > /dev/null
  export PGHOST=$T PGPORT=5633 PGDATABASE=postgres
  psql -w -q -c "create role rep login" -c "create role oth login"
  C="host=127.0.0.1 sslmode=verify-ca sslrootcert=ca.crt sslcert=cli.crt sslkey=cli.key"
  psql -w "$C user=rep" -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*' > nomap.txt
  printf 'local all learner trust\nhostssl all all 127.0.0.1/32 cert map=mx\n' > pg/pg_hba.conf
  printf '%s\n' 'mx /^(.*)@example\.net$ \1' > pg/pg_ident.conf
  pg_ctl -D pg reload > /dev/null; sleep 0.6
  psql -w "$C user=rep" -tAq -c "select current_user" > who.txt
  psql -w "$C user=rep" -tAq -c "select client_dn from pg_stat_ssl where pid = pg_backend_pid()" >> who.txt
  psql -w "$C user=oth" -tAq -c "select 1" > /dev/null 2>&1
  grep 'usermap' pg.log | tail -1 > log.txt
  pg_ctl -D pg -m immediate stop > /dev/null
```

```task
id: um-files
title: "What the file says and what is in force"
goal: |
  Build a cluster of your own on port 5634 whose second record uses `peer` with a map named mf, with roles ap and ot, and write four files.

  1. `errors.txt` -- two lines, being the error the view reports for an entry whose expression has an unbalanced parenthesis, and the error it reports for an entry with only two fields.
  2. `files.txt` -- three lines, one per entry in name order of their numbers, each holding the map number, the file name relative to the data directory, and the role name, for a file whose own two entries have an include of a file in a directory between them.
  3. `stale.txt` -- two lines, being what ap reports as the current user after a reload of a file holding an entry for ot and an include of a file that does not exist, and the FATAL line ot gets at the same moment.
  4. `mysql.txt` -- two lines, being the plugin of a MySQL account mt that accepts the operating system user, with a one beside it when the stored name is that user, and what that account reports as the current user.
folder: /home/learner/lab/um-lab/files
setup: |
  mkdir -p /home/learner/lab/um-lab/files
  rm -f /home/learner/lab/um-lab/files/errors.txt /home/learner/lab/um-lab/files/files.txt /home/learner/lab/um-lab/files/stale.txt /home/learner/lab/um-lab/files/mysql.txt
hints:
  - 'The view parses the file when it is queried, so an error can be read without reloading at all.'
  - 'A relative include is resolved against the directory holding the file that contains it, which is the data directory.'
  - 'The file name column is absolute, and replace turns it into a relative one.'
  - 'The MySQL clause is the word as followed by the external name, and the column that holds it is authentication_string.'
checks:
  - name: two lines the file will not take
    run: cd /home/learner/lab/um-lab/files && test -s errors.txt && cat errors.txt
    expect: |
      invalid regular expression "^(.+ner$": parentheses () not balanced
      missing entry at end of line
  - name: one sequence across two files
    run: cd /home/learner/lab/um-lab/files && test -s files.txt && cat files.txt
    expect: |
      1 pg_ident.conf ap
      2 idt/a.conf ot
      3 pg_ident.conf learner
  - name: which mappings are deciding
    run: cd /home/learner/lab/um-lab/files && test -s stale.txt && cat stale.txt
    expect: |
      ap
      FATAL:  Peer authentication failed for user "ot"
  - name: the same job in one row
    run: cd /home/learner/lab/um-lab/files && test -s mysql.txt && cat mysql.txt
    expect: |
      auth_socket 1
      mt@localhost
timeout: 300
solution: |
  cd /home/learner/lab/um-lab/files
  rm -f errors.txt files.txt stale.txt mysql.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/um-lab/files
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\n" >> pg/postgresql.conf
  printf 'local all learner trust\nlocal all all peer map=mf\n' > pg/pg_hba.conf
  printf '%s\n' 'mf learner ap' > pg/pg_ident.conf
  pg_ctl -D pg -l pg.log -o "-p 5634 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5634 PGDATABASE=postgres
  psql -w -q -c "create role ap login" -c "create role ot login"
  printf '%s\n' 'mf /^(.+ner$ \1' > pg/pg_ident.conf
  psql -w -tAq -c "select error from pg_ident_file_mappings" > errors.txt
  printf '%s\n' 'mf learner' > pg/pg_ident.conf
  psql -w -tAq -c "select error from pg_ident_file_mappings" >> errors.txt
  mkdir -p pg/idt
  printf '%s\n' 'mf learner ot' > pg/idt/a.conf
  printf '%s\n' 'mf learner ap' 'include idt/a.conf' 'mf learner learner' > pg/pg_ident.conf
  psql -w -tAq -c "select map_number || ' ' || replace(file_name, '$T/pg/', '') || ' ' || pg_username from pg_ident_file_mappings" > files.txt
  printf '%s\n' 'mf learner ap' > pg/pg_ident.conf
  pg_ctl -D pg reload > /dev/null; sleep 0.6
  printf '%s\n' 'mf learner ot' 'include nope.conf' > pg/pg_ident.conf
  pg_ctl -D pg reload > /dev/null; sleep 1
  psql -w -U ap -tAq -c "select current_user" > stale.txt
  psql -w -U ot -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*' >> stale.txt
  pg_ctl -D pg -m immediate stop > /dev/null
  mysql -e "drop user if exists 'mt'@'localhost'"
  mysql -e "create user 'mt'@'localhost' identified with auth_socket as 'learner'"
  mysql -NB -e "select plugin, authentication_string = 'learner' from mysql.user where user = 'mt'" | tr '\t' ' ' > mysql.txt
  mysql -u mt -NB -e "select current_user()" >> mysql.txt
  mysql -e "drop user 'mt'@'localhost'"
```
