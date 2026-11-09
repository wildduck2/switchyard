---
id: when-authentication-fails
title: "When authentication fails"
summary: "The log lines and the client sentences for every way a connection can be refused, which of the two ends wrote each one, and how to find the record that matched."
minutes: 45
objectives:
  - "Name the five lines a successful connection can write, and the setting that selects each one."
  - "Read a failure's DETAIL line and say which record in which file matched the connection."
  - "Tell a failure before authentication from one during it and one after it, by which lines are in the log."
  - "Name the four failures that leave nothing in the server log at all, and say why."
  - "Find the five digit code for a refusal, and read the same failures on a MySQL server and on a SQLite file."
---

The seven lessons before this one wrote records and watched them work. This one is about the other half of the job, which is the morning when they do not work, and somebody has to say why. That turns out to be a skill of its own, because a refused connection produces two sentences that are written by different programs, say different things, and are addressed to different people. The client gets a short one that is deliberately vague. The server writes a longer one into its log that names the role, the database, the file and the line number. Almost every authentication problem is solved by reading the second one, and almost every hour wasted on an authentication problem is spent staring at the first.

There is a third case that catches people, which is the failure that writes nothing at all, because the client gave up before it ever spoke to the server. A log with nothing in it is not evidence that the connection never arrived. It is sometimes evidence that the client never sent it.

The lab cluster is on port 5701 in a directory of its own, with an empty logging prefix so that every line quoted here is exactly the line the server wrote, with no timestamp and no process id in front of it. Four roles exist on it, each broken in one way. `app` is ordinary and has a password. `nolog` has a password and no login attribute. `exp` has a password that expired in 2020. `nopw` may log in and has no password at all. There is also a database called `shut` that has been told to accept no connections. Every one of those is a separate failure with a separate sentence, and the roles themselves are a matter for the module on [[roles-and-security]].

## The settings that decide what gets written

Six settings between them decide how much a connection writes. Only one of them is specific to connections.

```console runnable
$ psql -w -c "select name, setting, boot_val, context from pg_settings where name in ('log_connections','log_disconnections','log_hostname','log_error_verbosity','log_min_messages','log_min_error_statement') order by name"
          name           |    setting     | boot_val |      context      
-------------------------+----------------+----------+-------------------
 log_connections         | authentication |          | superuser-backend
 log_disconnections      | off            | off      | superuser-backend
 log_error_verbosity     | default        | default  | superuser
 log_hostname            | off            | off      | sighup
 log_min_error_statement | error          | error    | superuser
 log_min_messages        | warning        | warning  | superuser
(6 rows)
```

The important one is the first. In this version `log_connections` is not a boolean. It is a list of aspects, each naming one of the lines the server can write while a connection is being set up, and the reset script has already set it to one of them. The other five are general logging settings from the module on [[configuration]] that happen to govern what a failure looks like. Note the contexts, because they decide who can change what. Five of the six are `superuser` or `superuser-backend`, which means a superuser can change them in their own session or in the configuration file, and only `log_hostname` is `sighup`, so that one takes a reload and applies to the whole server. Note the empty boot value for the first, too, which is a cluster that logs nothing at all about its connections until somebody sets it.

The difference between a list and an enumeration is visible in the catalog.

```console runnable
$ psql -w -c "select name, vartype, enumvals from pg_settings where name in ('log_connections','log_error_verbosity') order by name"
        name         | vartype |        enumvals         
---------------------+---------+-------------------------
 log_connections     | string  | 
 log_error_verbosity | enum    | {terse,default,verbose}
(2 rows)
```

`log_error_verbosity` is an enum with its three values printed, so the server will tell you what it accepts. `log_connections` is a string with no values listed, which is the type a list setting has, and the way to find out what goes in it is to put something wrong in and read the complaint.

```console runnable
$ psql -w -c "alter system set log_connections = 'nonsense'" 2>&1 | head -2
ERROR:  invalid value for parameter "log_connections": "nonsense"
DETAIL:  Invalid option "nonsense".
```

The error names the parameter and then the one word it could not understand, and the useful part is that wording. An invalid option, not an invalid value, means the server was reading the string as a list of options and this was not one of them. The five it accepts are `receipt`, `authentication`, `authorization`, `setup_durations` and `all`. Nothing was changed, because a rejected value is not applied.

```console runnable
$ psql -w -tAq -c "show log_connections"
authentication
```

The setting still holds what the reset script gave it. That one aspect, `authentication`, is the single most useful of the five, and the next section builds up to it by taking them one at a time.

## The five lines of one connection

Start with a connection that works, and the aspect that is already on.

```console runnable
$ PGPASSWORD=labpass psql -w "user=app dbname=postgres" -tAq -c "select 1"
1
```

```console runnable
$ tail -1 pg.log
LOG:  connection authenticated: identity="app" method=scram-sha-256 (/home/learner/lab/wn/pg/pg_hba.conf:2)
```

That is the line to know by heart. It names three things. The identity the client proved, which is `identity="app"` because scram proves a name that the server then compares against the role. The method that proved it. And the file and the line number of the record that chose that method, which is the only place in either program where the record that matched is written down. A deployment with four hundred records in an included directory finds the one that decided this connection by reading that parenthesis.

A failure of the password is the same connection with the last step refused.

```console runnable
$ PGPASSWORD=wrongpass psql -w "user=app dbname=postgres" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: connection to server on socket "/home/learner/lab/wn/.s.PGSQL.5701" failed: 
FATAL:  password authentication failed for user "app"
```

```console runnable
$ tail -2 pg.log
FATAL:  password authentication failed for user "app"
DETAIL:  Connection matched file "/home/learner/lab/wn/pg/pg_hba.conf" line 2: "local all all scram-sha-256"
```

Two sentences, and they are not the same sentence. The client was told that password authentication failed for a user, which is all it is told, on purpose, because anything more specific would help somebody who is guessing. The server wrote the same sentence and then a DETAIL line naming the file, the line number and the text of the record that matched. The DETAIL never goes to the client. It only goes to the log.

Now the aspects one at a time. Each of these sets the aspect, reloads, waits for the new value to be in force and then makes one connection.

```console runnable
$ psql -w -q -c "alter system set log_connections = 'receipt'" > /dev/null; pg_ctl -D pg reload > /dev/null; until [ "$(psql -w -tAq -c 'show log_connections')" = "receipt" ]; do sleep 0.1; done; PGPASSWORD=labpass psql -w "user=app dbname=postgres" -tAq -c "select 1" > /dev/null; sleep 0.3; tail -1 pg.log
LOG:  connection received: host=[local]
```

`receipt` is written when the operating system hands the postmaster a socket, before anything at all is known about who is calling. The address is `[local]` for a Unix socket connection and a real address and port for a TCP one. This is the line that tells you a connection physically arrived.

```console runnable
$ psql -w -q -c "alter system set log_connections = 'authorization'" > /dev/null; pg_ctl -D pg reload > /dev/null; until [ "$(psql -w -tAq -c 'show log_connections')" = "authorization" ]; do sleep 0.1; done; PGPASSWORD=labpass psql -w "user=app dbname=postgres" -tAq -c "select 1" > /dev/null; sleep 0.3; tail -1 pg.log
LOG:  connection authorized: user=app database=postgres application_name=psql
```

`authorization` is written after the role, the database and the connection limits have all been checked, and it names the application. This is the line that means the session is open and the client is about to be able to run a statement. Note what it does not say, which is anything about how the client proved who it was.

```console runnable
$ psql -w -q -c "alter system set log_connections = 'setup_durations'" > /dev/null; pg_ctl -D pg reload > /dev/null; until [ "$(psql -w -tAq -c 'show log_connections')" = "setup_durations" ]; do sleep 0.1; done; PGPASSWORD=labpass psql -w "user=app dbname=postgres" -tAq -c "select 1" > /dev/null; sleep 0.3; tail -1 pg.log | sed -E 's/total=[0-9.]+ ms, fork=[0-9.]+ ms, authentication=[0-9.]+ ms/total=... fork=... authentication=.../'
LOG:  connection ready: setup total=... fork=... authentication=...
```

`setup_durations` is the one aspect that is about performance rather than identity, and the timings are different on every connection, so they are masked here. A fork measured in whole milliseconds on a cluster whose clients connect for one query each is worth knowing about, and is the argument for a pooler.

All of them at once, with disconnections added, gives the complete picture of one session.

