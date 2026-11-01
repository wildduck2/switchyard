---
id: ldap-clients
title: "LDAP clients"
summary: "OpenLDAP's clients against a server on another machine: `ldapsearch` from `lab2` with its defaults in `/etc/ldap/ldap.conf`, size limits, `1.1` and `ldapcompare`, StartTLS with `-Z` and `-ZZ` and the certificate checks that go with it, every change `ldapmodify` makes with `changetype` `modify`, `add`, `modrdn`, `moddn` and `delete`, subtrees removed with `ldapdelete -r`, and passwords set with `ldappasswd`, by their owner and by the admin."
minutes: 55
objectives:
  - Give the clients a default server and base in `/etc/ldap/ldap.conf`, or in the environment
  - Search with a size limit, ask for no attributes with `1.1`, and test a value with `ldapcompare`
  - Use StartTLS with `-ZZ`, and say when `-Z` carries on in clear and why a certificate must name the host
  - Change entries with `ldapmodify`, adding, replacing and deleting values, adding entries, and renaming and moving them with `modrdn` and `newsuperior`
  - Delete an entry, and a subtree with `ldapdelete -r`
  - Set a password with `ldappasswd`, as its owner and as the admin, and read the hash it leaves
sources:
  - title: "LPI 210.3: LDAP client usage"
    url: https://wiki.lpi.org/wiki/LPIC-2_Objectives_V4.5#210.3_LDAP_client_usage_.28weight:_2.29
  - title: "ldapsearch(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/ldapsearch.1.html
  - title: "ldapmodify(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/ldapmodify.1.html
  - title: "ldapdelete(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/ldapdelete.1.html
  - title: "ldappasswd(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/ldappasswd.1.html
  - title: "ldap.conf(5)"
    url: https://manpages.ubuntu.com/manpages/resolute/man5/ldap.conf.5.html
  - title: "RFC 2849: The LDAP Data Interchange Format (LDIF)"
    url: https://www.rfc-editor.org/rfc/rfc2849
  - title: "RFC 3062: LDAP Password Modify Extended Operation"
    url: https://www.rfc-editor.org/rfc/rfc3062
  - title: "RFC 4513: LDAP: Authentication Methods and Security Mechanisms"
    url: https://www.rfc-editor.org/rfc/rfc4513
resources:
  - title: "ldapcompare(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/ldapcompare.1.html
    kind: reference
    note: "`attr:value` to compare, and its exit codes: 6 for true, 5 for false."
  - title: "ldapmodrdn(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/ldapmodrdn.1.html
    kind: reference
    note: "Renaming and moving an entry from the command line, with `-r` to drop the old RDN value and `-s` for a new parent."
  - title: "ldapwhoami(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/ldapwhoami.1.html
    kind: reference
    note: "The quickest test that a DN and password bind, over TLS or not."
  - title: "OpenLDAP Administrator's Guide: Using TLS"
    url: https://www.openldap.org/doc/admin26/tls.html
    kind: docs
    note: "The server's and the clients' TLS settings, `TLS_CACERT` and `TLS_REQCERT` among them."
---

## Clients on another machine

*An LDAP server* ran its clients on the server's own machine. A directory is read from other machines: here `lab2`, on node 2, reads `lab1`'s. On `lab1`, `ldap-lab tls` makes the directory and gives `slapd` a certificate for `ldap.lab.test`, issued by the lab's CA, so that clients can start TLS:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/ldap-lab tls
```

On `lab2`, `ldap-lab` only gives the machine the name `ldap.lab.test`, for `lab1`. Search across the network:

```console runnable node=2
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/ldap-lab

$ grep ldap.lab.test /etc/hosts
10.200.1.2 ldap.lab.test ldap

$ ldapsearch -x -LLL -H ldap://ldap.lab.test -b dc=lab,dc=test '(uid=kim)' cn uidNumber
dn: uid=kim,ou=people,dc=lab,dc=test
cn: Kim Lee
uidNumber: 10001
```

Typing `-H` and `-b` every time is what **`/etc/ldap/ldap.conf`** saves: every OpenLDAP client, and every program built on its library, reads it for defaults. Ubuntu's sets nothing:

```console runnable node=2
$ grep -v '^#' /etc/ldap/ldap.conf | grep .

$ sudo tee -a /etc/ldap/ldap.conf >/dev/null <<'EOF'
> BASE dc=lab,dc=test
> URI ldap://ldap.lab.test
> EOF

