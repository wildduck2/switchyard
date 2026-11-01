---
id: relaying-and-security
title: "Relaying and security"
summary: "Which mail a server takes from whom: lab2's refusal to relay, the same server made an open relay and closed again, lab1 sending through lab2 as a smarthost, STARTTLS on lab1's `smtpd` with a certificate from the lab's CA, tried with `posttls-finger` and used by lab2's `smtp` at the `may`, `encrypt` and `secure` levels, the SPF and DMARC records the lab's DNS publishes, what DKIM signs, and how Sendmail and Exim do Postfix's work."
minutes: 55
objectives:
  - Say what relaying is, which mail a server takes from whom, and read `mynetworks` and `smtpd_relay_restrictions`
  - Make an open relay, see it used, and close it
  - Send a machine's mail through a smarthost with `relayhost`, and let the smarthost trust it
  - Offer STARTTLS on `smtpd` with a certificate, check it with `posttls-finger`, and choose `smtp_tls_security_level` for the client
  - Say what SPF, DKIM and DMARC check, and read their DNS records with `dig`
  - Say how Sendmail and Exim differ from Postfix, and name the commands each uses for the same jobs
sources:
  - title: "LPI 108.3: Mail Transfer Agent (MTA) basics"
    url: https://wiki.lpi.org/wiki/LPIC-1_Objectives_V5.0#108.3_Mail_Transfer_Agent_.28MTA.29_basics
  - title: "LPI 211.1: Using e-mail servers"
    url: https://wiki.lpi.org/wiki/LPIC-2_Objectives_V4.5#211.1_Using_e-mail_servers_.28weight:_4.29
  - title: "Postfix SMTP relay and access control"
    url: https://www.postfix.org/SMTPD_ACCESS_README.html
  - title: "Postfix TLS Support"
    url: https://www.postfix.org/TLS_README.html
  - title: "posttls-finger(1)"
    url: https://www.postfix.org/posttls-finger.1.html
  - title: "RFC 3207: SMTP Service Extension for Secure SMTP over Transport Layer Security"
    url: https://www.rfc-editor.org/rfc/rfc3207
  - title: "RFC 7208: Sender Policy Framework (SPF)"
    url: https://www.rfc-editor.org/rfc/rfc7208
  - title: "RFC 6376: DomainKeys Identified Mail (DKIM) Signatures"
    url: https://www.rfc-editor.org/rfc/rfc6376
  - title: "RFC 7489: Domain-based Message Authentication, Reporting, and Conformance (DMARC)"
    url: https://www.rfc-editor.org/rfc/rfc7489
  - title: "RFC 8461: SMTP MTA Strict Transport Security (MTA-STS)"
    url: https://www.rfc-editor.org/rfc/rfc8461
  - title: "The Exim command line"
    url: https://www.exim.org/exim-html-current/doc/html/spec_html/ch-the_exim_command_line.html
  - title: "sendmail(8)"
    url: https://manpages.debian.org/unstable/sendmail-bin/sendmail.8.en.html
resources:
  - title: "Postfix Standard Configuration Examples"
    url: https://www.postfix.org/STANDARD_CONFIGURATION_README.html
    kind: docs
    note: "The null client, the smarthost, the firewall relay and the other shapes a Postfix server takes, each with its few lines of `main.cf`."
  - title: "Google: Email sender guidelines"
    url: https://support.google.com/a/answer/81126
    kind: guide
    note: "What a large receiver asks of the servers that send to it: SPF, DKIM, DMARC, TLS and a name for each address, and what happens without them."
  - title: "Learn DMARC"
    url: https://www.learndmarc.com/
    kind: tool
    note: "A message you send to it, taken apart live: its SPF, DKIM and DMARC results, each step drawn as a receiver checks it."
  - title: "Exim Internet Mailer: documentation"
    url: https://www.exim.org/docs.html
    kind: docs
    note: "Exim's specification, its routers and transports, and the Debian packaging's own notes on `exim4-config`."
---

## Relaying

A mail server takes two kinds of mail. Mail for its own domains it takes from anyone, since that is how mail reaches it. Mail for any other domain it would have to pass on, which is **relaying**, and that it does only for the clients it trusts: its own machine, its own networks, its own users once they have logged in. A server that relays for everyone is an **open relay**, and spammers find one within hours: they send millions of messages through it, under its name, and every blocklist soon has its address.

Postfix decides at `RCPT TO`, as *How email moves* saw. On node 2, `lab2` gets Postfix for `south.test`, and a user `alex`:

```console runnable node=2
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/mail-lab postfix

$ sudo useradd -m alex 2>/dev/null

$ postconf mynetworks
mynetworks = 127.0.0.0/8

$ postconf -x smtpd_relay_restrictions
smtpd_relay_restrictions = permit_mynetworks, permit_sasl_authenticated, defer_unauth_destination
```

**`smtpd_relay_restrictions`** is the list Postfix reads for each recipient, in order, until one item decides:

- **`permit_mynetworks`**: a client in **`mynetworks`** may send anywhere. Here that is `127.0.0.0/8`, `lab2` itself.
- **`permit_sasl_authenticated`**: a client that logged in with `AUTH` may too, the subject of *IMAP and POP3*.
- **`defer_unauth_destination`**: anyone else may send only to the server's own domains, and is told `454` for the rest, a "try again later" answer, so that a mistake in a server's own settings delays its users' mail instead of losing it. **`reject_unauth_destination`** says `554` instead, for good.

The server's own domains are those in `mydestination`, the virtual domains of *Postfix*, and `relay_domains`, the ones it is a backup MX for. A second list, **`smtpd_recipient_restrictions`**, runs after it, for the checks a site adds of its own, a blocklist or a sender's domain that has to exist. On node 1, `lab1` gets Postfix for `north.test`, and tries to send mail for `north.test` through `lab2`, which is relaying:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/mail-lab postfix

$ printf 'From: learner@north.test\nTo: learner@north.test\nSubject: Round trip\n\nThrough lab2 and back.\n' > /tmp/round.eml

$ curl -sS --mail-from learner@north.test --mail-rcpt learner@north.test -T /tmp/round.eml smtp://mail.south.test/mail.north.test
curl: (55) RCPT failed: 454
```

On node 2, why:

```console runnable node=2
$ sudo grep -F 'Relay access' /var/log/mail.log
2026-11-01T03:35:19.109788+00:00 lab2 postfix/smtpd[539]: NOQUEUE: reject: RCPT from lab1[10.200.1.2]: 454 4.7.1 <learner@north.test>: Relay access denied; from=<learner@north.test> to=<learner@north.test> proto=ESMTP helo=<mail.north.test>
```

`lab1` is not in `lab2`'s `mynetworks`, has not logged in, and `north.test` is not `lab2`'s: `Relay access denied`, at `RCPT TO`, with nothing queued. On node 2, the last item becomes `reject_unauth_destination`:

```console runnable node=2
$ sudo postconf -e 'smtpd_relay_restrictions = permit_mynetworks, permit_sasl_authenticated, reject_unauth_destination'

$ sudo postfix reload
postfix/postfix-script: refreshing the Postfix mail system
```

On node 1, the same message:

```console runnable node=1
$ curl -sS --mail-from learner@north.test --mail-rcpt learner@north.test -T /tmp/round.eml smtp://mail.south.test/mail.north.test
curl: (55) RCPT failed: 554
```

`554`, and the client gives up at once instead of trying again for days. Once a server's settings are known to be right, `reject_unauth_destination` is the usual choice, and the one Postfix's own examples use; the default stays `defer` for the servers whose settings nobody has checked.

## An open relay

The usual way a server becomes an open relay is a `mynetworks` too wide, often while someone was trying to let a single client through. On node 2, `lab2`'s becomes every address there is:

```console runnable node=2
$ sudo postconf -e 'mynetworks = 0.0.0.0/0'

$ sudo postfix reload
postfix/postfix-script: refreshing the Postfix mail system
```

On node 1, the same message again, and where it went:

```console runnable node=1
$ curl -sS --mail-from learner@north.test --mail-rcpt learner@north.test -T /tmp/round.eml smtp://mail.south.test/mail.north.test

$ grep -A1 '^Received:' /var/mail/learner
Received: from mail.south.test (lab2 [10.200.2.2])
	by mail.north.test (Postfix) with ESMTP id 7CC0896
--
Received: from mail.north.test (lab1 [10.200.1.2])
	by mail.south.test (Postfix) with ESMTP id 78BBDB4
```

`curl` printed nothing, which is success, and the message came back to `lab1` through `lab2`: the `Received:` lines, read from the bottom, are `lab2` taking it from `lab1`, then `lab1` taking it from `lab2`. Any machine on the internet could have done the same to any address. Testing a server of your own for this is a matter of sending through it from a machine it should not trust, as here; a test from the server itself proves nothing, since it trusts itself. On node 2, `lab2` is closed again, and **`postconf -X`** takes its restrictions back to Postfix's default:

```console runnable node=2
$ sudo postconf -e 'mynetworks = 127.0.0.0/8'

$ sudo postconf -X smtpd_relay_restrictions

$ sudo postfix reload
postfix/postfix-script: refreshing the Postfix mail system
```

## A smarthost

A machine that sends mail but should not deliver it to the internet itself, a server inside a company, a laptop, a machine whose address receivers distrust, sends all of it to one server that does: a **smarthost**, or relay host. **`relayhost`** names it. On node 1, `lab1` sends through `lab2`, and writes to a domain that does not exist:

```console runnable node=1
$ sudo postconf -e 'relayhost = [mail.south.test]'

$ sudo postfix reload
postfix/postfix-script: refreshing the Postfix mail system

$ echo "Where does this go?" | mail -s "To the east" someone@east.test

$ sudo grep -F 'someone@east.test' /var/log/mail.log
2026-11-01T03:35:27.732491+00:00 lab1 postfix/smtp[610]: ADECC9D: to=<someone@east.test>, relay=mail.south.test[10.200.2.2]:25, delay=0.02, delays=0.01/0/0.01/0, dsn=4.7.1, status=deferred (host mail.south.test[10.200.2.2] said: 454 4.7.1 <someone@east.test>: Relay access denied (in reply to RCPT TO command))