```console runnable
$ psql -w -q -c "alter system set log_connections = 'all'" > /dev/null; psql -w -q -c "alter system set log_disconnections = on" > /dev/null; pg_ctl -D pg reload > /dev/null; until [ "$(psql -w -tAq -c 'show log_connections')" = "all" ]; do sleep 0.1; done; echo "every aspect, and disconnections too"
every aspect, and disconnections too
```

```console runnable
$ PGPASSWORD=labpass psql -w "user=app dbname=postgres" -tAq -c "select 1" > /dev/null; sleep 0.3; tail -5 pg.log | sed -E 's/total=[0-9.]+ ms, fork=[0-9.]+ ms, authentication=[0-9.]+ ms/total=... fork=... authentication=.../; s/session time: [0-9:.]+/session time: .../'
LOG:  connection received: host=[local]
LOG:  connection authenticated: identity="app" method=scram-sha-256 (/home/learner/lab/wn/pg/pg_hba.conf:2)
LOG:  connection authorized: user=app database=postgres application_name=psql
LOG:  connection ready: setup total=... fork=... authentication=...
LOG:  disconnection: session time: ... user=app database=postgres host=[local]
```

Five lines for one `select 1`. Received, authenticated, authorized, ready, and then the disconnection with the session time. That is what `all` costs, and on a cluster where every web request opens a connection it is a great deal of log for very little information. The reason `authentication` is the aspect to leave on is that it is the only one of the four that says something no other line says, which is which record matched.

Back to the one aspect for the rest of the lesson.

```console runnable
$ psql -w -q -c "alter system set log_connections = 'authentication'" > /dev/null; psql -w -q -c "alter system set log_disconnections = off" > /dev/null; pg_ctl -D pg reload > /dev/null; until [ "$(psql -w -tAq -c 'show log_connections')" = "authentication" ]; do sleep 0.1; done; echo "one aspect, and the one that says whether authentication happened"
one aspect, and the one that says whether authentication happened
```

The wording of that line changes with the method, in a way that is easy to miss.

```console runnable
$ psql -w -tAq -c "select 1" > /dev/null; sleep 0.3; tail -1 pg.log
LOG:  connection authenticated: user="learner" method=trust (/home/learner/lab/wn/pg/pg_hba.conf:1)
```

```console runnable
$ PGPASSWORD=labpass psql -w "user=app dbname=postgres" -tAq -c "select 1" > /dev/null; sleep 0.3; tail -1 pg.log
LOG:  connection authenticated: identity="app" method=scram-sha-256 (/home/learner/lab/wn/pg/pg_hba.conf:2)
```

A trust record reports `user="learner"`, and a scram record reports `identity="app"`. The difference is real. Trust proves nothing, so there is no identity to report and the server prints the role name that was asked for. Scram proves a name, so the server prints the name that was proved, which for scram happens to be the same string. For the methods of the previous lessons it is not the same string at all, and the identity is a certificate subject or a directory entry name, which is what made that line the most useful one in those lessons too.

## The two failures before any password

Every failure in this lesson falls into one of three groups, and the group is visible in the log by which lines are present. The first group is the failures that happen before the server has looked at a credential, because no record matched or the record that matched said no. Those write no authenticated line, because nothing was authenticated.

Take the loopback records out of the file and reload it.

```console runnable
$ printf '%s\n' 'local all learner trust' 'local all all scram-sha-256' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; until [ "$(psql -w -tAq -c 'select count(*) from pg_hba_file_rules')" = "2" ]; do sleep 0.1; done; echo "two records, and nothing for the loopback address"
two records, and nothing for the loopback address
```

```console runnable
$ PGPASSWORD=labpass psql -w "host=127.0.0.1 user=app dbname=postgres" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: connection to server at "127.0.0.1", port 5701 failed: FATAL:  no pg_hba.conf 
entry for host "127.0.0.1", user "app", database "postgres", no encryption
```

```console runnable
$ tail -1 pg.log
FATAL:  no pg_hba.conf entry for host "127.0.0.1", user "app", database "postgres", no encryption
```

The client and the server got the same sentence this time, which is unusual and happens because there is nothing more to say. No record matched. The sentence names all four things that are compared against a record, which are the connection type, the address, the role and the database, and ends with the state of encryption, because `hostssl` and `hostnossl` compare that too. The reason this error sends people in circles is that it looks like a problem with the role or the password, and it is neither. It is a statement that the file has no line covering this combination at all.

The other failure of this group is a record that matched and refused.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all app 127.0.0.1/32 reject' 'local all all scram-sha-256' 'host all all 127.0.0.1/32 scram-sha-256' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; until [ "$(psql -w -tAq -c 'select count(*) from pg_hba_file_rules')" = "4" ]; do sleep 0.1; done; psql -w -tAq -c "select rule_number || ' ' || type || ' ' || user_name::text || ' ' || auth_method from pg_hba_file_rules order by rule_number"
1 local {learner} trust
2 host {app} reject
3 local {all} scram-sha-256
4 host {all} scram-sha-256
```

The record is second in the file, which matters, because the file is first match wins and a reject line below the scram line would never be reached.

```console runnable
$ PGPASSWORD=labpass psql -w "host=127.0.0.1 user=app dbname=postgres" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: connection to server at "127.0.0.1", port 5701 failed: FATAL:  pg_hba.conf 
rejects connection for host "127.0.0.1", user "app", database "postgres", no encryption
```

```console runnable
$ tail -1 pg.log
FATAL:  pg_hba.conf rejects connection for host "127.0.0.1", user "app", database "postgres", no encryption
```

The wording is different in exactly one phrase. The first said there was no entry. This one says the file rejects the connection, which means a line was found, read and acted on. Those two sentences are the difference between a file that is missing a record and a file that contains one you did not expect, and they are the fastest diagnosis in the lesson, because they tell you whether to add a line or to go looking for one.

Put the file back the way the cluster needs it.

```console runnable
$ printf '%s\n' 'local all learner trust' 'local all all scram-sha-256' 'host all all 127.0.0.1/32 scram-sha-256' 'host all all ::1/128 scram-sha-256' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; until [ "$(psql -w -tAq -c 'select count(*) from pg_hba_file_rules')" = "4" ]; do sleep 0.1; done; echo "back to four records with nothing rejected"
back to four records with nothing rejected
```

## The reason line, and the record that matched

The second group is the failures during authentication, where a record matched, the server asked for a credential and then refused. All of them give the client the same single sentence, and all of them put the record that matched in the log. What distinguishes them is a line that the server writes above the record, saying what was actually wrong.

Start with the one that has no such line.

```console runnable
$ PGPASSWORD=wrongpass psql -w "user=app dbname=postgres" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: connection to server on socket "/home/learner/lab/wn/.s.PGSQL.5701" failed: 
FATAL:  password authentication failed for user "app"
```

```console runnable
$ tail -2 pg.log
FATAL:  password authentication failed for user "app"
DETAIL:  Connection matched file "/home/learner/lab/wn/pg/pg_hba.conf" line 2: "local all all scram-sha-256"
```

A wrong password gets a DETAIL with the record and nothing else. The server will not say that the password was wrong, because it has already said so, and will not say anything about the role, because the role is fine.

Now a role that does not exist.

```console runnable
$ PGPASSWORD=labpass psql -w "user=nosuch dbname=postgres" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: connection to server on socket "/home/learner/lab/wn/.s.PGSQL.5701" failed: 
FATAL:  password authentication failed for user "nosuch"
```

```console runnable
$ tail -3 pg.log
FATAL:  password authentication failed for user "nosuch"
DETAIL:  Role "nosuch" does not exist.
	Connection matched file "/home/learner/lab/wn/pg/pg_hba.conf" line 2: "local all all scram-sha-256"
```

The client sentence is identical. It says password authentication failed for a user that the server knows perfectly well does not exist, which is deliberate, because telling a stranger which role names are real is telling them where to aim. The log has the truth in a line above the record. Note the layout, which is one DETAIL with two lines in it, the second indented by a tab. The reason comes first and the record second.

Two more of the same shape.

```console runnable
$ PGPASSWORD=labpass psql -w "user=exp dbname=postgres" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: connection to server on socket "/home/learner/lab/wn/.s.PGSQL.5701" failed: 
FATAL:  password authentication failed for user "exp"
```

```console runnable
$ tail -3 pg.log
FATAL:  password authentication failed for user "exp"
DETAIL:  User "exp" has an expired password.
	Connection matched file "/home/learner/lab/wn/pg/pg_hba.conf" line 2: "local all all scram-sha-256"