$ ldapsearch -x -LLL '(uid=alex)' cn
dn: uid=alex,ou=people,dc=lab,dc=test
cn: Alex Moss

$ LDAPBASE=ou=groups,dc=lab,dc=test ldapsearch -x -LLL '(cn=*)' cn
dn: cn=ops,ou=groups,dc=lab,dc=test
cn: ops

dn: cn=team,ou=groups,dc=lab,dc=test
cn: team

dn: cn=helpdesk,ou=groups,dc=lab,dc=test
cn: helpdesk
```

- **`BASE`** is the search base, and **`URI`** the server, with several URIs tried in turn; the lines take the same values as `-b` and `-H`, which win over them.
- A user's own **`~/.ldaprc`**, or `ldaprc` in the current directory, is read after the file, with the same lines, and **`LDAP`** in front of an option's name sets it in the environment: **`LDAPBASE`** here, which wins over both files.
- `TLS_CACERT`, below, is set the same ways.

## Searches with limits

A search can ask for at most so many entries with **`-z`**, and the server has a limit of its own, `olcSizeLimit`, 500 unless it is set, for clients that are not the admin. **`1.1`** as the only attribute asks for none, the cheapest search for names:

```console runnable node=2
$ ldapsearch -x -LLL -z 2 '(objectClass=posixAccount)' 1.1
dn: uid=kim,ou=people,dc=lab,dc=test

dn: uid=alex,ou=people,dc=lab,dc=test

Size limit exceeded (4)
```

- **`Size limit exceeded (4)`** comes after the two entries: the result says the server stopped, and the client has only some of the entries. A program that reads every account must page through, with `-E pr=100`, or ask the admin for a higher limit.
- `-l` sets a time limit in seconds the same way.

**`ldapcompare`** asks the server whether an entry has a value, and answers `TRUE` or `FALSE`; a client that may compare but not read an attribute can still check it:

```console runnable node=2
$ ldapcompare -x uid=sam,ou=people,dc=lab,dc=test gidNumber:10000; echo "exit $?"
TRUE
exit 6

$ ldapcompare -x uid=sam,ou=people,dc=lab,dc=test uidNumber:10001; echo "exit $?"
FALSE
exit 5
```

The exit codes are LDAP's result codes `compareTrue`, 6, and `compareFalse`, 5, which a script tests.

## StartTLS

Everything so far crossed the network in clear, and so does a password sent with `-w` to `ldap://`. **StartTLS** turns the connection on port 389 into TLS before the bind: **`-Z`** asks for it, and **`-ZZ`** requires it. A client checks the server's certificate against the CAs it trusts, and the name in it against the host it connected to. `ldap-lab tls` put the lab's root CA in `lab1`'s `ldap.conf`:

```console runnable node=1
$ grep -v '^#' /etc/ldap/ldap.conf | grep .
TLS_CACERT /srv/ca/root/ca.crt

$ ldapwhoami -x -ZZ -H ldap://ldap.lab.test -D uid=kim,ou=people,dc=lab,dc=test -w Kim-dir-26
dn:uid=kim,ou=people,dc=lab,dc=test

$ ldapwhoami -x -ZZ -H ldap://localhost -D uid=kim,ou=people,dc=lab,dc=test -w Kim-dir-26
ldap_start_tls: Connect error (-11)
	additional info: TLS: hostname does not match name in peer certificate

$ openssl s_client -starttls ldap -connect ldap.lab.test:389 -CAfile /srv/ca/root/ca.crt -brief </dev/null
Connecting to 10.200.1.2
CONNECTION ESTABLISHED
Protocol version: TLSv1.3
Ciphersuite: TLS_AES_256_GCM_SHA384
Peer certificate: CN=ldap.lab.test
Hash used: SHA256
Signature type: ecdsa_secp256r1_sha256
Verification: OK
Negotiated TLS1.3 group: X25519MLKEM768
DONE
```

- **`TLS_CACERT`** is the file of CA certificates the clients trust, here the lab's root CA alone.
- To `ldap.lab.test`, the bind works over TLS. To `localhost`, the certificate is fine, and the name in it is not the one connected to: **`hostname does not match name in peer certificate`**, and nothing is sent. Clients name the server as its certificate does.
- `openssl s_client -starttls ldap` sends LDAP's StartTLS request itself, then shows the handshake as *TLS and certificates* in [[tls-and-certificates]] read it: TLS 1.3, the certificate for `CN=ldap.lab.test`, **`Verification: OK`**, and the key exchange `X25519MLKEM768`, X25519 with the post-quantum ML-KEM beside it.

