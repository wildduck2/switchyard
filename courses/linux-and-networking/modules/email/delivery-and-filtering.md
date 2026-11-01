---
id: delivery-and-filtering
title: "Delivery and filtering"
summary: "Where a message ends up: Postfix's `local` writing an mbox in `/var/mail` and then a Maildir in the user's home, Dovecot's LMTP taking over the delivery, and a user's Sieve script that files, copies, refuses, drops and answers mail by its sender, recipient, headers and size, tried with `sieve-test` before it runs, with procmail, the filter Sieve replaced."
minutes: 50
objectives:
  - Read an mbox, say how its messages are separated and locked, and where Postfix's `local` writes it
  - Deliver to a Maildir with `home_mailbox`, and read its `tmp`, `new` and `cur` and its file names
  - Hand Postfix's local delivery to Dovecot's LMTP with `mailbox_transport`
  - Write a Sieve script with the `address`, `envelope`, `header`, `size` and `exists` tests and their match types, and check it with `sievec` and `sieve-test`
  - Use Sieve's `keep`, `fileinto`, `redirect`, `reject`, `discard`, `stop` and `vacation`, and say how each treats the implicit keep
  - Say what procmail does, and how its recipes compare to Sieve
sources:
  - title: "LPI 211.2: Managing E-Mail Delivery"
    url: https://wiki.lpi.org/wiki/LPIC-2_Objectives_V4.5#211.2_Managing_E-Mail_Delivery_.28weight:_2.29
  - title: "Postfix local(8)"
    url: https://www.postfix.org/local.8.html
  - title: "Postfix: home_mailbox, mailbox_transport and mailbox_delivery_lock in postconf(5)"
    url: https://www.postfix.org/postconf.5.html
  - title: "Postfix and Dovecot LMTP"
    url: https://doc.dovecot.org/2.4.2/howto/lmtp/postfix.html
  - title: "Dovecot Pigeonhole Sieve"
    url: https://doc.dovecot.org/2.4.2/core/plugins/sieve.html
  - title: "Dovecot Maildir mailbox format"
    url: https://doc.dovecot.org/2.4.2/core/config/mailbox_formats/maildir.html
  - title: "Dovecot mbox mailbox format"
    url: https://doc.dovecot.org/2.4.2/core/config/mailbox_formats/mbox.html
  - title: "RFC 5228: Sieve: An Email Filtering Language"
    url: https://www.rfc-editor.org/rfc/rfc5228
  - title: "RFC 5230: Sieve Email Filtering: Vacation Extension"
    url: https://www.rfc-editor.org/rfc/rfc5230
  - title: "RFC 5231: Sieve Email Filtering: Relational Extension"
    url: https://www.rfc-editor.org/rfc/rfc5231
  - title: "procmailrc(5)"
    url: https://manpages.debian.org/unstable/procmail/procmailrc.5.en.html
resources:
  - title: "Using Maildir format"
    url: https://cr.yp.to/proto/maildir.html
    kind: spec
    note: "Maildir's own description by its author: why a message is written in `tmp` and renamed into `new`, and how its file names are made unique."
  - title: "IANA: Sieve Extensions"
    url: https://www.iana.org/assignments/sieve-extensions/sieve-extensions.xhtml
    kind: reference
    note: "Every registered Sieve extension, with the RFC that defines it: the names a script can `require`."
  - title: "RFC 5804: A Protocol for Remotely Managing Sieve Scripts"
    url: https://www.rfc-editor.org/rfc/rfc5804
    kind: spec
    note: "ManageSieve, the protocol on port 4190 that mail clients use to upload, check and activate a user's scripts."
  - title: "procmailex(5)"
    url: https://manpages.debian.org/unstable/procmail/procmailex.5.en.html
    kind: reference
    note: "procmail's own examples, for reading the `.procmailrc` an older server still has."
---

## mbox

When Postfix's `local` delivers a message to a user, *Postfix* showed it ending up in `/var/mail`. That file is an **mbox**: every message the user has, one after the other, in one file. On node 1, `lab1` gets Postfix and two users, and `kim` gets two messages, the second with a line in its body starting with `From`:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/mail-lab postfix

$ sudo useradd -m -s /bin/bash kim 2>/dev/null

$ sudo useradd -m -s /bin/bash alex 2>/dev/null

$ echo "The first." | mail -s "One" kim

$ printf 'Subject: Two\n\nFrom here on, this line starts with From.\n' | sendmail kim

$ sudo cat /var/mail/kim
From learner@north.test  Sun Nov  1 03:47:18 2026
Return-Path: <learner@north.test>
X-Original-To: kim
Delivered-To: kim@north.test
Received: by mail.north.test (Postfix, from userid 1000)
	id 950B3C2; Sun, 01 Nov 2026 03:47:18 +0000 (UTC)
To: kim@north.test
Subject: One
MIME-Version: 1.0
Content-Type: text/plain; charset="UTF-8"
Content-Transfer-Encoding: 8bit
Message-Id: <20261101034718.950B3C2@mail.north.test>
Date: Sun, 01 Nov 2026 03:47:18 +0000 (UTC)
From: learner@north.test

The first.

