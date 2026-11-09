---
id: passwords-and-tls
title: Passwords and TLS
summary: Review the roles a cluster already has, prove which of its sessions are actually encrypted, and rotate a password without dropping anything.
minutes: 55
objectives:
  - Review every role's verifier, method and expiry in one query, without printing a verifier
  - Find the roles that can log in with no password at all, which no single catalog tells you
  - Prove which sessions are encrypted right now, with the cipher each one used
  - Require an encrypted transport for one role with a pair of records
  - Ask for a password and a certificate at once, and tell the two refusals apart
  - Change a password without dropping a connection, and do the same job with MySQL's two passwords
---

Three lessons of [[client-authentication]] built this machinery: how a verifier is stored, which methods exist, how to turn TLS on and what the client asks for. This lesson does not repeat any of that. It does the job you do after somebody else has set it all up, which is to review it and prove it.

That turns out to be four questions, and none of them is answered by a single reading. Which of my roles can authenticate, and with what. Which of them can log in with no password at all. Which of my sessions are encrypted right now rather than in principle. And how do I change a password without an outage.

The lab is one cluster on port 5989 in `/home/learner/lab/pw7`, with TLS configured against a local certificate authority, and six roles in deliberately different states.

```console runnable
$ cat p1/pg_hba.conf
local   all   learner                        trust
hostssl all   app        127.0.0.1/32        scram-sha-256
host    all   app        127.0.0.1/32        reject
hostssl all   legacy     127.0.0.1/32        scram-sha-256
host    all   nopw       127.0.0.1/32        trust
local   all   all                            trust
```

Six records, and the second and third are a pair worth noticing now because a section later is about them.

```console runnable
$ psql -w -c "select rule_number, type, user_name[1] as user_name, auth_method, options::text from pg_hba_file_rules order by rule_number"
 rule_number |  type   | user_name |  auth_method  | options 
-------------+---------+-----------+---------------+---------
           1 | local   | learner   | trust         | 
           2 | hostssl | app       | scram-sha-256 | 
           3 | host    | app       | reject        | 
           4 | hostssl | legacy    | scram-sha-256 | 
           5 | host    | nopw      | trust         | 
           6 | local   | all       | trust         | 
(6 rows)
```

The options column is empty for every record here and will not be later.

## The review

One query, and it is the most useful thing in this lesson.

```console runnable
$ psql -w -c "select rolname, rolcanlogin, rolpassword is not null as has_verifier, case when rolpassword like 'md5%' then 'md5' when rolpassword like 'SCRAM%' then 'SCRAM-SHA-256' else '' end as method, rolvaliduntil, rolvaliduntil < now() as expired_now from pg_authid where rolname in ('app', 'legacy', 'nopw', 'noconn', 'expired', 'learner') order by rolname"
 rolname | rolcanlogin | has_verifier |    method     |     rolvaliduntil      | expired_now 
---------+-------------+--------------+---------------+------------------------+-------------
 app     | t           | t            | SCRAM-SHA-256 |                        | 
 expired | t           | t            | SCRAM-SHA-256 | 2020-01-01 00:00:00+00 | t
 learner | t           | f            |               |                        | 
 legacy  | t           | t            | md5           |                        | 
 noconn  | f           | t            | SCRAM-SHA-256 |                        | 
 nopw    | t           | f            |               |                        | 
(6 rows)
```

Six roles and six different answers. Reading down the columns: one role has a modern verifier, one has a legacy one, one has an expiry that has already passed, one cannot log in at all, and two have no verifier whatever. Every one of those is a finding, and the table is the review.

Two notes on writing that query. The method column is derived from the verifier rather than stored anywhere, since the catalog has one column for the verifier and no column saying which kind it is, and the kind is the first thing in the verifier itself. And the query must never select the verifier, which is why the expression tests it with a pattern and returns a constant. A review that prints verifiers is a review that has to be shredded.

The shape of the two verifiers, without their contents.

```console runnable
$ psql -w -tAc "select rolname, left(rolpassword, 3) as tag, length(rolpassword) as len from pg_authid where rolname in ('app', 'legacy') order by rolname"
app|SCR|133
legacy|md5|35
```

A tag and a length is all you need and all you should take. The lengths differ because the two formats differ, which the module on client authentication went into, and the only thing that matters here is that the two are distinguishable at a glance.

The setting that decides which kind the next one will be.

```console runnable
$ psql -w -tAc "show password_encryption"
scram-sha-256
```

That setting applies when a password is set and does nothing to one that already exists, which is the whole reason a cluster can be configured for the modern method and still have a role with a legacy verifier in it. Changing the setting does not re-encrypt anything. Only setting the password again does.

## The roles that can log in with no password

This is the finding the review exists to produce, and it needs its own query because it is a combination rather than a column.

```console runnable
$ psql -w -tAc "select count(*) from pg_authid where rolcanlogin and rolpassword is null"
2
```

```console runnable
$ psql -w -tAc "select rolname from pg_authid where rolcanlogin and rolpassword is null order by rolname"
learner
nopw
```

One of those two is the administrative role the cluster was created by, which authenticates over the socket and is expected to have no password. The other is an application role that somebody created and never finished.

The important part is that a role with no verifier is not a role that cannot connect.

```console runnable
$ psql -w "host=127.0.0.1 port=5989 user=nopw dbname=postgres sslmode=disable" -tAc "select current_user, ssl from pg_stat_ssl where pid = pg_backend_pid()"
nopw|f
```

It connected, with no password, because the record that matched it names a method that asks for nothing. So the review table cannot answer the question on its own, and neither can the file, and the answer is the cross of the two: a role with no verifier is a problem exactly when some record it can match uses a method that does not check one.

Which is why the previous lesson's matrix and this lesson's table are two halves of one review. The table says what each role can prove about itself, the file says what each record demands, and a hole is a role whose record demands less than the role can prove.

## What the table predicts

Two of the other findings, confirmed with one connection each, because a review is worth more when you have seen what each line of it costs.

