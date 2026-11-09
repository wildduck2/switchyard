---
id: peer-ident-and-cert
title: "Peer, ident and certificate"
summary: "The three methods that ask for no password at all, and what each of them trusts instead."
minutes: 50
objectives:
  - "Authenticate a local client by its operating system user, and say where that information comes from."
  - "Say why peer, ident and cert each work on only one kind of record, and read the error when they are written on another."
  - "Turn TLS on with a certificate authority of your own and read what the server reports about the connection."
  - "Authenticate a remote client by its certificate, and tell the three ways that can fail apart."
  - "Add a certificate requirement to a password method, and compare all of it with the two other engines."
---

The previous two lessons were about a record and about the four methods that ask for a password. This one is about three methods that ask for no password at all. Each of them trusts something else instead: `peer` trusts the operating system, `ident` trusts a service on the client's machine, and `cert` trusts a certificate authority. They are the methods people reach for when there is no password to manage, and each of them is safe only when the thing it trusts is trustworthy.

They also share a property worth stating before any of them is used. All three are restricted to one kind of record, because each needs something a different kind of connection cannot supply, and writing one on the wrong kind of record produces an error rather than a rule. That is the second half of this lesson and the part most likely to be useful at two in the morning.

The cluster is its own, on port 5621, and it listens on the loopback address as well as its socket, since half of the lesson is about connections that arrive over TCP. It logs with no line prefix so the log lines quoted here are exactly what the server wrote.

```console runnable
$ initdb -D pg -U learner --locale=C --encoding=UTF8 2>&1 | tail -2
    pg_ctl -D pg -l logfile start
```

```console runnable
$ printf 'autovacuum = off\nlog_line_prefix = %s\n' "''" >> pg/postgresql.conf
```

```console runnable
$ pg_ctl -D pg -l pg.log -o "-p 5621 -k /home/learner/lab/pi -h 127.0.0.1" start | tail -1
server started
```

```console runnable
$ export PGHOST=/home/learner/lab/pi PGPORT=5621 PGDATABASE=postgres
```

## peer and the operating system user

The `peer` method asks the kernel who is on the other end of the Unix socket, and compares that name with the role name the client asked for. Nothing is stored, nothing is sent, and there is no password anywhere in the exchange. The server simply reads the credentials the kernel attached to the connection, which the client cannot forge, because it did not write them.

That makes it the strongest method in the module for local connections and completely unavailable for anything else. The file starts with one record using it.

```console runnable
$ printf 'local all all peer\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload | tail -1
server signaled
```

The operating system user here is `learner`, and there is a role of the same name, so a connection asking for that role matches.

```console runnable
$ id -un
learner
```

```console runnable
$ psql -w -tAq -c "select current_user"
learner
```

Now two ordinary login roles, created the way the module on [[roles-and-security]] showed, neither of which is an operating system user on this machine.

```console runnable
$ psql -q -c "create role app login" -c "create role other login"
```

A connection asking for `app` is refused, and the wording names the method. This is the first thing to recognise, because the sentence says nothing about a password and a reader looking for a password problem will not find one.

```console runnable
$ psql -w -U app -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*'
FATAL:  Peer authentication failed for user "app"
```

The detail line says which record was used, exactly as it did for a password failure. The record is the whole explanation: the method on it compares two names and they were different.

```console runnable
$ grep 'Connection matched' pg.log | tail -1
DETAIL:  Connection matched file "/home/learner/lab/pi/pg/pg_hba.conf" line 1: "local all all peer"
```

A role that does not exist at all gives the same sentence, which is worth knowing because it means the error distinguishes neither case.

```console runnable
$ psql -w -U nosuch -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*'
FATAL:  Peer authentication failed for user "nosuch"
```

## Where peer may be written, and where ident goes instead

The credentials `peer` reads are a property of a Unix socket. A TCP connection does not carry them, not even from the same machine, so the method cannot be used on any of the five TCP record types. Writing it on one is not a rule the server will try and fail to apply, it is a line the server refuses to accept at all.

```console runnable
$ printf 'local all all trust\nhost  all all 127.0.0.1/32 peer\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.6; psql -w -tAq -c "select line_number || ' ' || error from pg_hba_file_rules where error is not null"
2 peer authentication is only supported on local sockets
```

The row has an error and no rule number, which is the shape the module on [[configuration]] and the previous lesson both showed for a line that did not parse: the line is counted where it sits in the file and skipped when the records are numbered.

The method for the same job over TCP is `ident`, which asks a service on the client's machine who owns the connection. It is the older mechanism and the one `peer` replaced for local connections, and there is a detail in it that catches people. An `ident` record on a `local` line is not an error, because the server quietly treats it as `peer`.

```console runnable
$ printf 'local all all ident\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.4; psql -w -c "select rule_number, type, auth_method from pg_hba_file_rules"
 rule_number | type  | auth_method 
-------------+-------+-------------
           1 | local | peer
(1 row)
```

The view reports `peer`, not `ident`, which is the server telling you what it will actually do. The connection behaves exactly as it did above.

```console runnable
$ psql -w -tAq -c "select current_user"
learner
```

Over TCP the method means what it says, and what it says is that the server will open a connection back to the client's machine, to port 113, and ask a daemon there which operating system user owns the connecting socket. Nothing on this machine is listening on that port.

```console runnable
$ printf 'local all all trust\nhost  all all 127.0.0.1/32 ident\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.4; psql -w "host=127.0.0.1 user=app connect_timeout=8" -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*'
FATAL:  Ident authentication failed for user "app"
```

