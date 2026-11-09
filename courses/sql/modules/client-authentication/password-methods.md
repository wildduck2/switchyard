---
id: password-methods
title: "Password methods"
summary: "The four methods that ask for a password, the one verifier worth storing, and every way the server can say the password was wrong."
minutes: 50
objectives:
  - "Store a password as a SCRAM verifier and say what the parts of that verifier are."
  - "Tell the four password methods apart, and say which of them sends the password over the connection."
  - "Read the log line that says why an authentication failed, which is the only place the real reason appears."
  - "Set a password without putting its plaintext in the server log, and find every role still holding an md5 verifier."
  - "Use the client side settings that refuse a weak method, and compare all of it with the two other engines."
---

The previous lesson was about choosing a record. This one is about the last field of the record, for the four methods that ask the client for a password. There are more methods than four and the rest of the module covers them, but these are the ones almost every deployment uses, and the differences between them are the difference between a password that cannot be stolen from the network and one that can.

Two things have to be right. The server has to store something it can check a password against, and the method on the matching record has to be one that uses that stored thing well. Those are separate decisions, they are made in separate places, and getting one right and the other wrong is the commonest authentication problem there is.

The cluster is its own, on port 5611, and it logs with no line prefix so that the log lines quoted here are exactly what the server wrote.

```console runnable
$ initdb -D pg -U learner --locale=C --encoding=UTF8 2>&1 | tail -2
    pg_ctl -D pg -l logfile start
```

```console runnable
$ printf 'autovacuum = off\nlog_line_prefix = %s\n' "''" >> pg/postgresql.conf
```

```console runnable
$ pg_ctl -D pg -l pg.log -o "-p 5611 -k /home/learner/lab/pw" start | tail -1
server started
```

```console runnable
$ export PGHOST=/home/learner/lab/pw PGPORT=5611 PGDATABASE=postgres
```

## Where the password lives

A role's password is not stored. What is stored is a verifier, which is a value derived from the password that lets the server check a password without being able to recover it. The setting that decides which kind of verifier a new password gets is `password_encryption`, and it is a client default in the sense the module on [[configuration]] used, so it can be set per session and per role.

```console runnable
$ psql -c "select name, setting, boot_val, context from pg_settings where name in ('password_encryption', 'scram_iterations')"
        name         |    setting    |   boot_val    | context 
---------------------+---------------+---------------+---------
 password_encryption | scram-sha-256 | scram-sha-256 | user
 scram_iterations    | 4096          | 4096          | user
(2 rows)
```

```console runnable
$ psql -tAq -c "select enumvals::text from pg_settings where name = 'password_encryption'"
{md5,scram-sha-256}
```

Two values are accepted and the default is the good one. The second setting is the work factor, which the next section is about.

```console runnable
$ psql -q -c "create role s1 login password 'labpass'"
```

```console runnable
$ psql -c "select rolname, substring(rolpassword, 1, 19) as prefix, length(rolpassword) as len from pg_authid where rolname = 's1'"
 rolname |       prefix        | len 
---------+---------------------+-----
 s1      | SCRAM-SHA-256$4096: | 133
(1 row)
```

That is a SCRAM verifier, and the prefix is the whole of what is worth knowing about it. `SCRAM-SHA-256` is the algorithm, `4096` is the number of iterations the derivation ran, and after the colon come a random salt and two keys, all base64, separated by dollar signs and colons. A hundred and thirty three characters in total for the default iteration count.

The salt is the reason two roles with the same password have different verifiers, and the iteration count is the reason checking one costs real time. Neither the password nor anything that can be replayed as a password is in there, which is the property that makes a stolen verifier much less useful than a stolen password.

The verifier is in `pg_authid`, and only there. The view most people read is `pg_roles`, which is the same table with the password column replaced by a constant.

```console runnable
$ psql -tAq -c "select rolname || ' ' || rolpassword from pg_roles where rolname = 's1'"
s1 ********
```

```console runnable
$ psql -tAq -c "select has_table_privilege('public', 'pg_authid', 'select') as public_may_read"
f
```

So the row exists for every role and the verifier is readable only by a superuser. A monitoring query that reads `pg_roles` will never see one, which is the right default and also the reason an audit of password types has to be run as a superuser.

## scram-sha-256 in use

The method that goes with a SCRAM verifier is `scram-sha-256`. It is a challenge and response exchange in which the password itself never crosses the connection, the server proves it knows the verifier and the client proves it knows the password, and a recorded exchange cannot be replayed.

```console runnable
$ printf 'local all learner trust\nlocal all all     scram-sha-256\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload | tail -1
server signaled
```

```console runnable
$ PGPASSWORD=labpass psql -w -U s1 -tAq -c "select current_user"
s1
```

A password passed in the environment, which is the only way to supply one without a terminal. The `-w` flag tells the client never to prompt, which is what you want in anything scripted, because a client that prompts in a script hangs instead of failing.

```console runnable
$ PGPASSWORD=wrong psql -w -U s1 -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*'
FATAL:  password authentication failed for user "s1"
```

The client error is the same sentence for every wrong password, and deliberately so. It does not say whether the role exists, whether it has a password, or whether the password was close. The real reason is in the server log, as a detail line under the failure, and the first one is worth reading because it names the record that was used.

```console runnable
$ grep 'Connection matched' pg.log | tail -1
DETAIL:  Connection matched file "/home/learner/lab/pw/pg/pg_hba.conf" line 2: "local all all     scram-sha-256"
```

```console runnable
$ psql -w -U s1 -tAq -c "select 1" 2>&1 | head -1
psql: error: connection to server on socket "/home/learner/lab/pw/.s.PGSQL.5611" failed: fe_sendauth: no password supplied
```

With no password available at all the client does not even try. That error comes from the client library rather than the server, which is why it does not look like the others and why it says `fe_sendauth` rather than `FATAL`.

```console runnable
$ psql -q -c "create role s4 login"
```

```console runnable
$ PGPASSWORD=labpass psql -w -U s4 -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*'
FATAL:  password authentication failed for user "s4"
```

```console runnable
$ grep 'no password assigned' pg.log | tail -1
DETAIL:  User "s4" has no password assigned.
```

A role with no password at all gets the same refusal as a role with the wrong password, and only the log says which it was. That distinction matters because the two have different fixes, and a reader who sees only the client error will go looking for a typo in a password that was never set.

