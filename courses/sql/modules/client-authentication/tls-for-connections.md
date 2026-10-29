---
id: tls-for-connections
title: "TLS for connections"
summary: "Turning encryption on with a reload rather than a restart, requiring it for a record, and the settings that decide what version, what cipher and what certificate the server will offer."
minutes: 45
objectives:
  - "Turn TLS on, and say why the server does not have to be restarted to do it."
  - "Require encryption for a set of connections, and read the error a plain one gets."
  - "Say what each of the settings whose name begins with ssl decides, and which end of the connection decides the rest."
  - "Replace a certificate and a private key on a running server, including a key that has a passphrase on it."
  - "Refuse a certificate that was properly issued, and prove from both sides that it was refused."
---

The previous lessons of this module were about who a client is. This one is about the connection they arrive on, which is a separate question with a separate answer, and the two get confused often enough to be worth separating carefully. `scram-sha-256` keeps a password off the wire. It does nothing at all about the rest of the session, which is to say about every row the connection ever carries. Encryption is what covers that, and it is configured in a different place by different settings.

The lesson on peer, ident and certificates turned TLS on once, in passing, to get a client certificate across the wire, and showed the four values of the client's `sslmode` parameter. This lesson is the server's side of the same subject in full, and it starts from the most useful fact about it, which is that almost nothing here needs a restart.

The lab cluster is on port 5651 with its own data directory, and a certificate authority of its own has already issued it a certificate. Four files are sitting next to the data directory, two certificates and two keys.

```console runnable
$ stat -c '%a %U %n' ca.crt ca.key server.crt server.key
644 learner ca.crt
600 learner ca.key
644 learner server.crt
600 learner server.key
```

The two keys are mode 600 and the two certificates are mode 644, and that difference is not a style choice. A certificate is a public document whose whole purpose is to be handed to strangers. A private key is the secret the certificate makes claims about, and both the server and the client library refuse to use one that other accounts on the machine can read. The lesson on peer, ident and certificates showed what the refusal looks like.

```console runnable
$ openssl x509 -in server.crt -noout -subject -issuer
subject=CN=localhost
issuer=CN=lab-ca
```

The authority is called `lab-ca` and it has issued a certificate for the name `localhost`. The subject is the name the certificate is about and the issuer is the authority that signed it, and the pair is the whole of what a certificate is for this purpose. The name matters later, because a client that checks names will compare the subject against the name it was asked to connect to, and an address is not a name.

## Four settings and a reload

The server is running and encryption is off.

```console runnable
$ psql -w -tAq -c "show ssl"
off
```

```console runnable
$ psql -w "host=localhost user=app sslmode=require" -tAq -c "select 1" 2>&1 | head -1
psql: error: connection to server at "localhost" (::1), port 5651 failed: server does not support SSL, but SSL was required
```

A client that insists on encryption against a server that does not offer it gets that sentence from its own library, before any authentication happens and before the server has been asked about any role. Nothing appears in the server log, because from the server's point of view a client asked for something it cannot do and went away.

Turning it on takes four settings. Note the time the server started first, because the claim being made here is about that.

```console runnable
$ A=$(psql -w -tAq -c "select pg_postmaster_start_time()")
```

```console runnable
$ printf '%s\n' "ssl = on" "ssl_cert_file = 'server.crt'" "ssl_key_file = 'server.key'" "ssl_ca_file = 'ca.crt'" >> pg/postgresql.conf
```

`ssl` turns the machinery on. `ssl_cert_file` and `ssl_key_file` name the certificate and the key, relative to the data directory, which is why both were copied into it. `ssl_ca_file` names the authority that client certificates will be checked against, and it is the one of the four that is not about the server's own identity at all.

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.8; echo reloaded
reloaded
```

```console runnable
$ psql -w -tAq -c "show ssl"
on
```

```console runnable
$ grep 'changed to' pg.log | tail -1
LOG:  parameter "ssl_ca_file" changed to "ca.crt"
```

Each of the four was picked up and each change was logged, and the last of the four lines is the one for `ssl_ca_file`. Now a client that insists on encryption gets it.

```console runnable
$ psql -w "host=localhost user=app sslmode=verify-full sslrootcert=/home/learner/lab/tc/ca.crt" -tAq -c "select version || ' ' || cipher || ' ' || bits from pg_stat_ssl where pid = pg_backend_pid()"
TLSv1.3 TLS_AES_256_GCM_SHA384 256
```

TLS 1.3, a 256 bit cipher suite, and the name on the certificate checked against the name asked for, which is what `verify-full` means. The `sslrootcert` parameter is how the client was told which authority to trust, since `lab-ca` is not in the machine's own store and nothing else would recognise it.

```console runnable
$ B=$(psql -w -tAq -c "select pg_postmaster_start_time()")
```

```console runnable
$ test "$A" = "$B" && echo "the postmaster is the same process it was before TLS existed"
the postmaster is the same process it was before TLS existed
```

The server is the same process it was before any of this. It was never stopped and it was never restarted. The four settings were written to the end of `postgresql.conf` and a single reload picked them up, every backend started after that point offered encryption, and the sessions that existed already were untouched and are still unencrypted, because what a connection negotiated at its start is what it keeps for its whole life.

This is worth being clear about, because it is said often and wrongly that turning TLS on needs a restart. Every one of the settings in this lesson except one is reloadable, and the one that is not is not a setting anybody sets.

## Requiring it for a record

Turning encryption on makes it available. It does not make it compulsory, and a client that does not ask for it still gets a plain connection, which on most clusters is not what anybody wants. Compelling it is not a setting. It is a property of a record in `pg_hba.conf`, and it is written in the first field, which the lesson on the pg_hba file introduced as the connection type.

```console runnable
$ printf '%s\n' 'local all learner trust' 'hostssl all all 127.0.0.1/32 trust' 'host all all ::1/128 trust' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.8; echo reloaded
reloaded
```

`hostssl` matches only an encrypted TCP connection. The method on it is still `trust`, which is not a thing to copy, but it keeps this section about the connection type and nothing else.

```console runnable
$ psql -w "host=127.0.0.1 user=app sslmode=disable" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: connection to server at "127.0.0.1", port 5651 failed: FATAL:  no pg_hba.conf 
entry for host "127.0.0.1", user "app", database "postgres", no encryption
```

That is the error from the first lesson of this module, with one extra clause on the end. The server looked for a record matching this connection, and the only record for this address wanted encryption, so nothing matched. The last clause, `no encryption`, is the server telling you which half of the comparison failed, and it is the clause people miss while they reread the address and the role name. There is no mention of TLS or of a certificate anywhere in it.

```console runnable
$ psql -w "host=127.0.0.1 user=app sslmode=require sslrootcert=/home/learner/lab/tc/ca.crt" -tAq -c "select 'encrypted, so the record matches'"
encrypted, so the record matches
```

The same connection with `sslmode=require` matches, because now the connection is encrypted and the record asked for an encrypted one.

There is a third connection type that goes the other way.

```console runnable
$ printf '%s\n' 'local all learner trust' 'hostnossl all all 127.0.0.1/32 trust' 'host all all ::1/128 trust' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.8; echo reloaded
reloaded
```

```console runnable
$ psql -w "host=127.0.0.1 user=app sslmode=require sslrootcert=/home/learner/lab/tc/ca.crt" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: connection to server at "127.0.0.1", port 5651 failed: FATAL:  no pg_hba.conf 
entry for host "127.0.0.1", user "app", database "postgres", SSL encryption
```

```console runnable
$ psql -w "host=127.0.0.1 user=app sslmode=disable" -tAq -c "select 'not encrypted, so this record matches instead'"
not encrypted, so this record matches instead
```

`hostnossl` matches only an unencrypted connection, and the clause on the end of the error says `SSL encryption` instead. It exists for the case where a set of connections has to be exempted, usually something on the same machine that cannot do TLS, and it is much rarer than `hostssl`. Mentioning it is mostly so that the two clauses at the end of that error are recognisable, since between them they say which of the two types failed to match.

Put the ordinary type back.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 trust' 'host all all ::1/128 trust' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.8; echo reloaded
reloaded
```