`lab2` does not have the lab's CA. Require TLS, and then only ask for it:

```console runnable node=2
$ ldapwhoami -x -ZZ -D uid=kim,ou=people,dc=lab,dc=test -w Kim-dir-26
ldap_start_tls: Connect error (-11)
	additional info: error:0A000086:SSL routines::certificate verify failed (unable to get local issuer certificate)

$ ldapwhoami -x -Z -D uid=kim,ou=people,dc=lab,dc=test -w Kim-dir-26
ldap_start_tls: Connect error (-11)
	additional info: error:0A000086:SSL routines::certificate verify failed (unable to get local issuer certificate)
```

- The client cannot verify the certificate, **`certificate verify failed (unable to get local issuer certificate)`**: no CA it trusts signed it. The message is OpenSSL's, which Ubuntu's OpenLDAP library uses for TLS.
- **`Connect error (-11)`** is an error on the client's side, and those are negative numbers. With `-Z` as with `-ZZ`, it ends the command before the bind: the password is never sent.

`-Z` and `-ZZ` differ when the server itself answers that it has no StartTLS, as a `slapd` without a certificate does. `lab2` has `slapd` too, as the package sets it up, with no certificate. Start it, and compare what the two servers offer:

```console runnable node=2
$ sudo systemctl start slapd

$ ldapsearch -x -LLL -H ldap://ldap.lab.test -s base -b '' supportedExtension
dn:
supportedExtension: 1.3.6.1.4.1.1466.20037
supportedExtension: 1.3.6.1.4.1.4203.1.11.1
supportedExtension: 1.3.6.1.4.1.4203.1.11.3
supportedExtension: 1.3.6.1.1.8
supportedExtension: 1.3.6.1.1.21.3
supportedExtension: 1.3.6.1.1.21.1

$ ldapsearch -x -LLL -H ldap://localhost -s base -b '' supportedExtension
dn:
supportedExtension: 1.3.6.1.4.1.4203.1.11.1
supportedExtension: 1.3.6.1.4.1.4203.1.11.3
supportedExtension: 1.3.6.1.1.8
supportedExtension: 1.3.6.1.1.21.3
supportedExtension: 1.3.6.1.1.21.1

$ ldapwhoami -x -ZZ -H ldap://localhost
ldap_start_tls: Protocol error (2)
	additional info: unsupported extended operation

$ ldapwhoami -x -Z -H ldap://localhost
ldap_start_tls: Protocol error (2)
	additional info: unsupported extended operation
anonymous

$ sudo systemctl stop slapd
```

- A server lists the extended operations it supports in its root DSE, by OID. **`1.3.6.1.4.1.1466.20037`** is StartTLS, which `lab1`'s offers and `lab2`'s does not. The others are Password Modify, `1.3.6.1.4.1.4203.1.11.1`, below; Who am I, `1.3.6.1.4.1.4203.1.11.3`; Cancel, `1.3.6.1.1.8`; and the start and end of a transaction, `1.3.6.1.1.21.1` and `1.3.6.1.1.21.3`.
- **`Protocol error (2)`**, `unsupported extended operation`, is the server's answer, a positive result code. To it, `-ZZ` stops, and **`-Z` carries on in clear**: here anonymously, and with `-D` and `-w`, with the password in clear text on the network. `-Z` is for servers that may lack TLS; with a password, use `-ZZ`.
- `ldaps://`, port 636, is TLS from the first byte, if the server listens there; `SLAPD_SERVICES` would add it. *Logging in with LDAP* gives `lab2` the CA.

## Changing entries

**`ldapmodify`** reads LDIF in which every entry has a **`changetype`**: `add`, `modify`, `delete`, `modrdn` or `moddn`. `ldapadd` is `ldapmodify -a`, for which a plain entry means `add`. On `lab1`, give the clients the server's name, and write three changes into one file:

```console runnable node=1
$ echo 'URI ldap://ldap.lab.test' | sudo tee -a /etc/ldap/ldap.conf
URI ldap://ldap.lab.test

$ cat > /tmp/changes.ldif <<'EOF'
> dn: uid=kim,ou=people,dc=lab,dc=test
> changetype: modify
> add: telephoneNumber
> telephoneNumber: +1 555 0101
> -
> replace: loginShell
> loginShell: /bin/sh
> -
> delete: givenName
>
> dn: uid=jo,ou=people,dc=lab,dc=test
> changetype: add
> objectClass: inetOrgPerson
> uid: jo
> cn: Jo Park
> sn: Park
>
> dn: cn=ops,ou=groups,dc=lab,dc=test
> changetype: modify
> add: memberUid
> memberUid: kim
> EOF

$ ldapmodify -x -ZZ -D cn=admin,dc=lab,dc=test -w secret -f /tmp/changes.ldif
modifying entry "uid=kim,ou=people,dc=lab,dc=test"

adding new entry "uid=jo,ou=people,dc=lab,dc=test"

modifying entry "cn=ops,ou=groups,dc=lab,dc=test"
```

- A **`modify`** lists operations, each ended by a line of **`-`**: **`add:`** adds the values after it, **`replace:`** makes them the attribute's only values, and **`delete:`** removes the values after it, or with none, the whole attribute. The operations on one entry happen together, or not at all.
- An **`add`** is an entry, as `ldapadd` takes it.
- `ldapmodify` takes no base: the DNs are in the file, and `-f` names it, where without it the changes come from standard input.

```console runnable node=1
$ ldapsearch -x -ZZ -LLL -b dc=lab,dc=test '(|(uid=kim)(cn=ops))' telephoneNumber loginShell givenName memberUid
dn: uid=kim,ou=people,dc=lab,dc=test
telephoneNumber: +1 555 0101
loginShell: /bin/sh

dn: cn=ops,ou=groups,dc=lab,dc=test
memberUid: sam
memberUid: kim
```

The same file again fails at its first change, which would add a value that is there; `-c` would carry on:

```console runnable node=1
$ ldapmodify -x -ZZ -D cn=admin,dc=lab,dc=test -w secret -f /tmp/changes.ldif
modifying entry "uid=kim,ou=people,dc=lab,dc=test"
ldap_modify: Type or value exists (20)
	additional info: modify/add: telephoneNumber: value #0 already exists
```

**Renaming** an entry changes its RDN with **`modrdn`**: **`newrdn`** is the new one, and **`deleteoldrdn: 1`** removes the old RDN's value from the entry, where `0` would keep it as a second value. **`changetype: moddn`** is the same operation under another name, and with **`newsuperior`** it also moves the entry under another parent:

```console runnable node=1
$ printf 'dn: uid=jo,ou=people,dc=lab,dc=test\nchangetype: modrdn\nnewrdn: uid=jordan\ndeleteoldrdn: 1\n' | ldapmodify -x -ZZ -D cn=admin,dc=lab,dc=test -w secret
modifying rdn of entry "uid=jo,ou=people,dc=lab,dc=test"

$ ldapsearch -x -ZZ -LLL -b dc=lab,dc=test '(cn=Jo Park)' uid
dn: uid=jordan,ou=people,dc=lab,dc=test
uid: jordan

$ printf 'dn: ou=former,dc=lab,dc=test\nobjectClass: organizationalUnit\nou: former\n' | ldapadd -x -ZZ -D cn=admin,dc=lab,dc=test -w secret
adding new entry "ou=former,dc=lab,dc=test"

$ printf 'dn: uid=jordan,ou=people,dc=lab,dc=test\nchangetype: moddn\nnewrdn: uid=jordan\ndeleteoldrdn: 1\nnewsuperior: ou=former,dc=lab,dc=test\n' | ldapmodify -x -ZZ -D cn=admin,dc=lab,dc=test -w secret
modifying rdn of entry "uid=jordan,ou=people,dc=lab,dc=test"

$ ldapsearch -x -ZZ -LLL -b dc=lab,dc=test '(cn=Jo Park)' uid entryDN
dn: uid=jordan,ou=former,dc=lab,dc=test
uid: jordan
entryDN: uid=jordan,ou=former,dc=lab,dc=test
```

- The entry keeps everything else, its `entryUUID` too: it is the same entry under a new name.
- `ldapmodrdn` does the same from the command line: `ldapmodrdn -r OLD-DN NEW-RDN`, with `-s` for a new parent.
- Nothing changes the DNs other entries hold: a `groupOfNames` whose `member` named the old DN still names it, unless the server runs the `refint` overlay, which fixes them.