```console runnable
$ PGPASSWORD=labpass psql -w "host=127.0.0.1 port=5989 user=legacy dbname=postgres sslmode=require sslrootcert=/home/learner/lab/pw7/tls/ca.crt" -tAc "select 1"
psql: error: connection to server at "127.0.0.1", port 5989 failed: FATAL:  password authentication failed for user "legacy"
```

```console runnable
$ grep -E "does not have a valid" p1/pg.log | tail -1
DETAIL:  User "legacy" does not have a valid SCRAM secret.
```

A legacy verifier against a record that names the modern method is a refusal, and the client is told only that authentication failed while the log says what the actual problem is. The method column of the review is what predicts this, which is the practical value of having it: the role will keep working until somebody tightens the file, and then it will fail with a message that says nothing about verifiers.

```console runnable
$ psql -w -U noconn -tAc "select 1"
psql: error: connection to server on socket "/home/learner/lab/pw7/.s.PGSQL.5989" failed: FATAL:  role "noconn" is not permitted to log in
```

And the role that cannot log in is refused before its password is looked at, which was the first lesson of this module. In a review that line is usually correct rather than a finding, because it is what a group role looks like.

## Which sessions are encrypted right now

Turning TLS on is a setting. Whether a given session used it is a fact about that session, and there is a view with one row per backend that says so.

```console runnable
$ PGPASSWORD=labpass psql -w "host=127.0.0.1 port=5989 user=app dbname=postgres sslmode=require sslrootcert=/home/learner/lab/pw7/tls/ca.crt" -c "select ssl, version, cipher, bits, coalesce(client_dn, '') as client_dn from pg_stat_ssl where pid = pg_backend_pid()"
 ssl | version |         cipher         | bits | client_dn 
-----+---------+------------------------+------+-----------
 t   | TLSv1.3 | TLS_AES_256_GCM_SHA384 |  256 | 
(1 row)
```

Five columns and all five are worth having. The flag says it was used, the version and the cipher say what was negotiated, the bit count is the symmetric key length, and the last column is the client certificate's subject, which is empty here because the client did not present one.

The cipher is the answer to the question this lesson's objective asks, and it is worth stressing that it is not a setting. It is the result of a negotiation between this client and this server, and the only way to know what a connection actually used is to ask the connection.

The same view in a session that is not encrypted.

```console runnable
$ psql -w -c "select ssl, coalesce(version, '') as version, coalesce(cipher, '') as cipher from pg_stat_ssl where pid = pg_backend_pid()"
 ssl | version | cipher 
-----+---------+--------
 f   |         | 
(1 row)
```

Not an error and not a missing row. A row with the flag false and the rest null, because every backend has a row in that view and most clusters have some sessions in each state. A session over the Unix socket is never encrypted, which is correct rather than a finding, since the socket is a file on the machine and the protection on it is the mode of its directory.

Which makes the useful reading the one that covers every session at once. Holding one encrypted session open and asking from an unencrypted one.

```console runnable
$ PGPASSWORD=labpass psql -w "host=127.0.0.1 port=5989 user=app dbname=postgres sslmode=require sslrootcert=/home/learner/lab/pw7/tls/ca.crt" -c "select pg_sleep(60)" > /dev/null 2>&1 &
```

```console runnable
$ until [ "$(psql -w -tAc "select count(*) from pg_stat_activity where usename = 'app'")" = "1" ]; do sleep 1; done
```

```console runnable
$ psql -w -c "select a.usename, s.ssl, coalesce(s.version, '') as version, coalesce(s.cipher, '') as cipher from pg_stat_activity a join pg_stat_ssl s on s.pid = a.pid where a.backend_type = 'client backend' order by a.usename"
 usename | ssl | version |         cipher         
---------+-----+---------+------------------------
 app     | t   | TLSv1.3 | TLS_AES_256_GCM_SHA384
 learner | f   |         | 
(2 rows)
```

Two sessions, two answers, one cluster. That is the reading to take during a review, because a cluster with TLS configured and one client that was never updated looks exactly like this, and nothing about the configuration will tell you.

The number on its own, which is the thing to watch.

```console runnable
$ psql -w -tAc "select count(*) from pg_stat_activity a join pg_stat_ssl s on s.pid = a.pid where a.backend_type = 'client backend' and not s.ssl"
1
```

One, and it is the reading session itself over the socket. On a real cluster the number to want is the number of socket sessions, and anything above that is a client connecting over the network without encryption. There is no setting that reports this and no log line for it by default, so it is a query somebody has to run.

## Requiring it for one role

A record can insist on an encrypted connection, and the way to require it for a particular role is the pair of records from the lab file.

```console runnable
$ PGPASSWORD=labpass psql -w "host=127.0.0.1 port=5989 user=app dbname=postgres sslmode=disable" -tAc "select 1"
psql: error: connection to server at "127.0.0.1", port 5989 failed: FATAL:  pg_hba.conf rejects connection for host "127.0.0.1", user "app", database "postgres", no encryption
```

The role was refused, by a different record than the one that lets it in. The first of the pair names the encrypted type and so matches only an encrypted connection, and the second names the plain type and matches the same role when it arrives without encryption, and rejects it. Two records, and between them a role that may connect only over TLS.

The reason it takes two records is the rule from the previous lesson. If only the encrypted record existed, an unencrypted connection would not match it, and the search would carry on down the file to whatever catch-all is there, which on most clusters is a record that lets it in. A record that requires encryption does not forbid anything on its own: it declines to match, and declining to match is not a refusal.

So the pattern to write, in this order, is the encrypted record naming the role and its method, then the plain record naming the same role and rejecting it. Reversing those two makes the first unreachable, which the previous lesson measured.

## Changing a password without dropping anything

This is the operation everybody has to do and almost nobody rehearses. One session is open and working, and the password it connected with is about to change.

```console runnable
$ psql -w -c "alter role app password 'labpass2'"
ALTER ROLE
```

```console runnable
$ psql -w -tAc "select count(*) from pg_stat_activity where usename = 'app'"
1
```

