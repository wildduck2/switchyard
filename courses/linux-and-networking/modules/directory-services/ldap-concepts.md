---
id: ldap-concepts
title: "LDAP concepts"
summary: "What a directory is and how LDAP reads it: OpenLDAP's `slapd` started on `lab1`, its root DSE and the tree under `dc=lab,dc=test`, DNs and RDNs, the schema's object classes and attributes read from `cn=Subschema`, entries for people and groups written in LDIF and added with `ldapadd`, the errors a wrong entry gets, searches by scope and filter with `ldapsearch`, hashed passwords from `slappasswd`, and LDIF's rules for blank lines, folding and base64."
minutes: 55
objectives:
  - Say what a directory holds, and read a DN as its RDN and its parent's DN
  - Find a server's naming context in its root DSE, and its object classes and attributes in its schema
  - Tell structural, auxiliary and abstract object classes apart, and read their `MUST` and `MAY` attributes
  - Write people, groups and organizational units in LDIF, and add them with `ldapadd`
  - Search with a base, a scope and a filter, and ask for user and operational attributes
  - Read LDIF's rules for blank lines, folded lines and base64 values, and the errors that break them
sources:
  - title: "LPI 210.4: Configuring an OpenLDAP server"
    url: https://wiki.lpi.org/wiki/LPIC-2_Objectives_V4.5#210.4_Configuring_an_OpenLDAP_server_.28weight:_4.29
  - title: "OpenLDAP Software 2.6 Administrator's Guide: Introduction"
    url: https://www.openldap.org/doc/admin26/intro.html
  - title: "RFC 4511: LDAP: The Protocol"
    url: https://www.rfc-editor.org/rfc/rfc4511
  - title: "RFC 4512: LDAP: Directory Information Models"
    url: https://www.rfc-editor.org/rfc/rfc4512
  - title: "RFC 4514: LDAP: String Representation of Distinguished Names"
    url: https://www.rfc-editor.org/rfc/rfc4514
  - title: "RFC 4515: LDAP: String Representation of Search Filters"
    url: https://www.rfc-editor.org/rfc/rfc4515
  - title: "RFC 2849: The LDAP Data Interchange Format (LDIF)"
    url: https://www.rfc-editor.org/rfc/rfc2849
  - title: "RFC 2307: An Approach for Using LDAP as a Network Information Service"
    url: https://www.rfc-editor.org/rfc/rfc2307
  - title: "RFC 2247: Using Domains in LDAP/X.500 Distinguished Names"
    url: https://www.rfc-editor.org/rfc/rfc2247
  - title: "RFC 2798: Definition of the inetOrgPerson LDAP Object Class"
    url: https://www.rfc-editor.org/rfc/rfc2798
  - title: "ldif(5)"
    url: https://manpages.ubuntu.com/manpages/resolute/man5/ldif.5.html
resources:
  - title: "OpenLDAP Administrator's Guide: Schema Specification"
    url: https://www.openldap.org/doc/admin26/schema.html
    kind: docs
    note: "How object classes and attribute types are written, the OIDs they carry, and how a site adds its own."
  - title: "RFC 4519: LDAP: Schema for User Applications"
    url: https://www.rfc-editor.org/rfc/rfc4519
    kind: spec
    note: "Where `cn`, `sn`, `ou`, `dc`, `uid`, `person`, `organizationalUnit` and `groupOfNames` are defined."
  - title: "ldapsearch(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/ldapsearch.1.html
    kind: reference
    note: "Every option this lesson uses: `-x`, `-H`, `-b`, `-s`, `-LLL`, `-D`, `-w` and `-o ldif_wrap=no`."
  - title: "slappasswd(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/slappasswd.8.html
    kind: reference
    note: "The `{SSHA}` hash it makes by default, and `-h` for the other schemes."
---

## A directory

A **directory** is a database of named entries kept in a tree: people, groups, machines, printers, an address book. It is read far more often than it is written, by many programs on many machines, and every one of them finds an entry by its name. *IDs across machines* in [[file-sharing]] kept the same UIDs on two machines by hand; with a directory, every machine reads its users and groups from one place.

**LDAP**, the Lightweight Directory Access Protocol, is how a program reads and writes a directory over the network. It comes from X.500, a heavier directory standard of the 1980s, and is now RFC 4511 and its companions. Its ports are 389, plain, where TLS can start with **StartTLS**, and 636, **LDAPS**, TLS from the first byte. On Linux, the server is usually **OpenLDAP**'s `slapd`, the stand-alone LDAP daemon, and the clients are OpenLDAP's `ldapsearch`, `ldapadd` and their kin; 389 Directory Server, FreeIPA and Active Directory are other servers that speak LDAP.

On node 1, `lab1` has `slapd` installed with the domain `lab.test` and an admin whose password is `secret`, as the add-on set it up, and stopped, as every service in the lab machine starts. Start it, and ask it about itself:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ sudo systemctl start slapd

$ systemctl is-active slapd
active

$ ldapsearch -x -H ldap://localhost -s base -b '' namingContexts
# extended LDIF
#
# LDAPv3
# base <> with scope baseObject
# filter: (objectclass=*)
# requesting: namingContexts
#

#
dn:
namingContexts: dc=lab,dc=test

# search result
search: 2
result: 0 Success

