---
id: how-email-moves
title: "How email moves"
summary: "A message from `learner@north.test` on lab1 to `alex@south.test` on lab2, by every road it can take: the programs that hand it on, the MX record that says where `south.test`'s mail goes, an SMTP session typed by hand with `nc`, the envelope against the headers, the codes a server answers with and the ones it refuses with, the `Received:` lines each server adds, and what both servers write in `/var/log/mail.log`."
minutes: 55
objectives:
  - Name the programs a message passes through, the MUA, the MSA, the MTA and the MDA, and the protocol and port between each
  - Find a domain's mail server from its MX records, and say what a sender does with their preferences, with no MX, and with a null MX
  - Speak SMTP to a server by hand with `nc -C`, and read its reply codes and its enhanced status codes
  - Tell the envelope, `MAIL FROM` and `RCPT TO`, from the headers, `From:` and `To:`, and say which one the servers deliver by
  - Read a delivered message's `Return-Path:`, `Delivered-To:` and `Received:` lines, from the bottom up
  - Follow a message through `/var/log/mail.log` by its queue ID, on the server that sent it and on the one that took it
sources:
  - title: "LPI 108.3: Mail Transfer Agent (MTA) basics"
    url: https://wiki.lpi.org/wiki/LPIC-1_Objectives_V5.0#108.3_Mail_Transfer_Agent_.28MTA.29_basics
  - title: "RFC 5321: Simple Mail Transfer Protocol"
    url: https://www.rfc-editor.org/rfc/rfc5321
  - title: "RFC 5322: Internet Message Format"
    url: https://www.rfc-editor.org/rfc/rfc5322
  - title: "RFC 6409: Message Submission for Mail"
    url: https://www.rfc-editor.org/rfc/rfc6409
  - title: "RFC 8314: Cleartext Considered Obsolete: Use of TLS for Email Submission and Access"
    url: https://www.rfc-editor.org/rfc/rfc8314
  - title: "RFC 3463: Enhanced Mail System Status Codes"
    url: https://www.rfc-editor.org/rfc/rfc3463
  - title: "RFC 7505: A \"Null MX\" No Service Resource Record for Domains That Accept No Mail"
    url: https://www.rfc-editor.org/rfc/rfc7505
  - title: "Postfix Architecture Overview"
    url: https://www.postfix.org/OVERVIEW.html
  - title: "Postfix logging to file or stdout, and the meaning of its fields"
    url: https://www.postfix.org/MAILLOG_README.html
  - title: "nc(1)"
    url: https://manpages.debian.org/unstable/netcat-openbsd/nc.1.en.html
  - title: "curl: SMTP"
    url: https://everything.curl.dev/usingcurl/smtp.html
resources:
  - title: "Ubuntu Server documentation: Install and configure Postfix"
    url: https://documentation.ubuntu.com/server/how-to/mail-services/install-postfix/
    kind: guide
    note: "Ubuntu's own setup of the Postfix this module runs, from the package to a first message."
  - title: "What is a DNS MX record? (Cloudflare)"
    url: https://www.cloudflare.com/learning/dns/dns-records/dns-mx-record/
    kind: article
    note: "MX records and their preferences, with pictures, from a company that answers a great many of them."
  - title: "Trace an email with its full headers (Gmail Help)"
    url: https://support.google.com/mail/answer/29436
    kind: guide
    note: "Where every big mail service hides a message's raw headers, to read their Received lines the way this lesson does."
---

## The programs a message passes

A message from `learner@north.test` to `alex@south.test` is handed from program to program, each with a name of three letters:

- The **MUA**, mail user agent, is the mail client: Thunderbird, Outlook, a phone's Mail, a webmail like Roundcube, or `mail` in a terminal. It writes the message and shows the ones that came in.
- The **MSA**, mail submission agent, takes new messages from a domain's own users: it asks them to log in first, and fixes what clients leave out. It is usually the MTA itself, listening on a second port.
- The **MTA**, mail transfer agent, moves mail between servers: it queues each message, finds the server of each recipient's domain, and sends it there, or takes mail for its own domain. **Postfix**, **Sendmail**, **Exim** and qmail are MTAs.
- The **MDA**, mail delivery agent, writes a message into a mailbox: Postfix's own `local`, or Dovecot, or procmail. It can sort mail into folders on the way.
- Last, a server that hands the mailbox to its owner's MUA over **IMAP** or **POP3**: Dovecot, Courier or Cyrus.

```figure mail-flow
```

Between servers, and from a client to the MSA, the protocol is **SMTP**, Simple Mail Transfer Protocol, from 1982 and now RFC 5321. Each step has its port:

| Port | Protocol | Between |
| ---- | -------- | ------- |
| 25 | SMTP | one MTA and another |
| 587 | submission: SMTP, then STARTTLS and a login | an MUA and its MSA |
| 465 | submissions: SMTP inside TLS from the start, and a login | an MUA and its MSA |
| 143, 993 | IMAP, and IMAP inside TLS | an MUA and its mailbox |
| 110, 995 | POP3, and POP3 inside TLS | an MUA and its mailbox |

Port 25 is for servers: most home and cloud networks block it going out, so that a hacked laptop cannot send spam straight to the world. Clients send through 587 or 465, and RFC 8314 prefers 465 for new setups. This lesson works with port 25, from server to server, and *IMAP and POP3* adds submission and the mailbox.

## The lab: two domains

The lab has two mail domains. **`north.test`** is lab1's: its mail server is `mail.north.test`, at `10.200.1.2`. **`south.test`** is lab2's: `mail.south.test`, at `10.200.2.2`. A mail server finds a domain's server in DNS, so each machine runs a small DNS server of its own for `.test`, on `127.0.0.2`, with the same records in both. `mail-lab` starts it, and with `postfix` it also sets Postfix up for the machine's domain, which *Postfix* does by hand. On node 1, `lab1` gets it:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/mail-lab postfix

$ postconf myhostname mydomain
myhostname = mail.north.test
mydomain = north.test

$ systemctl is-active postfix
active

$ ss -Hltn 'sport = :25'
LISTEN                  0                       100                                      0.0.0.0:25                                   0.0.0.0:*
LISTEN                  0                       100                                         [::]:25                                      [::]:*
```

**`postconf`** prints Postfix's settings: `myhostname`, the server's own name, and `mydomain`, its domain. Postfix listens on port 25, on IPv4 and IPv6. On node 2, `lab2` gets the same, for `south.test`, and a user to send to, `alex`:

```console runnable node=2
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/mail-lab postfix

$ postconf myhostname mydomain
myhostname = mail.south.test
mydomain = south.test

$ sudo useradd -m alex 2>/dev/null
```

`2>/dev/null` keeps the `sss_cache` lines away, which *Samba* in [[file-sharing]] explained.

## Where a domain's mail goes: MX

A mail address is a local part, an `@` and a domain: `alex` and `south.test`. A server with a message for `alex@south.test` asks DNS for **`south.test`'s MX records**, mail exchanger, each a server that takes the domain's mail and its **preference**. On node 1:

```console runnable node=1
$ cat /etc/resolv.conf
# the mail lab's DNS, from mail-lab
nameserver 127.0.0.2

$ dig +noall +answer south.test MX
south.test.		0	IN	MX	10 mail.south.test.

$ dig +short mail.south.test
10.200.2.2

$ host -t MX west.test
west.test mail is handled by 10 mail.north.test.

$ host -t MX east.test
Host east.test not found: 3(NXDOMAIN)
```

`south.test`'s mail goes to `mail.south.test`, with preference 10, whose address is lab2's. A domain's MX can name any machine: `west.test` has no machine of its own, and its mail goes to lab1, which *Postfix* makes take it. `east.test` does not exist at all.

Each MX names a host, never an address, and the host needs an `A` or `AAAA` record of its own. A domain with several MX records has its mail sent to the lowest preference first, and to the next when that one does not answer; equal preferences share the mail at random. A domain with no MX record at all gets its mail sent to its own `A` or `AAAA` address, the **implicit MX** of RFC 5321. A domain that takes no mail says so with a **null MX**, `0 .`, from RFC 7505, and senders bounce its mail at once.

## SMTP by hand

SMTP is lines of text: the client sends a command, the server answers with a line or several, each starting with a three-digit code. **`nc`** opens a TCP connection and connects the keyboard to it; **`-C`** ends each line with CR LF, carriage return and line feed, as SMTP's lines end. On node 1, a session with lab2's server, each line typed after the server answered the line before:

```console runnable node=1
$ nc -C mail.south.test 25
220 mail.south.test ESMTP Postfix (Ubuntu)
EHLO mail.north.test
250-mail.south.test
250-PIPELINING
250-SIZE 10240000
250-VRFY
250-ETRN
250-ENHANCEDSTATUSCODES
250-8BITMIME
250-DSN
250-SMTPUTF8
250 CHUNKING
MAIL FROM:<learner@north.test>
250 2.1.0 Ok
RCPT TO:<alex@south.test>
250 2.1.5 Ok
DATA
354 End data with <CR><LF>.<CR><LF>
From: Learner <learner@north.test>
To: Alex <alex@south.test>
Subject: Typed by hand