The session survived. The count is taken after the change and the session that was already connected is still there, because a password is checked once at authentication and never again for the life of the connection. That is the fact to build a rotation on: changing a password does not disturb anything that is already connected, and a connection pool that holds its sessions open will not notice until it opens a new one.

The new connections do notice.

```console runnable
$ PGPASSWORD=labpass psql -w "host=127.0.0.1 port=5989 user=app dbname=postgres sslmode=require sslrootcert=/home/learner/lab/pw7/tls/ca.crt" -tAc "select 1"
psql: error: connection to server at "127.0.0.1", port 5989 failed: FATAL:  password authentication failed for user "app"
```

```console runnable
$ PGPASSWORD=labpass2 psql -w "host=127.0.0.1 port=5989 user=app dbname=postgres sslmode=require sslrootcert=/home/learner/lab/pw7/tls/ca.crt" -tAc "select current_user"
app
```

Which is the whole of the problem, because those two readings are the same instant. From the moment the statement commits, the old password is refused and the new one is accepted, and there is no overlap. Anything still holding the old password and opening a connection in that window fails.

What follows for a real rotation is that the window has to be closed by something other than the server, since Postgres has no way to make two passwords valid at once. The usual answers are to deploy the new password to every client before changing it and accept a brief window of failures, or to use a second role and move clients to it one at a time, or to authenticate with something that is not a password at all, which the certificate section below is about.

One more state worth knowing, because it is reachable by accident.

```console runnable
$ pkill -x psql
```

```console runnable
$ psql -w -c "alter role app password null"
ALTER ROLE
```

```console runnable
$ psql -w -tAc "select rolname, rolpassword is not null as has_verifier, rolcanlogin from pg_authid where rolname = 'app'"
app|f|t
```

```console runnable
$ PGPASSWORD=labpass2 psql -w "host=127.0.0.1 port=5989 user=app dbname=postgres sslmode=require sslrootcert=/home/learner/lab/pw7/tls/ca.crt" -tAc "select 1"
psql: error: connection to server at "127.0.0.1", port 5989 failed: FATAL:  password authentication failed for user "app"
```

The verifier is gone and the role can still log in, which is the state the review found two roles in at the start of the lesson. Setting a password to nothing does not disable the role: it leaves a role that cannot authenticate by password and may well be able to authenticate some other way, which on a cluster with a trust record is a role anybody can be.

```console runnable
$ psql -w -c "alter role app password 'labpass'"
ALTER ROLE
```

## A password and a certificate at once

A record's method is one thing and its options are another, and one option turns a password record into a record that wants both.

```console runnable
$ printf '%s\n' 'local   all   learner                        trust' 'hostssl all   app        127.0.0.1/32        scram-sha-256   clientcert=verify-full' 'host    all   app        127.0.0.1/32        reject' 'local   all   all                            trust' > p1/pg_hba.conf
```

```console runnable
$ pg_ctl -D p1 reload > /dev/null
```

```console runnable
$ until [ "$(psql -w -tAc "select count(*) from pg_hba_file_rules where options is not null")" = "1" ]; do sleep 1; done
```

```console runnable
$ psql -w -c "select rule_number, type, user_name[1] as user_name, auth_method, options::text from pg_hba_file_rules order by rule_number"
 rule_number |  type   | user_name |  auth_method  |         options          
-------------+---------+-----------+---------------+--------------------------
           1 | local   | learner   | trust         | 
           2 | hostssl | app       | scram-sha-256 | {clientcert=verify-full}
           3 | host    | app       | reject        | 
           4 | local   | all       | trust         | 
(4 rows)
```

The options column now holds something, which is where to look for this since the method still says the password method and nothing about the method mentions certificates.

```console runnable
$ PGPASSWORD=labpass psql -w "host=127.0.0.1 port=5989 user=app dbname=postgres sslmode=require sslrootcert=/home/learner/lab/pw7/tls/ca.crt" -tAc "select 1"
psql: error: connection to server at "127.0.0.1", port 5989 failed: FATAL:  connection requires a valid client certificate
```

The same role with the same correct password, refused, and the message names what is missing. That is the first of the two refusals this arrangement can produce.

The certificate the lab made for this role, which is worth looking at because its subject is the part that matters.

```console runnable
$ openssl x509 -in tls/app.crt -noout -subject -issuer
subject=CN=app
issuer=CN=lab-ca
```

```console runnable
$ PGPASSWORD=labpass psql -w "host=127.0.0.1 port=5989 user=app dbname=postgres sslmode=require sslrootcert=/home/learner/lab/pw7/tls/ca.crt sslcert=/home/learner/lab/pw7/tls/app.crt sslkey=/home/learner/lab/pw7/tls/app.key" -c "select current_user, ssl, client_dn from pg_stat_ssl where pid = pg_backend_pid()"
 current_user | ssl | client_dn 
--------------+-----+-----------
 app          | t   | /CN=app
(1 row)
```

Connected, and the view now has the client's subject in it, which is the thing to check when somebody asks whether a given connection presented a certificate. The role name and the certificate's common name are the same string here, which is not a coincidence and is required by the strict form of the option.

The second refusal, which is the one that makes this two factors rather than one.

```console runnable
$ PGPASSWORD=wrong psql -w "host=127.0.0.1 port=5989 user=app dbname=postgres sslmode=require sslrootcert=/home/learner/lab/pw7/tls/ca.crt sslcert=/home/learner/lab/pw7/tls/app.crt sslkey=/home/learner/lab/pw7/tls/app.key" -tAc "select 1"
psql: error: connection to server at "127.0.0.1", port 5989 failed: FATAL:  password authentication failed for user "app"
```

A valid certificate and the wrong password is a refusal, and it is the password refusal rather than the certificate one. So the two are checked independently and both are required, and the two messages tell you which half failed. That is the arrangement to reach for when a password alone is not enough and the client is a program rather than a person, since a program can be given a file and cannot be asked to remember anything.

## A certificate instead of a password

The other arrangement is the method that is the certificate, with no password at all, and it has one rule that catches people.