`host` matches either kind, which is why it is the type in almost every file and why a file full of `host` records offers encryption to clients that ask and plain connections to clients that do not. A cluster that means to require encryption writes `hostssl`, and a cluster that means to require it for everything writes `hostssl` on every TCP record and keeps one `local` record for the socket, which is the arrangement the previous two lessons both ended on.

## The sixteen settings

Everything the server decides about TLS is in sixteen settings whose name begins with the same three letters. One of them is not reloadable.

```console runnable
$ psql -w -c "select name, context from pg_settings where name like 'ssl%' and context <> 'sighup'"
    name     | context  
-------------+----------
 ssl_library | internal
(1 row)
```

```console runnable
$ psql -w -tAq -c "select count(*) from pg_settings where name like 'ssl%' and context = 'sighup'"
15
```

`ssl_library` is the name of the library the server was built against, and its context is `internal`, which means it is not a setting at all but a fact about the build being reported through the same interface. Fifteen settings, every one of them `sighup`, which is the context the module on [[configuration]] described as needing nothing more than a reload.

```console runnable
$ psql -w -tAq -c "select name from pg_settings where name like 'ssl%' order by name" | paste -sd' ' - | fold -s -w 92
ssl ssl_ca_file ssl_cert_file ssl_ciphers ssl_crl_dir ssl_crl_file ssl_dh_params_file 
ssl_groups ssl_key_file ssl_library ssl_max_protocol_version ssl_min_protocol_version 
ssl_passphrase_command ssl_passphrase_command_supports_reload ssl_prefer_server_ciphers 
ssl_tls13_ciphers
```

Five of those are about the files, and the lesson so far has used three of them. `ssl_crl_file` and `ssl_crl_dir` come later in this lesson. `ssl_dh_params_file` names a file of Diffie Hellman parameters for the key exchange, and leaving it unset means the library uses compiled in parameters, which is the right answer unless somebody has a specific reason to want otherwise.

Four are about what the two ends may agree on, and they get a section each below. `ssl_passphrase_command` and the setting next to it are about a key that is itself encrypted, which is also below. `ssl_prefer_server_ciphers` decides whose order of preference wins when both ends offer several, and it is on by default, which is the safer answer because the server's list is the one an administrator chose.

## Two ways to start a TLS connection

A Postgres connection that ends up encrypted can get there two ways, and which one a client uses is a client parameter.

```console runnable
$ psql -w "host=localhost user=app sslmode=require sslnegotiation=postgres sslrootcert=/home/learner/lab/tc/ca.crt" -tAq -c "select version || ' ' || cipher from pg_stat_ssl where pid = pg_backend_pid()"
TLSv1.3 TLS_AES_256_GCM_SHA384
```

```console runnable
$ psql -w "host=localhost user=app sslmode=require sslnegotiation=direct sslrootcert=/home/learner/lab/tc/ca.crt" -tAq -c "select version || ' ' || cipher from pg_stat_ssl where pid = pg_backend_pid()"
TLSv1.3 TLS_AES_256_GCM_SHA384
```

The same result from both, which is the point of showing them together. `postgres` is the original arrangement and the default. The client opens a plain connection, sends an eight byte request asking whether the server will do TLS, reads a one byte answer, and starts the handshake on the same socket if the answer was yes. `direct` skips the asking and begins the TLS handshake with its first byte, which saves a round trip and is what a server that does nothing but TLS wants, and which a server older than version 17 does not understand at all.

```console runnable
$ psql -w "host=localhost user=app sslmode=verify-full sslnegotiation=direct sslrootcert=/home/learner/lab/tc/ca.crt" -tAq -c "select 'direct, and the name was checked'"
direct, and the name was checked
```

```console runnable
$ psql -w "host=localhost user=app sslmode=prefer sslnegotiation=direct" -tAq -c "select 1" 2>&1 | fold -s -w 92 | head -2
psql: error: weak sslmode "prefer" may not be used with sslnegotiation=direct (use 
"require", "verify-ca", or "verify-full")
```

Direct negotiation refuses to work with a weak `sslmode`, and the refusal is the client's own. The reason is worth a moment, because it is the clearest statement of what the two negotiations actually promise. With `postgres` negotiation and `sslmode=prefer`, a client that gets the answer no falls back to a plain connection, and there is nothing dishonest about that since it asked. With `direct`, there is nothing to ask and nothing to answer, so a fallback would mean sending the first query in the clear to a server that may never have offered encryption at all. Rather than allow that, the client library requires one of the three modes that insist.

```console runnable
$ psql -w "host=localhost user=app sslnegotiation=nonsense" -tAq -c "select 1" 2>&1 | head -1
psql: error: invalid sslnegotiation value: "nonsense"
```

An unrecognised value is refused before anything is attempted, which is the same kindness the lesson on peer, ident and certificates pointed out about `sslmode`. The alternative to a typo being an error is a typo being a weaker connection than the one that was asked for.

## Which versions the server will speak

Two settings set a floor and a ceiling on the protocol version.

```console runnable
$ psql -w -tAq -c "select name, setting from pg_settings where name in ('ssl_min_protocol_version', 'ssl_max_protocol_version')"
ssl_max_protocol_version|
ssl_min_protocol_version|TLSv1.2
```

The floor is TLS 1.2 and the ceiling is empty, which means the highest the library supports. TLS 1.0 and 1.1 are long dead and the floor of 1.2 is the default for that reason. The client has the same pair of parameters, spelled the same way, and it is the client's pair that produced the next block.

```console runnable
$ psql -w "host=localhost user=app sslmode=require ssl_max_protocol_version=TLSv1.2 sslrootcert=/home/learner/lab/tc/ca.crt" -tAq -c "select version || ' ' || cipher from pg_stat_ssl where pid = pg_backend_pid()"
TLSv1.2 ECDHE-RSA-AES256-GCM-SHA384
```

A client that will go no higher than TLS 1.2 gets TLS 1.2, and with it a different cipher suite, because the suites of TLS 1.3 are a separate set with separate names. That is the whole of the negotiation. Each end has a range, and the connection uses the highest version in both.

Now raise the server's floor above the client's ceiling.

```console runnable
$ psql -w -q -c "alter system set ssl_min_protocol_version = 'TLSv1.3'" > /dev/null; pg_ctl -D pg reload > /dev/null; sleep 0.8; echo "the floor is now TLSv1.3"
the floor is now TLSv1.3
```

```console runnable
$ psql -w "host=localhost user=app sslmode=require ssl_max_protocol_version=TLSv1.2 sslrootcert=/home/learner/lab/tc/ca.crt" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: connection to server at "localhost" (::1), port 5651 failed: SSL error: tlsv1 
alert protocol version
This may indicate that the server does not support any SSL protocol version between TLSv1.2 
and TLSv1.2.
```

```console runnable
$ grep -A1 'could not accept SSL connection' pg.log | tail -2 | fold -s -w 92
LOG:  could not accept SSL connection: unsupported protocol
HINT:  This may indicate that the client does not support any SSL protocol version between 
TLSv1.3 and TLSv1.3.
```

Two halves of the same failure saying different things, which is the shape every failure in this module has had. The client says the server does not support any version between 1.2 and 1.2, naming its own range, and the server's log says the client does not support any version between 1.3 and 1.3, naming the server's. Both are accurate and neither is the whole story, and an administrator with only one of the two in front of them will blame the wrong end. The hint on the server side is the one to trust, because it is the end whose configuration you can see.

Note also that this failure is not an authentication failure. There is no role in it anywhere, no record was consulted, and the connection never got far enough for `pg_hba.conf` to matter. A protocol version mismatch happens before any of that.

```console runnable
$ psql -w -q -c "alter system reset ssl_min_protocol_version" > /dev/null; pg_ctl -D pg reload > /dev/null; sleep 0.8; echo "the floor is back where it was"
the floor is back where it was
```

## Ciphers and groups

Below the version there is the cipher suite, and the settings for it come in two because TLS 1.3 redefined the list.