## Deleting entries

**`ldapdelete`** takes DNs, and deletes leaves: an entry with children is refused, and **`-r`** deletes it with everything under it, deepest first:

```console runnable node=1
$ ldapdelete -x -ZZ -D cn=admin,dc=lab,dc=test -w secret ou=former,dc=lab,dc=test
ldap_delete: Operation not allowed on non-leaf (66)
	additional info: subordinate objects must be deleted first

$ ldapdelete -x -ZZ -D cn=admin,dc=lab,dc=test -w secret -r ou=former,dc=lab,dc=test

$ ldapsearch -x -ZZ -LLL -b dc=lab,dc=test '(|(ou=former)(cn=Jo Park))' dn | grep -c '^dn:'
0
```

- **`Operation not allowed on non-leaf (66)`** is the refusal.
- `ldapdelete -r` asks nothing, and the search after it finds neither the unit nor Jo. In a file, **`changetype: delete`** after a `dn:` line deletes one entry.

## Passwords

A password is set with the **Password Modify** extended operation of RFC 3062, which **`ldappasswd`** sends: the server hashes the new password itself, with `{SSHA}` unless `olcPasswordHash` says otherwise, and the access rules on `userPassword` decide who may. `kim` changes their own, giving the old one with **`-a`** and the new with **`-s`**; with no DN after the options, the target is the DN that bound:

```console runnable node=1
$ ldappasswd -x -ZZ -D uid=kim,ou=people,dc=lab,dc=test -w Kim-dir-26 -a Kim-dir-26 -s Kim-new-26

$ ldapwhoami -x -ZZ -D uid=kim,ou=people,dc=lab,dc=test -w Kim-new-26
dn:uid=kim,ou=people,dc=lab,dc=test
```

The admin sets anyone's, without the old one. Without `-s`, the server makes one up and returns it:

```console runnable node=1
$ ldappasswd -x -ZZ -D cn=admin,dc=lab,dc=test -w secret uid=sam,ou=people,dc=lab,dc=test
New password: hqC4crW0
```

Passwords typed on the command line stay in the shell's history and show in `ps`. **`-W`** asks for the bind password, and **`-S`** for the new one, twice, with nothing echoed:

```console runnable node=1
$ ldappasswd -x -ZZ -D uid=alex,ou=people,dc=lab,dc=test -W -S
New password:
Re-enter new password:
Enter LDAP Password:

$ ldapwhoami -x -ZZ -D uid=alex,ou=people,dc=lab,dc=test -w Alex-new-26
dn:uid=alex,ou=people,dc=lab,dc=test

$ ldapsearch -x -ZZ -LLL -o ldif_wrap=no -D cn=admin,dc=lab,dc=test -w secret -b uid=alex,ou=people,dc=lab,dc=test -s base userPassword | sed -n 's/^userPassword:: //p' | base64 -d; echo
{SSHA}WwCKctCb5DfGI/flkmitW2OZBHJM/8Bp
```

- `ldappasswd` asks for the new password before it connects, and for the bind password when it binds.
- The stored value is an `{SSHA}` hash the server made; with `ldapmodify` and `replace: userPassword`, the server would store what it was sent, clear text included.
- `-y FILE` reads the bind password from a file instead, all of it, so the file must not end with a newline: `printf %s`, not `echo`, writes one.

## Leaving

```console runnable node=1
$ exit
logout
```

```console runnable node=2
$ exit
logout
```

```mistakes
- **`-Z` with a password.** When the server offers no StartTLS, `-Z` warns and binds in clear text anyway; `-ZZ` stops first. Use `-ZZ`, or `ldaps://`, for every bind with a password.
- **`TLS_REQCERT never` to silence a certificate error.** The client then accepts any certificate, a stranger's in the middle included; give it the CA with `TLS_CACERT`, or the system's store, instead.
- **Connecting to an address, or `localhost`, with TLS.** The name in the certificate must match the host in the URI; connect to the name the certificate has, here `ldap.lab.test`.
- **`-w` in scripts and history.** The password shows in `ps` and stays in `~/.bash_history`; `-W` asks for it, and `-y` reads it from a file of mode 600, written without a newline.
- **A missing `-` between two operations of a `modify`.** The next operation's line is read as one more value of the attribute before it, and the change fails or does something else; end every operation with a line holding only `-`.
- **`replace:` or `delete:` with no values after it.** Both remove the whole attribute, every value of it; name the value to delete one.
- **`deleteoldrdn: 0` on a rename.** The entry keeps the old RDN's value as a second one, `uid: jo` beside `uid: jordan`, and is found under both names; use `1` unless the old value is wanted.
- **`ldapdelete -r` on the wrong DN.** It deletes the whole subtree, without asking; run `ldapsearch -s sub` on the DN first, and keep a `slapcat` backup.
```

```quiz
id: cl-zz
question: "A server without a certificate answers StartTLS with `Protocol error (2)`. What does `ldapwhoami -x -Z -D uid=kim,… -w Kim-dir-26` do then?"
options:
  - text: "It prints the error, and binds anyway, sending the password in clear"
    correct: true
  - "It stops before the bind, as `-ZZ` does"
  - "It connects again with `ldaps://`"
  - "It tries StartTLS again without checking the certificate"