Every line of this was typed.
.
250 2.0.0 Ok: queued as B8C29B2
QUIT
221 2.0.0 Bye
^C
```

Step by step:

- **`220`** is the server's banner: its name, and that it speaks ESMTP, the extended SMTP of today. A client says nothing before it.
- **`EHLO`** says who the client is, by its own name, and asks for the extensions. Each line of a reply but the last has a `-` after the code. **`PIPELINING`** lets a client send several commands before reading their answers; **`SIZE`** is the largest message it takes, 10 MB; **`VRFY`** answers whether an address exists; **`ETRN`** asks it to send the mail it holds for a domain now; **`ENHANCEDSTATUSCODES`** adds the `2.1.0`s to the replies; **`8BITMIME`** and **`SMTPUTF8`** allow bytes outside ASCII, in a message and in addresses; **`DSN`** lets a client ask for delivery reports; **`CHUNKING`** sends a message in pieces with `BDAT`. The older **`HELO`** asks for none of them.
- **`MAIL FROM:`** is the sender, and **`RCPT TO:`** a recipient, one command for each.
- **`DATA`** starts the message; the server's **`354`** says to send it, and how it ends: a line with a dot alone. The message is headers, `From:`, `To:` and `Subject:`, a blank line, and the body.
- **`250 2.0.0 Ok: queued as`** says the server took it: it is in lab2's queue, under the hex number after `as`, its **queue ID**. From here the message is lab2's to deliver.
- **`QUIT`** ends the session: the server says `221` and closes the connection. `nc` notices only when it next has a line to send, so **Ctrl+C** ends it; a line typed instead gets `nc: write failed (0/2): Broken pipe`, and the same end.

The first digit of a code says what happened. **`2`** is done; **`3`** is go on, send the rest; **`4`** is a failure that may pass, so the sender keeps the message and tries again later; **`5`** is a failure that will not, so the sender gives up on that recipient and tells its own sender. The **enhanced code** after it, from RFC 3463, says more, in three parts: the class, the same `2`, `4` or `5`; the subject, `1` for an address, `4` for routing, `5` for the protocol, `7` for policy; and a detail. `2.1.5` is a recipient that is fine.

Without `-C`, `nc` ends lines with a line feed alone. Postfix takes those in the commands and the message, but only CR LF, a dot and CR LF ends a message: the dot alone never would, and the session would wait. Typing ahead does not work either: a client that sends before the banner, or sends several commands where `PIPELINING` was not offered, gets `554 5.5.0 Error: SMTP protocol synchronization` and is hung up on.

## What lab2 received

On node 2, `alex`'s mail is in **`/var/mail/alex`**, a file only `alex` can read, which `alex`'s first message made:

```console runnable node=2
$ ls -l /var/mail/
total 4
-rw------- 1 alex mail 427 Nov  1 03:04 alex

$ sudo cat /var/mail/alex
From learner@north.test  Sun Nov  1 03:04:33 2026
Return-Path: <learner@north.test>
X-Original-To: alex@south.test
Delivered-To: alex@south.test
Received: from mail.north.test (lab1 [10.200.1.2])
	by mail.south.test (Postfix) with ESMTP id B8C29B2
	for <alex@south.test>; Sun, 01 Nov 2026 03:04:27 +0000 (UTC)
From: Learner <learner@north.test>
To: Alex <alex@south.test>
Subject: Typed by hand

Every line of this was typed.

```

The file is an **mbox**: every message one after another, each starting with a line `From ` and the sender, with no colon, which *Delivery and filtering* goes into. Under it is the message as it was typed, and four lines lab2 added on top:

- **`Return-Path:`** is the `MAIL FROM` of the session, written when the message was delivered. Bounces and other reports about the message go to it.
- **`X-Original-To:`** and **`Delivered-To:`** are the `RCPT TO` it was delivered for. They differ when an alias sent the message on.
- **`Received:`**, added by every server that takes the message. It reads: from the name the client gave in `EHLO`, `mail.north.test`; with, in brackets, the name the server found for the address the connection came from, `lab1` in its `/etc/hosts`, and that address; by the server itself, `mail.south.test`, which took it with ESMTP under that queue ID, for `alex`, at that time.

Only the parts in brackets are what lab2 saw for itself: the name in `EHLO` is what the client said. Neither `Date:` nor `Message-Id:` is there: those are the client's to write, and Postfix adds them only to mail that comes from its own machine, as the message `mail` sends below shows.

## The envelope and the headers

The servers deliver by **`MAIL FROM`** and **`RCPT TO`**, the **envelope**, and never read the `From:` and `To:` in the message, the **headers**: those are for the people who read it. The two can say different things, and often do. A `Bcc:` recipient is a `RCPT TO` with no header at all, a mailing list's message has the list in `To:` and every member in a `RCPT TO` of its own, and a bounce has an empty `MAIL FROM:<>`, so that a bounce of a bounce is never sent.

**`curl`** speaks SMTP too: **`--mail-from`** is the envelope's sender, each **`--mail-rcpt`** a recipient, **`-T`** the file with the headers and the body, and the path in the URL the name it gives in `EHLO`. On node 1, a message whose headers say one thing and whose envelope says another, to the same server:

```console runnable node=1
$ printf 'From: The Lab <lab@north.test>\nTo: Everyone <all@south.test>\nSubject: Sent by curl\n\nThe envelope and the headers disagree.\n' > /tmp/note.eml