From learner@north.test  Sun Nov  1 03:47:18 2026
Return-Path: <learner@north.test>
X-Original-To: kim
Delivered-To: kim@north.test
Received: by mail.north.test (Postfix, from userid 1000)
	id B7E80C8; Sun, 01 Nov 2026 03:47:18 +0000 (UTC)
Subject: Two
Message-Id: <20261101034718.B7E80C8@mail.north.test>
Date: Sun, 01 Nov 2026 03:47:18 +0000 (UTC)
From: learner@north.test

>From here on, this line starts with From.
```

- Each message begins with a **`From `** line, with no colon: the envelope sender and the time it arrived. It is not a header; it is what separates one message from the one before, and it is all that does.
- The **`Return-Path:`**, `X-Original-To:` and `Delivered-To:` headers are `local`'s: the envelope sender, the address the message was sent to, and the one it was delivered to.
- A line in a body that starts with `From ` would look like the start of the next message, so `local` writes it as **`>From `**. Readers that know mbox take one `>` off again; the rest show it.

One file for everything is simple, and it has costs. Two programs writing at once, `local` delivering while a mail client deletes a message, would corrupt it, so every writer **locks** it first:

```console runnable node=1
$ ls -ld /var/mail
drwxrwsr-x 1 root mail 60 Nov  1 03:47 /var/mail

$ ls -l /var/mail
total 4
-rw------- 1 kim mail 919 Nov  1 03:47 kim

$ postconf mail_spool_directory home_mailbox mailbox_command mailbox_delivery_lock
mail_spool_directory = /var/mail
home_mailbox =
mailbox_command =
mailbox_delivery_lock = fcntl, dotlock
```

- **`mailbox_delivery_lock = fcntl, dotlock`**: `local` takes a kernel lock on the file with `fcntl`, and a **dotlock**, a file `kim.lock` made beside it, which is the one lock every program, and every NFS client, understands. A dotlock is a file in `/var/mail`, so the directory is group **`mail`**, writable by the group, with the setgid bit, `s`, so that its files stay in the group, and mail clients that make dotlocks run as group `mail`.
- Each mbox is the user's, group `mail`, mode `600`.
- **`mail_spool_directory`** is where `local` writes them; **`home_mailbox`**, empty, would put the mailbox in the user's home instead; **`mailbox_command`**, empty, would hand delivery to a program such as procmail.

Deleting one message means rewriting the file from that point on, and a mail server reading a large mbox reads it all to find one message. Both are why Maildir was made.

## Maildir

A **Maildir** is a directory, and each message is a file of its own. Postfix's `local` writes one when `home_mailbox` ends in a slash. On node 1:

```console runnable node=1
$ sudo postconf -e 'home_mailbox = Maildir/'

$ sudo postfix reload
postfix/postfix-script: refreshing the Postfix mail system

$ echo "The third." | mail -s "Three" kim

$ sudo find /home/kim/Maildir | sort
/home/kim/Maildir
/home/kim/Maildir/cur
/home/kim/Maildir/new
/home/kim/Maildir/new/1793504841.V97IcfM574510.lab1
/home/kim/Maildir/tmp

$ sudo sh -c 'cat /home/kim/Maildir/new/*'
Return-Path: <learner@north.test>
X-Original-To: kim
Delivered-To: kim@north.test
Received: by mail.north.test (Postfix, from userid 1000)
	id 8B6A0CC; Sun, 01 Nov 2026 03:47:21 +0000 (UTC)
To: kim@north.test
Subject: Three
MIME-Version: 1.0
Content-Type: text/plain; charset="UTF-8"
Content-Transfer-Encoding: 8bit
Message-Id: <20261101034721.8B6A0CC@mail.north.test>
Date: Sun, 01 Nov 2026 03:47:21 +0000 (UTC)
From: learner@north.test

The third.
```

`kim`'s home is `750` and the Maildir `700`, so only `kim` and root read it, and `sudo sh -c` is a shell as root, which expands the `*`. Without the slash, `home_mailbox = Maildir` is an mbox file called `Maildir` in the home. A Maildir has three directories:

- **`tmp`**: a message is written here first, under a name nobody else uses.
- **`new`**: once it is all on disk, it is renamed here. A rename is atomic, so a reader sees a whole message or none, and no locks are needed, which is why Maildir works on NFS.
- **`cur`**: a mail client moves a message here once it has seen it, and adds its flags to the name after **`:2,`**: `S` seen, `R` replied, `F` flagged, `T` trashed, `D` draft, `P` passed on.

The name is made to be unique: the time in seconds, then a part for the delivery, here `V` the device and `I` the inode of the file in hex and `M` the microseconds, then the machine's name. Dovecot's names add `,S=` the size and `,W=` the size with CRLF line ends, so that it need not read a file to know them. Folders are directories inside, a dot and the folder's name, `.Lists`, each with its own `tmp`, `new` and `cur`: the **Maildir++** layout Dovecot and Courier use. The message itself has no `From ` line and needs no `>From`; mbox's `Return-Path:` and `Delivered-To:` are there as before.

`mail` reads mbox only. Mail in a Maildir is read through an IMAP server, the subject of *IMAP and POP3*, or a client that opens Maildirs, such as `mutt`.

## Delivery by Dovecot

Postfix's `local` delivers, but it does not filter, and when an IMAP server serves the same Maildir, it has to notice messages it did not write. **Dovecot**, the IMAP server of *IMAP and POP3*, has its own delivery agent, which takes mail over **LMTP**, the Local Mail Transfer Protocol: SMTP for the last hop, with an answer for each recipient. It writes into the store Dovecot reads, updates Dovecot's indexes as it goes, and runs the user's **Sieve** script.

Ubuntu's Dovecot reads `/etc/dovecot/local.conf` after all its other settings, the place for a site's own, which *IMAP and POP3* reads in full. On node 1:

```console runnable node=1
$ sudo tee /etc/dovecot/local.conf >/dev/null <<'EOF'
> mail_driver = maildir
> mail_path = ~/Maildir
> mail_inbox_path = ~/Maildir
> protocol lmtp {
>   mail_plugins {
>     sieve = yes
>   }
> }
> sieve_script personal {
>   driver = file
>   path = ~/sieve
>   active_path = ~/.dovecot.sieve
> }
> service lmtp {
>   unix_listener /var/spool/postfix/private/dovecot-lmtp {
>     user = postfix
>     group = postfix
>     mode = 0600
>   }
> }
> EOF