explain: "`-Z` carries on when the server refuses StartTLS. A TLS failure on the client's side, such as a certificate it cannot verify, stops it as it stops `-ZZ`."
```

```quiz
id: cl-ldapconf
question: "`/etc/ldap/ldap.conf` has `BASE dc=lab,dc=test` and `URI ldap://ldap.lab.test`. Which command searches `ou=groups,dc=lab,dc=test` on that server?"
options:
  - text: "`LDAPBASE=ou=groups,dc=lab,dc=test ldapsearch -x '(cn=*)'`"
    correct: true
  - "`ldapsearch -x '(cn=*)'`, since `BASE` covers the whole tree and stops there"
  - "`BASE=ou=groups ldapsearch -x '(cn=*)'`"
  - "`ldapsearch -x -H ou=groups,dc=lab,dc=test '(cn=*)'`"
explain: "An option named with `LDAP` in front in the environment wins over the files, as `-b` would; plain `BASE=` is not read, and `-H` takes a URI."
```

```quiz
id: cl-dash
question: "In a `changetype: modify`, what ends one operation, such as `replace: loginShell` and its value, before the next?"
options:
  - text: "A line holding only `-`"
    correct: true
  - "A blank line"
  - "A line holding only `.`"
  - "Nothing: each `add:`, `replace:` or `delete:` line starts a new one"
explain: "A blank line ends the whole entry and its change; `-` separates the operations inside one `modify`."
```

```quiz
id: cl-replace
question: "Alex's entry has `telephoneNumber: 1` and `telephoneNumber: 2`. A modify has `replace: telephoneNumber` and `telephoneNumber: 3`. What does the entry hold after it?"
options:
  - text: "Only `telephoneNumber: 3`"
    correct: true
  - "`1`, `2` and `3`"
  - "`3` and `2`"
  - "No `telephoneNumber`"
explain: "`replace` makes the values given the attribute's only ones; `add` would have added `3` to the two, and `replace` with no value would remove the attribute."
```

```quiz
id: cl-modrdn
question: "`uid=jo,ou=people,dc=lab,dc=test` gets `changetype: modrdn`, `newrdn: uid=jordan` and `deleteoldrdn: 0`. Which `uid` values does the entry have?"
options:
  - text: "`jo` and `jordan`"
    correct: true
  - "`jordan` only"
  - "`jo` only, since the RDN changes and the attribute does not"
  - "None, until `uid: jordan` is added"
explain: "The new RDN's value is added, and `deleteoldrdn: 0` keeps the old one; `1` would remove `jo`."
```

```quiz
id: cl-nonleaf
question: "`ldapdelete … ou=projects,dc=lab,dc=test` answers `Operation not allowed on non-leaf (66)`. What does that mean?"
options:
  - text: "The entry has children, which must go first, or `-r` deletes the subtree"
    correct: true
  - "The admin may not delete units"
  - "The entry does not exist"
  - "The entry is a schema entry"
explain: "LDAP deletes leaves only. `ldapdelete -r` deletes everything under the DN, then the DN."
```

```quiz
id: cl-ldappasswd
question: "The admin runs `ldappasswd -x -D cn=admin,dc=lab,dc=test -w secret uid=sam,ou=people,dc=lab,dc=test`, without `-s` or `-S`. What happens?"
options:
  - text: "The server makes up a new password for `sam`, stores its hash, and `ldappasswd` prints it"
    correct: true
  - "`ldappasswd` asks for the new password"
  - "`sam`'s password is removed"
  - "An error: no new password given"