$ mailq
-Queue ID-  --Size-- ----Arrival Time---- -Sender/Recipient-------
ADECC9D         398 Sun Nov  1 03:35:27  learner@north.test
(host mail.south.test[10.200.2.2] said: 454 4.7.1 <someone@east.test>: Relay access denied (in reply to RCPT TO command))
                                         someone@east.test

-- 0 Kbytes in 1 Request.
```

The brackets in `[mail.south.test]` tell Postfix to use that host's own address, with no MX lookup: without them, `relayhost = south.test` sends to `south.test`'s MX, which is how a provider with several relay servers is named. A port goes after, `[mail.south.test]:587`. `lab1` did not look `east.test` up: it went to `lab2`, which said `454 Relay access denied`, as it did to the `RCPT TO` typed by hand in *How email moves*, and the message waits in `lab1`'s queue.

`lab2` has to trust `lab1`. On node 2, `lab1`'s address joins `mynetworks`:

```console runnable node=2
$ sudo postconf -e 'mynetworks = 127.0.0.0/8 10.200.1.2/32'

$ sudo postfix reload
postfix/postfix-script: refreshing the Postfix mail system
```

On node 1, the queue tried again:

```console runnable node=1
$ sudo postqueue -f

$ sudo grep -F 'someone@east.test' /var/log/mail.log
2026-11-01T03:35:27.732491+00:00 lab1 postfix/smtp[610]: ADECC9D: to=<someone@east.test>, relay=mail.south.test[10.200.2.2]:25, delay=0.02, delays=0.01/0/0.01/0, dsn=4.7.1, status=deferred (host mail.south.test[10.200.2.2] said: 454 4.7.1 <someone@east.test>: Relay access denied (in reply to RCPT TO command))
2026-11-01T03:35:30.537217+00:00 lab1 postfix/smtp[610]: ADECC9D: to=<someone@east.test>, relay=mail.south.test[10.200.2.2]:25, delay=2.8, delays=2.8/0/0/0, dsn=2.0.0, status=sent (250 2.0.0 Ok: queued as 83127B9)
```

`lab2` took the message, `relay=mail.south.test`, `250`. On node 2, what `lab2` did with it:

```console runnable node=2
$ sudo grep -F 'east.test' /var/log/mail.log
2026-11-01T03:35:27.729931+00:00 lab2 postfix/smtpd[692]: NOQUEUE: reject: RCPT from lab1[10.200.1.2]: 454 4.7.1 <someone@east.test>: Relay access denied; from=<learner@north.test> to=<someone@east.test> proto=ESMTP helo=<mail.north.test>
2026-11-01T03:35:30.541607+00:00 lab2 postfix/smtp[738]: 83127B9: to=<someone@east.test>, relay=none, delay=0.01, delays=0/0/0/0, dsn=5.4.4, status=bounced (Host or domain name not found. Name service error for name=east.test type=AAAA: Host not found)
```

It was `lab2` that looked `east.test` up, failed, and sent the sender a bounce. On node 1, the bounce:

```console runnable node=1
$ grep -E '^(From|Subject):' /var/mail/learner
From: learner@north.test
Subject: Round trip
From: Mail Delivery System <MAILER-DAEMON@south.test>
Subject: Undelivered Mail Returned to Sender
Subject: To the east
From: learner@north.test
```

The bounce comes from `MAILER-DAEMON@south.test`, the name every server's bounces use, and carries the first message's own headers at its end, its `Subject:` and `From:`, so that the sender can tell which message failed.

A real smarthost is a provider's server, which will not trust an address but wants a login, on the submission port, over TLS. The lines of `main.cf` for one, with the password in a map of its own:

```text
relayhost = [smtp.example.net]:587
smtp_sasl_auth_enable = yes
smtp_sasl_password_maps = hash:/etc/postfix/sasl_passwd
smtp_sasl_security_options = noanonymous
smtp_tls_security_level = encrypt
```

`/etc/postfix/sasl_passwd` holds one line, `[smtp.example.net]:587 user:password`, owned by root with mode `600`, and `postmap` builds its `.db`. A machine that only sends, and takes no mail at all, is a **null client**: `relayhost` set, `inet_interfaces = loopback-only` so that nothing outside reaches its `smtpd`, and `mydestination` empty, so that even its own users' mail goes to the smarthost. It is `Satellite system` in `dpkg-reconfigure postfix`. On node 1, `lab1` goes back to delivering its own mail:

```console runnable node=1
$ sudo postconf -e 'relayhost ='