# numResponses: 2
# numEntries: 1
```

- **`-x`** binds, that is logs in, with LDAP's **simple** bind, a name and a password, or here neither, as an anonymous client. Without it, `ldapsearch` tries a SASL login.
- **`-H ldap://localhost`** is the server's URI: `ldap://` for port 389, `ldaps://` for 636, `ldapi:///` for a Unix socket on the same machine.
- **`-b ''`** is the **search base**, the entry the search starts from; the empty name is the **root DSE**, an entry every server has, which describes the server. **`-s base`** reads that entry alone. **`namingContexts`**, after the options, is the one attribute asked for.
- The lines that start with `#` are comments that `ldapsearch` adds: the base and scope, the filter, `(objectclass=*)`, which every entry matches, and the attributes asked for. Then each entry: **`dn:`**, its name, empty for the root DSE, and its attributes, one `name: value` per line.
- **`namingContexts: dc=lab,dc=test`** is the top of the tree this server holds, its **suffix**. A server can hold several.
- **`search: 2`** is the message number of the search in this connection, the bind having been 1, and **`result: 0 Success`** its result code; every LDAP operation ends with one. `numResponses` counts the entries and the result, and `numEntries` the entries.

## The tree and its names

Read the entry at the top of the tree. **`-LLL`** leaves out the comments and the LDIF version line, which keeps the output to the entries:

```console runnable node=1
$ ldapsearch -x -LLL -H ldap://localhost -b dc=lab,dc=test
dn: dc=lab,dc=test
objectClass: top
objectClass: dcObject
objectClass: organization
o: Lab
dc: lab
```

- With no `-s`, the scope is **`sub`**: the base and everything under it. There is one entry so far, the one the package made.
- Its **DN**, distinguished name, is `dc=lab,dc=test`. A DN is a list of **RDNs**, relative distinguished names, separated by commas, written from the entry up to the top: `dc=lab` is this entry's RDN, and `dc=test` its parent's. RFC 2247's **`dc`**, domain component, turns a DNS domain into a suffix one label at a time, so `lab.test` is `dc=lab,dc=test`, and `north.example.org` would be `dc=north,dc=example,dc=org`.
- **`objectClass`** says what kind of entry this is, and is the attribute every entry has. This one has three: `top`, the class every class comes from; `dcObject`, which gives it `dc`; and `organization`, which gives it `o`, the organization's name, `Lab`.
- An attribute can hold several values, as `objectClass` does here, one line each.

An RDN is an attribute and one of the entry's own values: `dc=lab` is the `dc: lab` line. Under the top, a directory usually has **organizational units**, `ou=people` and `ou=groups`, that sort its entries, and a person is then `uid=kim,ou=people,dc=lab,dc=test`, with `uid: kim` among their attributes. Names must be unique among one parent's children, as file names are in one directory, and a DN, read from the right, is the path from the top:

```figure directory-login
```

The left of the figure is the tree the module works with: this lesson builds its start by hand, and `ldap-lab`, which the later lessons run, makes all of it. The right is where the module ends, in *Logging in with LDAP*: a machine looking a user up, and checking their password, in the directory.

## Object classes and attributes

What an entry may hold is set by the server's **schema**: its **object classes**, which say which attributes an entry of that class must and may have, and its **attribute types**, which say what each attribute holds and how two values compare. The root DSE names the entry that publishes them, `cn=Subschema`, and anyone may read it. Ask for its `objectClasses` and find `posixAccount`, the class a Linux account is:

```console runnable node=1
$ ldapsearch -x -LLL -H ldap://localhost -b cn=Subschema -s base objectClasses | grep -A3 "NAME 'posixAccount'"
objectClasses: ( 1.3.6.1.1.1.2.0 NAME 'posixAccount' DESC 'Abstraction of an a
 ccount with POSIX attributes' SUP top AUXILIARY MUST ( cn $ uid $ uidNumber $
  gidNumber $ homeDirectory ) MAY ( userPassword $ loginShell $ gecos $ descri
 ption ) )
```

The line is longer than LDIF likes, so `ldapsearch` **folds** it at 76 characters: each line that starts with one space carries on the line before it, and the space is not part of the value. **`-o ldif_wrap=no`** turns folding off, which makes each value one line, and `grep` can then find whole definitions:

```console runnable node=1
$ ldapsearch -x -LLL -o ldif_wrap=no -H ldap://localhost -b cn=Subschema -s base objectClasses | grep -e "NAME 'top'" -e "NAME 'person'" -e "NAME 'posixAccount'" -e "NAME 'shadowAccount'" -e "NAME 'posixGroup'"
objectClasses: ( 2.5.6.0 NAME 'top' DESC 'top of the superclass chain' ABSTRACT MUST objectClass )
objectClasses: ( 2.5.6.6 NAME 'person' DESC 'RFC2256: a person' SUP top STRUCTURAL MUST ( sn $ cn ) MAY ( userPassword $ telephoneNumber $ seeAlso $ description ) )
objectClasses: ( 1.3.6.1.1.1.2.0 NAME 'posixAccount' DESC 'Abstraction of an account with POSIX attributes' SUP top AUXILIARY MUST ( cn $ uid $ uidNumber $ gidNumber $ homeDirectory ) MAY ( userPassword $ loginShell $ gecos $ description ) )
objectClasses: ( 1.3.6.1.1.1.2.1 NAME 'shadowAccount' DESC 'Additional attributes for shadow passwords' SUP top AUXILIARY MUST uid MAY ( userPassword $ shadowLastChange $ shadowMin $ shadowMax $ shadowWarning $ shadowInactive $ shadowExpire $ shadowFlag $ description ) )
objectClasses: ( 1.3.6.1.1.1.2.2 NAME 'posixGroup' DESC 'Abstraction of a group of accounts' SUP top STRUCTURAL MUST ( cn $ gidNumber ) MAY ( userPassword $ memberUid $ description ) )

$ ldapsearch -x -LLL -o ldif_wrap=no -H ldap://localhost -b cn=Subschema -s base objectClasses | grep -o -e "NAME 'organizationalPerson'.*STRUCTURAL" -e "NAME 'inetOrgPerson'.*STRUCTURAL"
NAME 'organizationalPerson' DESC 'RFC2256: an organizational person' SUP person STRUCTURAL
NAME 'inetOrgPerson' DESC 'RFC2798: Internet Organizational Person' SUP organizationalPerson STRUCTURAL
```