## The other three password methods

`md5` is the old method and the verifier it uses is a hash of the password and the role name. The server will still produce one, with a warning that says what is coming.

```console runnable
$ psql -q -c "set password_encryption = 'md5'" -c "create role s2 login password 'labpass'" 2>&1 | head -3
WARNING:  setting an MD5-encrypted password
DETAIL:  MD5 password support is deprecated and will be removed in a future release of PostgreSQL.
HINT:  Refer to the PostgreSQL documentation for details about migrating to another password type.
```

```console runnable
$ psql -c "select rolname, left(rolpassword, 3) as kind, length(rolpassword) as len from pg_authid where rolname in ('s1', 's2') order by rolname"
 rolname | kind | len 
---------+------+-----
 s1      | SCR  | 133
 s2      | md5  |  35
(2 rows)
```

Thirty five characters, being the three letter tag and thirty two hexadecimal digits. There is no salt but the role name, no iteration count, and nothing that makes a stolen verifier expensive to attack. It is also directly usable as a password by anybody who steals it, because the md5 exchange is built on exactly that value, which is the difference that matters.

A role whose verifier is md5 cannot authenticate against a `scram-sha-256` record at all, because the server has nothing to run the exchange with.

```console runnable
$ PGPASSWORD=labpass psql -w -U s2 -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*'
FATAL:  password authentication failed for user "s2"
```

```console runnable
$ grep 'SCRAM secret' pg.log | tail -1
DETAIL:  User "s2" does not have a valid SCRAM secret.
```

That detail line is the one to recognise during a migration, because it is the only thing that distinguishes this from a wrong password. The fix is not a configuration change but setting the password again with `password_encryption` at its default, which cannot be done from the stored verifier and therefore needs the password.

The `md5` method goes the other way around and is more forgiving than it looks. Given a role whose verifier is SCRAM, the server quietly performs a SCRAM exchange instead, so a record that says `md5` accepts both kinds.

```console runnable
$ printf 'local all learner trust\nlocal all all     md5\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.4; PGPASSWORD=labpass psql -w -U s2 -tAq -c "select current_user"
s2
```

```console runnable
$ PGPASSWORD=labpass psql -w -U s1 -tAq -c "select current_user"
s1
```

That forgiveness is why `md5` survives in so many files. It works for everybody, so nobody notices that half the cluster is authenticating weakly. The point of writing `scram-sha-256` in the file is precisely that it does not work for the roles that have not been migrated, which turns a silent weakness into a failure somebody has to fix.

The third method is `password`, which sends the password over the connection as text. Both verifier types work with it, because the server receives the actual password and can check it against anything.

```console runnable
$ printf 'local all learner trust\nlocal all all     password\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.4; PGPASSWORD=labpass psql -w -U s1 -tAq -c "select current_user"
s1
```

```console runnable
$ PGPASSWORD=labpass psql -w -U s2 -tAq -c "select current_user"
s2
```

Which is the method never to use without TLS, and with TLS is still the method to reach for only when a client library is too old to do anything better. The encryption half of that is the subject of a later lesson in this module.

The fourth is `trust`, which asks for nothing, and `reject`, which is its opposite. Neither looks at a password or a verifier. They were both in the previous lesson, and the thing to hold on to is that `trust` ignores everything in this lesson, including a role with an expired password.

## The iteration count

`scram_iterations` is the work factor. It is written into each verifier when the verifier is made, so changing the setting changes nothing about existing passwords, and a cluster can hold verifiers at several different counts at once.

```console runnable
$ printf 'local all learner trust\nlocal all all     scram-sha-256\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.4; psql -q -c "set scram_iterations = 1000" -c "create role i1 login password 'labpass'"
```

```console runnable
$ psql -q -c "set scram_iterations = 100000" -c "create role i2 login password 'labpass'"
```

```console runnable
$ psql -c "select rolname, split_part(rolpassword, ':', 1) as rounds from pg_authid where rolname in ('i1', 'i2', 's1') order by rolname"
 rolname |        rounds        
---------+----------------------
 i1      | SCRAM-SHA-256$1000
 i2      | SCRAM-SHA-256$100000
 s1      | SCRAM-SHA-256$4096
(3 rows)
```

The count is in the verifier where the server can read it, which is what lets the same server check all three. Raising it makes an offline attack on a stolen verifier more expensive by the same factor, and it makes every connection more expensive too, because the derivation runs on both sides of the exchange for every connection made.

```console runnable
$ A=$(date +%s%N)
```

```console runnable
$ for i in 1 2 3 4 5 6 7 8 9 10; do PGPASSWORD=labpass psql -w -U i1 -tAq -c "select 1" > /dev/null; done
```

```console runnable
$ D1=$(( ($(date +%s%N) - A) / 10000000 ))
```

```console runnable
$ A=$(date +%s%N)
```

```console runnable
$ for i in 1 2 3 4 5 6 7 8 9 10; do PGPASSWORD=labpass psql -w -U i2 -tAq -c "select 1" > /dev/null; done
```

```console runnable
$ D2=$(( ($(date +%s%N) - A) / 10000000 ))
```

```console runnable
$ test "$D2" -gt $(( 2 * D1 )) && echo "a hundred thousand rounds cost more than twice as much per connection"
a hundred thousand rounds cost more than twice as much per connection
```

Ten connections at each count, and the comparison rather than the numbers, because the numbers depend entirely on the machine. The shape is what matters. The default of four thousand and ninety six is a deliberately modest number chosen so that a connection pool opening connections constantly does not pay a visible price, and raising it is a reasonable thing to do on a cluster where connections are long lived and a poor one where they are not.

## Setting a password without writing it down

`alter role` takes the password as a string literal, which means the plaintext travels to the server in a statement, and a statement is a thing servers log.

```console runnable
$ psql -q -c "alter system set log_statement = 'ddl'" -c "select pg_reload_conf()" > /dev/null; sleep 0.4; echo logging ddl
logging ddl
```

```console runnable
$ psql -q -c "alter role s4 password 'labpass2'"
```

```console runnable
$ grep 'statement: alter role s4' pg.log | tail -1
LOG:  statement: alter role s4 password 'labpass2'
```

