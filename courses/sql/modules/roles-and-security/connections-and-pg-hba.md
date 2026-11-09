---
id: connections-and-pg-hba
title: Connections and pg_hba.conf
summary: Read the authentication file as the server parses it, then prove which role can reach which database and which cannot, through the eight refusals a connection can get.
minutes: 55
objectives:
  - Read pg_hba.conf through pg_hba_file_rules rather than by eye, including the error column
  - Test every role and database combination your file allows, and the ones it does not
  - Name the eight refusals a connection can get, and which gate produced each one
  - Order records so that a deny rule is reachable
  - Keep a bad line from taking the server down, and know what is in force while it is there
  - Do the same job with a MySQL account whose name includes where it may connect from
---

The previous five lessons of this module were about what a role is and what it may touch once it is connected. This one is about the step before any of that, and about a file nobody reads carefully enough.

Three lessons of [[client-authentication]] already covered that file field by field, so this lesson does not do it again. It does the other half, which is the part that goes wrong: it takes a file that is already written and tests it. The questions here are the ones you ask after an application cannot connect and the file looks right, or before you hand the file to somebody and claim it is a boundary.

The lesson has one measurement at its centre. A connection can be refused in eight different ways, and the message tells you which, and the order they are checked in is fixed and not obvious. Knowing that order turns a refusal from a puzzle into a lookup.

## The lab

One cluster on port 5990 in `/home/learner/lab/hb6`, with a seven-record authentication file written deliberately rather than copied from a default.

```console runnable
$ cat p1/pg_hba.conf
local   all   learner                        trust
local   all   app                            reject
host    shop  app        127.0.0.1/32        scram-sha-256
host    all   adm        127.0.0.1/32        scram-sha-256
host    sameuser  +clients  127.0.0.1/32    scram-sha-256
local   all   all                            trust
host    all   all        127.0.0.1/32        reject
```

Reading it by eye is the thing this lesson exists to replace. The server parses it into a view, and the view is what the server thinks the file says.

```console runnable
$ psql -w -c "select rule_number, type, database, user_name, address, auth_method from pg_hba_file_rules order by rule_number"
 rule_number | type  |  database  | user_name  |  address  |  auth_method  
-------------+-------+------------+------------+-----------+---------------
           1 | local | {all}      | {learner}  |           | trust
           2 | local | {all}      | {app}      |           | reject
           3 | host  | {shop}     | {app}      | 127.0.0.1 | scram-sha-256
           4 | host  | {all}      | {adm}      | 127.0.0.1 | scram-sha-256
           5 | host  | {sameuser} | {+clients} | 127.0.0.1 | scram-sha-256
           6 | local | {all}      | {all}      |           | trust
           7 | host  | {all}      | {all}      | 127.0.0.1 | reject
(7 rows)
```

Seven records and seven rows. The columns worth noticing are the ones rendered as arrays, since a record's database field and user field are both lists, and a list of one is still a list. The address column is empty for every local record because a socket connection has no address to match.

The file lives inside the data directory by default, which is one of the two places to look for it.

```console runnable
$ psql -w -tAc "select current_setting('hba_file') = current_setting('data_directory') || '/pg_hba.conf' as inside_the_data_directory"
t
```

An identity map file exists as well and is empty here, which is the normal state and the reason it is easy to forget it exists.

```console runnable
$ psql -w -tAc "select count(*) from pg_ident_file_mappings"
0
```

Then the three databases and the six roles the records are about. One database is set to refuse connections and one role cannot log in, both of which get a section of their own later.

```console runnable
$ psql -w -tAc "select datname, datallowconn, datconnlimit from pg_database order by datname"
locked|f|-1
postgres|t|-1
shop|t|-1
template0|f|-1
template1|t|-1
web|t|-1
```

```console runnable
$ psql -w -c "select rolname, rolcanlogin, rolconnlimit, rolsuper from pg_roles where rolname in ('app', 'adm', 'web', 'tenant', 'nologin1', 'clients') order by rolname"
 rolname  | rolcanlogin | rolconnlimit | rolsuper 
----------+-------------+--------------+----------
 adm      | t           |           -1 | t
 app      | t           |           -1 | f
 clients  | f           |           -1 | f
 nologin1 | f           |           -1 | f
 tenant   | t           |           -1 | f
 web      | t           |           -1 | f
(6 rows)
```

Two of the roles are members of a group, which matters for the fifth record.

```console runnable
$ psql -w -tAc "select r.rolname from pg_roles r join pg_auth_members m on m.member = r.oid join pg_roles g on g.oid = m.roleid where g.rolname = 'clients' order by 1"
tenant
web
```

## Which records apply to one role

Before testing anything, this is how to find out which records a given role can match, which is not the same as reading the whole file.

```console runnable
$ psql -w -c "select rule_number, type, database, user_name, auth_method from pg_hba_file_rules where 'all' = any(user_name) or 'app' = any(user_name) order by rule_number"
 rule_number | type  | database | user_name |  auth_method  
-------------+-------+----------+-----------+---------------
           2 | local | {all}    | {app}     | reject
           3 | host  | {shop}   | {app}     | scram-sha-256
           6 | local | {all}    | {all}     | trust
           7 | host  | {all}    | {all}     | reject
(4 rows)
```

Four of the seven records can match the role named app, and the first match wins, so the order of those four is the whole answer. The ones that cannot match it do not need to be read at all.

One record uses two spellings worth knowing because neither is a name.

```console runnable
$ psql -w -c "select rule_number, database, user_name from pg_hba_file_rules where 'sameuser' = any(database) or '+clients' = any(user_name)"
 rule_number |  database  | user_name  
-------------+------------+------------
           5 | {sameuser} | {+clients}
(1 row)
```

The word in the database field means that a connection is allowed only when the database name equals the role name, which is a rule rather than a name. The plus in the user field means every member of that group rather than a role called that. Both are expansions the server does at match time, so neither appears anywhere in the role catalog.

## The matrix

Now the test. The question is not whether the file parses but which of the combinations it allows, and the only honest way to answer is to try all of them. Four roles and three databases over the loopback address is twelve attempts.