That failure arrived immediately, because the connection to port 113 was refused rather than left waiting, and the detail line names the record exactly as before.

```console runnable
$ grep 'Connection matched' pg.log | tail -1
DETAIL:  Connection matched file "/home/learner/lab/pi/pg/pg_hba.conf" line 2: "host  all all 127.0.0.1/32 ident"
```

The whole method rests on trusting a daemon that runs on the client's machine, under the control of whoever administers that machine, to tell the truth about who its users are. On a network where any of those machines might be someone's laptop, that is not a safe thing to trust, and this is why the documentation calls the method insecure and why it appears in almost no modern configuration. It is in the lesson because it is in the file format, and because a record that says `ident` on a `local` line does something other than what it says.

## A certificate authority for the lab

The third method trusts a certificate authority. To use it at all, the server needs TLS turned on, which needs a certificate and a key, and to see what the method actually checks we need more than one client certificate. All of it can be made locally with the `openssl` command, which is how a lab certificate authority is made and is not how a real one is made.

Four commands: a self signed certificate for the authority itself, then a certificate for the server and one for each of two clients, each signed by that authority. The generation prints progress and a request summary to standard error, which is discarded here to keep the output to the point.

```console runnable
$ openssl req -new -x509 -days 365 -noenc -keyout ca.key -out ca.crt -subj "/CN=lab-ca" 2> /dev/null
```

```console runnable
$ openssl req -new -noenc -keyout server.key -out server.csr -subj "/CN=localhost" 2> /dev/null && openssl x509 -req -in server.csr -CA ca.crt -CAkey ca.key -days 365 -out server.crt 2> /dev/null
```

```console runnable
$ openssl req -new -noenc -keyout app.key -out app.csr -subj "/CN=app" 2> /dev/null && openssl x509 -req -in app.csr -CA ca.crt -CAkey ca.key -days 365 -out app.crt 2> /dev/null
```

```console runnable
$ openssl req -new -noenc -keyout other.key -out other.csr -subj "/CN=other" 2> /dev/null && openssl x509 -req -in other.csr -CA ca.crt -CAkey ca.key -days 365 -out other.crt 2> /dev/null
```

The keys matter as much as the certificates, and both Postgres and its client library will refuse to use a key that anybody else on the machine can read. Setting the mode now saves two errors later, although one of each is in this lesson deliberately.

```console runnable
$ chmod 600 ca.key server.key app.key other.key
```

```console runnable
$ stat -c '%a %n' ca.crt ca.key server.crt server.key app.crt app.key
644 ca.crt
600 ca.key
644 server.crt
600 server.key
644 app.crt
600 app.key
```

A certificate is a name and a signature. The two fields worth reading are the subject, which is the name the certificate is about, and the issuer, which is the name of the authority that signed it. The server's certificate is for the name `localhost`, which is the name a client will have to use to verify it.

```console runnable
$ openssl x509 -in server.crt -noout -subject -issuer
subject=CN=localhost
issuer=CN=lab-ca
```

The client certificate is for the name `app`, which is a role name, and that is the whole of what the `cert` method will check.

```console runnable
$ openssl x509 -in app.crt -noout -subject -issuer
subject=CN=app
issuer=CN=lab-ca
```

## Turning TLS on

Four settings, and all four of them take effect on a reload. Every one of the sixteen settings whose name begins with those three letters has a context of `sighup`, which means that turning TLS on does not need a restart, whatever is commonly said about it. The server is stopped here all the same, because the next step is a deliberate mistake in the key file, and a server that refuses to start says so more plainly than a reload that quietly keeps the configuration it already had.

```console runnable
$ pg_ctl -D pg -m fast stop | tail -1
server stopped
```

```console runnable
$ printf "ssl = on\nssl_cert_file = '/home/learner/lab/pi/server.crt'\nssl_key_file = '/home/learner/lab/pi/server.key'\nssl_ca_file = '/home/learner/lab/pi/ca.crt'\n" >> pg/postgresql.conf
```

Before restarting, one deliberate mistake. The previous lesson showed that `pg_hba.conf` is parsed and obeyed whatever its mode, and that a password file is ignored when its mode is too open. A server key is the third behaviour: the server will not start at all.

```console runnable
$ chmod 644 server.key
```

```console runnable
$ pg_ctl -D pg -l pg2.log -o "-p 5621 -k /home/learner/lab/pi -h 127.0.0.1" start 2>&1 | tail -2
pg_ctl: could not start server
Examine the log output.
```

The log says why, and the reason is the mode and nothing else. This is the right choice for a private key, since a server that starts with a key the whole machine can read is a server that has quietly lost the thing the key was protecting.

```console runnable
$ grep FATAL pg2.log | head -1
FATAL:  private key file "/home/learner/lab/pi/server.key" has group or world access
```

```console runnable
$ chmod 600 server.key
```

```console runnable
$ pg_ctl -D pg -l pg.log -o "-p 5621 -k /home/learner/lab/pi -h 127.0.0.1" start | tail -1
server started
```

With the key readable only by its owner, the server starts, and the setting that was written into the file is now in force. There are sixteen settings whose name begins with the same three letters, which is the whole of the server's TLS configuration.

```console runnable
$ psql -w -tAq -c "select current_setting('ssl') || ' with ' || count(*) || ' ssl settings' from pg_settings where name like 'ssl%'"
on with 16 ssl settings
```

Four of them are worth knowing by name. The authority file is what a client certificate will be checked against. The revocation list is empty here and is the mechanism for refusing a certificate that was issued and should no longer be accepted. The minimum protocol version is where an old client is refused rather than accommodated. The last decides whose cipher preference wins when the two disagree.