```

```console runnable
$ PGPASSWORD=labpass psql -w "user=nopw dbname=postgres" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: connection to server on socket "/home/learner/lab/wn/.s.PGSQL.5701" failed: 
FATAL:  password authentication failed for user "nopw"
```

```console runnable
$ tail -3 pg.log
FATAL:  password authentication failed for user "nopw"
DETAIL:  User "nopw" has no password assigned.
	Connection matched file "/home/learner/lab/wn/pg/pg_hba.conf" line 2: "local all all scram-sha-256"
```

An expired password and a missing password each have their own sentence, and each is a property of the role rather than of anything the client sent. All three reasons are visible in the catalog, which is where to confirm them.

```console runnable
$ psql -w -c "select rolname, rolcanlogin, rolconnlimit, rolvaliduntil, rolpassword is not null as has_verifier from pg_authid where rolname in ('app','nolog','exp','nopw') order by rolname"
 rolname | rolcanlogin | rolconnlimit |     rolvaliduntil      | has_verifier 
---------+-------------+--------------+------------------------+--------------
 app     | t           |           -1 |                        | t
 exp     | t           |           -1 | 2020-01-01 00:00:00+00 | t
 nolog   | f           |           -1 |                        | t
 nopw    | t           |           -1 |                        | f
(4 rows)
```

Read that table against the three failures. `exp` has a verifier and a date in the past. `nopw` has no verifier, which is what the missing password sentence meant. `nolog` has a verifier and cannot log in, which is a failure of the third group and is next. The fourth column is a timestamp and the fifth is a boolean, because the verifier itself is not something to print, and whether there is one is the whole of what matters here.

## The failures after the name was proved

The third group is the one that confuses people the most, because authentication succeeded. The credential was right, the record was satisfied, and the connection was refused anyway for a reason that has nothing to do with identity. In the log these are obvious, because the authenticated line is there.

```console runnable
$ PGPASSWORD=labpass psql -w "user=nolog dbname=postgres" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: connection to server on socket "/home/learner/lab/wn/.s.PGSQL.5701" failed: 
FATAL:  role "nolog" is not permitted to log in
```

```console runnable
$ tail -2 pg.log
LOG:  connection authenticated: identity="nolog" method=scram-sha-256 (/home/learner/lab/wn/pg/pg_hba.conf:2)
FATAL:  role "nolog" is not permitted to log in
```

The role proved who it was and was then told it is not permitted to log in. There is no DETAIL and no record quoted, because the record did its job. The sentence is the whole of it.

Three more of the same shape.

```console runnable
$ PGPASSWORD=labpass psql -w "user=app dbname=nosuchdb" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: connection to server on socket "/home/learner/lab/wn/.s.PGSQL.5701" failed: 
FATAL:  database "nosuchdb" does not exist
```

```console runnable
$ tail -2 pg.log
LOG:  connection authenticated: identity="app" method=scram-sha-256 (/home/learner/lab/wn/pg/pg_hba.conf:2)
FATAL:  database "nosuchdb" does not exist
```

```console runnable
$ PGPASSWORD=labpass psql -w "user=app dbname=shut" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: connection to server on socket "/home/learner/lab/wn/.s.PGSQL.5701" failed: 
FATAL:  database "shut" is not currently accepting connections
```

```console runnable
$ tail -2 pg.log
LOG:  connection authenticated: identity="app" method=scram-sha-256 (/home/learner/lab/wn/pg/pg_hba.conf:2)
FATAL:  database "shut" is not currently accepting connections
```

A database that does not exist and a database that exists and is closed are different sentences, and the second one is worth recognising because it is how a cluster is drained before maintenance.

```console runnable
$ psql -w -c "select datname, datallowconn, datconnlimit from pg_database where datname in ('postgres','shut') order by datname"
 datname  | datallowconn | datconnlimit 
----------+--------------+--------------
 postgres | t            |           -1
 shut     | f            |           -1
(2 rows)
```

Two columns say it. The `datallowconn` column is the one the reset script set to false for the closed database, and `datconnlimit` is the other way a database can refuse, which is a count rather than a flag.

The same thing exists for a role, and zero is a legal value.

```console runnable
$ psql -w -q -c "alter role app connection limit 0" > /dev/null
```

```console runnable
$ PGPASSWORD=labpass psql -w "user=app dbname=postgres" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: connection to server on socket "/home/learner/lab/wn/.s.PGSQL.5701" failed: 
FATAL:  too many connections for role "app"
```

```console runnable
$ tail -2 pg.log
LOG:  connection authenticated: identity="app" method=scram-sha-256 (/home/learner/lab/wn/pg/pg_hba.conf:2)
FATAL:  too many connections for role "app"
```

A connection limit of zero on a role is the cleanest way to stop an application connecting without changing its password or touching the file, and the failure it produces says too many connections when the real number permitted is none. Put it back.

```console runnable
$ psql -w -q -c "alter role app connection limit -1" > /dev/null; psql -w -tAq -c "select rolconnlimit from pg_authid where rolname = 'app'"
-1
```

Everything in this section wrote the authenticated line first. That is the test. If a failure has an authenticated line above it, the file and the credential are both fine, and the problem is the role, the database or a limit. If it has no authenticated line, the problem is the file or the credential. Reading one line decides which half of the system to go and look at.

## The five digit code behind the sentence

Every message the server produces carries a five character code from the SQL standard, and the sentences in this lesson are no exception. The codes are not printed by default. One setting adds them.

```console runnable
$ psql -w -q -c "alter system set log_error_verbosity = 'verbose'" > /dev/null; pg_ctl -D pg reload > /dev/null; until [ "$(psql -w -tAq -c 'show log_error_verbosity')" = "verbose" ]; do sleep 0.1; done; echo "verbose"
verbose
```

Now the same five failures again, reading only the lines that changed.

```console runnable
$ PGPASSWORD=wrongpass psql -w "user=app dbname=postgres" -tAq -c "select 1" > /dev/null 2>&1; sleep 0.3; tail -3 pg.log
FATAL:  28P01: password authentication failed for user "app"
DETAIL:  Connection matched file "/home/learner/lab/wn/pg/pg_hba.conf" line 2: "local all all scram-sha-256"
LOCATION:  auth_failed, auth.c:317
```

Three things were added. The code `28P01` sits between the level and the sentence, the DETAIL is unchanged, and there is a LOCATION line naming the function and the file and line in the server's own source that produced the message. That last line is for somebody reading the source, and the first is for somebody writing a monitor, because a code is a stable thing to match on and a sentence is not.

```console runnable
$ PGPASSWORD=labpass psql -w "user=nolog dbname=postgres" -tAq -c "select 1" > /dev/null 2>&1; sleep 0.3; tail -2 pg.log | head -1
FATAL:  28000: role "nolog" is not permitted to log in
```

```console runnable
$ PGPASSWORD=labpass psql -w "user=app dbname=nosuchdb" -tAq -c "select 1" > /dev/null 2>&1; sleep 0.3; tail -2 pg.log | head -1
FATAL:  3D000: database "nosuchdb" does not exist
```

```console runnable
$ PGPASSWORD=labpass psql -w "user=app dbname=shut" -tAq -c "select 1" > /dev/null 2>&1; sleep 0.3; tail -2 pg.log | head -1
FATAL:  55000: database "shut" is not currently accepting connections
```

```console runnable
$ psql -w -q -c "alter role app connection limit 0" > /dev/null; PGPASSWORD=labpass psql -w "user=app dbname=postgres" -tAq -c "select 1" > /dev/null 2>&1; sleep 0.3; tail -2 pg.log | head -1
FATAL:  53300: too many connections for role "app"
```

Five failures and five distinct codes. The first is `28P01`, the invalid password class, and the three failures earlier in the lesson that produced that identical sentence produced it from the same place, which is the mechanical reason a wrong password and a nonexistent role look the same to the client. Not permitted to log in is `28000`, which is the general invalid authorization class. A missing database is `3D000`. A database not accepting connections is `55000`, which is the object not in prerequisite state class, and is worth noting because it is not an authentication code at all. Too many connections is `53300`, which is in the insufficient resources class with the out of memory and disk full codes, and is the honest place for it.

The setting goes the other way too.

```console runnable
$ psql -w -q -c "alter role app connection limit -1" > /dev/null; psql -w -q -c "alter system set log_error_verbosity = 'terse'" > /dev/null; pg_ctl -D pg reload > /dev/null; until [ "$(psql -w -tAq -c 'show log_error_verbosity')" = "terse" ]; do sleep 0.1; done; echo "terse"
terse
```

```console runnable
$ PGPASSWORD=wrongpass psql -w "user=app dbname=postgres" -tAq -c "select 1" > /dev/null 2>&1; sleep 0.3; tail -2 pg.log
LOG:  connection authenticated: user="learner" method=trust (/home/learner/lab/wn/pg/pg_hba.conf:1)
FATAL:  password authentication failed for user "app"
```

Terse drops the DETAIL entirely, which means it drops the record that matched, which means it drops the one thing worth having. It exists for a server whose log is being read by a machine that wants one line per event. Setting it on a cluster whose authentication you are about to debug is the wrong move, and this is the place to say so plainly.

```console runnable
$ psql -w -q -c "alter system set log_error_verbosity = 'default'" > /dev/null; pg_ctl -D pg reload > /dev/null; until [ "$(psql -w -tAq -c 'show log_error_verbosity')" = "default" ]; do sleep 0.1; done; echo "default"
default
```

```console runnable
$ tail -1 pg.log
LOG:  connection authenticated: user="learner" method=trust (/home/learner/lab/wn/pg/pg_hba.conf:1)
```

Default is the value to leave it at. Verbose is what to set for an hour while a monitor is being written, and terse is for a log pipeline that has its own structure.

## The failures that never reach the server

Everything so far was refused by the server. The fourth group is refused by the client library, before a connection exists, and the distinguishing feature is that the server log says nothing whatever about them. This is the group that wastes the most time, because an empty log is read as evidence that the connection never arrived, and the conclusion drawn is that something is wrong with the network.

```console runnable
$ psql -w "host=127.0.0.1 port=5999 user=app dbname=postgres connect_timeout=5" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: connection to server at "127.0.0.1", port 5999 failed: Connection refused
	Is the server running on that host and accepting TCP/IP connections?