$ sudo postfix reload
postfix/postfix-script: refreshing the Postfix mail system
```

## TLS between servers

SMTP was plain text, and a message crossing the internet could be read and changed by every network it passed. **STARTTLS**, RFC 3207, adds TLS to the same port: the server offers `STARTTLS` in its answer to `EHLO`, the client sends `STARTTLS`, the two make a TLS session, the client says `EHLO` again, and the rest of the session is encrypted. Both sides of a server need it: **`smtpd`** offers it to clients, with a certificate and its key, and **`smtp`** uses it when it delivers to other servers.

Ubuntu's `/usr/share/postfix/main.cf.tls` has the lines a package install with its questions adds, with Ubuntu's own self-signed certificate. Here the certificate comes from the lab's certificate authority, as in *A certificate authority* in [[tls-and-certificates]]. On node 1, `tls-lab` makes the CA, then a certificate for `mail.north.test`:

```console runnable node=1
$ sudo /usr/local/lib/lab/tls-lab >/dev/null

$ sudo /usr/local/lib/lab/tls-lab issue mail.north.test

$ ls -l /etc/ssl/lab/mail.north.test.*
-rw-r--r-- 1 root root 1336 Nov  1 03:35 /etc/ssl/lab/mail.north.test.chain.crt
-rw-r--r-- 1 root root  692 Nov  1 03:35 /etc/ssl/lab/mail.north.test.crt
-rw------- 1 root root  241 Nov  1 03:35 /etc/ssl/lab/mail.north.test.key

$ openssl x509 -in /etc/ssl/lab/mail.north.test.crt -noout -subject -issuer -ext subjectAltName
subject=CN=mail.north.test
issuer=O=Lab, CN=Lab Issuing CA
X509v3 Subject Alternative Name:
    DNS:mail.north.test
```

`mail.north.test.chain.crt` is the certificate and the issuing CA's after it, what a server sends, and `mail.north.test.key` the key, which only root may read. On node 1, `smtpd` gets them:

```console runnable node=1
$ sudo postconf -e 'smtpd_tls_chain_files = /etc/ssl/lab/mail.north.test.key, /etc/ssl/lab/mail.north.test.chain.crt' 'smtpd_tls_security_level = may' 'smtpd_tls_loglevel = 1' 'smtpd_tls_received_header = yes'

$ sudo postfix reload
postfix/postfix-script: refreshing the Postfix mail system
```

- **`smtpd_tls_chain_files`** is the key, then the certificates, in one list; older settings, `smtpd_tls_cert_file` and `smtpd_tls_key_file`, do the same as two.
- **`smtpd_tls_security_level = may`** offers STARTTLS and does not require it: a server on port 25 has to take mail from servers that cannot do TLS, or it loses their mail. **`encrypt`** requires it, which RFC 3207 forbids for a public MX and which is for ports that only a site's own clients use.
- **`smtpd_tls_loglevel = 1`** logs a line for each TLS session, and **`smtpd_tls_received_header`** writes the session into the `Received:` header.

**`posttls-finger`** is Postfix's tool for looking at a server's TLS: it connects as `smtp` would, does STARTTLS, and says what it found. On node 1, with **`-c`**, no mail sent, **`-l secure`**, the certificate checked against the trust given with **`-F`**, the lab's root CA:

```console runnable node=1
$ posttls-finger -c -l secure -F /srv/ca/root/ca.crt '[mail.north.test]:25'
posttls-finger: warning: DNSSEC validation may be unavailable
posttls-finger: warning: reason: dnssec_probe 'ns:.' received no response: Host or domain name not found. Name service error for name=. type=NS: Host not found, try again
posttls-finger: mail.north.test[10.200.1.2]:25: matched peername: mail.north.test
posttls-finger: mail.north.test[10.200.1.2]:25: subject_CN=mail.north.test, issuer=Lab Issuing CA, cert fingerprint=63:73:DD:6C:EF:91:E1:41:B8:C4:B1:88:98:70:48:71:3B:0D:FA:D4:B0:8F:98:49:83:09:D5:30:77:FE:83:B2, pkey fingerprint=FC:7E:50:7E:1F:4B:58:17:F9:F1:75:BA:C8:20:C5:6D:AC:73:D4:93:54:D6:6E:C1:37:A5:84:78:6E:4B:6E:11
posttls-finger: Verified TLS connection established to mail.north.test[10.200.1.2]:25: TLSv1.3 with cipher TLS_AES_256_GCM_SHA384 (256/256 bits) key-exchange x25519 server-signature ECDSA (prime256v1) server-digest SHA256
```

The first two lines are `posttls-finger` checking whether the lab's resolver does DNSSEC, which it does not; they are about DANE, below, and do not touch the rest. Then the name in the certificate matched `mail.north.test`, its issuer, and `Verified TLS connection established`, with the TLS version and cipher.

On the client side, **`smtp_tls_security_level`** decides, for each server `smtp` delivers to:

| Level | `smtp` |
| ----- | ------ |
| `none`, or empty | never uses TLS, Postfix's default |
| `may` | uses TLS when the server offers it, with no check of its certificate, and sends in plain text when it does not |
| `encrypt` | requires TLS, with no check of the certificate |
| `dane` | checks the certificate against the server's TLSA records, when its DNS has DNSSEC, and acts as `may` when not |
| `verify`, `secure` | requires TLS and a certificate the client trusts with the server's name in it |

On node 2, `lab2`'s `smtp` goes to `may`, and `learner` there sends to `learner@north.test`:

```console runnable node=2
$ sudo postconf -e 'smtp_tls_security_level = may' 'smtp_tls_loglevel = 1'

