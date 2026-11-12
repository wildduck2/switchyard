---
id: an-ldap-server
title: "An LDAP server"
summary: "OpenLDAP's `slapd` from the inside: the files and ports it uses, its configuration as a directory of its own, `cn=config`, read and changed over `ldapi:///` as root, the database's suffix, admin and indexes, the log level and the log it writes, a schema added, access control rules read and one inserted, the admin's password changed, and the database dumped with `slapcat`, loaded with `slapadd` and indexed with `slapindex` while `slapd` is stopped."
minutes: 60
objectives:
  - Find `slapd`'s settings, its database files in `/var/lib/ldap/`, its listeners and the user it runs as
  - Read and change `slapd-config`, the `cn=config` tree, as root over `ldapi:///`, and check it with `slaptest`
  - Set `slapd`'s log level, and read what it logs
  - Add a schema, and use its classes and attributes
  - Read `olcAccess` rules, say who gets which access, and insert a rule at a place in the list
  - Change the admin's password, add an index, and back up and restore the database with `slapcat`, `slapadd` and `slapindex`
sources:
  - title: "LPI 210.4: Configuring an OpenLDAP server"
    url: https://wiki.lpi.org/wiki/LPIC-2_Objectives_V4.5#210.4_Configuring_an_OpenLDAP_server_.28weight:_4.29
  - title: "OpenLDAP Administrator's Guide: Configuring slapd"
    url: https://www.openldap.org/doc/admin26/slapdconf2.html
  - title: "OpenLDAP Administrator's Guide: Access Control"
    url: https://www.openldap.org/doc/admin26/access-control.html
  - title: "OpenLDAP Administrator's Guide: Maintenance"
    url: https://www.openldap.org/doc/admin26/maintenance.html
  - title: "slapd-config(5)"
    url: https://manpages.ubuntu.com/manpages/resolute/man5/slapd-config.5.html
  - title: "slapd.access(5)"
    url: https://manpages.ubuntu.com/manpages/resolute/man5/slapd.access.5.html
  - title: "slapd-mdb(5)"
    url: https://manpages.ubuntu.com/manpages/resolute/man5/slapd-mdb.5.html
  - title: "slapcat(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/slapcat.8.html
  - title: "slapadd(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/slapadd.8.html
  - title: "slapindex(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/slapindex.8.html
resources:
  - title: "slapd(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/slapd.8.html
    kind: reference
    note: "`-h` and its `ldap:///`, `ldaps:///` and `ldapi:///` URLs, `-u` and `-g`, `-F` for `slapd.d`, and `-d` for debugging in the foreground."
  - title: "slaptest(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/slaptest.8.html
    kind: reference
    note: "Checking a configuration, and turning an old `slapd.conf` into a `slapd.d` with `-f` and `-F`."
  - title: "slapd.conf(5)"
    url: https://manpages.ubuntu.com/manpages/resolute/man5/slapd.conf.5.html
    kind: reference
    note: "The old single-file configuration, which many guides still show: `include`, `database`, `suffix`, `rootdn`, `rootpw`, `index` and `access to`."
  - title: "OpenLDAP Administrator's Guide: Schema Specification"
    url: https://www.openldap.org/doc/admin26/schema.html
    kind: docs
    note: "Writing a schema of a site's own, with OIDs from a branch the site owns."
---

## slapd and its files

*LDAP concepts* built a tree by hand. Every lesson after it starts from the same tree, made by `ldap-lab`, a script the lab machine has: on `lab1`, it starts `slapd` and adds `ou=people` with `kim`, `alex` and `sam`, each a `posixAccount` with a password, and `ou=groups` with `team`, `ops` and `helpdesk`, as in the figure in that lesson. On node 1:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/ldap-lab

$ ldapsearch -x -LLL -H ldap://localhost -b dc=lab,dc=test '(objectClass=posixAccount)' uid uidNumber
dn: uid=kim,ou=people,dc=lab,dc=test
uid: kim
uidNumber: 10001

dn: uid=alex,ou=people,dc=lab,dc=test
uid: alex
uidNumber: 10002

dn: uid=sam,ou=people,dc=lab,dc=test
uid: sam
uidNumber: 10003
```

Ubuntu's package starts `slapd` with the settings in `/etc/default/slapd`. Read the ones that are set, and how `slapd` is running:

```console runnable node=1
$ grep -v '^#' /etc/default/slapd | grep .
SLAPD_CONF=
SLAPD_USER="openldap"
SLAPD_GROUP="openldap"
SLAPD_PIDFILE=
SLAPD_SERVICES="ldap:/// ldapi:///"
SLAPD_SENTINEL_FILE=/etc/ldap/noslapd
SLAPD_OPTIONS=""

$ ps -o user,args -C slapd
USER     COMMAND
openldap /usr/sbin/slapd -d0 -h ldap:/// ldapi:/// -u openldap -g openldap

$ sudo ss -ltnp 'sport = 389'
State           Recv-Q          Send-Q                   Local Address:Port                   Peer Address:Port         Process
LISTEN          0               2048                           0.0.0.0:389                         0.0.0.0:*             users:(("slapd",pid=123,fd=7))
LISTEN          0               2048                              [::]:389                            [::]:*             users:(("slapd",pid=123,fd=8))
```

- **`SLAPD_CONF=`**, empty, gives `slapd` neither `-f` nor `-F`, so it reads its default, **`/etc/ldap/slapd.d`**, the configuration as a directory, and not the old single file `/etc/ldap/slapd.conf`.
- **`SLAPD_USER`** and **`SLAPD_GROUP`**, `openldap`: `slapd` starts as root, to bind its ports and read its files, and then becomes this user, as `ps` shows.
- **`SLAPD_SERVICES`** is the list `slapd -h` gets, the URLs it listens on: **`ldap:///`**, port 389 on every address, and **`ldapi:///`**, a Unix socket for clients on the same machine. `ldaps:///` would add 636.
- **`SLAPD_OPTIONS`** is added to the command line, and is empty. `SLAPD_PIDFILE` and `SLAPD_SENTINEL_FILE` are for the old init script: the systemd unit that starts `slapd` reads the other five, and runs it with **`-d0`**, in the foreground, where systemd watches it, at debug level 0, which prints nothing. What `slapd` logs goes to syslog.
- `ss` shows `slapd` listening on port 389, on every IPv4 and IPv6 address.

