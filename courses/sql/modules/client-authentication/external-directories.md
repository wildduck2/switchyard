---
id: external-directories
title: "LDAP, GSSAPI and RADIUS"
summary: "The four methods that hand the decision to something outside the cluster, what each one asks of the server and of the client, and the log line that says which."
minutes: 45
objectives:
  - "Say what each of the four external methods asks of the server, of the client and of the network."
  - "Read an LDAP record in both of its modes, and say which mode a record is in and why it cannot be both."
  - "Follow a failed external authentication from the client error to the server log line that names the cause."
  - "Say why a map cannot help an LDAP record, and what does that job instead."
  - "Say when a directory is the right answer, and what it costs to put one in front of a cluster."
---

Every method in the three lessons before this one was decided inside the machine. `scram-sha-256` compared a password against a verifier in `pg_authid`, `peer` asked the kernel, `cert` checked a signature against a file on disk. This lesson is about the four methods that do none of that. Each of them takes the password or the ticket the client offered, hands it to a service somewhere else, and does whatever that service says.

That changes what can go wrong. A wrong password is now a wrong password somewhere you cannot see, the thing that decides may be unreachable, and the server has to be able to find it, talk to it, and trust it. So the useful skill here is not writing the record. It is reading the failure, and for all four methods the failure comes in two halves that say different things, a short line to the client and a longer one in the server log.

The four are `ldap`, which asks a directory server to accept a password; `gss`, which checks a Kerberos ticket the client already holds; `radius`, which asks a RADIUS server over a single UDP exchange; and `pam`, which asks the operating system's own authentication stack. Each of them has to be compiled in, and which ones are is a property of the build rather than of the configuration.

```console runnable
$ pg_config --configure | tr ' ' '\n' | grep -E 'pam|gssapi|ldap|selinux'
'--with-pam'
'--with-gssapi'
'--with-ldap'
'--with-selinux'
```

Four of the options this build was configured with. The three that matter here are the first three, and they are the reason every method in this lesson exists on this server. A build without `--with-ldap` still knows the word `ldap`, but it refuses the record rather than ignoring it, which is the right way round and is the first thing to check on a server where a record that works elsewhere does not work here.

Two methods are in the file format and not in this build, and the error says so in as many words.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 bsd' > pg/pg_hba.conf
```

```console runnable
$ psql -w -tAq -c "select coalesce(auth_method, '(not parsed)'), error from pg_hba_file_rules where line_number = 2" | fold -s -w 92
(not parsed)|invalid authentication method "bsd": not supported by this build
```

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 sspi' > pg/pg_hba.conf
```

```console runnable
$ psql -w -tAq -c "select coalesce(auth_method, '(not parsed)'), error from pg_hba_file_rules where line_number = 2" | fold -s -w 92
(not parsed)|invalid authentication method "sspi": not supported by this build
```

`bsd` is the authentication system of the BSD operating systems and `sspi` is Windows' own, so on Linux neither is compiled in. The wording is worth recognising because it is different from the wording for a misspelled method, which the first lesson of this module showed. A misspelled method is not a method; these two are methods this server cannot perform. In both cases the line does not parse, so there is no rule number and the record is simply not there.

The settings side of these methods is almost empty. Kerberos has three, and nothing else has any.

```console runnable
$ psql -w -c "select name, setting from pg_settings where name like 'krb%' or name = 'gss_accept_delegation' order by name"
         name          |                 setting                 
-----------------------+-----------------------------------------
 gss_accept_delegation | off
 krb_caseins_users     | off
 krb_server_keyfile    | FILE:/etc/postgresql-common/krb5.keytab
(3 rows)
```

```console runnable
$ psql -w -tAq -c "select count(*) from pg_settings where name like 'ldap%' or name like 'radius%' or name like 'pam%'"
0
```

Zero settings whose name begins with `ldap`, `radius` or `pam`, which is unusual enough to be worth a sentence, since the module on [[configuration]] spent ten lessons on a server's settings and authentication has three of them. Everything those three methods need is written in the record itself, in the last field, as options. That is a deliberate choice and a sensible one, because a directory is a property of a network and a record is already a statement about a network, so the two belong together. It also means the options are visible in `pg_hba_file_rules` and nowhere else, which is where the rest of this lesson spends its time.

The three Kerberos settings are the exception, and they are properties of the server as a Kerberos service rather than of any one record. `krb_server_keyfile` names the file holding the server's own key, `krb_caseins_users` decides whether the principal comparison ignores case, and `gss_accept_delegation` decides whether the server will accept a forwarded ticket that lets it act as the client elsewhere, which is off because accepting one is a serious thing to do.

One more thing before the methods. The role still has to exist.

```console runnable
$ psql -w -tAq -c "select rolname || ' | verifier is null: ' || (rolpassword is null)::text from pg_authid where rolname = 'app'"
app | verifier is null: true
```

A role with no verifier at all. None of the four methods looks at `rolpassword`, so a role authenticated by a directory does not need a password in the cluster and should not have one, since a password nobody uses is a password nobody rotates. What the role does need is to exist, and to have `login`. The directory decides whether you are who you say you are. What you may do once you are in is still the cluster's own business, which is the module on [[roles-and-security]]'s subject and has not moved anywhere.

## What a record needs before it is a rule

Two of the four methods are refused outright with no options at all, because there is nothing sensible to default to.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 ldap' > pg/pg_hba.conf
```

```console runnable
$ psql -w -tAq -c "select error from pg_hba_file_rules where line_number = 2" | fold -s -w 92
authentication method "ldap" requires argument "ldapbasedn", "ldapprefix", or "ldapsuffix" 
to be set
```

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 radius' > pg/pg_hba.conf
```

```console runnable
$ psql -w -tAq -c "select error from pg_hba_file_rules where line_number = 2" | fold -s -w 92
authentication method "radius" requires argument "radiusservers" to be set
```

The LDAP error is the better of the two to read closely, because the three option names it lists are not alternatives in the ordinary sense. `ldapprefix` and `ldapsuffix` put the record in one mode and `ldapbasedn` puts it in the other, and the next section is about the difference. The RADIUS error is simpler. A RADIUS exchange is addressed to a server and signed with a shared secret, and without the server there is no address, so the record cannot be a rule.

## LDAP has two modes, and a record is in exactly one of them

LDAP is a directory protocol, and the operation this method uses is a bind, which is LDAP for logging in. A successful bind proves that whoever sent it knows the password of the entry they named. So to check a password, Postgres has to bind as the right entry, and the whole of the difference between the two modes is how it works out which entry that is.

In simple bind mode the record says how to build the entry's name out of the role name, by putting something in front of it and something behind it.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 ldap ldapserver="d.example.com" ldapprefix="cn=" ldapsuffix=",dc=example,dc=com"' > pg/pg_hba.conf
```

```console runnable
$ psql -w -tAq -c "select unnest(options) from pg_hba_file_rules where line_number = 2"
ldapserver=d.example.com
ldapprefix=cn=
ldapsuffix=,dc=example,dc=com
ldapscope=2
```

Four options, of which three are the ones written and the fourth appeared by itself. Given the role name `app`, this record binds as `cn=app,dc=example,dc=com`, with the role name dropped in the middle. That is one round trip to the directory and no configuration on the directory's side at all, which makes it the mode to reach for when the directory's names are predictable.

`ldapscope=2` is the search scope, and it is in the options of every LDAP record whether or not the record searches for anything. Two means subtree, which is the only sensible default, and it is ignored in this mode because this mode does not search.

In search and bind mode the record does not know the entry's name. It says where to look and what attribute to match, and the server finds the entry first.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 ldap ldapserver="d.example.com" ldapbasedn="dc=example,dc=com" ldapsearchattribute="uid" ldapbinddn="cn=svc,dc=example,dc=com" ldapbindpasswd="labpass"' > pg/pg_hba.conf
```

```console runnable
$ psql -w -tAq -c "select unnest(options) from pg_hba_file_rules where line_number = 2"
ldapserver=d.example.com
ldapbasedn=dc=example,dc=com
ldapbinddn=cn=svc,dc=example,dc=com
ldapbindpasswd=labpass
ldapsearchattribute=uid
ldapscope=2
```