```

Nothing was listening on that port. The message is from the operating system, relayed by the client library, with the library's own guess added underneath. There is no server to have logged anything.

```console runnable
$ psql -w "host=nosuchhost.invalid user=app dbname=postgres connect_timeout=5" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: could not translate host name "nosuchhost.invalid" to address: Name or service 
not known
```

A name that does not resolve fails earlier still, in the resolver, and the port is never reached.

```console runnable
$ psql -w "host=127.0.0.1 user=app dbname=postgres" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: connection to server at "127.0.0.1", port 5701 failed: fe_sendauth: no 
password supplied
```

This is the third one and the one that looks the most like an authentication failure. The server asked for a password, the client had none to give, and the client library refused rather than sending an empty one. The sentence names a function in the library, which is the signature of a client side refusal. An administrator reading this and going to look at the server's log finds the line from several commands ago and nothing newer.

```console runnable
$ tail -1 pg.log
LOG:  connection authenticated: user="learner" method=trust (/home/learner/lab/wn/pg/pg_hba.conf:1)
```

That is the same line the successful connection in an earlier section wrote. Three failed attempts, and the last thing the server has to say is older than all of them. The rule is simple enough to state in one sentence. If the client error names a function or a system call, the failure is the client's. If it begins with FATAL, the server wrote it and the log has more.

## Which line, and which database

Two queries answer most of the questions this lesson raises, and both read catalog views rather than guessing. The first turns a line number from a log message back into the record it names.

```console runnable
$ psql -w -c "select rule_number, file_name, line_number, type, database, user_name, auth_method from pg_hba_file_rules where line_number = 2"
 rule_number |              file_name              | line_number | type  | database | user_name |  auth_method  
-------------+-------------------------------------+-------------+-------+----------+-----------+---------------
           2 | /home/learner/lab/wn/pg/pg_hba.conf |           2 | local | {all}    | {all}     | scram-sha-256
(1 row)
```

That is the loop to close. A DETAIL line gives a file and a line number. This query gives the record, parsed, as the server understood it, which is not always what the file appears to say. The view was covered in the first lesson of this module, and it is restricted to a superuser or a role granted read of the settings, so a session that cannot read it is a session that was not going to be debugging this anyway.

The second is the one to run before believing that a database problem is an authentication problem.

```console runnable
$ psql -w -c "select datname, datallowconn, datconnlimit from pg_database where datname = 'postgres'"
 datname  | datallowconn | datconnlimit 
----------+--------------+--------------
 postgres | t            |           -1