$ sudo postfix reload
postfix/postfix-script: refreshing the Postfix mail system

$ echo "Sealed on the way." | mail -s "Over TLS" learner@north.test

$ sudo grep -F 'TLS connection established' /var/log/mail.log
2026-11-01T03:35:38.545155+00:00 lab2 postfix/smtp[806]: Untrusted TLS connection established to mail.north.test[10.200.1.2]:25: TLSv1.3 with cipher TLS_AES_256_GCM_SHA384 (256/256 bits) key-exchange x25519 server-signature ECDSA (prime256v1) server-digest SHA256
```

`Untrusted TLS connection established`: encrypted, and `lab2` has no way to know whose certificate it was, since the lab's CA is `lab1`'s alone and `lab2` does not trust it. On node 1, `lab1`'s side, and the header:

```console runnable node=1
$ sudo grep -F 'TLS connection established from' /var/log/mail.log
2026-11-01T03:35:36.530317+00:00 lab1 postfix/smtpd[842]: Anonymous TLS connection established from lab1[10.200.1.2]: TLSv1.3 with cipher TLS_AES_256_GCM_SHA384 (256/256 bits) key-exchange x25519 server-signature ECDSA (prime256v1) server-digest SHA256
2026-11-01T03:35:38.544677+00:00 lab1 postfix/smtpd[842]: Anonymous TLS connection established from lab2[10.200.2.2]: TLSv1.3 with cipher TLS_AES_256_GCM_SHA384 (256/256 bits) key-exchange x25519 server-signature ECDSA (prime256v1) server-digest SHA256

$ grep -A3 '^Received: from mail.south.test' /var/mail/learner | tail -n 4
Received: from mail.south.test (lab2 [10.200.2.2])
	(using TLSv1.3 with cipher TLS_AES_256_GCM_SHA384 (256/256 bits)
	 key-exchange x25519 server-signature ECDSA (prime256v1) server-digest SHA256)
	(No client certificate requested)
```

The first line is `posttls-finger`'s session, from `lab1` itself, and the second `lab2`'s. **`Anonymous`** is the client sending no certificate of its own, as servers delivering mail do not, and the `Received:` header keeps the session for whoever reads the message. On node 2, `secure`, which wants a certificate `lab2` trusts:

```console runnable node=2
$ sudo postconf -e 'smtp_tls_security_level = secure'

$ sudo postfix reload
postfix/postfix-script: refreshing the Postfix mail system

$ echo "Only with a certificate I trust." | mail -s "Secure" learner@north.test

$ sudo grep -F -e 'verification failed' -e 'not verified' /var/log/mail.log
2026-11-01T03:35:41.589862+00:00 lab2 postfix/smtp[874]: certificate verification failed for mail.north.test[10.200.1.2]:25: untrusted issuer /O=Lab/CN=Lab Root CA
2026-11-01T03:35:41.591916+00:00 lab2 postfix/smtp[874]: 8C4C8C3: to=<learner@north.test>, relay=mail.north.test[10.200.1.2]:25, delay=0.02, delays=0.01/0.01/0/0, dsn=4.7.5, status=deferred (Server certificate not verified)

$ sudo postconf -e 'smtp_tls_security_level = may'

$ sudo postfix reload
postfix/postfix-script: refreshing the Postfix mail system

$ sudo postqueue -f

$ mailq
Mail queue is empty
```

The certificate's issuer, the lab's root CA, is not in `lab2`'s trust, so `secure` would not send: `Server certificate not verified`, deferred. Back at `may`, the message went. This is why mail between servers is opportunistic: a sender cannot know which of the world's servers have a certificate it would trust, and `secure` everywhere would stop most mail. Two standards let a domain ask for more. **DANE**, RFC 7672, puts the server's key in `TLSA` records signed with DNSSEC, which `dane` checks. **MTA-STS**, RFC 8461, publishes over HTTPS a policy saying "my MX hosts have trusted certificates, use them", which Postfix reads with a helper such as `postfix-mta-sts-resolver`.

## SPF, DKIM and DMARC

A task in *How email moves* had `lab1` take a message whose envelope said `alex@south.test` and whose `From:` said `kim@south.test`, and nothing checked either. Three standards, all published in DNS by the domain whose name is used, let a receiver check:

- **SPF**, Sender Policy Framework, RFC 7208: which machines may send mail with the domain in the envelope sender, `MAIL FROM`. The receiver looks up the domain's `TXT` record starting `v=spf1` and checks the client's address against it.
- **DKIM**, DomainKeys Identified Mail, RFC 6376: the sending server signs the message, its body and chosen headers, with a private key, in a `DKIM-Signature:` header. The receiver fetches the public key from DNS and checks that nothing signed has changed.
- **DMARC**, RFC 7489: ties the two to the `From:` the reader sees. A message passes when SPF or DKIM passes for a domain that matches the `From:` domain, and the domain's record says what to do with one that fails, and where to send reports.

The lab's DNS publishes SPF and DMARC for its two domains. On node 1:

```console runnable node=1
$ dig +short TXT north.test
"v=spf1 mx -all"