```console runnable
$ psql -w -tAq -c "select name, setting from pg_settings where name in ('ssl_ciphers', 'ssl_tls13_ciphers', 'ssl_groups', 'ssl_prefer_server_ciphers', 'ssl_library')"
ssl_ciphers|HIGH:MEDIUM:+3DES:!aNULL
ssl_groups|X25519:prime256v1
ssl_library|OpenSSL
ssl_prefer_server_ciphers|on
ssl_tls13_ciphers|
```

```console runnable
$ psql -w -q -c "alter system set ssl_ciphers = 'ECDHE-RSA-AES128-GCM-SHA256'" > /dev/null; pg_ctl -D pg reload > /dev/null; sleep 0.8; echo "one suite, and one only"
one suite, and one only
```

```console runnable
$ psql -w "host=localhost user=app sslmode=require sslrootcert=/home/learner/lab/tc/ca.crt" -tAq -c "select version || ' ' || cipher from pg_stat_ssl where pid = pg_backend_pid()"
TLSv1.3 TLS_AES_256_GCM_SHA384
```

Setting `ssl_ciphers` to a single suite changed nothing about a TLS 1.3 connection, which is the trap in this pair of settings. `ssl_ciphers` applies to TLS 1.2 and below only. Force the connection down a version and the effect appears.

```console runnable
$ psql -w "host=localhost user=app sslmode=require ssl_max_protocol_version=TLSv1.2 sslrootcert=/home/learner/lab/tc/ca.crt" -tAq -c "select version || ' ' || cipher from pg_stat_ssl where pid = pg_backend_pid()"
TLSv1.2 ECDHE-RSA-AES128-GCM-SHA256
```

That is the suite that was asked for, and the only one the server would have accepted at that version. The default value of `ssl_ciphers` is a string of OpenSSL's own shorthand meaning the high and medium strength suites, plus triple DES, minus the ones with no authentication at all, and the last of those is a negation written with a leading exclamation mark. It is a list to leave alone unless a compliance document says otherwise.

TLS 1.3 has its own setting, and by default it is empty, which means the library's own default of three suites.

```console runnable
$ psql -w -q -c "alter system reset ssl_ciphers" -c "alter system set ssl_tls13_ciphers = 'TLS_AES_128_GCM_SHA256'" > /dev/null; pg_ctl -D pg reload > /dev/null; sleep 0.8; echo "now the other list"
now the other list
```

```console runnable
$ psql -w "host=localhost user=app sslmode=require sslrootcert=/home/learner/lab/tc/ca.crt" -tAq -c "select version || ' ' || cipher || ' ' || bits from pg_stat_ssl where pid = pg_backend_pid()"
TLSv1.3 TLS_AES_128_GCM_SHA256 128
```

A 128 bit suite instead of the 256 bit one every other connection in this lesson got, because that was the only suite offered. There is very little reason to set this one either, and the reason it is worth knowing is diagnostic. If a connection reports a cipher suite nobody expected, these are the two settings that chose it, and which of the two depends entirely on the protocol version.

Below the cipher suite there is the key exchange, and the groups it may use.

```console runnable
$ psql -w -q -c "alter system reset ssl_tls13_ciphers" -c "alter system set ssl_groups = 'nonsense'" > /dev/null; pg_ctl -D pg reload > /dev/null; sleep 0.8; echo reloaded
reloaded
```

```console runnable
$ grep -A1 'ssl_groups' pg.log | tail -2 | fold -s -w 92
LOG:  could not set group names specified in ssl_groups: No valid groups found
HINT:  Ensure that each group name is spelled correctly and supported by the installed 
version of OpenSSL.
```

```console runnable
$ psql -w "host=localhost user=app sslmode=require sslrootcert=/home/learner/lab/tc/ca.crt" -tAq -c "select 'the connection still works, with the groups OpenSSL had before'"
the connection still works, with the groups OpenSSL had before
```

Three things to take from that. The parse of the value happens when the configuration is loaded, so a bad value is reported in the log at reload time rather than at connection time. The server does not stop and it does not refuse connections, so the failure is quiet, and a quiet failure in a security setting is one to watch for. And the connection still works, because a group list that could not be applied leaves the ones the library already had, which is why nothing visibly broke. An administrator who misspells a group name and does not read the log will believe they changed something and will have changed nothing.

```console runnable
$ psql -w -q -c "alter system reset ssl_groups" > /dev/null; pg_ctl -D pg reload > /dev/null; sleep 0.8; echo "back to the two the server shipped with"
back to the two the server shipped with
```

The default is two named groups, one of them a modern curve and one of them the long established one, and this is another setting with no reason to be touched outside a compliance requirement.

## Replacing a certificate while the server runs

Certificates expire. Every cluster that uses TLS will one day have to put a new one in place, and on a cluster anybody depends on the question of whether that needs a restart is the whole question. It does not.

The authority issued a second certificate earlier, for a different name.

```console runnable
$ openssl x509 -in other.crt -noout -subject -issuer
subject=CN=other-host
issuer=CN=lab-ca
```

```console runnable
$ cp other.crt pg/server.crt; cp other.key pg/server.key; echo "a different certificate, under the same two file names"
a different certificate, under the same two file names
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.8; tail -1 pg.log
LOG:  received SIGHUP, reloading configuration files
```

The files under the data directory were overwritten and the server was told to reload. The only thing in the log is the line saying a reload happened. No parameter changed, because no parameter did change, and the two settings still name the same two file names they always named. What changed is what is inside those files, and nothing in the configuration describes that.

```console runnable
$ psql -w "host=localhost user=app sslmode=verify-full sslrootcert=/home/learner/lab/tc/ca.crt" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: connection to server at "localhost" (::1), port 5651 failed: server 
certificate for "other-host" does not match host name "localhost"
```

```console runnable
$ psql -w "host=localhost user=app sslmode=verify-ca sslrootcert=/home/learner/lab/tc/ca.crt" -tAq -c "select 'the authority is the same one, so this is still fine'"
the authority is the same one, so this is still fine
```

The server is serving a different certificate than it was a minute ago, to the same clients on the same port, and it was never stopped. A client checking the name now refuses, because the certificate says `other-host` and the connection asked for `localhost`, and a client checking only the authority is perfectly happy, because the authority did not change.

That pair is also the clearest demonstration of what the two strictest client modes actually differ by. `verify-ca` asks whether the certificate was issued by an authority I trust. `verify-full` asks that and then asks whether it was issued to the name I am talking to. The second question is the one that distinguishes the server you meant from any other server the same authority ever issued a certificate to, which in a company with one internal authority is every machine it owns.

```console runnable
$ cp server.crt pg/server.crt; cp server.key pg/server.key; pg_ctl -D pg reload > /dev/null; sleep 0.8; echo "and back again"
and back again
```

```console runnable
$ psql -w "host=localhost user=app sslmode=verify-full sslrootcert=/home/learner/lab/tc/ca.crt" -tAq -c "select 'the name matches again'"
the name matches again
```

Put the original pair back, reload, and the name matches again. For a real rotation the shape is exactly this. Write the new certificate and key into place under the names the settings already use, reload, and watch the log. The one thing to be careful about is that both files have to be in place before the reload, because a reload that finds a certificate and a key that do not belong to each other will refuse the new pair.

## A key with a passphrase on it

A private key can itself be encrypted, with a passphrase needed to use it. Plenty of organisations require it, and it changes how a server starts.

```console runnable
$ openssl rsa -in server.key -aes256 -passout pass:labpass -out enc.key 2>/dev/null; chmod 600 enc.key; echo "the same key, with a passphrase on it"
the same key, with a passphrase on it
```

```console runnable
$ openssl rsa -in enc.key -passin pass:labpass -noout -check
RSA key ok
```

```console runnable
$ openssl rsa -in enc.key -passin pass:wrongpass -noout -check 2>&1 | grep -o 'maybe wrong password'
maybe wrong password
```

The same key, protected with AES-256. With the passphrase it checks out, and without it the library will not even read the file, which is the point of the exercise. Put it where the server expects its key and restart.

```console runnable
$ cp enc.key pg/server.key
```