```console runnable
$ printf '%s\n' 'local   all   learner                        trust' 'hostssl all   legacy     127.0.0.1/32        cert' 'local   all   all                            trust' > p1/pg_hba.conf
```

```console runnable
$ pg_ctl -D p1 reload > /dev/null
```

```console runnable
$ until [ "$(psql -w -tAc "select count(*) from pg_hba_file_rules where auth_method = 'cert'")" = "1" ]; do sleep 1; done
```

```console runnable
$ psql -w "host=127.0.0.1 port=5989 user=legacy dbname=postgres sslmode=require sslrootcert=/home/learner/lab/pw7/tls/ca.crt sslcert=/home/learner/lab/pw7/tls/app.crt sslkey=/home/learner/lab/pw7/tls/app.key" -tAc "select 1"
psql: error: connection to server at "127.0.0.1", port 5989 failed: FATAL:  certificate authentication failed for user "legacy"
```

```console runnable
$ grep -E "certificate authentication failed" p1/pg.log | tail -1
FATAL:  certificate authentication failed for user "legacy"
```

A valid certificate, signed by the authority the server trusts, presented to a record that asks for exactly that, and refused. The certificate says one name and the role is another, and that method requires them to be equal, which is the whole of it. The module on client authentication covers the mapping file that lets them differ.

The thing to take from this section is that both of the certificate arrangements tie a role name to a certificate name, so a certificate is not a credential you can hand to any role, and rotating one means issuing a new certificate with the same subject rather than editing anything in the database.

## The same job in MySQL

The review half of this lesson works there too and was the subject of the module on client authentication, so this section is about the half Postgres cannot do, which is the rotation.

MySQL can have two passwords valid at once. That single feature removes the window the Postgres section ended on, and it is worth the length.

```console runnable
$ mysql learner -e "create user pw1@localhost identified by 'labpass'"
```

```console runnable
$ MYSQL_PWD=labpass mysql -NB -h localhost -u pw1 -e "select 'the only password'"
the only password
```

One account, one password, working. Now the change, with three words on the end.

```console runnable
$ mysql learner -e "alter user pw1@localhost identified by 'labpass2' retain current password"
```

```console runnable
$ MYSQL_PWD=labpass2 mysql -NB -h localhost -u pw1 -e "select 'the new one works'"
the new one works
```

```console runnable
$ MYSQL_PWD=labpass mysql -NB -h localhost -u pw1 -e "select 'and so does the old one'"
and so does the old one
```

Both. The new password works and so does the old one, from the same account, at the same time. The old one is kept in a second slot on the account rather than replacing the first, which is what those three words asked for.

The account's own row says so, without printing either of them.

```console runnable
$ mysql learner -t -e "select user, host, coalesce(json_contains_path(user_attributes, 'one', '$.additional_password'), 0) as has_second_password from mysql.user where user = 'pw1'"
+------+-----------+---------------------+
| user | host      | has_second_password |
+------+-----------+---------------------+
| pw1  | localhost |                   1 |
+------+-----------+---------------------+
```

A boolean out of a path test on the attributes column, which is where the second password lives and which must never be selected whole for the same reason the Postgres verifier must not be. The useful reading is whether the slot is occupied, not what is in it.

Then the second half of the rotation, which is the step that is easy to forget and is the one that matters.

```console runnable
$ mysql learner -e "alter user pw1@localhost discard old password"
```

```console runnable
$ MYSQL_PWD=labpass mysql -NB -h localhost -u pw1 -e "select 1"
ERROR 1045 (28000): Access denied for user 'pw1'@'localhost' (using password: YES)
```

```console runnable
$ MYSQL_PWD=labpass2 mysql -NB -h localhost -u pw1 -e "select 'still here'"
still here
```

```console runnable
$ mysql learner -t -e "select user, host, coalesce(json_contains_path(user_attributes, 'one', '$.additional_password'), 0) as has_second_password from mysql.user where user = 'pw1'"
+------+-----------+---------------------+
| user | host      | has_second_password |
+------+-----------+---------------------+
| pw1  | localhost |                   0 |
+------+-----------+---------------------+
```

The old password stops working at that statement and not before, so the sequence for a rotation with no failures is to set the new password while retaining the current one, deploy the new password everywhere at whatever pace suits, confirm that nothing is still using the old one, and then discard it. The window is as long as you want it to be, and the only state to watch is that boolean, because an account left with two valid passwords for a year is an account whose old password is still a credential.

Three more properties that have no Postgres equivalent at all, which together are a password policy on the account rather than in the application.

```console runnable
$ mysql learner -e "create user pw2@localhost identified by 'labpass' password history 1"
```

```console runnable
$ mysql learner -e "alter user pw2@localhost identified by 'labpass'"
ERROR 3638 (HY000) at line 1: Cannot use these credentials for 'pw2@localhost' because they contradict the password history policy
```

```console runnable
$ mysql learner -e "alter user pw2@localhost identified by 'labpass2'"
```

The history count refuses a password the account has used before, by comparing against the stored old verifiers, and the refusal says which policy it contradicts. The error number is worth noting because it is the one an application will see if it generates a password it has used.

```console runnable
$ mysql learner -e "alter user pw2@localhost password require current"
```

```console runnable
$ MYSQL_PWD=labpass2 mysql -h localhost -u pw2 -e "alter user user() identified by 'labpass3'"
ERROR 3892 (HY000) at line 1: Current password needs to be specified in the REPLACE clause in order to change it.
```

```console runnable
$ MYSQL_PWD=labpass2 mysql -NB -h localhost -u pw2 -e "alter user user() identified by 'labpass3' replace 'labpass2'; select 'changed'"
changed
```

And the last one requires the account to prove it knows its current password before changing it, which is the thing that makes a stolen session useless for taking over an account. The first attempt names what is missing and the second supplies it in a clause.

```console runnable
$ mysql learner -t -e "select user, host, password_reuse_history, password_require_current, password_expired from mysql.user where user = 'pw2'"
+------+-----------+------------------------+--------------------------+------------------+
| user | host      | password_reuse_history | password_require_current | password_expired |
+------+-----------+------------------------+--------------------------+------------------+
| pw2  | localhost |                      1 | Y                        | N                |
+------+-----------+------------------------+--------------------------+------------------+
```