Six options now, and the two new ones are the point of the mode. `ldapbasedn` is where the search starts, `ldapsearchattribute` is the attribute whose value has to equal the role name, and `ldapbinddn` with `ldapbindpasswd` are the credentials the server uses to perform the search, because a directory that lets anybody search it anonymously is unusual. So this mode costs two binds and one search. The server binds as the service account, searches for the entry, then binds again as the entry it found with the password the client gave.

Look at the fourth line of that output. The service account's password is in the view in the clear, because it is in the file in the clear, and it has to be. This is the one piece of information in `pg_hba.conf` that is a secret, and it is the reason the first lesson of this module made a point of the file's mode not being checked. Nothing stops you making that file readable by everybody, and in this mode you should not.

A record cannot be in both modes, and the server says so rather than guessing.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 ldap ldapserver="d.example.com" ldapprefix="cn=" ldapbasedn="dc=example,dc=com"' > pg/pg_hba.conf
```

```console runnable
$ psql -w -tAq -c "select error from pg_hba_file_rules where line_number = 2" | fold -s -w 92
cannot mix options for simple bind and search+bind modes
```

The three option names from the earlier error are therefore not a list of three equivalent things. They are a list of two modes, written as one option from the first and either option from the second. If you find yourself wanting a prefix and a base, what you actually want is a search filter.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 ldap ldapserver="d.example.com" ldapbasedn="dc=example,dc=com" ldapsearchattribute="uid" ldapsearchfilter="(uid=$username)"' > pg/pg_hba.conf
```

```console runnable
$ psql -w -tAq -c "select error from pg_hba_file_rules where line_number = 2" | fold -s -w 92
cannot use ldapsearchattribute together with ldapsearchfilter
```

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 ldap ldapserver="d.example.com" ldapbasedn="dc=example,dc=com" ldapsearchfilter="(|(uid=$username)(mail=$username))" ldapbinddn="cn=svc,dc=example,dc=com" ldapbindpasswd="labpass"' > pg/pg_hba.conf
```

```console runnable
$ psql -w -tAq -c "select unnest(options) from pg_hba_file_rules where line_number = 2"
ldapserver=d.example.com
ldapbasedn=dc=example,dc=com
ldapbinddn=cn=svc,dc=example,dc=com
ldapbindpasswd=labpass
ldapsearchfilter=(|(uid=$username)(mail=$username))
ldapscope=2
```

The filter is the general form of the search, and it replaces the attribute rather than joining it. The placeholder in it stands for the role name the client asked for, so this filter finds an entry whose `uid` or whose `mail` is the role name, which is the shape of a directory where people log in with either. An attribute is a filter with one term, so the server refuses the pair to keep the record from saying the same thing twice in two ways.

A record can also be written as a URL, and when it is the server takes it apart.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 ldap ldapurl="ldaps://d.example.com/dc=example,dc=com?uid?sub"' > pg/pg_hba.conf
```

```console runnable
$ psql -w -tAq -c "select unnest(options) from pg_hba_file_rules where line_number = 2"
ldapserver=d.example.com
ldapport=636
ldapscheme=ldaps
ldapbasedn=dc=example,dc=com
ldapsearchattribute=uid
ldapscope=2
```

Six options, of which only one was written. The scheme, the host, the port, the base and the attribute were all read out of the URL, and the port is 636 because that is the port for LDAP over TLS and the scheme said `ldaps`. This is worth knowing for the same reason the expanded netmask in the first lesson was. What the view shows is what the server understood, not what you typed, so a URL in the file and five options in the view are the same record.

A URL the server cannot make sense of is an error, and the wording of it is a surprise.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 ldap ldapurl="http://d.example.com/dc=example,dc=com"' > pg/pg_hba.conf
```

```console runnable
$ psql -w -tAq -c "select error from pg_hba_file_rules where line_number = 2" | fold -s -w 92
could not parse LDAP URL "http://d.example.com/dc=example,dc=com": Time limit exceeded
```

The complaint about a time limit is the LDAP library's way of saying the URL is not an LDAP URL, and it has nothing to do with any time limit. Error messages from a library are like that. The thing to take from it is that the line did not parse, which the empty rule number says, and not to go looking for a network problem.

Two more options worth seeing, both of which are about encryption and are the subject of the next lesson from the server's own side.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 ldap ldaptls=1 ldapserver="d.example.com" ldapprefix="cn=" ldapsuffix=",dc=lab"' > pg/pg_hba.conf
```

```console runnable
$ psql -w -tAq -c "select unnest(options) from pg_hba_file_rules where line_number = 2"
ldapserver=d.example.com
ldaptls=true
ldapprefix=cn=
ldapsuffix=,dc=lab
ldapscope=2
```

`ldaptls=1` means connect on the ordinary port and then upgrade to TLS, which is the StartTLS operation, and the view reports it as `true` rather than as the one that was written. The other way to get encryption is the `ldaps` scheme, which is TLS from the first byte. They are not the same mechanism and a directory may offer one and not the other. Without either, in simple bind mode, the password the client gave travels from this server to the directory in the clear, and the next section shows exactly what that looks like on the wire.

Finally, the thing readers of the previous lesson will reach for and will not find.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 ldap ldapserver="d.example.com" ldapprefix="cn=" ldapsuffix=",dc=lab" map=m1' > pg/pg_hba.conf
```

```console runnable
$ psql -w -tAq -c "select error from pg_hba_file_rules where line_number = 2" | fold -s -w 92
authentication option "map" is only valid for authentication methods ident, peer, gssapi, 
sspi, cert, and oauth
```

A map does not work on an LDAP record. The six methods listed are the ones whose external name is not already a role name, and LDAP is not among them because LDAP's name translation is the prefix and suffix, or the search attribute and the base. That is the same job that `pg_ident.conf` does for `peer` and `cert`, done in the record instead, and done by the directory's own naming rather than by a file on this machine. So when an LDAP deployment needs the role name to be something other than what the person types, the answer is a search filter, not a map.

## A bind that really happens

Everything so far was the file. None of it proves the method works, and reading an options array is not the same as watching a password leave the machine. So the rest of the LDAP section uses a directory of our own, on the loopback address, on a port nothing else wants.

It is not a real directory server. It is one line of Python that accepts one connection, reads whatever arrives, and sends back the fourteen bytes that mean yes. That is enough, because a simple bind is one request and one response, and the only thing Postgres does with the response is look at the result code in it. What a one line directory buys is the thing a real one would hide, which is the request. We get to read exactly what this server sent.

The record points at it.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 ldap ldapserver="127.0.0.1" ldapport=31389 ldapprefix="cn=" ldapsuffix=",dc=lab"' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.5; echo reloaded
reloaded
```

```console runnable
$ psql -w -c "select type, auth_method, options from pg_hba_file_rules where line_number = 2"
 type | auth_method |                                        options                                        
------+-------------+---------------------------------------------------------------------------------------
 host | ldap        | {ldapserver=127.0.0.1,ldapport=31389,ldapprefix=cn=,"ldapsuffix=,dc=lab",ldapscope=2}
(1 row)
```

The whole record in one row, with the port we chose and the prefix and suffix that will turn the role name into an entry name. Note the quoting in the options array. `ldapsuffix=,dc=lab` is in double quotes there because its value contains a comma, which is the array's own separator, and that is the array type being careful rather than anything to do with LDAP.

Now the directory, and then a connection.

```console runnable
$ python3 -c 'import socket; s=socket.socket(); s.settimeout(25); s.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1); s.bind(("127.0.0.1",31389)); s.listen(1); c,a=s.accept(); d=c.recv(4096); c.sendall(bytes.fromhex("300c02010161070a010004000400")); print(d.hex())' > ldap1.out 2>&1 < /dev/null &
```

```console runnable
$ until ss -ltn 2>/dev/null | grep -q ':31389'; do sleep 0.2; done; echo "the directory is listening on 31389"
the directory is listening on 31389
```

```console runnable
$ PGPASSWORD=labpass psql -w "host=127.0.0.1 user=app connect_timeout=20" -tAq -c "select current_user"
app
```

```console runnable
$ cat ldap1.out
3020020101601b020103040d636e3d6170702c64633d6c616280076c616270617373
```

That is a successful authentication. The role `app` has no password in this cluster and the connection was accepted anyway, because the password went somewhere else and something else said yes. The hex is the request this server sent, and it is worth taking apart one byte at a time, because the shape of it is the whole argument for the next lesson.