$ sudo systemctl enable --now dovecot
Synchronizing state of dovecot.service with SysV service script with /usr/lib/systemd/systemd-sysv-install.
Executing: /usr/lib/systemd/systemd-sysv-install enable dovecot
Created symlink '/etc/systemd/system/multi-user.target.wants/dovecot.service' → '/usr/lib/systemd/system/dovecot.service'.

$ printf 'sales: kim\n' | sudo tee -a /etc/aliases
sales: kim

$ sudo newaliases
```

- **`mail_driver = maildir`**, **`mail_path`** and **`mail_inbox_path`**: users' mail is a Maildir, `~/Maildir`, and the inbox is its top, where Postfix wrote. Ubuntu's own default is mbox, `/var/mail` for the inbox.
- **`mail_plugins { sieve = yes }`** in **`protocol lmtp`**: LMTP runs Sieve on each message it delivers.
- **`sieve_script personal`**: each user's scripts are in `~/sieve`, and **`active_path`**, `~/.dovecot.sieve`, is a link to the one that runs.
- **`service lmtp`**'s **`unix_listener`**: a socket inside Postfix's queue directory, `private/dovecot-lmtp`, for Postfix's `lmtp` client, which runs chrooted there; only user `postfix` may use it.

`sales` is now an alias for `kim`. Postfix hands each local user's mail over with **`mailbox_transport`**: `local` still reads aliases and `.forward` files, and passes what is left to Dovecot. On node 1:

```console runnable node=1
$ sudo postconf -e 'mailbox_transport = lmtp:unix:private/dovecot-lmtp'

$ sudo postfix reload
postfix/postfix-script: refreshing the Postfix mail system

$ echo "The fourth." | mail -s "Four" kim

$ sudo grep -F 'kim' /var/log/mail.log | tail -n 3
2026-11-01T03:47:31.578812+00:00 lab1 postfix/local[918]: 8C812DC: passing <kim@north.test> to transport=lmtp
2026-11-01T03:47:31.593605+00:00 lab1 dovecot: lmtp(kim)<920><pm4AI1O25mqYAwAAQ32ufw>: msgid=<20261101034731.8C812DC@mail.north.test>: saved mail to INBOX
2026-11-01T03:47:31.593747+00:00 lab1 postfix/lmtp[919]: 8C812DC: to=<kim@north.test>, orig_to=<kim>, relay=mail.north.test[private/dovecot-lmtp], delay=0.02, delays=0.01/0/0.01/0.01, dsn=2.0.0, status=sent (250 2.0.0 <kim@north.test> pm4AI1O25mqYAwAAQ32ufw Saved)

$ sudo doveadm fetch -u kim 'uid hdr.subject' mailbox INBOX ALL
uid: 1
hdr.subject: Four


uid: 2
hdr.subject: Three
```

`local` passed the message to the `lmtp` transport, Dovecot's `lmtp(kim)` saved it to the inbox, and Postfix's `lmtp` client logged Dovecot's `250 ... Saved`. **`doveadm fetch`**, one of the commands of *IMAP and POP3*, lists what Dovecot has in `kim`'s inbox: both messages, the one Postfix wrote and the one Dovecot did, each with its **UID**, the number IMAP knows it by. **`virtual_transport`** does the same for virtual mailbox domains, whose users have no account on the machine.

## Sieve

**Sieve**, RFC 5228, is a language for filtering mail, run by the server as each message is delivered, so that it works whichever client, or none, the user has. A script is the user's own, so the rest is done as `kim`. On node 1:

```console runnable node=1
$ sudo -iu kim
Ubuntu 26.04 LTS

$ mkdir sieve