The three columns read back on the account, which is where a review of a MySQL cluster looks for all of this. Postgres has none of these three: no history, no reuse interval, and no way to require the current password, because its password statement is an ordinary role alteration and anything that may run it may run it without proving anything.

```console runnable
$ mysql learner -e "drop user pw1@localhost"
```

```console runnable
$ mysql learner -e "drop user pw2@localhost"
```

## And in SQLite

There is no password and no transport, which the earlier lessons of this module established, and there is one measurement worth making because the pragma people reach for appears to work.

```console runnable
$ sqlite3 shop.db "pragma key = 'labpass'; select count(*) from orders;"
1
```

A count came back. The pragma was accepted, nothing was encrypted, and the database was read exactly as it would have been without it. The pragma for a key belongs to the commercial encryption extension and to one or two third-party builds, and in a standard build an unknown pragma is silently ignored rather than refused, which means a program that opens a database with a key and gets no error has learned nothing about whether its data is encrypted.

```console runnable
$ sqlite3 shop.db "pragma cipher_version;"
```

Empty rather than a version, which is the check: a build with encryption answers that pragma and a standard one does not.

```console runnable
$ stat -c '%a %n' shop.db
600 shop.db
```

So the whole of this lesson in SQLite is the mode of the file, and a database that must be unreadable to other accounts on the machine is a file with a mode and a directory, and a database that must be unreadable to somebody who can read the disk needs either a build with the extension in it or encryption underneath the file system.

## What to remember

One query over the role catalog is the whole review: whether each role may log in, whether it has a verifier, which kind, and whether its expiry has passed. Write the method as a pattern test returning a constant, so the review never prints a verifier.

The setting that chooses the verifier format applies only when a password is set, so a cluster configured for the modern method can still hold legacy verifiers and only setting those passwords again replaces them.

A role with no verifier is not a role that cannot connect, and finding out whether that matters means crossing the review table with the authentication file, since a hole is a role whose matching record demands less than the role can prove.

A legacy verifier against a record naming the modern method fails with a message that says nothing about verifiers, and the method column of the review is what predicts it.

Whether a session is encrypted is a fact about that session, not a setting, and the view with one row per backend reports the version, the cipher and the bit count that were actually negotiated.

A session over the Unix socket is never encrypted and has a row with the flag false, so the number worth watching is the count of unencrypted sessions above the number of socket sessions.

Requiring an encrypted transport for one role takes two records, the encrypted one naming the role and its method and a plain one naming the same role and rejecting it, because a record that requires encryption declines to match rather than refusing.

A password is checked once at authentication and never again, so changing it does not disturb a session that is already connected and is only noticed by the next connection.

Postgres cannot have two passwords valid at once, so a rotation has a window at the moment the statement commits, and the ways around it are to deploy first, to use a second role, or to authenticate with a certificate.

Setting a password to nothing removes the verifier and leaves the role able to log in, which is a role that cannot authenticate by password and may be able to authenticate another way.

A certificate option on a password record asks for both, the two refusals name which half failed, and the strict form requires the certificate's common name to equal the role name.

MySQL can retain the current password while setting a new one, which makes the window as long as you choose, and the step that ends the rotation is the one that discards the old password.

MySQL has password history, a reuse interval and a requirement to supply the current password, all per account; Postgres has none of the three, because its password statement is an ordinary role alteration.

In a standard SQLite build the pragma for an encryption key is silently ignored, so a program that sets one and gets no error has learned nothing, and the check is whether the build answers the pragma that names its cipher version.

```quiz
id: pw-q1
question: Why should a review of a cluster's roles derive the password method from a pattern test rather than selecting the verifier?
options:
  - text: Because the verifier is a credential, and a review that prints one has to be shredded
    correct: true
    explain: The catalog has one column for the verifier and no column naming its kind, so the kind has to come from the verifier itself. A pattern test returning a constant answers the question without the value ever appearing in the output.
  - text: Because selecting the verifier column requires superuser privileges
    why: Reading that catalog does require privilege, and the reason to avoid printing the value is that it is a credential rather than that it is unreadable.
  - text: Because the verifier does not say which method made it
    why: It does, in its first field, which is exactly why a pattern test works.
  - text: Because the method is stored in a separate column anyway
    why: There is no such column. That is why the method has to be derived.
```

```quiz
id: pw-q2
question: A cluster has the modern password method configured, and one role still has a legacy verifier. What put it there?
options:
  - text: The role's password was set while the setting named the legacy method, and changing the setting does not re-encrypt anything
    correct: true
    explain: The setting applies at the moment a password is set and does nothing to one that already exists. Only setting that role's password again replaces its verifier.
  - text: The role was created before the modern method existed and cannot be upgraded
    why: It can, by setting its password again, which is the whole fix.
  - text: The server rewrites verifiers lazily and has not reached that role yet
    why: Nothing rewrites verifiers. There is no such process.
  - text: The role's record in the authentication file names the legacy method
    why: The file decides what is asked of a connection, not what is stored in the catalog.
```

```quiz
id: pw-q3
question: Your review finds a role that can log in and has no verifier. When is that a hole?
options:
  - text: When some record it can match uses a method that does not check a password
    correct: true
    explain: A role with no verifier cannot authenticate by password, which is harmless on its own. It becomes a hole when a record that matches it asks for nothing, and answering that needs the review table crossed with the file.
  - text: Always, because a role that can log in must have a password
    why: The administrative role a cluster is created with usually has no password and authenticates over the socket, which is normal.
  - text: Never, because without a verifier no password will be accepted
    why: A record whose method asks for nothing lets it in with no password at all, which this lesson measured.
  - text: Only if the role is a superuser
    why: The attribute changes how bad it is, not whether the connection succeeds.
```