```console runnable
$ psql -w -c "select name, setting from pg_settings where name in ('ssl_ca_file', 'ssl_crl_file', 'ssl_min_protocol_version', 'ssl_prefer_server_ciphers')"
           name            |           setting           
---------------------------+-----------------------------
 ssl_ca_file               | /home/learner/lab/pi/ca.crt
 ssl_crl_file              | 
 ssl_min_protocol_version  | TLSv1.2
 ssl_prefer_server_ciphers | on
(4 rows)
```

## What the client verifies, which is a separate question

Before the certificate method, the other direction. A client connecting over TLS can check the server's certificate or not check it, and which of those happens is decided entirely by the client. The server has no say in it and cannot tell the difference.

The file now has one TCP record, of the type that matches only an encrypted connection, and its method is `trust`, so nothing in what follows is about authenticating anybody. It is about what the client verified before it sent anything.

```console runnable
$ printf 'local all all trust\nhostssl all all 127.0.0.1/32 trust\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.4; psql -w "host=127.0.0.1 user=app sslmode=require" -tAq -c "select current_user"
app
```

That connection was encrypted and verified nothing at all. The value `require` means the client insists on encryption and accepts whatever certificate it is given, which stops somebody reading the connection and does nothing whatever about somebody answering it. It is the most common value in the world and it is worth knowing exactly how little it promises.

The next value up checks that the certificate was signed by an authority the client was told to trust, which means the client has to be given the authority's certificate.

```console runnable
$ psql -w "host=127.0.0.1 user=app sslmode=verify-ca sslrootcert=ca.crt" -tAq -c "select ssl, version, cipher from pg_stat_ssl where pid = pg_backend_pid()"
t|TLSv1.3|TLS_AES_256_GCM_SHA384
```

The view that reports this has the connection's own row, found by the backend process identifier, and it says the connection is encrypted, which protocol version was negotiated, and which cipher suite.

The highest value adds a check on the name. The server's certificate is for `localhost` and this connection asked for `127.0.0.1`, which is the same machine and a different name, so it is refused by the client before the server is ever asked for anything.

```console runnable
$ psql -w "host=127.0.0.1 user=app sslmode=verify-full sslrootcert=ca.crt" -tAq -c "select 1" 2>&1 | head -1
psql: error: connection to server at "127.0.0.1", port 5621 failed: server certificate for "localhost" does not match host name "127.0.0.1"
```

Asking for the name the certificate is about succeeds.

```console runnable
$ psql -w "host=localhost user=app sslmode=verify-full sslrootcert=ca.crt" -tAq -c "select current_user"
app
```

That is the distinction worth carrying out of this section. An address is not a name, a certificate is about a name, and a client verifying fully has to be given the name. The error comes from the client library, which is why it has no FATAL in it and nothing appears in the server log.

A value the client does not recognise is refused before anything is attempted at all, which is a kinder failure than it looks, since the alternative to a typo being an error is a typo being a weaker connection than the one asked for.

```console runnable
$ psql -w "host=127.0.0.1 user=app sslmode=nonsense" -tAq -c "select 1" 2>&1 | head -1
psql: error: invalid sslmode value: "nonsense"
```

## The cert method

Now the server's side of the same machinery. The `cert` method takes the client's certificate, checks it against the authority file, and then compares the subject of that certificate with the role name the client asked for. It is the `peer` comparison with a certificate in place of the kernel, and because it needs a client certificate it is restricted to the one record type that requires encryption.

```console runnable
$ printf 'local all all trust\nhostssl all all 127.0.0.1/32 cert\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.4; psql -w "host=127.0.0.1 user=app sslmode=verify-ca sslrootcert=ca.crt sslcert=app.crt sslkey=app.key" -tAq -c "select current_user"
app
```

The client passed its own certificate and its key, and no password existed anywhere in that exchange. The view shows what the server knows about the certificate it accepted: the name on it, the authority that signed it, and that it had a serial number.

```console runnable
$ psql -w "host=127.0.0.1 user=app sslmode=verify-ca sslrootcert=ca.crt sslcert=app.crt sslkey=app.key" -tAq -c "select client_dn, issuer_dn, client_serial is not null as has_serial from pg_stat_ssl where pid = pg_backend_pid()"
/CN=app|/CN=lab-ca|t
```

The three ways this fails are worth having seen. The first is no client certificate at all, where the server has nothing to compare and says so.

```console runnable
$ psql -w "host=127.0.0.1 user=app sslmode=verify-ca sslrootcert=ca.crt" -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*'
FATAL:  connection requires a valid client certificate
```

That one has no detail line, which is the exception to the pattern the last two lessons established. The failure happened before the record's method was reached, because the record demanded a certificate and there was not one.

```console runnable
$ tail -1 pg.log
FATAL:  connection requires a valid client certificate
```

The second is a certificate signed by the right authority whose subject is a different name. The certificate is valid and the comparison fails.

```console runnable
$ psql -w "host=127.0.0.1 user=app sslmode=verify-ca sslrootcert=ca.crt sslcert=other.crt sslkey=other.key" -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*'
FATAL:  certificate authentication failed for user "app"
```

```console runnable
$ grep 'Connection matched' pg.log | tail -1
DETAIL:  Connection matched file "/home/learner/lab/pi/pg/pg_hba.conf" line 2: "hostssl all all 127.0.0.1/32 cert"
```

And since the comparison is a comparison, the same certificate works perfectly for the role it names.

```console runnable
$ psql -w "host=127.0.0.1 user=other sslmode=verify-ca sslrootcert=ca.crt sslcert=other.crt sslkey=other.key" -tAq -c "select current_user"
other
```