The configuration and the data are each a directory of files:

```console runnable node=1
$ sudo ls -l /etc/ldap/slapd.d /etc/ldap/slapd.d/cn=config
/etc/ldap/slapd.d:
total 8
drwxr-x--- 3 openldap openldap 4096 Nov  1 02:32 'cn=config'
-rw------- 1 openldap openldap  478 Nov  1 02:32 'cn=config.ldif'

'/etc/ldap/slapd.d/cn=config':
total 24
-rw------- 1 openldap openldap  454 Nov  1 02:32 'cn=module{0}.ldif'
drwxr-x--- 2 openldap openldap 4096 Nov  1 02:32 'cn=schema'
-rw------- 1 openldap openldap  396 Nov  1 02:32 'cn=schema.ldif'
-rw------- 1 openldap openldap  657 Nov  1 02:32 'olcDatabase={-1}frontend.ldif'
-rw------- 1 openldap openldap  543 Nov  1 02:32 'olcDatabase={0}config.ldif'
-rw------- 1 openldap openldap  948 Nov  1 02:32 'olcDatabase={1}mdb.ldif'

$ sudo head -n 2 /etc/ldap/slapd.d/cn=config.ldif
# AUTO-GENERATED FILE - DO NOT EDIT!! Use ldapmodify.
# CRC32 9d597bda

$ sudo ls -l /var/lib/ldap
total 140
-rw------- 1 openldap openldap 131072 Nov  1 04:53 data.mdb
-rw------- 1 openldap openldap   8256 Nov  1 04:53 lock.mdb
```

- **`slapd.d`** holds one LDIF file per configuration entry, in folders named after their DNs. The first line of each says not to edit it: each file carries a CRC32 checksum, and `slapd` changes them itself when its configuration is changed over LDAP, without a restart. That is the point of **`slapd-config`**, also called **OLC**, on-line configuration, which replaced `slapd.conf`, a file read once at start.
- **`/var/lib/ldap`** holds the database: **`data.mdb`**, the entries and indexes in an LMDB file, and **`lock.mdb`**, its readers' table. Both belong to `openldap`, as they must: `slapd` runs as that user.

## cn=config

The configuration is read and changed as a directory tree whose top is **`cn=config`**. Root may do anything there, when it connects over the Unix socket and logs in with **SASL EXTERNAL**, which tells the server who the client is from the socket itself: the server sees the client's UID and GID, and makes a DN of them. `ldapwhoami` shows it, as `learner` and as root:

```console runnable node=1
$ ldapwhoami -Q -Y EXTERNAL -H ldapi:///
dn:gidNumber=1000+uidNumber=1000,cn=peercred,cn=external,cn=auth

$ sudo ldapwhoami -Q -Y EXTERNAL -H ldapi:///
dn:gidNumber=0+uidNumber=0,cn=peercred,cn=external,cn=auth
```

- **`-Y EXTERNAL`** picks the SASL mechanism, and **`-Q`** keeps SASL's own messages quiet.
- **`gidNumber=0+uidNumber=0,cn=peercred,cn=external,cn=auth`** is root. Its RDN has two attributes joined by `+`, a **multi-valued RDN**. The configuration's access rules give this DN `manage`, everything, and give `learner`'s DN nothing.

The entries right under `cn=config`:

```console runnable node=1
$ sudo ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b cn=config -s one dn
dn: cn=module{0},cn=config

dn: cn=schema,cn=config

dn: olcDatabase={-1}frontend,cn=config

dn: olcDatabase={0}config,cn=config

dn: olcDatabase={1}mdb,cn=config

$ sudo ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b cn=config -s base
dn: cn=config
objectClass: olcGlobal
cn: config
olcArgsFile: /var/run/slapd/slapd.args
olcLogLevel: none
olcPidFile: /var/run/slapd/slapd.pid
olcToolThreads: 1
```

- **`cn=module{0}`** loads modules, **`cn=schema`** holds the schemas, and each **`olcDatabase`** entry is a database. The number in braces is the entry's order, which `slapd` keeps: values and entries in `cn=config` that must be in order carry an `{N}` prefix.
- **`{-1}frontend`** holds the settings and rules every database inherits; **`{0}config`** is the configuration's own database, `cn=config`; **`{1}mdb`** is `dc=lab,dc=test`, kept in LMDB.
- `cn=config` itself holds the global settings: **`olcArgsFile`** and **`olcPidFile`**, where `slapd` writes its arguments and PID; **`olcLogLevel`**, here `none`; and **`olcToolThreads`**, the threads `slapadd` and `slapindex` use.

Every setting is an attribute that starts with **`olc`**, and the man page `slapd-config(5)` names each one. The database's own entry is the one an administrator reads most:

```console runnable node=1
$ sudo ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b 'olcDatabase={1}mdb,cn=config'
dn: olcDatabase={1}mdb,cn=config
objectClass: olcDatabaseConfig
objectClass: olcMdbConfig
olcDatabase: {1}mdb
olcDbDirectory: /var/lib/ldap
olcSuffix: dc=lab,dc=test
olcAccess: {0}to attrs=userPassword by self write by anonymous auth by * none
olcAccess: {1}to attrs=shadowLastChange by self write by * read
olcAccess: {2}to * by * read
olcLastMod: TRUE
olcRootDN: cn=admin,dc=lab,dc=test
olcRootPW: {SSHA}FcCFrknz6kzTvb9GFVY+fHXfFQV38KgG
olcDbCheckpoint: 512 30
olcDbIndex: objectClass eq
olcDbIndex: cn,uid eq
olcDbIndex: uidNumber,gidNumber eq
olcDbIndex: member,memberUid eq
olcDbMaxSize: 1073741824
```

- **`olcDbDirectory`** is `/var/lib/ldap`, and **`olcSuffix`** the tree it holds.
- **`olcRootDN`** and **`olcRootPW`** are the database's **root DN** and its password: `cn=admin,dc=lab,dc=test`, the admin the lessons bind as, which no access rule limits, and which need not be an entry in the tree at all.
- **`olcAccess`** is the access control list, read below.
- **`olcDbIndex`** lists the attributes indexed, and how: `eq` for equality. A search on an attribute without an index still works, by reading every entry.
- **`olcDbMaxSize`**, 1 GiB, is the most the LMDB file may grow to; **`olcDbCheckpoint: 512 30`** writes the database's changes to disk every 512 KB or 30 minutes; **`olcLastMod`** keeps the operational timestamps.