$ curl -sS --mail-from learner@north.test --mail-rcpt alex@south.test -T /tmp/note.eml smtp://mail.south.test/mail.north.test
```

`curl` says nothing when it works. Its message is addressed to `all@south.test`, which does not exist, and goes to `alex`.

## When a server says no

Servers refuse at the command they object to. On node 1, a second session with lab2, with `HELO` this time, and three questions:

```console runnable node=1
$ nc -C mail.south.test 25
220 mail.south.test ESMTP Postfix (Ubuntu)
HELO mail.north.test
250 mail.south.test
MAIL FROM:<learner@north.test>
250 2.1.0 Ok
RCPT TO:<someone@east.test>
454 4.7.1 <someone@east.test>: Relay access denied
RCPT TO:<nosuch@south.test>
550 5.1.1 <nosuch@south.test>: Recipient address rejected: User unknown in local recipient table
VRFY alex
252 2.0.0 alex
QUIT
221 2.0.0 Bye
^C
```

- `HELO` gets one line, with no extensions.
- **`Relay access denied`** is lab2 refusing to send a message on to `east.test`, a domain that is not its own, for a client it does not know. A server that does is an **open relay**, which spammers find within hours. The code is `454`, a temporary failure: Postfix's default answer is to defer, so that a mistake in its configuration delays mail instead of losing it, and *Relaying and security* makes it a `554`.
- **`550 5.1.1`** is an address of lab2's own that has no user: Postfix checks every recipient against its users and its aliases while the client is still there, so the sending server, not lab2, tells the sender.
- **`VRFY`** says whether an address exists. `252` means it will be tried. Spammers use it to find addresses, and many servers turn it off.

## Mail the usual way

People do not type SMTP. A program writes the message and hands it to the machine's own MTA, through the **`sendmail`** command that every MTA installs. **`mail`** is the oldest MUA, and here it is bsd-mailx's: **`-s`** is the subject, the address the recipient, and standard input the body. On node 1:

```console runnable node=1
$ echo "Sent with mail, through lab1's Postfix." | mail -s "Through the queue" alex@south.test

$ sudo cat /var/log/mail.log
2026-11-01T03:04:17.073222+00:00 lab1 postfix/master[489]: daemon started -- version 3.10.6, configuration /etc/postfix
2026-11-01T03:04:47.527719+00:00 lab1 postfix/pickup[490]: 80BFD96: uid=1000 from=<learner>
2026-11-01T03:04:47.530750+00:00 lab1 postfix/cleanup[635]: 80BFD96: message-id=<20261101030447.80BFD96@mail.north.test>
2026-11-01T03:04:47.530935+00:00 lab1 postfix/qmgr[491]: 80BFD96: from=<learner@north.test>, size=422, nrcpt=1 (queue active)
2026-11-01T03:04:47.536933+00:00 lab1 postfix/smtp[641]: 80BFD96: to=<alex@south.test>, relay=mail.south.test[10.200.2.2]:25, delay=0.01, delays=0.01/0/0/0, dsn=2.0.0, status=sent (250 2.0.0 Ok: queued as 82F16B9)
2026-11-01T03:04:47.536984+00:00 lab1 postfix/qmgr[491]: 80BFD96: removed
```

Postfix logs through syslog, and Ubuntu's rsyslog writes the `mail` facility's lines to **`/var/log/mail.log`**, and its errors to `/var/log/mail.err` too. Each line is a time, the machine, the Postfix program that wrote it, with its PID, and, for a message, its queue ID. Postfix is a team of small programs, which `master` starts:

- **`pickup`** took the message from the queue's `maildrop` directory, where `sendmail` puts it: from user 1000, `learner`.
- **`cleanup`** finished it: it added the headers `mail` left out, `Message-Id:`, `Date:` and `From:`, and logged the `Message-Id:`.
- **`qmgr`**, the queue manager, took it into the active queue: its envelope sender, its size in bytes, and its number of recipients.
- **`smtp`**, Postfix's SMTP client, looked up the MX and sent it: `relay=` is the server, `delay=` the seconds since it arrived, `delays=` how they split between before the queue manager, in it, connecting and sending, and **`status=sent`** with lab2's reply. **`dsn=`** is the enhanced code.
- `qmgr` **`removed`** it from the queue: the message is lab2's now.

The queue ID on lab2, in `queued as`, is another one: each server queues a message under an ID of its own, and that reply is what joins the two logs. Had lab2 answered with a `4` code, or not answered, the line would say `status=deferred` and the message would stay in lab1's queue, tried again after five minutes, then less and less often, for five days, before Postfix gave up and bounced it. *Postfix* reads the queue.

On node 2, the two messages after the first in `alex`'s mailbox, the second and the third `From ` lines on:

```console runnable node=2
$ sudo awk '/^From /{n++} n>=2' /var/mail/alex
From learner@north.test  Sun Nov  1 03:04:37 2026
Return-Path: <learner@north.test>
X-Original-To: alex@south.test
Delivered-To: alex@south.test
Received: from mail.north.test (lab1 [10.200.1.2])
	by mail.south.test (Postfix) with ESMTP id 10BF3B7
	for <alex@south.test>; Sun, 01 Nov 2026 03:04:37 +0000 (UTC)