```console runnable
$ for U in app web tenant adm; do for D in shop web postgres; do printf '%s %s ' "$U" "$D"; PGPASSWORD=labpass psql -w "host=127.0.0.1 port=5990 user=$U dbname=$D" -tAc "select 'connected'" 2>&1 | tail -1 | sed -E 's/^psql.*FATAL:  //'; done; done
app shop connected
app web pg_hba.conf rejects connection for host "127.0.0.1", user "app", database "web", no encryption
app postgres pg_hba.conf rejects connection for host "127.0.0.1", user "app", database "postgres", no encryption
web shop pg_hba.conf rejects connection for host "127.0.0.1", user "web", database "shop", no encryption
web web connected
web postgres pg_hba.conf rejects connection for host "127.0.0.1", user "web", database "postgres", no encryption
tenant shop pg_hba.conf rejects connection for host "127.0.0.1", user "tenant", database "shop", no encryption
tenant web pg_hba.conf rejects connection for host "127.0.0.1", user "tenant", database "web", no encryption
tenant postgres pg_hba.conf rejects connection for host "127.0.0.1", user "tenant", database "postgres", no encryption
adm shop connected
adm web connected
adm postgres connected
```

Read that against the file. The role named app reaches one database and nothing else because its record names one database. The role named web reaches the database of its own name and nothing else because the record it matches requires those two names to be equal. The role named tenant reaches nothing at all, although it is in the same group and matches the same record, because there is no database named after it. The administrative role reaches everything because its record names every database.

That third row is the one worth sitting with. Two roles in the same group, granted the same thing, matching the same record, and one of them can connect and the other cannot. Nothing in the file says the word tenant.

The same four roles over the socket is a different file path and therefore a different answer.

```console runnable
$ for U in app web tenant adm; do printf 'socket %s ' "$U"; psql -w -U $U -d postgres -tAc "select 'connected'" 2>&1 | tail -1 | sed -E 's/^psql.*FATAL:  //'; done
socket app pg_hba.conf rejects connection for host "[local]", user "app", database "postgres", no encryption
socket web connected
socket tenant connected
socket adm connected
```

Three of the four connect because the sixth record trusts every role over the socket, and the one that does not is the one with a deny record above that line. The matrix over one transport tells you nothing about the other, which is why both are worth running.

## One role and the path it is allowed

Taking the allowed combination on its own, because the rest of the lesson is about things that fail and it is worth seeing one that works.

```console runnable
$ PGPASSWORD=labpass psql -w "host=127.0.0.1 port=5990 user=app dbname=shop" -tAc "select current_user, current_database()"
app|shop
```

A password was required because the record names a password method, and the password was right. With the wrong one the message is the one every operator has seen.

```console runnable
$ PGPASSWORD=wrong psql -w "host=127.0.0.1 port=5990 user=app dbname=shop" -tAc "select 1"
psql: error: connection to server at "127.0.0.1", port 5990 failed: FATAL:  password authentication failed for user "app"
```

That message says the password was wrong or expired or missing, and deliberately does not say which, which was the subject of the first lesson of this module. The same role over the socket gets something different.

```console runnable
$ psql -w -U app -tAc "select 1"
psql: error: connection to server on socket "/home/learner/lab/hb6/.s.PGSQL.5990" failed: FATAL:  pg_hba.conf rejects connection for host "[local]", user "app", database "postgres", no encryption
```

Not a password problem at all, and the wording is the one to learn first because it means a record matched and that record says no. The role, the database and the transport were all in the message, which is enough to find the line.

Then the trap that costs the most time of anything in this lesson.

```console runnable
$ PGPASSWORD=labpass psql -w "host=localhost port=5990 user=app dbname=shop" -tAc "select 1"
psql: error: connection to server at "localhost" (::1), port 5990 failed: FATAL:  no pg_hba.conf entry for host "::1", user "app", database "shop", no encryption
```

Nothing was changed. The same role, the same database, the same password, and a host name instead of an address. The name resolved to the local address of the other family, and no record mentions that address, so no record matched at all, which is the other refusal wording and means something quite different from the previous one.

```console runnable
$ psql -w -tAc "show listen_addresses"
localhost
```

```console runnable
$ ss -ltn | grep 5990 | awk '{print $1, $4}' | sort
LISTEN 127.0.0.1:5990
LISTEN [::1]:5990
```

The server is listening on both, because the value that looks like a single host name binds the loopback address of both families. A file that names only one of them is a file that works for half of its clients, and which half depends on how the client resolves the name.

## The eight refusals, in the order they are checked

Everything above was the file. The file is only the first of several gates, and the rest are role and database properties that have nothing to do with the file at all. This section walks them in order, one refusal each, and the order is the point because it tells you which message you will see when two of them are wrong at once.

A role that does not exist is refused before anything else can be checked.

```console runnable
$ psql -w -U nosuchrole -tAc "select 1"
psql: error: connection to server on socket "/home/learner/lab/hb6/.s.PGSQL.5990" failed: FATAL:  role "nosuchrole" does not exist
```

That is the only refusal in the list that names something that is not there, and it is also the one an attacker learns the most from, which is why the password refusal earlier was deliberately vague and this one is not.

Then the login attribute, measured against a database that is also refusing connections so that the order is visible.

```console runnable
$ psql -w -c "alter role tenant nologin"
ALTER ROLE
```

```console runnable
$ psql -w -U tenant -d locked -tAc "select 1"
psql: error: connection to server on socket "/home/learner/lab/hb6/.s.PGSQL.5990" failed: FATAL:  role "tenant" is not permitted to log in
```

Both things were wrong and the message named the role. So the login attribute is checked before any property of the database. Putting it back and setting the role's connection limit to zero instead.

```console runnable
$ psql -w -c "alter role tenant login"
ALTER ROLE
```

```console runnable
$ psql -w -c "alter role tenant connection limit 0"
ALTER ROLE
```

```console runnable
$ psql -w -U tenant -d locked -tAc "select 1"
psql: error: connection to server on socket "/home/learner/lab/hb6/.s.PGSQL.5990" failed: FATAL:  too many connections for role "tenant"
```

Still the role, with the same database still refusing connections. So the role's connection limit is checked before the database's own flag too, which is a surprise, since a limit feels like the last thing anybody would check and it turns out to be nearly the first.

With the limit removed, the database flag finally gets to speak.

```console runnable
$ psql -w -c "alter role tenant connection limit -1"
ALTER ROLE
```

```console runnable
$ psql -w -U tenant -d locked -tAc "select 1"
psql: error: connection to server on socket "/home/learner/lab/hb6/.s.PGSQL.5990" failed: FATAL:  database "locked" is not currently accepting connections
```

That is the flag from the first lesson of the module, and it stops a superuser as well, which makes it the one setting in this list with no exception. It is the right tool for taking a database out of service and the wrong one for keeping a role out, because it keeps everybody out.

```console runnable
$ psql -w -c "alter database locked allow_connections true"
ALTER DATABASE
```

Now the privilege, which is the one gate in the list that lives in an access control list rather than in a column.