Each definition is RFC 4512's syntax:

- **The OID** first, `2.5.6.6` for `person`: an object identifier, a dotted number from a tree of numbers that standards bodies and companies are given branches of. `2.5` is X.500's; `1.3.6.1.1.1` is RFC 2307's, the classes for Unix accounts. The **NAME** is what LDIF and filters use.
- **SUP** is the class this one extends. `inetOrgPerson`, RFC 2798's person in an organization with mail, phone and login, extends `organizationalPerson`, which extends `person`, which extends `top`. An entry of a class has its own attributes and all its superclasses'.
- **STRUCTURAL**, **AUXILIARY** or **ABSTRACT**. Every entry has one chain of structural classes, which says what the entry is: a `person`, an `organizationalUnit`, a `device`. Auxiliary classes add attributes to it: `posixAccount` and `shadowAccount` turn a person into a Linux account and its password ageing. Abstract classes, `top` alone here, exist only to be extended.
- **MUST** and **MAY** list the attributes: `person` must have `sn`, surname, and `cn`, common name; `posixAccount` must have `cn`, `uid`, `uidNumber`, `gidNumber` and `homeDirectory`, and may have `loginShell`, `gecos` and `userPassword`, the fields of an `/etc/passwd` line. `top` must have `objectClass`.
- `posixGroup` is a group's `/etc/group` line: its `cn` and `gidNumber`, and **`memberUid`**, each member's login name.

The attribute types the classes name are in `attributeTypes`. The schema has many of both:

```console runnable node=1
$ ldapsearch -x -LLL -o ldif_wrap=no -H ldap://localhost -b cn=Subschema -s base objectClasses attributeTypes | grep -o '^[a-zA-Z]*:' | sort | uniq -c
    293 attributeTypes:
      1 dn:
     75 objectClasses:

$ ldapsearch -x -LLL -o ldif_wrap=no -H ldap://localhost -b cn=Subschema -s base attributeTypes | grep -e "NAME 'name'" -e "NAME ( 'cn'" -e "NAME ( 'uid'" -e "NAME 'uidNumber'"
attributeTypes: ( 2.5.4.41 NAME 'name' DESC 'RFC4519: common supertype of name attributes' EQUALITY caseIgnoreMatch SUBSTR caseIgnoreSubstringsMatch SYNTAX 1.3.6.1.4.1.1466.115.121.1.15{32768} )
attributeTypes: ( 2.5.4.3 NAME ( 'cn' 'commonName' ) DESC 'RFC4519: common name(s) for which the entity is known by' SUP name )
attributeTypes: ( 0.9.2342.19200300.100.1.1 NAME ( 'uid' 'userid' ) DESC 'RFC4519: user identifier' EQUALITY caseIgnoreMatch SUBSTR caseIgnoreSubstringsMatch SYNTAX 1.3.6.1.4.1.1466.115.121.1.15{256} )
attributeTypes: ( 1.3.6.1.1.1.1.0 NAME 'uidNumber' DESC 'RFC2307: An integer uniquely identifying a user in an administrative domain' EQUALITY integerMatch ORDERING integerOrderingMatch SYNTAX 1.3.6.1.4.1.1466.115.121.1.27 SINGLE-VALUE )
```

- **`NAME ( 'cn' 'commonName' )`** gives the attribute two names; either works, and `ldapsearch` shows the first.
- **`SUP name`**: `cn` takes its rules from `name`, whose **`EQUALITY caseIgnoreMatch`** makes `Kim Lee` and `kim lee` the same value, and whose **`SUBSTR`** rule allows searches such as `cn=Kim*`.
- **`SYNTAX`** is what a value must look like, as an OID: `1.3.6.1.4.1.1466.115.121.1.15` is a Directory String, any UTF-8 text, here of up to 32768 characters, and `…121.1.27` an INTEGER.
- **`SINGLE-VALUE`**: an entry has at most one `uidNumber`. Without it, as for `cn`, an attribute may hold many values.

The schemas loaded here are OpenLDAP's `core`, `cosine`, `nis` and `inetorgperson`; *An LDAP server* shows where they are kept and adds another.

## Writing entries in LDIF

**LDIF**, the LDAP Data Interchange Format of RFC 2849, is the text `ldapsearch` has been printing: an entry is a `dn:` line and its attribute lines, and a blank line ends it. Writing entries is the same text, given to `ldapadd`. Make the two organizational units, and add them as the admin:

```console runnable node=1
$ cat > /tmp/ous.ldif <<'EOF'
> dn: ou=people,dc=lab,dc=test
> objectClass: organizationalUnit
> ou: people
>
> dn: ou=groups,dc=lab,dc=test
> objectClass: organizationalUnit
> ou: groups
> EOF

$ ldapadd -x -D cn=admin,dc=lab,dc=test -w secret -H ldap://localhost -f /tmp/ous.ldif
adding new entry "ou=people,dc=lab,dc=test"

adding new entry "ou=groups,dc=lab,dc=test"
```

- **`-D cn=admin,dc=lab,dc=test`** is the DN to bind as, and **`-w secret`** its password. An anonymous client may read this directory, but not write it; the admin may do anything in it.
- **`-f`** reads the LDIF from a file; without it, `ldapadd` reads standard input.
- `ldapadd` names each entry as it adds it, and stops at the first one that fails.

A person, next. Their password is not written in clear: **`slappasswd`** hashes one, with `{SSHA}`, a salted SHA-1, unless `-h` names another scheme. The salt is random, so the same password hashes differently each time:

```console runnable node=1
$ slappasswd -s Kim-dir-26
{SSHA}SyegrRC6FOPqJqfynn1h3Xcgcka2Srek

$ slappasswd -s Kim-dir-26
{SSHA}keQbSlgI4WmYg8nnYziPgBAhnomxxBRf
```