```console runnable
$ pg_ctl -D pg -l pg.log restart -m fast > restart.out 2>&1; tail -2 restart.out
pg_ctl: could not start server
Examine the log output.
```

```console runnable
$ grep -E 'pass phrase|could not load private key' pg.log | tail -2
Enter PEM pass phrase:
FATAL:  could not load private key file "server.key": processing error
```

The server did not start. The log has the reason in two lines that are worth reading as a pair. The first is a prompt, printed to the log because the server has no terminal to print it to and nobody to read it. The second is the failure, and it says processing error rather than anything about a passphrase, which is the library's way of saying it was handed a file it could not make sense of.

That is exactly the failure a cluster hits at three in the morning after somebody helpfully encrypted the key. The server is down, it will not come back, and the message does not obviously say why. A server whose key has a passphrase needs to be told how to get it.

```console runnable
$ printf '%s\n' "ssl_passphrase_command = 'echo labpass'" >> pg/postgresql.conf
```

```console runnable
$ pg_ctl -D pg -l pg.log start > start.out 2>&1; sleep 1; tail -1 start.out
server started
```

```console runnable
$ psql -w "host=localhost user=app sslmode=require sslrootcert=/home/learner/lab/tc/ca.crt" -tAq -c "select 'started with a key nobody typed a passphrase for, ' || version from pg_stat_ssl where pid = pg_backend_pid()"
started with a key nobody typed a passphrase for, TLSv1.3
```

`ssl_passphrase_command` is a shell command the server runs when it needs the passphrase, and whatever the command prints is used. Here it is an `echo`, which is a lab answer and not a real one. A real one reads from a file only the server account can open, or asks an agent, or calls out to whatever the organisation keeps secrets in. What it must not be is anything that waits for a human, because nothing is there to answer it.

This is worth being honest about. A passphrase on the key protects against somebody who takes a copy of the key file and nothing else. It does not protect against somebody who can read both the key and the command that unlocks it, and on a single machine that is usually the same somebody. The protection is real but narrow.

There is a second setting beside it, and it is off.

```console runnable
$ psql -w -tAq -c "select name, setting from pg_settings where name like 'ssl_passphrase%'"
ssl_passphrase_command|echo labpass
ssl_passphrase_command_supports_reload|off
```

```console runnable
$ cp other.crt pg/server.crt; pg_ctl -D pg reload > /dev/null; sleep 0.8; echo "the other certificate again, this time with the key locked"
the other certificate again, this time with the key locked
```

```console runnable
$ grep -E 'cannot be reloaded|was not reloaded' pg.log | tail -2
LOG:  private key file "server.key" cannot be reloaded because it requires a passphrase
LOG:  SSL configuration was not reloaded
```

```console runnable
$ psql -w "host=localhost user=app sslmode=verify-full sslrootcert=/home/learner/lab/tc/ca.crt" -tAq -c "select 'the old certificate is still the one being served'"
the old certificate is still the one being served
```

The certificate was replaced and the reload refused to take it. Because the key needs a passphrase, reloading it would mean running the passphrase command again, and the server will not do that during a reload unless the setting beside it says the command is safe to run repeatedly. The two log lines say so in order, the first naming the file and the reason, the second saying that the SSL configuration as a whole was not reloaded. The old certificate stays in use and connections keep working, which is the gentler of the two possible behaviours and the reason this is a `LOG` and not a `FATAL`.

So an encrypted key costs something concrete. It takes rotation by reload away, unless the passphrase command is one that can run again without a human, in which case setting `ssl_passphrase_command_supports_reload` to on gives it back.

```console runnable
$ cp server.crt pg/server.crt; cp server.key pg/server.key; pg_ctl -D pg -l pg.log restart -m fast > /dev/null 2>&1; sleep 1; echo "restarted with the plain key and the right certificate"
restarted with the plain key and the right certificate
```

## A certificate that should no longer be accepted

A certificate is valid until it expires, and an authority that signed one cannot unsign it. What it can do is publish a list of the ones it has changed its mind about, and a server can be told to check that list. The lesson on peer, ident and certificates named the setting in passing. This is it working.

The authority in this lab has issued two client certificates. Revoke one of them.

```console runnable
$ openssl ca -config ca/openssl.cnf -revoke c1.crt 2>&1 | tail -1
Database updated
```

```console runnable
$ openssl ca -config ca/openssl.cnf -gencrl -out crl.pem 2>&1 | tail -1
Using configuration from ca/openssl.cnf
```

Revocation is an operation on the authority, not on the certificate, and it needs the authority's own small database, which is a text file listing everything it has ever issued. Revoking adds a line to that file. Generating the list turns that file into a signed document naming the serial numbers that are no longer any good.

```console runnable
$ openssl crl -in crl.pem -noout -text | grep -c 'Serial Number:'
1
```

```console runnable
$ S1=$(openssl x509 -in c1.crt -noout -serial | cut -d= -f2)
```

```console runnable
$ S2=$(openssl crl -in crl.pem -noout -text | grep 'Serial Number: ' | sed 's/.*Serial Number: //')
```

```console runnable
$ test "$S1" = "$S2" && echo "the list names exactly the certificate that was revoked"
the list names exactly the certificate that was revoked
```

One entry, and it is the serial number of the certificate that was revoked. A serial number is assigned by the authority when it issues a certificate and is unique within that authority, and it is all the list contains, which is why the list is small even for an authority that has issued thousands. There is no name on it and no reason, just numbers.

```console runnable
$ cp crl.pem pg/crl.pem
```

```console runnable
$ printf '%s\n' "ssl_crl_file = 'crl.pem'" >> pg/postgresql.conf
```

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 trust' 'hostssl all all ::1/128 cert' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.8; echo reloaded
reloaded
```

```console runnable
$ psql -w -tAq -c "select name, setting from pg_settings where name in ('ssl_crl_file', 'ssl_crl_dir')"
ssl_crl_dir|
ssl_crl_file|crl.pem
```

The list is in place, the setting names it, and the record for this address now uses the `cert` method, which is the one from the lesson on peer, ident and certificates that requires a client certificate and compares its subject with the role name. `ssl_crl_dir` beside it is the other way of supplying the same thing, a directory of lists indexed by issuer, which is what a deployment with more than one authority uses.

Both client certificates are for the same name.

```console runnable
$ openssl x509 -in c1.crt -noout -subject; openssl x509 -in c2.crt -noout -subject
subject=CN=app
subject=CN=app
```

```console runnable
$ psql -w "host=localhost user=app sslmode=verify-ca sslrootcert=/home/learner/lab/tc/ca.crt sslcert=/home/learner/lab/tc/c2.crt sslkey=/home/learner/lab/tc/c2.key" -tAq -c "select 'this certificate was never revoked'"
this certificate was never revoked
```

```console runnable
$ psql -w "host=localhost user=app sslmode=verify-ca sslrootcert=/home/learner/lab/tc/ca.crt sslcert=/home/learner/lab/tc/c1.crt sslkey=/home/learner/lab/tc/c1.key" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: connection to server at "localhost" (::1), port 5651 failed: SSL error: 
ssl/tls alert certificate revoked
```

```console runnable
$ grep -A1 'certificate verify failed' pg.log | tail -2 | fold -s -w 92
LOG:  could not accept SSL connection: certificate verify failed
DETAIL:  Client certificate verification failed at depth 0: certificate revoked.
```

Two certificates, identical in every way that the `cert` method looks at, and one of them gets in. The client error says the connection was refused by an alert with revoked in its name, and the server log says the same thing in its own words with a `DETAIL` line naming the depth. Depth 0 is the certificate the client presented. A larger depth would mean the revoked certificate was one of the authorities above it, which is a much worse day.

This is the only mechanism there is for taking a certificate out of service before it expires. The role could be dropped, or its `login` taken away, but both of those are the module on [[roles-and-security]]'s machinery and both stop the person rather than the certificate, and a certificate issued to a laptop that was stolen needs to stop being accepted no matter which role it asks for. Note also what it costs. The list has to be regenerated whenever something is revoked and whenever it expires, the new file has to reach every server, and every server has to be reloaded. A revocation list nobody updates is a file that quietly says nothing is revoked.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 trust' 'host all all ::1/128 trust' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.8; echo reloaded
reloaded
```