(1 row)
```

Both of those are in the module on [[monitoring]] as well, from the other direction.

## The name instead of the address

One setting changes what the received line says about where the connection came from.

```console runnable
$ psql -w -q -c "alter system set log_hostname = on" > /dev/null; psql -w -q -c "alter system set log_connections = 'receipt'" > /dev/null; pg_ctl -D pg reload > /dev/null; until [ "$(psql -w -tAq -c 'show log_hostname')" = "on" ]; do sleep 0.1; done; PGPASSWORD=labpass psql -w "host=127.0.0.1 user=app dbname=postgres" -tAq -c "select 1" > /dev/null; sleep 0.3; tail -1 pg.log | sed -E 's/port=[0-9]+/port=<port>/'
LOG:  connection received: host=localhost port=<port>
```

The address became a name, because the server did a reverse lookup. That is a lookup per connection, against whatever resolver the machine has, in the path of every new session, which is why the setting is off by default and why turning it on is a thing to do deliberately on a cluster with a known small number of clients. The port is masked here because it is a new ephemeral port every time.

```console runnable
$ psql -w -q -c "alter system set log_hostname = off" > /dev/null; psql -w -q -c "alter system set log_connections = 'authentication'" > /dev/null; pg_ctl -D pg reload > /dev/null; until [ "$(psql -w -tAq -c 'show log_hostname')" = "off" ]; do sleep 0.1; done; echo "off again"
off again
```

## Only the failures

A cluster whose log is mostly successful connections can be told to write only the refusals.

```console runnable
$ psql -w -q -c "alter system set log_min_messages = 'fatal'" > /dev/null; pg_ctl -D pg reload > /dev/null; until [ "$(psql -w -tAq -c 'show log_min_messages')" = "fatal" ]; do sleep 0.1; done; PGPASSWORD=labpass psql -w "user=app dbname=postgres" -tAq -c "select 1" > /dev/null; PGPASSWORD=wrongpass psql -w "user=app dbname=postgres" -tAq -c "select 1" > /dev/null 2>&1; sleep 0.3; tail -2 pg.log
FATAL:  password authentication failed for user "app"
DETAIL:  Connection matched file "/home/learner/lab/wn/pg/pg_hba.conf" line 2: "local all all scram-sha-256"
```

Two connections were made, one good and one bad, and only the bad one is in the log. `fatal` is the level above `error`, and a refused connection is reported at FATAL because it ends the session. The DETAIL came along with it, because a DETAIL is part of the message it belongs to rather than a message of its own with a level.

This is a sharp instrument. It also suppresses every warning and every log line the server writes about anything else, which includes the checkpoint lines and the autovacuum lines and the line saying the configuration file was reloaded. Put it back.

```console runnable
$ psql -w -q -c "alter system set log_min_messages = 'warning'" > /dev/null; pg_ctl -D pg reload > /dev/null; until [ "$(psql -w -tAq -c 'show log_min_messages')" = "warning" ]; do sleep 0.1; done; echo "warning"
warning
```

## What a client may ask for in the startup packet

A client can send settings in the packet that opens the connection, which raises an obvious question about a logging setting whose context is `superuser-backend`.

```console runnable
$ PGPASSWORD=labpass PGOPTIONS="-c log_connections=receipt" psql -w "user=app dbname=postgres" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: connection to server on socket "/home/learner/lab/wn/.s.PGSQL.5701" failed: 
FATAL:  permission denied to set parameter "log_connections"
```

Refused, and the connection with it. That is what the context means. The setting may be changed by a superuser in the configuration file or in their own session, and a non-superuser asking for it in the startup packet does not get a weaker outcome or a silent refusal, it gets no connection at all.

```console runnable
$ PGOPTIONS="-c log_connections=receipt" psql -w -tAq -c "show log_connections"
receipt
```

The same request from a superuser is accepted. A role that can set this can also turn it off for its own sessions, which is worth knowing when a log is unexpectedly missing lines for one application.

## When the slots run out

The last Postgres failure is the one that has nothing to do with the client at all, and the one most likely to arrive at three in the morning. A cluster has a fixed number of connection slots, and some of them are held back.

```console runnable
$ psql -w -tAq -c "select current_setting('max_connections'), current_setting('superuser_reserved_connections'), current_setting('reserved_connections')"
100|3|0
```

A hundred slots, three reserved for superusers and none reserved for the other kind. The reservation is the part worth understanding, because it is what lets an administrator get in to fix a cluster that is full. Demonstrating it on a cluster of a hundred slots would take a hundred connections, so here is a second cluster with five.

```console runnable
$ initdb -D pg2 -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1 && printf '%s\n' "port = 5702" "unix_socket_directories = '/home/learner/lab/wn'" "log_line_prefix = ''" "autovacuum = off" "max_connections = 5" "log_connections = 'authentication'" >> pg2/postgresql.conf && printf '%s\n' 'local all learner trust' 'local all all trust' > pg2/pg_hba.conf && pg_ctl -D pg2 -l pg2.log start > /dev/null && PGPORT=5702 psql -w -tAq -c "select current_setting('max_connections') || ' slots, ' || current_setting('superuser_reserved_connections') || ' of them reserved'"
5 slots, 3 of them reserved
```

Five slots and three of them reserved, which leaves two for ordinary roles. A role that is not a superuser, with permission to read the settings so that it can see what is happening.

```console runnable
$ PGPORT=5702 psql -w -q -c "create role lim login" > /dev/null; PGPORT=5702 psql -w -q -c "grant pg_read_all_settings to lim" > /dev/null; PGPORT=5702 psql -w -tAq -c "select rolname, rolcanlogin from pg_roles where rolname = 'lim'"
lim|t
```

Two sessions are opened as that role and held, one after the other rather than both at once, because with only two unreserved slots a third connection existing even for a moment changes the answer. Each one is waited for by reading the second cluster's log rather than by connecting again to count, for the same reason, since the counting session would itself be the third connection.

```console runnable
$ PGPORT=5702 psql -w -U lim -tAq -c "select pg_sleep(20)" > /dev/null 2>&1 < /dev/null & timeout 30 sh -c 'until [ "$(grep -c user=.lim. pg2.log)" -ge 1 ]; do sleep 0.2; done'; PGPORT=5702 psql -w -U lim -tAq -c "select pg_sleep(20)" > /dev/null 2>&1 < /dev/null & timeout 30 sh -c 'until [ "$(grep -c user=.lim. pg2.log)" -ge 2 ]; do sleep 0.2; done'; echo "two of the five taken by a role that is not a superuser"
two of the five taken by a role that is not a superuser
```

```console runnable
$ PGPORT=5702 psql -w -U lim -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: connection to server on socket "/home/learner/lab/wn/.s.PGSQL.5702" failed: 
FATAL:  remaining connection slots are reserved for roles with the SUPERUSER attribute
```

The sentence is specific and says exactly what happened. The slots that are left are reserved for superusers, and this role is not one. It is not a sentence about authentication, and there is no record and no password in it anywhere. Meanwhile the thing the reservation exists for still works.

```console runnable
$ PGPORT=5702 psql -w -tAq -c "select 'a superuser still gets in'"
a superuser still gets in
```

```console runnable
$ PGPORT=5702 psql -w -tAq -c "select count(*) from pg_stat_activity where backend_type = 'client backend'"
3
```

Three client backends on a cluster with five slots, two of them held by the role that is now locked out and the third being the superuser session asking the question. That is the reservation doing its job, and it is why the recommendation for a cluster behind a pooler is to set the pooler's limit below the cluster's and leave the reserved slots alone.

```console runnable
$ tail -1 pg2.log
LOG:  connection authenticated: user="learner" method=trust (/home/learner/lab/wn/pg2/pg_hba.conf:1)
```

The last line in that cluster's log is a connection that succeeded, and it names the first line of that cluster's own `pg_hba.conf`, which is a different file from the one every other line in this lesson named. A second cluster has its own data directory, its own file, its own line numbering and its own log, and a line number in a message is only meaningful together with the file name printed beside it.

```console runnable
$ pg_ctl -D pg2 -m immediate stop > /dev/null; echo "the full cluster is gone"
the full cluster is gone
```

## The same job in MySQL

MySQL arrives at the same problem from a different place. There is one error log for the whole server rather than a log per cluster, and the client errors carry numbers that have been stable for twenty years, which makes them the thing people actually quote to each other.

```console runnable
$ mysql -t -e "show global variables where variable_name in ('log_error','log_error_services','log_error_verbosity','max_connect_errors','performance_schema')"
+---------------------+----------------------------------------+
| Variable_name       | Value                                  |
+---------------------+----------------------------------------+
| log_error           | /var/log/mysql/error.log               |
| log_error_services  | log_filter_internal; log_sink_internal |
| log_error_verbosity | 2                                      |
| max_connect_errors  | 100                                    |
| performance_schema  | OFF                                    |
+---------------------+----------------------------------------+
```

Five variables. The log is a file under a directory the packaging chose, the services line is the filter and sink pair that decide what is written and where, verbosity is a number rather than a word, and `max_connect_errors` is a count of failures from one host before that host is blocked, which is a protection Postgres has no equivalent of. The last one is off, which means the tables that would record a connection attempt are not there, so the error log is the only record.

```console runnable
$ if [ -r /var/log/mysql/error.log ]; then echo "readable by this account"; else echo "not readable by this account"; fi
not readable by this account
```

That is the first difference and it is a large one. The error log belongs to the server's own account and this account cannot read it, so everything below is read from the client side. On a managed MySQL the same is true, and the log is read through whatever interface the provider gives.

A connection that works, as the baseline.

```console runnable
$ MYSQL_PWD=labpass mysql -h 127.0.0.1 -u wf -e "select 1"
1
1
```

The first line is the column name and the second is the value, which is what the client prints without a terminal.

```console runnable
$ MYSQL_PWD=wrongpass mysql -h 127.0.0.1 -u wf -e "select 1" 2>&1 | head -1
ERROR 1045 (28000): Access denied for user 'wf'@'localhost' (using password: YES)
```

Error 1045, in SQL state 28000, which is the same class Postgres used for its login failures. Three things are in it. The account as the server understands it, which is a user and a host pair rather than just a role name. The host as the server resolved it, which is `localhost` and not the address that was typed, because MySQL resolves the address before matching the account. And a clause saying whether a password was offered at all.

```console runnable
$ mysql -h 127.0.0.1 -u wf -e "select 1" 2>&1 | head -1
ERROR 1045 (28000): Access denied for user 'wf'@'localhost' (using password: NO)
```

The same error with the clause changed. That clause is the single most useful word in the message, because it separates a client that has no password configured from a client whose password is wrong.

```console runnable
$ MYSQL_PWD=labpass mysql -h 127.0.0.1 -u nosuchuser -e "select 1" 2>&1 | head -1
ERROR 1045 (28000): Access denied for user 'nosuchuser'@'localhost' (using password: YES)
```

A user that does not exist gets the same 1045 as a wrong password, which is the same decision Postgres made for the same reason.

```console runnable
$ MYSQL_PWD=labpass mysql -h 127.0.0.1 -u wf nosuchdb -e "select 1" 2>&1 | head -1
ERROR 1044 (42000): Access denied for user 'wf'@'%' to database 'nosuchdb'
```

A different number for a different thing. 1044 is a database the account may not use, and the account in it is printed as `wf` at the percent sign, which is the account that matched, rather than the resolved `localhost` form. Those two forms appearing in two errors is confusing until you know that one is the account and the other is the connection.

MySQL puts the three role level refusals in the account too.

```console runnable
$ mysql -e "alter user 'wf'@'%' account lock"
```

```console runnable
$ MYSQL_PWD=labpass mysql -h 127.0.0.1 -u wf -e "select 1" 2>&1 | head -1
ERROR 3118 (HY000): Access denied for user 'wf'@'localhost'. Account is locked.
```

```console runnable
$ mysql -e "alter user 'wf'@'%' account unlock"; mysql -e "alter user 'wf'@'%' password expire"
```

```console runnable
$ MYSQL_PWD=labpass mysql -h 127.0.0.1 -u wf -e "select 1" 2>&1 | head -2
Please use --connect-expired-password option or invoke mysql in interactive mode.
```

```console runnable
$ mysql -e "alter user 'wf'@'%' identified by 'labpass'"; mysql -t -e "select user, host, account_locked, password_expired, max_user_connections from mysql.user where user = 'wf'"
+------+------+----------------+------------------+----------------------+
| user | host | account_locked | password_expired | max_user_connections |
+------+------+----------------+------------------+----------------------+
| wf   | %    | N              | N                |                    0 |
+------+------+----------------+------------------+----------------------+
```

Locked is 3118, with its own sentence. An expired password is not an error number at all but an instruction, because the server will let the connection in for the single purpose of setting a new password and the client is telling you which flag to use. Those two correspond to the Postgres role attributes, and the table shows them as two columns beside the account, in the same row, which is the shape of the difference this module keeps finding. MySQL puts the policy in the account, and Postgres puts it in a record and a catalog.

The connection limit is in the account too.

```console runnable
$ mysql -e "alter user 'wf'@'%' with max_user_connections 1"
```

```console runnable
$ MYSQL_PWD=labpass mysql -h 127.0.0.1 -u wf -e "select sleep(20)" > /dev/null 2>&1 < /dev/null & timeout 30 sh -c 'until mysql -NB -e "select user from information_schema.processlist" | grep -qx wf; do sleep 0.2; done'; echo "one connection held"
one connection held
```

```console runnable
$ MYSQL_PWD=labpass mysql -h 127.0.0.1 -u wf -e "select 2" 2>&1 | head -1
ERROR 1226 (42000): User 'wf' has exceeded the 'max_user_connections' resource (current value: 1)
```

1226, naming the resource and the value, which is more informative than the Postgres sentence about too many connections. Put it back.

```console runnable
$ mysql -e "alter user 'wf'@'%' with max_user_connections 0"; mysql -NB -e "select max_user_connections from mysql.user where user = 'wf'"
0
```

The counters are the last part. The server keeps a running total of connections that did not complete.

```console runnable
$ A=$(mysql -NB -e "show global status like 'Aborted_connects'" | cut -f2)
```

```console runnable
$ MYSQL_PWD=wrongpass mysql -h 127.0.0.1 -u wf -e "select 1" > /dev/null 2>&1
```

```console runnable
$ B=$(mysql -NB -e "show global status like 'Aborted_connects'" | cut -f2)
```

```console runnable
$ echo "the counter grew by $((B - A))"
the counter grew by 1
```

One failed attempt, one increment. That counter is the number to graph on a MySQL server, because a client with a stale password shows up as a slope.

```console runnable
$ mysql -t -e "show global status where variable_name like 'Connection_errors%'"
+-----------------------------------+-------+
| Variable_name                     | Value |
+-----------------------------------+-------+
| Connection_errors_accept          | 0     |
| Connection_errors_internal        | 0     |
| Connection_errors_max_connections | 0     |
| Connection_errors_peer_address    | 0     |
| Connection_errors_select          | 0     |
| Connection_errors_tcpwrap         | 0     |
+-----------------------------------+-------+
```

Six counters, all zero, and each one is a reason a connection failed before any account was looked at. These are the MySQL equivalent of the group that never reaches the server, except that MySQL counts them and Postgres does not, because in Postgres the failure happened in the client's own process where there was nothing to count it.

## And in SQLite

There is no connection to refuse and no account to refuse it to, so the question becomes what happens when the file cannot be opened, and the answer is that the whole of this lesson collapses into the file's mode.

```console runnable
$ chmod 000 sq/a.db; stat -c '%a %n' sq/a.db
0 sq/a.db
```

```console runnable
$ sqlite3 sq/a.db "select count(*) from t" 2>&1 | head -1
Error: unable to open database "sq/a.db": unable to open database file
```

A mode of zero, and the error is the one SQLite gives for everything in this family. It names the file and then says it cannot be opened, with no mention of permissions, which is the first thing to know about diagnosing SQLite. The engine asked the operating system for the file, was refused, and reports that it could not open it. The reason is in the mode, and the way to find the reason is to look at the mode.

```console runnable
$ chmod 444 sq/a.db; sqlite3 sq/a.db "select count(*) from t"
0
```

```console runnable
$ sqlite3 sq/a.db "insert into t values (1)" 2>&1 | head -1
Error: stepping, attempt to write a readonly database (8)
```

Readable and not writable is a state the engine distinguishes, and the second error is the more interesting one because it has a number in it. Eight is the extended result code for a read only database, and that number is what an application catches.

```console runnable
$ chmod 644 sq/a.db; sqlite3 sq/a.db "insert into t values (1)" && echo "the same statement, once the mode allows it"
the same statement, once the mode allows it
```

The same statement, with nothing changed but the mode. That is the whole of the authentication story for a SQLite file, and it is the reason this engine is in every one of these lessons as a three command section rather than a long one.

```console runnable
$ sqlite3 /nonexistent-dir/b.db "select 1" 2>&1 | head -1
Error: unable to open database "/nonexistent-dir/b.db": unable to open database file
```

A directory that does not exist gives the identical sentence to a file that cannot be read, which is a genuine trap, because the two have nothing to do with each other and the application sees one string for both.

```console runnable
$ sqlite3 s.db "select count(*) from pragma_pragma_list where name like '%error%' or name like '%log%'"
0
```

No pragma has anything to do with either logging or errors. There is nothing to configure, because there is nothing happening that could be logged.

What an application does instead is read the error's own code, which is where the useful detail is.

```console runnable
$ printf '%s\n' 'import sqlite3' 'try:' '    sqlite3.connect("file:/nonexistent-dir/b.db?mode=rw", uri=True).execute("select 1")' 'except sqlite3.Error as e:' '    print(type(e).__name__, "|", e, "|", e.sqlite_errorname)' > open.py
```

```console runnable
$ python3 open.py
OperationalError | unable to open database file | SQLITE_CANTOPEN
```

Three things from one exception. The Python class, which is the broad category. The sentence, which is the same one the command line printed. And the extended name, which is what to branch on, because `SQLITE_CANTOPEN` is a different condition from `SQLITE_READONLY` and from `SQLITE_CORRUPT`, and the sentence is not always different. An application built on SQLite that wants to tell a person whether their data file is missing or merely locked reads that name, and an application that greps the sentence will one day be wrong.

## What to remember

A refused connection produces two different sentences. The client gets a short one on purpose, and the server writes the useful one, with the file and the line number of the record that matched, into its log.

`log_connections` is a list of aspects in this version, not a boolean. `authentication` is the aspect worth leaving on, because it is the only one that names the record that decided.

The authenticated line is the test that decides where to look. Above a failure, the file and the credential are fine and the problem is the role, the database or a limit. Absent, the problem is the file or the credential.

No pg_hba entry means no line matched. Rejects connection means a line matched and said no. Those are two different repairs.

A wrong password, a role that does not exist, an expired password and a missing password give the client one identical sentence, and the log distinguishes them in a reason line above the record.

Four failures write nothing in the server log at all, because the client library refused before connecting. A client error naming a function or a system call is the client's own.

`log_error_verbosity` set to verbose adds the five digit code, which is the stable thing for a monitor to match on. Terse drops the DETAIL and with it the record, which is the opposite of what debugging wants.

Three connection slots are held back for superusers, which is what lets somebody get into a cluster that is full. The refusal says so in those words and is not an authentication failure.

MySQL puts all of this in the account and in numbered errors, 1045 for the password and the unknown user, 1044 for the database, 3118 for a locked account and 1226 for a connection limit, and counts the failures that never reached an account where Postgres cannot.

SQLite has one failure, which is that the file could not be opened, and one place to look, which is the mode. The extended result code is the only thing that tells a program which condition it was.

```quiz
id: wn-q1
question: Which aspect of log_connections writes the only line that names the pg_hba.conf record that decided a connection?
options:
  - text: authentication
    correct: true
  - text: receipt
    why: Receipt is written before anything is known about the caller, and names only the address.
  - text: authorization
    why: Authorization is written after the role and the database are checked, and says nothing about the method.
  - text: setup_durations
    why: That aspect reports the timings of the setup steps and no identity at all.