There it is, in the log file, in plain text, for anybody who can read the log. The setting that did it is `log_statement` with the value `ddl`, which an awful lot of clusters run with for perfectly good reasons, and `alter role` counts as a data definition statement.

The answer is to hand the server a verifier instead of a password. The same statement accepts a complete verifier string in place of a plaintext one, recognises it as already encrypted, and stores it as it stands. The client computes it, so the password never leaves the client at all.

```console runnable
$ V=$(psql -tAq -c "select rolpassword from pg_authid where rolname = 's1'")
```

```console runnable
$ psql -q -c "alter role s4 password '$V'"
```

```console runnable
$ grep 'statement: alter role s4' pg.log | tail -1 | sed "s/password '.*/password '<the verifier>'/"
LOG:  statement: alter role s4 password '<the verifier>'
```

```console runnable
$ PGPASSWORD=labpass psql -w -U s4 -tAq -c "select current_user"
s4
```

The statement that was logged holds a verifier, which is not a credential anybody can connect with. The role now has the same password as the role whose verifier was copied, which is what the successful connection proves.

Doing this by hand means computing a SCRAM verifier yourself, and the convenient way is to let a client do it. The `psql` command for changing a password computes the verifier locally and sends only that, which is the reason to use it rather than typing an `alter role` by hand, and the same is true of the password prompt in `createuser`.

```console runnable
$ psql -q -c "alter system set log_statement = 'none'" -c "select pg_reload_conf()" > /dev/null; sleep 0.4; echo back to quiet
back to quiet
```

## Removing, expiring, and auditing

A password can be taken away, and a role with no password cannot authenticate with any of the four methods in this lesson.

```console runnable
$ psql -q -c "alter role s4 password null"
```

```console runnable
$ psql -tAq -c "select rolname || ' has a password: ' || (rolpassword is not null)::text from pg_authid where rolname = 's4'"
s4 has a password: false
```

Separately, a password can be given an expiry date, which is a property of the role rather than of the password and is checked after the password itself has been verified.

```console runnable
$ psql -q -c "alter role s1 valid until '2020-01-01'"
```

```console runnable
$ PGPASSWORD=labpass psql -w -U s1 -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*'
FATAL:  password authentication failed for user "s1"
```

```console runnable
$ grep 'expired password' pg.log | tail -1
DETAIL:  User "s1" has an expired password.
```

```console runnable
$ psql -c "select rolname, rolvaliduntil from pg_authid where rolname = 's1'"
 rolname |     rolvaliduntil      
---------+------------------------
 s1      | 2020-01-01 00:00:00+00
(1 row)
```

```console runnable
$ psql -q -c "alter role s1 valid until 'infinity'"
```

The client sees the same sentence as a wrong password, and again the log is the only place the real reason appears. Note what the date does not do, which is stop an existing session, since this is checked when a connection is made and never again.

The audit query for a cluster being migrated off md5 is three columns and no joins, and it is the only way to find the roles that will break when the file changes.

```console runnable
$ psql -c "select rolname, left(rolpassword, 3) as kind from pg_authid where rolpassword is not null order by rolname"
 rolname | kind 
---------+------
 i1      | SCR
 i2      | SCR
 s1      | SCR
 s2      | md5
(4 rows)
```

Four rows, one of which is a problem. On a real cluster that query is the migration plan.

## The client's side of it

Three client side mechanisms are worth knowing, and all three are things a connecting program controls rather than the server.

The first is where the password comes from. An environment variable is the crude answer and a password file is the better one, holding a line per server with five colon separated fields, which are the host, the port, the database, the user and the password. The default location is in the user's home directory and the location can be given explicitly.

```console runnable
$ printf '/home/learner/lab/pw:5611:*:s1:labpass\n' > pgpass.txt
```

```console runnable
$ chmod 600 pgpass.txt
```

```console runnable
$ PGPASSFILE=/home/learner/lab/pw/pgpass.txt psql -w -U s1 -tAq -c "select current_user"
s1
```

The file's mode is checked, and a file that anybody but its owner can read is ignored rather than refused, with a warning saying why.

```console runnable
$ chmod 644 pgpass.txt
```

```console runnable
$ PGPASSFILE=/home/learner/lab/pw/pgpass.txt psql -w -U s1 -tAq -c "select 1" 2>&1 | head -2
WARNING: password file "/home/learner/lab/pw/pgpass.txt" has group or world access; permissions should be u=rw (0600) or less
psql: error: connection to server on socket "/home/learner/lab/pw/.s.PGSQL.5611" failed: fe_sendauth: no password supplied
```

```console runnable
$ chmod 600 pgpass.txt
```

Which is a kinder failure than it looks, because the warning names the file and the mode it wants, and the error that follows is the ordinary no password one. A reader who sees only the second line will go looking for the wrong thing, which is the argument for not discarding the first.

The second mechanism is the client refusing a method it does not like. A record decides what the server asks for, and until recently a client had no way to say no to a weak request, which meant a client could be talked into sending a plaintext password by a server that asked for one. The `require_auth` connection parameter is the answer. It takes a list of acceptable methods, or a negated list of unacceptable ones.

```console runnable
$ PGPASSWORD=labpass psql -w "user=s1 require_auth=scram-sha-256" -tAq -c "select current_user"
s1
```

```console runnable
$ PGPASSWORD=labpass psql -w "user=s1 require_auth=password" -tAq -c "select 1" 2>&1 | head -2
psql: error: connection to server on socket "/home/learner/lab/pw/.s.PGSQL.5611" failed: authentication method requirement "password" failed: server requested SASL authentication
```

```console runnable
$ PGPASSWORD=labpass psql -w "user=s1 channel_binding=require" -tAq -c "select 1" 2>&1 | head -2
psql: error: connection to server on socket "/home/learner/lab/pw/.s.PGSQL.5611" failed: channel binding required, but SSL not in use
```

The second refusal is a client side error, which is the point. Nothing on the server changed and no connection was made. The third is the related `channel_binding` parameter, which asks for the SCRAM exchange to be bound to the TLS channel so that a server in the middle cannot relay it, and which therefore needs TLS to be in use at all.

The negated form is the useful one in practice, because a list of acceptable methods has to be revisited whenever the server changes and a list saying never send a plaintext password does not.