The third failure is not about the certificate at all but about the key beside it, and it belongs to the client rather than the server. A client library will not use a private key that anybody else on the machine can read.

```console runnable
$ chmod 644 app.key
```

```console runnable
$ psql -w "host=127.0.0.1 user=app sslmode=verify-ca sslrootcert=ca.crt sslcert=app.crt sslkey=app.key" -tAq -c "select 1" 2>&1 | head -1 | fold -s -w 92
psql: error: connection to server at "127.0.0.1", port 5621 failed: private key file 
"app.key" has group or world access; file must have permissions u=rw (0600) or less if 
owned by the current user, or permissions u=rw,g=r (0640) or less if owned by root
```

```console runnable
$ chmod 600 app.key
```

That message says exactly what it wants, including the one case where a wider mode is accepted, which is a key owned by root and readable by its group. It is the client's own refusal, so no connection was made and the server log has nothing in it.

One more restriction, which is the same shape as the one for `peer` and worth seeing side by side. A method that needs a client certificate cannot work on a record type that does not require encryption, and that rules out both the socket and the plain TCP type.

```console runnable
$ printf 'local    all all              cert\nhost     all all 127.0.0.1/32 cert\nlocal    all all              trust\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.6; psql -w -c "select line_number, type, auth_method, error from pg_hba_file_rules"
 line_number | type  | auth_method |                            error                             
-------------+-------+-------------+--------------------------------------------------------------
           1 |       |             | cert authentication is only supported on hostssl connections
           2 |       |             | cert authentication is only supported on hostssl connections
           3 | local | trust       | 
(3 rows)
```

Two errors, one per line, and the third record keeps its place. Three methods, three restrictions: `peer` needs a socket, `cert` needs an encrypted TCP connection, and `ident` works on both and means something different on each.

## A certificate as a second requirement

The `cert` method uses a certificate instead of a password. There is also a way to use one as well as a password, which is the arrangement most deployments that use certificates at all actually want, since it means a stolen certificate is not by itself enough and neither is a stolen password.

It is not a method but an option on another method, written as the last field of the record, and it takes the two verification levels. The weaker one checks only that the certificate is valid. The stronger one also compares its subject with the role name, which is the whole of what the `cert` method does.

```console runnable
$ psql -q -c "alter role app password 'labpass'"
```

```console runnable
$ printf 'local    all all              trust\nhostssl  all all 127.0.0.1/32 scram-sha-256 clientcert=verify-full\n' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.4; psql -w -tAq -c "select auth_method || ' ' || options::text from pg_hba_file_rules where rule_number = 2"
scram-sha-256 {clientcert=verify-full}
```

The option appears in its own column of the view, as an array, which is how every record option is reported.

With the password alone, the connection is refused with the certificate wording, before the password is ever considered.

```console runnable
$ PGPASSWORD=labpass psql -w "host=127.0.0.1 user=app sslmode=verify-ca sslrootcert=ca.crt" -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*'
FATAL:  connection requires a valid client certificate
```

With both, it succeeds.

```console runnable
$ PGPASSWORD=labpass psql -w "host=127.0.0.1 user=app sslmode=verify-ca sslrootcert=ca.crt sslcert=app.crt sslkey=app.key" -tAq -c "select current_user"
app
```

That record is the one to copy. It is `scram-sha-256`, so the password never crosses the connection, and the certificate has to name the role, so neither half is useful without the other.

```console runnable
$ pg_ctl -D pg -m fast stop | tail -1
server stopped
```

## The same job in MySQL

MySQL has nothing corresponding to `peer` as a method, because the method lives in the account, and it has instead a plugin that does the same job, which the previous lesson met. What it does have is the certificate half, arranged the way everything in MySQL is arranged, as a property of the account rather than a field of a record.

The server made itself a certificate authority and a certificate the first time it started, which is a thing Postgres does not do and which means TLS is on by default and nobody had to do anything.

```console runnable
$ mysql -NB -e "select @@ssl_ca, @@ssl_cert, @@ssl_key"
ca.pem	server-cert.pem	server-key.pem
```

The account for the learner authenticates by operating system credential, which is MySQL's equivalent of `peer` and is the plugin named in its own column.

```console runnable
$ mysql -NB -e "select user, host, plugin, ssl_type from mysql.user where user = 'learner'"
learner	localhost	auth_socket	
```

As the previous lesson showed, that account cannot be used over TCP at all, because the credential it wants exists only on a socket.

```console runnable
$ mysql -h 127.0.0.1 -NB -e "select 1" 2>&1 | head -1
ERROR 1698 (28000): Access denied for user 'learner'@'localhost'
```

The certificate requirement is a clause on the account, and it is stored in a column of its own.

```console runnable
$ mysql -e "create user 'cx'@'%' identified by 'labpass' require x509"
```

```console runnable
$ mysql -NB -e "select user, host, ssl_type from mysql.user where user = 'cx'"
cx	%	X509
```

A connection with no client certificate is refused, and here is the difference from Postgres worth carrying away. The error is the ordinary access denied error, with no mention of a certificate in it anywhere.

```console runnable
$ mysql -h 127.0.0.1 -u cx -plabpass -NB -e "select 1" 2>&1 | grep -v Warning | head -1
ERROR 1045 (28000): Access denied for user 'cx'@'localhost' (using password: YES)
```

The weaker requirement asks for encryption and nothing about a certificate, and is stored in the same column.

```console runnable
$ mysql -e "alter user 'cx'@'%' require ssl"
```