$ dig +short TXT _dmarc.north.test
"v=DMARC1; p=reject; rua=mailto:postmaster@north.test"

$ dig +short MX north.test
10 mail.north.test.

$ dig +short TXT west.test
```

- **`v=spf1 mx -all`**: mail from `north.test` may come from the hosts of its `MX` records, `mail.north.test`, and from nowhere else, **`-all`**, a fail. Other parts name addresses, `ip4:198.51.100.0/24`, `a`, or another domain's list, `include:_spf.example.net`; `~all` is a soft fail, marked and not refused.
- **`v=DMARC1; p=reject; rua=mailto:...`**: a message whose `From:` is `north.test` and which passes neither aligned check should be refused, **`p=reject`**; `p=quarantine` would put it in spam, `p=none` only report. **`rua`** is where receivers send their daily reports of what they saw.
- `west.test` publishes nothing, so a receiver has no way to tell its mail from a forgery.

A DKIM key is a `TXT` record at a name made of a **selector** and `_domainkey`, so that a domain can have several keys at once, and the signature names the selector it used:

```text
mail2026._domainkey.north.test.  IN TXT  "v=DKIM1; k=rsa; p=MIIBIjANBgkqhkiG9w0BAQEFAAOC..."

DKIM-Signature: v=1; a=rsa-sha256; c=relaxed/relaxed; d=north.test; s=mail2026;
    h=from:to:subject:date:message-id; bh=2jUSOH9NhtVGCQWNr9BrIAPreKQjO6Sn7XIkfJVOzv8=;
    b=dzdVyOfAKCdLXdJOc9G2q8LoXSlEniSbav+yuU4zGeeruD00lszZVoG4ZHRNiYzR...
```

**`d=`** is the signing domain, **`s=`** the selector, **`h=`** the headers signed, **`bh=`** a hash of the body, and **`b=`** the signature. Postfix does none of the three itself: they are added by programs it calls for each message, a **milter** such as OpenDKIM, named in `smtpd_milters`, for DKIM signing and checking, and a policy service such as `postfix-policyd-spf-python`, in `smtpd_recipient_restrictions`, for SPF. SPF breaks when a message is forwarded, since the forwarding server is not in the original domain's list; DKIM survives, as long as nothing signed is changed on the way.

## Sendmail and Exim

Postfix is one of three MTAs a Linux machine is likely to run. All three take mail with SMTP, keep a queue, deliver locally and install a `sendmail` command, so the commands of *Postfix* work with each; their settings and their tools differ.

**Sendmail**, from Eric Allman at Berkeley in 1983, was the internet's MTA for twenty years. It is one program, running as root, configured by **`/etc/mail/sendmail.cf`**, a file of rewriting rules so terse that it is generated: an admin edits **`sendmail.mc`**, a list of `m4` macros such as `FEATURE` and `define`, and runs `m4` on it, which on Debian is `make -C /etc/mail` or `sendmailconfig`. Maps such as `/etc/mail/access`, who may relay, are built with `makemap`.

**Exim**, from Philip Hazel at the University of Cambridge in 1995, was for many years the MTA Debian installed by default. It is one program too, `exim4` on Debian with `exim` a link to it, run as root, with a readable configuration of **routers**, which decide where an address goes, and **transports**, which deliver it. Debian generates it from `/etc/exim4/update-exim4.conf.conf`, which `dpkg-reconfigure exim4-config` writes, and the templates in `/etc/exim4/`, with **`update-exim4.conf`**.

| Job | Postfix | Exim | Sendmail |
| --- | ------- | ---- | -------- |
| Settings | `main.cf`, `master.cf`, with `postconf` | `exim4.conf`, from `update-exim4.conf` | `sendmail.cf`, from `sendmail.mc` with `m4` |
| List the queue | `mailq`, `postqueue -p` | `exim -bp`, `exiqgrep` | `mailq`, `sendmail -bp` |
| Try the queue now | `postqueue -f` | `exim -qff` | `sendmail -q` |
| Deliver one message | `postqueue -i ID` | `exim -M ID` | `sendmail -qI ID` |
| Delete one message | `postsuper -d ID` | `exim -Mrm ID` | remove its files from `/var/spool/mqueue` |
| Where an address goes | `sendmail -bv ADDRESS` | `exim -bt ADDRESS` | `sendmail -bv ADDRESS` |
| Logs | `/var/log/mail.log` | `/var/log/exim4/mainlog`, `rejectlog`, `paniclog` | `/var/log/mail.log` |
| Queue directory | `/var/spool/postfix` | `/var/spool/exim4` | `/var/spool/mqueue` |

`exim -bt` and `-bv` test routing without sending; `exiwhat` shows what each running Exim process is doing. Installing one MTA removes another: in Debian and Ubuntu they all provide `mail-transport-agent`, and only one can be installed.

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
- **Testing for an open relay from the server itself.** A server trusts its own machine, so it relays for it; the test has to come from an address it should not trust.
- **Widening `mynetworks` to let one client through.** `0.0.0.0/0`, or a whole provider's range, makes the server an open relay; add the client's own address, `/32`, or have it log in.
- **`relayhost = mail.example.net` without brackets.** Postfix then looks up the MX records of `mail.example.net`, which a host has none of; `[mail.example.net]` is the host itself.
- **`smtpd_tls_security_level = encrypt` on port 25.** Servers that cannot do TLS can no longer deliver, and RFC 3207 forbids it for a public MX; `may` is the level for port 25.
- **The certificate without its chain.** A server sending its own certificate alone leaves clients without the issuing CA's, and only some find it; `smtpd_tls_chain_files` takes the chain.
- **Reading `Untrusted TLS connection` as no encryption.** The session is encrypted; the client only could not check whose certificate it was.
- **Expecting SPF to survive forwarding.** A forwarded message comes from the forwarder's address, which the original domain's SPF does not list; DKIM is what passes.
- **Publishing `p=reject` first.** DMARC's reports show which of a domain's own senders would fail; start with `p=none`, read them, then tighten.
```