**`slaptest`** checks the configuration without starting the server, which is worth doing after any change that could stop it from starting:

```console runnable node=1
$ sudo slaptest -u -F /etc/ldap/slapd.d
config file testing succeeded
```

`-u` leaves the database closed. `slaptest -f slapd.conf -F slapd.d` also turns an old `slapd.conf` into a `slapd.d`, which is how a server moves from the single file, where `include`, `database mdb`, `suffix`, `rootdn`, `rootpw`, `index` and `access to` lines say the same things as the `olc` attributes here.

## The log level

`slapd` logs to syslog, which in the lab machine is the journal, at the level in `olcLogLevel`. A change to `cn=config` is an LDAP change, made with **`ldapmodify`**: an LDIF that names the entry, says **`changetype: modify`**, and gives the operation, here **`replace`**, and the new value. *LDAP clients* covers `ldapmodify` in full:

```console runnable node=1
$ sudo ldapmodify -Q -Y EXTERNAL -H ldapi:/// <<'EOF'
> dn: cn=config
> changetype: modify
> replace: olcLogLevel
> olcLogLevel: stats
> EOF
modifying entry "cn=config"

$ ldapsearch -x -LLL -H ldap://localhost -b dc=lab,dc=test '(uid=kim)' cn
dn: uid=kim,ou=people,dc=lab,dc=test
cn: Kim Lee

$ ldapwhoami -x -H ldap://localhost -D uid=kim,ou=people,dc=lab,dc=test -w Kim-dir-26
dn:uid=kim,ou=people,dc=lab,dc=test

$ sudo journalctl -u slapd --no-pager -n 17 -o cat
conn=1010 fd=13 ACCEPT from IP=[::1]:58728 (IP=[::]:389)
conn=1010 op=0 BIND dn="" method=128
conn=1010 op=0 RESULT tag=97 err=0 qtime=0.000005 etime=0.000030 text=
conn=1010 op=1 SRCH base="dc=lab,dc=test" scope=2 deref=0 filter="(uid=kim)"
conn=1010 op=1 SRCH attr=cn
conn=1010 op=1 SEARCH RESULT tag=101 err=0 qtime=0.000009 etime=0.000423 nentries=1 text=
conn=1010 op=2 UNBIND
conn=1010 fd=13 closed
conn=1011 fd=13 ACCEPT from IP=[::1]:58740 (IP=[::]:389)
conn=1011 op=0 BIND dn="uid=kim,ou=people,dc=lab,dc=test" method=128
conn=1011 op=0 BIND dn="uid=kim,ou=people,dc=lab,dc=test" mech=SIMPLE bind_ssf=0 ssf=0
conn=1011 op=0 RESULT tag=97 err=0 qtime=0.000005 etime=0.000072 text=
conn=1011 op=1 EXT oid=1.3.6.1.4.1.4203.1.11.3
conn=1011 op=1 WHOAMI
conn=1011 op=1 RESULT oid= err=0 qtime=0.000009 etime=0.000029 text=
conn=1011 op=2 UNBIND
conn=1011 fd=13 closed
```

**`stats`** logs each connection and operation, which is the level most servers run at. Each line starts with **`conn=`**, the connection's number, and **`op=`**, the operation's number in it:

- **`ACCEPT from IP=[::1]:…`** is a client connecting, from `localhost`'s IPv6 address and a port of its own, to the listener in parentheses; **`UNBIND`** is the client saying goodbye, and **`closed`** the connection going.
- **`BIND dn="" method=128`** is an anonymous simple bind, method 128 being simple. With a DN, the bind logs the DN, and then **`mech=SIMPLE`** and **`ssf=0`**, the strength of the connection's encryption in bits, none here.
- **`SRCH base=… scope=2 deref=0 filter=…`** is a search: scope 2 is `sub`, 1 `one`, 0 `base`; **`SRCH attr=`** the attributes asked for.
- **`RESULT tag=… err=0 … text=`** ends each operation, with LDAP's result code in `err`: `tag=97` is a bind's result, and `SEARCH RESULT tag=101` a search's, with **`nentries`** the entries sent. **`qtime`** is how long the operation waited in a queue, and **`etime`** how long it took, in seconds.
- **`EXT oid=1.3.6.1.4.1.4203.1.11.3`** is an **extended operation**, here "who am I", which `ldapwhoami` sends.

The levels are words or numbers that add up, as `slapd -d '?'` lists:

```console runnable node=1
$ slapd -d '?'
Installed log subsystems:

	Any                            (-1, 0xffffffff)
	Trace                          (1, 0x1)
	Packets                        (2, 0x2)
	Args                           (4, 0x4)
	Conns                          (8, 0x8)
	BER                            (16, 0x10)
	Filter                         (32, 0x20)
	Config                         (64, 0x40)
	ACL                            (128, 0x80)
	Stats                          (256, 0x100)
	Stats2                         (512, 0x200)
	Shell                          (1024, 0x400)
	Parse                          (2048, 0x800)
	Sync                           (16384, 0x4000)
	None                           (32768, 0x8000)

NOTE: custom log subsystems may be later installed by specific code
```

`stats` is 256; `any` is every level, `none` only what `slapd` must always log; `-d` runs `slapd` in the foreground at a debug level, which is how a server that will not start is often read.

## Schemas

The schemas loaded are entries in `cn=schema,cn=config`, and the files they came from are in `/etc/ldap/schema`, each as a `.schema`, the old format for `slapd.conf`'s `include`, and a `.ldif` that can be added to `cn=config`:

```console runnable node=1
$ sudo ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b cn=schema,cn=config -s one dn
dn: cn={0}core,cn=schema,cn=config

dn: cn={1}cosine,cn=schema,cn=config

dn: cn={2}nis,cn=schema,cn=config

dn: cn={3}inetorgperson,cn=schema,cn=config

$ ls /etc/ldap/schema
README             corba.schema  cosine.schema  duaconf.schema      inetorgperson.schema  misc.schema       namedobject.schema  openldap.schema
collective.ldif    core.ldif     dsee.ldif      dyngroup.ldif       java.ldif             msuser.ldif       nis.ldif            pmi.ldif
collective.schema  core.schema   dsee.schema    dyngroup.schema     java.schema           msuser.schema     nis.schema          pmi.schema
corba.ldif         cosine.ldif   duaconf.ldif   inetorgperson.ldif  misc.ldif             namedobject.ldif  openldap.ldif
```

