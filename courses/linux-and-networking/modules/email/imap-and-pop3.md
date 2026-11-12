---
id: imap-and-pop3
title: "IMAP and POP3"
summary: "How a user's mail client reads and sends: Dovecot's files in `/etc/dovecot/` and its settings read with `doveconf`, its logins checked with `doveadm`, IMAP and POP3 served over TLS with the lab CA's certificate, an IMAP session typed by hand, mail read with `curl`, cleartext logins refused from another machine, mailboxes managed with `doveadm`, and Postfix's submission port taking a user's mail once Dovecot has checked their password, with the settings a mail client needs and Courier, the other server."
minutes: 55
objectives:
  - Find Dovecot's settings in `/etc/dovecot/`, `dovecot.conf` and `conf.d`, and read the ones in use with `doveconf`
  - Check a user's login and mailbox with `doveadm user` and `doveadm auth test`, and say where Dovecot's `passdb` and `userdb` take them from
  - Serve IMAP and POP3 over TLS with a certificate, require it with `ssl = required`, and say which port each uses
  - Speak IMAP by hand, and read mail over IMAP and POP3 with `curl`
  - Manage a user's mailboxes with `doveadm mailbox`, `move`, `fetch`, `flags` and `expunge`
  - Take users' mail on the submission port with Postfix and Dovecot's logins, give a mail client its settings, and say where Courier fits
sources:
  - title: "LPI 211.3: Managing Mailbox Access"
    url: https://wiki.lpi.org/wiki/LPIC-2_Objectives_V4.5#211.3_Managing_Mailbox_Access_.28weight:_2.29
  - title: "doveconf(1)"
    url: https://doc.dovecot.org/2.4.2/core/man/doveconf.1.html
  - title: "doveadm(1)"
    url: https://doc.dovecot.org/2.4.2/core/man/doveadm.1.html
  - title: "Dovecot SSL/TLS configuration"
    url: https://doc.dovecot.org/2.4.2/core/config/ssl.html
  - title: "Dovecot authentication"
    url: https://doc.dovecot.org/2.4.2/core/config/auth/overview.html
  - title: "Dovecot SASL for Postfix"
    url: https://doc.dovecot.org/2.4.2/howto/sasl/postfix.html
  - title: "Postfix SASL Howto"
    url: https://www.postfix.org/SASL_README.html
  - title: "RFC 9051: Internet Message Access Protocol (IMAP) Version 4rev2"
    url: https://www.rfc-editor.org/rfc/rfc9051
  - title: "RFC 1939: Post Office Protocol Version 3"
    url: https://www.rfc-editor.org/rfc/rfc1939
  - title: "RFC 6409: Message Submission for Mail"
    url: https://www.rfc-editor.org/rfc/rfc6409
  - title: "RFC 8314: Cleartext Considered Obsolete: Use of TLS for Email Submission and Access"
    url: https://www.rfc-editor.org/rfc/rfc8314
  - title: "Courier IMAP"
    url: https://www.courier-mta.org/imap/
resources:
  - title: "Dovecot PAM passdb"
    url: https://doc.dovecot.org/2.4.2/core/config/auth/databases/pam.html
    kind: docs
    note: "The `passdb pam` Ubuntu's Dovecot uses, the PAM service it opens, and the caching that keeps PAM from being asked on every login."
  - title: "Dovecot passwd userdb"
    url: https://doc.dovecot.org/2.4.2/core/config/auth/databases/passwd.html
    kind: docs
    note: "The `userdb passwd` that gives each login its UID, GID and home from the system's accounts."
  - title: "curl man page"
    url: https://curl.se/docs/manpage.html
    kind: reference
    note: "The `imap://`, `imaps://`, `pop3s://` and `smtp://` URLs this lesson uses, with `--ssl-reqd`, `--cacert`, `--mail-from` and `--mail-rcpt`."
  - title: "Courier authentication library"
    url: https://www.courier-mta.org/authlib/
    kind: docs
    note: "`authdaemond` and its `authdaemonrc`, the logins Courier IMAP and Courier POP3 check, and `authtest` for trying one."
---

## Dovecot's files

*Delivery and filtering* put each user's mail in a Maildir with Dovecot's LMTP. A user reads that mail from another machine, with a mail client, and the client speaks **IMAP** or **POP3** to a server such as Dovecot, which reads the Maildir for them. On node 1, `lab1` gets Postfix and Dovecot as that lesson left them, and a user, `kim`, with a password, since this time `kim` logs in. Three messages are sent to `kim` straight away:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/mail-lab dovecot

$ sudo useradd -m -s /bin/bash kim 2>/dev/null

$ echo 'kim:Kim-mail-26' | sudo chpasswd 2>/dev/null

$ printf 'From: Boss <boss@south.test>\nTo: kim@north.test\nSubject: The plan\n\nHere is the plan.\n' | sendmail -f boss@south.test kim

$ printf 'From: Alex <alex@north.test>\nTo: kim@north.test\nSubject: Lunch\n\nLunch on Friday?\n' | sendmail -f alex@north.test kim

$ printf 'From: Boss <boss@south.test>\nTo: kim@north.test\nSubject: The budget\n\nNumbers.\n' | sendmail -f boss@south.test kim
```

- **`mail-lab dovecot`** is *Delivery and filtering*'s setup in one command: Postfix for `north.test`, Dovecot delivering to `~/Maildir` with Sieve, and Postfix's `mailbox_transport` pointing at Dovecot's LMTP.
- **`chpasswd`** reads `user:password` lines and sets each password. `useradd` and `chpasswd` also try to clear the cache of `sssd`, which the lab machine does not run, and say so on stderr; `2>/dev/null` hides that.

Dovecot's settings are in **`/etc/dovecot/`**:

```console runnable node=1
$ ls /etc/dovecot /etc/dovecot/conf.d
/etc/dovecot:
conf.d  dovecot.conf  local.conf  private

/etc/dovecot/conf.d:
10-auth.conf     10-metrics.conf    20-imap.conf         30-dict-server.conf  90-sieve-extprograms.conf  auth-oauth2.conf.ext      auth-system.conf.ext
10-logging.conf  10-ssl.conf        20-lmtp.conf         90-acl.conf          90-sieve.conf              auth-passwdfile.conf.ext
10-mail.conf     15-lda.conf        20-managesieve.conf  90-fts.conf          auth-deny.conf.ext         auth-sql.conf.ext
10-master.conf   15-mailboxes.conf  20-pop3.conf         90-quota.conf        auth-master.conf.ext       auth-static.conf.ext