```console runnable
$ python3 -c 'import re; b=bytes.fromhex(open("ldap1.out").read().strip()); print(re.sub(rb"[^ -~]", b".", b).decode())'
0 ...`......cn=app,dc=lab..labpass
```

Every byte that is not printable shown as a dot. Two things are legible in it. The first is `cn=app,dc=lab`, which is the entry name built out of the prefix, the role name and the suffix, exactly as the record said. The second is `labpass`, which is the password the client typed, in the clear, in one piece, on the wire. Nothing was hashed and nothing was salted, because a simple bind is defined to send the password and let the directory check it. The directory has to be able to read it; that is how the method works.

So an LDAP record without `ldaptls=1` or the `ldaps` scheme is a record that sends every password it is given, in the clear, to another machine. On a loopback address that is a lab. Between two machines it is the reason the option exists, and the reason a real deployment always sets it.

The server also says what it did, if it was asked to.

```console runnable
$ grep -E 'connection authenticated' pg.log | tail -1 | fold -s -w 92
LOG:  connection authenticated: identity="cn=app,dc=lab" method=ldap 
(/home/learner/lab/ld/pg/pg_hba.conf:2)
```

That is the `log_connections` setting from the first lesson of this module, with the value that writes one line per authenticated connection. The identity is not `app`. It is `cn=app,dc=lab`, the entry the directory accepted, and the method and the record are named beside it. On a cluster using a directory this is the single most useful line in the log, because it is the only place the name the role was given and the name the directory knows appear together.

## The two ways it fails, and how to tell them apart

A directory that says no, in the same number of bytes, with one of them changed.

```console runnable
$ python3 -c 'import socket; s=socket.socket(); s.settimeout(25); s.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1); s.bind(("127.0.0.1",31389)); s.listen(1); c,a=s.accept(); c.recv(4096); c.sendall(bytes.fromhex("300c02010161070a013104000400"))' > ldap2.out 2>&1 < /dev/null &
```

```console runnable
$ until ss -ltn 2>/dev/null | grep -q ':31389'; do sleep 0.2; done; echo "the directory is listening again"
the directory is listening again
```

```console runnable
$ PGPASSWORD=labpass psql -w "host=127.0.0.1 user=app connect_timeout=20" -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*'
FATAL:  LDAP authentication failed for user "app"
```

```console runnable
$ grep 'LDAP login failed' pg.log | tail -1 | fold -s -w 92
LOG:  LDAP login failed for user "cn=app,dc=lab" on server "127.0.0.1": Invalid credentials
```

The client gets one sentence that names the method and the role and nothing else, which is the same shape every failure in this module has had. The log gets the entry name and the server and the reason, and the reason came from the directory rather than from Postgres. `Invalid credentials` is LDAP result code 49, and it means the bind reached a directory which considered it and refused it.

Now the same connection with nothing listening at all, because the one line directory has already exited.

```console runnable
$ PGPASSWORD=labpass psql -w "host=127.0.0.1 user=app connect_timeout=20" -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*'
FATAL:  LDAP authentication failed for user "app"
```

```console runnable
$ grep 'LDAP login failed' pg.log | tail -1 | fold -s -w 92
LOG:  LDAP login failed for user "cn=app,dc=lab" on server "127.0.0.1": Can't contact LDAP 
server
```

The client error is identical. The log line is not. `Can't contact LDAP server` means the bind never happened, and that is a different problem with a different fix: a port, a firewall, a name that does not resolve, a directory that is down. Telling those two apart from the client error is impossible, which is the point. On a cluster authenticating against a directory, the server log is not a nice extra. It is the only place the difference between a typo and an outage is written down.

One more client side failure, for completeness.

```console runnable
$ psql -w "host=127.0.0.1 user=app connect_timeout=20" -tAq -c "select 1" 2>&1 | head -2
psql: error: connection to server at "127.0.0.1", port 5641 failed: fe_sendauth: no password supplied
```

No password was available to send, so the client did not attempt the connection, and the error came from the client library rather than from the server. That is the same `fe_sendauth` error the password methods lesson met, and it means the same thing here: LDAP is a password method as far as the client is concerned, and a client with no password cannot use it.

The last failure of the four is the one that wastes the most time, and the log line is what saves it.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 ldap ldapserver="127.0.0.1" ldapport=31389 ldapprefix="uid=" ldapsuffix=",ou=people,dc=lab"' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.5; echo reloaded
reloaded
```

```console runnable
$ PGPASSWORD=labpass psql -w "host=127.0.0.1 user=app connect_timeout=20" -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*'
FATAL:  LDAP authentication failed for user "app"
```

```console runnable
$ grep 'LDAP login failed' pg.log | tail -1 | fold -s -w 92
LOG:  LDAP login failed for user "uid=app,ou=people,dc=lab" on server "127.0.0.1": Can't 
contact LDAP server
```

The prefix and suffix are wrong for this directory, so the entry name Postgres built is `uid=app,ou=people,dc=lab`, which is not an entry the directory has. The client error is the same single sentence as the other three. The log line prints the whole name that was built, which is what lets you compare it against what the directory actually contains, and comparing those two strings is the fix for most LDAP problems that are not network problems.

That is also the argument for reading the log line before touching the record. All four failures look identical to the client. The log distinguishes a refusal from an unreachable server from a name that does not exist, and the only one of the three that is fixed by editing the prefix is the last.

## The other mode, and the two round trips it takes

The same lab directory can show what search and bind mode does differently, because the difference is visible in the requests. This time the record searches.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 ldap ldapserver="127.0.0.1" ldapport=31389 ldapbasedn="dc=lab" ldapsearchattribute="uid" ldapbinddn="cn=admin,dc=lab" ldapbindpasswd="labpass"' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.5; echo reloaded
reloaded
```

```console runnable
$ python3 -c 'import socket; s=socket.socket(); s.settimeout(25); s.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1); s.bind(("127.0.0.1",31389)); s.listen(1); c,a=s.accept(); d=c.recv(4096); c.sendall(bytes.fromhex("300c02010161070a010004000400")); d2=c.recv(4096); print(d.hex()); print(d2.hex())' > ldap3.out 2>&1 < /dev/null &
```

```console runnable
$ until ss -ltn 2>/dev/null | grep -q ':31389'; do sleep 0.2; done; echo "the directory is listening for the service account"
the directory is listening for the service account
```

```console runnable
$ PGPASSWORD=labpass psql -w "host=127.0.0.1 user=app connect_timeout=20" -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*'
FATAL:  LDAP authentication failed for user "app"
```

The connection failed, and it was always going to, because a one line directory that answers a bind cannot also answer a search. What it did do is capture both requests, and reading them is the whole lesson of this mode.

```console runnable
$ python3 -c 'import re; [print(re.sub(rb"[^ -~]", b".", bytes.fromhex(x)).decode()) for x in open("ldap3.out").read().split()]'
0"...`......cn=admin,dc=lab..labpass
0/...c*..dc=lab...................uid..app0...1.1
```

Two requests where simple bind sent one. The first is a bind as `cn=admin,dc=lab`, the service account from the record, with its password in the clear beside it, which is the second place in this lesson that a password has appeared on the wire and the first one that was not the client's. The second request is the search. `dc=lab` is the base, `uid` is the attribute, `app` is the value being looked for, and the `1.1` at the end is LDAP's way of saying that no attributes need be returned, since the server only wants to know which entry matched.

What would have happened next is a third request, a second bind as whatever entry the search found, carrying the client's password. So this mode is bind, search, bind, against one bind for the other mode. That is the cost of not having to know the names, and on a busy cluster with short lived connections it is a cost worth knowing about, since every connection pays it.

The server says which step failed.

```console runnable
$ grep 'could not search LDAP' pg.log | tail -1 | fold -s -w 92
LOG:  could not search LDAP for filter "(uid=app)" on server "127.0.0.1": Can't contact 
LDAP server
```

The filter it built is in the line, which is the same diagnostic value the entry name had in the other mode. A search that returns no entries and a search that could not run are different failures with different wordings, and the filter in the message is what tells you whether the attribute and the base were right.

## GSSAPI, where the password never exists

`gss` is different from the other three in a way that matters more than any option. There is no password in it. The client holds a Kerberos ticket it got by authenticating to a key distribution centre earlier, probably when the person logged in to their workstation, and the exchange with the server proves possession of that ticket. The server never sees a password, the network never carries one, and there is nothing for this server to forward to anybody.

That makes it the strongest of the four by a distance, and the hardest to set up, because both ends have to be part of a Kerberos realm before anything works at all.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 gss' > pg/pg_hba.conf
```