```quiz
id: pw-q4
question: What does the per-backend TLS view tell you that the server's settings cannot?
options:
  - text: The version, cipher and key length this particular session actually negotiated
    correct: true
    explain: The settings say what is permitted. The negotiation happens between one client and the server, so the only way to know what a connection used is to ask about that connection.
  - text: Which clients are allowed to connect without encryption
    why: That is the authentication file's job, and the view reports what happened rather than what is allowed.
  - text: Whether the server's certificate is still valid
    why: The view reports the connection, not the certificate's dates.
  - text: Nothing the settings do not; it is a convenience view over them
    why: A cipher is the result of a negotiation and appears in no setting.
```

```quiz
id: pw-q5
question: On a cluster with TLS configured, you find sessions whose encryption flag is false. Which of them is expected?
options:
  - text: The ones over the Unix socket, which is never encrypted and is protected by the mode of its directory instead
    correct: true
    explain: Every backend has a row in that view and a socket session has the flag false with the rest null. The number worth watching is the count of unencrypted sessions above the number of socket sessions.
  - text: None of them, since configuring TLS encrypts every session
    why: It permits encryption. A client that asks for none, over a record that allows none, gets none.
  - text: The ones belonging to superusers, which bypass the setting
    why: No attribute exempts a session from encryption. The transport decides.
  - text: The ones that were open before TLS was turned on
    why: Turning it on requires a reload and existing sessions keep their transport, which is true and is not what this reading shows, since the socket sessions are the explanation.
```

```quiz
id: pw-q6
question: Why does requiring an encrypted transport for one role take two records rather than one?
options:
  - text: Because a record that requires encryption declines to match an unencrypted connection, which lets the search fall through to a later record
    correct: true
    explain: Declining to match is not refusing. Without a second record naming the same role and rejecting it, an unencrypted connection carries on down the file to whatever catch-all is there.
  - text: Because the first record handles the password and the second handles the transport
    why: One record does both. The second exists only to catch the connections the first declined to match.
  - text: Because a record cannot name both a type and a method
    why: Every record names both.
  - text: Because the server needs a plain record to negotiate the upgrade to an encrypted connection
    why: The upgrade is part of the protocol and needs no record of its own.
```

```quiz
id: pw-q7
question: You change an application role's password while the application is connected. What happens to the open sessions?
options:
  - text: Nothing, because a password is checked once at authentication and never again for the life of the connection
    correct: true
    explain: The change is only noticed by the next connection, which is what makes a rotation survivable for a pool that holds its sessions open and fatal for one that opens a new session with the old password.
  - text: They are terminated, and the application must reconnect with the new password
    why: Nothing terminates them. The server does not revisit the password of a connected session.
  - text: They keep working until their next statement, which is then refused
    why: Statements are not authenticated. Only the connection was.
  - text: They keep working only if the new password was set with a clause that retains the old one
    why: Postgres has no such clause, which is the point of the section this comes from.
```

```quiz
id: pw-q8
question: A record names the modern password method and carries the strict client-certificate option. A client presents a valid certificate and the wrong password. What happens?
options:
  - text: It is refused with the password message, because the two are checked independently and both are required
    correct: true
    explain: That is what makes the arrangement two factors rather than one, and the two refusals tell you which half failed, one naming the missing certificate and the other naming the password.
  - text: It connects, because a valid certificate satisfies the record
    why: The option is an addition to the method rather than a replacement for it.
  - text: It is refused with the certificate message, since the certificate is checked last
    why: The certificate was valid. The message names the half that failed, which was the password.
  - text: It connects, with a warning in the log
    why: There is no such warning and no connection.
```

```quiz
id: pw-q9
question: In MySQL, what ends a rotation that used the clause retaining the current password?
options:
  - text: The statement that discards the old password, which is when the old one stops working
    correct: true
    explain: Until that statement runs both passwords are valid, so the window is as long as you choose. An account left in that state has an old password that is still a credential, which is why the attribute boolean is worth watching.
  - text: The reuse interval expiring, after which the old password is dropped automatically
    why: Nothing drops it automatically. The second slot stays occupied until the account is altered.
  - text: The next time the account connects with the new password
    why: Connecting changes nothing about either slot.
  - text: Setting the password a third time, which overwrites the retained one
    why: Setting it again without the retaining clause replaces the current password, and the retained slot is cleared only by the statement that discards it.
```