A mail alias for `kim`, in `mailLocalAddress`, which Postfix can look up, is an attribute of the `misc` schema, with its class, `inetLocalMailRecipient`. That schema is not loaded, and the server knows neither:

```console runnable node=1
$ printf 'dn: uid=kim,ou=people,dc=lab,dc=test\nchangetype: modify\nadd: objectClass\nobjectClass: inetLocalMailRecipient\n-\nadd: mailLocalAddress\nmailLocalAddress: k.lee@lab.test\n' > /tmp/alias.ldif

$ ldapmodify -x -D cn=admin,dc=lab,dc=test -w secret -H ldap://localhost -f /tmp/alias.ldif
modifying entry "uid=kim,ou=people,dc=lab,dc=test"
ldap_modify: Invalid syntax (21)
	additional info: objectClass: value #0 invalid per syntax
```

**`Invalid syntax (21)`**, `objectClass: value #0 invalid per syntax`: a class the schema does not have is not a valid value of `objectClass`. The schema's LDIF is an entry for `cn=schema,cn=config`, with its attribute types and object classes as `olcAttributeTypes` and `olcObjectClasses` values. Add it, and the change works:

```console runnable node=1
$ grep -v '^#' /etc/ldap/schema/misc.ldif | head -n 8
dn: cn=misc,cn=schema,cn=config
objectClass: olcSchemaConfig
cn: misc
olcAttributeTypes: {0}( 2.16.840.1.113730.3.1.13 NAME 'mailLocalAddress' DESC
 'RFC822 email address of this recipient' EQUALITY caseIgnoreIA5Match SYNTAX 1
 .3.6.1.4.1.1466.115.121.1.26{256} )
olcAttributeTypes: {1}( 2.16.840.1.113730.3.1.18 NAME 'mailHost' DESC 'FQDN of
  the SMTP/MTA of this recipient' EQUALITY caseIgnoreIA5Match SYNTAX 1.3.6.1.4

$ sudo ldapadd -Q -Y EXTERNAL -H ldapi:/// -f /etc/ldap/schema/misc.ldif
adding new entry "cn=misc,cn=schema,cn=config"

$ ldapmodify -x -D cn=admin,dc=lab,dc=test -w secret -H ldap://localhost -f /tmp/alias.ldif
modifying entry "uid=kim,ou=people,dc=lab,dc=test"

$ ldapsearch -x -LLL -H ldap://localhost -b dc=lab,dc=test '(mailLocalAddress=k.lee@lab.test)' uid mailLocalAddress
dn: uid=kim,ou=people,dc=lab,dc=test
uid: kim
mailLocalAddress: k.lee@lab.test
```

- The new schema is **`cn={4}misc`**: `slapd` numbered it after the four there.
- A schema can be added while the server runs, and depends on the ones before it: `misc` uses attributes from `core`. Removing one is much harder, and an attribute some entry uses cannot go.
- A site's own attributes and classes need OIDs from a branch the site owns, which IANA gives any organization that asks, as a Private Enterprise Number.

## Access control

**`olcAccess`** values are rules, each `to WHAT by WHO ACCESS …`, tried in order:

```console runnable node=1
$ sudo ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b 'olcDatabase={1}mdb,cn=config' olcAccess
dn: olcDatabase={1}mdb,cn=config
olcAccess: {0}to attrs=userPassword by self write by anonymous auth by * none
olcAccess: {1}to attrs=shadowLastChange by self write by * read
olcAccess: {2}to * by * read

$ sudo ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b 'olcDatabase={-1}frontend,cn=config' olcAccess
dn: olcDatabase={-1}frontend,cn=config
olcAccess: {0}to * by dn.exact=gidNumber=0+uidNumber=0,cn=peercred,cn=external
 ,cn=auth manage by * break
olcAccess: {1}to dn.exact="" by * read
olcAccess: {2}to dn.base="cn=Subschema" by * read
```

- **WHAT** is the entries and attributes a rule covers: **`*`** everything, **`attrs=userPassword`** one attribute of any entry, **`dn.subtree="ou=people,dc=lab,dc=test"`** a part of the tree, or both together.
- **WHO** is whom each `by` clause covers: **`*`** anyone, **`anonymous`**, **`users`**, anyone who has bound, **`self`**, the entry's own DN, **`dn.exact="…"`**, one DN, or **`group.exact="…"`**, the members of a `groupOfNames`.
- **ACCESS** is a level, each including the ones before it: `none`, `disclose`, `auth`, `compare`, `search`, `read`, `write` and `manage`. **`auth`** lets a client use a value to bind and nothing else, which is what an anonymous client gets of `userPassword`.
- For an operation, `slapd` takes the **first** rule whose WHAT matches, and in it the **first** `by` clause whose WHO matches. A rule ends with an unwritten `by * none`, and when no rule matches, access is refused.
- The frontend's rules come **after** the database's. Root over `ldapi:///` gets `manage` only from the frontend's rule `{0}`, which this database's `{2}to * by * read` is reached before: root may read `dc=lab,dc=test`, and not write it. That is why the lessons write it as the admin.

`{2}` lets everyone read every attribute, and no one but the admin write. `kim` cannot change their own `mail`:

```console runnable node=1
$ printf 'dn: uid=kim,ou=people,dc=lab,dc=test\nchangetype: modify\nreplace: mail\nmail: kim.lee@lab.test\n' > /tmp/mail.ldif

$ ldapmodify -x -D uid=kim,ou=people,dc=lab,dc=test -w Kim-dir-26 -H ldap://localhost -f /tmp/mail.ldif
modifying entry "uid=kim,ou=people,dc=lab,dc=test"
ldap_modify: Insufficient access (50)
```

**`Insufficient access (50)`**. A rule that lets each person write their own `mail` and `telephoneNumber` must come before `{2}`. A value added with an `{N}` prefix goes in at that place, and the ones after it move down:

```console runnable node=1
$ sudo ldapmodify -Q -Y EXTERNAL -H ldapi:/// <<'EOF'
> dn: olcDatabase={1}mdb,cn=config
> changetype: modify
> add: olcAccess
> olcAccess: {2}to attrs=mail,telephoneNumber by self write by users read by * none
> EOF
modifying entry "olcDatabase={1}mdb,cn=config"

$ sudo ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b 'olcDatabase={1}mdb,cn=config' olcAccess
dn: olcDatabase={1}mdb,cn=config
olcAccess: {0}to attrs=userPassword by self write by anonymous auth by * none
olcAccess: {1}to attrs=shadowLastChange by self write by * read
olcAccess: {2}to attrs=mail,telephoneNumber by self write by users read by * n
 one
olcAccess: {3}to * by * read

$ ldapmodify -x -D uid=kim,ou=people,dc=lab,dc=test -w Kim-dir-26 -H ldap://localhost -f /tmp/mail.ldif
modifying entry "uid=kim,ou=people,dc=lab,dc=test"

$ ldapmodify -x -D uid=alex,ou=people,dc=lab,dc=test -w Alex-dir-26 -H ldap://localhost -f /tmp/mail.ldif
modifying entry "uid=kim,ou=people,dc=lab,dc=test"
ldap_modify: Insufficient access (50)

$ ldapsearch -x -LLL -H ldap://localhost -b dc=lab,dc=test '(uid=kim)' mail
dn: uid=kim,ou=people,dc=lab,dc=test

$ ldapsearch -x -LLL -D uid=alex,ou=people,dc=lab,dc=test -w Alex-dir-26 -H ldap://localhost -b dc=lab,dc=test '(uid=kim)' mail
dn: uid=kim,ou=people,dc=lab,dc=test
mail: kim.lee@lab.test
```

- The old `{2}` is now `{3}`.
- `kim` may write their own `mail`; `alex` may read it, as one of the `users`, and not write it.
- An anonymous search finds `kim`, and gets the entry without `mail`: a value the client may not read is left out, not refused.

## The admin's password

`olcRootPW` holds the admin's password, hashed. Change it to a hash of a new one, and the old one stops working at once:

```console runnable node=1
$ slappasswd -s Admin-dir-26 > /tmp/rootpw

$ printf 'dn: olcDatabase={1}mdb,cn=config\nchangetype: modify\nreplace: olcRootPW\nolcRootPW: %s\n' "$(cat /tmp/rootpw)" | sudo ldapmodify -Q -Y EXTERNAL -H ldapi:///
modifying entry "olcDatabase={1}mdb,cn=config"

$ ldapwhoami -x -H ldap://localhost -D cn=admin,dc=lab,dc=test -w secret
ldap_bind: Invalid credentials (49)

$ ldapwhoami -x -H ldap://localhost -D cn=admin,dc=lab,dc=test -w Admin-dir-26
dn:cn=admin,dc=lab,dc=test
```

**`Invalid credentials (49)`** is a wrong password, and also a DN that does not exist: the server does not tell them apart. Set it back, since the other lessons use `secret`:

```console runnable node=1
$ printf 'dn: olcDatabase={1}mdb,cn=config\nchangetype: modify\nreplace: olcRootPW\nolcRootPW: %s\n' "$(slappasswd -s secret)" | sudo ldapmodify -Q -Y EXTERNAL -H ldapi:///
modifying entry "olcDatabase={1}mdb,cn=config"
```

## Indexes

A search for `mail=…` reads every entry, since `mail` has no index. Added over `cn=config`, an index is built at once, by a task in the background:

```console runnable node=1
$ sudo ldapmodify -Q -Y EXTERNAL -H ldapi:/// <<'EOF'
> dn: olcDatabase={1}mdb,cn=config
> changetype: modify
> add: olcDbIndex
> olcDbIndex: mail eq
> olcDbIndex: sn eq,sub
> EOF
modifying entry "olcDatabase={1}mdb,cn=config"

$ sudo ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b 'olcDatabase={1}mdb,cn=config' olcDbIndex
dn: olcDatabase={1}mdb,cn=config
olcDbIndex: objectClass eq
olcDbIndex: cn,uid eq
olcDbIndex: uidNumber,gidNumber eq
olcDbIndex: member,memberUid eq
olcDbIndex: mail eq
olcDbIndex: sn eq,sub
```

- **`eq`** indexes for equality, `mail=kim@lab.test`; **`sub`** for substrings, `sn=Le*`; `pres` for presence, `mail=*`; `approx` for `~=`.
- Each index makes writes slower and the file bigger, so a server indexes what its clients search for. SSSD searches `uid`, `uidNumber`, `gidNumber`, `memberUid` and `objectClass`, all indexed here.
- A `slapd.conf` server, or entries loaded with `slapadd`, need **`slapindex`** to build an index, run with `slapd` stopped.

## Backing up and restoring

**`slapcat`** writes a database as LDIF, operational attributes and all; with LMDB it may run while `slapd` does. `-n 1` is the database numbered 1, `{1}mdb`, and `-n 0` would be `cn=config`, the other half of a full backup:

```console runnable node=1
$ sudo slapcat -n 1 -l /tmp/lab.ldif

$ grep -c '^dn:' /tmp/lab.ldif
9

$ sudo slapcat -n 1 -a '(uid=kim)'
dn: uid=kim,ou=people,dc=lab,dc=test
objectClass: inetOrgPerson
objectClass: posixAccount
objectClass: shadowAccount
objectClass: inetLocalMailRecipient
uid: kim
cn: Kim Lee
sn: Lee
givenName: Kim
uidNumber: 10001
gidNumber: 10000
homeDirectory: /home/kim
loginShell: /bin/bash
userPassword:: e1NTSEF9SWpkc1RnV0pyTUhTTm9JNlJNTTRQYmx2WmlYbjBxNGg=
structuralObjectClass: inetOrgPerson
entryUUID: feeb622a-69fb-1041-8f85-bdaa5eb3e998
creatorsName: cn=admin,dc=lab,dc=test
createTimestamp: 20261101045359Z
mailLocalAddress: k.lee@lab.test
mail: kim.lee@lab.test
entryCSN: 20261101045408.031925Z#000000#000#000000
modifiersName: uid=kim,ou=people,dc=lab,dc=test
modifyTimestamp: 20261101045408Z
```