$ cat > sieve/rules.sieve <<'EOF'
> require ["fileinto", "mailbox", "envelope", "reject", "vacation"];
> # too big: refused, and the sender told why
> if size :over 100K {
>   reject "Messages over 100 KB are refused here; send a link instead.";
>   stop;
> }
> # junk: dropped, with no answer
> if header :contains "subject" ["lottery", "you have won"] {
>   discard;
>   stop;
> }
> # mailing lists: a folder of their own
> if exists "list-id" {
>   fileinto :create "Lists";
>   stop;
> }
> # the boss: filed, and a copy to alex
> if envelope :is "from" "boss@south.test" {
>   fileinto :create "Boss";
>   redirect "alex@north.test";
>   stop;
> }
> # mail for sales: filed, and in the inbox too
> if address :localpart :is ["to", "cc"] "sales" {
>   fileinto :create "Sales";
>   keep;
>   stop;
> }
> # the rest: kept, and answered once a week per sender
> vacation :days 7 :subject "Away until Monday" "I am away until Monday, and will read your message then.";
> EOF

$ sievec sieve/rules.sieve

$ ls sieve
rules.sieve  rules.svbin
```

A script is a list of commands, each ending in `;`. **`require`** names the extensions it uses beyond the base: here **`fileinto`**, **`mailbox`** for `:create`, **`envelope`**, **`reject`** and **`vacation`**. **`if`**, with **`elsif`** and **`else`**, runs a block when its test is true. **`sievec`** compiles a script and reports its errors; Dovecot keeps the result, **`rules.svbin`**, and compiles again whenever the script changes.

### Tests and comparisons

A test is a condition on the message. The ones here:

| Test | True when |
| ---- | --------- |
| `address :localpart :is ["to", "cc"] "sales"` | an address in the `To:` or `Cc:` header has the local part `sales` |
| `envelope :is "from" "boss@south.test"` | the envelope sender, `MAIL FROM`, is `boss@south.test` |
| `header :contains "subject" ["lottery", "you have won"]` | the `Subject:` header contains either string |
| `size :over 100K` | the message is over 100 KB; `:under` is the other way |
| `exists "list-id"` | the message has a `List-Id:` header |

The conditions combine: **`allof (A, B)`** is true when both are, **`anyof (A, B)`** when either is, and **`not A`** turns one round; **`true`** and **`false`** are tests too. Each comparison has three parts:

- A **match type**: **`:is`**, the whole value; **`:contains`**, a part of it; **`:matches`**, with `*` for any run of characters and `?` for one, `"Invoice *"`; and **`:regex`**, a regular expression, an extension of its own.
- A **comparator**, how two strings compare: **`i;ascii-casemap`**, the default, ignores the case of letters, so `"Invoice *"` matches `invoice 42`; **`i;octet`** compares bytes exactly. The **relational** extension, RFC 5231, adds `:value "gt"`, `"ge"`, `"lt"` and the rest, numbers compared with `:comparator "i;ascii-numeric"`, and `:count` for how many there are.
- For addresses, an **address part**: **`:all`**, the default, **`:localpart`** before the `@`, **`:domain`** after it.

`address` reads the headers, `From:`, `To:`, what the reader sees; `envelope` reads what the sending server said in SMTP, which a header cannot fake and which is not always the same, as with a list, or with a `Bcc:`.

### Trying a script

**`sieve-test`** runs a script on a message in a file and says what it would do, without doing it. **`-f`** gives the envelope sender. As `kim`, a message from the boss:

```console runnable node=1
$ printf 'From: Boss <boss@south.test>\nTo: kim@north.test\nSubject: The plan\n\nHere is the plan.\n' > boss.eml

$ sieve-test -f boss@south.test sieve/rules.sieve boss.eml

Performed actions:

 * store message in folder: Boss
        + create mailbox if it does not exist
 * redirect message to: <alex@north.test>

Implicit keep:

  (none)

sieve-test: Info: final result: success
```

Every message has an **implicit keep**: if nothing in the script says otherwise, it goes to the inbox. **`fileinto`** stores it in a folder instead, and cancels the implicit keep; **`redirect`** sends it on to another address, and cancels it too, so a script with only `redirect` keeps no copy; **`stop`** ends the script there. A message from a lottery, one from Alex, and a large one:

```console runnable node=1
$ printf 'From: win@south.test\nTo: kim@north.test\nSubject: You have won the lottery\n\nMoney.\n' > spam.eml

$ sieve-test sieve/rules.sieve spam.eml

Performed actions:

 * discard

Implicit keep:

  (none)

sieve-test: Info: final result: success

$ printf 'From: Alex <alex@north.test>\nTo: kim@north.test\nSubject: Lunch\n\nLunch on Friday?\n' > lunch.eml

$ sieve-test sieve/rules.sieve lunch.eml

Performed actions:

 * send vacation message:
    => seconds : 604800
    => subject : Away until Monday
    => handle  : I am away until Monday, and will read your message then.Away until Monday<default-from><NO-MIME>

START MESSAGE
I am away until Monday, and will read your message then.
END MESSAGE

Implicit keep:

 * store message in folder: INBOX

sieve-test: Info: final result: success

$ { printf 'From: Alex <alex@north.test>\nTo: kim@north.test\nSubject: Photos\n\n'; head -c 120000 /dev/zero | tr '\0' x | fold -w 76; } > photos.eml

$ sieve-test sieve/rules.sieve photos.eml