```console runnable
$ psql -w -tAq -c "select auth_method || ' | ' || coalesce(error, 'no error') from pg_hba_file_rules where line_number = 2"
gss | no error
```

The record parses with no options, which is all the file needs. What the server needs is a key of its own, and that is the setting from the start of the lesson.

```console runnable
$ /bin/ls -l /etc/postgresql-common/krb5.keytab 2>&1 | tail -1
ls: cannot access '/etc/postgresql-common/krb5.keytab': No such file or directory
```

The file is not there, which is the ordinary state of a cluster that nobody has joined to a realm. A keytab is a file holding the server's own long term key, created by a Kerberos administrator for a principal that names this service and this host, and copied here. Without it the server cannot prove to a client that it is the service the client asked for, and the exchange cannot complete.

The client side is missing the other half.

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.5; echo reloaded
reloaded
```

```console runnable
$ psql -w "host=127.0.0.1 user=app connect_timeout=10" -tAq -c "select 1" 2>&1 | fold -s -w 92
psql: error: connection to server at "127.0.0.1", port 5641 failed: GSSAPI continuation 
error: No credentials were supplied, or the credentials were unavailable or inaccessible: 
No Kerberos credentials available (default cache: FILE:/tmp/krb5cc_1000)
```

The client has no ticket, so it could not even start. The error is the GSSAPI library's and it says where it looked, which is a credential cache under the operating system user's own identifier. On a workstation inside a realm that cache is full and nobody thinks about it. Here it is empty, and the connection ends before any password question could have been asked, which is the whole point of the method.

The server records it from its own side.

```console runnable
$ grep -A1 'GSSAPI authentication failed' pg.log | tail -2 | fold -s -w 92
FATAL:  GSSAPI authentication failed for user "app"
DETAIL:  Connection matched file "/home/learner/lab/ld/pg/pg_hba.conf" line 2: "host all 
all 127.0.0.1/32 gss"
```

The method is named and the record is quoted, in the same two line shape every failure in this module has had. There is nothing in there about a keytab, because the client gave up first, and that ordering is worth remembering: a client with no ticket fails the same way against a server with no keytab as against a server that is perfectly configured.

GSSAPI also has a second job, which is encrypting the connection.

```console runnable
$ psql -w "host=127.0.0.1 user=app gssencmode=require connect_timeout=10" -tAq -c "select 1" 2>&1 | head -1
psql: error: GSSAPI encryption required but no credential cache
```

The client asked for GSSAPI encryption and could not supply a credential, so it refused before trying. That parameter is the GSSAPI counterpart of `sslmode` and its default is `prefer`, which is why the earlier attempt fell back to an ordinary unencrypted connection instead of failing here. A cluster using Kerberos usually wants `require`, and the next lesson has the same argument for TLS.

```console runnable
$ psql -w "host=127.0.0.1 user=app gssencmode=nonsense" -tAq -c "select 1" 2>&1 | head -1
psql: error: invalid gssencmode value: "nonsense"
```

An unrecognised value is refused rather than treated as the default, for the same reason the `sslmode` lesson gave. A typo in a security parameter should be an error, because the alternative is a connection weaker than the one that was asked for.

Two options are worth knowing, and one of them is a trap.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 gss include_realm=0 krb_realm=LAB.EXAMPLE map=m1' > pg/pg_hba.conf
```

```console runnable
$ psql -w -tAq -c "select unnest(options) from pg_hba_file_rules where line_number = 2"
krb_realm=LAB.EXAMPLE
map=m1
```

Three options were written and two came back. `krb_realm` restricts the record to principals from one realm and `map` names a user name map, which works here because `gssapi` is on the list of six methods that accept one. `include_realm=0` is absent from the array, and it was not rejected either. The view's options column holds the options that have a string value, and a boolean one that was set is simply not shown, which means the view is not a complete picture of a record. That is a limit worth knowing about this view, and the same is true of `pam_use_hostname` further down this lesson.

The other trap is a borrowed option.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 gss compat_realm=1' > pg/pg_hba.conf
```

```console runnable
$ psql -w -tAq -c "select error from pg_hba_file_rules where line_number = 2" | fold -s -w 92
authentication option "compat_realm" is only valid for authentication methods sspi
```

`compat_realm` belongs to `sspi`, which this build does not have, so the option is valid in the file format and unusable on this server. The error names the method it belongs to rather than saying the option does not exist, which is the same generous wording the `map` error has, and between them those two errors are the fastest way to learn which options belong to which method without leaving the terminal.

## RADIUS, which is one packet each way

RADIUS is older and simpler than the other three. The server sends one UDP packet called an Access-Request, carrying the user name and the password, and the RADIUS server sends back one packet that says accept or reject. There is no connection, no session and no negotiation. The two ends share a secret string, and that secret is what signs the response, so the server can tell that the answer came from the RADIUS server it asked and not from somebody else on the network.

A record needs the server and the secret, and takes two more options.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 radius radiusservers="127.0.0.1" radiussecrets="labsecret" radiusports="31812" radiusidentifiers="switchyard"' > pg/pg_hba.conf
```

```console runnable
$ psql -w -tAq -c "select unnest(options) from pg_hba_file_rules where line_number = 2"
radiusservers=127.0.0.1
radiussecrets=labsecret
radiusidentifiers=switchyard
radiusports=31812
```

Four options, and the order they come back in is not the order they were written, which is worth noticing only so that you do not read anything into it. `radiusservers` and `radiussecrets` are the two that are required. `radiusports` is here because the lab's RADIUS server is on a port of our own; the standard port for RADIUS authentication is 1812, and a record that leaves the option out uses that. `radiusidentifiers` is the name this server calls itself when it asks, and it travels in the request as an attribute, which means a RADIUS server with several clients can tell which of them is asking and apply different policy to each.

Every one of the four is a list, because a cluster can be given more than one RADIUS server to try, and the lists have to line up.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 radius radiusservers="127.0.0.1" radiussecrets="a,b"' > pg/pg_hba.conf
```

```console runnable
$ psql -w -tAq -c "select error from pg_hba_file_rules where line_number = 2" | fold -s -w 92
the number of RADIUS secrets (2) must be 1 or the same as the number of RADIUS servers (1)
```

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 radius radiusservers="10.0.0.1,10.0.0.2" radiussecrets="labsecret"' > pg/pg_hba.conf
```

```console runnable
$ psql -w -tAq -c "select coalesce(error, 'no error') from pg_hba_file_rules where line_number = 2"
no error
```

Two servers and one secret is accepted. Two secrets and one server is not. The rule in the message is the rule for all four lists: either one value, which applies to every server, or exactly as many values as there are servers. Two servers with one secret is the common arrangement, a primary and a standby that share a configuration, and the server tries them in order until one answers.

Now a RADIUS server of our own, which is again one line, and again the interesting part is what it gets to see.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 radius radiusservers="127.0.0.1" radiussecrets="labsecret" radiusports="31812" radiusidentifiers="switchyard"' > pg/pg_hba.conf
```

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.5; echo reloaded
reloaded
```

```console runnable
$ python3 -c 'import socket,hashlib; s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); s.settimeout(25); s.bind(("127.0.0.1",31812)); d,a=s.recvfrom(4096); print("code", d[0], "bytes", len(d)); print("name", d[28:28+d[27]-2].decode()); print("password", bytes(x ^ y for x, y in zip(d[-16:], hashlib.md5(b"labsecret" + d[4:20]).digest())).rstrip(b"\x00").decode()); h=bytes([2,d[1],0,20]); s.sendto(h+hashlib.md5(h+d[4:20]+b"labsecret").digest(),a)' > radius1.out 2>&1 < /dev/null &
```

```console runnable
$ until ss -lun 2>/dev/null | grep -q ':31812'; do sleep 0.2; done; echo "the radius server is listening on 31812"
the radius server is listening on 31812
```

```console runnable
$ PGPASSWORD=labpass psql -w "host=127.0.0.1 user=app connect_timeout=20" -tAq -c "select current_user"
app
```