```console runnable
$ psql -w -c "revoke connect on database locked from public"
REVOKE
```

```console runnable
$ psql -w -U tenant -d locked -tAc "select 1"
psql: error: connection to server on socket "/home/learner/lab/hb6/.s.PGSQL.5990" failed: FATAL:  permission denied for database "locked"
DETAIL:  User does not have CONNECT privilege.
```

Two lines rather than one, which is the only refusal in the list with a detail line, and the detail names the privilege. The list it came out of is the one the second lesson of this module was about.

```console runnable
$ psql -w -tAc "select datname, datacl::text from pg_database where datname in ('locked', 'shop') order by datname"
locked|{=T/learner,learner=CTc/learner}
shop|
```

The database created for the lesson has a null list, so the default applies and every role may connect, which is the thing to revoke on any database that is not meant to be reachable by every role in the cluster. The locked one now has a list, with the entry for everybody holding only the temporary-table privilege and the connect letter gone.

```console runnable
$ psql -w -c "grant connect on database locked to tenant"
GRANT
```

Last, the database's own connection limit.

```console runnable
$ psql -w -c "alter database locked connection limit 0"
ALTER DATABASE
```

```console runnable
$ psql -w -U tenant -d locked -tAc "select 1"
psql: error: connection to server on socket "/home/learner/lab/hb6/.s.PGSQL.5990" failed: FATAL:  too many connections for database "locked"
```

```console runnable
$ psql -w -c "alter database locked connection limit -1"
ALTER DATABASE
```

```console runnable
$ psql -w -U tenant -d locked -tAc "select current_user, current_database()"
tenant|locked
```

Which leaves the eighth, and it is the one that sounds like the first.

```console runnable
$ psql -w -d nosuchdb -tAc "select 1"
psql: error: connection to server on socket "/home/learner/lab/hb6/.s.PGSQL.5990" failed: FATAL:  database "nosuchdb" does not exist
```

A database that does not exist is refused in the same shape as a role that does not exist, and both of those are checked after the file and before everything else.

So the order, measured rather than read: the file first, then whether the role exists, then whether it may log in, then its connection limit, then whether the database accepts connections, then the connect privilege, then the database's connection limit. Two of those are properties of the role and three are properties of the database, and the role's two are both checked before any of the database's three, which is the part nobody guesses right.

## A deny record below a catch-all does nothing

The file is read top to bottom and the first record that matches both the role and the database is the one used, and no later record is consulted. That sentence is in every piece of documentation about this file and it is still the single most common mistake, because a deny record reads like a prohibition and it is not one. It is a record like any other, and a record that is never reached is a comment.

Writing the file with the permissive catch-all above the deny record.

```console runnable
$ printf '%s\n' 'local   all   learner                        trust' 'local   all   all                            trust' 'local   all   app                            reject' > p1/pg_hba.conf
```

```console runnable
$ pg_ctl -D p1 reload > /dev/null
```

```console runnable
$ until [ "$(psql -w -tAc "select auth_method from pg_hba_file_rules where rule_number = 2")" = "trust" ]; do sleep 1; done
```

```console runnable
$ psql -w -c "select rule_number, user_name, auth_method from pg_hba_file_rules order by rule_number"
 rule_number | user_name | auth_method 
-------------+-----------+-------------
           1 | {learner} | trust
           2 | {all}     | trust
           3 | {app}     | reject
(3 rows)
```

The deny record is there, in the file, parsed, numbered, with the right role in it, and the server will never look at it.

```console runnable
$ psql -w -U app -tAc "select current_user"
app
```

The role the third record forbids connected, using the second record. Nothing warned about it. Nothing in the view marks the third record as unreachable, because the server has no idea which records are reachable until a connection arrives.

Swapping the two lines back.

```console runnable
$ printf '%s\n' 'local   all   learner                        trust' 'local   all   app                            reject' 'local   all   all                            trust' > p1/pg_hba.conf
```

```console runnable
$ pg_ctl -D p1 reload > /dev/null
```

```console runnable
$ until [ "$(psql -w -tAc "select auth_method from pg_hba_file_rules where rule_number = 2")" = "reject" ]; do sleep 1; done
```

```console runnable
$ psql -w -U app -tAc "select current_user"
psql: error: connection to server on socket "/home/learner/lab/hb6/.s.PGSQL.5990" failed: FATAL:  pg_hba.conf rejects connection for host "[local]", user "app", database "postgres", no encryption
```

Same file, same records, same roles, two lines in a different order, and opposite outcomes. The rule that follows is to put every deny record above every catch-all, which in practice means writing the specific records first and the permissive ones last, and reading the file bottom-up when something connects that should not have.

## A line the server will not take

The next thing worth knowing before changing this file on anything real is what happens when the change is wrong, because the answer is better than people fear and worse than they assume.

```console runnable
$ printf '%s\n' 'local   all   learner                        trust' 'local   all   all                            nosuchmethod' > p1/pg_hba.conf
```

```console runnable
$ pg_ctl -D p1 reload > /dev/null
```

```console runnable
$ until [ "$(psql -w -tAc "select count(*) from pg_hba_file_rules")" = "2" ]; do sleep 1; done
```

```console runnable
$ psql -w -c "select rule_number, line_number, type, error from pg_hba_file_rules order by line_number"
 rule_number | line_number | type  |                    error                     
-------------+-------------+-------+----------------------------------------------
           1 |           1 | local | 
             |           2 |       | invalid authentication method "nosuchmethod"
(2 rows)
```

The view has a column for exactly this, and the broken line has a row in it with no rule number, because a line that did not parse is not a rule. The column names what is wrong, which is more than the log line does and in the right place.

```console runnable
$ grep -E "invalid authentication method|was not reloaded" p1/pg.log | tail -2
LOG:  invalid authentication method "nosuchmethod"
LOG:  /home/learner/lab/hb6/p1/pg_hba.conf was not reloaded
```

Two log lines, the first naming the problem and the second being the one that matters, because the file was not reloaded. The server kept running with the rules it already had.

```console runnable
$ psql -w -U tenant -d postgres -tAc "select current_user"
tenant
```

That role connected, by a record which is no longer in the file, because the file on disk and the rules in the server's memory are two different things and the second only changes when a reload succeeds. So a syntax error in this file is not an outage, which is the good news, and the state afterwards is a server whose behaviour does not match its configuration file, which is the bad news, and the view is the only place that says so.

The reading to take from this is that the check after editing this file is not whether the reload command returned successfully, since it always does. It is the error column of that view and the two log lines.

## Back to a file that works

Writing a smaller version of the original file and reloading properly.