Performed actions:

 * reject message with reason: Messages over 100 KB are refused here; send a link instead.

Implicit keep:

  (none)

sieve-test: Info: final result: success
```

- **`discard`** drops the message, with no answer to anyone. It cancels only the implicit keep, as its log line below says: a `fileinto` before it would still store the message.
- **`vacation`** sends the sender an answer, and leaves the implicit keep alone, so the message is still stored. **`:days 7`**, `604800` seconds, is how long it waits before answering the same sender again; **`:subject`** is the answer's subject. This is the vacation extension, RFC 5230, which Dovecot's Pigeonhole implements.
- **`reject`** refuses the message and sends the sender the reason. Here the script stops before `vacation`.
- **`keep`**, the last action left, is the implicit keep said aloud: after a `fileinto`, as in the `sales` rule, it stores a copy in the inbox as well.

### The script at work

**`ln -s`** makes the script the active one, and the messages go through Postfix and Dovecot for real; **`sendmail -f`** gives each its envelope sender. As `kim`:

```console runnable node=1
$ ln -s sieve/rules.sieve .dovecot.sieve

$ sendmail -f boss@south.test kim < boss.eml

$ printf 'From: Shop <news@south.test>\nTo: kim@north.test\nList-Id: Shop news <news.south.test>\nSubject: This week\n\nOffers.\n' | sendmail -f news@south.test kim

$ printf 'From: Alex <alex@north.test>\nTo: sales@north.test\nSubject: An order\n\nTen boxes, please.\n' | sendmail -f alex@north.test sales

$ sendmail -f win@south.test kim < spam.eml

$ sendmail -f alex@north.test kim < lunch.eml

$ sendmail -f alex@north.test kim < photos.eml

$ sendmail -f alex@north.test kim < lunch.eml

$ ls -a Maildir
.   .Boss   .Sales  dovecot-uidlist      dovecot-uidvalidity.6ae6b656  dovecot.index.log       new
..  .Lists  cur     dovecot-uidvalidity  dovecot.index.cache           dovecot.list.index.log  tmp

$ exit
logout
```

Back as `learner`, what Sieve did, and what Alex got:

```console runnable node=1
$ sudo grep -F 'sieve:' /var/log/mail.log
2026-11-01T03:47:44.154915+00:00 lab1 dovecot: lmtp(kim)<920><OfkVCWC25mqYAwAAQ32ufw>: sieve: msgid=<20261101034744.24F2FF2@mail.north.test>: fileinto action: stored mail into mailbox 'Boss'
2026-11-01T03:47:44.158991+00:00 lab1 dovecot: lmtp(kim)<920><OfkVCWC25mqYAwAAQ32ufw>: sieve: msgid=<20261101034744.24F2FF2@mail.north.test>: redirect action: forwarded to <alex@north.test>
2026-11-01T03:47:44.294984+00:00 lab1 dovecot: lmtp(kim)<920><wcRuEWC25mqYAwAAQ32ufw>: sieve: msgid=<20261101034744.4719E118@mail.north.test>: fileinto action: stored mail into mailbox 'Lists'
2026-11-01T03:47:44.425885+00:00 lab1 dovecot: lmtp(kim)<920><efo3GWC25mqYAwAAQ32ufw>: sieve: msgid=<20261101034744.6704F127@mail.north.test>: fileinto action: stored mail into mailbox 'Sales'
2026-11-01T03:47:44.426152+00:00 lab1 dovecot: lmtp(kim)<920><efo3GWC25mqYAwAAQ32ufw>: sieve: msgid=<20261101034744.6704F127@mail.north.test>: stored mail into mailbox 'INBOX'
2026-11-01T03:47:44.560785+00:00 lab1 dovecot: lmtp(kim)<920><UYZTIWC25mqYAwAAQ32ufw>: sieve: msgid=<20261101034744.884DD13A@mail.north.test>: discard action: Marked message to be discarded if not explicitly delivered (discard action)
2026-11-01T03:47:44.727363+00:00 lab1 dovecot: lmtp(kim)<920><sYTrKmC25mqYAwAAQ32ufw>: sieve: msgid=<20261101034744.AF88813C@mail.north.test>: vacation action: sent vacation response to <alex@north.test>
2026-11-01T03:47:44.727600+00:00 lab1 dovecot: lmtp(kim)<920><sYTrKmC25mqYAwAAQ32ufw>: sieve: msgid=<20261101034744.AF88813C@mail.north.test>: stored mail into mailbox 'INBOX'
2026-11-01T03:47:44.885366+00:00 lab1 dovecot: lmtp(kim)<920><KUVjNGC25mqYAwAAQ32ufw>: sieve: msgid=<20261101034744.D6240149@mail.north.test>: reject action: rejected message from <alex@north.test> (reject)
2026-11-01T03:47:45.042909+00:00 lab1 dovecot: lmtp(kim)<920><seNpAmG25mqYAwAAQ32ufw>: sieve: msgid=<20261101034745.0993514F@mail.north.test>: vacation action: discarded duplicate vacation response to <alex@north.test>
2026-11-01T03:47:45.043134+00:00 lab1 dovecot: lmtp(kim)<920><seNpAmG25mqYAwAAQ32ufw>: sieve: msgid=<20261101034745.0993514F@mail.north.test>: stored mail into mailbox 'INBOX'