`-a` takes a filter, and the dump shows what `ldapsearch` leaves out: the `userPassword` in base64, and every operational attribute, which `slapadd` writes back as they are, so restored entries keep their `entryUUID` and timestamps.

**`slapadd`** loads LDIF straight into the database files, far faster than `ldapadd`, and without checking access rules. It is for an empty database and a stopped `slapd`. Into this one, it fails at the first entry:

```console runnable node=1
$ sudo systemctl stop slapd

$ sudo -u openldap slapadd -n 1 -l /tmp/lab.ldif
mdb_id2entry_put: mdb_put failed: MDB_KEYEXIST: Key/data pair already exists(-30799) "dc=lab,dc=test"
=> mdb_tool_entry_put: id2entry_add failed: err=-30799
=> mdb_tool_entry_put: txn_aborted! MDB_KEYEXIST: Key/data pair already exists (-30799)
slapadd: could not add entry dn="dc=lab,dc=test" (line=1): txn_aborted! MDB_KEYEXIST: Key/data pair already exists (-30799)
Closing DB...
```

**`MDB_KEYEXIST`**: `dc=lab,dc=test` is there already. A restore starts from an empty database, and runs as `openldap`, so that the files `slapadd` makes belong to the user `slapd` runs as. Then **`slapindex`** rebuilds the indexes, here for `mail` alone, and `slapd` starts again:

```console runnable node=1
$ sudo rm /var/lib/ldap/data.mdb /var/lib/ldap/lock.mdb

$ sudo -u openldap slapadd -n 1 -l /tmp/lab.ldif
Closing DB...

$ sudo -u openldap slapindex -n 1 -v mail
indexing id=00000001
indexing id=00000002
indexing id=00000003
indexing id=00000004
indexing id=00000005
indexing id=00000006
indexing id=00000007
indexing id=00000008
indexing id=00000009

$ sudo ls -l /var/lib/ldap
total 156
-rw------- 1 openldap openldap 155648 Nov  1 04:54 data.mdb
-rw------- 1 openldap openldap   8256 Nov  1 04:54 lock.mdb

$ sudo systemctl start slapd

$ ldapsearch -x -LLL -H ldap://localhost -b dc=lab,dc=test '(mail=kim.lee@lab.test)' uid

$ ldapsearch -x -LLL -D uid=alex,ou=people,dc=lab,dc=test -w Alex-dir-26 -H ldap://localhost -b dc=lab,dc=test '(mail=kim.lee@lab.test)' uid
dn: uid=kim,ou=people,dc=lab,dc=test
uid: kim
```

- `slapadd` says only `Closing DB...` when it has loaded the file; `slapindex -v` names each entry it indexes, by its number in the database.
- Both files belong to `openldap`. Run as root, `slapadd` makes them root's, and `slapd` then fails to open the database, with `bi_db_open failed! (13)` in the journal, until `chown -R openldap:openldap /var/lib/ldap`.
- The anonymous search by `mail` finds nothing, and no error: the rule inserted in *Access control* gives anonymous clients no access to `mail`, and a filter on an attribute the client may not search matches no entry. Bound as `alex`, one of the `users`, the search finds `kim`.
- `kim`'s address is the one `kim` set before the backup: the restore is the directory as `slapcat` saw it, rules and all, since they live in `cn=config`, which was not touched.

## Leaving

```console runnable node=1
$ exit
logout
```

```mistakes
- **Editing a file in `slapd.d` by hand.** Each has a CRC32 checksum that `slapd` checks, and a file changed outside `slapd` is reported as damaged; change `cn=config` with `ldapmodify`, which also takes effect at once.
- **Writing the tree as root over `ldapi:///`.** Root's `manage` comes from the frontend's rule, which the database's own rules are reached before; with Ubuntu's rules, root may read the tree and not change it. Bind as the root DN, or give root a rule of its own at `{0}`.
- **A rule added at the end, after `to * by * read`.** `slapd` stops at the first rule whose WHAT matches, so a rule after a catch-all is never reached; insert it with an `{N}` prefix before the catch-all.
- **`by * none` forgotten, as if the last clause allowed the rest.** Every rule ends with an unwritten `by * none`: a WHO not named gets nothing from that rule, and no later rule is tried for it.
- **`slapadd` run as root.** The database files become root's, and `slapd`, running as `openldap`, cannot open them; run it with `sudo -u openldap`, or `chown -R openldap:openldap /var/lib/ldap` before starting `slapd`.
- **`slapadd` or `slapindex` while `slapd` runs.** They write the files directly and may corrupt them under a running server; stop `slapd` first. `slapcat` is the one tool LMDB lets run alongside it.
- **A backup of `-n 1` alone.** The database without its configuration lacks the schemas, indexes and access rules that went with it; back up `slapcat -n 0` too, and restore it first.
- **A cleartext `olcRootPW`, or the same password as a user's.** The root DN is limited by no rule; give it a `slappasswd` hash, a long password of its own, and bind as it only for administration.
```

```quiz
id: ls-olc
question: "Where does Ubuntu's `slapd` read its configuration, and how is it changed?"
options:
  - text: "From `/etc/ldap/slapd.d`, the `cn=config` tree, changed over LDAP with `ldapmodify`, without a restart"
    correct: true
  - "From `/etc/ldap/slapd.conf`, edited with an editor, then a restart"
  - "From `/etc/default/slapd` alone"
  - "From `/var/lib/ldap/data.mdb`"
explain: "`SLAPD_CONF` is empty, so `slapd` reads its default, `/etc/ldap/slapd.d`. Its files carry checksums and are changed by `slapd` itself, when a client changes `cn=config`."
```

```quiz
id: ls-external
question: "`sudo ldapsearch -Q -Y EXTERNAL -H ldapi:/// …` binds as which DN?"
options:
  - text: "`gidNumber=0+uidNumber=0,cn=peercred,cn=external,cn=auth`, made from the socket's peer, root"
    correct: true
  - "`cn=admin,dc=lab,dc=test`, the root DN"
  - "`cn=admin,cn=config`"
  - "None: EXTERNAL is anonymous"
explain: "Over a Unix socket the server learns the client's UID and GID from the kernel, and SASL EXTERNAL makes a DN of them, which the access rules then name."
```

```quiz
id: ls-first-match
question: "The rules are `{0}to attrs=userPassword by self write by anonymous auth by * none` and `{1}to * by * read`. Alex, bound as themself, reads Kim's entry. What do they get of `userPassword`?"
options:
  - text: "Nothing: `{0}` matches, and its `by * none` covers Alex"
    correct: true
  - "The hash, from `{1}`"
  - "`auth`, as an anonymous client would"
  - "Write access, as `users`"