```console runnable
$ printf '%s\n' 'local   all   learner                        trust' 'local   all   app                            reject' 'host    shop  app        127.0.0.1/32        scram-sha-256' 'local   all   all                            trust' > p1/pg_hba.conf
```

```console runnable
$ pg_ctl -D p1 reload > /dev/null
```

```console runnable
$ until [ "$(psql -w -tAc "select count(*) from pg_hba_file_rules")" = "4" ]; do sleep 1; done
```

```console runnable
$ psql -w -c "select rule_number, type, database, user_name, auth_method from pg_hba_file_rules order by rule_number"
 rule_number | type  | database | user_name |  auth_method  
-------------+-------+----------+-----------+---------------
           1 | local | {all}    | {learner} | trust
           2 | local | {all}    | {app}     | reject
           3 | host  | {shop}   | {app}     | scram-sha-256
           4 | local | {all}    | {all}     | trust
(4 rows)
```

```console runnable
$ PGPASSWORD=labpass psql -w "host=127.0.0.1 port=5990 user=app dbname=shop" -tAc "select current_user, current_database()"
app|shop
```

```console runnable
$ PGPASSWORD=labpass psql -w "host=127.0.0.1 port=5990 user=app dbname=postgres" -tAc "select 1"
psql: error: connection to server at "127.0.0.1", port 5990 failed: FATAL:  no pg_hba.conf entry for host "127.0.0.1", user "app", database "postgres", no encryption
```

```console runnable
$ psql -w -U app -tAc "select 1"
psql: error: connection to server on socket "/home/learner/lab/hb6/.s.PGSQL.5990" failed: FATAL:  pg_hba.conf rejects connection for host "[local]", user "app", database "postgres", no encryption
```

Three readings for one role: allowed where a record names its database, refused for want of any record on the same transport with a different database, and refused by a deny record on the other transport. Each message names which of the three happened, and together they are the whole of what this file does.

## The same job in MySQL

There is no file. That is the whole difference and it goes deeper than it sounds, because the thing the Postgres file decides is decided in MySQL by the account name itself, which the first lesson of this module established is a user and a host together.

So a record in the Postgres file has three independent fields that are matched against a connection, and MySQL has one field, which is the second half of the account name. Where the connection came from is part of who the account is.

```console runnable
$ mysql -NB -e "select @@skip_name_resolve, @@max_connections"
0	151
```

Two settings worth having first. The name resolution one is off, meaning the server does resolve client addresses to names and matches the host part of an account name against both, which is the behaviour the next few measurements depend on. The connection limit is server-wide and is the nearest thing to a cluster-wide setting in this section.

Two accounts whose user part is identical and whose host part is not.

```console runnable
$ mysql learner -e "create user hb1@'127.0.0.1' identified by 'labpass'"
```

```console runnable
$ mysql learner -e "create user hb1@localhost identified by 'labpass2'"
```

```console runnable
$ mysql learner -t -e "select user, host, plugin from mysql.user where user = 'hb1' order by host"
+------+-----------+-----------------------+
| user | host      | plugin                |
+------+-----------+-----------------------+
| hb1  | 127.0.0.1 | caching_sha2_password |
| hb1  | localhost | caching_sha2_password |
+------+-----------+-----------------------+
```

Two rows, two accounts, and deliberately two different passwords so that every later reading says which row matched.

```console runnable
$ MYSQL_PWD=labpass2 mysql -t -h localhost -u hb1 -e "select current_user() as matched_row, user() as asked_for"
+---------------+---------------+
| matched_row   | asked_for     |
+---------------+---------------+
| hb1@localhost | hb1@localhost |
+---------------+---------------+
```

```console runnable
$ MYSQL_PWD=labpass mysql -t -h 127.0.0.1 -u hb1 -e "select current_user() as matched_row, user() as asked_for"
+---------------+---------------+
| matched_row   | asked_for     |
+---------------+---------------+
| hb1@127.0.0.1 | hb1@localhost |
+---------------+---------------+
```

Two functions that answer two different questions, which is the same pair the previous lesson's views needed. The first names the row in the account table that was matched, and the second names the account the client asked to be. Connecting through the host name matched the row whose host part is that name, and connecting through the address matched the row whose host part is the address, and the second function said the resolved name both times because that is what the client sent.

So the host part of the account name is matched and the match picks a row, and the row carries the password.

```console runnable
$ MYSQL_PWD=labpass mysql -h localhost -u hb1 -e "select 1"
ERROR 1045 (28000): Access denied for user 'hb1'@'localhost' (using password: YES)
```

The right password for the other row is the wrong password here, which is the clearest possible demonstration that these are two accounts and not one account with two addresses.

Then the wildcard, which is where ordering comes back.

```console runnable
$ mysql learner -e "create user hb2@'%' identified by 'labpass'"
```

```console runnable
$ MYSQL_PWD=labpass mysql -t -h localhost -u hb2 -e "select current_user() as matched_row, user() as asked_for"
+-------------+---------------+
| matched_row | asked_for     |
+-------------+---------------+
| hb2@%       | hb2@localhost |
+-------------+---------------+
```

The account with the wildcard host matched a connection from the host name, because the wildcard matches everything. MySQL sorts its account rows by how specific the host part is and matches the most specific first, with literal addresses and names before patterns, which is the same first-match rule as the Postgres file with the order computed rather than written. The consequence is the opposite of the Postgres trap: you cannot put a row in the wrong place, and you also cannot choose the order.

Three account properties then do the work that four of the Postgres gates did. The first is the transport requirement.

```console runnable
$ mysql learner -e "alter user hb2@'%' require ssl"
```

```console runnable
$ mysql learner -t -e "select user, host, ssl_type, account_locked from mysql.user where user = 'hb2'"
+------+------+----------+----------------+
| user | host | ssl_type | account_locked |
+------+------+----------+----------------+
| hb2  | %    | ANY      | N              |
+------+------+----------+----------------+
```

```console runnable
$ MYSQL_PWD=labpass mysql -h localhost -u hb2 -e "select 1"
ERROR 1045 (28000): Access denied for user 'hb2'@'localhost' (using password: YES)
```

```console runnable
$ MYSQL_PWD=labpass mysql -u hb2 -e "select 1"
ERROR 1045 (28000): Access denied for user 'hb2'@'localhost' (using password: YES)
```

The refusal is the ordinary access-denied message with nothing in it about transport, which is the unhelpful part, and the second reading is the one worth knowing: the Unix socket is refused too. A socket connection is not encrypted and the requirement does not make an exception for it, so an account that requires it cannot use the socket at all.

With the client asked to negotiate, it connects.