From: The Lab <lab@north.test>
To: Everyone <all@south.test>
Subject: Sent by curl

The envelope and the headers disagree.


From learner@north.test  Sun Nov  1 03:04:47 2026
Return-Path: <learner@north.test>
X-Original-To: alex@south.test
Delivered-To: alex@south.test
Received: from mail.north.test (lab1 [10.200.1.2])
	by mail.south.test (Postfix) with ESMTP id 82F16B9
	for <alex@south.test>; Sun, 01 Nov 2026 03:04:47 +0000 (UTC)
Received: by mail.north.test (Postfix, from userid 1000)
	id 80BFD96; Sun, 01 Nov 2026 03:04:47 +0000 (UTC)
To: alex@south.test
Subject: Through the queue
MIME-Version: 1.0
Content-Type: text/plain; charset="UTF-8"
Content-Transfer-Encoding: 8bit
Message-Id: <20261101030447.80BFD96@mail.north.test>
Date: Sun, 01 Nov 2026 03:04:47 +0000 (UTC)
From: learner@north.test

Sent with mail, through lab1's Postfix.

```

`curl`'s message says `To: Everyone <all@south.test>`, and it is in `alex`'s mailbox, because `Delivered-To:` and the envelope say `alex`. The last message has two `Received:` lines. Each server adds its own on top, so they read from the bottom up: lab1 took it from user 1000, and then lab2 took it from lab1, each under its own queue ID. A message from far away has ten of them. A sender can put false ones under the real ones, so only the lines added by servers you trust say anything: the top one is your own. `mail` wrote the `To:`, the `Subject:` and the MIME lines, which say the body is plain text in UTF-8, and lab1's `cleanup` added the rest.

lab2's log has all four sessions:

```console runnable node=2
$ sudo cat /var/log/mail.log
2026-11-01T03:04:23.056413+00:00 lab2 postfix/master[489]: daemon started -- version 3.10.6, configuration /etc/postfix
2026-11-01T03:04:24.211120+00:00 lab2 postfix/smtpd[528]: connect from lab1[10.200.1.2]
2026-11-01T03:04:28.757119+00:00 lab2 postfix/smtpd[528]: B8C29B2: client=lab1[10.200.1.2]
2026-11-01T03:04:33.033950+00:00 lab2 postfix/cleanup[532]: B8C29B2: message-id=<>
2026-11-01T03:04:33.034207+00:00 lab2 postfix/qmgr[491]: B8C29B2: from=<learner@north.test>, size=289, nrcpt=1 (queue active)
2026-11-01T03:04:33.041191+00:00 lab2 postfix/local[533]: B8C29B2: to=<alex@south.test>, relay=local, delay=5.6, delays=5.6/0.01/0/0, dsn=2.0.0, status=sent (delivered to mailbox)
2026-11-01T03:04:33.041280+00:00 lab2 postfix/qmgr[491]: B8C29B2: removed
2026-11-01T03:04:34.919064+00:00 lab2 postfix/smtpd[528]: disconnect from lab1[10.200.1.2] ehlo=1 mail=1 rcpt=1 data=1 quit=1 commands=5
2026-11-01T03:04:37.068097+00:00 lab2 postfix/smtpd[528]: connect from lab1[10.200.1.2]
2026-11-01T03:04:37.068680+00:00 lab2 postfix/smtpd[528]: 10BF3B7: client=lab1[10.200.1.2]
2026-11-01T03:04:37.068951+00:00 lab2 postfix/cleanup[532]: 10BF3B7: message-id=<>
2026-11-01T03:04:37.069060+00:00 lab2 postfix/qmgr[491]: 10BF3B7: from=<learner@north.test>, size=298, nrcpt=1 (queue active)
2026-11-01T03:04:37.069252+00:00 lab2 postfix/smtpd[528]: disconnect from lab1[10.200.1.2] ehlo=1 mail=1 rcpt=1 data=1 quit=1 commands=5
2026-11-01T03:04:37.069430+00:00 lab2 postfix/local[533]: 10BF3B7: to=<alex@south.test>, relay=local, delay=0, delays=0/0/0/0, dsn=2.0.0, status=sent (delivered to mailbox)
2026-11-01T03:04:37.069460+00:00 lab2 postfix/qmgr[491]: 10BF3B7: removed
2026-11-01T03:04:37.211998+00:00 lab2 postfix/smtpd[528]: connect from lab1[10.200.1.2]
2026-11-01T03:04:41.773026+00:00 lab2 postfix/smtpd[528]: NOQUEUE: reject: RCPT from lab1[10.200.1.2]: 454 4.7.1 <someone@east.test>: Relay access denied; from=<learner@north.test> to=<someone@east.test> proto=SMTP helo=<mail.north.test>
2026-11-01T03:04:43.134797+00:00 lab2 postfix/smtpd[528]: NOQUEUE: reject: RCPT from lab1[10.200.1.2]: 550 5.1.1 <nosuch@south.test>: Recipient address rejected: User unknown in local recipient table; from=<learner@north.test> to=<nosuch@south.test> proto=SMTP helo=<mail.north.test>
2026-11-01T03:04:45.841875+00:00 lab2 postfix/smtpd[528]: disconnect from lab1[10.200.1.2] helo=1 mail=1 rcpt=0/2 vrfy=1 quit=1 commands=4/6
2026-11-01T03:04:47.536007+00:00 lab2 postfix/smtpd[528]: connect from lab1[10.200.1.2]
2026-11-01T03:04:47.536414+00:00 lab2 postfix/smtpd[528]: 82F16B9: client=lab1[10.200.1.2]
2026-11-01T03:04:47.536644+00:00 lab2 postfix/cleanup[532]: 82F16B9: message-id=<20261101030447.80BFD96@mail.north.test>
2026-11-01T03:04:47.536745+00:00 lab2 postfix/qmgr[491]: 82F16B9: from=<learner@north.test>, size=590, nrcpt=1 (queue active)
2026-11-01T03:04:47.536768+00:00 lab2 postfix/smtpd[528]: disconnect from lab1[10.200.1.2] ehlo=1 mail=1 rcpt=1 data=1 quit=1 commands=5
2026-11-01T03:04:47.536974+00:00 lab2 postfix/local[533]: 82F16B9: to=<alex@south.test>, relay=local, delay=0, delays=0/0/0/0, dsn=2.0.0, status=sent (delivered to mailbox)
2026-11-01T03:04:47.537007+00:00 lab2 postfix/qmgr[491]: 82F16B9: removed
```

The receiving side's programs: **`smtpd`**, Postfix's SMTP server, logged each `connect`, the queue ID it gave each message with `client=`, and a summary at each `disconnect`, each command and how many of it worked: `rcpt=0/2` is two recipients refused. A refused recipient is **`NOQUEUE: reject:`**, with the reply, the envelope and the `HELO` name, since no message was ever queued. `cleanup` logged `message-id=<>` for the messages that had none, `local`, the delivery agent, wrote each to the mailbox, **`relay=local`**, `status=sent (delivered to mailbox)`. The first message's `delay=`, several seconds, is the time it took to type it. The last one's `message-id=` is lab1's, the line to find it by in both logs.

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
- **Taking `From:` for the sender.** The servers deliver by the envelope, and a header says whatever its writer typed; `Return-Path:` and the `Received:` lines added by your own server are what was seen.
- **Reading `Received:` lines from the top.** Each server adds its line on top of the others: the bottom one is the oldest, and only the lines your own servers added can be believed.
- **Pointing an MX at an address, or at a CNAME.** An MX names a host with an `A` or `AAAA` record of its own; senders refuse the rest.
- **Typing before the server answers.** A command sent before the banner, or a batch where `PIPELINING` was not offered, gets `554 5.5.0 Error: SMTP protocol synchronization` and the connection closed.
- **`nc` without `-C`.** The message's end has to be CR LF, a dot and CR LF: with bare line feeds the dot never ends it, and the session waits.
- **Forgetting the blank line after the headers.** The first line of the body becomes a header, or a broken one, and the message arrives with no body.
- **Taking a `4` code for a lost message.** The sender keeps it and tries again, for five days with Postfix's defaults; only a `5` code, or the last try, bounces it.
- **Testing from a network that blocks port 25.** Most home and cloud networks drop it going out, and a timeout says nothing about the server: test from the server's own network, or through 587.
```