$ sudo doveadm fetch -u kim 'mailbox hdr.subject' ALL
mailbox: Sales
hdr.subject: An order


mailbox: Lists
hdr.subject: This week


mailbox: Boss
hdr.subject: The plan


mailbox: INBOX
hdr.subject: Four


mailbox: INBOX
hdr.subject: Three


mailbox: INBOX
hdr.subject: An order


mailbox: INBOX
hdr.subject: Lunch


mailbox: INBOX
hdr.subject: Lunch

$ sudo doveadm fetch -u alex 'hdr.from hdr.subject' mailbox INBOX ALL
hdr.from: Boss <boss@south.test>
hdr.subject: The plan


hdr.from: <kim@north.test>
hdr.subject: Away until Monday


hdr.from: Postmaster <postmaster@lab1>
hdr.subject: Rejected: Photos
```

Each message did what `sieve-test` said: the boss's in `Boss` and forwarded, the list's in `Lists`, the order in `Sales` and the inbox, the lottery gone. Alex's first lunch got the vacation answer, and the second did not, since one week had not passed: Dovecot keeps who it answered in `~/.dovecot.lda-dupes`. Alex got the boss's message from the `redirect`, the vacation answer from `kim@north.test`, and a `Rejected: Photos` from the server's postmaster. A vacation answer is never sent to a message from `MAILER-DAEMON` or with `Auto-Submitted:`, nor to the user's own address, and by default only when one of the user's addresses is in the message's `To:` or `Cc:`, so that mail to a list does not answer the whole list.

A script that fails does not lose mail: a `fileinto` into a folder that does not exist, without `:create`, logs `Execution of script ... failed, but implicit keep was successful`, and the message goes to the inbox, with the details in `~/.dovecot.sieve.log`. Users edit their scripts from a mail client with **ManageSieve**, RFC 5804, on port `4190`, which Dovecot runs too.

## procmail

Before Sieve, a user's mail went through **procmail**: Postfix ran it as the user, with `mailbox_command = /usr/bin/procmail -a "$EXTENSION"`, and it read `~/.procmailrc`, a list of **recipes**:

```text
MAILDIR=$HOME/Maildir/
DEFAULT=$MAILDIR

:0:
* ^List-Id:.*news\.south\.test
.Lists/

:0
* ^Subject:.*lottery
/dev/null

:0 c
* ^From:.*boss@south\.test
! alex@north.test
```

Each recipe starts with **`:0`**, a second **`:`** to take a lock while it writes, and flags such as **`c`**, a copy, so that the message goes on to the next recipe. Lines starting `*` are its conditions, regular expressions on the headers, all of which must match. The last line is the action: a file, an mbox, or one ending in `/`, a Maildir; `/dev/null`, discarded; `!` and an address, forwarded; `|` and a command, piped to it. A message no recipe takes goes to `DEFAULT`. procmail runs any command the user writes, as the user, and it filters only at delivery; Sieve runs no commands, and its scripts can be edited over ManageSieve, which is why servers moved to it. Many older servers still have a `.procmailrc`, and `procmail` is still packaged; `maildrop`, from Courier, is another filter of the same kind.

## Leaving

```console runnable node=1
$ exit
logout
```

```mistakes
- **`home_mailbox = Maildir` without the slash.** Postfix writes an mbox file called `Maildir`; the slash is what makes it a Maildir.
- **A `fileinto` folder that does not exist.** Without `:create`, from the `mailbox` extension, the script fails and the message goes to the inbox, with the error only in `~/.dovecot.sieve.log`.
- **An extension used without `require`.** `fileinto`, `reject`, `vacation`, `envelope` and the rest are errors unless the script names them first; `sievec` says which.
- **A script written and never made active.** Dovecot runs the one `~/.dovecot.sieve` links to; a file in `~/sieve` alone does nothing.
- **`redirect` alone to forward a copy.** It cancels the implicit keep, so nothing is stored; add `keep`, or use `redirect :copy` from the `copy` extension.
- **`reject` for spam.** It sends an answer to the envelope sender, which in spam is forged, so someone else gets it; `discard`, or a `Junk` folder, sends nothing.
- **Testing on the server by sending mail.** Every test message is filed, forwarded or answered for real, vacation answers included; `sieve-test` shows the actions first.
- **Two programs writing an mbox without locks.** A mail client that ignores the dotlock while `local` delivers loses or mixes messages; Maildir avoids the problem.
```

```quiz
id: df-mbox-from
question: "`kim` is sent a message whose body has a line starting `From the start, ...`. How does it appear in `kim`'s mbox?"
options:
  - text: "As `>From the start, ...`, so that it is not read as the start of a new message"
    correct: true
  - "As it was sent, since only headers are changed"
  - "As `From: the start, ...`, a header"
  - "It is removed from the message"