```console runnable
$ MYSQL_PWD=labpass mysql -NB -h 127.0.0.1 -u hb2 --ssl-mode=REQUIRED -e "select current_user(), (select variable_value from performance_schema.session_status where variable_name = 'Ssl_version')"
hb2@%	TLSv1.3
```

```console runnable
$ mysql learner -e "alter user hb2@'%' require none"
```

```console runnable
$ MYSQL_PWD=labpass mysql -NB -h localhost -u hb2 -e "select 'connected'"
connected
```

The second is the lock, which is the equivalent of the login attribute, and unlike the transport requirement it says so.

```console runnable
$ mysql learner -e "alter user hb2@'%' account lock"
```

```console runnable
$ MYSQL_PWD=labpass mysql -h localhost -u hb2 -e "select 1"
ERROR 3118 (HY000): Access denied for user 'hb2'@'localhost'. Account is locked.
```

```console runnable
$ mysql learner -e "alter user hb2@'%' account unlock"
```

That error number and that sentence are the thing to grep for, because they are the only refusal in the MySQL half of this lesson that names its own cause.

The third is the per-account connection limit, which is the equivalent of the role connection limit from the Postgres section.

```console runnable
$ mysql learner -e "alter user hb2@'%' with max_user_connections 1"
```

```console runnable
$ mysql learner -t -e "select user, host, max_user_connections, ssl_type, account_locked from mysql.user where user = 'hb2'"
+------+------+----------------------+----------+----------------+
| user | host | max_user_connections | ssl_type | account_locked |
+------+------+----------------------+----------+----------------+
| hb2  | %    |                    1 |          | N              |
+------+------+----------------------+----------+----------------+
```

The three properties in one row, which is the closest MySQL gets to the Postgres view, and it is per account rather than per rule because an account is the rule.

```console runnable
$ mysql learner -e "drop user hb1@'127.0.0.1'"
```

```console runnable
$ mysql learner -e "drop user hb1@localhost"
```

```console runnable
$ mysql learner -e "drop user hb2@'%'"
```

What the comparison comes to is that the Postgres file lets a boundary be expressed as data in one place, read as a table, and tested as a matrix, and gets a first-match trap in return. MySQL spreads the same boundary across the account rows, which cannot be mis-ordered and cannot be read as one list either, and it has nothing equivalent to a record that names the database, which means the database half of the Postgres file has to be done with grants instead.

## And in SQLite

Nothing in this lesson has an equivalent, because there is no connection. A program opens a file.

```console runnable
$ sqlite3 shop.db "select count(*) from orders;"
2
```

What takes the place of a method is the mode the file is opened with, which the second lesson of this module measured and which is worth seeing once more here because it is the only thing in the library that resembles a connection parameter.

```console runnable
$ sqlite3 "file:/home/learner/lab/hb6/shop.db?mode=ro" "select count(*) from orders;"
2
```

```console runnable
$ sqlite3 "file:/home/learner/lab/hb6/shop.db?mode=ro" "insert into orders values (3, 'mug');"
Error: stepping, attempt to write a readonly database (8)
```

The refusal is real and it is the program's own choice, since the same program could have opened the same file writable by passing a different string. There is nobody to authenticate and nothing to match, so the only question left is who may open the file.

```console runnable
$ stat -c '%a %n' shop.db
640 shop.db
```

Which is where every SQLite section of this module has ended, and it is the honest answer: the file mode is the authentication file, the operating system is the server, and a reachability matrix for a SQLite database is a listing of the directory it lives in.

## What to remember

Read the file through pg_hba_file_rules rather than by eye, because that view is what the server thinks the file says and the file on disk may not be in force.

A record's database field and user field are lists, the word sameuser is a rule rather than a database name, and a plus in front of a name means every member of that group.

Test the file as a matrix of every role against every database, over both transports, because the socket and the loopback address are different paths through the same file and tell you nothing about each other.

The refusal that names the role, the database and the transport means a record matched and said no; the one that says there is no entry means no record matched at all. Those are different problems.

A host name in a connection string resolves to the loopback address of either family, the server listens on both, and a file that names only one of them works for half of its clients.

The gates are checked in a fixed order: the file, then whether the role exists, then whether it may log in, then the role's connection limit, then whether the database accepts connections, then the connect privilege, then the database's connection limit.

Both of the role's gates are checked before any of the database's, so a role with a connection limit of zero is told about the limit even when the database it asked for is refusing everybody.

The flag that stops a database accepting connections stops a superuser too, which makes it the right tool for taking a database out of service and the wrong one for keeping one role out.

Only one of the eight refusals carries a detail line, and it is the connect privilege, and the detail names the privilege.

The file is first-match-wins, so a deny record below a permissive catch-all is a comment; write the specific records first and the permissive ones last.

A syntax error in the file is not an outage, because a failed reload leaves the previous rules in force, which means the check after an edit is the error column of the view and not whether the reload command succeeded.

In MySQL the host part of the account name is what the Postgres file's address field does, rows are matched most-specific-first with an order you cannot choose, and two accounts with the same user part are two accounts with two passwords.

A MySQL account that requires an encrypted transport cannot use the Unix socket, and its refusal is the ordinary access-denied message with nothing in it about transport.

In SQLite there is no connection to authenticate, so the mode a program opens the file with is the only setting of this kind, and who may open the file is the whole of the boundary.

```quiz
id: hb-q1
question: You edit pg_hba.conf, run a reload, and the command returns successfully. What proves the new rules are in force?
options:
  - text: The error column of pg_hba_file_rules is empty for every row, and the log does not say the file was not reloaded
    correct: true
    explain: A reload always returns successfully. A line that did not parse gets a row in the view with a null rule number and the error spelled out, the log says the file was not reloaded, and the server keeps the rules it already had.
  - text: The reload command returning successfully is itself the proof
    why: It returns successfully whether or not the file parsed, which is exactly why this question has a different answer.
  - text: The file on disk contains the new lines
    why: The file on disk and the rules in the server's memory are two different things, and a failed reload makes them differ with nothing to warn you.
  - text: A connection using one of the new records succeeds
    why: That is a good check and it is not proof, since a connection that succeeds may have matched an older record that is still in force.
```

```quiz
id: hb-q2
question: Your file ends with a record trusting every role over the socket, and you add a record below it rejecting one role. That role still connects. Why?
options:
  - text: The file is first-match-wins, so the catch-all above matched first and the deny record is never consulted
    correct: true
    explain: The server reads records top to bottom and uses the first that matches both the role and the database, and no later record is read at all. A deny record below a catch-all is a comment, and nothing in the view marks it as unreachable.
  - text: A reject record cannot apply to a role that is also matched by a trust record
    why: It can. The only thing that stopped it was its position in the file.
  - text: Reject records only apply to host connections, not socket ones
    why: The type field decides that, and a local reject record works. Position was the problem.
  - text: The role is a superuser and reject records do not apply to superusers
    why: The file is checked before anything about the role is known, and no attribute exempts a role from it.
```