```console runnable
$ mysql -NB -e "select user, ssl_type from mysql.user where user = 'cx'"
cx	ANY
```

A client that explicitly refuses encryption is then refused, with the same sentence again.

```console runnable
$ mysql -h 127.0.0.1 -u cx -plabpass --ssl-mode=DISABLED -NB -e "select 1" 2>&1 | grep -v Warning | head -1
ERROR 1045 (28000): Access denied for user 'cx'@'localhost' (using password: YES)
```

Which means that on MySQL the column is the only place the requirement is visible and the client error never says which requirement failed. A connection from this machine is already encrypted without anybody asking for it.

```console runnable
$ mysql -h 127.0.0.1 -u cx -plabpass -NB -e "show session status like 'Ssl_version'" 2>&1 | grep -v Warning
Ssl_version	TLSv1.3
```

And the requirement can be taken away, which empties the column.

```console runnable
$ mysql -e "alter user 'cx'@'%' require none"
```

```console runnable
$ mysql -NB -e "select user, ssl_type = '' as no_requirement from mysql.user where user = 'cx'"
cx	1
```

```console runnable
$ mysql -h 127.0.0.1 -u cx -plabpass -NB -e "select current_user()" 2>&1 | grep -v Warning
cx@%
```

```console runnable
$ mysql -e "drop user 'cx'@'%'"
```

## And in SQLite

There is no connection, so there is nothing to encrypt, and there is no name to compare, so there is nothing to compare it with. What SQLite has instead is the thing `peer` reads, used directly: the file belongs to an operating system user and the kernel decides who may open it.

```console runnable
$ sqlite3 s.db "create table t (x int);"
```

```console runnable
$ chmod 600 s.db
```

```console runnable
$ stat -c '%a %U %n' s.db
600 learner s.db
```

That mode is the whole of the access control, and it works. Another account on the same machine cannot open the file, and the error is the one any program gets for a file it may not read.

```console runnable
$ sudo -u nobody sqlite3 s.db "select 1" 2>&1 | head -1
Error: unable to open database "s.db": unable to open database file
```

There is no pragma that has anything to do with a certificate or with TLS, which follows from there being no connection.

```console runnable
$ sqlite3 s.db "select count(*) from pragma_pragma_list where name like '%cert%' or name like '%ssl%';"
0
```

```console runnable
$ rm -f s.db
```

So the design to copy from this lesson into an application built on SQLite is the one `peer` is built on. Decide which operating system user owns the data, run the application as that user, and treat anything else running as that user as having full access, because it does.

## What to remember

The `peer` method asks the kernel which operating system user is on the other end of the socket and compares that name with the role name asked for.

Nothing is stored and nothing is sent, which makes `peer` the strongest method available for a local connection and unavailable for any other kind.

A `peer` failure names the method and never mentions a password, and a role that does not exist gives exactly the same sentence as a role that does not match.

A `peer` record on any TCP record type is an error rather than a rule, because the credentials it reads are a property of a Unix socket.

An `ident` record on a `local` line is not an error, because the server treats it as `peer`, and the view reports `peer` to tell you so.

Over TCP, `ident` asks a daemon on the client's machine who owns the connection, which means trusting a machine you do not administer.

A client decides for itself how much of the server's certificate it verifies, and the server cannot tell the difference.

The value `require` means encrypt and verify nothing, which stops somebody reading the connection and does nothing about somebody answering it.

Verifying fully compares a name, so an address is not enough, and the error for a mismatch comes from the client library and never reaches the server log.

The `cert` method checks the client certificate against the authority file and then compares its subject with the role name, which is the `peer` comparison with a certificate in place of the kernel.

Because it needs a client certificate, `cert` works only on the record type that requires encryption, and is an error on both the socket type and the plain TCP type.

A connection with no client certificate against a `cert` record is refused before the method is reached, which is why that one failure has no detail line.

A valid certificate whose subject is a different name fails the comparison, and the same certificate works for the role it names.

A client library refuses a private key that anybody else on the machine can read, and so does the server, which will not start at all with such a key.

`clientcert` is an option on another method rather than a method, and its stronger value adds the `cert` comparison to a password method.

A record that is `scram-sha-256` with a full certificate requirement is the one to copy, because neither half of it is useful on its own.

MySQL keeps the requirement in a column of the account, and the client error for a failed requirement is the ordinary access denied error with no mention of a certificate.

MySQL makes itself a certificate authority on first start, so connections there are encrypted without anybody asking.

SQLite has no connection to encrypt and no name to compare, so the owner and mode of the file are the whole of its access control.

```quiz
id: pi-q1
question: What does the peer method compare?
options:
  - text: The operating system user on the other end of the socket with the role name asked for
    correct: true
  - text: A password held by the operating system with the one the client sent
    why: No password exists anywhere in a peer exchange, which is why the failure never mentions one.
  - text: The client's address with the address field of the record
    why: Every method's record already matched on the address before the method was reached.
  - text: The name in the client's certificate with the role name asked for
    why: That is the cert method. Peer reads credentials from the kernel, not from a certificate.
explain: The kernel attaches the credentials to the socket and the client cannot forge them, because the client did not write them.
```

```quiz
id: pi-q2
question: Why can peer not be written on a host record?
options:
  - text: Because the credentials it reads are a property of a Unix socket and a TCP connection has none
    correct: true
  - text: Because a TCP connection might come from another machine, where the user names mean nothing
    why: That is a reason the mechanism would be unsafe, but the server's objection is that the information does not exist at all, even from the same machine.
  - text: Because a host record has no user field for the method to compare against
    why: Every record type has a user field. The missing thing is on the connection, not in the record.
  - text: It can, but only when the address is the loopback address
    why: A connection to the loopback address is still a TCP connection and carries no socket credentials.
explain: The line is refused outright, so the row in the view has an error and no rule number, and the other records are numbered as though it were not there.
```