$ grep -v '^#' /etc/dovecot/dovecot.conf | grep .
dovecot_config_version = 2.4.0
dovecot_storage_version = 2.4.0
!include_try /usr/share/dovecot/protocols.d/*.protocol
!include conf.d/*.conf
!include_try local.conf

$ ls /usr/share/dovecot/protocols.d
imapd.protocol  lmtpd.protocol  managesieved.protocol  pop3d.protocol
```

**`dovecot.conf`** is the file Dovecot reads, and with its comments taken out it is five lines:

- **`dovecot_config_version`** and **`dovecot_storage_version`** say which Dovecot the settings and the mailboxes were written for. Dovecot 2.4 changed many setting names, and these lines are how a later version knows what an old file means.
- **`!include_try /usr/share/dovecot/protocols.d/*.protocol`**: each package that adds a protocol, `dovecot-imapd`, `dovecot-pop3d`, `dovecot-lmtpd` and `dovecot-managesieved`, puts a file here that turns it on. `!include_try` is an include that is no error when nothing matches.
- **`!include conf.d/*.conf`** reads the rest in the order of their names, which is why they start with numbers: `10-auth.conf` for logins, `10-mail.conf` for where mail is, `10-master.conf` for the services and their ports, `10-ssl.conf` for TLS, `20-imap.conf` and `20-pop3.conf` for each protocol, `90-sieve.conf` for Sieve. The `.conf.ext` files are read only when another file includes them.
- **`!include_try local.conf`** comes last, so a setting there wins over the same one in `conf.d`. `mail-lab` wrote its settings there, and this lesson adds to it, which leaves the package's own files as they came.
- **`private`** holds the key of the certificate the package made when it was installed; only `root` can read it.

## doveconf

With settings spread over twenty files, **`doveconf`** reads them all, as Dovecot does, and prints what is in use. Any user can run it:

```console runnable node=1
$ doveconf -h mail_driver
maildir

$ doveconf mail_path mail_inbox_path ssl
mail_path = ~/Maildir
mail_inbox_path = ~/Maildir
ssl = yes

$ doveconf -n | grep -v '^#' | head -n 16
dovecot_config_version = 2.4.0
dovecot_storage_version = 2.4.0
fts_autoindex = yes
fts_autoindex_max_recent_msgs = 999
fts_search_add_missing = yes
mail_driver = maildir
mail_home = /home/%{user | username}
mail_inbox_path = ~/Maildir
mail_path = ~/Maildir
mail_privileged_group = mail
protocols {
  imap = yes
  lmtp = yes
  sieve = yes
  pop3 = yes
}

$ doveconf -n | grep -v '^#' | wc -l
106
```

- **`doveconf NAME...`** prints each setting as `name = value`; **`-h`** prints the value alone, for a script.
- **`doveconf -n`** prints every setting that is not at its default: what this server changed, in 106 lines. `doveconf -n` is what to send when asking for help with a server, and what to compare after a change. Its first lines are comments with Dovecot's version and the machine's kernel, which `grep -v '^#'` drops here.
- **`doveconf -a`** prints every setting, defaults too, more than a thousand lines; **`-d`** prints a setting's default; **`-P`** shows the passwords that the others print as `# hidden`.
- **`fts_*`**, from `90-fts.conf`, index messages for searching; **`mail_privileged_group = mail`** lets Dovecot lock an mbox in `/var/mail`, as *Delivery and filtering* showed.
- **`mail_home = /home/%{user | username}`**: `%{user}` is a **variable**, filled in for each user, and `| username` a filter that keeps the part before an `@`. Ubuntu's file puts homes there for users that have none in their account, and `kim` has one, so the account's home is used.
- **`protocols { ... }`** is the list the `.protocol` files built: IMAP, LMTP, Sieve's ManageSieve, and POP3.

`doveconf` is also the check before a reload: when a file has a mistake, it says which file and line and exits non-zero, and `doveconf -n >/dev/null && sudo systemctl reload dovecot` reloads only a configuration that reads.

## Logins

A mail client logs in, so Dovecot needs two answers for each user: is the password right, and where is their mail. The first comes from a **passdb**, the second from a **userdb**. `10-auth.conf`, its comments taken out, is one line, `!include auth-system.conf.ext`, and that file has both:

```console runnable node=1
$ grep -v '^ *#' /etc/dovecot/conf.d/auth-system.conf.ext | grep .
passdb pam {
}
userdb passwd {
}

$ sudo doveadm user kim
field	value
uid	1001
gid	1001
home	/home/kim
mail_path	/home/kim/Maildir
system_groups_user	kim

$ sudo doveadm auth test kim Kim-mail-26
passdb: kim auth succeeded
extra fields:
  user=kim

$ sudo doveadm auth test kim wrong; echo "exit $?"
passdb: kim auth failed
extra fields:
  user=kim
exit 77
```

- **`passdb pam`** checks the password with PAM, as a login to the machine would, so `kim`'s Linux password is `kim`'s mail password.
- **`userdb passwd`** reads the account with the same calls as `getent passwd`: the UID and GID Dovecot runs as for `kim`, and the home `~/Maildir` is in.
- **`doveadm user`** asks the userdb what it knows of a user, as Dovecot would at a login, with `mail_path` already filled in. A user it does not know is the first thing to check when a client cannot log in.
- **`doveadm auth test`** asks the passdb, as a login would, and exits `0` for a right password and `77` for a wrong one.

A server whose mail users are not Linux users gets them from somewhere else, with another file in `conf.d` included instead of `auth-system.conf.ext`: `auth-passwdfile.conf.ext`, a file of users in the form of `/etc/passwd` with a hash for each password; `auth-sql.conf.ext`, a table in MySQL or PostgreSQL; or an LDAP directory, as [[directory-services]] sets up. The hashes come from **`doveadm pw`**, which any user can run:

```console runnable node=1
$ doveadm pw -s SHA512-CRYPT -p Kim-mail-26 | cut -c 1-17
{SHA512-CRYPT}$6$
```

The hash starts with its scheme in braces, so that Dovecot knows how to check it, and then the `$6$` of SHA-512 crypt that `/etc/shadow` uses; the rest, cut off here, is a random salt and the hash, and differs every time. A `passwd-file` line for `kim` is `kim:{SHA512-CRYPT}$6$...:1001:1001::/home/kim::`.

## TLS

The protocols send a password, and the mail itself, so both should be encrypted. Like SMTP, IMAP and POP3 have two ways: **STARTTLS** on the plain port, and a port that is TLS from the first byte. Dovecot already has a certificate, the one the package made, for the machine's own name and signed by nobody. On node 1, `tls-lab` makes the lab's CA and a certificate for `mail.north.test`, as in *Relaying and security*, and Dovecot is told to use it, and to require TLS:

```console runnable node=1
$ sudo /usr/local/lib/lab/tls-lab >/dev/null

$ sudo /usr/local/lib/lab/tls-lab issue mail.north.test

$ printf '%s\n' 'ssl = required' 'ssl_server_cert_file = /etc/ssl/lab/mail.north.test.chain.crt' 'ssl_server_key_file = /etc/ssl/lab/mail.north.test.key' | sudo tee -a /etc/dovecot/local.conf >/dev/null

$ sudo systemctl reload dovecot

$ doveconf -h ssl
required

$ doveconf -n | grep -A3 '^ssl_server'
ssl_server {
  cert_file = /etc/ssl/lab/mail.north.test.chain.crt
  key_file = /etc/ssl/lab/mail.north.test.key
}

$ sudo ss -ltnp | grep dovecot | awk '{print $4}'
0.0.0.0:4190
0.0.0.0:110
0.0.0.0:143
0.0.0.0:2000
0.0.0.0:995
0.0.0.0:993
[::]:4190
[::]:110
[::]:143
[::]:2000
[::]:995
[::]:993
```

- **`ssl_server_cert_file`** is the certificate and the issuing CA's after it, the chain a client needs to check it; **`ssl_server_key_file`** its key, readable only by `root`, which Dovecot reads while it still runs as `root`. `doveconf -n` shows the two in an `ssl_server { }` block, its own way of writing them.
- **`ssl`** has three values. **`no`** turns TLS off. **`yes`**, Ubuntu's, offers it. **`required`** refuses every login that has not started TLS.
- The ports, each from a listener in `10-master.conf`:

| Port | Protocol |
| --- | --- |
| `143` | IMAP, with STARTTLS |
| `993` | IMAPS, IMAP in TLS |
| `110` | POP3, with STARTTLS (its command is `STLS`) |
| `995` | POP3S, POP3 in TLS |
| `4190` | ManageSieve, for uploading Sieve scripts |
| `2000` | ManageSieve's old port, from before 4190 was assigned |

Even with `ssl = yes`, Dovecot takes no password in clear text over a plain connection from another machine: its **`auth_allow_cleartext`** setting is `no`, so the plain ports offer `STARTTLS` and refuse a password until the client has used it. A connection from the server to itself counts as secure, since no network carries it, and is let through. `ssl = required` goes further, and refuses every way of logging in without TLS, not only passwords in clear text. RFC 8314 asks for the TLS ports, `993` and `995`, rather than STARTTLS, since an attacker on the path can strip the `STARTTLS` from a server's answer before the client sees it.

## IMAP by hand

IMAP is text, like SMTP, and `openssl s_client`, from [[tls-and-certificates]], makes the TLS connection and then passes what is typed. Every IMAP command starts with a **tag**, any word the client chooses, and the server ends its answer with the same tag, so that a client can send several commands without waiting; lines starting `*` are the server's data on the way. On node 1, logging in as `kim`:

```console runnable node=1
$ openssl s_client -connect mail.north.test:993 -CAfile /srv/ca/root/ca.crt -quiet -crlf
Connecting to 10.200.1.2
depth=2 O=Lab, CN=Lab Root CA
verify return:1
depth=1 O=Lab, CN=Lab Issuing CA
verify return:1
depth=0 CN=mail.north.test
verify return:1
* OK [CAPABILITY IMAP4rev1 LOGIN-REFERRALS ID ENABLE IDLE SASL-IR LITERAL+ AUTH=PLAIN] Dovecot ready.
a LOGIN kim Kim-mail-26
a OK [CAPABILITY IMAP4rev1 SASL-IR LOGIN-REFERRALS ID ENABLE IDLE SORT SORT=DISPLAY THREAD=REFERENCES THREAD=REFS THREAD=ORDEREDSUBJECT MULTIAPPEND URL-PARTIAL CATENATE UNSELECT CHILDREN NAMESPACE UIDPLUS LIST-EXTENDED I18NLEVEL=1 CONDSTORE QRESYNC ESEARCH ESORT SEARCHRES WITHIN CONTEXT=SEARCH LIST-STATUS BINARY MOVE REPLACE SNIPPET=FUZZY PREVIEW=FUZZY PREVIEW SPECIAL-USE STATUS=SIZE SAVEDATE COMPRESS=DEFLATE INPROGRESS NOTIFY LITERAL+] Logged in
b LIST "" "*"
* LIST (\HasNoChildren) "." INBOX
b OK List completed (0.001 + 0.000 secs).
c SELECT INBOX
* FLAGS (\Answered \Flagged \Deleted \Seen \Draft)
* OK [PERMANENTFLAGS (\Answered \Flagged \Deleted \Seen \Draft \*)] Flags permitted.
* 3 EXISTS
* 3 RECENT
* OK [UNSEEN 1] First unseen.
* OK [UIDVALIDITY 1793506056] UIDs valid
* OK [UIDNEXT 4] Predicted next UID
c OK [READ-WRITE] Select completed (0.001 + 0.000 + 0.001 secs).
d FETCH 1:* (FLAGS BODY.PEEK[HEADER.FIELDS (FROM SUBJECT)])
* 1 FETCH (FLAGS (\Recent) BODY[HEADER.FIELDS (FROM SUBJECT)] {51}
From: Boss <boss@south.test>
Subject: The plan

)
* 2 FETCH (FLAGS (\Recent) BODY[HEADER.FIELDS (FROM SUBJECT)] {48}
From: Alex <alex@north.test>
Subject: Lunch

)
* 3 FETCH (FLAGS (\Recent) BODY[HEADER.FIELDS (FROM SUBJECT)] {53}
From: Boss <boss@south.test>
Subject: The budget

)
d OK Fetch completed (0.001 + 0.000 secs).
e STORE 2 +FLAGS (\Seen)
* 2 FETCH (FLAGS (\Seen \Recent))
e OK Store completed (0.001 + 0.000 secs).
f SEARCH UNSEEN
* SEARCH 1 3
f OK Search completed (0.001 + 0.000 secs).
g LOGOUT
* BYE Logging out
g OK Logout completed (0.001 + 0.000 secs).
```

- **`-CAfile /srv/ca/root/ca.crt`** trusts the lab's root CA, and the three `depth=` lines are the chain checked, from the root down to `mail.north.test`. **`-quiet`** leaves out the certificate and session details, and **`-crlf`** ends each line with the CR LF the protocol wants.
- The greeting lists the server's **capabilities**: `AUTH=PLAIN` is the way to log in, offered since the connection is TLS. After the login, the list is much longer: what Dovecot can do for a logged-in client, such as `IDLE`, to be told of new mail at once, `MOVE`, `SORT` and `THREAD`.
- **`LOGIN kim Kim-mail-26`**: the user and password, in the open but inside TLS.
- **`LIST "" "*"`**: every mailbox, `*` matching any name. `kim` has only `INBOX`; `"."` is the separator in names such as `Lists.Shop`, and `\HasNoChildren` says it has none under it.
- **`SELECT INBOX`** opens a mailbox: its flags, `3 EXISTS` messages, `3 RECENT`, new since anyone last opened it, `UNSEEN 1`, the first unread. Each message has a number, `1` to `3`, which changes when one before it is deleted, and a **UID**, which does not; `UIDVALIDITY` says the UIDs are still the ones a client remembers, and `UIDNEXT` is the one the next message gets.
- **`FETCH 1:* (...)`**: messages 1 to the last, their flags and two headers. Each has only `\Recent`: none has been read. `{51}` is a **literal**: the next 51 bytes are data, which can hold any character, line ends too. **`BODY.PEEK`** reads without marking the message read; `BODY` would set `\Seen`.
- **`STORE 2 +FLAGS (\Seen)`** marks message 2 read, which is what a client does when it is opened; `-FLAGS` takes a flag off, and `\Deleted` with `EXPUNGE` deletes.
- **`SEARCH UNSEEN`**: the numbers of the unread messages, `1` and `3`. The server searches; the client downloads nothing.
- **`LOGOUT`** ends the session, `* BYE` and the tag's `OK`, and `s_client` exits when the server closes the connection.

This is what a mail client does all day: everything stays on the server, and every client, the phone and the laptop, sees the same mailboxes and the same flags.

## curl for IMAP and POP3

`curl` speaks both protocols, and is quicker than typing them. On node 1:

```console runnable node=1
$ curl -sS --cacert /srv/ca/root/ca.crt -u kim:Kim-mail-26 imaps://mail.north.test/
* LIST (\HasNoChildren) "." INBOX

$ curl -sS --cacert /srv/ca/root/ca.crt -u kim:Kim-mail-26 'imaps://mail.north.test/INBOX?UNSEEN'
* SEARCH 1 3

$ curl -sS --cacert /srv/ca/root/ca.crt -u kim:Kim-mail-26 'imaps://mail.north.test/INBOX;UID=1;SECTION=HEADER.FIELDS%20(SUBJECT)'
Subject: The plan


$ curl -sS --cacert /srv/ca/root/ca.crt -u kim:Kim-mail-26 'imaps://mail.north.test/INBOX?UNSEEN'
* SEARCH 3

$ curl -sS --cacert /srv/ca/root/ca.crt -u kim:wrong imaps://mail.north.test/
curl: (67) Login denied

$ curl -sS -u kim:Kim-mail-26 imap://mail.north.test/
* LIST (\HasNoChildren) "." INBOX
```

- A URL with only the server lists the mailboxes, with `LIST`.
- **`INBOX?UNSEEN`** selects `INBOX` and sends the rest as a `SEARCH`. A space in the search, as in `FROM boss@south.test`, makes the URL invalid; it is written `%20`.
- **`INBOX;UID=1;SECTION=...`** fetches one message by its UID; `SECTION` takes one part, here the `Subject:` header, with `%20` for the space. Without `SECTION`, it is the whole message.
- That fetch is not a peek: the second search finds message 1 read, and only 3 unread.
- **`(67) Login denied`** is curl's word for the server's `NO` to the password.
- **`imap://`**, plain on port 143, with no STARTTLS, logs in all the same: the connection is from `lab1` to itself, which Dovecot counts as secure. From another machine it is refused, as the next section shows.

**POP3** is older and simpler: a client logs in, lists the messages, downloads them, and usually deletes them from the server. It has no folders, no flags kept on the server and no searching. `pop3s://`, on port 995:

```console runnable node=1
$ curl -sS --cacert /srv/ca/root/ca.crt -u kim:Kim-mail-26 pop3s://mail.north.test/
1 533
2 529
3 526

$ curl -sS --cacert /srv/ca/root/ca.crt -u kim:Kim-mail-26 pop3s://mail.north.test/2
Return-Path: <alex@north.test>
Delivered-To: kim@north.test
Received: from mail.north.test
	by lab1 with LMTP
	id qQ7PBgm75mq0AgAAQ32ufw
	(envelope-from <alex@north.test>)
	for <kim@north.test>; Sun, 01 Nov 2026 04:07:37 +0000
Received: by mail.north.test (Postfix, from userid 1000)
	id 1BA7DD0; Sun, 01 Nov 2026 04:07:37 +0000 (UTC)
From: Alex <alex@north.test>
To: kim@north.test
Subject: Lunch
Message-Id: <20261101040737.1BA7DD0@mail.north.test>
Date: Sun, 01 Nov 2026 04:07:37 +0000 (UTC)

Lunch on Friday?

$ sudo grep -E 'imap-login|pop3\(kim\)' /var/log/mail.log | tail -n 4 | cut -d ' ' -f 3-
dovecot: imap-login: Login aborted: Connection closed (auth failed, 1 attempts in 4 secs) (auth_failed): user=<kim>, method=PLAIN, rip=10.200.1.2, lip=10.200.1.2, TLS: Connection closed, session=<k8ifLC9flpIKyAEC>
dovecot: imap-login: Logged in: user=<kim>, method=PLAIN, rip=10.200.1.2, lip=10.200.1.2, mpid=1100, secured, session=<5qriLC9fUKoKyAEC>
dovecot: pop3(kim)<1116><gJQhLS9fpuYKyAEC>: Disconnected: Logged out top=0/0, retr=0/0, del=0/0, size=1588
dovecot: pop3(kim)<1132><PC0kLS9fqOYKyAEC>: Disconnected: Logged out top=0/0, retr=1/545, del=0/0, size=1588
```

- With no message number, curl sends **`LIST`**: each message's number and size in bytes. With one, **`RETR`**: the message, which is message 2, Lunch, as *Delivery and filtering* delivered it, with LMTP's `Received:` line above Postfix's.
- In the log, after the date and the machine's name, which `cut` drops: the wrong password, `auth failed`, which Dovecot answered only after a few seconds, to slow down anyone guessing; the plain login from `lab1` itself, **`secured`** where the others say `TLS`; and the two POP3 sessions, `retr=0/0` for the list and `retr=1/545` for the one message, 545 bytes.

| | IMAP | POP3 |
| --- | --- | --- |
| Ports | `143`, `993` | `110`, `995` |
| Where mail stays | On the server | Downloaded, then usually deleted |
| Folders | Any number | The inbox only |
| Read and other flags | Kept on the server | Not kept |
| Search | On the server | None |
| Several clients | All see the same | Each gets its own copy, or none |

POP3 is what a client uses that keeps mail on one machine, and what tools such as `fetchmail` use to collect mail from a provider. A server whose users need only IMAP turns POP3 off in `local.conf` and restarts Dovecot, and ports 110 and 995 close:

```text
protocols {
  pop3 = no
}
```

## From another machine

`lab2` is another machine on the network, as a user's laptop would be. On node 2, it gets the lab's DNS and Postfix, for later, and a user `alex`:

```console runnable node=2
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/mail-lab postfix

$ sudo useradd -m -s /bin/bash alex 2>/dev/null

$ nc -C mail.north.test 143
* OK [CAPABILITY IMAP4rev1 LOGIN-REFERRALS ID ENABLE IDLE SASL-IR LITERAL+ STARTTLS LOGINDISABLED] Dovecot ready.
a CAPABILITY
* CAPABILITY IMAP4rev1 LOGIN-REFERRALS ID ENABLE IDLE SASL-IR LITERAL+ STARTTLS LOGINDISABLED
a OK Pre-login capabilities listed, post-login capabilities have more.
b LOGIN kim Kim-mail-26
* BAD [ALERT] cleartext authentication not allowed without SSL/TLS, but your client did it anyway. If anyone was listening, the password was exposed.
b NO [PRIVACYREQUIRED] Cleartext authentication disallowed on non-secure (SSL/TLS) connections.
c LOGOUT
* BYE Logging out
c OK Logout completed.
^C

$ curl -sS -u kim:Kim-mail-26 imap://mail.north.test/
curl: (67) Login denied

$ curl -sS -u kim:Kim-mail-26 imaps://mail.north.test/
curl: (60) SSL certificate OpenSSL verify result: unable to get local issuer certificate (20)
More details here: https://curl.se/docs/sslcerts.html

curl failed to verify the legitimacy of the server and therefore could not
establish a secure connection to it. To learn more about this situation and
how to fix it, please visit the webpage mentioned above.
```

- **`nc -C`** sends CR LF, as in *How email moves*, and Ctrl+C ends `nc` after the server has closed.
- From `lab2`, the greeting has **`STARTTLS`** and **`LOGINDISABLED`**, and no `AUTH=PLAIN`: no login is possible until the client starts TLS.
- A client that sends the password anyway gets **`BAD [ALERT]`**, a message for the user, and **`NO [PRIVACYREQUIRED]`**. The password has already crossed the network in clear, which is what the alert says, and why it is worth changing after a client does this.
- **`curl imap://`** without STARTTLS gets the same refusal, `(67)`.
- **`curl imaps://`** reaches TLS and stops at the certificate: `lab2` does not trust the lab's CA, `(20)` being OpenSSL's code for an issuer it does not have, as *Certificate errors* in [[tls-and-certificates]] showed. A user's client trusts a public CA's certificate without being told; for a private CA, it is given the CA's certificate, as `lab1`'s clients were with `--cacert`.

## doveadm

**`doveadm`** manages a running Dovecot and its users' mailboxes, as `root`, with no password: it opens the Maildir itself. `-u` names the user, and a **search query** chooses messages, with the same words as IMAP's `SEARCH`. On node 1, `kim`'s mail from the boss goes into its own mailbox, and the lunch message is deleted:

```console runnable node=1
$ sudo doveadm mailbox status -u kim 'messages unseen' INBOX
INBOX messages=3 unseen=1

$ sudo doveadm mailbox create -u kim Boss

$ sudo doveadm move -u kim Boss mailbox INBOX FROM boss@south.test

$ sudo doveadm mailbox status -u kim messages '*'
Boss messages=2
INBOX messages=1

$ sudo doveadm flags add -u kim '\Flagged' mailbox Boss SUBJECT budget

$ sudo doveadm expunge -u kim mailbox INBOX SUBJECT Lunch

$ sudo doveadm fetch -u kim 'mailbox uid flags hdr.subject' ALL
mailbox: Boss
uid: 1
flags: \Seen \Recent
hdr.subject: The plan


mailbox: Boss
uid: 2
flags: \Flagged \Recent
hdr.subject: The budget

$ sudo doveadm mailbox status -u kim 'messages unseen' '*'
Boss messages=2 unseen=1
INBOX messages=0 unseen=0

$ sudo doveadm log errors
Nov 01 04:07:43.987172 Warning: master: SIGHUP received - reloading configuration
```

- **`mailbox status`** prints the fields asked for, `messages`, `unseen`, `recent`, `uidnext` and others, for one mailbox or `'*'`, every one.
- **`mailbox create`** makes a mailbox, which in a Maildir is a directory `~/Maildir/.Boss`; `mailbox delete` and `mailbox rename` are the others.
- **`move`** takes the mailbox it moves to, then the query: `mailbox INBOX FROM boss@south.test`, the messages in `INBOX` whose `From:` has that address. The two moved get new UIDs in `Boss`, 1 and 2. `copy` leaves the originals.
- **`flags add`**, `remove` and `replace` change flags, `\Flagged` being the star or flag a client shows.
- **`expunge`** deletes for good, with no `Trash`; a query such as `mailbox INBOX SUBJECT Lunch` chooses exactly what goes, so it is worth running **`doveadm search`** with the same query first, which prints each match's mailbox GUID and UID.
- **`fetch`** prints fields of every message the query matches, `ALL` here: `mailbox`, `uid`, `flags`, `hdr.subject` or any `hdr.NAME`, `text` for the whole message, `size.physical`, `date.received`. Both messages are **`\Recent`** again: new in `Boss`, which no session has opened since they came. The plan is `\Seen` from `curl`'s fetch, and the budget `\Flagged`.
- **`log errors`** prints the last warnings and errors Dovecot logged, kept in memory, without reading the log: here, only the reload from the TLS section.

More of `doveadm`:

| Command | What it does |
| --- | --- |
| `doveadm who` | The users logged in now, with their sessions and addresses |
| `doveadm kick USER` | Ends a user's sessions, after a password change |
| `doveadm reload` / `doveadm stop` | Reloads or stops Dovecot, as `systemctl` does |
| `doveadm index -u USER INBOX` | Builds the indexes and search index of a mailbox ahead of time |
| `doveadm force-resync -u USER INBOX` | Repairs a mailbox's indexes after its files were changed by hand |
| `doveadm backup` / `doveadm sync` | Copies a user's mail to another server, one way or both |
| `doveadm quota get -u USER` | The user's quota, with the `quota` plugin in `mail_plugins` |
| `doveadm pw` | Makes a password hash, as in *Logins* |

## The submission port

Reading mail is half of a mail client's work; it also sends. *Relaying and security* showed that a server relays only for clients it trusts, and a laptop on a hotel's network is not in `mynetworks`. Mail clients send to the **submission** port, **587**, from RFC 6409: TLS first, then a login, and then the server relays for them anywhere. Postfix checks the password through Dovecot, which already knows the users: Dovecot's auth service listens on a socket in Postfix's chroot, and Postfix's `smtpd` asks it with **SASL**, the framework SMTP's `AUTH` uses. On node 1:

```console runnable node=1
$ sudo postconf -e 'smtpd_tls_chain_files = /etc/ssl/lab/mail.north.test.key, /etc/ssl/lab/mail.north.test.chain.crt' 'smtpd_tls_security_level = may' 'smtpd_sasl_type = dovecot' 'smtpd_sasl_path = private/auth'

$ sudo tee -a /etc/dovecot/local.conf >/dev/null <<'EOF'
> service auth {
>   unix_listener /var/spool/postfix/private/auth {
>     user = postfix
>     group = postfix
>     mode = 0660
>   }
> }
> EOF

$ sudo systemctl restart dovecot

$ sudo ls -l /var/spool/postfix/private/auth
srw-rw---- 1 postfix postfix 0 Nov  1 04:08 /var/spool/postfix/private/auth

$ sudo postconf -M submission/inet='submission inet n - n - - smtpd'

$ sudo postconf -P 'submission/inet/syslog_name=postfix/submission' 'submission/inet/smtpd_tls_security_level=encrypt' 'submission/inet/smtpd_sasl_auth_enable=yes' 'submission/inet/smtpd_relay_restrictions=permit_sasl_authenticated,reject'

$ postconf -Mf submission/inet
submission inet  n       -       n       -       -       smtpd
    -o syslog_name=postfix/submission
    -o smtpd_tls_security_level=encrypt
    -o smtpd_sasl_auth_enable=yes
    -o smtpd_relay_restrictions=permit_sasl_authenticated,reject

$ sudo postfix reload
postfix/postfix-script: refreshing the Postfix mail system
```

- **`smtpd_tls_chain_files`** and **`smtpd_tls_security_level = may`** are *Relaying and security*'s STARTTLS, for every `smtpd`.
- **`smtpd_sasl_type = dovecot`** asks Dovecot, rather than Cyrus SASL, Postfix's other choice; **`smtpd_sasl_path = private/auth`** is the socket, relative to `/var/spool/postfix`, since `smtpd` runs in that chroot.
- **The `unix_listener`** in Dovecot's `service auth` makes that socket, owned by `postfix`, mode `0660`, as `ls` shows: `s` is a socket. Dovecot's auth service is the one that runs `passdb pam`, so a login on port 587 is the same check as on 993.
- **`postconf -M`** adds a service to `master.cf`, as *Postfix* read it: `submission`, from `/etc/services`, port 587, of type `inet`, run by `smtpd`. **`postconf -P`** sets a parameter for that service alone, which `-Mf` shows as its **`-o`** lines:
  - `syslog_name=postfix/submission`, so its log lines say which port;
  - `smtpd_tls_security_level=encrypt`, TLS before anything else;
  - `smtpd_sasl_auth_enable=yes`, `AUTH` offered, which port 25 does not;
  - `smtpd_relay_restrictions=permit_sasl_authenticated,reject`, mail taken only from users who logged in.

`kim` sends to `alex` on `lab2`, as a mail client would, and three more tries that should fail:

```console runnable node=1
$ printf 'From: Kim <kim@north.test>\nTo: Alex <alex@south.test>\nSubject: Through 587\n\nSubmitted.\n' > /tmp/sub.eml

$ curl -sS --ssl-reqd --cacert /srv/ca/root/ca.crt -u kim:Kim-mail-26 --mail-from kim@north.test --mail-rcpt alex@south.test -T /tmp/sub.eml smtp://mail.north.test:587/lab1 && echo sent
sent

$ curl -sS --ssl-reqd --cacert /srv/ca/root/ca.crt --mail-from kim@north.test --mail-rcpt alex@south.test -T /tmp/sub.eml smtp://mail.north.test:587/lab1
curl: (55) RCPT failed: 554

$ curl -sS --mail-from kim@north.test --mail-rcpt alex@south.test -T /tmp/sub.eml smtp://mail.north.test:587/lab1
curl: (55) MAIL failed: 530

$ curl -sS --ssl-reqd --cacert /srv/ca/root/ca.crt -u kim:wrong --mail-from kim@north.test --mail-rcpt alex@south.test -T /tmp/sub.eml smtp://mail.north.test:587/lab1
curl: (67) Login denied

$ sudo grep -F 'postfix/submission' /var/log/mail.log | grep -e 'sasl_' -e 'reject:' | cut -d ' ' -f 3-
postfix/submission/smtpd[1412]: 3D96C135: client=lab1[10.200.1.2], sasl_method=PLAIN, sasl_username=kim
postfix/submission/smtpd[1412]: NOQUEUE: reject: RCPT from lab1[10.200.1.2]: 554 5.7.1 <alex@south.test>: Recipient address rejected: Access denied; from=<kim@north.test> to=<alex@south.test> proto=ESMTP helo=<lab1>
postfix/submission/smtpd[1412]: warning: lab1[10.200.1.2]: SASL PLAIN authentication failed: (reason unavailable), sasl_username=kim
```

- **`--ssl-reqd`** makes curl use STARTTLS, and fail if it cannot; **`-u`** logs in with `AUTH`. With both, the message is taken: `sent`.
- **TLS without a login**: `554` at `RCPT`, `Access denied`, from `permit_sasl_authenticated,reject`. On the submission port, nobody sends without logging in, not even to a local user.
- **No TLS**: `530` at `MAIL`, Postfix's `Must issue a STARTTLS command first`, from `encrypt`.
- **A wrong password**: `(67)`, and Postfix's warning, with the user name tried.
- The log line of the message taken has **`sasl_method=PLAIN, sasl_username=kim`**: who sent it, which is how a server traces a user whose password was stolen and used for spam.

Postfix delivered it to `lab2` as in *How email moves*. On node 2:

```console runnable node=2
$ sudo grep -e '^From:' -e '^Subject:' -e 'ESMTPSA' /var/mail/alex
	by mail.north.test (Postfix) with ESMTPSA id 3D96C135
From: Kim <kim@north.test>
Subject: Through 587
```

`lab1`'s `Received:` line says **`ESMTPSA`**: ESMTP, with TLS, `S`, from a client that logged in, `A`. Which user it was is in `lab1`'s log, not in the message; `smtpd_sasl_authenticated_header = yes` would add the name to the header, for every receiver to read.

Port **465**, **submissions**, is the same with TLS from the first byte, as 993 is for IMAP, and RFC 8314 prefers it for the same reason. In Postfix it is a second service in `master.cf` with `-o smtpd_tls_wrappermode=yes` added. Dovecot has a submission service of its own, in `10-master.conf`, which takes a client's mail and passes it on to an MTA; it runs only with the `dovecot-submissiond` package, which `lab1` does not have, and Postfix's submission is the usual one.

## Mail clients

A mail client, Thunderbird, a phone's mail app or `mutt` in a terminal, needs the same handful of settings for any server, here for `kim`:

| Setting | Value |
| --- | --- |
| Incoming server | `mail.north.test`, IMAP, port `993`, SSL/TLS |
| Outgoing server | `mail.north.test`, SMTP, port `587`, STARTTLS, or `465`, SSL/TLS |
| User name | `kim`, the same for both |
| Password | `kim`'s password, normal, sent inside TLS |

Many clients find these by themselves from the address, by trying the usual names, `imap.`, `mail.` and `smtp.` before the domain, or from DNS `SRV` records such as `_imaps._tcp.north.test` and `_submission._tcp.north.test`, from RFC 6186. `mutt`, and `neomutt`, its successor, take the same settings as URLs: `mutt -f imaps://kim@mail.north.test/` reads the inbox, and `set smtp_url = "smtp://kim@mail.north.test:587/"` with `set ssl_starttls = yes` in `~/.muttrc` sends. The lab machine has no full-screen mail client, and `curl` showed each step one at a time. `mailx`, from *How email moves*, reads only local mailboxes.

## Courier

**Courier IMAP** is the other IMAP and POP3 server still found on Linux, from the Courier mail server, with its own MTA too. It serves only Maildir, and keeps each part in its own daemon and file:

- **`/etc/courier/imapd`** and **`/etc/courier/imapd-ssl`**: the IMAP server and its TLS port, with settings such as `MAXDAEMONS`, `ADDRESS` and `PORT`, and `TLS_CERTFILE` for the certificate; `/etc/courier/pop3d` and `pop3d-ssl` are POP3's.
- **`authdaemond`** checks every login, from the modules listed in **`/etc/courier/authdaemonrc`**'s `authmodulelist`, such as `authpam`, `authuserdb`, `authmysql` and `authldap`; **`authtest kim`** asks it what it knows of a user, as `doveadm user` does.
- **`makeuserdb`** builds Courier's own user database from `/etc/courier/userdb`, for mail users who are not Linux users.
- **`maildirmake`** makes a Maildir, and `maildirmake -f Boss ~/Maildir` a folder in one.

Dovecot reads the Maildirs Courier wrote, and comes with a script to carry over Courier's subscriptions and UIDs, which is how most servers moved from one to the other. Its IMAP folders, `.Boss` in the Maildir, are named as Courier's are.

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
- **A setting edited in `conf.d` and overridden in `local.conf`.** `local.conf` is read last and wins; `doveconf -n` shows the value Dovecot uses, and `doveconf -n` after every change shows whether it took.
- **Reloading after a typo.** `systemctl reload dovecot` with a file that does not read leaves Dovecot on its old settings, or stopped after a restart; run `doveconf -n >/dev/null` first, which names the file and line.
- **The certificate without its chain.** Dovecot sends only what `ssl_server_cert_file` holds; with the server's certificate alone, clients that do not have the issuing CA fail to verify. Give it the chain file.
- **IMAP or POP3 open in clear text to the internet.** A client set to plain port 143 or 110 sends its password at the first try, before the server refuses it; give clients 993 and 995, and keep `ssl = required`.
- **A `FETCH` with `BODY[...]` in a script that should only look.** It marks every message read; `BODY.PEEK[...]` does not.
- **`doveadm expunge` with a query that matches more than meant.** It deletes for good; run `doveadm search` with the same query first.
- **The auth socket outside Postfix's chroot, or with the wrong owner.** `smtpd_sasl_path` is relative to `/var/spool/postfix`, and the socket must be readable by `postfix`; otherwise every `AUTH` fails with `SASL authentication failure` in the log.
- **Relaying for logged-in users on port 25 too.** Port 25 is where other servers deliver; `AUTH` and `permit_sasl_authenticated` belong on 587 and 465, which is why they are set with `-o` there.
```

```quiz
id: ip-local-conf
question: "`conf.d/10-ssl.conf` has `ssl = yes`, and `local.conf` has `ssl = required`. What does `doveconf -h ssl` print?"
options:
  - text: "`required`, since `dovecot.conf` includes `local.conf` after `conf.d`"
    correct: true
  - "`yes`, since `conf.d` is the package's own"
  - "An error: a setting set twice"
  - "`yes required`"
explain: "A setting read later replaces the one before it, and `!include_try local.conf` is the last line of `dovecot.conf`."
```

```quiz
id: ip-ports
question: "A client is set to IMAP on port 993. How does its session start?"
options:
  - text: "With TLS, before the server's greeting"
    correct: true
  - "In clear text, until the client sends `STARTTLS`"
  - "With a `LOGIN`, then TLS"
  - "With POP3's `STLS`"
explain: "993 is IMAPS, IMAP in TLS from the first byte. Port 143 is plain IMAP, where TLS starts only with `STARTTLS`."
```

```quiz
id: ip-cleartext
question: "Dovecot has Ubuntu's `ssl = yes`. A client on another machine connects to port 143 and sends `LOGIN` with a password, without `STARTTLS`. What happens?"
options:
  - text: "The login is refused, and the password has already crossed the network in clear"
    correct: true
  - "The login works, since `ssl = yes` only offers TLS"
  - "The server starts TLS by itself"
  - "The connection is refused before the greeting"
explain: "`auth_allow_cleartext = no`, the default, refuses passwords on a plain connection from another machine, and the greeting says `LOGINDISABLED`. The client sent it anyway."
```

```quiz
id: ip-peek
question: "Which `FETCH` reads a message's `Subject:` without marking the message read?"
options:
  - text: "`FETCH 1 BODY.PEEK[HEADER.FIELDS (SUBJECT)]`"
    correct: true
  - "`FETCH 1 BODY[HEADER.FIELDS (SUBJECT)]`"
  - "`FETCH 1 (FLAGS -\\Seen)`"
  - "`SELECT INBOX` and `FETCH 1 BODY[]`"
explain: "`BODY[...]` sets `\\Seen`; `BODY.PEEK[...]` returns the same data and leaves the flags as they were."
```

```quiz
id: ip-imap-pop3
question: "A user reads mail on a phone and a laptop, and wants both to show the same folders and which messages are read. Which protocol suits them?"
options:
  - text: "IMAP"
    correct: true
  - "POP3"
  - "SMTP"
  - "LMTP"
explain: "IMAP keeps mailboxes and flags on the server, for every client. POP3 downloads to one client, with only an inbox and no flags kept."
```

```quiz
id: ip-doveadm-user
question: "A user cannot log in over IMAP. Which command shows whether Dovecot knows the user and where their mail is?"
options:
  - text: "`doveadm user kim`"
    correct: true
  - "`doveconf -n kim`"
  - "`doveadm who kim`"
  - "`doveadm mailbox status kim`"
explain: "`doveadm user` asks the userdb, as a login would: UID, GID, home and mail location. `doveadm auth test` then checks the password."
```

```quiz
id: ip-587
question: "On the submission port, set as in this lesson, a client starts TLS and sends a message for a local user without logging in. What does Postfix answer?"
options:
  - text: "`554` at `RCPT`, since only users who logged in are permitted"
    correct: true
  - "`250`, since local users take mail from anyone"
  - "`530` at `MAIL`, since TLS is missing"
  - "`454`, try again later"
explain: "`smtpd_relay_restrictions=permit_sasl_authenticated,reject` on that port rejects every recipient for a client that has not logged in, local ones too."
```

```quiz
id: ip-sasl-path
question: "`main.cf` has `smtpd_sasl_type = dovecot` and `smtpd_sasl_path = private/auth`. Where must Dovecot's auth socket be?"
options:
  - text: "`/var/spool/postfix/private/auth`, since `smtpd` runs chrooted in `/var/spool/postfix`"
    correct: true
  - "`/private/auth`"
  - "`/run/dovecot/private/auth`"
  - "`/etc/postfix/private/auth`"
explain: "The path is relative to Postfix's queue directory, the chroot `smtpd` runs in, so Dovecot's `unix_listener` is made there, for user `postfix`."
```

```task
id: ip-imaps
title: IMAPS with the lab's certificate
goal: |
  `lab1` runs Dovecot as *Delivery and filtering* left it, and `kim` has the password `Kim-mail-26`. The lab's CA has issued `/etc/ssl/lab/mail.north.test.chain.crt` and its key, `/etc/ssl/lab/mail.north.test.key`. Make Dovecot serve IMAPS with that certificate, so that a client trusting the lab's CA verifies `mail.north.test`, and refuse every login that has not started TLS.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/mail-lab dovecot; useradd -m -s /bin/bash kim; echo kim:Kim-mail-26 | chpasswd; /usr/local/lib/lab/tls-lab; /usr/local/lib/lab/tls-lab issue mail.north.test' >/dev/null 2>&1
hints:
  - 'Add your settings to `/etc/dovecot/local.conf`, which is read last.'
  - '`ssl_server_cert_file` takes the chain file, and `ssl_server_key_file` the key.'
  - '`ssl = required`, then `sudo systemctl reload dovecot`; `sudo doveconf -n` shows what took.'
checks:
  - name: IMAPS verifies with the lab's CA and logs kim in
    timeout: 30
    run: |
      lab run 'curl -sS --cacert /srv/ca/root/ca.crt -u kim:Kim-mail-26 imaps://mail.north.test/ 2>&1 | grep -o INBOX'
    expect: "INBOX"
  - name: TLS is required for every login
    run: |
      lab run 'doveconf -h ssl'
    expect: "required"
solution: |
  lab run 'printf "%s\n" "ssl = required" "ssl_server_cert_file = /etc/ssl/lab/mail.north.test.chain.crt" "ssl_server_key_file = /etc/ssl/lab/mail.north.test.key" >> /etc/dovecot/local.conf && systemctl reload dovecot'
```

```task
id: ip-submission
title: A submission port
goal: |
  `lab1` runs Postfix and Dovecot as in this lesson, `kim` has the password `Kim-mail-26`, and Postfix's `smtpd` already offers STARTTLS with the lab's certificate. Make Postfix take mail on the submission port, 587, only over TLS and only from users who have logged in with their Dovecot password, and relay their mail to any domain. Port 25 stays as it is.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/mail-lab dovecot; useradd -m -s /bin/bash kim; echo kim:Kim-mail-26 | chpasswd; /usr/local/lib/lab/tls-lab; /usr/local/lib/lab/tls-lab issue mail.north.test; postconf -e "smtpd_tls_chain_files = /etc/ssl/lab/mail.north.test.key, /etc/ssl/lab/mail.north.test.chain.crt" "smtpd_tls_security_level = may"; postfix reload' >/dev/null 2>&1
hints:
  - 'Dovecot makes the socket Postfix asks: a `unix_listener` in `service auth`, at `/var/spool/postfix/private/auth`, for user and group `postfix`, mode `0660`.'
  - '`smtpd_sasl_type = dovecot` and `smtpd_sasl_path = private/auth` in `main.cf`.'
  - '`postconf -M` adds the `submission` service, and `postconf -P` its `smtpd_tls_security_level`, `smtpd_sasl_auth_enable` and `smtpd_relay_restrictions`.'
checks:
  - name: kim logs in over TLS and sends to another domain
    timeout: 30
    run: |
      lab run 'i=0; until { ss -ltn | grep -q ":587 "; } && [ -S /var/spool/postfix/private/auth ] || [ $i -ge 100 ]; do i=$((i+1)); sleep 0.1; done; printf "Subject: check\n\nx\n" > /tmp/check.eml; curl -sS --ssl-reqd --cacert /srv/ca/root/ca.crt -u kim:Kim-mail-26 --mail-from kim@north.test --mail-rcpt someone@south.test -T /tmp/check.eml smtp://mail.north.test:587/check && echo sent'
    expect: "sent"
  - name: without a login, no recipient is taken
    timeout: 30
    run: |
      lab run 'printf "Subject: check\n\nx\n" > /tmp/check.eml; curl -sS --ssl-reqd --cacert /srv/ca/root/ca.crt --mail-from kim@north.test --mail-rcpt kim@north.test -T /tmp/check.eml smtp://mail.north.test:587/check 2>&1 | grep -o "RCPT failed"'
    expect: "RCPT failed"
  - name: without TLS, nothing is sent
    timeout: 30
    run: |
      lab run 'printf "Subject: check\n\nx\n" > /tmp/check.eml; curl -sS --mail-from kim@north.test --mail-rcpt kim@north.test -T /tmp/check.eml smtp://mail.north.test:587/check >/dev/null 2>&1 && echo sent || echo refused'
    expect: "refused"
solution: |
  lab run 'printf "%s\n" "service auth {" "  unix_listener /var/spool/postfix/private/auth {" "    user = postfix" "    group = postfix" "    mode = 0660" "  }" "}" >> /etc/dovecot/local.conf && systemctl restart dovecot && postconf -e "smtpd_sasl_type = dovecot" "smtpd_sasl_path = private/auth" && postconf -M submission/inet="submission inet n - n - - smtpd" && postconf -P "submission/inet/smtpd_tls_security_level=encrypt" "submission/inet/smtpd_sasl_auth_enable=yes" "submission/inet/smtpd_relay_restrictions=permit_sasl_authenticated,reject" && postfix reload'
```

```task
id: ip-move
title: Kim's mail, tidied
goal: |
  `kim` on `lab1` has four messages in the inbox: two from `boss@south.test`, one whose subject contains `lottery`, and one from Alex. With `doveadm`, as `root`, move both messages from `boss@south.test` into a new mailbox of `kim`'s called `Boss`, and delete the lottery message. Alex's stays in the inbox.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/mail-lab dovecot; useradd -m -s /bin/bash kim; printf "From: Boss <boss@south.test>\nTo: kim@north.test\nSubject: The plan\n\nx\n" | sendmail -f boss@south.test kim; printf "From: Boss <boss@south.test>\nTo: kim@north.test\nSubject: The budget\n\nx\n" | sendmail -f boss@south.test kim; printf "From: win@south.test\nTo: kim@north.test\nSubject: The lottery\n\nx\n" | sendmail -f win@south.test kim; printf "From: Alex <alex@north.test>\nTo: kim@north.test\nSubject: Lunch\n\nx\n" | sendmail -f alex@north.test kim; i=0; until [ "$(doveadm search -u kim mailbox INBOX ALL 2>/dev/null | wc -l)" -ge 4 ] || [ $i -ge 100 ]; do i=$((i+1)); sleep 0.1; done' >/dev/null 2>&1
hints:
  - '`doveadm mailbox create -u kim Boss` makes the mailbox.'
  - '`doveadm move -u kim Boss mailbox INBOX FROM boss@south.test` moves by a search query.'
  - '`doveadm search` with a query shows what `doveadm expunge` with the same query would delete.'
checks:
  - name: Boss has both, the inbox only Alex's, and the lottery is gone
    run: |
      lab run 'echo "$(doveadm search -u kim mailbox Boss FROM boss@south.test 2>/dev/null | wc -l) $(doveadm search -u kim mailbox INBOX FROM boss@south.test | wc -l) $(doveadm search -u kim SUBJECT lottery | wc -l) $(doveadm search -u kim mailbox INBOX ALL | wc -l)"'
    expect: "2 0 0 1"
solution: |
  lab run 'doveadm mailbox create -u kim Boss && doveadm move -u kim Boss mailbox INBOX FROM boss@south.test && doveadm expunge -u kim mailbox INBOX SUBJECT lottery'
```