```console runnable
$ printf 'local all all trust\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.4; psql -w "user=s1 require_auth=none" -tAq -c "select current_user"
s1
```

```console runnable
$ psql -w "user=s1 require_auth=scram-sha-256" -tAq -c "select 1" 2>&1 | head -2
psql: error: connection to server on socket "/home/learner/lab/pw/.s.PGSQL.5611" failed: authentication method requirement "scram-sha-256" failed: server did not complete authentication
```

And the same parameter against a `trust` record, where the first succeeds because no authentication is exactly what was asked for and the second fails because the server never authenticated at all. That second one is the check worth putting in an application's connection string on a cluster being migrated, because it turns a record somebody loosened into a connection failure rather than a silent weakening.

## The same job in MySQL

MySQL puts the method in the account rather than in a file, which the previous lesson established, and the consequence here is that the method and the stored verifier can never disagree. Changing the method rewrites the verifier, because both are set by the same statement.

```console runnable
$ mysql -NB -e "select @@authentication_policy"
*,,
```

The policy setting is a list of three, one per authentication factor, since MySQL supports a password plus up to two more factors. A star in the first position means the server's own default plugin, and the two empty positions mean no second or third factor is required. The old setting that named a single default plugin has been removed in this version, which is worth knowing because every guide written before it recommends setting it.

```console runnable
$ mysql -NB -e "select plugin_name, plugin_status from information_schema.plugins where plugin_name in ('auth_socket', 'caching_sha2_password', 'mysql_native_password', 'sha256_password') order by plugin_name"
auth_socket	ACTIVE
caching_sha2_password	ACTIVE
mysql_native_password	DISABLED
sha256_password	ACTIVE
```

Four plugins and the state of each is the whole story of the last few MySQL versions. `caching_sha2_password` is the default and is roughly the equivalent of SCRAM, with a salted iterated derivation and a cache so that only the first connection from each account pays for the derivation. `sha256_password` is its predecessor. `mysql_native_password` is the old one, equivalent in strength to md5 and with the same stolen verifier problem, and it is not merely deprecated here but disabled, which means the plugin is in the server and will not load.

```console runnable
$ mysql -e "create user 'p1'@'localhost' identified by 'labpass'"
```

```console runnable
$ mysql -NB -e "select user, plugin, length(authentication_string) from mysql.user where user = 'p1'"
p1	caching_sha2_password	70
```

```console runnable
$ mysql -e "create user 'p2'@'localhost' identified with mysql_native_password by 'labpass'" 2>&1 | head -1
ERROR 1524 (HY000) at line 1: Plugin 'mysql_native_password' is not loaded
```

The account was created with the default plugin and the attempt to name the disabled one failed with an error naming the plugin rather than the password, which is the clean refusal. A server that needs the old plugin for an ancient client has to be started with it explicitly enabled, and that is the decision to resist.

```console runnable
$ mysql -h 127.0.0.1 -u p1 -plabpass -NB -e "select current_user()" 2>&1 | grep -v Warning
p1@localhost
```

```console runnable
$ mysql -h 127.0.0.1 -NB -e "select 1" 2>&1 | head -1
ERROR 1698 (28000): Access denied for user 'learner'@'localhost'
```

The second line is the socket method from the previous lesson meeting a TCP connection. The account for `learner` authenticates by operating system credential, which exists only on a socket, so a TCP connection from the same machine as the same user is refused with an error that mentions neither a password nor a plugin.

MySQL then has three things Postgres does not, and they are the reason this half of the lesson is worth reading even if you never touch MySQL.

The first is expiry that demands a change rather than refusing the connection. An expired password lets the client connect in a restricted state where the only statement allowed is the one that sets a new password.

```console runnable
$ mysql -e "alter user 'p1'@'localhost' password expire"
```

```console runnable
$ mysql -NB -e "select user, password_expired, account_locked from mysql.user where user = 'p1'"
p1	Y	N
```

```console runnable
$ mysql -h 127.0.0.1 -u p1 -plabpass -NB -e "select 1" 2>&1 | grep -v Warning | head -1
Please use --connect-expired-password option or invoke mysql in interactive mode.
```

```console runnable
$ mysql -e "alter user 'p1'@'localhost' identified by 'labpass'"
```

The command line client refuses to enter that state without being told to, which is what that message is. The equivalent in Postgres is a `valid until` date in the past, and the difference is that Postgres refuses the connection outright with no way for the client to repair it, which means a password rotation policy in Postgres needs something outside the database to carry it out.

The second is a lockout after repeated failures, which Postgres has nothing like at all.

```console runnable
$ mysql -e "alter user 'p1'@'localhost' failed_login_attempts 2 password_lock_time 1"
```

```console runnable
$ mysql -NB -e "select json_extract(user_attributes, '$.Password_locking') from mysql.user where user = 'p1'"
{"failed_login_attempts": 2, "password_lock_time_days": 1}
```

```console runnable
$ mysql -h 127.0.0.1 -u p1 -pwrong -NB -e "select 1" 2>&1 | grep -v Warning | head -1
ERROR 1045 (28000): Access denied for user 'p1'@'localhost' (using password: YES)
```

```console runnable
$ mysql -h 127.0.0.1 -u p1 -pwrong -NB -e "select 1" 2>&1 | grep -v Warning | head -1
ERROR 3955 (HY000): Access denied for user 'p1'@'localhost'. Account is blocked for 1 day(s) (1 day(s) remaining) due to 2 consecutive failed logins.
```

```console runnable
$ mysql -h 127.0.0.1 -u p1 -plabpass -NB -e "select 1" 2>&1 | grep -v Warning | head -1
ERROR 3955 (HY000): Access denied for user 'p1'@'localhost'. Account is blocked for 1 day(s) (1 day(s) remaining) due to 2 consecutive failed logins.
```

Two wrong passwords and the account is locked for a day, and the third attempt with the correct password is refused as well, which is the whole point and also the hazard. An application with a stale password in its configuration can lock out the account that a human needs in order to fix it. The counters live in a JSON column on the account rather than as separate columns, and clearing the lock is a statement.

```console runnable
$ mysql -e "alter user 'p1'@'localhost' account unlock"
```

```console runnable
$ mysql -h 127.0.0.1 -u p1 -plabpass -NB -e "select current_user()" 2>&1 | grep -v Warning
p1@localhost
```