## What the client checks the certificate against

The server decides what it offers. What the client does with it is the client's decision, and the server has no say in it and no way to know. The parameter is `sslrootcert`, and every connection in this lesson has pointed it at the lab authority's certificate. There is one other value it takes.

```console runnable
$ psql -w "host=localhost user=app sslmode=verify-ca sslrootcert=system" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: weak sslmode "verify-ca" may not be used with sslrootcert=system (use 
"verify-full")
```

```console runnable
$ psql -w "host=localhost user=app sslmode=verify-full sslrootcert=system" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: connection to server at "localhost" (::1), port 5651 failed: SSL error: 
certificate verify failed
```

`sslrootcert=system` means the machine's own store of public authorities, the same set a browser trusts. Two things about it are worth knowing. It refuses to be used with anything weaker than `verify-full`, for the same reason direct negotiation does, since trusting the public authorities and then not checking the name is a combination with no sensible meaning. And against this server it fails, because this server's certificate was issued by a lab authority that no public store has ever heard of.

```console runnable
$ /bin/ls /etc/ssl/certs/ca-certificates.crt
/etc/ssl/certs/ca-certificates.crt
```

```console runnable
$ test "$(grep -c 'BEGIN CERTIFICATE' /etc/ssl/certs/ca-certificates.crt)" -gt 100 && echo "more than a hundred authorities in the machine's own store"
more than a hundred authorities in the machine's own store
```

That store is a single file on this machine with more than a hundred certificates in it. `sslrootcert=system` is the right answer for a managed database behind a certificate from a public authority, where the certificate the service presents was issued by one of those and the client needs no file of its own. It is the wrong answer for an internal authority, where the client needs that authority's certificate and `verify-full` against it, which is every connection in this lesson.

## The same job in MySQL

MySQL arrives at the same place from the other direction, and the difference is visible in the first command.

```console runnable
$ mysql -NB -e "show variables like 'tls_version'"
tls_version	TLSv1.2,TLSv1.3
```

```console runnable
$ mysql -NB -e "show variables like 'admin_tls_version'"
admin_tls_version	TLSv1.2,TLSv1.3
```

```console runnable
$ mysql -NB -e "select @@require_secure_transport, @@ssl_cipher, @@ssl_ca, @@ssl_cert, @@ssl_key"
0	NULL	ca.pem	server-cert.pem	server-key.pem
```

TLS is already on. Nobody turned it on, nobody made a certificate, and nobody edited a file. The server generated an authority and a certificate for itself the first time it started, wrote them into the data directory, and has been offering encryption ever since. The three file name settings are filled in with those generated files, and the administration port has a protocol version list of its own, because MySQL has a second listener for administrative connections and it is configured separately.

```console runnable
$ mysql -NB -e "select @@have_ssl" 2>&1 | head -1
ERROR 1193 (HY000) at line 1: Unknown system variable 'have_ssl'
```

The status variable that older guides use to ask whether TLS is available was removed in this version, and asking for it is an error about an unknown variable rather than an empty answer. The modern answer is that TLS is always available, so the question stopped meaning anything.

The authority and the server certificate are public documents, so they can be copied out and read.

```console runnable
$ sudo cp /var/lib/mysql/ca.pem /var/lib/mysql/server-cert.pem /home/learner/lab/tc/ && sudo chown learner:learner /home/learner/lab/tc/ca.pem /home/learner/lab/tc/server-cert.pem && echo "two public certificates, copied out"
two public certificates, copied out
```

```console runnable
$ openssl x509 -in ca.pem -noout -subject -issuer
subject=CN=MySQL_Server_8.4.11_Auto_Generated_CA_Certificate
issuer=CN=MySQL_Server_8.4.11_Auto_Generated_CA_Certificate
```

```console runnable
$ openssl x509 -in server-cert.pem -noout -subject -issuer
subject=CN=MySQL_Server_8.4.11_Auto_Generated_Server_Certificate
issuer=CN=MySQL_Server_8.4.11_Auto_Generated_CA_Certificate
```

A self signed authority whose name says what made it, and a server certificate issued by it whose name says the same. This is the arrangement that makes MySQL encrypted out of the box, and it is also the reason that encryption is weaker than it looks. Every MySQL server in the world generates a certificate with that shape, no client has any way to recognise this one in particular, and an organisation that wants the protection a certificate is supposed to give replaces all three files with ones from an authority it controls.

Whether a particular connection used any of it is a session status variable.

```console runnable
$ mysql -t -e "show session status where Variable_name in ('Ssl_version', 'Ssl_cipher')"
+---------------+-------+
| Variable_name | Value |
+---------------+-------+
| Ssl_cipher    |       |
| Ssl_version   |       |
+---------------+-------+
```

```console runnable
$ mysql --ssl-mode=REQUIRED -NB -e "select 'required, and the socket counts as secure'"
required, and the socket counts as secure
```

Empty, because this connection came in over the Unix socket and a socket has nothing to encrypt. Asking for encryption on a socket connection succeeds anyway, which is MySQL treating a local socket as already secure, and is the same judgement Postgres makes when it refuses to let `hostssl` match a socket connection at all.

Over TCP the same two variables are filled in.

```console runnable
$ MYSQL_PWD=labpass mysql -h 127.0.0.1 -u tls -t -e "show session status where Variable_name in ('Ssl_version', 'Ssl_cipher')"
+---------------+------------------------+
| Variable_name | Value                  |
+---------------+------------------------+
| Ssl_cipher    | TLS_AES_128_GCM_SHA256 |
| Ssl_version   | TLSv1.3                |
+---------------+------------------------+
```

TLS 1.3 with a 128 bit suite, negotiated with nobody asking for it, which is the default behaviour and the thing that makes MySQL different from Postgres here. A client can turn it off.

```console runnable
$ MYSQL_PWD=labpass mysql -h 127.0.0.1 -u tls --ssl-mode=DISABLED -t -e "show session status where Variable_name in ('Ssl_version', 'Ssl_cipher')"
+---------------+-------+
| Variable_name | Value |
+---------------+-------+
| Ssl_cipher    |       |
| Ssl_version   |       |
+---------------+-------+
```

That is the parameter worth understanding, because its name is misleading. `--ssl-mode` is the client's demand, and its values run from `DISABLED` through `PREFERRED`, which is the default, to `REQUIRED`, `VERIFY_CA` and `VERIFY_IDENTITY`. The last three correspond exactly to the three strict values of Postgres `sslmode`, and `PREFERRED` corresponds to `prefer`, with the same weakness, which is that it accepts a plain connection without complaint.

```console runnable
$ MYSQL_PWD=labpass mysql -h 127.0.0.1 -u tls --tls-version=TLSv1.1 -NB -e "select 1" 2>&1 | head -1
ERROR 2026 (HY000): SSL connection error: TLS version is invalid
```

```console runnable
$ MYSQL_PWD=labpass mysql -h 127.0.0.1 -u tls --ssl-mode=VERIFY_CA -NB -e "select 1" 2>&1 | head -1
ERROR 2026 (HY000): SSL connection error: CA certificate is required if ssl-mode is VERIFY_CA or VERIFY_IDENTITY
```

```console runnable
$ MYSQL_PWD=labpass mysql -h 127.0.0.1 -u tls --ssl-mode=VERIFY_CA --ssl-ca=/home/learner/lab/tc/ca.pem -NB -e "select 'verified against the authority MySQL made for itself'"
verified against the authority MySQL made for itself
```

```console runnable
$ MYSQL_PWD=labpass mysql -h 127.0.0.1 -u tls --ssl-mode=VERIFY_IDENTITY --ssl-ca=/home/learner/lab/tc/ca.pem -NB -e "select 1" 2>&1 | head -1
ERROR 2026 (HY000): SSL connection error: error:0A000086:SSL routines::certificate verify failed
```