```quiz
id: pi-q3
question: What does a record whose type is local and whose method is ident actually do?
options:
  - text: It behaves as peer, and the view reports peer rather than ident
    correct: true
  - text: It is refused, like a peer record on a host line
    why: It is accepted. The server substitutes the mechanism that works on a socket.
  - text: It asks a daemon on the local machine on port 113
    why: That is what the method does over TCP. On a socket there are real credentials to read instead.
  - text: It always fails, since there is no ident service running
    why: It succeeds for the matching operating system user, because no ident service is involved.
explain: This is the one place in the file where the method the server will use is not the method the field names, and the view is where you find that out.
```

```quiz
id: pi-q4
question: A client connects with sslmode set to require. What has it verified?
options:
  - text: Nothing, beyond that the connection is encrypted
    correct: true
  - text: That the certificate was signed by an authority it was told to trust
    why: That is verify-ca, and it needs the client to have been given the authority's certificate.
  - text: That the certificate names the host it asked for
    why: That is verify-full, which adds a name comparison on top of the signature check.
  - text: That the server also accepted the client's certificate
    why: Whether a client certificate is wanted is decided by the record on the server and is a separate question entirely.
explain: It stops somebody reading the connection and does nothing whatever about somebody answering it, which is worth knowing given how common the value is.
```

```quiz
id: pi-q5
question: A server certificate names localhost. A client connects to 127.0.0.1 with sslmode set to verify-full and is refused. Where did the refusal come from?
options:
  - text: The client library, before the server was asked to authenticate anything
    correct: true
  - text: The server, which compared the certificate with the address the connection arrived on
    why: The server never checks its own certificate against anything. The comparison is the client's.
  - text: The pg_hba.conf record, which did not match a connection to that address
    why: The record matched perfectly. The connection failed before authentication was reached.
  - text: The certificate authority, which was asked whether the name was valid
    why: An authority is a signature on a file. Nothing is asked of it at connection time.
explain: An address is not a name, so a client verifying fully has to be given the name the certificate is about, and the error appears nowhere in the server log.
```

```quiz
id: pi-q6
question: What does the cert method check?
options:
  - text: That the certificate was signed by the authority file, and that its subject is the role name asked for
    correct: true
  - text: Only that the certificate was signed by the authority file
    why: That is what the weaker clientcert option does. The method itself also compares the name.
  - text: That the certificate's subject exists as a role in the cluster
    why: It compares the subject with the role the client asked for, which is a stricter thing than existing.
  - text: That the certificate holds a password matching the role's verifier
    why: No password or verifier is involved, which is why the method can be used by a role that has none.
explain: It is the peer comparison with a certificate authority in place of the kernel, and it is restricted to the record type that requires encryption for the same reason peer is restricted to sockets.
```

```quiz
id: pi-q7
question: Which of these authentication failures leaves no detail line in the log?
options:
  - text: A connection with no client certificate against a cert record
    correct: true
  - text: A certificate whose subject is not the role asked for
    why: That one reaches the method and gets the usual detail line naming the record.
  - text: A peer connection whose operating system user does not match
    why: That one reaches the method too, and names the file and line of the record it used.
  - text: A wrong password against a scram-sha-256 record
    why: That has a detail line, and the previous lesson showed four different ones.
explain: The record demanded a certificate and there was not one, so the failure happened before the method was reached and there is no record detail to report.
```

```quiz
id: pi-q8
question: What does clientcert set to verify-full add to a scram-sha-256 record?
options:
  - text: The certificate subject must also equal the role name, so a password alone is refused
    correct: true
  - text: It replaces the password check with a certificate check
    why: It adds one. The method is still scram-sha-256 and the password is still required.
  - text: It makes the client verify the server's certificate fully
    why: What the client verifies is the client's decision and is set on the client, not in this file.
  - text: It requires the connection to be encrypted, which scram-sha-256 does not
    why: The requirement for encryption comes from the record type, and the option is only valid on a record that has it.
explain: Neither half of such a record is useful on its own, which is why it is the arrangement to copy when certificates are available at all.
```

```quiz
id: pi-q9
question: A MySQL account has a certificate requirement and a client connects without one. What does the client see?
options:
  - text: The ordinary access denied error, with no mention of a certificate
    correct: true
  - text: An error naming the requirement that failed
    why: The requirement is visible only in the account's own column. The client error does not name it.
  - text: An error about the authentication plugin
    why: That is what naming a disabled plugin gives. The requirement is checked separately from the plugin.
  - text: A successful connection in a restricted state
    why: That is what an expired password gives in MySQL. A failed requirement refuses the connection.
explain: The requirement lives in a column of the account rather than in a record, and reading that column is the only way to find out which requirement an account carries.
```