```task
id: pw-review
title: The review, and the role it finds
folder: /home/learner/lab/pw-review
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pw-review
  rm -f /home/learner/lab/pw-review/review.txt /home/learner/lab/pw-review/nopw.txt /home/learner/lab/pw-review/legacy.txt /home/learner/lab/pw-review/detail.txt
goal: |
  Build a cluster on port 6025 whose log line prefix is empty and whose authentication file trusts the role learner over the socket, asks the role a1 and the role a2 for scram-sha-256 over 127.0.0.1, trusts the role a3 over 127.0.0.1, and trusts everybody over the socket. Create four roles: a1 with a scram password, a2 whose password was set while password_encryption named md5, a3 that can log in with no password at all, and a4 that cannot log in and has a password. Use labpass for every password.

  Produce four files:

  1. `review.txt` -- the review of the four roles, one line each, with the name, whether it may log in, whether it has a verifier, and the method written as the word md5 or the word SCRAM-SHA-256 or nothing, separated by pipes, and with no verifier anywhere in the output
  2. `nopw.txt` -- the names of every role in the cluster that may log in and has no verifier, one per line
  3. `legacy.txt` -- the refusal the role a2 gets connecting over 127.0.0.1, with the psql prefix stripped
  4. `detail.txt` -- the one line of the server log that says what was actually wrong with it
hints:
  - 'Derive the method with a case expression testing the verifier against two patterns and returning a constant, so the value itself is never selected.'
  - 'The administrative role the cluster was created with is one of the roles with no verifier, so expect two lines in the second file.'
  - 'Set password_encryption in the same psql invocation that creates a2, with two -c flags.'
  - 'The log line to grep for contains the phrase about not having a valid secret.'
solution: |
  cd /home/learner/lab/pw-review
  rm -f review.txt nopw.txt legacy.txt detail.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "port = 6025" "unix_socket_directories = '/home/learner/lab/pw-review'" "listen_addresses = '127.0.0.1'" >> p/postgresql.conf
  printf '%s\n' 'local   all   learner   trust' 'host    all   a1   127.0.0.1/32   scram-sha-256' 'host    all   a2   127.0.0.1/32   scram-sha-256' 'host    all   a3   127.0.0.1/32   trust' 'local   all   all   trust' > p/pg_hba.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/pw-review
  export PGPORT=6025
  export PGDATABASE=postgres
  psql -w -q -c "create role a1 login password 'labpass'"
  psql -w -q -c "set password_encryption = 'md5'" -c "create role a2 login password 'labpass'"
  psql -w -q -c "create role a3 login"
  psql -w -q -c "create role a4 password 'labpass'"
  psql -w -tAc "select rolname, rolcanlogin, rolpassword is not null, case when rolpassword like 'md5%' then 'md5' when rolpassword like 'SCRAM%' then 'SCRAM-SHA-256' else '' end from pg_authid where rolname in ('a1', 'a2', 'a3', 'a4') order by rolname" > review.txt
  psql -w -tAc "select rolname from pg_authid where rolcanlogin and rolpassword is null order by rolname" > nopw.txt
  PGPASSWORD=labpass psql -w "host=127.0.0.1 port=6025 user=a2 dbname=postgres" -tAc "select 1" 2>&1 | tail -1 | sed -E 's/^psql.*FATAL:  //' > legacy.txt
  grep "does not have a valid" p.log | tail -1 > detail.txt
checks:
  - name: "four roles and four states"
    run: cd /home/learner/lab/pw-review && test -s review.txt && cat review.txt
    expect: |
      a1|t|t|SCRAM-SHA-256
      a2|t|t|md5
      a3|t|f|
      a4|f|t|SCRAM-SHA-256
  - name: "who can log in with nothing"
    run: cd /home/learner/lab/pw-review && test -s nopw.txt && cat nopw.txt
    expect: |
      a3
      learner
  - name: "what the client is told"
    run: cd /home/learner/lab/pw-review && test -s legacy.txt && cat legacy.txt
    expect: |
      password authentication failed for user "a2"
  - name: "and what the log says instead"
    run: cd /home/learner/lab/pw-review && test -s detail.txt && cat detail.txt
    expect: |
      DETAIL:  User "a2" does not have a valid SCRAM secret.
```

```task
id: pw-encrypted
title: Which sessions are encrypted, and with what
folder: /home/learner/lab/pw-encrypted
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pw-encrypted
  rm -f /home/learner/lab/pw-encrypted/mine.txt /home/learner/lab/pw-encrypted/socket.txt /home/learner/lab/pw-encrypted/both.txt /home/learner/lab/pw-encrypted/plain.txt
goal: |
  Build a cluster on port 6026 with TLS on, using a certificate authority you create yourself and a server certificate signed by it for the name localhost. Keep the keys at mode 600. Its authentication file should trust the role learner over the socket, ask the role app for scram-sha-256 over 127.0.0.1 on encrypted connections only, reject the role app over 127.0.0.1 on unencrypted ones, and trust everybody over the socket. Create the role app with the password labpass.

  Produce four files:

  1. `mine.txt` -- what the per-backend TLS view says about an encrypted connection as the role app, with the flag, the version, the cipher and the bit count separated by pipes
  2. `socket.txt` -- the same flag for a session over the Unix socket, which is one letter
  3. `both.txt` -- with one encrypted session held open, the name and the flag for every client backend, one line each, ordered by name
  4. `plain.txt` -- the refusal the role app gets when it connects to the same port with encryption disabled, with the psql prefix stripped
hints:
  - 'Three openssl commands are enough: one for the authority, one for a request, one to sign it.'
  - 'A connection that must be encrypted needs sslmode and the authority certificate in its connection string.'
  - 'Hold a session open with a sleep in the background, and wait for it to appear before reading the view.'
  - 'Kill the held session by process name when you are done, so the reading is not left running.'
solution: |
  cd /home/learner/lab/pw-encrypted
  rm -f mine.txt socket.txt both.txt plain.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p tls
  mkdir -p tls
  openssl req -new -x509 -days 365 -nodes -subj "/CN=lab-ca" -keyout tls/ca.key -out tls/ca.crt > /dev/null 2>&1
  openssl req -new -nodes -subj "/CN=localhost" -keyout tls/server.key -out tls/server.csr > /dev/null 2>&1
  openssl x509 -req -in tls/server.csr -days 365 -CA tls/ca.crt -CAkey tls/ca.key -set_serial 2001 -out tls/server.crt > /dev/null 2>&1
  chmod 600 tls/ca.key tls/server.key
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "port = 6026" "unix_socket_directories = '/home/learner/lab/pw-encrypted'" "listen_addresses = '127.0.0.1'" "ssl = on" "ssl_cert_file = '/home/learner/lab/pw-encrypted/tls/server.crt'" "ssl_key_file = '/home/learner/lab/pw-encrypted/tls/server.key'" >> p/postgresql.conf
  printf '%s\n' 'local   all   learner   trust' 'hostssl all   app   127.0.0.1/32   scram-sha-256' 'host    all   app   127.0.0.1/32   reject' 'local   all   all   trust' > p/pg_hba.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/pw-encrypted
  export PGPORT=6026
  export PGDATABASE=postgres
  psql -w -q -c "create role app login password 'labpass'"
  PGPASSWORD=labpass psql -w "host=127.0.0.1 port=6026 user=app dbname=postgres sslmode=require sslrootcert=/home/learner/lab/pw-encrypted/tls/ca.crt" -tAc "select ssl, version, cipher, bits from pg_stat_ssl where pid = pg_backend_pid()" > mine.txt
  psql -w -tAc "select ssl from pg_stat_ssl where pid = pg_backend_pid()" > socket.txt
  PGPASSWORD=labpass psql -w "host=127.0.0.1 port=6026 user=app dbname=postgres sslmode=require sslrootcert=/home/learner/lab/pw-encrypted/tls/ca.crt" -c "select pg_sleep(60)" > /dev/null 2>&1 &
  until [ "$(psql -w -tAc "select count(*) from pg_stat_activity where usename = 'app'")" = "1" ]; do sleep 1; done
  psql -w -tAc "select a.usename, s.ssl from pg_stat_activity a join pg_stat_ssl s on s.pid = a.pid where a.backend_type = 'client backend' order by a.usename" > both.txt
  pkill -x psql
  PGPASSWORD=labpass psql -w "host=127.0.0.1 port=6026 user=app dbname=postgres sslmode=disable" -tAc "select 1" 2>&1 | tail -1 | sed -E 's/^psql.*FATAL:  //' > plain.txt
checks:
  - name: "what one connection negotiated"
    run: cd /home/learner/lab/pw-encrypted && test -s mine.txt && cat mine.txt
    expect: |
      t|TLSv1.3|TLS_AES_256_GCM_SHA384|256
  - name: "and what the socket did not"
    run: cd /home/learner/lab/pw-encrypted && test -s socket.txt && cat socket.txt
    expect: |
      f
  - name: "two sessions, two answers"
    run: cd /home/learner/lab/pw-encrypted && test -s both.txt && cat both.txt
    expect: |
      app|t
      learner|f
  - name: "the record that catches the rest"
    run: cd /home/learner/lab/pw-encrypted && test -s plain.txt && cat plain.txt
    expect: |
      pg_hba.conf rejects connection for host "127.0.0.1", user "app", database "postgres", no encryption
```