The third is two passwords at once, which is the feature that makes a password rotation possible without a maintenance window. An account can hold its new password and its previous one simultaneously, so a fleet of application instances can be restarted one at a time and every one of them works throughout.

```console runnable
$ mysql -e "alter user 'p1'@'localhost' identified by 'labpass2' retain current password"
```

```console runnable
$ mysql -h 127.0.0.1 -u p1 -plabpass -NB -e "select 'the old password still works'" 2>&1 | grep -v Warning
the old password still works
```

```console runnable
$ mysql -h 127.0.0.1 -u p1 -plabpass2 -NB -e "select 'and so does the new one'" 2>&1 | grep -v Warning
and so does the new one
```

```console runnable
$ mysql -e "alter user 'p1'@'localhost' discard old password"
```

```console runnable
$ mysql -h 127.0.0.1 -u p1 -plabpass -NB -e "select 1" 2>&1 | grep -v Warning | head -1
ERROR 1045 (28000): Access denied for user 'p1'@'localhost' (using password: YES)
```

The old password stops working at the moment it is discarded and not before. Postgres has no equivalent, and the usual approximation is two roles with the same group membership, which works but means the application's identity changes during the rotation.

The last MySQL piece is a policy on reuse, which is off by default here.

```console runnable
$ mysql -e "show variables like 'password%'"
Variable_name	Value
password_history	0
password_require_current	OFF
password_reuse_interval	0
```

A history length of zero means no check, and a reuse interval of zero means no time based check. Setting either makes the server remember previous verifiers for the account, which is a thing to know about before enabling it, since it means the server is keeping old credentials it would otherwise have discarded.

```console runnable
$ mysql -e "drop user 'p1'@'localhost'"
```

## And in SQLite

The previous lesson established that SQLite has no authentication. It follows that it has no password, and the thing worth checking is that there is nothing in the library that looks like one.

```console runnable
$ sqlite3 s.db "create table t (x int);"
```

```console runnable
$ sqlite3 s.db "select count(*) from pragma_pragma_list where name in ('key', 'rekey', 'cipher');"
0
```

```console runnable
$ sqlite3 s.db "select count(*) from pragma_function_list where name like '%crypt%' or name like '%hash%' or name like '%pass%';"
0
```

No pragma for a key, and no function for hashing or encrypting anything, which rules out both an encrypted file and a credential stored in a table being checked by the engine. Commercial and third party builds exist that add exactly those pragmas, which is why the names are worth knowing, and a stock build does not have them.

```console runnable
$ stat -c '%a %U %n' s.db
644 learner s.db
```

```console runnable
$ rm -f s.db
```

So the protection of a SQLite database is the file's mode and the account that owns it, and an application that wants a password in front of its data has to put one in front of itself. This is the right design for the job SQLite does and the wrong one for the job a server does, which is the whole reason the other two engines have the machinery in this lesson.

## What to remember

A password is never stored. What is stored is a verifier, and `password_encryption` decides which kind a new one gets.

A SCRAM verifier names its algorithm and its iteration count in its first field, then holds a random salt and two keys, and is a hundred and thirty three characters at the default count.

The verifier is in `pg_authid` and nowhere else. `pg_roles` shows a row of asterisks instead, and only a superuser can read the real thing.

The `scram-sha-256` method never sends the password over the connection and a recorded exchange cannot be replayed.

A role whose verifier is md5 cannot authenticate against a `scram-sha-256` record at all, and the log detail says the role does not have a valid SCRAM secret.

The `md5` method accepts a SCRAM verifier by quietly doing a SCRAM exchange instead, which is why it hides an unmigrated cluster rather than exposing one.

The `password` method sends the password as text and works with either verifier, which makes it the method never to use without TLS.

Every wrong password gives the client the same sentence. The reason is in the server log as a detail line, and there are four different ones.

A role with no password, a role with an md5 verifier under a SCRAM record, a wrong password and an expired password are four different failures with one client error between them.

The detail line under a failure also names the file and line number of the record that was used, quoted.

`scram_iterations` is written into each verifier when it is made, so changing it affects only new passwords and a cluster can hold several counts at once.

Raising the iteration count makes an offline attack proportionally dearer and every connection dearer too, which makes it a good trade for long lived connections and a poor one for a pool.

An `alter role` with a plaintext password puts that password in the log on any cluster logging data definition statements.

The same statement accepts a complete verifier in place of a password and stores it as it stands, which is how the plaintext stays on the client.

A `valid until` date in the past refuses new connections and does nothing to existing ones, and the client sees only the ordinary password failure.

The audit query for a migration is a read of `pg_authid` for the first three characters of each verifier.

A password file is ignored rather than refused when its mode lets anybody else read it, and the warning that says so comes before the error that looks like the problem.

The `require_auth` connection parameter lets the client refuse a method, and the negated form is the one worth putting in an application's connection string.

`channel_binding` set to require needs TLS to be in use, since there is no channel to bind to without it.

MySQL keeps the method in the account, so the method and the verifier can never disagree, and changing one rewrites the other.

MySQL's `caching_sha2_password` is the rough equivalent of SCRAM, and `mysql_native_password` is not merely deprecated in this version but disabled, so naming it fails with an error about the plugin.

An account that authenticates by operating system credential cannot be used over TCP at all, and the refusal mentions neither a password nor a plugin.

MySQL lets an expired password connect in a state where the only permitted statement sets a new one, which Postgres has no equivalent of.

MySQL can lock an account after a number of failed attempts, and the correct password is refused while the lock holds, which is a hazard as well as a protection.

MySQL can hold a new password and the previous one at the same time, which makes a rotation across a fleet possible without a maintenance window.

SQLite has no pragma for a key and no function for hashing, so the file's mode is the whole of its protection.

```quiz
id: pw-q1
question: What does PostgreSQL store when you give a role a password?
options:
  - text: A verifier, which can check a password but cannot produce one
    correct: true
  - text: The password itself, encrypted with a key the server holds
    why: Nothing is encrypted and nothing is reversible. A verifier is derived, not encrypted.
  - text: Nothing, because the check is delegated to the operating system
    why: That is the peer method, which is a different mechanism and stores nothing either way.
  - text: A one way hash of the password alone
    why: A SCRAM verifier holds a salt, an iteration count and two derived keys, which a bare hash does not.
explain: The verifier names its algorithm and iteration count, holds a random salt and two keys, and is a hundred and thirty three characters long at the default count.
```