```quiz
id: hem-roles
question: "A message goes from Thunderbird to the company's Postfix on 587, from that Postfix to the recipient's Postfix on 25, which hands it to Dovecot over LMTP to write into the mailbox. Which is the MDA?"
options:
  - text: "Dovecot, which writes the message into the mailbox"
    correct: true
  - "Thunderbird, which wrote the message"
  - "The company's Postfix on 587"
  - "The recipient's Postfix on 25"
explain: "The MDA is what delivers into the mailbox. Thunderbird is the MUA, the company's Postfix on 587 is the MSA and an MTA, and the recipient's Postfix is the MTA that takes it and hands it on."
```

```quiz
id: hem-mx-preference
question: "`shop.test` has two MX records: `20 mx2.shop.test.` and `10 mx1.shop.test.`. What does a sending server do?"
options:
  - text: "Try `mx1.shop.test` first, and `mx2.shop.test` only if `mx1` does not take the message"
    correct: true
  - "Try `mx2.shop.test` first, since 20 is the higher preference"
  - "Send half the domain's mail to each"
  - "Send every message to both, in case one loses it"
explain: "The lowest preference is tried first, and the others in order when it fails. Only MX records of equal preference share the mail."
```

```quiz
id: hem-no-mx
question: "`blog.test` has an `A` record, `10.0.0.5`, and no MX record. Where does mail for `editor@blog.test` go?"
options:
  - text: "To `10.0.0.5`, on port 25: with no MX, the domain's own address is its mail server"
    correct: true
  - "Nowhere: it bounces, since the domain has no MX"
  - "To the sending server's own domain, which keeps it"
  - "It waits in the queue until an MX record appears"
explain: "RFC 5321's implicit MX: with no MX record, a sender uses the domain's `A` or `AAAA`. A domain that takes no mail publishes the null MX, `0 .`."
```