explain: "In an mbox, a line starting `From ` begins a message. `local` writes a body line that starts so with a `>` before it."
```

```quiz
id: df-maildir-rename
question: "Why does a Maildir need no locks when a message is delivered?"
options:
  - text: "The message is written under a unique name in `tmp` and renamed into `new`, and a rename is atomic"
    correct: true
  - "Dovecot is the only program that writes it"
  - "Each message is written in one `write` call"
  - "The kernel locks every file in a Maildir"
explain: "A reader sees no message in `new` until it is whole, and no two deliveries write the same file, since every name is unique."
```

```quiz
id: df-home-mailbox
question: "`main.cf` has `home_mailbox = Mail/`. Where does `local` deliver `kim`'s mail?"
options:
  - text: "To a Maildir, `/home/kim/Mail/`"
    correct: true
  - "To an mbox file, `/home/kim/Mail`"
  - "To an mbox, `/var/mail/kim`"
  - "To Dovecot, which chooses"
explain: "`home_mailbox` is relative to the home, and a trailing slash makes it a Maildir. Without one, it is an mbox file of that name."
```

```quiz
id: df-implicit-keep
question: "A Sieve script is only `redirect \"alex@north.test\";`. What happens to a message for `kim`?"
options:
  - text: "It is sent to alex, and none is stored in `kim`'s mailbox"
    correct: true
  - "It is sent to alex, and a copy is stored in `kim`'s inbox"
  - "It is stored in `kim`'s inbox, and alex is told"
  - "The script fails, and it goes to the inbox"
explain: "`redirect` cancels the implicit keep. `keep;`, or `redirect :copy`, would also store it."
```

```quiz
id: df-envelope-address
question: "A mailing list delivers a message from Alex to `kim`. Its `From:` is `alex@south.test`, and its envelope sender is `list-bounces@lists.test`. Which test is true?"
options:
  - text: "`address :is \"from\" \"alex@south.test\"`"
    correct: true
  - "`envelope :is \"from\" \"alex@south.test\"`"
  - "Both"
  - "Neither, since list mail has no sender"
explain: "`address` reads the `From:` header. `envelope` reads `MAIL FROM`, which a list sets to its own bounce address."
```

```quiz
id: df-matches
question: "Which test is true for the subject `invoice 42`?"
options:
  - text: "`header :matches \"subject\" \"Invoice *\"`"
    correct: true
  - "`header :is \"subject\" \"Invoice\"`"
  - "`header :matches \"subject\" \"Invoice ?\"`"
  - "`header :comparator \"i;octet\" :contains \"subject\" \"Invoice\"`"
explain: "The default comparator, `i;ascii-casemap`, ignores case, and `*` matches `42`. `:is` needs the whole value, `?` matches one character, and `i;octet` compares case exactly."
```

```quiz
id: df-reject-discard
question: "What is the difference between `reject` and `discard`?"
options:
  - text: "`reject` refuses the message and sends the sender a reason; `discard` drops it and tells nobody"
    correct: true
  - "`reject` drops the message; `discard` moves it to `Trash`"
  - "`reject` answers at SMTP time; `discard` after the user has read it"
  - "None; `discard` is the old name"
explain: "Both cancel the implicit keep. Only `reject` sends an answer, which for forged spam goes to someone who did not send it."
```

```quiz
id: df-vacation-once
question: "`kim`'s script ends with `vacation :days 7 ...`. Alex writes to `kim` on Monday and again on Wednesday. How many answers does Alex get?"
options:
  - text: "One, on Monday"
    correct: true
  - "Two, one for each message"
  - "None, since vacation answers only lists"
  - "One, on the following Monday"
explain: "`vacation` answers a sender once in each `:days` period, and remembers whom it answered; both messages are still stored."
```

```task
id: df-maildir
title: Postfix's own Maildir
goal: |
  Make `lab1`'s Postfix deliver every user's mail to a Maildir called `Maildir` in their home, by itself, with no other delivery agent. `kim` is a user.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/mail-lab postfix; useradd -m -s /bin/bash kim' >/dev/null 2>&1
hints:
  - '`home_mailbox` is relative to the user''s home.'
  - 'A trailing slash makes it a Maildir.'
  - '`sudo postfix reload` after `postconf -e`.'
checks:
  - name: mail for kim lands in /home/kim/Maildir/new
    timeout: 30
    run: |
      lab run 't=check-maildir-$(date +%s%N); echo x | mail -s "$t" kim; i=0; until grep -lqs "^Subject: $t" /home/kim/Maildir/new/* || [ $i -ge 100 ]; do i=$((i+1)); sleep 0.1; done; grep -lqs "^Subject: $t" /home/kim/Maildir/new/* && echo maildir'
    expect: "maildir"
  - name: home_mailbox is Maildir/
    run: |
      lab run 'postconf -xh home_mailbox'
    expect: "Maildir/"
solution: |
  lab run 'postconf -e "home_mailbox = Maildir/"; postfix reload'
```

```task
id: df-folder
title: A folder for partners
goal: |
  `lab1` delivers with Dovecot's LMTP and Sieve, as in this lesson. Give `kim` an active Sieve script, `/home/kim/sieve/rules.sieve`, owned by `kim`, that files every message whose `From:` address is in the domain `south.test` into a folder `Partners`, made if it does not exist, and keeps the rest in the inbox.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/mail-lab dovecot; useradd -m -s /bin/bash kim' >/dev/null 2>&1