```quiz
id: pw-q2
question: Which view will show you a role's password verifier?
options:
  - text: pg_authid, and only when read by a superuser
    correct: true
  - text: pg_roles, which is the view most tools read
    why: It shows a row of asterisks in that column, which is the whole point of the view existing.
  - text: pg_shadow, which is where it has always been
    why: That is a compatibility view over the same table and is restricted in the same way.
  - text: pg_user_mappings, which holds the credentials for every user
    why: That view is about foreign server credentials and has nothing to do with role passwords.
explain: The real column is in pg_authid, pg_roles replaces it with a constant, and an audit of password types therefore has to be run as a superuser.
```

```quiz
id: pw-q3
question: A role's verifier is md5 and the matching record says scram-sha-256. What happens?
options:
  - text: Authentication fails, and the log says the role has no valid SCRAM secret
    correct: true
  - text: The server falls back to an md5 exchange for that role
    why: The fallback goes the other way. An md5 record accepts a SCRAM verifier, not the reverse.
  - text: The server upgrades the stored verifier on the next successful connection
    why: Nothing is upgraded automatically, because upgrading needs the password and the server never has it.
  - text: It succeeds, since md5 and SCRAM both derive from the same password
    why: A SCRAM exchange needs the SCRAM verifier's salt and keys, which an md5 verifier does not contain.
explain: This is the failure to recognise during a migration, because the client sees only the ordinary password error and the fix is to set the password again rather than to change any configuration.
```

```quiz
id: pw-q4
question: Why is writing scram-sha-256 in pg_hba.conf better than writing md5, given that md5 accepts both kinds of verifier?
options:
  - text: Because md5 accepting both means an unmigrated role authenticates weakly and nobody notices
    correct: true
  - text: Because the md5 method sends the password as text
    why: It does not. The method that sends the password as text is the one called password.
  - text: Because md5 cannot be used over an encrypted connection
    why: Encryption is independent of the method. Any of them can run over TLS.
  - text: Because md5 is slower to check than scram-sha-256
    why: It is faster, having no iteration count at all, which is part of why it is weak.
explain: The strict record turns a silent weakness into a failure somebody has to fix, which is the only reliable way to finish a migration.
```

```quiz
id: pw-q5
question: Where does scram_iterations take effect?
options:
  - text: In each verifier as it is created, so changing the setting affects only new passwords
    correct: true
  - text: At every connection, so changing it changes the cost immediately
    why: The count used is the one in the verifier, which was fixed when the password was set.
  - text: At server start, so it needs a restart to change
    why: It is a client default and can be set per session like password_encryption.
  - text: In the pg_hba.conf record, as an option on the method
    why: The record names a method and the work factor is not one of its options.
explain: The count is written into the verifier's first field where the server reads it back, which is how one cluster can hold verifiers at several different counts and check all of them.
```

```quiz
id: pw-q6
question: You run alter role with a plaintext password on a cluster whose log_statement is ddl. What is the consequence?
options:
  - text: The password is written to the server log in plain text
    correct: true
  - text: Nothing, because the server redacts passwords from logged statements
    why: No redaction happens. The statement is logged exactly as it was received.
  - text: The statement is refused, because a password may not be logged
    why: The server has no such rule and the statement succeeds normally.
  - text: Only the verifier reaches the log, since encryption happens in the client
    why: Encryption happens in the server for a plaintext literal, so the plaintext is what was sent and logged.
explain: Handing the statement a complete verifier instead is the fix, because the client computes it and the plaintext never leaves the client, which is what the psql password command does for you.
```

```quiz
id: pw-q7
question: A password file exists and has the right line, but the client says no password was supplied. What should you check first?
options:
  - text: The file's mode, since a file others can read is ignored with a warning
    correct: true
  - text: The file's owner, since the file must belong to the postgres account
    why: It belongs to the connecting user and the server never reads it at all.
  - text: Whether the server supports password files for this method
    why: The file is purely a client mechanism and the server knows nothing about it.
  - text: Whether the database field matches exactly, since a star is not allowed there
    why: A star is allowed in every field of a line and matches anything.
explain: The warning naming the file and the mode it wants comes immediately before the error that looks like the problem, which is the argument for reading both lines rather than the last one.
```

```quiz
id: pw-q8
question: What does require_auth set to a negated method do?
options:
  - text: It makes the client refuse to continue if the server asks for that method
    correct: true
  - text: It makes the server skip that method when choosing a record
    why: The server's choice is made by pg_hba.conf alone and the client cannot influence it.
  - text: It removes that method from the list the server advertises
    why: Nothing is advertised. The server asks for one method and the client answers or does not.
  - text: It is a hint only, and the connection proceeds either way
    why: The connection fails with a client side error naming the requirement that was not met.
explain: It is the client's only defence against being talked into a weak exchange, and the negated form is the practical one because it does not need revisiting when the server's configuration changes.
```

```quiz
id: pw-q9
question: Which of these does MySQL have and PostgreSQL does not?
options:
  - text: Two passwords valid at once, so a fleet can be rotated without a window
    correct: true
  - text: A verifier that hides the password from anybody reading the catalogue
    why: Both store a derived verifier rather than a password.
  - text: An expiry date on a password
    why: Postgres has valid until, which refuses the connection rather than allowing a restricted one.
  - text: A per connection choice of authentication method
    why: Postgres chooses the method per connection from the file, which is more flexible than MySQL's per account method.
explain: An account can retain its previous password while the new one is in use and discard it afterwards, which Postgres approximates with two roles sharing a group at the cost of the application's identity changing.
```