```quiz
id: hb-q3
question: A connection is refused with a message naming the host, the role, the database and the encryption state, and saying the file rejects it. What does that tell you?
options:
  - text: A record matched and that record is a reject record, so the line that refused it can be found by matching those four things
    correct: true
    explain: That wording means a record matched and said no. The other wording, which says there is no entry, means nothing matched. The two are different problems with different fixes.
  - text: No record in the file matched the connection
    why: That is the other message, which says there is no entry for the host, role and database.
  - text: The password was wrong
    why: A password refusal is a separate message and does not mention the database or the encryption state.
  - text: The role does not have the connect privilege on that database
    why: That refusal names the database and carries a detail line about the privilege, and it happens after the file is checked.
```

```quiz
id: hb-q4
question: A role has a connection limit of zero, and the database it is connecting to has its allow-connections flag turned off. Which refusal does it get?
options:
  - text: The one about too many connections for the role, because both of the role's gates are checked before any of the database's
    correct: true
    explain: The measured order is the file, then whether the role exists, then whether it may log in, then the role's connection limit, then the database's flag, then the connect privilege, then the database's connection limit. The role's limit comes first.
  - text: The one saying the database is not currently accepting connections
    why: That is checked after the role's connection limit, so the role's limit is what gets reported.
  - text: Whichever of the two was set more recently
    why: The order is fixed in the server and has nothing to do with when the settings were changed.
  - text: Both, as two lines in one message
    why: Only one gate reports, and it is the first one that fails.
```

```quiz
id: hb-q5
question: Which of the eight refusals carries a detail line naming its own cause?
options:
  - text: The one for a missing connect privilege, whose detail says the user does not have that privilege
    correct: true
    explain: It is the only refusal in the list with a second line, and that is because it comes out of an access control list rather than a column, so the server can name the privilege that was missing.
  - text: The one for a wrong password
    why: That one is deliberately vague and says nothing beyond the fact that password authentication failed.
  - text: The one for a role that is not permitted to log in
    why: That is a single line naming the role.
  - text: The one for a database that is not accepting connections
    why: That is a single line naming the database.
```

```quiz
id: hb-q6
question: Your file allows the loopback address, and a client using a host name in its connection string is refused with a message saying there is no entry for a host you did not expect. What happened?
options:
  - text: The name resolved to the loopback address of the other family, the server listens on both, and no record names that address
    correct: true
    explain: The value that looks like a single host name binds the loopback address of both families, and a client that resolves the name may get either. A file naming only one of them works for half of its clients.
  - text: Name resolution is disabled on the server, so host names cannot be used
    why: The client resolved the name, not the server. The server only saw the address it got.
  - text: A host name in a connection string is not supported and must be an address
    why: It is supported. The problem is which address it resolved to.
  - text: The record needs a host name rather than an address in its address field
    why: A name there would be matched against the client's resolved name, and the file would still be missing the other address family.
```

```quiz
id: hb-q7
question: In MySQL, two accounts exist with the same user part and different host parts, one a literal address and one a wildcard. A client connects from that address. Which row is used?
options:
  - text: The literal one, because rows are matched most-specific-first in an order the server computes
    correct: true
    explain: MySQL sorts its account rows by how specific the host part is and matches the most specific first. It is the same first-match rule as the Postgres file with the order computed rather than written, so you cannot mis-order it and cannot choose it either.
  - text: The wildcard one, because it was created later
    why: Creation order does not enter into it. Specificity does.
  - text: Whichever one the client's password matches
    why: The row is chosen first and then its password is used, which is why the right password for one row is the wrong password for another.
  - text: Both, with the union of their privileges
    why: Exactly one row is matched, and the privileges used are that row's.
```

```quiz
id: hb-q8
question: A MySQL account is altered to require an encrypted transport. What happens to its connections over the Unix socket?
options:
  - text: They are refused, with the ordinary access-denied message and nothing in it about transport
    correct: true
    explain: A socket connection is not encrypted and the requirement makes no exception for it, so an account with the requirement cannot use the socket at all, and the refusal does not say why.
  - text: They work, because a socket connection is local and treated as already secure
    why: It is not treated as secure. The measurement in this lesson refuses it.
  - text: They work but with a warning
    why: There is no warning. There is an access-denied error.
  - text: They are refused with an error naming the transport requirement
    why: The message is the generic one, which is what makes this worth measuring rather than guessing.
```

```quiz
id: hb-q9
question: What is the SQLite equivalent of this lesson's authentication file?
options:
  - text: The mode of the database file, since there is no connection to authenticate and the only question is who may open it
    correct: true
    explain: A program opens a file rather than connecting to a server. The mode a program opens it with is the nearest thing to a connection parameter, and it is the program's own choice, so the boundary is the file mode and the operating system enforces it.
  - text: A configuration file in the same directory as the database
    why: There is no such file. SQLite reads nothing but the database and its journal.
  - text: The authorizer callback, which the command-line tool exposes
    why: The authorizer is an interface for a program embedding the library and is not reachable from SQL or from the command-line tool.
  - text: The read-only URI parameter, which is enforced against the client
    why: It is chosen by the program doing the reading, so it restricts nothing that the program did not choose to restrict.
```