```quiz
id: rs-relaying
question: "lab2 serves `south.test` with Postfix's default restrictions. Which message does lab2 refuse with `Relay access denied`?"
options:
  - text: "One from lab1, for `learner@north.test`"
    correct: true
  - "One from lab1, for `alex@south.test`"
  - "One from lab2 itself, for `learner@north.test`"
  - "One from any client, for `postmaster@south.test`"
explain: "Mail for lab2's own domain comes from anyone. Mail for another domain is relaying, which `permit_mynetworks` allows for lab2 itself and nobody else, since lab1 has not logged in."
```

```quiz
id: rs-defer
question: "Why does Postfix's default end with `defer_unauth_destination`, a `454`, and not `reject_unauth_destination`, a `554`?"
options:
  - text: "So that a mistake in the server's own settings delays its users' mail, which they can resend, instead of bouncing it"
    correct: true
  - "Because a `554` would make the client retry for five days"
  - "Because a `454` makes the client log in and try again"
  - "Because RFC 5321 forbids a `5xx` answer to `RCPT TO`"
explain: "A `4xx` answer makes the client keep the message and try later, so a server that wrongly thinks its own users are strangers costs a delay; a `5xx` bounces at once."
```

```quiz
id: rs-brackets
question: "What does `relayhost = [smtp.example.net]:587` do that `relayhost = smtp.example.net` does not?"
options:
  - text: "Connects to the address of `smtp.example.net` itself, on port 587, with no MX lookup"
    correct: true
  - "Uses TLS for the connection"
  - "Logs in to the smarthost with SASL"
  - "Tries several smarthosts in turn"
explain: "Brackets turn off the MX lookup and the port follows. TLS and the login come from `smtp_tls_security_level` and `smtp_sasl_auth_enable`, whatever the brackets."
```

```quiz
id: rs-may
question: "A public MX has `smtpd_tls_security_level = may`. A server that cannot do TLS connects. What happens?"
options:
  - text: "It delivers in plain text, as before TLS"
    correct: true
  - "It is refused with `530 Must issue a STARTTLS command first`"
  - "It is refused at the TCP connection"
  - "It delivers, and the message is marked as spam"
explain: "`may` offers STARTTLS without requiring it. `encrypt` would answer `530` to the server's `MAIL FROM`, and lose its mail."
```

```quiz
id: rs-untrusted
question: "lab2's log says `Untrusted TLS connection established to mail.north.test`. What does that mean?"
options:
  - text: "The session was encrypted, and lab2 could not check the certificate against a CA it trusts"
    correct: true
  - "The session fell back to plain text"
  - "lab1 refused lab2's own certificate"
  - "The certificate was for another name"
explain: "`Untrusted` is about the certificate, not the encryption. With `smtp_tls_security_level = may` it is still used; `secure` or `verify` would defer the mail."
```

```quiz
id: rs-spf
question: "`north.test` publishes `v=spf1 mx -all`. Which check does a receiver make with it?"
options:
  - text: "Whether the client's address is one of `north.test`'s MX hosts, for a message whose `MAIL FROM` is in `north.test`"
    correct: true
  - "Whether the message's `From:` header is in `north.test`"
  - "Whether the message carries a signature from `north.test`"
  - "Whether the receiver's own MX accepts mail for `north.test`"
explain: "SPF checks the envelope sender's domain against the connecting address. The `From:` header is DMARC's subject, and a signature is DKIM's."
```

```quiz
id: rs-dkim-forward
question: "A message from `north.test` is forwarded by a mailing list that changes nothing in it. Which check still passes at the final receiver?"
options:
  - text: "DKIM, since the signed headers and body did not change"
    correct: true
  - "SPF, since the envelope sender is still `north.test`"
  - "Both, since nothing in the message changed"
  - "Neither, since any forwarding breaks both"
explain: "The final receiver sees the list's server connecting, which `north.test`'s SPF does not list. A DKIM signature is checked against the message, wherever it came from."
```