Four refusals, and each one is the counterpart of something in the Postgres half of this lesson. A protocol version outside the server's list is refused by the client library before a connection is made. Asking to verify the authority without naming one is refused as incomplete rather than silently downgraded. Naming the generated authority makes verification succeed, which proves the file that was copied out is the one in use. And verifying the identity fails, because the generated certificate is issued to a name that is not any host name, which is the same name mismatch as earlier in this lesson arriving in a different sentence.

There is one more setting on the server side, and it is the counterpart of `hostssl`.

MySQL has `require_secure_transport`, which is a global boolean, and the previous block showed it off. When it is on, every connection that is not encrypted or over a socket is refused, which is the whole of what `hostssl` does, applied to the entire server at once rather than per record. That is the shape of the difference this module keeps finding. Postgres puts the decision in a file of records, so a cluster can require encryption from one network and not from another. MySQL puts it in one switch, with a per account version of it available as a requirement clause on the account, which the lesson on peer, ident and certificates used.

## And in SQLite

```console runnable
$ sqlite3 /home/learner/lab/tc/s.db "select count(*) from pragma_pragma_list where name like '%ssl%' or name like '%tls%' or name like '%cipher%'"
0
```

```console runnable
$ sqlite3 /home/learner/lab/tc/s.db "select count(*) from pragma_function_list where name like '%ssl%' or name like '%encrypt%'"
0
```

No pragma and no function having anything to do with any of it, which follows from the first sentence of every SQLite section in this module. There is no connection. The engine is a library inside the application and the data is a file the library reads, so there is no wire for anything to travel along and nothing to encrypt it with.

That is not the same as saying the data is safe. It means the question has moved. A file that sits on a disk is protected by the file's mode and the account that owns it, which the lesson on peer, ident and certificates ended on, and a file that is copied to another machine is protected by whatever copied it. An application built on SQLite that has to protect its data in transit encrypts the transfer, and one that has to protect it at rest encrypts the file or the disk, with one of the third party builds that add exactly those pragmas, or with the operating system's own encryption. None of it is the engine's business, and the whole of the machinery in this lesson exists because for the other two engines it is.

## What to remember

Turning TLS on is four settings and a reload. The server is not restarted, the sessions that already exist are not affected, and every connection made after the reload is offered encryption.

Availability is not a requirement. A `hostssl` record is what makes encryption compulsory for the connections it matches, and the error a plain connection gets ends with the words no encryption.

Fifteen of the sixteen settings whose name begins with ssl are reloadable, and the sixteenth is the name of the library, which is not a setting.

The client decides what it verifies and the server cannot tell the difference. `verify-ca` checks the authority, `verify-full` checks the authority and the name, and anything weaker checks nothing worth having.

Direct negotiation saves a round trip and refuses to work with a weak `sslmode`, because there is no question asked and so no honest way to fall back.

A protocol version mismatch is reported by both ends, each naming its own range, and the server's log line is the one that describes the configuration you can change.

`ssl_ciphers` applies to TLS 1.2 and below, and `ssl_tls13_ciphers` applies to TLS 1.3, so a connection at the version you did not configure will ignore the setting you did.

A bad value in `ssl_groups` is logged at reload time and otherwise ignored, so the connection keeps working with the groups that were already in place and nothing visibly fails.

Replacing the certificate and key files and reloading swaps them on a running server, and the log says nothing about it because no setting changed.

A key with a passphrase needs `ssl_passphrase_command`, which must never wait for a human, and without `ssl_passphrase_command_supports_reload` it takes away the ability to rotate the certificate by reload.

A certificate cannot be withdrawn, only listed. `ssl_crl_file` names the list, the client gets an alert naming revocation, and the server log names the depth at which the check failed.

`sslrootcert=system` means the machine's public authority store, requires `verify-full`, and is for a service whose certificate came from a public authority rather than from one of your own.

MySQL has TLS on from the first time it starts, with a certificate it generated for itself that no client can meaningfully verify, and `require_secure_transport` is its one switch version of `hostssl`.

SQLite has no connection, so none of this exists in it, and the same protection comes from the file's mode or from encrypting the file or the disk underneath it.