```task
id: hb-matrix
title: A matrix, and a record that is never read
folder: /home/learner/lab/hb-matrix
timeout: 300
setup: |
  mkdir -p /home/learner/lab/hb-matrix
  rm -f /home/learner/lab/hb-matrix/rules.txt /home/learner/lab/hb-matrix/matrix.txt /home/learner/lab/hb-matrix/nomatch.txt /home/learner/lab/hb-matrix/ordered.txt
goal: |
  Build a cluster on port 6022 whose authentication file has three records, in this order: the socket trusted for the role learner, then the loopback address with the sameuser database rule for the members of a group called clients using scram-sha-256, then the loopback address rejecting everybody. Set listen_addresses to localhost. Create a group role clients that cannot log in, two roles web and tenant that can and are members of it with the password labpass, and two databases web and other.

  Produce four files:

  1. `rules.txt` -- the three records as the server parsed them, one line each, from pg_hba_file_rules, with the rule number, the type, the first element of the database field, the first element of the user field and the method, separated by pipes
  2. `matrix.txt` -- four lines, one per role and database combination over 127.0.0.1, each the role, the database and then either the word connected or the refusal with the psql prefix stripped
  3. `nomatch.txt` -- the refusal the role web gets when it connects to the database web through the host name localhost rather than the address, with the psql prefix stripped
  4. `ordered.txt` -- after moving the reject record above the sameuser record and reloading, the refusal the role web gets connecting to the database web over 127.0.0.1, with the psql prefix stripped
hints:
  - 'A list field renders as an array, so database[1] and user_name[1] give you the first element of each.'
  - 'The matrix is one for loop over two roles and an inner one over two databases, appending to the file.'
  - 'Strip the prefix with a sed substitution that removes everything up to and including the FATAL marker and its two spaces.'
  - 'Wait for the reload to take effect by polling pg_hba_file_rules until the second rule has the method you expect.'
solution: |
  cd /home/learner/lab/hb-matrix
  rm -f rules.txt matrix.txt nomatch.txt ordered.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "port = 6022" "listen_addresses = 'localhost'" "unix_socket_directories = '/home/learner/lab/hb-matrix'" "log_line_prefix = ''" >> p/postgresql.conf
  printf '%s\n' 'local   all   learner   trust' 'host    sameuser  +clients  127.0.0.1/32   scram-sha-256' 'host    all   all   127.0.0.1/32   reject' > p/pg_hba.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/hb-matrix
  export PGPORT=6022
  export PGDATABASE=postgres
  psql -w -c "create role clients" > /dev/null
  psql -w -c "create role web login password 'labpass' in role clients" > /dev/null
  psql -w -c "create role tenant login password 'labpass' in role clients" > /dev/null
  psql -w -c "create database web" > /dev/null
  psql -w -c "create database other" > /dev/null
  psql -w -tAc "select rule_number, type, database[1], user_name[1], auth_method from pg_hba_file_rules order by rule_number" > rules.txt
  for U in web tenant; do for D in web other; do printf '%s %s ' "$U" "$D" >> matrix.txt; PGPASSWORD=labpass psql -w "host=127.0.0.1 port=6022 user=$U dbname=$D" -tAc "select 'connected'" 2>&1 | tail -1 | sed -E 's/^psql.*FATAL:  //' >> matrix.txt; done; done
  PGPASSWORD=labpass psql -w "host=localhost port=6022 user=web dbname=web" -tAc "select 1" 2>&1 | tail -1 | sed -E 's/^psql.*FATAL:  //' > nomatch.txt
  printf '%s\n' 'local   all   learner   trust' 'host    all   all   127.0.0.1/32   reject' 'host    sameuser  +clients  127.0.0.1/32   scram-sha-256' > p/pg_hba.conf
  pg_ctl -D p reload > /dev/null
  until [ "$(psql -w -tAc "select auth_method from pg_hba_file_rules where rule_number = 2")" = "reject" ]; do sleep 1; done
  PGPASSWORD=labpass psql -w "host=127.0.0.1 port=6022 user=web dbname=web" -tAc "select 1" 2>&1 | tail -1 | sed -E 's/^psql.*FATAL:  //' > ordered.txt
checks:
  - name: "three records as the server reads them"
    run: cd /home/learner/lab/hb-matrix && test -s rules.txt && cat rules.txt
    expect: |
      1|local|all|learner|trust
      2|host|sameuser|+clients|scram-sha-256
      3|host|all|all|reject
  - name: "two roles, two databases, one rule"
    run: cd /home/learner/lab/hb-matrix && test -s matrix.txt && cat matrix.txt
    expect: |
      web web connected
      web other pg_hba.conf rejects connection for host "127.0.0.1", user "web", database "other", no encryption
      tenant web pg_hba.conf rejects connection for host "127.0.0.1", user "tenant", database "web", no encryption
      tenant other pg_hba.conf rejects connection for host "127.0.0.1", user "tenant", database "other", no encryption
  - name: "the same name, the other address"
    run: cd /home/learner/lab/hb-matrix && test -s nomatch.txt && cat nomatch.txt
    expect: |
      no pg_hba.conf entry for host "::1", user "web", database "web", no encryption
  - name: "and the record that is now never read"
    run: cd /home/learner/lab/hb-matrix && test -s ordered.txt && cat ordered.txt
    expect: |
      pg_hba.conf rejects connection for host "127.0.0.1", user "web", database "web", no encryption
```

```task
id: hb-gates
title: Four refusals in the order the server checks them
folder: /home/learner/lab/hb-gates
timeout: 300
setup: |
  mkdir -p /home/learner/lab/hb-gates
  rm -f /home/learner/lab/hb-gates/login.txt /home/learner/lab/hb-gates/limit.txt /home/learner/lab/hb-gates/connect.txt /home/learner/lab/hb-gates/dbconn.txt
goal: |
  Build a cluster on port 6023 whose authentication file trusts every role over the socket, with a role app that can log in and a database locked created with connections not allowed. Then take four readings of the same connection attempt, as the role app to the database locked over the socket, changing one thing before each so that a different gate is the one that reports. Strip the psql prefix from every refusal.

  Produce four files:

  1. `login.txt` -- the refusal while the role cannot log in and the database is also not accepting connections, which proves which of the two is checked first
  2. `limit.txt` -- the refusal after the role may log in again and has a connection limit of zero, with the database still not accepting connections
  3. `connect.txt` -- both lines of the refusal after the limit is removed and the database is allowed connections again but the connect privilege has been revoked from everybody, which is the only refusal of the four with a second line
  4. `dbconn.txt` -- the refusal after the role is granted connect and the database is given a connection limit of zero
hints:
  - 'Create the database first and then alter it, or pass the clause to create database, either works.'
  - 'A refusal with two lines needs both, so strip the prefix with sed rather than taking only the last line.'
  - 'Revoking connect from public is what takes the privilege away from a role that was never granted it directly.'
  - 'Set each limit back to minus one before changing the next thing, or two gates will be wrong at once and the earlier one will keep reporting.'
solution: |
  cd /home/learner/lab/hb-gates
  rm -f login.txt limit.txt connect.txt dbconn.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "port = 6023" "listen_addresses = ''" "unix_socket_directories = '/home/learner/lab/hb-gates'" "log_line_prefix = ''" >> p/postgresql.conf
  printf '%s\n' 'local   all   all   trust' > p/pg_hba.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/hb-gates
  export PGPORT=6023
  export PGDATABASE=postgres
  psql -w -c "create role app login" > /dev/null
  psql -w -c "create database locked allow_connections false" > /dev/null
  psql -w -c "alter role app nologin" > /dev/null
  psql -w -U app -d locked -tAc "select 1" 2>&1 | sed -E 's/^psql.*FATAL:  //' > login.txt
  psql -w -c "alter role app login" > /dev/null
  psql -w -c "alter role app connection limit 0" > /dev/null
  psql -w -U app -d locked -tAc "select 1" 2>&1 | sed -E 's/^psql.*FATAL:  //' > limit.txt
  psql -w -c "alter role app connection limit -1" > /dev/null
  psql -w -c "alter database locked allow_connections true" > /dev/null
  psql -w -c "revoke connect on database locked from public" > /dev/null
  psql -w -U app -d locked -tAc "select 1" 2>&1 | sed -E 's/^psql.*FATAL:  //' > connect.txt
  psql -w -c "grant connect on database locked to app" > /dev/null
  psql -w -c "alter database locked connection limit 0" > /dev/null
  psql -w -U app -d locked -tAc "select 1" 2>&1 | sed -E 's/^psql.*FATAL:  //' > dbconn.txt
checks:
  - name: "the role attribute beats the database flag"
    run: cd /home/learner/lab/hb-gates && test -s login.txt && cat login.txt
    expect: |
      role "app" is not permitted to log in
  - name: "and so does the role connection limit"
    run: cd /home/learner/lab/hb-gates && test -s limit.txt && cat limit.txt
    expect: |
      too many connections for role "app"
  - name: "the only one with a detail line"
    run: cd /home/learner/lab/hb-gates && test -s connect.txt && cat connect.txt
    expect: |
      permission denied for database "locked"
      DETAIL:  User does not have CONNECT privilege.
  - name: "and the last gate of the four"
    run: cd /home/learner/lab/hb-gates && test -s dbconn.txt && cat dbconn.txt
    expect: |
      too many connections for database "locked"
```