```quiz
id: rs-exim
question: "On a Debian server running Exim, which command lists the mail queue, as `mailq` does on Postfix?"
options:
  - text: "`exim -bp`"
    correct: true
  - "`exim -bt`"
  - "`exim -qff`"
  - "`update-exim4.conf`"
explain: "`-bp` prints the queue, like Sendmail's option of the same name, and `mailq` works too. `-bt` tests where an address would go, `-qff` tries the whole queue now, and `update-exim4.conf` builds the configuration."
```

```task
id: rs-closed
title: Close the open relay
goal: |
  `lab1` relays mail from anyone who connects. Close it, so that it relays for `lab1` itself alone, and still takes mail for `north.test` from everyone.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/mail-lab postfix; postconf -e "mynetworks = 0.0.0.0/0"; postfix reload' >/dev/null 2>&1
hints:
  - '`postconf -n` shows what `main.cf` sets: one of its lines trusts every address.'
  - 'Ubuntu''s `main.cf` trusts `127.0.0.0/8`, the machine itself.'
  - '`sudo postfix reload` after `postconf -e`.'
checks:
  - name: lab2 cannot relay through lab1
    node: 2
    run: |
      lab run 'printf "Subject: check\n\nrelay\n" > /tmp/relay.eml; curl -sS --mail-from check@south.test --mail-rcpt someone@south.test -T /tmp/relay.eml smtp://10.200.1.2/check 2>&1 | grep -o "RCPT failed"'
    expect: "RCPT failed"
  - name: lab2 can still send to north.test
    node: 2
    run: |
      lab run 'printf "Subject: check\n\nin\n" > /tmp/in.eml; curl -sS --mail-from check@south.test --mail-rcpt learner@north.test -T /tmp/in.eml smtp://10.200.1.2/check && echo accepted'
    expect: "accepted"
  - name: lab1 can still relay for itself
    run: |
      lab run 'printf "Subject: check\n\nout\n" > /tmp/out.eml; curl -sS --mail-from learner@north.test --mail-rcpt someone@south.test -T /tmp/out.eml smtp://127.0.0.1/check && echo accepted'
    expect: "accepted"
solution: |
  lab run 'postconf -e "mynetworks = 127.0.0.0/8"; postfix reload'
```

```task
id: rs-smarthost
title: Send through the smarthost
goal: |
  Make `lab1` send all its mail for other domains through `mail.south.test`, connecting to that host itself with no MX lookup, on port 25.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/mail-lab postfix' >/dev/null 2>&1
hints:
  - '`relayhost` names the smarthost.'
  - 'Brackets around a name turn off the MX lookup.'
  - '`sudo postfix reload` after `postconf -e`.'
checks:
  - name: relayhost is mail.south.test itself
    run: |
      lab run 'postconf -xh relayhost | sed "s/:25\$//"'
    expect: "[mail.south.test]"
  - name: mail for another domain goes to mail.south.test
    timeout: 60
    run: |
      lab run 'echo check | mail -s check-smarthost someone@east.test; i=0; until grep -q "to=<someone@east.test>.*mail\.south\.test\[10\.200\.2\.2\]" /var/log/mail.log || [ $i -ge 450 ]; do i=$((i+1)); sleep 0.1; done; grep -q "to=<someone@east.test>.*mail\.south\.test\[10\.200\.2\.2\]" /var/log/mail.log && echo used'
    expect: "used"
solution: |
  lab run 'postconf -e "relayhost = [mail.south.test]"; postfix reload'
```

```task
id: rs-tls
title: STARTTLS on lab1
goal: |
  Make `lab1`'s `smtpd` offer STARTTLS with the lab's certificate for `mail.north.test`, `/etc/ssl/lab/mail.north.test.chain.crt` with its key `/etc/ssl/lab/mail.north.test.key`, so that a client trusting the lab's root CA verifies it. Servers that cannot do TLS must still be able to deliver.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/mail-lab postfix; /usr/local/lib/lab/tls-lab; /usr/local/lib/lab/tls-lab issue mail.north.test' >/dev/null 2>&1
hints:
  - '`smtpd_tls_chain_files` takes the key, then the certificates.'
  - '`smtpd_tls_security_level` decides whether STARTTLS is offered or required.'
  - '`posttls-finger -c -l secure -F /srv/ca/root/ca.crt ''[mail.north.test]:25''` checks it.'
checks:
  - name: a client trusting the lab's CA verifies lab1
    timeout: 60
    run: |
      lab run 'timeout -s KILL 20 posttls-finger -c -l secure -F /srv/ca/root/ca.crt "[mail.north.test]:25" 2>&1 | grep -o "Verified TLS connection established"'
    expect: "Verified TLS connection established"
  - name: mail without TLS is still taken
    run: |
      lab run 'printf "Subject: check\n\nplain\n" > /tmp/plain.eml; curl -sS --mail-from check@south.test --mail-rcpt learner@north.test -T /tmp/plain.eml smtp://127.0.0.1/check && echo accepted'
    expect: "accepted"
solution: |
  lab run 'postconf -e "smtpd_tls_chain_files = /etc/ssl/lab/mail.north.test.key, /etc/ssl/lab/mail.north.test.chain.crt" "smtpd_tls_security_level = may"; postfix reload'
```