explain: "RFC 3062 lets the client leave the new password out, and the server then generates one and returns it, as `New password: …`."
```

```quiz
id: cl-compare
question: "`ldapcompare -x uid=sam,ou=people,dc=lab,dc=test gidNumber:10000` prints `TRUE`. What is its exit status?"
options:
  - text: "6, the result code `compareTrue`"
    correct: true
  - "0"
  - "1"
  - "5"
explain: "A compare's result is a result code of its own, 6 for true and 5 for false, which `ldapcompare` exits with."
```

```task
id: cl-changes
title: Several changes at once
goal: |
  Make these changes to the directory on `lab1`, as the admin, `cn=admin,dc=lab,dc=test`, password `secret`: `alex`'s shell becomes `/bin/sh`, and `alex` gets the telephone number `+1 555 0102`; `alex` joins the group `ops`, by `memberUid`, and `sam` stays in it; `kim`'s `mail` becomes `kim.lee@lab.test`, and `kim@lab.test` goes.
setup: |
  lab stop
  lab run /usr/local/lib/lab/ldap-lab >/dev/null 2>&1
hints:
  - 'One LDIF file for `ldapmodify -x -D cn=admin,dc=lab,dc=test -w secret -H ldap://localhost -f FILE`, with a `changetype: modify` for each entry.'
  - '`replace:` sets the only value; `add:` keeps the values there.'
  - 'A line of `-` ends each operation inside one entry''s `modify`.'
checks:
  - name: alex has /bin/sh and +1 555 0102
    run: |
      lab run 'ldapsearch -x -LLL -H ldap://localhost -b ou=people,dc=lab,dc=test "(&(uid=alex)(loginShell=/bin/sh)(telephoneNumber=+1 555 0102))" dn'
    expect: "dn: uid=alex,ou=people,dc=lab,dc=test"
  - name: ops has sam and alex
    run: |
      lab run 'ldapsearch -x -LLL -H ldap://localhost -b cn=ops,ou=groups,dc=lab,dc=test -s base memberUid | sed -n "s/^memberUid: //p" | sort | paste -sd " "'
    expect: "alex sam"
  - name: kim's only mail is kim.lee@lab.test
    run: |
      lab run 'ldapsearch -x -LLL -H ldap://localhost -b uid=kim,ou=people,dc=lab,dc=test -s base mail | sed -n "s/^mail: //p" | paste -sd " "'
    expect: "kim.lee@lab.test"
solution: |
  lab run 'printf "%s\n" "dn: uid=alex,ou=people,dc=lab,dc=test" "changetype: modify" "replace: loginShell" "loginShell: /bin/sh" "-" "add: telephoneNumber" "telephoneNumber: +1 555 0102" "" "dn: cn=ops,ou=groups,dc=lab,dc=test" "changetype: modify" "add: memberUid" "memberUid: alex" "" "dn: uid=kim,ou=people,dc=lab,dc=test" "changetype: modify" "replace: mail" "mail: kim.lee@lab.test" | ldapmodify -x -D cn=admin,dc=lab,dc=test -w secret -H ldap://localhost'
```

```task
id: cl-move
title: Sam leaves
goal: |
  `sam` has left. On `lab1`, as the admin, `cn=admin,dc=lab,dc=test` with the password `secret`: move `sam`'s entry into a new unit, `ou=former,dc=lab,dc=test`, as the same entry, keeping its RDN, `uid=sam`; take `sam` out of the groups `team` and `ops`; and make `helpdesk`'s `member` name `sam`'s new DN, since nothing else will.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/ldap-lab; ldapsearch -x -LLL -H ldap://localhost -b uid=sam,ou=people,dc=lab,dc=test -s base entryUUID | sed -n "s/^entryUUID: //p" > /root/sam.uuid' >/dev/null 2>&1
hints:
  - 'Add the unit first; then `changetype: moddn` with `newrdn: uid=sam`, `deleteoldrdn: 1` and `newsuperior:`.'
  - '`delete: memberUid` with `memberUid: sam` removes only that value.'
  - '`replace: member` on `helpdesk`, since `groupOfNames` must keep at least one `member`.'