```task
id: hb-badline
title: A line that will not parse, and an account that carries its own address
folder: /home/learner/lab/hb-badline
timeout: 300
setup: |
  mkdir -p /home/learner/lab/hb-badline
  rm -f /home/learner/lab/hb-badline/error.txt /home/learner/lab/hb-badline/inforce.txt /home/learner/lab/hb-badline/fixed.txt /home/learner/lab/hb-badline/mysqlhost.txt
goal: |
  Build a cluster on port 6024 whose authentication file trusts every role over the socket and has a role reader that can log in. Reload a file whose second record names a method the server does not know, and measure what is in force while it is there. Then do the MySQL half on the course server on port 3306.

  Produce four files:

  1. `error.txt` -- the rows of pg_hba_file_rules after the failed reload, one line each, with the line number, the word null where there is no rule number, and the error column, separated by pipes
  2. `inforce.txt` -- the name the role reader reports from a connection made while the bad file is on disk, which is one word and proves the old rules are still being used
  3. `fixed.txt` -- after writing a file whose second record rejects the role reader over the socket and reloading, the refusal it gets, with the psql prefix stripped
  4. `mysqlhost.txt` -- two lines from two MySQL accounts whose user part is hbt1 and whose host parts are the literal loopback address and the name localhost, each the row that was matched and the account the client asked for, separated by a tab, the first connecting through the address and the second through the name
hints:
  - 'A row for a line that did not parse has a null rule number, so coalesce it to the word null to make it print.'
  - 'Give the two MySQL accounts different passwords, or you will not be able to tell which row answered.'
  - 'The two functions that answer the MySQL question are current_user and user.'
  - 'Drop both MySQL accounts at the end so the task can be run again.'
solution: |
  cd /home/learner/lab/hb-badline
  rm -f error.txt inforce.txt fixed.txt mysqlhost.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "port = 6024" "listen_addresses = ''" "unix_socket_directories = '/home/learner/lab/hb-badline'" "log_line_prefix = ''" >> p/postgresql.conf
  printf '%s\n' 'local   all   all   trust' > p/pg_hba.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/hb-badline
  export PGPORT=6024
  export PGDATABASE=postgres
  psql -w -c "create role reader login" > /dev/null
  printf '%s\n' 'local   all   learner   trust' 'local   all   all   nosuchmethod' > p/pg_hba.conf
  pg_ctl -D p reload > /dev/null
  until [ "$(psql -w -tAc "select count(*) from pg_hba_file_rules")" = "2" ]; do sleep 1; done
  psql -w -tAc "select line_number, coalesce(rule_number::text, 'null'), coalesce(error, '') from pg_hba_file_rules order by line_number" > error.txt
  psql -w -U reader -tAc "select current_user" > inforce.txt
  printf '%s\n' 'local   all   learner   trust' 'local   all   reader   reject' 'local   all   all   trust' > p/pg_hba.conf
  pg_ctl -D p reload > /dev/null
  until [ "$(psql -w -tAc "select count(*) from pg_hba_file_rules")" = "3" ]; do sleep 1; done
  psql -w -U reader -tAc "select 1" 2>&1 | tail -1 | sed -E 's/^psql.*FATAL:  //' > fixed.txt
  mysql learner -e "drop user if exists hbt1@'127.0.0.1'"
  mysql learner -e "drop user if exists hbt1@localhost"
  mysql learner -e "create user hbt1@'127.0.0.1' identified by 'labpass'"
  mysql learner -e "create user hbt1@localhost identified by 'labpass2'"
  MYSQL_PWD=labpass mysql -NB -h 127.0.0.1 -u hbt1 -e "select current_user(), user()" > mysqlhost.txt
  MYSQL_PWD=labpass2 mysql -NB -h localhost -u hbt1 -e "select current_user(), user()" >> mysqlhost.txt
  mysql learner -e "drop user hbt1@'127.0.0.1'"
  mysql learner -e "drop user hbt1@localhost"
checks:
  - name: "a line with no rule number"
    run: cd /home/learner/lab/hb-badline && test -s error.txt && cat error.txt
    expect: |
      1|1|
      2|null|invalid authentication method "nosuchmethod"
  - name: "what is in force while it is there"
    run: cd /home/learner/lab/hb-badline && test -s inforce.txt && cat inforce.txt
    expect: |
      reader
  - name: "and after a reload that worked"
    run: cd /home/learner/lab/hb-badline && test -s fixed.txt && cat fixed.txt
    expect: |
      pg_hba.conf rejects connection for host "[local]", user "reader", database "postgres", no encryption
  - name: "the row that matched and the account that asked"
    run: cd /home/learner/lab/hb-badline && test -s mysqlhost.txt && cat mysqlhost.txt
    expect: |
      hbt1@127.0.0.1	hbt1@localhost
      hbt1@localhost	hbt1@localhost
```