explain: "The first rule whose WHAT matches decides, and the first `by` clause in it whose WHO matches: Alex is not `self` and not `anonymous`, so `by * none`."
```

```quiz
id: ls-insert
question: "A database has `olcAccess` values `{0}…`, `{1}…` and `{2}to * by * read`. An `ldapmodify` adds `olcAccess: {1}to attrs=mail by self write by * read`. What is the list after it?"
options:
  - text: "The old `{0}`, the new rule as `{1}`, the old `{1}` as `{2}`, and `to * by * read` as `{3}`"
    correct: true
  - "The new rule replaces the old `{1}`"
  - "The new rule goes last, as `{3}`"
  - "An error: `{1}` is taken"
explain: "A value added with an `{N}` prefix is inserted at that place, and the values from there on are renumbered; `replace` or `delete` with the old value would remove one."
```

```quiz
id: ls-log
question: "Which `olcLogLevel` logs every connection, bind, search and result, and is the usual level for a server in use?"
options:
  - text: "`stats`"
    correct: true
  - "`none`"
  - "`any`"
  - "`trace`"
explain: "`stats`, 256, logs each connection and operation with its result. `any` logs every level, far too much for a server in use; `none` only what must always be logged."
```

```quiz
id: ls-slapadd
question: "A restore runs `sudo slapadd -n 1 -l backup.ldif` into an empty `/var/lib/ldap`, then starts `slapd`, which fails with `bi_db_open failed! (13)`. Why?"
options:
  - text: "`slapadd` ran as root, so the new database files are root's, and `slapd`, running as `openldap`, may not open them"
    correct: true
  - "The backup has operational attributes"
  - "`slapindex` was not run"
  - "`slapd` needs `slapcat -n 0` loaded first"
explain: "Error 13 is the system's permission denied. `chown -R openldap:openldap /var/lib/ldap`, or `sudo -u openldap slapadd`, fixes it."
```

```quiz
id: ls-slapcat
question: "Which tool may back up an LMDB database while `slapd` keeps running?"
options:
  - text: "`slapcat`"
    correct: true
  - "`slapadd`"
  - "`slapindex`"
  - "`slaptest`"
explain: "LMDB gives readers a consistent view while a writer works, so `slapcat` may run alongside `slapd`. `slapadd` and `slapindex` write the files, and need `slapd` stopped."
```

```quiz
id: ls-index
question: "Clients often search `(mail=…)`, and `olcDbIndex` has no `mail`. What happens to those searches, and what fixes it?"
options:
  - text: "They work, by reading every entry; an `olcDbIndex: mail eq` added over `cn=config` builds the index"
    correct: true
  - "They fail with `Unwilling to perform`, until `slapindex` is run"
  - "They return no entries"
  - "They work as fast; LMDB indexes every attribute"
explain: "An unindexed search is a full scan, which is slow on a big directory. An index added over `cn=config` is built at once; one added to `slapd.conf` needs `slapindex`."
```

```task
id: ls-acl
title: The help desk sets passwords
goal: |
  The directory on `lab1` has `kim`, `alex` and `sam`, with the passwords `Kim-dir-26`, `Alex-dir-26` and `Sam-dir-26`, and `cn=helpdesk,ou=groups,dc=lab,dc=test` is a `groupOfNames` whose one member is `sam`. Change the database's access rules so that members of `helpdesk` may set any user's password. Each user may still change their own, an anonymous client may still use a password to log in, and no one else may read or set one.
setup: |
  lab stop
  lab run /usr/local/lib/lab/ldap-lab >/dev/null 2>&1
hints:
  - '`sudo ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b "olcDatabase={1}mdb,cn=config" olcAccess` shows the rules; `{0}` covers `userPassword`.'
  - '`by group.exact="cn=helpdesk,ou=groups,dc=lab,dc=test" write` names the group''s members, and goes before `by * none`.'
  - 'In one `ldapmodify`, `delete: olcAccess` with `olcAccess: {0}` removes the first rule, and `add: olcAccess` with a `{0}` value puts the new one in its place.'
checks:
  - name: sam, in helpdesk, sets kim's password, and kim logs in with it
    run: |
      lab run 'ldappasswd -x -H ldap://localhost -D cn=admin,dc=lab,dc=test -w secret -s Sam-dir-26 uid=sam,ou=people,dc=lab,dc=test >/dev/null 2>&1; ldappasswd -x -H ldap://localhost -D uid=sam,ou=people,dc=lab,dc=test -w Sam-dir-26 -s Kim-desk-26 uid=kim,ou=people,dc=lab,dc=test >/dev/null 2>&1; ldapwhoami -x -H ldap://localhost -D uid=kim,ou=people,dc=lab,dc=test -w Kim-desk-26'
    expect: "dn:uid=kim,ou=people,dc=lab,dc=test"
  - name: alex, not in helpdesk, may not set sam's
    run: |
      lab run 'ldappasswd -x -H ldap://localhost -D cn=admin,dc=lab,dc=test -w secret -s Alex-dir-26 uid=alex,ou=people,dc=lab,dc=test >/dev/null 2>&1; ldappasswd -x -H ldap://localhost -D uid=alex,ou=people,dc=lab,dc=test -w Alex-dir-26 -s Sam-alex-26 uid=sam,ou=people,dc=lab,dc=test 2>&1 | grep -o "Insufficient access"'
    expect: "Insufficient access"
  - name: alex still changes their own
    run: |
      lab run 'ldappasswd -x -H ldap://localhost -D cn=admin,dc=lab,dc=test -w secret -s Alex-dir-26 uid=alex,ou=people,dc=lab,dc=test >/dev/null 2>&1; ldappasswd -x -H ldap://localhost -D uid=alex,ou=people,dc=lab,dc=test -w Alex-dir-26 -s Alex-new-26 >/dev/null 2>&1; ldapwhoami -x -H ldap://localhost -D uid=alex,ou=people,dc=lab,dc=test -w Alex-new-26'
    expect: "dn:uid=alex,ou=people,dc=lab,dc=test"
  - name: alex may not read kim's password
    run: |
      lab run 'ldappasswd -x -H ldap://localhost -D cn=admin,dc=lab,dc=test -w secret -s Alex-dir-26 uid=alex,ou=people,dc=lab,dc=test >/dev/null 2>&1; ldapsearch -x -LLL -H ldap://localhost -D uid=alex,ou=people,dc=lab,dc=test -w Alex-dir-26 -b uid=kim,ou=people,dc=lab,dc=test -s base userPassword | grep -c "^userPassword"'
    expect: "0"