The role `app` connected, and the thing that decided was a program holding one string. Here is what it received.

```console runnable
$ cat radius1.out
code 1 bytes 61
name app
password labpass
```

Three facts, and the third one is the lesson. The code is 1, which is Access-Request. The whole packet is 61 bytes. The user name is `app`, the role name the client asked for, sent as text.

The password is `labpass`, which this server was able to print because it knows the shared secret. A RADIUS password is not sent in the clear and it is not encrypted either. It is combined with a hash of the shared secret and a random value from the packet's own header, and undoing that is one line of arithmetic for anybody who has the secret. So the obscuring protects the password from somebody watching the network, and not at all from the RADIUS server itself or from anybody who has ever seen the secret. That is why the secret is the whole of RADIUS security, and why a RADIUS secret in a file readable by everybody is a password leak waiting to happen.

The 61 bytes account for themselves exactly. Twenty are the header, with the code, an identifier, the length and a sixteen byte random value. Then four attributes, each a type byte, a length byte and a value: six bytes saying the service type is authenticate only, five bytes carrying the three letter user name, twelve bytes carrying the ten letter identifier this record set, and eighteen bytes carrying the sixteen byte obscured password. Twenty and forty one is sixty one.

The log line names what was authenticated.

```console runnable
$ grep -E 'connection authenticated' pg.log | tail -1 | fold -s -w 92
LOG:  connection authenticated: identity="app" method=radius 
(/home/learner/lab/ld/pg/pg_hba.conf:2)
```

The identity is `app`, the role name itself, where the LDAP line said `cn=app,dc=lab`. RADIUS carries a user name rather than a directory entry name, so there is nothing to translate and nothing to compare. That also means RADIUS has no equivalent of the prefix and suffix, and a record whose role names are not the names the RADIUS server knows has no way to bridge the two.

A reject is the same packet with the code changed.

```console runnable
$ python3 -c 'import socket,hashlib; s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); s.settimeout(25); s.bind(("127.0.0.1",31812)); d,a=s.recvfrom(4096); h=bytes([3,d[1],0,20]); s.sendto(h+hashlib.md5(h+d[4:20]+b"labsecret").digest(),a)' > radius2.out 2>&1 < /dev/null &
```

```console runnable
$ until ss -lun 2>/dev/null | grep -q ':31812'; do sleep 0.2; done; echo "the radius server is listening again"
the radius server is listening again
```

```console runnable
$ PGPASSWORD=labpass psql -w "host=127.0.0.1 user=app connect_timeout=20" -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*'
FATAL:  RADIUS authentication failed for user "app"
```

The single sentence again, with nothing to say which of the possible reasons it was. And now the failure that is worth the rest of this section, which is a RADIUS server that answers with a signature made from a different secret.

```console runnable
$ python3 -c 'import socket,hashlib; s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); s.settimeout(25); s.bind(("127.0.0.1",31812)); d,a=s.recvfrom(4096); h=bytes([2,d[1],0,20]); s.sendto(h+hashlib.md5(h+d[4:20]+b"othersecret").digest(),a)' > radius3.out 2>&1 < /dev/null &
```

```console runnable
$ until ss -lun 2>/dev/null | grep -q ':31812'; do sleep 0.2; done; echo "a server that does not share the secret"
a server that does not share the secret
```

```console runnable
$ T1=$(date +%s)
```

```console runnable
$ PGPASSWORD=labpass psql -w "host=127.0.0.1 user=app connect_timeout=20" -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*'
FATAL:  RADIUS authentication failed for user "app"
```

```console runnable
$ T2=$(date +%s)
```

```console runnable
$ test $(( T2 - T1 )) -ge 3 && echo "the server waited at least three seconds for an answer it would accept"
the server waited at least three seconds for an answer it would accept
```

```console runnable
$ grep 'timeout waiting for RADIUS' pg.log | tail -1
LOG:  timeout waiting for RADIUS response from 127.0.0.1
```

The response arrived, and the server threw it away without looking at it, because a response it cannot verify is a response from somebody it did not ask. Then it waited for the real one, which never came, and gave up after three seconds. So the log line for a wrong shared secret is a timeout, and nothing anywhere says that a packet arrived and was discarded.

Compare that with nothing listening at all.

```console runnable
$ PGPASSWORD=labpass psql -w "host=127.0.0.1 user=app connect_timeout=20" -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*'
FATAL:  RADIUS authentication failed for user "app"
```

```console runnable
$ grep -c 'timeout waiting for RADIUS' pg.log
2
```

The same client error, the same log line, and the count of those lines has gone from one to two. A wrong secret and an unreachable server are indistinguishable from both sides, and both cost three seconds per attempt. That is the thing to carry away from RADIUS. When a RADIUS record times out, the secret is as likely to be the problem as the network, and the only way to tell is to look at the RADIUS server's own log, which is on another machine and belongs to somebody else.

One limit, which the protocol imposes and the server reports rather than silently truncating.

```console runnable
$ P=$(python3 -c 'print("a" * 200)')
```

```console runnable
$ PGPASSWORD=$P psql -w "host=127.0.0.1 user=app connect_timeout=20" -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*'
FATAL:  RADIUS authentication failed for user "app"
```

```console runnable
$ grep 'does not support passwords' pg.log | tail -1 | fold -s -w 92
LOG:  RADIUS authentication does not support passwords longer than 128 characters
```

A hundred and twenty eight characters, which is plenty for a password and not plenty for a token. The reason is that RADIUS obscures a password in sixteen byte blocks and Postgres will chain eight of them and no more. A deployment that wanted to pass something longer than that, a one time code appended to a password for instance, has to keep the total under the limit.

## PAM, which is the operating system's answer

`pam` hands the password to the machine's own authentication stack. PAM is the system that decides what logging in means on a Unix machine, and a PAM service is a file in a directory of them, holding a list of modules to consult in order. The record names the service, and that name is the whole of the configuration.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 pam pamservice=switchyard-lab pam_use_hostname=1' > pg/pg_hba.conf
```

```console runnable
$ psql -w -tAq -c "select auth_method || ' | ' || coalesce(error, 'no error') from pg_hba_file_rules where line_number = 2"
pam | no error
```

```console runnable
$ psql -w -tAq -c "select unnest(options) from pg_hba_file_rules where line_number = 2"
pamservice=switchyard-lab
```

Two options were written and one came back, for the same reason `include_realm` was missing earlier. The record parses, and the service it names does not exist on this machine, which the file format has no way to know and the server does not check until somebody connects.

```console runnable
$ pg_ctl -D pg reload > /dev/null; sleep 0.5; echo reloaded
reloaded
```

```console runnable
$ PGPASSWORD=labpass psql -w "host=127.0.0.1 user=app connect_timeout=10" -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*'
FATAL:  PAM authentication failed for user "app"
```

```console runnable
$ grep -A1 'PAM authentication failed' pg.log | tail -2 | fold -s -w 92
FATAL:  PAM authentication failed for user "app"
DETAIL:  Connection matched file "/home/learner/lab/ld/pg/pg_hba.conf" line 2: "host all 
all 127.0.0.1/32 pam pamservice=switchyard-lab pam_use_hostname=1"
```

The method is named, the record is quoted, and that is all. Nothing in either line says that the service file is missing, and PAM is deliberately quiet about why it refused, which is a security property of PAM rather than an oversight. The diagnosis for a failing PAM record is therefore not in the Postgres log at all. It is in the system log, where the PAM modules write.

There is a second thing about PAM that catches people, and it is not about configuration. The server process has to be able to do whatever the stack asks. The usual Unix stack checks a password against the shadow file, which only root may read, and a Postgres server does not run as root. That is why a PAM record that looks right still fails on a stock machine, and why PAM on a database server is nearly always pointed at something other than local accounts.

## One file, one of each

The four methods side by side, in the order a deployment might actually write them.

```console runnable
$ printf '%s\n' 'local all learner trust' 'host all all 10.0.0.0/8 ldap ldapserver="d.example.com" ldapbasedn="dc=example,dc=com" ldapsearchattribute="uid" ldapbinddn="cn=svc,dc=example,dc=com" ldapbindpasswd="labpass"' 'host all all 10.1.0.0/16 gss krb_realm=LAB.EXAMPLE' 'host all all 10.2.0.0/16 radius radiusservers="10.9.0.1" radiussecrets="labsecret"' 'host all all 10.3.0.0/16 pam pamservice=postgresql' > pg/pg_hba.conf
```

```console runnable
$ psql -w -c "select rule_number, type, auth_method, cardinality(options) as opts from pg_hba_file_rules order by line_number"
 rule_number | type  | auth_method | opts 