```quiz
id: hem-bcc
question: "Kim sends a message `To: alex@south.test` with `Bcc: sam@south.test`. Where does `sam@south.test` appear in what lab2 receives?"
options:
  - text: "Only in a `RCPT TO:` of the SMTP session, the envelope"
    correct: true
  - "In a `Bcc:` header, which only Sam's copy shows"
  - "In the `To:` header, after Alex"
  - "Nowhere: Bcc copies are sent by the MUA straight to Sam's mailbox"
explain: "The MUA takes `Bcc:` out of the headers and gives the address to its server as one more recipient. The servers deliver by the envelope, so Sam gets the message with no header naming them."
```

```quiz
id: hem-codes
question: "A Postfix sending a message gets `451 4.3.0 Temporary lookup failure` after `RCPT TO`. What does it do?"
options:
  - text: "Keep the message in its queue and try that recipient again later"
    correct: true
  - "Bounce it to the sender at once"
  - "Send it to the domain's next MX straight away, and bounce it if that one says the same"
  - "Drop it: a server that answers 4xx does not want it"
explain: "A code starting with `4` is a failure that may pass: the message stays in the queue and is tried again, for five days by default. A `5` code bounces it."
```

```quiz
id: hem-received
question: "A message has three `Received:` lines. Which one says where it came from in the first place?"
options:
  - text: "The bottom one, if the lines above it can be trusted to be real"
    correct: true
  - "The top one, the first in the message"
  - "The middle one, since the top and the bottom are both your own servers"
  - "None: `Received:` lines only name the servers, never the sender's machine"
explain: "Each server adds its line on top, so the oldest is at the bottom. A sender can forge lines under the real ones, so a line says something only if every line above it came from a server you trust."
```

```quiz
id: hem-dot
question: "A message's body has a line with a single dot on it. How does it survive SMTP, where that line ends the message?"
options:
  - text: "The client sends it as two dots, and the server takes one off"
    correct: true
  - "It does not: the message is cut off there"
  - "The client sends the body base64-encoded, so no line is a dot"
  - "The server asks for the message length first, with `SIZE`, and ignores the dot"
explain: "Dot-stuffing, in RFC 5321: every line that starts with a dot gets a second one, and the server removes it. Typing by hand, you add it yourself."
```

```quiz
id: hem-relay
question: "lab2's Postfix answers `454 4.7.1 <someone@east.test>: Relay access denied` to lab1. What did lab1 ask?"
options:
  - text: "To take a message for a domain lab2 does not serve and send it on, which lab2 allows only for its own clients"
    correct: true
  - "To deliver to a user lab2 does not have"
  - "To send without logging in first, on port 25"
  - "To take a message larger than lab2's `SIZE`"
explain: "Relaying is passing a message on to another domain's server. A server does it for its own users and networks only; one that does it for anyone is an open relay. An unknown user of its own domain gets `550 5.1.1`."
```