solution: |
  lab run 'printf "%s\n" "dn: olcDatabase={1}mdb,cn=config" "changetype: modify" "delete: olcAccess" "olcAccess: {0}" "-" "add: olcAccess" "olcAccess: {0}to attrs=userPassword by self write by group.exact=\"cn=helpdesk,ou=groups,dc=lab,dc=test\" write by anonymous auth by * none" | ldapmodify -Q -Y EXTERNAL -H ldapi:///'
```

```task
id: ls-alias
title: Mail aliases in the directory
goal: |
  Postfix on a mail server is to look up mail aliases in the directory on `lab1`, in `mailLocalAddress`, which the `inetLocalMailRecipient` class gives. Load the schema that defines them, from `/etc/ldap/schema`, give `alex` the alias `a.moss@lab.test` that way, and index `mailLocalAddress` for equality, since Postfix will search it on every message. The admin is `cn=admin,dc=lab,dc=test`, password `secret`.
setup: |
  lab stop
  lab run /usr/local/lib/lab/ldap-lab >/dev/null 2>&1
hints:
  - '`grep -l mailLocalAddress /etc/ldap/schema/*.ldif` finds the schema; `sudo ldapadd -Q -Y EXTERNAL -H ldapi:/// -f` loads it.'
  - 'One `ldapmodify` as the admin: `add: objectClass` with `inetLocalMailRecipient`, a line of `-`, then `add: mailLocalAddress`.'
  - 'The index is an `olcDbIndex` value on `olcDatabase={1}mdb,cn=config`.'
checks:
  - name: the misc schema is loaded
    run: |
      lab run 'ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b cn=schema,cn=config -s one dn | grep -c "^dn: cn={[0-9]*}misc,cn=schema,cn=config$"'
    expect: "1"
  - name: alex has the alias, as an inetLocalMailRecipient
    run: |
      lab run 'ldapsearch -x -LLL -H ldap://localhost -b ou=people,dc=lab,dc=test "(&(objectClass=inetLocalMailRecipient)(mailLocalAddress=a.moss@lab.test))" dn'
    expect: "dn: uid=alex,ou=people,dc=lab,dc=test"
  - name: mailLocalAddress is indexed for equality
    run: |
      lab run 'ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b "olcDatabase={1}mdb,cn=config" olcDbIndex | grep -i -c "^olcDbIndex: .*mailLocalAddress.* eq"'
    expect: "1"
solution: |
  lab run 'ldapadd -Q -Y EXTERNAL -H ldapi:/// -f /etc/ldap/schema/misc.ldif && printf "%s\n" "dn: uid=alex,ou=people,dc=lab,dc=test" "changetype: modify" "add: objectClass" "objectClass: inetLocalMailRecipient" "-" "add: mailLocalAddress" "mailLocalAddress: a.moss@lab.test" | ldapmodify -x -D cn=admin,dc=lab,dc=test -w secret -H ldap://localhost && printf "%s\n" "dn: olcDatabase={1}mdb,cn=config" "changetype: modify" "add: olcDbIndex" "olcDbIndex: mailLocalAddress eq" | ldapmodify -Q -Y EXTERNAL -H ldapi:///'
```

```task
id: ls-restore
title: A restore from last night's dump
goal: |
  Last night's dump of the directory on `lab1`, made with `slapcat -n 1`, is `/var/backups/lab-directory.ldif`. Since then, someone deleted `sam` and added an entry that should not be there. Put the directory back as the dump has it, with `slapadd`, and leave `slapd` running with it.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/ldap-lab; slapcat -n 1 -l /var/backups/lab-directory.ldif; ldapdelete -x -D cn=admin,dc=lab,dc=test -w secret -H ldap://localhost uid=sam,ou=people,dc=lab,dc=test; printf "%s\n" "dn: uid=eve,ou=people,dc=lab,dc=test" "objectClass: inetOrgPerson" "uid: eve" "cn: Eve" "sn: Eve" | ldapadd -x -D cn=admin,dc=lab,dc=test -w secret -H ldap://localhost' >/dev/null 2>&1
hints:
  - '`slapadd` writes into an empty database with `slapd` stopped: `systemctl stop slapd`, and remove `data.mdb` and `lock.mdb` from `/var/lib/ldap`.'
  - '`slapadd -n 1 -l /var/backups/lab-directory.ldif` loads the dump.'
  - 'The files must belong to `openldap` before `slapd` starts: `chown -R openldap:openldap /var/lib/ldap`.'
checks:
  - name: slapd is running
    run: |
      lab run 'systemctl is-active slapd'
    expect: "active"
  - name: sam is back, with the entryUUID the dump had
    run: |
      lab run 'a=$(sed -n "/^dn: uid=sam,/,/^$/s/^entryUUID: //p" /var/backups/lab-directory.ldif); b=$(ldapsearch -x -LLL -H ldap://localhost -b uid=sam,ou=people,dc=lab,dc=test -s base entryUUID | sed -n "s/^entryUUID: //p"); [ -n "$a" ] && [ "$a" = "$b" ] && echo same'
    expect: "same"
  - name: eve is gone, and the directory has the dump's entries
    run: |
      lab run 'echo "$(ldapsearch -x -LLL -H ldap://localhost -b dc=lab,dc=test "(uid=eve)" dn | grep -c "^dn:") $(ldapsearch -x -LLL -H ldap://localhost -b dc=lab,dc=test dn | grep -c "^dn:") $(grep -c "^dn:" /var/backups/lab-directory.ldif)"'
    expect: "0 9 9"
solution: |
  lab run 'systemctl stop slapd && rm /var/lib/ldap/data.mdb /var/lib/ldap/lock.mdb && slapadd -n 1 -l /var/backups/lab-directory.ldif && chown -R openldap:openldap /var/lib/ldap && systemctl start slapd'
```