-------------+-------+-------------+------
           1 | local | trust       |     
           2 | host  | ldap        |    6
           3 | host  | gss         |    2
           4 | host  | radius      |    2
           5 | host  | pam         |    1
(5 rows)
```

Five records, numbered one to five, with the option counts beside them. The trust record for the socket keeps a way in, which is the habit the previous two lessons argued for and the thing to do before editing a file like this on a server you care about. Then one record per external method, each restricted to the part of the network its service covers.

It is also a fair picture of the cost. Six options for the LDAP record, two for GSSAPI, two for RADIUS, one for PAM, and four services on four other machines that all have to be reachable for those records to work. Against that, the reason a deployment accepts it: nobody's password is in this cluster, a person who leaves is removed in one place, and the password policy is somebody else's job. For a handful of roles that trade is not worth it and `scram-sha-256` is the better answer. For a thousand people who already have an account somewhere else, it is the only answer that scales.

## The same job in MySQL

MySQL has all four of these, and this build has none of them, which is worth seeing rather than being told.

```console runnable
$ /bin/ls /usr/lib/mysql/plugin/ | grep -i -E 'ldap|kerberos|pam|sasl|socket' | sort
auth_socket.so
```

```console runnable
$ mysql -NB -e "select plugin_name from information_schema.plugins where plugin_type = 'AUTHENTICATION' order by plugin_name"
auth_socket
caching_sha2_password
mysql_native_password
sha256_password
```

The only external thing in the plugin directory is the socket plugin, which is the operating system credential method the previous lesson used. The four authentication plugins loaded are the two password plugins, the old one, and that socket plugin, and there is no LDAP, no Kerberos and no PAM among them.

```console runnable
$ mysql -e "create user 'dir'@'localhost' identified with authentication_ldap_simple" 2>&1 | head -1
ERROR 1524 (HY000) at line 1: Plugin 'authentication_ldap_simple' is not loaded
```

The plugin is named in the server's own vocabulary and is not there to load. MySQL's directory methods are plugins of the commercial edition, so on a community server the honest answer is that the external directory is not available at all, and this error is what asking for one looks like.

```console runnable
$ mysql -NB -e "show variables like 'authentication_policy'"
authentication_policy	*,,
```

The authentication policy from the password methods lesson, with the server's default in the first position and nothing in the other two. The shape of the difference is the one this module keeps finding. In MySQL the method lives in the account, so a directory is named per account in a `create user` statement and the policy setting decides what an account gets when nothing is said. In Postgres the method lives in a record that covers a pattern of connections, so one line can hand ten thousand roles to a directory at once, and one line can take them away again.

## And in SQLite

```console runnable
$ sqlite3 /home/learner/lab/ld/s.db "select count(*) from pragma_pragma_list where name like '%ldap%' or name like '%kerb%' or name like '%radius%' or name like '%pam%'"
0
```

```console runnable
$ sqlite3 /home/learner/lab/ld/s.db "select count(*) from pragma_function_list where name like '%ldap%' or name like '%auth%'"
0
```

No pragma and no function with anything to do with any of this, which follows from everything the last four lessons have said about SQLite. There is no connection to authenticate and no account to authenticate it, so there is nothing a directory could be asked about.

That is not a gap to work around. An application built on SQLite that needs to authenticate people against a company directory does exactly what this lesson's Postgres records do, in its own code, before it opens the file. The directory answers to the application, the application decides whether to serve the request, and the file's owner and mode decide whether the application may read the data at all. The division is the same one; only the layer it lives in has moved.

## What to remember

A record says `ldap`, `gss`, `radius` or `pam` when the thing that decides is not in this cluster, and the first question about one of them is whether the service it names is reachable from this machine.

Which of the four exist is a property of the build, and a method this build cannot perform is refused with its own wording rather than ignored.

The options for LDAP, RADIUS and PAM are in the record and nowhere else, since there is no setting whose name begins with any of those three words.

A role authenticated by a directory needs to exist and to have `login`, and needs no password in the cluster at all.

An LDAP record is in simple bind mode if it has a prefix or a suffix, and in search and bind mode if it has a base, and the server refuses a record that has both.

Simple bind is one round trip and needs the directory's names to be predictable. Search and bind is bind, search, bind, and needs a service account whose password sits in `pg_hba.conf` in the clear.

Without `ldaptls=1` or the `ldaps` scheme, a simple bind sends the client's password across the network in one readable piece.

Every LDAP failure gives the client the same sentence, and only the server log says whether the directory refused the bind, could not be reached, or was asked about a name it does not have.

A map cannot be attached to an LDAP record. The prefix, the suffix and the search attribute are what turn a role name into a directory name.

GSSAPI never carries a password. It needs a keytab on the server and a ticket on the client, and a client with no ticket fails before the server's own configuration matters.

A RADIUS password is obscured with the shared secret, not encrypted, so the secret is the whole of the protection and anybody holding it can read every password that passes.

A wrong RADIUS secret and an unreachable RADIUS server produce the same three second timeout and the same log line, because a response that does not verify is discarded in silence.

`log_connections` set to `authentication` writes the identity the external service accepted, which is the only place the directory's name for a role and the cluster's name for it appear together.

MySQL puts the same four methods in the account rather than in a file, and offers them only in its commercial edition. SQLite has nothing to put them in.

```quiz
id: ed-q1
question: An LDAP record has ldapprefix and ldapbasedn. What does the server do with it?
options:
  - text: It refuses the line, because those options belong to different modes
    correct: true
  - text: It uses the prefix, since a prefix is more specific than a base
    why: Neither option wins. The server will not guess which mode you meant.
  - text: It searches first and falls back to a simple bind
    why: There is no fallback between the modes. A record is in one of them.
  - text: It accepts the line and ignores the base
    why: An ignored option would be a silent misconfiguration, which is exactly what the error prevents.
explain: Mixing the two sets gives the message about simple bind and search+bind modes, and the line has no rule number, so the record is not there at all.
```
```quiz
id: ed-q2
question: In simple bind mode with no TLS option, what does the password look like on the wire between the server and the directory?
options:
  - text: It is the password itself, readable in the request
    correct: true
  - text: It is a SCRAM style challenge and response
    why: That is the Postgres password exchange. A simple bind is defined to carry the password.
  - text: It is hashed with the role name
    why: Nothing hashes it. The directory has to check it, and a simple bind hands it over.
  - text: It is obscured with a shared secret
    why: That is RADIUS. LDAP has no shared secret between the two ends.
explain: The captured request holds cn=app,dc=lab and labpass side by side, which is why ldaptls or the ldaps scheme is not optional between two machines.
```
```quiz
id: ed-q3
question: Two LDAP failures give the client the same sentence. One log line says Invalid credentials and the other says Can't contact LDAP server. Which one means the bind was considered and refused?
options:
  - text: Invalid credentials, which is the directory's own answer
    correct: true
  - text: Can't contact LDAP server, since contacting it is what a bind is
    why: That wording means the connection never happened, so nothing was considered.
  - text: Both, since a refusal and an outage are the same event
    why: They have different fixes. One is a password or a name, the other is a port or a route.
  - text: Neither, because the client error is the only reliable line
    why: The client error is identical in both cases and says nothing about either.
explain: Invalid credentials is LDAP result code 49 and came from the directory. Can't contact means Postgres never reached it, and no client error distinguishes the two.
```
```quiz
id: ed-q4
question: Why can a user name map not be attached to an ldap record?
options:
  - text: LDAP already translates the name, with the prefix and suffix or with the search
    correct: true
  - text: Because pg_ident.conf cannot hold a directory entry name
    why: It holds any external name. The restriction is about which methods accept the option.
  - text: Because the map option only works on local records
    why: It works on host records too, for cert and for gssapi among others.
  - text: Because a map needs a regular expression and LDAP names are not matched that way
    why: A map entry need not use a regular expression at all.
