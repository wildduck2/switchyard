---
id: oauth-and-token-validators
title: "OAuth and token validators"
summary: "The record, the one setting and the shared library a cluster needs before a bearer token can authenticate anybody, and exactly where the chain stops when the library is not there."
minutes: 45
objectives:
  - "Write an oauth record, and name the two arguments it cannot be written without."
  - "Say what the one setting does, and read the log line a cluster gets when a record needs it and it is empty."
  - "Say which end of the connection talks to the issuer, and which end checks the token."
  - "Read the four refusals a client gets before a token is ever requested."
  - "Describe the validator module's contract from the header the server installs."
---

Every method in this module so far has ended with the server comparing something. A password against a stored verifier, an operating system user name against a role name, a certificate subject against a role name, an answer from a directory against a result code. This lesson is about the one method where the server compares nothing and asks nothing, because the thing it is handed is already an answer, and the only question left is whether to believe it.

That thing is a bearer token. The client gets one from an issuer, which is a machine that knows who people are and hands out short lived strings saying so, and then presents it to the database. The database does not know the person, does not know their password, and has no way to check the string by looking at it. It needs something to tell it whether that string is good and whose it is, and that something is a shared library the cluster loads. There is no stock one. This lesson shows the whole chain and exactly where it stops on a cluster nobody has built a library for, which is where it stops on this machine and on every cluster that has not deliberately gone and got one.

The lab cluster is on port 5671 in a data directory of its own with an empty logging prefix, so every line quoted from its log is the line the server wrote. The role `app` exists and has no password, which it does not need, for the reason the lesson on external directories gave about a password nobody uses being a password nobody rotates. What it does need is to exist and to have login, which is a matter for the module on [[roles-and-security]].

## One setting, and one line of it

The module on [[configuration]] spent ten lessons on a cluster's settings. This method has exactly one.

```console runnable
$ psql -w -x -c "select name, setting, boot_val, context, vartype from pg_settings where name like 'oauth%'"
-[ RECORD 1 ]-----------------------
name     | oauth_validator_libraries
setting  | 
boot_val | 
context  | sighup
vartype  | string
```

Its context is `sighup`, so it can be changed with a reload. Its type is a string and its boot value is empty, which is the state of the setting on every cluster that has not been configured for this, and a cluster with that setting empty cannot use the method at all. The name is plural and the value is a list, in the same way `shared_preload_libraries` is a list, and that is because a cluster may be given more than one validator and let each record name the one it wants.

There is no setting anywhere with the word token in its name.

```console runnable
$ psql -w -tAq -c "select count(*) from pg_settings where name like '%token%' or name like '%bearer%'"
0
```

That is worth one command because it is the shape of the whole feature. Nothing about the token lives in the server's configuration. The token is produced somewhere else, carried by the client, and judged by the library, and the server's own configuration holds only the name of the library and, in the records, the name of the issuer the token is supposed to have come from.

The client half of this needs to talk to the issuer over HTTPS, so it needs an HTTP client, and that is a build option.

```console runnable
$ pg_config --configure | tr ' ' '\n' | grep -E 'libcurl|with-ssl'
'--with-libcurl'
```

This build has it, which means `libpq` here can perform the flow that gets a token. The library that does it is a separate file, kept apart from the rest of `libpq` so that a program which never uses the method does not have to carry it.

```console runnable
$ /bin/ls /usr/lib/aarch64-linux-gnu/ | grep -i oauth
libpq-oauth.a
```

That is the client side, and it is present. The server side is a different thing entirely and the server ships none of it.

```console runnable
$ /bin/ls /usr/lib/postgresql/18/lib/ | grep -c -i -E 'oauth|validator'
0
```

Zero files. The server installs the header that says what a validator must look like, which this lesson reads at the end, and nothing that implements one. That is the fact to carry through the rest of the lesson, and it is not a defect of this machine. The server's position is that judging a token is a decision about an organisation's identity provider, and that nobody can ship a default for it, so the cluster is expected to supply the code.

## A record the server will not take