```task
id: pi-peer
title: "The operating system user"
goal: |
  Build a cluster of your own on port 5622 whose only record is `local all all peer`, written exactly like that, with a role app that is not an operating system user on this machine, and write four files.

  1. `who.txt` -- two lines, being what the role matching the operating system user reports as the current user, and the FATAL line a connection asking for app gets.
  2. `detail.txt` -- the detail line the log holds after that failure.
  3. `host.txt` -- the error the view reports for a file whose second record is a host line whose method is peer.
  4. `ident.txt` -- the type and the method the view reports, separated by a space, for a file whose only record is a local line whose method is ident.
folder: /home/learner/lab/pi-lab/peer
setup: |
  mkdir -p /home/learner/lab/pi-lab/peer
  rm -f /home/learner/lab/pi-lab/peer/who.txt /home/learner/lab/pi-lab/peer/detail.txt /home/learner/lab/pi-lab/peer/host.txt /home/learner/lab/pi-lab/peer/ident.txt
hints:
  - 'Keep a local trust record in the file while writing the host record, or the socket connection that reads the view will have no record to match.'
  - 'The view parses the file when it is queried, so an error row is there whether or not the server has reloaded.'
  - 'Pass -w to psql so a connection that cannot succeed fails rather than prompting.'
  - 'The detail line is the one naming the file and the line number of the record that was used.'
checks:
  - name: the user who matches and the one who does not
    run: cd /home/learner/lab/pi-lab/peer && test -s who.txt && cat who.txt
    expect: |
      learner
      FATAL:  Peer authentication failed for user "app"
  - name: the record that decided it
    run: cd /home/learner/lab/pi-lab/peer && test -s detail.txt && cat detail.txt
    expect: |
      DETAIL:  Connection matched file "/home/learner/lab/pi-lab/peer/pg/pg_hba.conf" line 1: "local all all peer"
  - name: why it cannot be written on a host line
    run: cd /home/learner/lab/pi-lab/peer && test -s host.txt && cat host.txt
    expect: |
      peer authentication is only supported on local sockets
  - name: what ident means on a socket
    run: cd /home/learner/lab/pi-lab/peer && test -s ident.txt && cat ident.txt
    expect: |
      local peer
timeout: 300
solution: |
  cd /home/learner/lab/pi-lab/peer
  rm -f who.txt detail.txt host.txt ident.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/pi-lab/peer
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\n" >> pg/postgresql.conf
  printf 'local all all peer\n' > pg/pg_hba.conf
  pg_ctl -D pg -l pg.log -o "-p 5622 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5622 PGDATABASE=postgres
  psql -w -q -c "create role app login"
  psql -w -tAq -c "select current_user" > who.txt
  psql -w -U app -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*' >> who.txt
  grep 'Connection matched' pg.log | tail -1 > detail.txt
  printf 'local all all trust\nhost all all 127.0.0.1/32 peer\n' > pg/pg_hba.conf
  psql -w -tAq -c "select error from pg_hba_file_rules where error is not null" > host.txt
  printf 'local all all ident\n' > pg/pg_hba.conf
  psql -w -tAq -c "select type || ' ' || auth_method from pg_hba_file_rules" > ident.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: pi-cert
title: "A client that proves its name"
goal: |
  Build a cluster of your own on port 5623 with TLS on, a certificate authority of your own named task-ca, a server certificate, and client certificates for the names c1 and c2, with roles c1 and c2 and a single TCP record whose method is cert, then write four files.

  1. `names.txt` -- the subject and the issuer of the certificate for c1, as `openssl x509` prints them.
  2. `who.txt` -- two lines, being what c1 reports as the current user when it connects with its own certificate, and what the server reports as the distinguished name of the certificate it accepted.
  3. `nocert.txt` -- the FATAL line a connection with no client certificate gets.
  4. `wrong.txt` -- the FATAL line a connection asking for c1 gets when it presents the certificate for c2.
folder: /home/learner/lab/pi-lab/cert
setup: |
  mkdir -p /home/learner/lab/pi-lab/cert
  rm -f /home/learner/lab/pi-lab/cert/names.txt /home/learner/lab/pi-lab/cert/who.txt /home/learner/lab/pi-lab/cert/nocert.txt /home/learner/lab/pi-lab/cert/wrong.txt
hints:
  - 'The method needs the record type that requires encryption, and a local trust record as well so that the cluster can be set up over the socket.'
  - 'Give every key mode 600 before the server or the client library is asked to use it.'
  - 'The server needs ssl on and the three file settings, and the simplest order is to write all four of them before starting it.'
  - 'A connection verifying the authority needs sslrootcert, and one presenting a certificate needs sslcert and sslkey.'
checks:
  - name: the name on the certificate and who signed it
    run: cd /home/learner/lab/pi-lab/cert && test -s names.txt && cat names.txt
    expect: |
      subject=CN=c1
      issuer=CN=task-ca
  - name: authenticated by certificate
    run: cd /home/learner/lab/pi-lab/cert && test -s who.txt && cat who.txt
    expect: |
      c1
      /CN=c1
  - name: no certificate at all
    run: cd /home/learner/lab/pi-lab/cert && test -s nocert.txt && cat nocert.txt
    expect: |
      FATAL:  connection requires a valid client certificate
  - name: the wrong name on a valid certificate
    run: cd /home/learner/lab/pi-lab/cert && test -s wrong.txt && cat wrong.txt
    expect: |
      FATAL:  certificate authentication failed for user "c1"
timeout: 300
solution: |
  cd /home/learner/lab/pi-lab/cert
  rm -f names.txt who.txt nocert.txt wrong.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/pi-lab/cert
  openssl req -new -x509 -days 365 -noenc -keyout ca.key -out ca.crt -subj "/CN=task-ca" 2> /dev/null
  for N in server c1 c2; do
    openssl req -new -noenc -keyout $N.key -out $N.csr -subj "/CN=$N" 2> /dev/null
    openssl x509 -req -in $N.csr -CA ca.crt -CAkey ca.key -days 365 -out $N.crt 2> /dev/null
  done
  chmod 600 ca.key server.key c1.key c2.key
  openssl x509 -in c1.crt -noout -subject -issuer > names.txt
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\nssl = on\n" >> pg/postgresql.conf
  printf "ssl_cert_file = '$T/server.crt'\nssl_key_file = '$T/server.key'\nssl_ca_file = '$T/ca.crt'\n" >> pg/postgresql.conf
  printf 'local all all trust\nhostssl all all 127.0.0.1/32 cert\n' > pg/pg_hba.conf
  pg_ctl -D pg -l pg.log -o "-p 5623 -k $T -h 127.0.0.1" start > /dev/null
  export PGHOST=$T PGPORT=5623 PGDATABASE=postgres
  psql -w -q -c "create role c1 login" -c "create role c2 login"
  C="host=127.0.0.1 sslmode=verify-ca sslrootcert=ca.crt"
  psql -w "$C user=c1 sslcert=c1.crt sslkey=c1.key" -tAq -c "select current_user" > who.txt
  psql -w "$C user=c1 sslcert=c1.crt sslkey=c1.key" -tAq -c "select client_dn from pg_stat_ssl where pid = pg_backend_pid()" >> who.txt
  psql -w "$C user=c1" -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*' > nocert.txt
  psql -w "$C user=c1 sslcert=c2.crt sslkey=c2.key" -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*' > wrong.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: pi-other
title: "Keys, columns and a file mode"
goal: |
  Prove the three things in this lesson that are not about a record, and write four files.

  1. `start.txt` -- two lines, being the FATAL line the log holds when a cluster on port 5624 is started with a server key readable by everybody, and what `pg_ctl` prints once the mode is 600.
  2. `mysql.txt` -- two lines, being the column that holds the requirement for a MySQL account ty after a clause requiring x509, and the same column after a clause requiring none, printed as the word none when it is empty.
  3. `denied.txt` -- the error a connection over TCP as ty gets while the x509 requirement holds, with the password labpass.
  4. `sqlite.txt` -- two lines, being the number of pragmas whose name contains ssl or cert, and the error another account on the machine gets opening a database file of mode 600.
folder: /home/learner/lab/pi-lab/other
setup: |
  mkdir -p /home/learner/lab/pi-lab/other
  rm -f /home/learner/lab/pi-lab/other/start.txt /home/learner/lab/pi-lab/other/mysql.txt /home/learner/lab/pi-lab/other/denied.txt /home/learner/lab/pi-lab/other/sqlite.txt
hints:
  - 'A failed start writes to the log file pg_ctl was given, so give the two attempts different log files.'
  - 'The MySQL column is ssl_type in mysql.user, and an if expression turns the empty string into a word.'
  - 'The MySQL client prints a warning about the password on the command line, which is not part of the error.'
  - 'Another account can be reached with sudo -u nobody, and the pragma list is a table.'
checks:
  - name: the key the server refused and the one it took
    run: cd /home/learner/lab/pi-lab/other && test -s start.txt && cat start.txt
    expect: |
      FATAL:  private key file "/home/learner/lab/pi-lab/other/server.key" has group or world access
      server started
  - name: the column that holds the requirement
    run: cd /home/learner/lab/pi-lab/other && test -s mysql.txt && cat mysql.txt
    expect: |
      X509
      none
  - name: what the client is told
    run: cd /home/learner/lab/pi-lab/other && test -s denied.txt && cat denied.txt
    expect: |
      ERROR 1045 (28000): Access denied for user 'ty'@'localhost' (using password: YES)
  - name: a file mode is the whole of it
    run: cd /home/learner/lab/pi-lab/other && test -s sqlite.txt && cat sqlite.txt
    expect: |
      0
      Error: unable to open database "s.db": unable to open database file
timeout: 300
solution: |
  cd /home/learner/lab/pi-lab/other
  rm -f start.txt mysql.txt denied.txt sqlite.txt s.db
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log pg2.log
  T=/home/learner/lab/pi-lab/other
  openssl req -new -x509 -days 365 -noenc -keyout server.key -out server.crt -subj "/CN=localhost" 2> /dev/null
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\nssl = on\n" >> pg/postgresql.conf
  printf "ssl_cert_file = '$T/server.crt'\nssl_key_file = '$T/server.key'\n" >> pg/postgresql.conf
  chmod 644 server.key
  pg_ctl -D pg -l pg.log -o "-p 5624 -k $T" start > /dev/null 2>&1
  grep FATAL pg.log | head -1 > start.txt
  chmod 600 server.key
  pg_ctl -D pg -l pg2.log -o "-p 5624 -k $T" start | tail -1 >> start.txt
  pg_ctl -D pg -m fast stop > /dev/null
  mysql -e "drop user if exists 'ty'@'%'"
  mysql -e "create user 'ty'@'%' identified by 'labpass' require x509"
  mysql -NB -e "select ssl_type from mysql.user where user = 'ty'" > mysql.txt
  mysql -h 127.0.0.1 -u ty -plabpass -NB -e "select 1" 2>&1 | grep -v Warning | head -1 > denied.txt
  mysql -e "alter user 'ty'@'%' require none"
  mysql -NB -e "select if(ssl_type = '', 'none', ssl_type) from mysql.user where user = 'ty'" >> mysql.txt
  mysql -e "drop user 'ty'@'%'"
  sqlite3 s.db "create table t (x int);"
  chmod 600 s.db
  sqlite3 s.db "select count(*) from pragma_pragma_list where name like '%ssl%' or name like '%cert%';" > sqlite.txt
  sudo -u nobody sqlite3 s.db "select 1" 2>&1 | head -1 >> sqlite.txt
  rm -f s.db
```