`kim`'s entry is an `inetOrgPerson` that is also a `posixAccount` and a `shadowAccount`. The here-document's `EOF` is not quoted this time, so the shell runs `$(slappasswd …)` and writes its hash into the file. The entry is missing one thing, on purpose:

```console runnable node=1
$ cat > /tmp/kim.ldif <<EOF
> dn: uid=kim,ou=people,dc=lab,dc=test
> objectClass: inetOrgPerson
> objectClass: posixAccount
> objectClass: shadowAccount
> uid: kim
> cn: Kim Lee
> givenName: Kim
> mail: kim@lab.test
> uidNumber: 10001
> gidNumber: 10000
> homeDirectory: /home/kim
> loginShell: /bin/bash
> userPassword: $(slappasswd -s Kim-dir-26)
> EOF

$ ldapadd -x -D cn=admin,dc=lab,dc=test -w secret -H ldap://localhost -f /tmp/kim.ldif
adding new entry "uid=kim,ou=people,dc=lab,dc=test"
ldap_add: Object class violation (65)
	additional info: object class 'inetOrgPerson' requires attribute 'sn'
```

- **`Object class violation (65)`** is the result code and its name, and **`additional info`** the server's reason: `inetOrgPerson` comes from `person`, which must have `sn`. Nothing was added.
- `ldapadd` exits with the result code, 65, so a script sees it failed.

Add the surname after the `cn` line, and try again. Adding the same entry a second time fails too, with another code:

```console runnable node=1
$ sed -i '/^cn: /a sn: Lee' /tmp/kim.ldif

$ ldapadd -x -D cn=admin,dc=lab,dc=test -w secret -H ldap://localhost -f /tmp/kim.ldif
adding new entry "uid=kim,ou=people,dc=lab,dc=test"

$ ldapadd -x -D cn=admin,dc=lab,dc=test -w secret -H ldap://localhost -f /tmp/kim.ldif
adding new entry "uid=kim,ou=people,dc=lab,dc=test"
ldap_add: Already exists (68)
```

**`Already exists (68)`**: a DN names one entry. `ldapadd -c` carries on after an error like this one, which suits a file some of whose entries are already there.

Groups come in two kinds. A **`posixGroup`** is a Linux group: a `gidNumber`, and its members' login names in `memberUid`. A **`groupOfNames`** is the directory's own kind of group: its `member` values are DNs of entries, which the server's access rules and many applications use, but which Linux does not read as a group. `team` is the group `kim`'s `gidNumber`, 10000, names, and `helpdesk` a group of DNs:

```console runnable node=1
$ cat > /tmp/groups.ldif <<'EOF'
> dn: cn=team,ou=groups,dc=lab,dc=test
> objectClass: posixGroup
> cn: team
> gidNumber: 10000
> memberUid: kim
>
> dn: cn=helpdesk,ou=groups,dc=lab,dc=test
> objectClass: groupOfNames
> cn: helpdesk
> member: uid=kim,ou=people,dc=lab,dc=test
> EOF

$ ldapadd -x -D cn=admin,dc=lab,dc=test -w secret -H ldap://localhost -f /tmp/groups.ldif
adding new entry "cn=team,ou=groups,dc=lab,dc=test"

adding new entry "cn=helpdesk,ou=groups,dc=lab,dc=test"
```

An entry's parent must be there before it. Add Alex Moss under an `ou=staff` that does not exist, and then where people go:

```console runnable node=1
$ printf 'dn: uid=alex,ou=staff,dc=lab,dc=test\nobjectClass: inetOrgPerson\nuid: alex\ncn: Alex Moss\nsn: Moss\n' | ldapadd -x -D cn=admin,dc=lab,dc=test -w secret -H ldap://localhost
adding new entry "uid=alex,ou=staff,dc=lab,dc=test"
ldap_add: No such object (32)
	matched DN: dc=lab,dc=test

$ printf 'dn: uid=alex,ou=people,dc=lab,dc=test\nobjectClass: inetOrgPerson\nuid: alex\ncn: Alex Moss\nsn: Moss\n' | ldapadd -x -D cn=admin,dc=lab,dc=test -w secret -H ldap://localhost
adding new entry "uid=alex,ou=people,dc=lab,dc=test"
```

- **`No such object (32)`**: the entry's parent, `ou=staff,dc=lab,dc=test`, is not there.
- **`matched DN: dc=lab,dc=test`** is the deepest part of the name the server found, which shows where the path broke.
- Alex is only an `inetOrgPerson`: an entry in the directory, with a name and a surname, that a Linux machine would not see as a user, since it has no `posixAccount`.

## Searching

A search has a **base**, a **scope** and a **filter**, and asks for attributes. The scope says how far below the base to look: **`base`** the base entry alone, **`one`** its children, and **`sub`**, the default, the base and everything under it. `dn` alone as the attribute asks for no attributes, only the names:

```console runnable node=1
$ ldapsearch -x -LLL -H ldap://localhost -b dc=lab,dc=test -s base dn
dn: dc=lab,dc=test

$ ldapsearch -x -LLL -H ldap://localhost -b dc=lab,dc=test -s one dn
dn: ou=groups,dc=lab,dc=test

dn: ou=people,dc=lab,dc=test

$ ldapsearch -x -LLL -H ldap://localhost -b dc=lab,dc=test -s sub dn
dn: dc=lab,dc=test

dn: ou=people,dc=lab,dc=test

dn: ou=groups,dc=lab,dc=test

dn: uid=kim,ou=people,dc=lab,dc=test

dn: cn=team,ou=groups,dc=lab,dc=test

dn: cn=helpdesk,ou=groups,dc=lab,dc=test

dn: uid=alex,ou=people,dc=lab,dc=test
```

A **filter** is RFC 4515's text in parentheses, after the options. `(uid=kim)` matches entries whose `uid` is `kim`; with no attributes named, every attribute the client may read comes back:

```console runnable node=1
$ ldapsearch -x -LLL -H ldap://localhost -b ou=people,dc=lab,dc=test '(uid=kim)'
dn: uid=kim,ou=people,dc=lab,dc=test
objectClass: inetOrgPerson
objectClass: posixAccount
objectClass: shadowAccount
uid: kim
cn: Kim Lee
sn: Lee
givenName: Kim
mail: kim@lab.test
uidNumber: 10001
gidNumber: 10000
homeDirectory: /home/kim
loginShell: /bin/bash
```

Every attribute the file gave is there except `userPassword`: this server's rules let an anonymous client use a password to log in, and not read it. Filters combine, with the operator first and its filters after:

```console runnable node=1
$ ldapsearch -x -LLL -H ldap://localhost -b dc=lab,dc=test '(&(objectClass=posixAccount)(uidNumber>=10000))' uid uidNumber
dn: uid=kim,ou=people,dc=lab,dc=test
uid: kim
uidNumber: 10001

$ ldapsearch -x -LLL -H ldap://localhost -b dc=lab,dc=test '(|(cn=Kim*)(sn=Moss))' cn
dn: uid=kim,ou=people,dc=lab,dc=test
cn: Kim Lee

dn: uid=alex,ou=people,dc=lab,dc=test
cn: Alex Moss

$ ldapsearch -x -LLL -H ldap://localhost -b dc=lab,dc=test '(objectClass=posixGroup)' cn gidNumber memberUid
dn: cn=team,ou=groups,dc=lab,dc=test
cn: team
gidNumber: 10000
memberUid: kim
```

- **`(&(…)(…))`** matches entries that match every filter in it, **`(|(…)(…))`** any of them, and **`(!(…))`**, as in `(!(uid=kim))`, entries that do not match the filter in it.
- **`>=`** and **`<=`** compare by the attribute's `ORDERING` rule, an integer one for `uidNumber`; there is no `>` or `<`.
- **`cn=Kim*`** is a substring match, by `cn`'s `SUBSTR` rule; **`(uid=*)`** matches any entry that has a `uid` at all.
- The words after the filter are the attributes to return, and `dn:` always comes.

Names and values compare by the schema's rules, which for most attributes ignore case. A DN typed in capitals finds the same entry, and the filter `(cn=kim lee)` finds `Kim Lee`:

```console runnable node=1
$ ldapsearch -x -LLL -H ldap://localhost -b 'UID=KIM,OU=People,DC=Lab,DC=Test' -s base uid cn
dn: uid=kim,ou=people,dc=lab,dc=test
uid: kim
cn: Kim Lee

$ ldapsearch -x -LLL -H ldap://localhost -b dc=lab,dc=test '(cn=kim lee)' dn
dn: uid=kim,ou=people,dc=lab,dc=test
```

The server also keeps **operational attributes** on every entry, which it sets itself and returns only when asked, with **`+`**; `*` asks for every user attribute, and both together for everything:

```console runnable node=1
$ ldapsearch -x -LLL -H ldap://localhost -b uid=kim,ou=people,dc=lab,dc=test -s base +
dn: uid=kim,ou=people,dc=lab,dc=test
structuralObjectClass: inetOrgPerson
entryUUID: 34d63fd2-69fb-1041-90ea-b78a561bb290
creatorsName: cn=admin,dc=lab,dc=test
createTimestamp: 20261101044820Z
entryCSN: 20261101044820.535665Z#000000#000#000000
modifiersName: cn=admin,dc=lab,dc=test
modifyTimestamp: 20261101044820Z
entryDN: uid=kim,ou=people,dc=lab,dc=test
subschemaSubentry: cn=Subschema
hasSubordinates: FALSE
```

- **`structuralObjectClass`** is the entry's structural class, the end of its chain, which the server worked out: `inetOrgPerson`.
- **`entryUUID`** is a number that stays with the entry even if it is renamed; replication and SSSD use it.
- **`creatorsName`** and **`createTimestamp`**, **`modifiersName`** and **`modifyTimestamp`**: who made and last changed the entry, and when, in UTC. **`entryCSN`** is the change's sequence number, which replication compares.
- **`entryDN`** is the DN as an attribute, **`subschemaSubentry`** the schema that rules the entry, and **`hasSubordinates`** whether it has children.

The admin may read `userPassword`. It comes back with **two colons**, `userPassword::`, which means the value is in **base64**: LDIF writes a value that way when it is binary, or starts with a space, a colon or `<`, or ends with a space, and `ldapsearch` writes passwords so always. Decoded, it is the hash `slappasswd` made inside the here-document:

```console runnable node=1
$ ldapsearch -x -LLL -D cn=admin,dc=lab,dc=test -w secret -H ldap://localhost -b uid=kim,ou=people,dc=lab,dc=test -s base userPassword
dn: uid=kim,ou=people,dc=lab,dc=test
userPassword:: e1NTSEF9N1lqQU5pRXU3bm9NZmpFT3ZVNTRMc1BUbEd4YjA1Y3g=

$ ldapsearch -x -LLL -o ldif_wrap=no -D cn=admin,dc=lab,dc=test -w secret -H ldap://localhost -b uid=kim,ou=people,dc=lab,dc=test -s base userPassword | sed -n 's/^userPassword:: //p' | base64 -d; echo
{SSHA}7YjANiEu7noMfjEOvU54LsPTlGxb05cx
```

## LDIF's other rules

A **blank line** ends an entry, and one left out joins the next entry to this one. Two units, with nothing between them:

```console runnable node=1
$ printf 'dn: ou=rooms,dc=lab,dc=test\nobjectClass: organizationalUnit\nou: rooms\ndn: ou=printers,dc=lab,dc=test\nobjectClass: organizationalUnit\nou: printers\n' | ldapadd -x -D cn=admin,dc=lab,dc=test -w secret -H ldap://localhost
ldapadd: attributeDescription "dn": (possible missing newline after line 5, entry "ou=rooms,dc=lab,dc=test"?)
adding new entry "ou=rooms,dc=lab,dc=test"
ldap_add: Type or value exists (20)
	additional info: objectClass: value #0 provided more than once
```

- `ldapadd` reads one entry with a second `dn:` line in it, warns that a newline may be missing, naming the entry, and sends that entry with `objectClass: organizationalUnit` twice.
- **`Type or value exists (20)`**: an attribute may not hold the same value twice. Nothing was added.

A **space at the end of a line** is part of the value, and nothing on the screen shows it. The server keeps it, and gives it back in base64, since LDIF may not end a plain value with a space:

```console runnable node=1
$ printf 'dn: ou=rooms,dc=lab,dc=test\nobjectClass: organizationalUnit\nou: rooms\ndescription: meeting rooms \n' | ldapadd -x -D cn=admin,dc=lab,dc=test -w secret -H ldap://localhost
adding new entry "ou=rooms,dc=lab,dc=test"

$ ldapsearch -x -LLL -H ldap://localhost -b ou=rooms,dc=lab,dc=test -s base description
dn: ou=rooms,dc=lab,dc=test
description:: bWVldGluZyByb29tcyA=

$ { echo bWVldGluZyByb29tcyA= | base64 -d; echo; } | cat -A
meeting rooms $
```

`base64 -d` gives the value back, and **`cat -A`** marks the end of each line with `$`, which shows the space before it.

The rest of RFC 2849's rules:

- A line that starts with **`#`** is a comment, and LDIF files often start with **`version: 1`**.
- A line that starts with **one space** carries on the line before, without the space; `ldapsearch`'s folded schema lines were this. A long line written by hand may be folded the same way, and a continuation line without its space is read as an attribute line.
- **`attr:: base64`** gives a value in base64, and **`attr:< file:///path`** reads it from a file, which is how a `jpegPhoto` is loaded.
- A DN with a comma in a value escapes it: `cn=Lee\, Kim,ou=people,dc=lab,dc=test` is one RDN, `cn=Lee, Kim`. The server gives such a DN back as `cn=Lee\2C Kim`, with the comma's hex code, which is the same name.
- The **RDN's value** must be among the entry's attributes; the server adds it if the LDIF leaves it out.

## What else a directory holds

RFC 2307 maps every file NIS shared to LDAP: `posixAccount` and `shadowAccount` for `/etc/passwd` and `/etc/shadow`, `posixGroup` for `/etc/group`, and `ipHost`, `ipService`, `ipNetwork`, `nisNetgroup` and the automount maps for the rest. Most sites keep only users and groups in the directory, with hosts in DNS, but the classes are in the `nis` schema loaded here. A directory also holds an organization's address book, which mail clients search by `cn` and `mail`; its machines and printers; and what applications such as Samba, Postfix or a VPN look up, with schemas of their own.

## Leaving

```console runnable node=1
$ exit
logout
```

```mistakes
- **A space at the end of a value.** It is stored as part of the value and given to every program that reads it, and `ldapsearch` shows it back only as base64 after `::`. `cat -A` on the LDIF shows each line's end as `$`.
- **No blank line between two entries.** `ldapadd` joins them, and the server refuses the result with an error about the second entry's attributes, here `Type or value exists (20)`. One blank line ends every entry.
- **A child before its parent.** `No such object (32)` with a `matched DN` higher up: the file adds entries in order, so units go before the entries in them, and `ldapadd` stops at the first error unless it has `-c`.
- **An attribute the classes require, left out.** `Object class violation (65)` names it: `person` and its subclasses need `sn`, and `posixAccount` needs `uid`, `uidNumber`, `gidNumber` and `homeDirectory` too.
- **Two structural classes from different chains.** `person` with `account`, say, is refused with `invalid structural object class chain`; and an entry of auxiliary classes alone with `no structural object class provided`. One chain, and auxiliary classes added to it.
- **A clear-text `userPassword`.** It is stored as typed and read back by anyone the access rules let read it; give the server `slappasswd`'s `{SSHA}` hash, or set it with `ldappasswd`, and keep `-w` passwords out of scripts, where `-W` asks and `-y` reads a file.
- **A folded line whose next line lost its leading space.** The continuation is read as an attribute line of its own, and the entry fails to parse; fold with one space, or not at all.
- **UIDs and GIDs that collide with local ones.** `learner` is 1000 on every lab machine; a directory user with 1000 owns `learner`'s files on every machine that reads the directory. Give the directory its own range, here 10000 and up.
```

```quiz
id: lc-rdn
question: "In the DN `uid=kim,ou=people,dc=lab,dc=test`, which is the entry's RDN, and which is its parent?"
options:
  - text: "RDN `uid=kim`; parent `ou=people,dc=lab,dc=test`"
    correct: true
  - "RDN `dc=test`; parent `dc=lab`"
  - "RDN `uid=kim,ou=people`; parent `dc=lab,dc=test`"
  - "RDN `kim`; parent `people`"
explain: "A DN is read from the entry up: its own RDN first, an attribute and one of its values, and its parent's DN after the first comma."
```

```quiz
id: lc-dc
question: "A company's directory takes its suffix from its DNS domain, `north.example.org`, as RFC 2247 does. What is the suffix?"
options:
  - text: "`dc=north,dc=example,dc=org`"
    correct: true
  - "`dc=north.example.org`"
  - "`o=north,dc=example.org`"
  - "`dc=org,dc=example,dc=north`"
explain: "Each DNS label becomes a `dc` RDN, in the same order as the domain name: the most specific first, like the rest of a DN."
```