explain: The authenticated line carries the method, the file and the line number, which no other line does.
```

```quiz
id: wn-q2
question: A failure in the log has a connection authenticated line immediately above it. What does that rule out?
options:
  - text: A problem with the pg_hba.conf file or with the credential the client sent
    correct: true
  - text: A problem with the role
    why: The role is exactly what it does not rule out. A role may authenticate and then be refused for its attributes.
  - text: A problem with the database
    why: The database is checked after authentication, so this is still open.
  - text: A connection limit
    why: Limits are checked after authentication, and the refusal appears below the authenticated line.
explain: The authenticated line means the record matched and the credential was accepted, so look at the role, the database or a limit.
```

```quiz
id: wn-q3
question: What is the difference between the errors that say no pg_hba.conf entry and pg_hba.conf rejects connection?
options:
  - text: The first means no record matched the connection, the second means one matched and refused it
    correct: true
  - text: The first is for TCP connections and the second for socket connections
    why: Both wordings occur for either kind. The type field is one of the things compared, not the thing that chooses the wording.
  - text: The first comes from the client and the second from the server
    why: Both are written by the server and both are sent to the client.
  - text: The first means the file is missing and the second means it is unreadable
    why: Neither is about the file existing. A missing file is reported when the server reads it, not per connection.
explain: One repair adds a record, the other finds the record that is already there, and the wording says which.
```

```quiz
id: wn-q4
question: A wrong password and a role that does not exist give the client the same sentence. Where is the difference written?
options:
  - text: In a reason line inside the server log DETAIL, above the record that matched
    correct: true
  - text: In the five digit code, which differs between the two
    why: Both are 28P01. The code is the same because the class of failure is the same.
  - text: In the client sentence, if the client is reading it carefully enough
    why: The client sentence is identical in both cases, which is deliberate.
  - text: Nowhere, because the server does not distinguish them
    why: The server knows the difference perfectly well and writes it in the log.