The method goes in the fifth field of a `pg_hba.conf` record, like every other method in this module, and it takes arguments in the sixth. Here is a complete one, with an issuer and a scope, written over the file the way the earlier lessons of this module wrote it.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 oauth issuer="https://127.0.0.1:31900" scope="openid"' > pg/pg_hba.conf
```

Nothing has been reloaded yet, so nothing has happened. The file on disk is not the rules in force, which is the first thing the lesson on the pg_hba file established. Reload it and watch the log.

```console runnable
$ N=$(grep -c 'not reloaded' pg.log)
```

```console runnable
$ pg_ctl -D pg reload > /dev/null
```

```console runnable
$ until [ "$(grep -c 'not reloaded' pg.log)" -gt "$N" ]; do sleep 0.1; done
```

```console runnable
$ tail -3 pg.log
LOG:  oauth_validator_libraries must be set for authentication method oauth
CONTEXT:  line 2 of configuration file "/home/learner/lab/ov/pg/pg_hba.conf"
LOG:  /home/learner/lab/ov/pg/pg_hba.conf was not reloaded
```

Three lines, and the middle one is the only reason the first is readable. The server says that the setting must be set for this method, then says which line of which file it is talking about, then says that the file as a whole was not reloaded. That last line is the one that matters operationally and it is the same line the lesson on the pg_hba file met for a misspelled method and the lesson on user name maps met for a missing include. One bad record rejects the whole file, and the rules that were in force before the reload stay in force.

The view that parses the file says the same thing from the other direction.

```console runnable
$ psql -w -tAq -c "select error from pg_hba_file_rules where line_number = 2"
oauth_validator_libraries must be set for authentication method oauth
```

That row is there because the view parses the file when it is queried, rather than reporting what the server is using, which is the distinction the lesson on the pg_hba file made at length. So the file has an error in it and the server is still deciding connections by the rules it had before, which were the trust rules the cluster was created with.

```console runnable
$ psql -w "host=127.0.0.1 user=app dbname=postgres connect_timeout=10" -tAq -c "select 'the record that was refused is deciding nothing'"
the record that was refused is deciding nothing
```

That connection should have been subject to the record written two commands ago and it was not, because that record is not in force and never was. A record the server refused is not a stricter rule, and it is not a looser one either. It is nothing at all, and the rule it was supposed to replace is still doing its job. On a cluster where somebody adds an oauth record to tighten things up, reloads, reads no log, and goes home, the connections carry on being decided by whatever was there before.

## The setting, and what it does to the record

Give the setting a value. The name `alpha` is not a file that exists, which is deliberate and comes back later.

```console runnable
$ psql -w -q -c "alter system set oauth_validator_libraries = 'alpha'" > /dev/null
```

```console runnable
$ pg_ctl -D pg reload > /dev/null
```

```console runnable
$ until [ "$(psql -w -tAq -c 'show oauth_validator_libraries')" = "alpha" ]; do sleep 0.1; done
```

```console runnable
$ psql -w -tAq -c "show oauth_validator_libraries"
alpha
```

The reload took, because the setting is `sighup`. Now look at the record again.

```console runnable
$ psql -w -x -c "select rule_number, type, auth_method, options, error from pg_hba_file_rules where line_number = 2"
-[ RECORD 1 ]--------------------------------------------------------------
rule_number | 2
type        | host
auth_method | oauth
options     | {issuer=https://127.0.0.1:31900,scope=openid,validator=alpha}
error       | 
```

It has a rule number, which means it parsed and is part of the sequence, and it has no error. The three options are interesting. Two of them were written in the file. The third was not.

The `validator` option names which of the libraries in the setting should judge tokens for this record, and when the setting lists exactly one library the server fills the option in for you, because there is nothing else it could be. Writing it explicitly changes nothing.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 oauth issuer="https://127.0.0.1:31900" scope="openid" validator="alpha"' > pg/pg_hba.conf; psql -w -tAq -c "select coalesce(error, options::text) from pg_hba_file_rules where line_number = 2"
{issuer=https://127.0.0.1:31900,scope=openid,validator=alpha}
```

Naming something that is not in the setting is refused.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 oauth issuer="https://127.0.0.1:31900" scope="openid" validator="beta"' > pg/pg_hba.conf; psql -w -tAq -c "select error from pg_hba_file_rules where line_number = 2"
validator "beta" is not permitted by oauth_validator_libraries
```

That error is the reason the setting exists at all. Without it, a record in `pg_hba.conf` could name any shared library on the machine and the server would load it into a backend during authentication, which is to say that whoever can write the connection file could run code in the server. The setting is an allow list, it lives in `postgresql.conf` where only a superuser can change it, and the record may only pick from it.

## Two arguments the record cannot do without

Most of the methods in this module can be written as a bare word. This one cannot, and the two it has company with are the directory methods of the previous lesson, which were refused with nothing but a method name for the same reason.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 oauth' > pg/pg_hba.conf; psql -w -tAq -c "select error from pg_hba_file_rules where line_number = 2"
authentication method "oauth" requires argument "scope" to be set
```

A record with the method and nothing else is refused, and the server names one of the two things it wants. Supply that one and it names the other.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 oauth scope="openid"' > pg/pg_hba.conf; psql -w -tAq -c "select error from pg_hba_file_rules where line_number = 2"
authentication method "oauth" requires argument "issuer" to be set
```

Supply the issuer alone and it goes back to asking for the scope.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 oauth issuer="https://127.0.0.1:31900"' > pg/pg_hba.conf; psql -w -tAq -c "select error from pg_hba_file_rules where line_number = 2"
authentication method "oauth" requires argument "scope" to be set
```

So the two are both required and the server reports them one at a time, which means a reader fixing a record by adding whatever the error asked for will see the same shape of error twice before the line parses. Both errors are worth reading closely because the wording is the one the lesson on the pg_hba file saw for a method that needs an argument, and it says requires argument rather than anything about a syntax error, so the line was understood and rejected on its content.

What the two arguments mean is the whole design of the method. The issuer is the machine the client should go to for a token, and the server sends it to the client at the start of authentication so that the client knows where to go without having been configured with it. The scope is what the client should ask that issuer for, which in this world is the name of the permission the database needs the token to carry. Neither of them is checked by the server against anything. They are instructions passed through to the client, and the checking happens afterwards, inside the library, against the token that comes back.

An empty scope is accepted.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 oauth issuer="https://127.0.0.1:31900" scope=""' > pg/pg_hba.conf; psql -w -tAq -c "select coalesce(error, options::text) from pg_hba_file_rules where line_number = 2"
{issuer=https://127.0.0.1:31900,scope=,validator=alpha}
```

That is not a mistake in the file. It means the server is telling the client to ask for a token with no particular scope, which is what some issuers want, and the view shows the option present with nothing after the equals sign. An empty value and an absent value are different things here, and only the absent one is an error.

A scope with spaces in it is one value, because a scope list in this protocol is space separated.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 oauth issuer="https://127.0.0.1:31900" scope="openid email profile"' > pg/pg_hba.conf; psql -w -tAq -c "select coalesce(error, options::text) from pg_hba_file_rules where line_number = 2"
{issuer=https://127.0.0.1:31900,"scope=openid email profile",validator=alpha}
```

The view quotes it in the array, which is the array type being careful about a value containing a separator, exactly as the lesson on external directories saw with an LDAP search filter. The record has one scope option whose value is three words.

A realistic issuer looks like this rather than like a loopback address with a port.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 oauth issuer="https://sso.example.test/realms/pg" scope="openid"' > pg/pg_hba.conf; psql -w -tAq -c "select coalesce(error, options::text) from pg_hba_file_rules where line_number = 2"
{issuer=https://sso.example.test/realms/pg,scope=openid,validator=alpha}
```

The server does not care which it is, and it does not try to reach it. The issuer is a string to be handed to the client, and whether it resolves and answers is a question the client finds out about, in a step the server never sees.

## Which records it may go on, and the two options about names

The methods of the previous two lessons each had a restriction, because each needed something a particular kind of connection could not supply. Peer needs a socket and `cert` needs an encrypted TCP connection. This method needs neither, because everything it uses travels inside the protocol, so it goes on anything.

```console runnable
$ printf '%s\n' 'local all learner trust' 'hostssl all all 127.0.0.1/32 oauth issuer="https://127.0.0.1:31900" scope="openid"' > pg/pg_hba.conf; psql -w -tAq -c "select coalesce(error, type || ' ' || auth_method) from pg_hba_file_rules where line_number = 2"
hostssl oauth
```

A `hostssl` record takes it, which is what any deployment using it would actually write, because a bearer token is a credential and sending one over an unencrypted connection hands it to anybody watching. The server does not enforce that and the record type is how a cluster does.

```console runnable
$ printf '%s\n' 'local all learner oauth issuer="https://127.0.0.1:31900" scope="openid"' 'host all all 127.0.0.1/32 trust' > pg/pg_hba.conf; psql -w -tAq -c "select coalesce(error, type || ' ' || auth_method) from pg_hba_file_rules where line_number = 1"
local oauth
```

A `local` record takes it too, which is more of a curiosity than a configuration, since the method exists for clients that get their identity from an identity provider over a network and a client on the same machine has a socket and `peer`.

Then the names. A token that authenticates somebody carries a name, and that name is a name in the issuer's world, which is almost never a role name, for exactly the reasons the lesson on user name maps gave about certificate subjects. So this is one of the methods that takes a map.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 oauth issuer="https://127.0.0.1:31900" scope="openid" map=tokens' > pg/pg_hba.conf; psql -w -tAq -c "select coalesce(error, options::text) from pg_hba_file_rules where line_number = 2"
{map=tokens,issuer=https://127.0.0.1:31900,scope=openid,validator=alpha}
```

The option is in the array alongside the arguments, and the map itself is an entry in the other file.

```console runnable
$ printf '%s\n' 'tokens alice@lab.test app' > pg/pg_ident.conf
```

```console runnable
$ psql -w -c "select map_name, sys_name, pg_username, error from pg_ident_file_mappings"
 map_name |    sys_name    | pg_username | error 
----------+----------------+-------------+-------
 tokens   | alice@lab.test | app         | 
(1 row)
```

That entry says that the external name `alice@lab.test` may connect as the role `app`, and it is the same entry the lesson on user name maps wrote for a certificate whose subject was an address at a domain. The difference is where the name comes from. For `cert` it comes off the certificate. Here it comes out of the library, which is handed the token and reports a name for it, and that name is what the map matches against.

There is a second way to do it, and it is the one that makes this method different from every other one that takes a map.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 oauth issuer="https://127.0.0.1:31900" scope="openid" delegate_ident_mapping=1' > pg/pg_hba.conf; psql -w -tAq -c "select coalesce(error, options::text) from pg_hba_file_rules where line_number = 2"
{issuer=https://127.0.0.1:31900,scope=openid,validator=alpha,delegate_ident_mapping=true}
```

The option is written as a one and reported as true, which the lesson on external directories saw with a boolean LDAP option. What it means is that the server will not do the name translation at all, and will instead ask the library for the role name directly. The library is handed the role the client asked for, along with the token, and answers yes or no about that pair. That is a real design choice rather than a shortcut, because an identity provider often knows more about a person than their name, and a library that can see group memberships in a token can answer a question a file of name pairs cannot.

The two cannot both be in one record.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 oauth issuer="https://127.0.0.1:31900" scope="openid" map=tokens delegate_ident_mapping=1' > pg/pg_hba.conf; psql -w -tAq -c "select error from pg_hba_file_rules where line_number = 2"
map cannot be used in combination with delegate_ident_mapping
```

Which is the server refusing to be asked to translate a name and also not translate it. The error is worth noting because it is the only one in this lesson that is about two options rather than one.

The other side of the map option is the error from the lesson on user name maps, which now reads with all six methods meaning something.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 trust map=tokens' > pg/pg_hba.conf; psql -w -tAq -c "select error from pg_hba_file_rules where line_number = 2" | fold -s -w 92
authentication option "map" is only valid for authentication methods ident, peer, gssapi, 
sspi, cert, and oauth
```

Peer and `ident` and `cert` were the previous two lessons, `gssapi` and `sspi` were the lesson before that, and this is the sixth. Every method on that list proves a name that is not already a role name, and every method not on it either proves nothing or proves the role name itself.

## What the client has to be told

Put the plain record back and reload it, this time with no error in the file, so that the rule is actually deciding something.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 oauth issuer="https://127.0.0.1:31900" scope="openid"' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null
```

```console runnable
$ until psql -w "host=127.0.0.1 user=app dbname=postgres connect_timeout=10" -c "select 1" 2>&1 | grep -q 'OAuth'; do sleep 0.2; done
```

```console runnable
$ psql -w -tAq -c "select rule_number || ' ' || auth_method from pg_hba_file_rules where line_number = 2"
2 oauth
```

Rule two, method oauth, in force. Now connect as `app` the way every other lesson in this module has.

```console runnable
$ psql -w "host=127.0.0.1 user=app dbname=postgres connect_timeout=10" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: connection to server at "127.0.0.1", port 5671 failed: server requires OAuth 
authentication, but oauth_issuer and oauth_client_id are not both set
```

The connection did not fail because the token was bad. It failed because the client would not start. The client has to be told two things before it will attempt this method, and neither of them has a default, and the message names both. One is not enough.

```console runnable
$ psql -w "host=127.0.0.1 user=app dbname=postgres oauth_issuer=https://127.0.0.1:31900 connect_timeout=10" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: connection to server at "127.0.0.1", port 5671 failed: server requires OAuth 
authentication, but oauth_issuer and oauth_client_id are not both set
```

```console runnable
$ psql -w "host=127.0.0.1 user=app dbname=postgres oauth_client_id=lab connect_timeout=10" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: connection to server at "127.0.0.1", port 5671 failed: server requires OAuth 
authentication, but oauth_issuer and oauth_client_id are not both set
```

The same sentence three times, and in all three the client never opened an authentication exchange. Look at the log.

```console runnable
$ tail -1 pg.log
LOG:  received SIGHUP, reloading configuration files
```

The last line in the server log is the reload from four commands ago. Three connection attempts, nothing written, because the client decided locally that it could not proceed and said so. This is the same shape as the client side refusals in the lesson on TLS, where an `sslmode` the client could not honour produced an error with nothing in the server log, and it is worth recognising, because an administrator reading the log of a cluster whose clients are all failing this way will find an empty log and conclude the clients are not reaching the server.

Why the client needs those two is the design. The issuer the server sends in its challenge says where to get a token. The client identifier says which application is asking, and an issuer will not hand out a token to an application it has never heard of, so the identifier has to be registered with the issuer and configured into the client. The server cannot supply it, because the server is not the application. So a connection string for this method carries a value that was given to the application by whoever runs the identity provider.

Supply both and the attempt goes further.

```console runnable
$ psql -w "host=127.0.0.1 user=app dbname=postgres oauth_issuer=https://127.0.0.1:31900 oauth_client_id=lab connect_timeout=10" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: connection to server at "127.0.0.1", port 5671 failed: FATAL:  could not 
access file "alpha": No such file or directory
```

That is a different failure entirely, and it is the server's, not the client's. The prefix says FATAL, which is a server log level, so this sentence was written by the server and sent down the connection. The server named the library from the setting and could not find a file for it, which is what `alpha` was always going to do.

```console runnable
$ tail -1 pg.log
FATAL:  could not access file "alpha": No such file or directory
```

And this time the log has it, which is the whole difference between the two kinds of failure in this section. The client refusing to start leaves nothing. The client starting and the server failing leaves a line.

The order of events is worth stating, because it is not obvious and it decides what you can test. The server does not load the validator when it reads the configuration file, and does not load it when the record matches. It loads it when the client sends the first message of the authentication exchange, which is to say that the library is loaded inside the backend serving that connection, at the moment it is needed, and the failure to load it is reported to that one client.

The client takes two more parameters beyond the required pair.

```console runnable
$ psql -w "host=127.0.0.1 user=app dbname=postgres oauth_issuer=https://127.0.0.1:31900 oauth_client_id=lab oauth_client_secret=labpass oauth_scope=openid connect_timeout=10" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: connection to server at "127.0.0.1", port 5671 failed: FATAL:  could not 
access file "alpha": No such file or directory
```

A client secret and a scope, both optional. The secret is for the case where the issuer requires the application to prove which application it is, and the scope overrides the one the server asked for. All four names begin with the same word, and that is the whole list.

```console runnable
$ psql -w "host=127.0.0.1 user=app dbname=postgres oauth_token=labtoken connect_timeout=10" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: invalid connection option "oauth_token"
```

There is no parameter for handing over a token you already have. The client gets the token itself, by going to the issuer, which is the part of this that is genuinely new in a database connection library and the reason the HTTP client is a build option.

## A library that is not a validator

The previous failure was a name with no file behind it. The next one up is a file that exists and is not the right kind of thing, which is the failure a cluster gets the first time somebody points the setting at a library they built for something else. A shared library of one function will do.

```console runnable
$ printf '%s\n' 'int lab_nothing(void) { return 0; }' > empty.c
```

```console runnable
$ gcc -fPIC -shared -o empty.so empty.c && stat -c '%a %n' empty.so
755 empty.so
```

Point the setting at it, without the extension, which is how every library setting in the server is written.

```console runnable
$ psql -w -q -c "alter system set oauth_validator_libraries = '/home/learner/lab/ov/empty'" > /dev/null
```

```console runnable
$ pg_ctl -D pg reload > /dev/null
```

```console runnable
$ until psql -w -tAq -c 'show oauth_validator_libraries' | grep -q empty; do sleep 0.1; done
```

```console runnable
$ psql -w -tAq -c "show oauth_validator_libraries"
"/home/learner/lab/ov/empty"
```

The value comes back in quotes, which it did not when it was `alpha`. That is the list type quoting an element that contains a character a list would otherwise treat as punctuation, the same behaviour `shared_preload_libraries` has, and it means a path in this setting reads back differently from a bare name. Nothing is wrong.

Now connect.

```console runnable
$ psql -w "host=127.0.0.1 user=app dbname=postgres oauth_issuer=https://127.0.0.1:31900 oauth_client_id=lab connect_timeout=10" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: connection to server at "127.0.0.1", port 5671 failed: FATAL:  incompatible 
library "/home/learner/lab/ov/empty.so": missing magic block
HINT:  Extension libraries are required to use the PG_MODULE_MAGIC macro.
```

```console runnable
$ tail -2 pg.log
FATAL:  incompatible library "/home/learner/lab/ov/empty.so": missing magic block
HINT:  Extension libraries are required to use the PG_MODULE_MAGIC macro.
```

Two lines, and the second one is the server being helpful about a mistake it sees often. Every shared library the server loads has to contain a block of identifying data put there by a macro, which records the version it was compiled against, and a file without it is refused rather than called into. That check is not specific to this method. It is the check every extension library goes through, and it is the reason a library built for one major version cannot be loaded into another.

A validator has a second magic number on top of that one, which the header at the end of this lesson shows, so a library that passes this check can still be refused for not being a validator.

## What the client can insist on

The lesson on password methods introduced `require_auth`, which is the client saying what it will accept before it accepts anything. It covers this method.

```console runnable
$ psql -w "host=127.0.0.1 user=app dbname=postgres oauth_issuer=https://127.0.0.1:31900 oauth_client_id=lab require_auth=oauth connect_timeout=10" -tAq -c "select 1" 2>&1 | head -1 | fold -s -w 92
psql: error: connection to server at "127.0.0.1", port 5671 failed: FATAL:  incompatible 
library "/home/learner/lab/ov/empty.so": missing magic block
```

That is the library failure again, which means the requirement was satisfied. The server asked for this method, the client was willing, and the attempt proceeded to the point where it broke for an unrelated reason.

```console runnable
$ psql -w "host=127.0.0.1 user=app dbname=postgres oauth_issuer=https://127.0.0.1:31900 oauth_client_id=lab require_auth=scram-sha-256 connect_timeout=10" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: connection to server at "127.0.0.1", port 5671 failed: authentication method 
requirement "scram-sha-256" failed: server requested OAUTHBEARER authentication
```

A client insisting on a password method gets a refusal from its own library naming what the server asked for instead, and the name in it is the protocol's name for this mechanism rather than the name in the record. That is the name to recognise in a client error, because it is not the word in the configuration file.

```console runnable
$ psql -w "host=127.0.0.1 user=app dbname=postgres oauth_issuer=https://127.0.0.1:31900 oauth_client_id=lab require_auth=none connect_timeout=10" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: connection to server at "127.0.0.1", port 5671 failed: authentication method 
requirement "none" failed: server requested SASL authentication
```

And a client insisting on no authentication at all is told something more general, because this mechanism is one of a family and the server's offer at that point in the protocol is the family. Both of these are the client refusing, so neither is in the server log, and both are worth having because a cluster that moves a set of roles onto this method will produce exactly these two sentences in the logs of every client that was pinned to something else.

## What a validator has to be

The server installs a header that says what the library must contain, and reading it is the clearest statement of the division of labour anywhere in this lesson.

```console runnable
$ grep -n 'oauth_validator_libraries_string' /usr/include/postgresql/18/server/libpq/oauth.h
19:extern PGDLLIMPORT char *oauth_validator_libraries_string;
```

The setting is a C variable the module can see, which is the first hint that the module is expected to be part of the server rather than a program beside it.

```console runnable
$ sed -n '34,52p' /usr/include/postgresql/18/server/libpq/oauth.h | grep -v '^$'
typedef struct ValidatorModuleResult
{
	/*
	 * Should be set to true if the token carries sufficient permissions for
	 * the bearer to connect.
	 */
	bool		authorized;
	/*
	 * If the token authenticates the user, this should be set to a palloc'd
	 * string containing the SYSTEM_USER to use for HBA mapping. Consider
	 * setting this even if result->authorized is false so that DBAs may use
	 * the logs to match end users to token failures.
	 *
	 * This is required if the module is not configured for ident mapping
	 * delegation. See the validator module documentation for details.
	 */
	char	   *authn_id;
} ValidatorModuleResult;
```

That is what the library answers with. Two fields. Whether the token is good enough to let this connection proceed, and the name to use, with a comment recommending that the name be filled in even for a refusal so that the log can connect a failure to a person. The last sentence of that comment is the delegation case from earlier, where the module answers about the role directly and so has no name to report.

```console runnable
$ sed -n '62,66p' /usr/include/postgresql/18/server/libpq/oauth.h
typedef void (*ValidatorStartupCB) (ValidatorModuleState *state);
typedef void (*ValidatorShutdownCB) (ValidatorModuleState *state);
typedef bool (*ValidatorValidateCB) (const ValidatorModuleState *state,
									 const char *token, const char *role,
									 ValidatorModuleResult *result);
```

Three functions, of which only the middle one is required, and the signature of the third is the whole method in one line. The module is handed the token and the role the client asked for, and fills in a result. It is not handed the issuer, the scope, or anything else from the record, and it is not given a chance to talk to the client.

```console runnable
$ sed -n '74,83p' /usr/include/postgresql/18/server/libpq/oauth.h | grep -v '^$'
#define PG_OAUTH_VALIDATOR_MAGIC 0x20250220
typedef struct OAuthValidatorCallbacks
{
	uint32		magic;			/* must be set to PG_OAUTH_VALIDATOR_MAGIC */
	ValidatorStartupCB startup_cb;
	ValidatorShutdownCB shutdown_cb;
	ValidatorValidateCB validate_cb;
} OAuthValidatorCallbacks;
```

A number the module must set, with a comment saying it is reserved for an emergency inside a stable release line, and the three callbacks beside it.

```console runnable
$ sed -n '90,91p' /usr/include/postgresql/18/server/libpq/oauth.h
typedef const OAuthValidatorCallbacks *(*OAuthValidatorModuleInit) (void);
extern PGDLLEXPORT const OAuthValidatorCallbacks *_PG_oauth_validator_module_init(void);
```

And one symbol by name, which the server looks up after the library loads and calls to get the callbacks. A library that has the ordinary magic block and not this symbol loads and then fails, which is the third failure in the sequence this lesson has been walking up, after a name with no file and a file with no magic block.

So the contract is small. One symbol, one required function, two fields to fill in. What is not small is what the function has to do to answer honestly, which is to check a signature against a key it fetched from the issuer, check the issuer and the audience and the expiry, and check that the scope the database asked for is in the token. That is why there is no default one.

## Putting it back

Clear the setting and the file, so the cluster is as it was.

```console runnable
$ psql -w -q -c "alter system reset oauth_validator_libraries" > /dev/null
```

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 trust' > pg/pg_hba.conf; : > pg/pg_ident.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null
```

```console runnable
$ until [ -z "$(psql -w -tAq -c 'show oauth_validator_libraries')" ]; do sleep 0.1; done
```

```console runnable
$ psql -w "host=127.0.0.1 user=app dbname=postgres connect_timeout=10" -tAq -c "select 'back to trust, and the setting is empty again'"
back to trust, and the setting is empty again
```

Which is the whole feature removed in four commands, and worth doing because it is the honest summary of where this method sits. It is one setting and one word in a record, and a cluster that is not using it has no trace of it anywhere.

## The same job in MySQL

MySQL has a method of this kind and this server does not have it, which is worth seeing rather than being told. The authentication plugins are rows in a table, as the lesson on password methods showed.

```console runnable
$ mysql -t -e "select plugin_name, plugin_status from information_schema.plugins where plugin_type = 'AUTHENTICATION' order by plugin_name"
+-----------------------+---------------+
| plugin_name           | plugin_status |
+-----------------------+---------------+
| auth_socket           | ACTIVE        |
| caching_sha2_password | ACTIVE        |
| mysql_native_password | DISABLED      |
| sha256_password       | ACTIVE        |
+-----------------------+---------------+
```

Four, and they are the two password plugins, the old one that is disabled, and the socket plugin from the lesson on peer and ident and certificates. Nothing about tokens. Asking for the one that does this job names it in the server's own vocabulary.

```console runnable
$ mysql -e "create user 'oidc'@'%' identified with authentication_openid_connect" 2>&1 | head -1
ERROR 1524 (HY000) at line 1: Plugin 'authentication_openid_connect' is not loaded
```

There is a second one, for a particular cloud provider's identity service, and it is not there either.

```console runnable
$ mysql -e "create user 'oidc'@'%' identified with authentication_oci" 2>&1 | head -1
ERROR 1524 (HY000) at line 1: Plugin 'authentication_oci' is not loaded
```

Not loaded, in both cases, which is the honest answer rather than a complaint about a syntax error, and it means the statement is valid and the plugin is absent. Where a plugin would be is a directory.

```console runnable
$ mysql -NB -e "select @@authentication_policy, @@plugin_dir"
*,,	/usr/lib/mysql/plugin/
```

The policy in the first position is the default for an account that does not say, which the lesson on password methods covered, and the directory is where plugin files live.

```console runnable
$ /bin/ls /usr/lib/mysql/plugin/ | grep -i -E 'auth|oidc|openid'
auth_socket.so
```

One file, the socket plugin, and that is the whole of the authentication plugins that are not built into the server. MySQL's identity provider plugins are part of the commercial edition, so on a community server the answer is not that it needs configuring but that it is not there to configure.

The shape of the difference is the one this module keeps finding. MySQL puts the method in the account, so a token method would be named per account in a statement, and the code that judges the token would be a plugin the server loads at startup for every account that uses it. Postgres puts the method in a record, so one line hands a pattern of connections to a library, and the library is loaded per connection at the moment it is needed. The Postgres arrangement is the reason this lesson could watch the loading fail one connection at a time.

## And in SQLite

There is nothing here, for the reason there has been nothing in the last five lessons.

```console runnable
$ sqlite3 /home/learner/lab/ov/s.db "select count(*) from pragma_pragma_list where name like '%auth%' or name like '%token%'"
0
```

No pragma with either word in its name. There is no connection to authenticate, no account to authenticate, and nothing that could carry a token.

```console runnable
$ sqlite3 /home/learner/lab/ov/s.db "select count(*) from pragma_function_list where name like '%token%' or name like '%jwt%'"
2
```

Two functions match on the word, and both of them are the full text search tokenizer registration function under its two signatures, which is a different sense of the word entirely.

What a token actually means for an application built on SQLite is worth a sentence, because it is the one place in this module where the answer is not simply that the question has moved to the file's mode. An application that authenticates people with bearer tokens and keeps its data in SQLite does the whole of this lesson in its own code. It takes the token off the request, checks the signature against the issuer's key, decides which of its own users that is, and only then opens the file and runs a statement. The file's owner and mode decide whether the application may read the data at all, and nothing in the engine knows that any of it happened. The division of labour is the same one, with the validator being application code and the record being an `if` statement.

```quiz
id: oa-q1
question: A complete oauth record is added to pg_hba.conf on a cluster whose oauth_validator_libraries is empty, and the file is reloaded. What is deciding connections afterwards?
options:
  - text: The rules that were in force before the reload, because the whole file was rejected
    correct: true
  - text: The new record, since it parsed correctly
    why: It did not parse. The setting being empty is reported as an error on that line.
  - text: Nothing, because a cluster with a rejected file refuses every connection
    why: A rejected file leaves the previous rules running. The server does not stop deciding.
  - text: The new record for TCP connections and the old rules for socket connections
    why: The file is accepted or rejected as a whole. There is no partial reload.
explain: One bad record rejects the file, the log says it was not reloaded, and the old rules carry on.
```
```quiz
id: oa-q2
question: What are the two arguments an oauth record cannot be written without?
options:
  - text: issuer and scope
    correct: true
  - text: issuer and validator
    why: The validator is filled in by the server when the setting lists one library, and is optional in every case.
  - text: issuer and client_id
    why: The client identifier is a client side connection parameter. It is not in the record at all.
  - text: scope and map
    why: A map is optional, and a record with only a scope is refused for having no issuer.
explain: The server reports them one at a time, so a record missing both produces the same shape of error twice.
```
```quiz
id: oa-q3
question: A record names validator with a value that is not in oauth_validator_libraries. Why is that refused rather than simply loaded?
options:
  - text: Because otherwise whoever can edit pg_hba.conf could make the server load any library on the machine
    correct: true
  - text: Because the validator name has to match the record type
    why: The record type and the validator name have nothing to do with each other.
  - text: Because only one validator may exist on a cluster
    why: The setting is a list and may hold several, with each record picking one.
  - text: Because the server checks that the file exists when it parses the record
    why: It does not. A library that does not exist is only discovered when a client connects.
explain: The setting is an allow list in postgresql.conf, which only a superuser can change, and a record may only choose from it.
```
```quiz
id: oa-q4
question: A client connects to an oauth record with oauth_issuer set and oauth_client_id not set. What appears in the server log?
options:
  - text: Nothing, because the client refused to start the exchange
    correct: true
  - text: A FATAL line naming the missing parameter
    why: The server never learns which client parameters were set, so it cannot report one missing.
  - text: A line saying the validator could not be loaded
    why: The validator is loaded when the client sends its first authentication message, which never happened.
  - text: A connection authorized line, since the record matched
    why: No connection was authorized. The attempt ended in the client library.
explain: Both parameters are required by the client before it will attempt the method, and the refusal is local to the client.
```
```quiz
id: oa-q5
question: When does the server load the validator library?
options:
  - text: When a client sends the first message of the authentication exchange
    correct: true
  - text: At startup, like a library in shared_preload_libraries
    why: Nothing is loaded at startup. A cluster with a missing library starts perfectly.
  - text: When the configuration file is read, so that a bad library is caught by a reload
    why: A reload checks the name against the setting and nothing else. The file is never opened.
  - text: When the record matches, before the client is asked for anything
    why: The record matching is not enough. The library is loaded in the backend at the moment it is needed.
explain: It is loaded per connection, inside the backend serving it, which is why the failure is reported to one client and logged once.
```
```quiz
id: oa-q6
question: A library compiled from an ordinary C file is named in oauth_validator_libraries, and a connection fails with a complaint about a missing magic block. What is wrong?
options:
  - text: The file has none of the identifying data every server library has to carry
    correct: true
  - text: The validator magic number is wrong
    why: That is a second check, further on. This failure is the one every extension library faces.
  - text: The file is not executable
    why: A shared library does not need to be executable, and the message would be about access rather than contents.
  - text: The library was compiled for a different architecture
    why: That failure comes from the loader and names the architecture.
explain: Every library the server loads has to contain the block a macro puts there, and a validator has a second magic number on top of that.
```
```quiz
id: oa-q7
question: What does delegate_ident_mapping change about how a connection is authenticated?
options:
  - text: The library is asked about the role name directly, instead of reporting a name for a map to translate
    correct: true
  - text: The map is applied by the library rather than by the server
    why: There is no map involved. The two options cannot appear in one record.
  - text: The role no longer has to exist in the cluster
    why: The role still has to exist and still has to have login.
  - text: The server skips the record and lets the issuer decide which record applies
    why: The issuer never sees the record. Record selection is finished before authentication starts.
explain: It exists because a library that can read a token's group memberships can answer a question a file of name pairs cannot.
```
```quiz
id: oa-q8
question: A client sets require_auth to scram-sha-256 and connects to an oauth record. What does it report?
options:
  - text: That the requirement failed because the server requested OAUTHBEARER authentication
    correct: true
  - text: That the role has no password set
    why: No password was ever asked for, and the client refused before the server could report anything.
  - text: That the record does not permit scram-sha-256
    why: The error comes from the client library, which knows nothing about records.
  - text: Nothing, since require_auth accepts any method the server offers
    why: The whole purpose of the parameter is to refuse methods the client did not list.
explain: The name in that error is the protocol's name for the mechanism, not the word written in the configuration file.
```
```quiz
id: oa-q9
question: A community MySQL server is asked to create an account with the identity provider plugin. What happens?
options:
  - text: The statement is valid and fails because the plugin is not loaded
    correct: true
  - text: The account is created and cannot be used
    why: Nothing is created. The server refuses the statement outright.
  - text: A syntax error, because the clause is not part of the language
    why: The clause is part of the language. The plugin is what is absent.
  - text: The account is created with the default plugin instead
    why: The server never silently substitutes a method. That would be a weaker account than the one asked for.
explain: Those plugins are part of the commercial edition, so on a community server the honest answer is that there is nothing to configure.
```
```task
id: oa-set
title: "The setting a record cannot do without"
goal: |
  Build a cluster of your own on port 5681 in this folder, with an empty logging prefix. Add an oauth record for the TCP address with an issuer of https://sso.task.test and a scope of openid, reload it while oauth_validator_libraries is empty, then set that setting to taskval and reload again, and write four files.

  1. `refused.txt` -- the part of the log line from the words pg_hba.conf onwards, saying the file was not reloaded.
  2. `error.txt` -- the error the view that parses the file reports for that record.
  3. `inforce.txt` -- the rule number and the method for that record once the setting has a value, separated by one space.
  4. `opts.txt` -- the options the view reports for that record, as it prints them.
folder: /home/learner/lab/ov-lab/set
setup: |
  mkdir -p /home/learner/lab/ov-lab/set
  rm -f /home/learner/lab/ov-lab/set/refused.txt /home/learner/lab/ov-lab/set/error.txt /home/learner/lab/ov-lab/set/inforce.txt /home/learner/lab/ov-lab/set/opts.txt
hints:
  - 'Keep a local all learner trust line first in the file, since the view is restricted to a superuser and your own session has to be able to read it.'
  - 'Wait for a reload by counting a line in the log before and after it, rather than sleeping for a fixed time.'
  - 'The setting is sighup, so a reload is enough and the server never has to be restarted.'
  - 'The options column is an array, so cast it to text to print it the way the lesson does.'
checks:
  - name: the file that was not reloaded
    run: cd /home/learner/lab/ov-lab/set && test -s refused.txt && cat refused.txt
    expect: |
      pg_hba.conf was not reloaded
  - name: what the view says is wrong with the record
    run: cd /home/learner/lab/ov-lab/set && test -s error.txt && cat error.txt
    expect: |
      oauth_validator_libraries must be set for authentication method oauth
  - name: the record once the setting has a value
    run: cd /home/learner/lab/ov-lab/set && test -s inforce.txt && cat inforce.txt
    expect: |
      2 oauth
  - name: the options, including the one nobody wrote
    run: cd /home/learner/lab/ov-lab/set && test -s opts.txt && cat opts.txt
    expect: |
      {issuer=https://sso.task.test,scope=openid,validator=taskval}
timeout: 300
solution: |
  cd /home/learner/lab/ov-lab/set
  rm -f refused.txt error.txt inforce.txt opts.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/ov-lab/set
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\n" >> pg/postgresql.conf
  printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 trust' > pg/pg_hba.conf
  pg_ctl -D pg -l pg.log -o "-p 5681 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5681 PGDATABASE=postgres
  printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 oauth issuer="https://sso.task.test" scope="openid"' > pg/pg_hba.conf
  N=$(grep -c 'not reloaded' pg.log)
  pg_ctl -D pg reload > /dev/null
  until [ "$(grep -c 'not reloaded' pg.log)" -gt "$N" ]; do sleep 0.1; done
  grep -o 'pg_hba.conf was not reloaded' pg.log | tail -1 > refused.txt
  psql -w -tAq -c "select error from pg_hba_file_rules where line_number = 2" > error.txt
  psql -w -q -c "alter system set oauth_validator_libraries = 'taskval'" > /dev/null
  pg_ctl -D pg reload > /dev/null
  until [ "$(psql -w -tAq -c 'show oauth_validator_libraries')" = "taskval" ]; do sleep 0.1; done
  psql -w -tAq -c "select rule_number || ' ' || auth_method from pg_hba_file_rules where line_number = 2" > inforce.txt
  psql -w -tAq -c "select options::text from pg_hba_file_rules where line_number = 2" > opts.txt
  pg_ctl -D pg -m fast stop > /dev/null
```
```task
id: oa-args
title: "What the record will and will not take"
goal: |
  Build a cluster of your own on port 5682 in this folder with oauth_validator_libraries set to taskval, and use the view that parses pg_hba.conf to collect four refusals. Write the error for each as the view reports it.

  1. `bare.txt` -- a record whose method is the bare word and nothing else.
  2. `issuer.txt` -- a record with a scope of openid and no issuer.
  3. `val.txt` -- a record naming a validator called other.
  4. `both.txt` -- a record carrying both a map called tokens and delegate_ident_mapping set to 1.
folder: /home/learner/lab/ov-lab/args
setup: |
  mkdir -p /home/learner/lab/ov-lab/args
  rm -f /home/learner/lab/ov-lab/args/bare.txt /home/learner/lab/ov-lab/args/issuer.txt /home/learner/lab/ov-lab/args/val.txt /home/learner/lab/ov-lab/args/both.txt
hints:
  - 'Put the setting in postgresql.conf before the server starts, so every record you write afterwards is judged against it.'
  - 'None of these four records has to be reloaded, because the view parses the file on disk when you query it.'
  - 'Keep a local all learner trust line first so your own session keeps working while the second line is broken.'
  - 'Write each record as the second line of the file and read the error for line number 2.'
checks:
  - name: the method with no arguments at all
    run: cd /home/learner/lab/ov-lab/args && test -s bare.txt && cat bare.txt
    expect: |
      authentication method "oauth" requires argument "scope" to be set
  - name: a scope and no issuer
    run: cd /home/learner/lab/ov-lab/args && test -s issuer.txt && cat issuer.txt
    expect: |
      authentication method "oauth" requires argument "issuer" to be set
  - name: a validator the setting does not list
    run: cd /home/learner/lab/ov-lab/args && test -s val.txt && cat val.txt
    expect: |
      validator "other" is not permitted by oauth_validator_libraries
  - name: a name to translate and no translation
    run: cd /home/learner/lab/ov-lab/args && test -s both.txt && cat both.txt
    expect: |
      map cannot be used in combination with delegate_ident_mapping
timeout: 300
solution: |
  cd /home/learner/lab/ov-lab/args
  rm -f bare.txt issuer.txt val.txt both.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/ov-lab/args
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\noauth_validator_libraries = 'taskval'\n" >> pg/postgresql.conf
  printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 trust' > pg/pg_hba.conf
  pg_ctl -D pg -l pg.log -o "-p 5682 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5682 PGDATABASE=postgres
  printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 oauth' > pg/pg_hba.conf
  psql -w -tAq -c "select error from pg_hba_file_rules where line_number = 2" > bare.txt
  printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 oauth scope="openid"' > pg/pg_hba.conf
  psql -w -tAq -c "select error from pg_hba_file_rules where line_number = 2" > issuer.txt
  printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 oauth issuer="https://sso.task.test" scope="openid" validator="other"' > pg/pg_hba.conf
  psql -w -tAq -c "select error from pg_hba_file_rules where line_number = 2" > val.txt
  printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 oauth issuer="https://sso.task.test" scope="openid" map=tokens delegate_ident_mapping=1' > pg/pg_hba.conf
  psql -w -tAq -c "select error from pg_hba_file_rules where line_number = 2" > both.txt
  printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 trust' > pg/pg_hba.conf
  pg_ctl -D pg -m fast stop > /dev/null
```
```task
id: oa-lib
title: "A client that will not start, and a library that is not a validator"
goal: |
  Build a cluster of your own on port 5683 in this folder, with oauth_validator_libraries set to taskval and an oauth record for the TCP address with an issuer of https://sso.task.test and a scope of openid. A role called app should exist. Then walk up three failures and write four files.

  1. `noparam.txt` -- the part of the client error from the words server requires onwards, for a connection that set neither client parameter.
  2. `quiet.txt` -- the number of FATAL lines in the server log at that point.
  3. `missing.txt` -- the part of the client error from the words could not access onwards, for a connection that set both parameters while the setting still names taskval.
  4. `magic.txt` -- the part of the client error from the words incompatible library onwards, once the setting names a shared library you compiled yourself from an ordinary C file.
folder: /home/learner/lab/ov-lab/lib
setup: |
  mkdir -p /home/learner/lab/ov-lab/lib
  rm -f /home/learner/lab/ov-lab/lib/noparam.txt /home/learner/lab/ov-lab/lib/quiet.txt /home/learner/lab/ov-lab/lib/missing.txt /home/learner/lab/ov-lab/lib/magic.txt
hints:
  - 'The two client parameters are oauth_issuer and oauth_client_id, and the client refuses to start unless both are set.'
  - 'Compile the library with gcc given the position independent and shared options, and name the setting without the extension.'
  - 'Give the second connection a connect_timeout so a probe can never hang.'
  - 'Wait for the new setting by reading it back with show until it changes, rather than sleeping for a fixed time.'
checks:
  - name: the client that would not start
    run: cd /home/learner/lab/ov-lab/lib && test -s noparam.txt && cat noparam.txt
    expect: |
      server requires OAuth authentication, but oauth_issuer and oauth_client_id are not both set
  - name: and left nothing behind
    run: cd /home/learner/lab/ov-lab/lib && test -s quiet.txt && cat quiet.txt
    expect: |
      0
  - name: a library name with no file
    run: cd /home/learner/lab/ov-lab/lib && test -s missing.txt && cat missing.txt
    expect: |
      could not access file "taskval": No such file or directory
  - name: a file that is not a module
    run: cd /home/learner/lab/ov-lab/lib && test -s magic.txt && cat magic.txt
    expect: |
      incompatible library "/home/learner/lab/ov-lab/lib/empty.so": missing magic block
timeout: 300
solution: |
  cd /home/learner/lab/ov-lab/lib
  rm -f noparam.txt quiet.txt missing.txt magic.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log empty.c empty.so
  T=/home/learner/lab/ov-lab/lib
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\noauth_validator_libraries = 'taskval'\n" >> pg/postgresql.conf
  printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 trust' > pg/pg_hba.conf
  pg_ctl -D pg -l pg.log -o "-p 5683 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5683 PGDATABASE=postgres
  psql -w -q -c "create role app login"
  printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 oauth issuer="https://sso.task.test" scope="openid"' > pg/pg_hba.conf
  N=$(grep -c 'received SIGHUP' pg.log)
  pg_ctl -D pg reload > /dev/null
  until [ "$(grep -c 'received SIGHUP' pg.log)" -gt "$N" ]; do sleep 0.1; done
  sleep 0.4
  psql -w "host=127.0.0.1 port=5683 user=app dbname=postgres connect_timeout=10" -tAq -c "select 1" 2>&1 | grep -o 'server requires OAuth.*' > noparam.txt
  grep -c 'FATAL' pg.log > quiet.txt
  psql -w "host=127.0.0.1 port=5683 user=app dbname=postgres oauth_issuer=https://sso.task.test oauth_client_id=lab connect_timeout=10" -tAq -c "select 1" 2>&1 | grep -o 'could not access file.*' > missing.txt
  printf '%s\n' 'int task_nothing(void) { return 0; }' > empty.c
  gcc -fPIC -shared -o empty.so empty.c
  psql -w -q -c "alter system set oauth_validator_libraries = '$T/empty'" > /dev/null
  pg_ctl -D pg reload > /dev/null
  until psql -w -tAq -c 'show oauth_validator_libraries' | grep -q empty; do sleep 0.1; done
  psql -w "host=127.0.0.1 port=5683 user=app dbname=postgres oauth_issuer=https://sso.task.test oauth_client_id=lab connect_timeout=10" -tAq -c "select 1" 2>&1 | grep -o 'incompatible library.*' > magic.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

## What to remember

The method has one setting, `oauth_validator_libraries`, and a cluster where it is empty cannot use the method at all, because a record that needs it is rejected and takes the whole file with it.

A record needs an issuer and a scope, and the server reports them one at a time, so fixing a record by adding whatever the error asked for means seeing the same shape of error twice.

The issuer and the scope are instructions passed to the client, not things the server checks. The server never contacts the issuer.

The `validator` option picks one library out of the setting, and the setting exists so that a record cannot name any library on the machine, which would let whoever can edit the connection file run code in the server.

A client needs `oauth_issuer` and `oauth_client_id` before it will attempt the method, and with one of them missing it refuses locally and leaves nothing in the server log.

The library is loaded when the client sends the first message of the authentication exchange, inside the backend serving that one connection, so a cluster with a missing library starts and reloads perfectly and fails one connection at a time.

The failures walk up in three steps, a name with no file, a file with no magic block, and a library with no validator symbol, and each of them is reported to the client as a FATAL from the server.

A map works here, and so does `delegate_ident_mapping`, which asks the library about the role name directly instead of having it report a name for the map to translate, and the two cannot be in one record.

The server ships no validator, because judging a token means checking a signature and an issuer and an audience and an expiry against a particular identity provider, and no default can be right.

MySQL's plugins for this are part of the commercial edition, so a community server answers that the plugin is not loaded, and SQLite has nothing because it has no connection to authenticate.