explain: The error lists the six methods that take a map, and all six are ones where the name the client proves is not already a role name. LDAP builds the directory name itself.
```
```quiz
id: ed-q5
question: How many LDAP operations does a search and bind record perform for one connection?
options:
  - text: Three, being a bind as the service account, a search, and a bind as the entry found
    correct: true
  - text: One, the same as simple bind mode
    why: One bind cannot find an entry whose name the record does not know.
  - text: Two, a search and then a bind
    why: The search itself needs credentials, which is what the first bind supplies.
  - text: Four, because the service account binds again after the search
    why: The service account binds once. The third operation is a bind as the entry.
explain: Both captured requests are visible in the lesson, a bind as cn=admin,dc=lab and a search for uid=app, and the third operation would carry the client's password.
```
```quiz
id: ed-q6
question: A RADIUS record points at a server whose shared secret does not match. What does the connection do?
options:
  - text: It waits about three seconds and then fails, with a timeout in the log
    correct: true
  - text: It fails immediately with a message about the secret
    why: Nothing anywhere says a secret was wrong. The response is discarded in silence.
  - text: It succeeds, because the RADIUS server accepted the password
    why: The answer is thrown away unverified, so what the RADIUS server decided never reaches the cluster.
  - text: It retries against the next server in the list
    why: There is no next server in a one server record, and a discarded response is not treated as a refusal.
explain: A response whose signature does not verify is ignored, so a wrong secret looks exactly like a server that never answered, and both cost three seconds.
```
```quiz
id: ed-q7
question: Who can read the password inside a RADIUS Access-Request?
options:
  - text: Anybody holding the shared secret
    correct: true
  - text: Nobody, since it is encrypted with a key only the two ends have
    why: There is no key exchange. The obscuring is a hash of the secret combined with the password.
  - text: Anybody watching the network
    why: Somebody watching without the secret sees sixteen bytes they cannot undo.
  - text: Only the RADIUS server, because the request is addressed to it
    why: Addressing has nothing to do with it. The secret is the whole of the protection.
explain: The lesson's RADIUS server prints labpass because it knows the secret, which is one line of arithmetic over the sixteen obscured bytes and the random value in the header.
```
```quiz
id: ed-q8
question: A client with no Kerberos ticket connects to a server whose record says gss, with gssencmode left at its default. What happens?
options:
  - text: The connection is attempted unencrypted and then fails on authentication
    correct: true
  - text: The connection is refused before it is attempted
    why: That is what require does. The default prefers GSSAPI encryption and falls back without it.
  - text: The server asks for a password instead
    why: A gss record has no password step to fall back to.
  - text: The client gets a ticket from the key distribution centre automatically
    why: Getting a ticket is a separate act, and the error names the empty credential cache it looked in.
explain: The default is prefer, so the connection proceeds without GSSAPI encryption and the authentication exchange then fails with the continuation error about missing credentials.
```
```quiz
id: ed-q9
question: Which setting makes the server write the name the external service accepted?
options:
  - text: log_connections with the value authentication
    correct: true
  - text: log_statement set to all
    why: That logs statements, and authentication happens before any statement exists.
  - text: log_min_messages set to debug1
    why: The line is a LOG and needs no lowering of the level, only the connection logging.
  - text: krb_caseins_users
    why: That decides whether a Kerberos principal comparison ignores case, and writes nothing.
explain: The line names the identity, the method and the record, and for LDAP the identity is the directory entry name rather than the role name, which no other line in the log shows.
```

```task
id: ed-file
title: "What the file will and will not take"
goal: |
  Build a cluster of your own on port 5642 and use `pg_hba_file_rules` to read four records in turn, writing four files. Each record goes on the second line of the file, with `local all learner trust` on the first so that you keep a way in.

  1. `opts.txt` -- the options the view reports, one per line, for a simple bind record naming the server d.example.com with the prefix cn= and the suffix ,dc=lab.
  2. `mix.txt` -- the error for a record that has both a prefix and a base.
  3. `need.txt` -- the error for a radius record with no options at all.
  4. `map.txt` -- the part of the map option error from the words only valid onwards, for a record that attaches a map to an LDAP method.
folder: /home/learner/lab/ld-lab/file
setup: |
  mkdir -p /home/learner/lab/ld-lab/file
  rm -f /home/learner/lab/ld-lab/file/opts.txt /home/learner/lab/ld-lab/file/mix.txt /home/learner/lab/ld-lab/file/need.txt /home/learner/lab/ld-lab/file/map.txt
hints:
  - 'The view parses the file at the moment it is queried, so no reload is needed to read any of these four.'
  - 'Write the records with printf and a %s format so nothing in a line is treated as an escape.'
  - 'unnest on the options array gives one option per line.'
  - 'Use grep -o to take the tail of the map error rather than folding the whole sentence.'
checks:
  - name: the options of a simple bind record
    run: cd /home/learner/lab/ld-lab/file && test -s opts.txt && cat opts.txt
    expect: |
      ldapserver=d.example.com
      ldapprefix=cn=
      ldapsuffix=,dc=lab
      ldapscope=2
  - name: a record in both modes at once
    run: cd /home/learner/lab/ld-lab/file && test -s mix.txt && cat mix.txt
    expect: |
      cannot mix options for simple bind and search+bind modes
  - name: what radius cannot do without
    run: cd /home/learner/lab/ld-lab/file && test -s need.txt && cat need.txt
    expect: |
      authentication method "radius" requires argument "radiusservers" to be set
  - name: the six methods that take a map
    run: cd /home/learner/lab/ld-lab/file && test -s map.txt && cat map.txt
    expect: |
      only valid for authentication methods ident, peer, gssapi, sspi, cert, and oauth
timeout: 300
solution: |
  cd /home/learner/lab/ld-lab/file
  rm -f opts.txt mix.txt need.txt map.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/ld-lab/file
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\n" >> pg/postgresql.conf
  printf '%s\n' 'local all learner trust' > pg/pg_hba.conf
  pg_ctl -D pg -l pg.log -o "-p 5642 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5642 PGDATABASE=postgres
  printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 ldap ldapserver="d.example.com" ldapprefix="cn=" ldapsuffix=",dc=lab"' > pg/pg_hba.conf
  psql -w -tAq -c "select unnest(options) from pg_hba_file_rules where line_number = 2" > opts.txt
  printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 ldap ldapserver="d.example.com" ldapprefix="cn=" ldapbasedn="dc=lab"' > pg/pg_hba.conf
  psql -w -tAq -c "select error from pg_hba_file_rules where line_number = 2" > mix.txt
  printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 radius' > pg/pg_hba.conf
  psql -w -tAq -c "select error from pg_hba_file_rules where line_number = 2" > need.txt
  printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 ldap ldapserver="d.example.com" ldapprefix="cn=" ldapsuffix=",dc=lab" map=m1' > pg/pg_hba.conf
  psql -w -tAq -c "select error from pg_hba_file_rules where line_number = 2" | grep -o 'only valid.*' > map.txt
  pg_ctl -D pg -m immediate stop > /dev/null
```
```task
id: ed-bind
title: "A directory that says yes, and one that says no"
goal: |
  Build a cluster of your own on port 5643 whose only TCP record uses `ldap` in simple bind mode against 127.0.0.1 on port 31390, with the prefix cn= and the suffix ,dc=lab, and a role named app with no password. Stand a one line directory of your own on that port, let it answer one bind, and write four files.

  1. `who.txt` -- what app reports as the current user once the directory has accepted the bind.
  2. `wire.txt` -- the entry name and the password as they appear in the request the server sent, taken from the printable rendering of it from the letters cn onwards.
  3. `log.txt` -- the log line for a bind the directory refused, naming the entry and the server and the reason.
  4. `auth.txt` -- the part of the successful connection line from the words connection authenticated up to and including the method.
folder: /home/learner/lab/ld-lab/bind
setup: |
  mkdir -p /home/learner/lab/ld-lab/bind
  rm -f /home/learner/lab/ld-lab/bind/who.txt /home/learner/lab/ld-lab/bind/wire.txt /home/learner/lab/ld-lab/bind/log.txt /home/learner/lab/ld-lab/bind/auth.txt
hints:
  - 'A bind response that means yes is the fourteen bytes 300c02010161070a010004000400, and one that means invalid credentials has 31 in place of the first 00.'
  - 'Set log_connections to authentication so the successful connection writes a line of its own.'
  - 'Wait for the listener with a loop on ss rather than a sleep, since a sleep is a bet on how fast the machine is.'
  - 'Render the request with a regular expression that replaces every byte outside the printable range with a dot.'