hints:
  - '`address :domain :is "from" "south.test"` is the test.'
  - '`fileinto :create` needs `require ["fileinto", "mailbox"];`.'
  - '`~/.dovecot.sieve` is a link to the active script; run `sievec` on the script, as `kim`, to check it.'
checks:
  - name: mail from south.test goes to Partners
    timeout: 30
    run: |
      lab run 't=check-$(date +%s%N); printf "From: Alex <alex@south.test>\nTo: kim@north.test\nSubject: $t\n\nx\n" | sendmail -f alex@south.test kim; i=0; until doveadm search -u kim mailbox Partners SUBJECT "$t" 2>/dev/null | grep -q . || [ $i -ge 100 ]; do i=$((i+1)); sleep 0.1; done; doveadm search -u kim mailbox Partners SUBJECT "$t" | grep -q . && echo filed'
    expect: "filed"
  - name: other mail stays in the inbox
    timeout: 30
    run: |
      lab run 't=check-$(date +%s%N); printf "From: Sam <sam@north.test>\nTo: kim@north.test\nSubject: $t\n\nx\n" | sendmail -f sam@north.test kim; i=0; until doveadm search -u kim mailbox INBOX SUBJECT "$t" 2>/dev/null | grep -q . || [ $i -ge 100 ]; do i=$((i+1)); sleep 0.1; done; doveadm search -u kim mailbox INBOX SUBJECT "$t" | grep -q . && echo kept'
    expect: "kept"
  - name: the script is kim's and active
    run: |
      lab run 'stat -c %U /home/kim/sieve/rules.sieve; readlink -f /home/kim/.dovecot.sieve'
    expect: |
      kim
      /home/kim/sieve/rules.sieve
solution: |
  lab run 'mkdir -p /home/kim/sieve && printf "%s\n" "require [\"fileinto\", \"mailbox\"];" "if address :domain :is \"from\" \"south.test\" { fileinto :create \"Partners\"; }" > /home/kim/sieve/rules.sieve && ln -sfn sieve/rules.sieve /home/kim/.dovecot.sieve && chown -R kim: /home/kim/sieve && chown -h kim: /home/kim/.dovecot.sieve'
```

```task
id: df-vacation
title: Away from the office
goal: |
  `lab1` delivers with Dovecot's LMTP and Sieve. `kim` is away: give `kim` an active Sieve script, `/home/kim/sieve/away.sieve`, owned by `kim`, that answers senders with a vacation message whose subject is `Out of office`, and drops every message whose subject contains `lottery`, with no answer to anyone. `alex` and `sam` are users who write to `kim`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/mail-lab dovecot; useradd -m -s /bin/bash kim; useradd -m -s /bin/bash alex; useradd -m -s /bin/bash sam' >/dev/null 2>&1
hints:
  - '`vacation :subject "Out of office" "..."` needs `require "vacation";`.'
  - 'The lottery test comes first, with `discard` and `stop`, so that no answer is sent for it.'
  - '`~/.dovecot.sieve` is a link to the active script.'
checks:
  - name: alex gets an answer
    timeout: 30
    run: |
      lab run 'printf "From: Alex <alex@north.test>\nTo: kim@north.test\nSubject: Lunch\n\nLunch?\n" | sendmail -f alex@north.test kim; i=0; until doveadm search -u alex mailbox INBOX SUBJECT "Out of office" 2>/dev/null | grep -q . || [ $i -ge 100 ]; do i=$((i+1)); sleep 0.1; done; doveadm search -u alex mailbox INBOX SUBJECT "Out of office" | grep -q . && echo answered'
    expect: "answered"
  - name: a lottery message is gone, with no answer
    timeout: 30
    run: |
      lab run 't=$(date +%s%N); printf "From: Sam <sam@north.test>\nTo: kim@north.test\nSubject: lottery $t\n\nx\n" | sendmail -f sam@north.test kim; printf "From: Sam <sam@north.test>\nTo: kim@north.test\nSubject: after $t\n\nx\n" | sendmail -f sam@north.test kim; i=0; until doveadm search -u kim mailbox INBOX SUBJECT "after $t" 2>/dev/null | grep -q . || [ $i -ge 100 ]; do i=$((i+1)); sleep 0.1; done; echo "$(doveadm search -u kim SUBJECT "$t" | wc -l) $(doveadm search -u sam SUBJECT "Rejected" | wc -l)"'
    expect: "1 0"
  - name: the script is kim's and active
    run: |
      lab run 'stat -c %U /home/kim/sieve/away.sieve; readlink -f /home/kim/.dovecot.sieve'
    expect: |
      kim
      /home/kim/sieve/away.sieve
solution: |
  lab run 'mkdir -p /home/kim/sieve && printf "%s\n" "require \"vacation\";" "if header :contains \"subject\" \"lottery\" { discard; stop; }" "vacation :subject \"Out of office\" \"I am out of the office this week.\";" > /home/kim/sieve/away.sieve && ln -sfn sieve/away.sieve /home/kim/.dovecot.sieve && chown -R kim: /home/kim/sieve && chown -h kim: /home/kim/.dovecot.sieve'
```