```task
id: hem-envelope
title: An envelope that is not the header
goal: |
  On `lab1`, over SMTP, deliver a message to `learner@north.test` through lab1's own Postfix, on `mail.north.test` port 25, whose envelope sender is `alex@south.test` and whose `From:` header is `Kim <kim@south.test>`, with the subject `Not what it seems` and any body. Postfix is running for `north.test`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/mail-lab postfix' >/dev/null 2>&1
hints:
  - 'The envelope sender is `MAIL FROM:`; the `From:` header goes in the message, after `DATA`.'
  - '`nc -C mail.north.test 25` and the commands of the lesson, one at a time, or `curl` with `--mail-from`, `--mail-rcpt` and a file of headers and body.'
  - '`sudo cat /var/mail/learner` shows what arrived, with the envelope sender in `Return-Path:`.'
checks:
  - name: the envelope sender is alex@south.test
    run: |
      lab run 'grep -c "^Return-Path: <alex@south.test>" /var/mail/learner'
    expect: "1"
  - name: the From header is Kim's
    run: |
      lab run 'grep -c "^From: Kim <kim@south.test>" /var/mail/learner'
    expect: "1"
  - name: the subject is there
    run: |
      lab run 'grep -c "^Subject: Not what it seems" /var/mail/learner'
    expect: "1"
  - name: it came in over SMTP, not through sendmail
    run: |
      lab run 'grep -cE "by mail.north.test \(Postfix\) with E?SMTP id" /var/mail/learner'
    expect: "1"
solution: |
  lab run 'printf "From: Kim <kim@south.test>\nTo: learner@north.test\nSubject: Not what it seems\n\nThe envelope says alex.\n" > /tmp/kim.eml; curl -sS --mail-from alex@south.test --mail-rcpt learner@north.test -T /tmp/kim.eml smtp://mail.north.test/mail.north.test'
```

```task
id: hem-bounced
title: The message that did not arrive
goal: |
  On `lab1`, `root` has sent two messages with the subject `Report`, one to `learner@north.test` and one to `kim@north.test`, and one of them could not be delivered. Find, in lab1's mail log, the queue ID Postfix gave the message that bounced, and write it, alone, to `~/lab/email/how-email-moves/bounced`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/mail-lab postfix; echo "for learner" | mail -s Report learner@north.test; echo "for kim" | mail -s Report kim@north.test; i=0; until grep -q "sender non-delivery" /var/log/mail.log || [ $i -ge 100 ]; do i=$((i+1)); sleep 0.1; done' >/dev/null 2>&1
  rm -rf /home/learner/lab/email/how-email-moves; mkdir -p /home/learner/lab/email/how-email-moves
hints:
  - '`sudo cat /var/log/mail.log`: each line after the program''s name starts with the queue ID of the message it is about.'
  - 'A delivery that failed for good says `status=bounced`, with the reason.'
  - 'The bounce Postfix sent back to `root` is a message of its own, with an ID of its own, which was delivered.'
checks:
  - name: the file has the bounced message's queue ID
    run: |
      id=$(lab run 'grep "status=bounced" /var/log/mail.log' | awk '{print $3}' | tr -d :)
      [ -n "$id" ] && [ "$(tr -d ' \n' < /home/learner/lab/email/how-email-moves/bounced 2>/dev/null)" = "$id" ] && echo match
    expect: "match"
solution: |
  lab run 'grep status=bounced /var/log/mail.log' | awk '{print $3}' | tr -d : > ~/lab/email/how-email-moves/bounced
```

```task
id: hem-origin
title: Where a message came from
goal: |
  On `lab1`, `learner`'s mailbox has a message with the subject `Where from`, which passed through several servers on its way. Find the address of the machine it was first sent from, by its `Received:` lines, and write the address, alone, to `~/lab/email/how-email-moves/origin`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/mail-lab postfix; printf "%s\n" "Received: from relay.south.test (relay.south.test [10.200.2.30])" "        by mail.south.test (Postfix) with ESMTP id 7A1B2C3D;" "        Sat, 31 Oct 2026 21:14:03 +0000 (UTC)" "Received: from laptop.south.test (unknown [10.200.2.77])" "        by relay.south.test (Postfix) with ESMTPSA id 5D6E7F80;" "        Sat, 31 Oct 2026 21:14:02 +0000 (UTC)" "From: Alex <alex@south.test>" "To: learner@north.test" "Subject: Where from" "" "Read the Received lines." | sendmail -f alex@south.test learner@north.test; i=0; until grep -q "Where from" /var/mail/learner 2>/dev/null || [ $i -ge 100 ]; do i=$((i+1)); sleep 0.1; done' >/dev/null 2>&1
  rm -rf /home/learner/lab/email/how-email-moves; mkdir -p /home/learner/lab/email/how-email-moves
hints:
  - '`sudo cat /var/mail/learner` shows the message with every header.'
  - 'Each server adds its `Received:` line on top of the ones before it.'
  - 'The address in brackets is the one the connection came from.'
checks:
  - name: the file has the first machine's address
    run: |
      tr -d ' \n' < /home/learner/lab/email/how-email-moves/origin 2>/dev/null; echo
    expect: "10.200.2.77"
solution: |
  lab run 'grep "^Received: from" /var/mail/learner | tail -n 1' | grep -o '[0-9.]*\]' | tr -d ']' > ~/lab/email/how-email-moves/origin
```