```quiz
id: lc-auxiliary
question: "An LDIF entry has `objectClass: posixAccount` and `objectClass: shadowAccount`, and no other class. What does the server answer?"
options:
  - text: "`Object class violation (65)`, `no structural object class provided`"
    correct: true
  - "Success, since `posixAccount` holds every field of a Linux account"
  - "`No such object (32)`"
  - "`Undefined attribute type (17)`"
explain: "Both classes are auxiliary: they add attributes to an entry, which must still be something, a structural class such as `inetOrgPerson` or `account`."
```

```quiz
id: lc-must
question: "Which attributes must every `posixAccount` have?"
options:
  - text: "`cn`, `uid`, `uidNumber`, `gidNumber` and `homeDirectory`"
    correct: true
  - "`uid`, `uidNumber`, `loginShell` and `userPassword`"
  - "`cn` and `sn`"
  - "`uid` alone"
explain: "Its schema line says `MUST ( cn $ uid $ uidNumber $ gidNumber $ homeDirectory )`; `loginShell`, `gecos` and `userPassword` are among the `MAY` ones."
```

```quiz
id: lc-base64
question: "`ldapsearch` prints `description:: bWVldGluZyByb29tcyA=` for an entry. What does the double colon mean?"
options:
  - text: "The value is in base64, since as text it could not be written plainly in LDIF"
    correct: true
  - "The attribute holds two values"
  - "The value is encrypted with the server's key"
  - "The attribute is operational"
explain: "LDIF writes a value in base64 when it is binary, starts with a space, `:` or `<`, or ends with a space, as `meeting rooms ` does."
```

```quiz
id: lc-scope
question: "The tree has `dc=lab,dc=test`, two units under it, and three people under `ou=people`. How many entries does `ldapsearch -x -LLL -b dc=lab,dc=test -s one dn` return?"
options:
  - text: "2"
    correct: true
  - "1"
  - "3"
  - "6"
explain: "`-s one` returns the base's children only: the two units, not the base itself and not the people below `ou=people`. `-s sub` would return all six."
```

```quiz
id: lc-matched
question: "`ldapadd` answers `No such object (32)` with `matched DN: dc=lab,dc=test` for `uid=alex,ou=staff,dc=lab,dc=test`. What is wrong?"
options:
  - text: "`ou=staff,dc=lab,dc=test` does not exist, so the entry has no parent"
    correct: true
  - "`uid=alex` already exists somewhere else"
  - "`dc=lab,dc=test` is not this server's suffix"
  - "The admin may not write under `dc=lab,dc=test`"
explain: "The matched DN is the deepest part of the name the server found; the RDN after it, `ou=staff`, is the missing parent."
```

```quiz
id: lc-groups
question: "Which group's members does a Linux machine read as a group's members, through RFC 2307?"
options:
  - text: "A `posixGroup`'s `memberUid` values, login names"
    correct: true
  - "A `groupOfNames`'s `member` values, DNs"
  - "Both, the same way"
  - "Neither: Linux reads groups only from `/etc/group`"
explain: "`posixGroup` is `/etc/group` in LDAP: a `cn`, a `gidNumber` and `memberUid` names. `groupOfNames` holds DNs, for the directory's own access rules and applications."
```

```task
id: lc-person
title: Jo's account
goal: |
  The directory on `lab1` has `ou=people` and `ou=groups` under `dc=lab,dc=test`, as this lesson built them, with Kim, Alex and Sam in it, and the admin `cn=admin,dc=lab,dc=test` has the password `secret`. Add Jo Park to `ou=people` as an account a Linux machine can use: login `jo`, UID 10004, primary group 10000, home `/home/jo`, shell `/bin/bash`, and the password `Jo-dir-26`, stored as a `{SSHA}` hash.
setup: |
  lab stop
  lab run /usr/local/lib/lab/ldap-lab >/dev/null 2>&1
hints:
  - 'An `inetOrgPerson` that is also a `posixAccount` and a `shadowAccount`, with `uid: jo` in its DN; `inetOrgPerson` needs `cn` and `sn`.'
  - '`slappasswd -s Jo-dir-26` prints the hash for the `userPassword` line.'
  - '`ldapadd -x -D cn=admin,dc=lab,dc=test -w secret -H ldap://localhost -f FILE` adds it.'
checks:
  - name: jo logs in to the directory with Jo-dir-26
    run: |
      lab run 'ldapwhoami -x -H ldap://localhost -D uid=jo,ou=people,dc=lab,dc=test -w Jo-dir-26'
    expect: "dn:uid=jo,ou=people,dc=lab,dc=test"
  - name: jo is a posixAccount with the UID, group, home and shell asked for
    run: |
      lab run 'ldapsearch -x -LLL -H ldap://localhost -b ou=people,dc=lab,dc=test "(&(uid=jo)(objectClass=posixAccount)(uidNumber=10004)(gidNumber=10000)(homeDirectory=/home/jo)(loginShell=/bin/bash))" dn'
    expect: "dn: uid=jo,ou=people,dc=lab,dc=test"
  - name: the password is stored as an {SSHA} hash
    run: |
      lab run 'ldapsearch -x -LLL -o ldif_wrap=no -D cn=admin,dc=lab,dc=test -w secret -H ldap://localhost -b uid=jo,ou=people,dc=lab,dc=test -s base userPassword | sed -n "s/^userPassword:: //p" | base64 -d | cut -c1-6'
    expect: "{SSHA}"
solution: |
  lab run 'printf "%s\n" "dn: uid=jo,ou=people,dc=lab,dc=test" "objectClass: inetOrgPerson" "objectClass: posixAccount" "objectClass: shadowAccount" "uid: jo" "cn: Jo Park" "sn: Park" "uidNumber: 10004" "gidNumber: 10000" "homeDirectory: /home/jo" "loginShell: /bin/bash" "userPassword: $(slappasswd -s Jo-dir-26)" | ldapadd -x -D cn=admin,dc=lab,dc=test -w secret -H ldap://localhost'