checks:
  - name: the role the directory let in
    run: cd /home/learner/lab/ld-lab/bind && test -s who.txt && cat who.txt
    expect: |
      app
  - name: the name and the password on the wire
    run: cd /home/learner/lab/ld-lab/bind && test -s wire.txt && cat wire.txt
    expect: |
      cn=app,dc=lab..labpass
  - name: the directory's own refusal
    run: cd /home/learner/lab/ld-lab/bind && test -s log.txt && cat log.txt
    expect: |
      LOG:  LDAP login failed for user "cn=app,dc=lab" on server "127.0.0.1": Invalid credentials
  - name: the identity that was accepted
    run: cd /home/learner/lab/ld-lab/bind && test -s auth.txt && cat auth.txt
    expect: |
      connection authenticated: identity="cn=app,dc=lab" method=ldap
timeout: 300
solution: |
  cd /home/learner/lab/ld-lab/bind
  rm -f who.txt wire.txt log.txt auth.txt ldap1.out
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/ld-lab/bind
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\nlog_connections = 'authentication'\n" >> pg/postgresql.conf
  printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 ldap ldapserver="127.0.0.1" ldapport=31390 ldapprefix="cn=" ldapsuffix=",dc=lab"' > pg/pg_hba.conf
  pg_ctl -D pg -l pg.log -o "-p 5643 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5643 PGDATABASE=postgres
  psql -w -q -c "create role app login"
  python3 -c 'import socket; s=socket.socket(); s.settimeout(25); s.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1); s.bind(("127.0.0.1",31390)); s.listen(1); c,a=s.accept(); d=c.recv(4096); c.sendall(bytes.fromhex("300c02010161070a010004000400")); print(d.hex())' > ldap1.out 2>&1 < /dev/null &
  until ss -ltn 2>/dev/null | grep -q ':31390'; do sleep 0.2; done
  PGPASSWORD=labpass psql -w "host=127.0.0.1 port=5643 user=app connect_timeout=20" -tAq -c "select current_user" > who.txt
  python3 -c 'import re; b=bytes.fromhex(open("ldap1.out").read().strip()); print(re.sub(rb"[^ -~]", b".", b).decode())' | grep -o 'cn=app.*' > wire.txt
  grep -o 'connection authenticated.*method=ldap' pg.log | tail -1 > auth.txt
  python3 -c 'import socket; s=socket.socket(); s.settimeout(25); s.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1); s.bind(("127.0.0.1",31390)); s.listen(1); c,a=s.accept(); c.recv(4096); c.sendall(bytes.fromhex("300c02010161070a013104000400"))' > /dev/null 2>&1 < /dev/null &
  until ss -ltn 2>/dev/null | grep -q ':31390'; do sleep 0.2; done
  PGPASSWORD=labpass psql -w "host=127.0.0.1 port=5643 user=app connect_timeout=20" -tAq -c "select 1" > /dev/null 2>&1
  grep 'LDAP login failed' pg.log | tail -1 > log.txt
  pg_ctl -D pg -m immediate stop > /dev/null
```
```task
id: ed-radius
title: "One packet each way, and the secret that reads it"
goal: |
  Build a cluster of your own on port 5644 whose only TCP record uses `radius` against 127.0.0.1 on port 31813 with the secret labsecret, and a role named app. Stand a RADIUS server of your own on that port three times, once to accept, once to reject, and once answering with a signature made from a different secret, and write four files.

  1. `who.txt` -- what app reports as the current user once the RADIUS server has accepted.
  2. `seen.txt` -- two lines, being the user name and the password the RADIUS server read out of the request, each labelled with a single space between the label and the value.
  3. `fail.txt` -- the FATAL line the client gets when the RADIUS server rejects.
  4. `slow.txt` -- the log line left behind when the answer was signed with the wrong secret.
folder: /home/learner/lab/ld-lab/radius
setup: |
  mkdir -p /home/learner/lab/ld-lab/radius
  rm -f /home/learner/lab/ld-lab/radius/who.txt /home/learner/lab/ld-lab/radius/seen.txt /home/learner/lab/ld-lab/radius/fail.txt /home/learner/lab/ld-lab/radius/slow.txt
hints:
  - 'An Access-Accept is code 2 and an Access-Reject is code 3, and the response authenticator is an MD5 digest of the four byte header, the request authenticator and the secret.'
  - 'The password is the last sixteen bytes of the request, combined by exclusive or with an MD5 digest of the secret and the request authenticator.'
  - 'The user name attribute begins at offset 28, because the attribute before it is six bytes long and the header is twenty.'
  - 'Wait for the UDP socket with a loop on ss and the listening flag, since a UDP socket has no connection to wait for.'
checks:
  - name: the role the radius server let in
    run: cd /home/learner/lab/ld-lab/radius && test -s who.txt && cat who.txt
    expect: |
      app
  - name: what the holder of the secret can read
    run: cd /home/learner/lab/ld-lab/radius && test -s seen.txt && cat seen.txt
    expect: |
      name app
      password labpass
  - name: a rejection from somewhere else
    run: cd /home/learner/lab/ld-lab/radius && test -s fail.txt && cat fail.txt
    expect: |
      FATAL:  RADIUS authentication failed for user "app"
  - name: an answer the server would not believe
    run: cd /home/learner/lab/ld-lab/radius && test -s slow.txt && cat slow.txt
    expect: |
      LOG:  timeout waiting for RADIUS response from 127.0.0.1
timeout: 300
solution: |
  cd /home/learner/lab/ld-lab/radius
  rm -f who.txt seen.txt fail.txt slow.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/ld-lab/radius
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\n" >> pg/postgresql.conf
  printf '%s\n' 'local all learner trust' 'host all all 127.0.0.1/32 radius radiusservers="127.0.0.1" radiussecrets="labsecret" radiusports="31813"' > pg/pg_hba.conf
  pg_ctl -D pg -l pg.log -o "-p 5644 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5644 PGDATABASE=postgres
  psql -w -q -c "create role app login"
  python3 -c 'import socket,hashlib; s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); s.settimeout(25); s.bind(("127.0.0.1",31813)); d,a=s.recvfrom(4096); print("name", d[28:28+d[27]-2].decode()); print("password", bytes(x ^ y for x, y in zip(d[-16:], hashlib.md5(b"labsecret" + d[4:20]).digest())).rstrip(b"\x00").decode()); h=bytes([2,d[1],0,20]); s.sendto(h+hashlib.md5(h+d[4:20]+b"labsecret").digest(),a)' > seen.txt 2>&1 < /dev/null &
  until ss -lun 2>/dev/null | grep -q ':31813'; do sleep 0.2; done
  PGPASSWORD=labpass psql -w "host=127.0.0.1 port=5644 user=app connect_timeout=20" -tAq -c "select current_user" > who.txt
  python3 -c 'import socket,hashlib; s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); s.settimeout(25); s.bind(("127.0.0.1",31813)); d,a=s.recvfrom(4096); h=bytes([3,d[1],0,20]); s.sendto(h+hashlib.md5(h+d[4:20]+b"labsecret").digest(),a)' > /dev/null 2>&1 < /dev/null &
  until ss -lun 2>/dev/null | grep -q ':31813'; do sleep 0.2; done
  PGPASSWORD=labpass psql -w "host=127.0.0.1 port=5644 user=app connect_timeout=20" -tAq -c "select 1" 2>&1 | grep -o 'FATAL.*' > fail.txt
  python3 -c 'import socket,hashlib; s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); s.settimeout(25); s.bind(("127.0.0.1",31813)); d,a=s.recvfrom(4096); h=bytes([2,d[1],0,20]); s.sendto(h+hashlib.md5(h+d[4:20]+b"othersecret").digest(),a)' > /dev/null 2>&1 < /dev/null &
  until ss -lun 2>/dev/null | grep -q ':31813'; do sleep 0.2; done
  PGPASSWORD=labpass psql -w "host=127.0.0.1 port=5644 user=app connect_timeout=20" -tAq -c "select 1" > /dev/null 2>&1
  grep 'timeout waiting for RADIUS' pg.log | tail -1 > slow.txt
  pg_ctl -D pg -m immediate stop > /dev/null
```