```task
id: pw-rotate
title: A password changed under a live session, and two at once
folder: /home/learner/lab/pw-rotate
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pw-rotate
  rm -f /home/learner/lab/pw-rotate/survived.txt /home/learner/lab/pw-rotate/old.txt /home/learner/lab/pw-rotate/new.txt /home/learner/lab/pw-rotate/mysql.txt
goal: |
  Build a cluster on port 6027 whose authentication file trusts the role learner over the socket, asks the role app for scram-sha-256 over 127.0.0.1, and trusts everybody over the socket, with the role app holding the password labpass. Open a session as app that sleeps, change its password to labpass2, and measure what happened to the open session and to new ones. Then do the MySQL half on the course server with an account pwt1 at localhost.

  Produce four files:

  1. `survived.txt` -- the number of sessions belonging to app after the password has been changed, which is one digit
  2. `old.txt` -- the refusal a new connection with the old password gets, with the psql prefix stripped
  3. `new.txt` -- the name a new connection with the new password reports
  4. `mysql.txt` -- three lines from the MySQL account, which is created with labpass and then given labpass2 while retaining the current password: first the words that come back when it connects with the old password, then whether its attributes column is occupied, then the refusal it gets with the old password after the old password has been discarded
hints:
  - 'Hold the session with a sleep in the background and wait for it to appear before changing anything.'
  - 'Count the sessions from a socket connection, not from a new one as app, or the count will be wrong.'
  - 'The MySQL clause is three words on the end of the statement that sets the new password.'
  - 'Report the second password with a test for null on the attributes column rather than selecting it, since it holds a credential.'
solution: |
  cd /home/learner/lab/pw-rotate
  rm -f survived.txt old.txt new.txt mysql.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "port = 6027" "unix_socket_directories = '/home/learner/lab/pw-rotate'" "listen_addresses = '127.0.0.1'" >> p/postgresql.conf
  printf '%s\n' 'local   all   learner   trust' 'host    all   app   127.0.0.1/32   scram-sha-256' 'local   all   all   trust' > p/pg_hba.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/pw-rotate
  export PGPORT=6027
  export PGDATABASE=postgres
  psql -w -q -c "create role app login password 'labpass'"
  PGPASSWORD=labpass psql -w "host=127.0.0.1 port=6027 user=app dbname=postgres" -c "select pg_sleep(60)" > /dev/null 2>&1 &
  until [ "$(psql -w -tAc "select count(*) from pg_stat_activity where usename = 'app'")" = "1" ]; do sleep 1; done
  psql -w -q -c "alter role app password 'labpass2'"
  psql -w -tAc "select count(*) from pg_stat_activity where usename = 'app'" > survived.txt
  PGPASSWORD=labpass psql -w "host=127.0.0.1 port=6027 user=app dbname=postgres" -tAc "select 1" 2>&1 | tail -1 | sed -E 's/^psql.*FATAL:  //' > old.txt
  PGPASSWORD=labpass2 psql -w "host=127.0.0.1 port=6027 user=app dbname=postgres" -tAc "select current_user" > new.txt
  pkill -x psql
  mysql learner -e "drop user if exists pwt1@localhost"
  mysql learner -e "create user pwt1@localhost identified by 'labpass'"
  mysql learner -e "alter user pwt1@localhost identified by 'labpass2' retain current password"
  MYSQL_PWD=labpass mysql -NB -h localhost -u pwt1 -e "select 'the old one still works'" > mysql.txt
  mysql learner -NB -e "select user_attributes is not null from mysql.user where user = 'pwt1'" >> mysql.txt
  mysql learner -e "alter user pwt1@localhost discard old password"
  MYSQL_PWD=labpass mysql -NB -h localhost -u pwt1 -e "select 1" >> mysql.txt 2>&1
  mysql learner -e "drop user pwt1@localhost"
checks:
  - name: "the session that did not notice"
    run: cd /home/learner/lab/pw-rotate && test -s survived.txt && cat survived.txt
    expect: |
      1
  - name: "the password that stopped working"
    run: cd /home/learner/lab/pw-rotate && test -s old.txt && cat old.txt
    expect: |
      password authentication failed for user "app"
  - name: "and the one that started"
    run: cd /home/learner/lab/pw-rotate && test -s new.txt && cat new.txt
    expect: |
      app
  - name: "two passwords, then one"
    run: cd /home/learner/lab/pw-rotate && test -s mysql.txt && cat mysql.txt
    expect: |
      the old one still works
      1
      ERROR 1045 (28000): Access denied for user 'pwt1'@'localhost' (using password: YES)
```