checks:
  - name: sam is under ou=former, the same entry as before
    run: |
      lab run 'b=$(ldapsearch -x -LLL -H ldap://localhost -b uid=sam,ou=former,dc=lab,dc=test -s base entryUUID | sed -n "s/^entryUUID: //p"); [ -s /root/sam.uuid ] && [ "$(cat /root/sam.uuid)" = "$b" ] && echo same'
    expect: "same"
  - name: no sam under ou=people, and in no posixGroup
    run: |
      lab run 'a=$(ldapsearch -x -LLL -H ldap://localhost -b ou=people,dc=lab,dc=test "(uid=sam)" dn | grep -c "^dn:"); b=$(ldapsearch -x -LLL -H ldap://localhost -b dc=lab,dc=test "(memberUid=sam)" dn | grep -c "^dn:"); echo "$a $b"'
    expect: "0 0"
  - name: helpdesk names sam's new DN
    run: |
      lab run 'ldapsearch -x -LLL -H ldap://localhost -b cn=helpdesk,ou=groups,dc=lab,dc=test -s base member | sed -n "s/^member: //p"'
    expect: "uid=sam,ou=former,dc=lab,dc=test"
solution: |
  lab run 'printf "%s\n" "dn: ou=former,dc=lab,dc=test" "changetype: add" "objectClass: organizationalUnit" "ou: former" "" "dn: uid=sam,ou=people,dc=lab,dc=test" "changetype: moddn" "newrdn: uid=sam" "deleteoldrdn: 1" "newsuperior: ou=former,dc=lab,dc=test" "" "dn: cn=team,ou=groups,dc=lab,dc=test" "changetype: modify" "delete: memberUid" "memberUid: sam" "" "dn: cn=ops,ou=groups,dc=lab,dc=test" "changetype: modify" "delete: memberUid" "memberUid: sam" "" "dn: cn=helpdesk,ou=groups,dc=lab,dc=test" "changetype: modify" "replace: member" "member: uid=sam,ou=former,dc=lab,dc=test" | ldapmodify -x -D cn=admin,dc=lab,dc=test -w secret -H ldap://localhost'
```

```task
id: cl-passwd
title: Two new passwords
goal: |
  On `lab1`, with `ldappasswd`, so that the server stores each as a hash: as the admin, `cn=admin,dc=lab,dc=test` with the password `secret`, set `alex`'s password to `Alex-reset-26`; and as `kim`, whose password is `Kim-dir-26`, change `kim`'s own to `Kim-own-26`.
setup: |
  lab stop
  lab run /usr/local/lib/lab/ldap-lab >/dev/null 2>&1
hints:
  - '`ldappasswd -x -H ldap://localhost -D BIND-DN -w BIND-PASSWORD -s NEW [TARGET-DN]`; without a target, the bound DN''s own password.'
  - 'As `kim`, `-a` gives the old password too.'
checks:
  - name: alex logs in with Alex-reset-26
    run: |
      lab run 'ldapwhoami -x -H ldap://localhost -D uid=alex,ou=people,dc=lab,dc=test -w Alex-reset-26'
    expect: "dn:uid=alex,ou=people,dc=lab,dc=test"
  - name: kim logs in with Kim-own-26, which kim set
    run: |
      lab run 'ldapwhoami -x -H ldap://localhost -D uid=kim,ou=people,dc=lab,dc=test -w Kim-own-26 && ldapsearch -x -LLL -H ldap://localhost -b uid=kim,ou=people,dc=lab,dc=test -s base modifiersName | sed -n "s/^modifiersName: //p"'
    expect: |
      dn:uid=kim,ou=people,dc=lab,dc=test
      uid=kim,ou=people,dc=lab,dc=test
  - name: both are stored as {SSHA} hashes
    run: |
      lab run 'for u in alex kim; do ldapsearch -x -LLL -o ldif_wrap=no -D cn=admin,dc=lab,dc=test -w secret -H ldap://localhost -b uid=$u,ou=people,dc=lab,dc=test -s base userPassword | sed -n "s/^userPassword:: //p" | base64 -d | cut -c1-6; done | paste -sd " "'
    expect: "{SSHA} {SSHA}"
solution: |
  lab run 'ldappasswd -x -H ldap://localhost -D cn=admin,dc=lab,dc=test -w secret -s Alex-reset-26 uid=alex,ou=people,dc=lab,dc=test && ldappasswd -x -H ldap://localhost -D uid=kim,ou=people,dc=lab,dc=test -w Kim-dir-26 -a Kim-dir-26 -s Kim-own-26'
```