```task
id: pw-verifier
title: "The verifier and the method"
goal: |
  Build a cluster of your own on port 5612 with a role v1 whose password is stored the default way and a role v2 whose password is stored as md5, both with the password labpass, and write four files.

  1. `kinds.txt` -- two lines, one per role in name order, each holding the role name, the first three characters of its verifier, and the verifier's length, separated by spaces.
  2. `scram.txt` -- two lines, being what v1 reports as the current user when it connects with the right password against a record whose method is scram-sha-256, and the FATAL line it gets with the wrong one.
  3. `detail.txt` -- the detail line the log holds after v2 tries the same record.
  4. `rounds.txt` -- the first field of the verifier of a third role v3 created with the iteration count set to twenty thousand.
folder: /home/learner/lab/pw-lab/verifier
setup: |
  mkdir -p /home/learner/lab/pw-lab/verifier
  rm -f /home/learner/lab/pw-lab/verifier/kinds.txt /home/learner/lab/pw-lab/verifier/scram.txt /home/learner/lab/pw-lab/verifier/detail.txt /home/learner/lab/pw-lab/verifier/rounds.txt
hints:
  - 'Set password_encryption in the same psql invocation as the create role, since it is a session setting.'
  - 'Keep a record that lets learner in without a password, because pg_authid is readable only by a superuser.'
  - 'Pass -w to psql so a connection with no usable password fails rather than prompting.'
  - 'The first field of the verifier is everything before the first colon.'
checks:
  - name: two kinds of verifier
    run: cd /home/learner/lab/pw-lab/verifier && test -s kinds.txt && cat kinds.txt
    expect: |
      v1 SCR 133
      v2 md5 35
  - name: the right password and the wrong one
    run: cd /home/learner/lab/pw-lab/verifier && test -s scram.txt && cat scram.txt
    expect: |
      v1
      FATAL:  password authentication failed for user "v1"
  - name: why the md5 role could not
    run: cd /home/learner/lab/pw-lab/verifier && test -s detail.txt && cat detail.txt
    expect: |
      DETAIL:  User "v2" does not have a valid SCRAM secret.
  - name: the count in the verifier
    run: cd /home/learner/lab/pw-lab/verifier && test -s rounds.txt && cat rounds.txt
    expect: |
      SCRAM-SHA-256$20000
timeout: 300
solution: |
  cd /home/learner/lab/pw-lab/verifier
  rm -f kinds.txt scram.txt detail.txt rounds.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/pw-lab/verifier
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\n" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5612 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5612 PGDATABASE=postgres
  psql -w -q -c "create role v1 login password 'labpass'"
  psql -w -q -c "set password_encryption = 'md5'" -c "create role v2 login password 'labpass'" > /dev/null 2>&1
  psql -w -tAq -c "select rolname || ' ' || left(rolpassword, 3) || ' ' || length(rolpassword) from pg_authid where rolname in ('v1', 'v2') order by rolname" > kinds.txt
  printf 'local all learner trust\nlocal all all     scram-sha-256\n' > pg/pg_hba.conf
  pg_ctl -D pg reload > /dev/null; sleep 0.4
  PGPASSWORD=labpass psql -w -U v1 -tAq -c "select current_user" > scram.txt
  PGPASSWORD=wrong psql -w -U v1 -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*' >> scram.txt
  PGPASSWORD=labpass psql -w -U v2 -tAq -c "select 1" > /dev/null 2>&1
  grep 'SCRAM secret' pg.log | tail -1 > detail.txt
  psql -w -q -c "set scram_iterations = 20000" -c "create role v3 login password 'labpass'"
  psql -w -tAq -c "select split_part(rolpassword, ':', 1) from pg_authid where rolname = 'v3'" > rounds.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: pw-safe
title: "Keeping the plaintext off the server"
goal: |
  Build a cluster of your own on port 5613 that logs data definition statements and has no line prefix, with a role w1 whose password is labpass and a role w2 with none, and write four files.

  1. `logged.txt` -- the log line that shows what the server was sent when w1 was created.
  2. `masked.txt` -- two lines, being the log line for an alter role that gave w2 the verifier copied from w1, with everything from the opening quote of the password replaced by the words the verifier in angle brackets, and then what w2 reports as the current user when it connects with the password labpass against a scram-sha-256 record.
  3. `expired.txt` -- two lines, being the FATAL line w1 gets after its password is given a validity date in the past, and the detail line the log holds for it.
  4. `audit.txt` -- one line per role holding a verifier, in name order, each holding the role name and the first three characters of the verifier, after a third role w3 has been created with an md5 password.
folder: /home/learner/lab/pw-lab/safe
setup: |
  mkdir -p /home/learner/lab/pw-lab/safe
  rm -f /home/learner/lab/pw-lab/safe/logged.txt /home/learner/lab/pw-lab/safe/masked.txt /home/learner/lab/pw-lab/safe/expired.txt /home/learner/lab/pw-lab/safe/audit.txt
hints:
  - 'Put log_statement in postgresql.conf before starting, so the create role is logged too.'
  - 'Read the verifier into a shell variable and interpolate it into the alter role statement.'
  - 'A sed substitution from the word password followed by a quote to the end of the line does the masking.'
  - 'Give the validity date as a literal date in the past, and infinity to take it away again.'
checks:
  - name: the plaintext in the log
    run: cd /home/learner/lab/pw-lab/safe && test -s logged.txt && cat logged.txt
    expect: |
      LOG:  statement: create role w1 login password 'labpass'
  - name: a verifier instead, and it works
    run: cd /home/learner/lab/pw-lab/safe && test -s masked.txt && cat masked.txt
    expect: |
      LOG:  statement: alter role w2 password '<the verifier>'
      w2
  - name: an expired password
    run: cd /home/learner/lab/pw-lab/safe && test -s expired.txt && cat expired.txt
    expect: |
      FATAL:  password authentication failed for user "w1"
      DETAIL:  User "w1" has an expired password.
  - name: the migration plan
    run: cd /home/learner/lab/pw-lab/safe && test -s audit.txt && cat audit.txt
    expect: |
      w1 SCR
      w2 SCR
      w3 md5
timeout: 300
solution: |
  cd /home/learner/lab/pw-lab/safe
  rm -f logged.txt masked.txt expired.txt audit.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/pw-lab/safe
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\nlog_statement = 'ddl'\n" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5613 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5613 PGDATABASE=postgres
  psql -w -q -c "create role w1 login password 'labpass'"
  psql -w -q -c "create role w2 login"
  grep 'statement: create role w1' pg.log | tail -1 > logged.txt
  V=$(psql -w -tAq -c "select rolpassword from pg_authid where rolname = 'w1'")
  psql -w -q -c "alter role w2 password '$V'"
  grep 'statement: alter role w2' pg.log | tail -1 | sed "s/password '.*/password '<the verifier>'/" > masked.txt
  printf 'local all learner trust\nlocal all all     scram-sha-256\n' > pg/pg_hba.conf
  pg_ctl -D pg reload > /dev/null; sleep 0.4
  PGPASSWORD=labpass psql -w -U w2 -tAq -c "select current_user" >> masked.txt
  psql -w -q -c "alter role w1 valid until '2020-01-01'"
  PGPASSWORD=labpass psql -w -U w1 -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*' > expired.txt
  grep 'expired password' pg.log | tail -1 >> expired.txt
  psql -w -q -c "set password_encryption = 'md5'" -c "create role w3 login password 'labpass'" > /dev/null 2>&1
  psql -w -tAq -c "select rolname || ' ' || left(rolpassword, 3) from pg_authid where rolpassword is not null order by rolname" > audit.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: pw-client
title: "The client's side, and the other engines"
goal: |
  Build a cluster of your own on port 5614 with a role x1 whose password is labpass and a record whose method is scram-sha-256, and write four files.

  1. `file.txt` -- two lines, being what x1 reports as the current user when its password comes from a password file, and then the first line of the output when the same file is left readable by everybody, with the file's path replaced by the words the file in angle brackets.
  2. `req.txt` -- two lines, being what x1 reports as the current user when it requires the scram-sha-256 method, and the requirement failure from the word authentication onwards when it requires the password method instead.
  3. `mysql.txt` -- three lines, being the plugin MySQL gave an account p3 created with a password, the error from ERROR onwards when that account is altered to use the old native plugin, and the error from ERROR onwards that the correct password gets after one failed attempt on an account allowed one. Drop the account afterwards.
  4. `sqlite.txt` -- two lines, being the number of SQLite pragmas named key, rekey or cipher and the number of functions whose name contains crypt or hash.
folder: /home/learner/lab/pw-lab/client
setup: |
  mkdir -p /home/learner/lab/pw-lab/client
  rm -f /home/learner/lab/pw-lab/client/file.txt /home/learner/lab/pw-lab/client/req.txt /home/learner/lab/pw-lab/client/mysql.txt /home/learner/lab/pw-lab/client/sqlite.txt /home/learner/lab/pw-lab/client/pw.txt
hints:
  - 'A password file line is the host, the port, the database, the user and the password separated by colons, and the file is named to the client by an environment variable.'
  - 'The host field of that line is the socket directory when the connection is over a socket.'
  - 'The failed login attempt count and the lock time are clauses of create user in MySQL.'
  - 'Filter the MySQL warning about a password on the command line out of the output.'
checks:
  - name: a password from a file, and a file left open
    run: cd /home/learner/lab/pw-lab/client && test -s file.txt && cat file.txt
    expect: |
      x1
      WARNING: password file "<the file>" has group or world access; permissions should be u=rw (0600) or less
  - name: the client refusing a method
    run: cd /home/learner/lab/pw-lab/client && test -s req.txt && cat req.txt
    expect: |
      x1
      authentication method requirement "password" failed: server requested SASL authentication
  - name: the plugin, the refusal and the lock
    run: cd /home/learner/lab/pw-lab/client && test -s mysql.txt && cat mysql.txt
    expect: |
      caching_sha2_password
      ERROR 1524 (HY000) at line 1: Plugin 'mysql_native_password' is not loaded
      ERROR 3955 (HY000): Access denied for user 'p3'@'localhost'. Account is blocked for 1 day(s) (1 day(s) remaining) due to 1 consecutive failed logins.
  - name: nothing of the kind in SQLite
    run: cd /home/learner/lab/pw-lab/client && test -s sqlite.txt && cat sqlite.txt
    expect: |
      0
      0
timeout: 300
solution: |
  cd /home/learner/lab/pw-lab/client
  rm -f file.txt req.txt mysql.txt sqlite.txt pw.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log s.db
  T=/home/learner/lab/pw-lab/client
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\n" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5614 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5614 PGDATABASE=postgres
  psql -w -q -c "create role x1 login password 'labpass'"
  printf 'local all learner trust\nlocal all all     scram-sha-256\n' > pg/pg_hba.conf
  pg_ctl -D pg reload > /dev/null; sleep 0.4
  printf '%s:%s:*:x1:labpass\n' "$T" 5614 > pw.txt
  chmod 600 pw.txt
  PGPASSFILE=$T/pw.txt psql -w -U x1 -tAq -c "select current_user" > file.txt
  chmod 644 pw.txt
  PGPASSFILE=$T/pw.txt psql -w -U x1 -tAq -c "select 1" 2>&1 | head -1 | sed "s|\"$T/pw.txt\"|\"<the file>\"|" >> file.txt
  chmod 600 pw.txt
  PGPASSWORD=labpass psql -w "user=x1 require_auth=scram-sha-256" -tAq -c "select current_user" > req.txt
  PGPASSWORD=labpass psql -w "user=x1 require_auth=password" -tAq -c "select 1" 2>&1 | grep -o 'authentication method requirement.*' >> req.txt
  pg_ctl -D pg -m fast stop > /dev/null
  mysql -e "drop user if exists 'p3'@'localhost'" > /dev/null 2>&1
  mysql -e "create user 'p3'@'localhost' identified by 'labpass' failed_login_attempts 1 password_lock_time 1" > /dev/null 2>&1
  mysql -NB -e "select plugin from mysql.user where user = 'p3'" > mysql.txt
  mysql -e "alter user 'p3'@'localhost' identified with mysql_native_password by 'labpass'" 2>&1 | grep -o "ERROR 1524.*" >> mysql.txt
  mysql -h 127.0.0.1 -u p3 -pwrong -NB -e "select 1" > /dev/null 2>&1
  mysql -h 127.0.0.1 -u p3 -plabpass -NB -e "select 1" 2>&1 | grep -o 'ERROR 3955.*' >> mysql.txt
  mysql -e "drop user 'p3'@'localhost'" > /dev/null 2>&1
  sqlite3 s.db "create table t (x int);"
  sqlite3 s.db "select count(*) from pragma_pragma_list where name in ('key', 'rekey', 'cipher');" > sqlite.txt
  sqlite3 s.db "select count(*) from pragma_function_list where name like '%crypt%' or name like '%hash%';" >> sqlite.txt
  rm -f s.db
```