```quiz
id: tl-q1
question: A cluster has a certificate and a key in place and needs TLS turned on with no downtime. What does that take?
options:
  - text: Writing the settings and reloading, since every one of them is sighup
    correct: true
  - text: A restart, because ssl is a postmaster setting
    why: It is not. Its context is sighup, like fifteen of the sixteen.
  - text: A restart only if the key is in the data directory
    why: Where the files live changes nothing about which context the settings have.
  - text: A reload for the files and a restart for ssl itself
    why: One reload picks up all four, and the server start time proves it was never restarted.
explain: The four settings are appended, one reload applies them, and the postmaster start time afterwards is the one from before.
```
```quiz
id: tl-q2
question: A connection with sslmode set to disable is refused with an error whose last words are no encryption. What is wrong?
options:
  - text: The only record matching that address is hostssl, so an unencrypted connection matches nothing
    correct: true
  - text: The role has no password set
    why: No record matched, so no method was reached and no password was ever asked for.
  - text: The server has ssl turned off
    why: A server with ssl off refuses differently, and the client library says so before any record is consulted.
  - text: The client certificate was missing
    why: Nothing has asked for a client certificate. The failure is about the connection type field.
explain: The clause on the end of that error says which half of the comparison failed, and no encryption means the record wanted an encrypted connection.
```
```quiz
id: tl-q3
question: Why does a client refuse to use direct negotiation together with sslmode set to prefer?
options:
  - text: Direct negotiation never asks, so a fallback would send the first bytes in the clear
    correct: true
  - text: Direct negotiation needs a client certificate, which prefer does not supply
    why: The two things are unrelated. Direct negotiation says nothing about client certificates.
  - text: Servers before version 17 do not understand prefer
    why: They do not understand direct negotiation, which is a different problem and a different error.
  - text: prefer is not a real value of sslmode
    why: It is, and it is the default. The refusal is about the combination.
explain: With nothing asked and nothing answered, a weak mode could only fall back blindly, so the client library refuses the pair.
```
```quiz
id: tl-q4
question: ssl_ciphers was narrowed to one suite and reloaded, and a new connection still reports a different cipher. Why?
options:
  - text: The connection is TLS 1.3, whose suites come from ssl_tls13_ciphers instead
    correct: true
  - text: The reload did not take effect
    why: The setting took effect. A connection forced down to TLS 1.2 uses exactly the suite that was named.
  - text: ssl_prefer_server_ciphers is off, so the client chose
    why: It is on by default, and in any case the server would still have been choosing from its own list.
  - text: The suite named was not supported, so the server fell back
    why: An unsupported suite would have left no suites at that version and the connection would have failed.
explain: The two settings cover different protocol versions, and a TLS 1.3 connection reads the other one.
```
```quiz
id: tl-q5
question: The files named by ssl_cert_file and ssl_key_file are overwritten and the server is reloaded. What does the log show?
options:
  - text: The reload line and nothing else, because no setting changed
    correct: true
  - text: A line for each of the two settings that changed
    why: Neither setting changed. They still name the same two file names.
  - text: A warning that the certificate was replaced
    why: There is no such line. The server has no way to describe what changed inside a file.
  - text: Nothing at all, because reloading does not reread certificates
    why: It does reread them, which is why the next connection gets the new certificate.
explain: What changed is the contents of two files, and the configuration that names them is exactly as it was.
```
```quiz
id: tl-q6
question: A server whose key has a passphrase is given a new certificate and reloaded, and the log says the SSL configuration was not reloaded. What happened?
options:
  - text: Reloading the key would mean running the passphrase command again, which needs the setting beside it
    correct: true
  - text: The new certificate does not match the key
    why: That is a different failure with a different message, and here the key was never reread at all.
  - text: The passphrase command printed nothing
    why: It works at startup. The refusal is about running it again during a reload.
  - text: The revocation list is missing
    why: No revocation list is involved, and a missing one is reported by name.
explain: Without ssl_passphrase_command_supports_reload the server keeps the configuration it had, and the old certificate stays in use.
```
```quiz
id: tl-q7
question: What does a certificate revocation list contain?
options:
  - text: The serial numbers of the certificates the authority has withdrawn, signed by that authority
    correct: true
  - text: The certificates themselves, so the server can compare them
    why: Only the numbers are listed, which is why the file stays small.
  - text: The names of the roles that may no longer connect
    why: There are no role names in it. A role is the cluster's business and the list is the authority's.
  - text: A list of authorities that are no longer trusted
    why: That would be a change to the authority file. The list is about certificates one authority issued.
explain: A serial number is unique within an authority, and the list is simply the set of numbers that authority will no longer stand behind.
```
```quiz
id: tl-q8
question: A connection sets sslrootcert to system and sslmode to verify-ca, and is refused before any connection is made. Why?
options:
  - text: The public store may only be used with verify-full, because trusting it without checking the name means nothing
    correct: true
  - text: The machine has no certificate store
    why: It has one, in a single file with more than a hundred certificates in it.
  - text: The server does not offer a publicly issued certificate
    why: True here, but that failure happens later and says the verification failed.
  - text: system is not a value sslrootcert accepts
    why: It is, and it is the right value for a service behind a public authority.
explain: The refusal is the client library's, and it is the same reasoning that makes direct negotiation refuse a weak mode.
```
```quiz
id: tl-q9
question: A fresh MySQL server has never been configured for TLS. What does a TCP connection to it report?
options:
  - text: An encrypted connection, using the certificate the server generated for itself at first start
    correct: true
  - text: Nothing, because TLS has to be turned on first
    why: That is the Postgres answer. MySQL generates its own files and has encryption on from the start.
  - text: An encrypted connection whose certificate came from a public authority
    why: The certificate is self issued, which is why verifying the identity against it fails.
  - text: An error, because require_secure_transport defaults to on
    why: It defaults to off. Encryption is offered, not required.
explain: The generated authority and certificate make the connection encrypted by default, and also make it unverifiable by anybody who did not copy those files out.
```
```task
id: tl-on
title: "On with a reload, and required for a record"
goal: |
  Build a cluster of your own on port 5661 in this folder, with an authority named task-ca and a certificate for the name localhost. Start it with TLS off, turn TLS on by writing the four settings and reloading, then require encryption for the TCP record, and write four files.

  1. `before.txt` -- the part of the client error from the words server does not support onwards, from a connection that insisted on encryption while TLS was off.
  2. `on.txt` -- what `show ssl` reports after the reload.
  3. `ver.txt` -- the protocol version `pg_stat_ssl` reports for an encrypted connection.
  4. `plain.txt` -- the part of the error from the words no pg_hba onwards, for an unencrypted connection once the record is hostssl.
folder: /home/learner/lab/tc-lab/on
setup: |
  mkdir -p /home/learner/lab/tc-lab/on
  rm -f /home/learner/lab/tc-lab/on/before.txt /home/learner/lab/tc-lab/on/on.txt /home/learner/lab/tc-lab/on/ver.txt /home/learner/lab/tc-lab/on/plain.txt
hints:
  - 'The four settings are ssl, ssl_cert_file, ssl_key_file and ssl_ca_file, and the two file names are relative to the data directory, so copy the certificate and the key into it.'
  - 'Both keys have to be mode 600 or neither the server nor the client library will use them.'
  - 'Wait for a reload by counting the received SIGHUP lines in the log before and after, rather than sleeping for a fixed time.'
  - 'Point the client at your own authority with sslrootcert, since nothing else will recognise it.'
checks:
  - name: what a client gets before TLS is on
    run: cd /home/learner/lab/tc-lab/on && test -s before.txt && cat before.txt
    expect: |
      server does not support SSL, but SSL was required
  - name: the setting after the reload
    run: cd /home/learner/lab/tc-lab/on && test -s on.txt && cat on.txt
    expect: |
      on
  - name: the version that was negotiated
    run: cd /home/learner/lab/tc-lab/on && test -s ver.txt && cat ver.txt
    expect: |
      TLSv1.3
  - name: the record that wanted encryption
    run: cd /home/learner/lab/tc-lab/on && test -s plain.txt && cat plain.txt
    expect: |
      no pg_hba.conf entry for host "127.0.0.1", user "app", database "postgres", no encryption
timeout: 300
solution: |
  cd /home/learner/lab/tc-lab/on
  rm -f before.txt on.txt ver.txt plain.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/tc-lab/on
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\n" >> pg/postgresql.conf
  printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 trust' > pg/pg_hba.conf
  openssl req -new -x509 -days 365 -noenc -keyout ca.key -out ca.crt -subj "/CN=task-ca" 2>/dev/null
  openssl req -new -noenc -keyout server.key -out server.csr -subj "/CN=localhost" 2>/dev/null
  openssl x509 -req -in server.csr -CA ca.crt -CAkey ca.key -days 365 -out server.crt 2>/dev/null
  chmod 600 ca.key server.key
  cp server.crt server.key ca.crt pg/
  pg_ctl -D pg -l pg.log -o "-p 5661 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5661 PGDATABASE=postgres
  psql -w -q -c "create role app login"
  psql -w "host=127.0.0.1 port=5661 user=app sslmode=require" -tAq -c "select 1" 2>&1 | grep -o 'server does not support SSL.*' > before.txt
  printf '%s\n' "ssl = on" "ssl_cert_file = 'server.crt'" "ssl_key_file = 'server.key'" "ssl_ca_file = 'ca.crt'" >> pg/postgresql.conf
  N=$(grep -c 'received SIGHUP' pg.log)
  pg_ctl -D pg reload > /dev/null
  until [ "$(grep -c 'received SIGHUP' pg.log)" -gt "$N" ]; do sleep 0.1; done
  sleep 0.4
  psql -w -tAq -c "show ssl" > on.txt
  psql -w "host=127.0.0.1 port=5661 user=app sslmode=require sslrootcert=$T/ca.crt" -tAq -c "select version from pg_stat_ssl where pid = pg_backend_pid()" > ver.txt
  printf '%s\n' 'local all learner trust' 'hostssl all all 127.0.0.1/32 trust' > pg/pg_hba.conf
  N=$(grep -c 'received SIGHUP' pg.log)
  pg_ctl -D pg reload > /dev/null
  until [ "$(grep -c 'received SIGHUP' pg.log)" -gt "$N" ]; do sleep 0.1; done
  sleep 0.4
  psql -w "host=127.0.0.1 port=5661 user=app sslmode=disable" -tAq -c "select 1" 2>&1 | grep -o 'no pg_hba.conf entry.*' > plain.txt
  pg_ctl -D pg -m fast stop > /dev/null
```
```task
id: tl-key
title: "A key the server cannot read by itself"
goal: |
  Build a cluster of your own on port 5662 in this folder with TLS configured, whose private key has the passphrase labpass on it. Try to start it with nothing to supply the passphrase, then give it a command that does, and finally replace the certificate with one for another name and reload. Write four files.

  1. `fail.txt` -- the FATAL line in the log from the attempt that could not start.
  2. `start.txt` -- the last line pg_ctl printed when the server did start.
  3. `conn.txt` -- the protocol version of an encrypted connection to the running server.
  4. `reload.txt` -- the log line saying the SSL configuration was not reloaded.
folder: /home/learner/lab/tc-lab/key
setup: |
  mkdir -p /home/learner/lab/tc-lab/key
  rm -f /home/learner/lab/tc-lab/key/fail.txt /home/learner/lab/tc-lab/key/start.txt /home/learner/lab/tc-lab/key/conn.txt /home/learner/lab/tc-lab/key/reload.txt
hints:
  - 'Encrypt a copy of the key with openssl rsa and the aes256 option, and give the passphrase with passout.'
  - 'The failed start still writes to the log, so the FATAL line is there to be read afterwards.'
  - 'ssl_passphrase_command is a shell command whose output is used, so echo is enough here.'
  - 'A certificate for a second name can be issued by the same authority with another pair of openssl commands.'
checks:
  - name: the start that could not read the key
    run: cd /home/learner/lab/tc-lab/key && test -s fail.txt && cat fail.txt
    expect: |
      FATAL:  could not load private key file "server.key": processing error
  - name: the start that could
    run: cd /home/learner/lab/tc-lab/key && test -s start.txt && cat start.txt
    expect: |
      server started
  - name: the connection it serves
    run: cd /home/learner/lab/tc-lab/key && test -s conn.txt && cat conn.txt
    expect: |
      TLSv1.3
  - name: the reload it would not do
    run: cd /home/learner/lab/tc-lab/key && test -s reload.txt && cat reload.txt
    expect: |
      LOG:  SSL configuration was not reloaded
timeout: 300
solution: |
  cd /home/learner/lab/tc-lab/key
  rm -f fail.txt start.txt conn.txt reload.txt start.out
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/tc-lab/key
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\n" >> pg/postgresql.conf
  printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 trust' > pg/pg_hba.conf
  openssl req -new -x509 -days 365 -noenc -keyout ca.key -out ca.crt -subj "/CN=task-ca" 2>/dev/null
  openssl req -new -noenc -keyout server.key -out server.csr -subj "/CN=localhost" 2>/dev/null
  openssl x509 -req -in server.csr -CA ca.crt -CAkey ca.key -days 365 -out server.crt 2>/dev/null
  openssl req -new -noenc -keyout other.key -out other.csr -subj "/CN=other-host" 2>/dev/null
  openssl x509 -req -in other.csr -CA ca.crt -CAkey ca.key -days 365 -out other.crt 2>/dev/null
  openssl rsa -in server.key -aes256 -passout pass:labpass -out enc.key 2>/dev/null
  chmod 600 ca.key server.key other.key enc.key
  cp server.crt ca.crt pg/
  cp enc.key pg/server.key
  chmod 600 pg/server.key
  printf '%s\n' "ssl = on" "ssl_cert_file = 'server.crt'" "ssl_key_file = 'server.key'" "ssl_ca_file = 'ca.crt'" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5662 -k $T" start > /dev/null 2>&1
  grep 'could not load private key' pg.log | tail -1 > fail.txt
  printf '%s\n' "ssl_passphrase_command = 'echo labpass'" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5662 -k $T" start > start.out 2>&1
  tail -1 start.out > start.txt
  psql -w "host=127.0.0.1 port=5662 user=learner dbname=postgres sslmode=require sslrootcert=$T/ca.crt" -tAq -c "select version from pg_stat_ssl where pid = pg_backend_pid()" > conn.txt
  cp other.crt pg/server.crt
  N=$(grep -c 'received SIGHUP' pg.log)
  pg_ctl -D pg reload > /dev/null
  until [ "$(grep -c 'received SIGHUP' pg.log)" -gt "$N" ]; do sleep 0.1; done
  sleep 0.4
  grep 'SSL configuration was not reloaded' pg.log | tail -1 > reload.txt
  pg_ctl -D pg -m fast stop > /dev/null
```
```task
id: tl-crl
title: "A certificate the authority took back"
goal: |
  Build a cluster of your own on port 5663 in this folder whose only TCP record is hostssl with the cert method, with an authority named task-ca, a server certificate for localhost, and two client certificates both for the name app. Revoke one of the two, put the list in front of the server, and write four files.

  1. `rev.txt` -- the last line openssl printed when the certificate was revoked.
  2. `count.txt` -- how many serial numbers the generated list holds.
  3. `ok.txt` -- what the role reports as the current user when it connects with the certificate that was not revoked.
  4. `no.txt` -- the DETAIL line in the server log for the revoked one.
folder: /home/learner/lab/tc-lab/crl
setup: |
  mkdir -p /home/learner/lab/tc-lab/crl
  rm -f /home/learner/lab/tc-lab/crl/rev.txt /home/learner/lab/tc-lab/crl/count.txt /home/learner/lab/tc-lab/crl/ok.txt /home/learner/lab/tc-lab/crl/no.txt
hints:
  - 'Revoking needs a small configuration of its own naming an index file, a crlnumber file, the authority certificate and its key.'
  - 'The index file starts empty and the crlnumber file starts with a number in it.'
  - 'Generating the list is a second openssl ca command with the gencrl option, and the server setting is ssl_crl_file.'
  - 'Count the entries by asking openssl crl for the text form and counting the lines naming a serial number.'
checks:
  - name: the authority changing its mind
    run: cd /home/learner/lab/tc-lab/crl && test -s rev.txt && cat rev.txt
    expect: |
      Database updated
  - name: how long the list is
    run: cd /home/learner/lab/tc-lab/crl && test -s count.txt && cat count.txt
    expect: |
      1
  - name: the certificate that still works
    run: cd /home/learner/lab/tc-lab/crl && test -s ok.txt && cat ok.txt
    expect: |
      app
  - name: the one that does not
    run: cd /home/learner/lab/tc-lab/crl && test -s no.txt && cat no.txt
    expect: |
      DETAIL:  Client certificate verification failed at depth 0: certificate revoked.
timeout: 300
solution: |
  cd /home/learner/lab/tc-lab/crl
  rm -f rev.txt count.txt ok.txt no.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log ca
  T=/home/learner/lab/tc-lab/crl
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\n" >> pg/postgresql.conf
  openssl req -new -x509 -days 365 -noenc -keyout ca.key -out ca.crt -subj "/CN=task-ca" 2>/dev/null
  openssl req -new -noenc -keyout server.key -out server.csr -subj "/CN=localhost" 2>/dev/null
  openssl x509 -req -in server.csr -CA ca.crt -CAkey ca.key -days 365 -out server.crt 2>/dev/null
  openssl req -new -noenc -keyout c1.key -out c1.csr -subj "/CN=app" 2>/dev/null
  openssl x509 -req -in c1.csr -CA ca.crt -CAkey ca.key -days 365 -out c1.crt 2>/dev/null
  openssl req -new -noenc -keyout c2.key -out c2.csr -subj "/CN=app" 2>/dev/null
  openssl x509 -req -in c2.csr -CA ca.crt -CAkey ca.key -days 365 -out c2.crt 2>/dev/null
  chmod 600 ca.key server.key c1.key c2.key
  cp server.crt server.key ca.crt pg/
  mkdir -p ca
  : > ca/index.txt
  echo 1000 > ca/crlnumber
  printf '%s\n' '[ca]' 'default_ca = lab' '[lab]' "database = $T/ca/index.txt" "crlnumber = $T/ca/crlnumber" "certificate = $T/ca.crt" "private_key = $T/ca.key" 'default_md = sha256' 'default_crl_days = 30' > ca/openssl.cnf
  openssl ca -config ca/openssl.cnf -revoke c1.crt 2>&1 | tail -1 > rev.txt
  openssl ca -config ca/openssl.cnf -gencrl -out crl.pem > /dev/null 2>&1
  openssl crl -in crl.pem -noout -text | grep -c 'Serial Number:' > count.txt
  cp crl.pem pg/crl.pem
  printf '%s\n' "ssl = on" "ssl_cert_file = 'server.crt'" "ssl_key_file = 'server.key'" "ssl_ca_file = 'ca.crt'" "ssl_crl_file = 'crl.pem'" >> pg/postgresql.conf
  printf '%s\n' 'local all learner trust' 'hostssl all all 127.0.0.1/32 cert' > pg/pg_hba.conf
  pg_ctl -D pg -l pg.log -o "-p 5663 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5663 PGDATABASE=postgres
  psql -w -q -c "create role app login"
  psql -w "host=127.0.0.1 port=5663 user=app sslmode=verify-ca sslrootcert=$T/ca.crt sslcert=$T/c2.crt sslkey=$T/c2.key" -tAq -c "select current_user" > ok.txt
  psql -w "host=127.0.0.1 port=5663 user=app sslmode=verify-ca sslrootcert=$T/ca.crt sslcert=$T/c1.crt sslkey=$T/c1.key" -tAq -c "select 1" > /dev/null 2>&1
  grep 'certificate revoked' pg.log | tail -1 > no.txt
  pg_ctl -D pg -m fast stop > /dev/null
```