explain: The DETAIL holds two lines, a reason and then the record, and the reason is the only place a nonexistent role is admitted.
```

```quiz
id: wn-q5
question: A client fails with a sentence naming fe_sendauth and no password supplied. What is in the server log?
options:
  - text: Nothing from this attempt, because the client library refused before connecting
    correct: true
  - text: A FATAL line saying password authentication failed
    why: That line is written when a password was sent and was wrong. None was sent here.
  - text: A line saying no pg_hba.conf entry for the host
    why: A record matched and asked for a password. That is why the client had to have one.
  - text: A connection received line and nothing else
    why: There is no entry at all from this attempt. The library decided locally.
explain: A client error naming a library function is the client's own, and an empty log is not evidence that the connection never arrived.
```

```quiz
id: wn-q6
question: What does setting log_error_verbosity to terse cost you when debugging authentication?
options:
  - text: The DETAIL line, and with it the file and line number of the record that matched
    correct: true
  - text: The five digit code
    why: The code is absent at default and added by verbose. Terse does not remove something that was never there.
  - text: The FATAL line itself
    why: The message is still written. Only the detail attached to it is dropped.
  - text: The connection authenticated line
    why: That is a LOG message of its own and is governed by log_connections, not by verbosity.
explain: Terse exists for a log pipeline with its own structure, and it removes the single most useful thing in an authentication failure.
```

```quiz
id: wn-q7
question: A role gets told that the remaining connection slots are reserved for roles with the SUPERUSER attribute. What happened?
options:
  - text: The cluster is full except for the slots held back by superuser_reserved_connections
    correct: true
  - text: The role lacks a privilege it needs to connect
    why: No privilege is involved. The same role connects fine when a slot is free.
  - text: The role has a connection limit of zero
    why: That produces a different sentence about too many connections for the role.
  - text: The pg_hba.conf record for this role requires a superuser
    why: There is no such option in the file format. The check happens after the record matched.
explain: The reservation is what lets an administrator get into a full cluster, and the refusal is a resource failure rather than an authentication one.
```

```quiz
id: wn-q8
question: A MySQL client gets error 1045 and the message ends by saying that no password was used. What does that tell you?
options:
  - text: The client offered no password at all, so the problem is the client's configuration rather than a wrong value
    correct: true
  - text: The account has no password set
    why: The clause describes what the client sent, not what the account holds.
  - text: The server does not require a password for that account
    why: The attempt was refused, so a credential was required and not supplied.
  - text: The password was sent but was empty
    why: An empty password sent is still a password offered, and the clause would say so.
explain: That clause separates a client with nothing configured from a client whose value is wrong, which is the fastest split in a MySQL 1045.
```

```quiz
id: wn-q9
question: A SQLite file with mode 000 and a path in a directory that does not exist give the same sentence about being unable to open the database file. How does a program tell them apart?
options:
  - text: By reading the extended result code, which names the condition
    correct: true
  - text: By reading the sentence, which differs in the file name
    why: The file name is the one that was asked for in both cases, so it proves nothing about why.
  - text: By setting a pragma that makes the engine more specific
    why: There is no pragma for errors or logging. Nothing is being logged.
  - text: By checking the mode first, which is the only reliable way
    why: Checking the mode helps a person diagnosing it, but a program needs the code the engine returns.
explain: The sentence is shared by a whole family of conditions, and the extended name is what an application branches on.
```

```task
id: wn-lines
title: "The lines one connection writes"
goal: |
  Build a cluster of your own on port 5711 in this folder, with an empty logging prefix and every connection aspect turned on, and a role called t1 with a password. Connect as that role once, then write four files.

  1. `recv.txt` -- the line the server wrote when the connection arrived.
  2. `auth.txt` -- the line naming the identity, the method and the record.
  3. `authz.txt` -- the line saying the session was authorized.
  4. `invalid.txt` -- the DETAIL the server gives when log_connections is set to the word nonsense.
folder: /home/learner/lab/wn-lab/lines
setup: |
  mkdir -p /home/learner/lab/wn-lab/lines
  rm -f /home/learner/lab/wn-lab/lines/recv.txt /home/learner/lab/wn-lab/lines/auth.txt /home/learner/lab/wn-lab/lines/authz.txt /home/learner/lab/wn-lab/lines/invalid.txt
hints:
  - 'Put log_connections and log_line_prefix in postgresql.conf before the server starts, so the first connection is already logged the way you want.'
  - 'The aspect that writes all five lines is the word all, and it goes in quotes because the setting is a string.'
  - 'Grep the log for the lines belonging to your own role rather than taking the last line, since your own trust connections write lines too.'
  - 'A rejected value for a setting is reported as an ERROR with a DETAIL under it, and the DETAIL is the half that names the word.'
checks:
  - name: the line that says it arrived
    run: cd /home/learner/lab/wn-lab/lines && test -s recv.txt && cat recv.txt
    expect: |
      LOG:  connection received: host=[local]
  - name: the line that names the record
    run: cd /home/learner/lab/wn-lab/lines && test -s auth.txt && cat auth.txt
    expect: |
      LOG:  connection authenticated: identity="t1" method=scram-sha-256 (/home/learner/lab/wn-lab/lines/pg/pg_hba.conf:2)
  - name: the line that says the session is open
    run: cd /home/learner/lab/wn-lab/lines && test -s authz.txt && cat authz.txt
    expect: |
      LOG:  connection authorized: user=t1 database=postgres application_name=psql
  - name: the word the setting would not take
    run: cd /home/learner/lab/wn-lab/lines && test -s invalid.txt && cat invalid.txt
    expect: |
      DETAIL:  Invalid option "nonsense".
timeout: 300
solution: |
  cd /home/learner/lab/wn-lab/lines
  rm -f recv.txt auth.txt authz.txt invalid.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/wn-lab/lines
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\nlog_connections = 'all'\n" >> pg/postgresql.conf
  printf '%s\n' 'local all learner trust' 'local all all scram-sha-256' > pg/pg_hba.conf
  pg_ctl -D pg -l pg.log -o "-p 5711 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5711 PGDATABASE=postgres
  psql -w -q -c "create role t1 login password 'labpass'" > /dev/null
  PGPASSWORD=labpass psql -w "user=t1 dbname=postgres" -tAq -c "select 1" > /dev/null
  grep 'connection received' pg.log | tail -1 > recv.txt
  grep 'identity="t1"' pg.log | tail -1 > auth.txt
  grep 'user=t1 database=postgres' pg.log | tail -1 > authz.txt
  psql -w -c "alter system set log_connections = 'nonsense'" 2>&1 | grep DETAIL > invalid.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: wn-groups