```

```task
id: lc-fix
title: An LDIF file that does not load
goal: |
  `/tmp/projects.ldif` on `lab1` was written for this directory and does not load: it is meant to add a unit, `ou=projects`, a `groupOfNames` called `web` in it with Kim and Alex as members, and Rin Sato, whose surname is Sato, to `ou=people`. Find what is wrong with it, fix it, and add its three entries as the admin, `cn=admin,dc=lab,dc=test`, password `secret`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/ldap-lab; printf "%s\n" "# projects for the lab" "dn: cn=web,ou=projects,dc=lab,dc=test" "objectClass: groupOfNames" "cn: web" "member: uid=kim,ou=people,dc=lab,dc=test" "member: uid=alex,ou=people,dc=lab,dc=test" "" "dn: ou=projects,dc=lab,dc=test" "objectClass: organizationalUnit" "ou: projects" "dn: uid=rin,ou=people,dc=lab,dc=test" "objectClass: inetOrgPerson" "uid: rin" "cn: Rin Sato" "mail: rin@lab.test" > /tmp/projects.ldif; chown learner: /tmp/projects.ldif' >/dev/null 2>&1
hints:
  - 'Run `ldapadd -x -D cn=admin,dc=lab,dc=test -w secret -H ldap://localhost -f /tmp/projects.ldif` and read each error: the result code, `matched DN` and `additional info`.'
  - 'Entries load in order, a blank line ends each one, and `inetOrgPerson` needs `sn`.'
  - '`ldapadd -c` carries on past an entry that is already there.'
checks:
  - name: ou=projects, web and rin are all there
    run: |
      lab run 'ldapsearch -x -LLL -H ldap://localhost -b dc=lab,dc=test "(|(ou=projects)(cn=web)(uid=rin))" dn | grep -c "^dn:"'
    expect: "3"
  - name: web is in ou=projects, with Kim and Alex
    run: |
      lab run 'ldapsearch -x -LLL -H ldap://localhost -b cn=web,ou=projects,dc=lab,dc=test -s base member | grep -c -e "^member: uid=kim,ou=people,dc=lab,dc=test$" -e "^member: uid=alex,ou=people,dc=lab,dc=test$"'
    expect: "2"
  - name: rin's surname is Sato
    run: |
      lab run 'ldapsearch -x -LLL -H ldap://localhost -b uid=rin,ou=people,dc=lab,dc=test -s base sn | sed -n "s/^sn: //p"'
    expect: "Sato"
solution: |
  lab run 'printf "%s\n" "dn: ou=projects,dc=lab,dc=test" "objectClass: organizationalUnit" "ou: projects" "" "dn: cn=web,ou=projects,dc=lab,dc=test" "objectClass: groupOfNames" "cn: web" "member: uid=kim,ou=people,dc=lab,dc=test" "member: uid=alex,ou=people,dc=lab,dc=test" "" "dn: uid=rin,ou=people,dc=lab,dc=test" "objectClass: inetOrgPerson" "uid: rin" "cn: Rin Sato" "sn: Sato" "mail: rin@lab.test" | ldapadd -c -x -D cn=admin,dc=lab,dc=test -w secret -H ldap://localhost'
```

```task
id: lc-hosts
title: The lab's machines in the directory
goal: |
  Put the lab's two machines in the directory on `lab1`, as RFC 2307 does: a unit `ou=hosts` under `dc=lab,dc=test`, and in it `cn=lab1` with the address `10.200.1.2` and `cn=lab2` with `10.200.2.2`, each a `device` with the auxiliary class `ipHost`. The admin is `cn=admin,dc=lab,dc=test`, password `secret`.
setup: |
  lab stop
  lab run /usr/local/lib/lab/ldap-lab >/dev/null 2>&1
hints:
  - '`device` is structural and needs `cn`; `ipHost` adds `ipHostNumber`, which it needs too.'
  - 'The unit goes first in the file, and a blank line ends each entry.'
  - '`ldapsearch -x -LLL -o ldif_wrap=no -H ldap://localhost -b cn=Subschema -s base objectClasses | grep "NAME .ipHost"` shows the class.'
checks:
  - name: lab1 is a device and an ipHost at 10.200.1.2
    run: |
      lab run 'ldapsearch -x -LLL -H ldap://localhost -b ou=hosts,dc=lab,dc=test "(&(cn=lab1)(objectClass=device)(objectClass=ipHost)(ipHostNumber=10.200.1.2))" dn'
    expect: "dn: cn=lab1,ou=hosts,dc=lab,dc=test"
  - name: lab2 is a device and an ipHost at 10.200.2.2
    run: |
      lab run 'ldapsearch -x -LLL -H ldap://localhost -b ou=hosts,dc=lab,dc=test "(&(cn=lab2)(objectClass=device)(objectClass=ipHost)(ipHostNumber=10.200.2.2))" dn'
    expect: "dn: cn=lab2,ou=hosts,dc=lab,dc=test"
  - name: ou=hosts holds the two machines and nothing else
    run: |
      lab run 'ldapsearch -x -LLL -H ldap://localhost -b ou=hosts,dc=lab,dc=test -s one dn | grep -c "^dn:"'
    expect: "2"
solution: |
  lab run 'printf "%s\n" "dn: ou=hosts,dc=lab,dc=test" "objectClass: organizationalUnit" "ou: hosts" "" "dn: cn=lab1,ou=hosts,dc=lab,dc=test" "objectClass: device" "objectClass: ipHost" "cn: lab1" "ipHostNumber: 10.200.1.2" "" "dn: cn=lab2,ou=hosts,dc=lab,dc=test" "objectClass: device" "objectClass: ipHost" "cn: lab2" "ipHostNumber: 10.200.2.2" | ldapadd -x -D cn=admin,dc=lab,dc=test -w secret -H ldap://localhost'
```