title: "Which half of the system to go and look at"
goal: |
  Build a cluster of your own on port 5712 in this folder, listening on the loopback address, with an empty logging prefix and the authentication aspect on. Create a role t2 with a password, a role np that may log in and has no password, and a role nl that has a password and may not log in. Produce four failures and write what the log says about each.

  1. `nomatch.txt` -- the FATAL line for a loopback connection as t2 while the file has no record for that address.
  2. `reject.txt` -- the FATAL line for the same connection once a reject record for t2 is in the file.
  3. `reason.txt` -- the reason line from the DETAIL when np tries to connect over the socket, without the record line.
  4. `nologin.txt` -- the last two lines of the log after nl tries to connect, in the order the server wrote them.
folder: /home/learner/lab/wn-lab/groups
setup: |
  mkdir -p /home/learner/lab/wn-lab/groups
  rm -f /home/learner/lab/wn-lab/groups/nomatch.txt /home/learner/lab/wn-lab/groups/reject.txt /home/learner/lab/wn-lab/groups/reason.txt /home/learner/lab/wn-lab/groups/nologin.txt
hints:
  - 'Set listen_addresses to the loopback address in quotes, so that a connection with host equals 127.0.0.1 reaches the server.'
  - 'A reject record has to come before the record that would accept the connection, because the file is first match wins.'
  - 'The DETAIL holds two lines, so take the first of them when the task asks for the reason alone.'
  - 'Wait for a reload by counting a line in the log before and after it rather than sleeping for a fixed time.'
checks:
  - name: no record matched
    run: cd /home/learner/lab/wn-lab/groups && test -s nomatch.txt && cat nomatch.txt
    expect: |
      FATAL:  no pg_hba.conf entry for host "127.0.0.1", user "t2", database "postgres", no encryption
  - name: a record matched and said no
    run: cd /home/learner/lab/wn-lab/groups && test -s reject.txt && cat reject.txt
    expect: |
      FATAL:  pg_hba.conf rejects connection for host "127.0.0.1", user "t2", database "postgres", no encryption
  - name: the reason above the record
    run: cd /home/learner/lab/wn-lab/groups && test -s reason.txt && cat reason.txt
    expect: |
      DETAIL:  User "np" has no password assigned.
  - name: authenticated, and then refused anyway
    run: cd /home/learner/lab/wn-lab/groups && test -s nologin.txt && cat nologin.txt
    expect: |
      LOG:  connection authenticated: identity="nl" method=scram-sha-256 (/home/learner/lab/wn-lab/groups/pg/pg_hba.conf:2)
      FATAL:  role "nl" is not permitted to log in
timeout: 300
solution: |
  cd /home/learner/lab/wn-lab/groups
  rm -f nomatch.txt reject.txt reason.txt nologin.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/wn-lab/groups
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\nlog_connections = 'authentication'\nlisten_addresses = '127.0.0.1'\n" >> pg/postgresql.conf
  printf '%s\n' 'local all learner trust' 'local all all scram-sha-256' > pg/pg_hba.conf
  pg_ctl -D pg -l pg.log -o "-p 5712 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5712 PGDATABASE=postgres
  psql -w -q -c "create role t2 login password 'labpass'" > /dev/null
  psql -w -q -c "create role np login" > /dev/null
  psql -w -q -c "create role nl nologin password 'labpass'" > /dev/null
  PGPASSWORD=labpass psql -w "host=127.0.0.1 port=5712 user=t2 dbname=postgres" -tAq -c "select 1" > /dev/null 2>&1
  grep 'no pg_hba.conf entry' pg.log | tail -1 > nomatch.txt
  printf '%s\n' 'local all learner trust' 'local all all scram-sha-256' 'host all t2 127.0.0.1/32 reject' > pg/pg_hba.conf
  N=$(grep -c 'reloading configuration files' pg.log)
  pg_ctl -D pg reload > /dev/null
  until [ "$(grep -c 'reloading configuration files' pg.log)" -gt "$N" ]; do sleep 0.1; done
  PGPASSWORD=labpass psql -w "host=127.0.0.1 port=5712 user=t2 dbname=postgres" -tAq -c "select 1" > /dev/null 2>&1
  grep 'rejects connection' pg.log | tail -1 > reject.txt
  PGPASSWORD=labpass psql -w "user=np dbname=postgres" -tAq -c "select 1" > /dev/null 2>&1
  grep 'has no password assigned' pg.log | tail -1 > reason.txt
  PGPASSWORD=labpass psql -w "user=nl dbname=postgres" -tAq -c "select 1" > /dev/null 2>&1
  tail -2 pg.log > nologin.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: wn-codes
title: "The code, and the failures that leave no trace"
goal: |
  Build a cluster of your own on port 5713 in this folder, with an empty logging prefix and verbose error messages, and a role t3 with a password. Write four files.

  1. `code1.txt` -- the FATAL line for a wrong password, which now carries a five character code.
  2. `code2.txt` -- the FATAL line for a database that does not exist.
  3. `client.txt` -- the part of the client's own error, from the word fe_sendauth onwards, when a connection over the loopback address is made with no password at all.
  4. `unchanged.txt` -- the single word same, if the log did not grow by one line across three client side failures.
folder: /home/learner/lab/wn-lab/codes
setup: |
  mkdir -p /home/learner/lab/wn-lab/codes
  rm -f /home/learner/lab/wn-lab/codes/code1.txt /home/learner/lab/wn-lab/codes/code2.txt /home/learner/lab/wn-lab/codes/client.txt /home/learner/lab/wn-lab/codes/unchanged.txt
hints:
  - 'Set log_error_verbosity to verbose in postgresql.conf before the server starts, so every failure below carries its code.'
  - 'The three client side failures are a port nothing listens on, a host name that does not resolve, and a connection that needs a password and has none.'
  - 'Count the lines in the log before and after those three attempts and compare the two numbers.'
  - 'Use grep with the o flag to take only the part of the client sentence the task asks for.'
checks:
  - name: the code for a wrong password
    run: cd /home/learner/lab/wn-lab/codes && test -s code1.txt && cat code1.txt
    expect: |
      FATAL:  28P01: password authentication failed for user "t3"
  - name: the code for a missing database
    run: cd /home/learner/lab/wn-lab/codes && test -s code2.txt && cat code2.txt
    expect: |
      FATAL:  3D000: database "nosuchdb" does not exist
  - name: the client's own refusal
    run: cd /home/learner/lab/wn-lab/codes && test -s client.txt && cat client.txt
    expect: |
      fe_sendauth: no password supplied
  - name: and the log that did not grow
    run: cd /home/learner/lab/wn-lab/codes && test -s unchanged.txt && cat unchanged.txt
    expect: |
      same
timeout: 300
solution: |
  cd /home/learner/lab/wn-lab/codes
  rm -f code1.txt code2.txt client.txt unchanged.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/wn-lab/codes
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\nlog_connections = 'authentication'\nlog_error_verbosity = 'verbose'\nlisten_addresses = '127.0.0.1'\n" >> pg/postgresql.conf
  printf '%s\n' 'local all learner trust' 'local all all scram-sha-256' 'host all all 127.0.0.1/32 scram-sha-256' > pg/pg_hba.conf
  pg_ctl -D pg -l pg.log -o "-p 5713 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5713 PGDATABASE=postgres
  psql -w -q -c "create role t3 login password 'labpass'" > /dev/null
  PGPASSWORD=wrongpass psql -w "user=t3 dbname=postgres" -tAq -c "select 1" > /dev/null 2>&1
  grep 'password authentication failed' pg.log | tail -1 > code1.txt
  PGPASSWORD=labpass psql -w "user=t3 dbname=nosuchdb" -tAq -c "select 1" > /dev/null 2>&1
  grep 'does not exist' pg.log | tail -1 > code2.txt
  N=$(wc -l < pg.log)
  psql -w "host=127.0.0.1 port=5799 user=t3 dbname=postgres connect_timeout=5" -tAq -c "select 1" > /dev/null 2>&1
  psql -w "host=nosuchhost.invalid user=t3 dbname=postgres connect_timeout=5" -tAq -c "select 1" > /dev/null 2>&1
  psql -w "host=127.0.0.1 port=5713 user=t3 dbname=postgres" -tAq -c "select 1" 2>&1 | grep -o 'fe_sendauth: no password supplied' > client.txt
  M=$(wc -l < pg.log)
  if [ "$N" = "$M" ]; then echo same > unchanged.txt; else echo "grew from $N to $M" > unchanged.txt; fi
  pg_ctl -D pg -m fast stop > /dev/null
```
