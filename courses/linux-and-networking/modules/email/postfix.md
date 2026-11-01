---
id: postfix
title: "Postfix"
summary: "lab1's Postfix built by hand from Ubuntu's own `main.cf`: its settings read and changed with `postconf`, its services in `master.cf`, local mail sent with `mail` and `sendmail` and read with `mail`, aliases in `/etc/aliases` with `newaliases`, a user's `~/.forward`, the queue in `/var/spool/postfix` watched with `mailq` and `postqueue`, read with `postcat` and held, released and deleted with `postsuper`, size limits, and a second domain, `west.test`, taken in as a virtual alias domain."
minutes: 60
objectives:
  - Build a working `main.cf` from Ubuntu's, and read and change it with `postconf`, `postconf -n`, `-d`, `-x` and `-e`
  - Say what `myhostname`, `mydomain`, `myorigin` and `mydestination` decide, and what `master.cf`'s services and columns are
  - Send local mail with `mail` and `sendmail`, and read it with `mail`
  - Make aliases in `/etc/aliases`, to users, lists, remote addresses and commands, load them with `newaliases`, and check them with `postalias -q`
  - Forward a user's mail with `~/.forward`, keeping a copy with `\user`
  - Use the `sendmail` commands every MTA installs, `mailq`, `newaliases` and `sendmail` with `-t`, `-f`, `-bv`, `-bp`, `-bi` and `-q`
  - Watch the queue with `mailq` and `postqueue -p` and `-j`, read a message with `postcat`, and hold, release, delete and flush with `postsuper` and `postqueue -f`
  - Find Postfix's logs in `/var/log/`, set its size limits, and take mail for another domain with `virtual_alias_domains`
sources:
  - title: "LPI 108.3: Mail Transfer Agent (MTA) basics"
    url: https://wiki.lpi.org/wiki/LPIC-1_Objectives_V5.0#108.3_Mail_Transfer_Agent_.28MTA.29_basics
  - title: "LPI 211.1: Using e-mail servers"
    url: https://wiki.lpi.org/wiki/LPIC-2_Objectives_V4.5#211.1_Using_e-mail_servers_.28weight:_4.29
  - title: "postconf(5): Postfix configuration parameters"
    url: https://www.postfix.org/postconf.5.html
  - title: "postconf(1)"
    url: https://www.postfix.org/postconf.1.html
  - title: "master(5): Postfix master process configuration file format"
    url: https://www.postfix.org/master.5.html
  - title: "aliases(5)"
    url: https://www.postfix.org/aliases.5.html
  - title: "local(8): Postfix local mail delivery"
    url: https://www.postfix.org/local.8.html
  - title: "sendmail(1): Postfix to Sendmail compatibility interface"
    url: https://www.postfix.org/sendmail.1.html
  - title: "postqueue(1)"
    url: https://www.postfix.org/postqueue.1.html
  - title: "postsuper(1)"
    url: https://www.postfix.org/postsuper.1.html
  - title: "postcat(1)"
    url: https://www.postfix.org/postcat.1.html
  - title: "Postfix Virtual Domain Hosting Howto"
    url: https://www.postfix.org/VIRTUAL_README.html
  - title: "mailx(1)"
    url: https://manpages.debian.org/unstable/bsd-mailx/bsd-mailx.1.en.html
resources:
  - title: "Postfix Basic Configuration"
    url: https://www.postfix.org/BASIC_CONFIGURATION_README.html
    kind: docs
    note: "Postfix's own walk through the handful of parameters this lesson sets, and why each has the default it has."
  - title: "Postfix Bottleneck Analysis"
    url: https://www.postfix.org/QSHAPE_README.html
    kind: docs
    note: "The queues inside `/var/spool/postfix`, how a message moves between them, and how to find what is stuck."
  - title: "Ubuntu Server documentation: Install and configure Postfix"
    url: https://documentation.ubuntu.com/server/how-to/mail-services/install-postfix/
    kind: guide
    note: "The same setup through the package's questions, with `dpkg-reconfigure postfix`, which this lesson does by hand."
---

## Postfix

**Postfix** is the MTA Ubuntu installs when a package asks for one. Wietse Venema wrote it at IBM in 1998 to replace **Sendmail**, the MTA of the time, which was one large program running as root, with a history of holes: Postfix is a team of small programs, each doing one job with as few rights as it needs, started and watched by **`master`**, which is the only one running as root. *How email moves* met some of them in the log: `smtpd`, the SMTP server; `pickup`, which takes mail from local users; `cleanup`, which finishes each message; `qmgr`, the queue manager; `smtp`, the SMTP client; and `local`, the delivery agent.

Its files:

- **`/etc/postfix/main.cf`**, the settings, one `parameter = value` a line.
- **`/etc/postfix/master.cf`**, the services `master` runs, and how.
- **`/var/spool/postfix/`**, the queue, a directory for each stage of a message's life.
- **`/etc/aliases`**, the local aliases, and **`/etc/mailname`**, the domain the machine's mail comes from, which Debian and Ubuntu add.

On node 1, `lab1` has Postfix installed and not set up. `mail-lab` without `postfix` starts the lab's DNS alone:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/mail-lab

$ ls /etc/postfix/
dynamicmaps.cf  main.cf.proto  master.cf  master.cf.proto  postfix-files  postfix-files.d  sasl

$ postconf myhostname
postconf: fatal: open /etc/postfix/main.cf: No such file or directory

$ systemctl is-enabled postfix
disabled
```

The package was installed without its questions answered, which is the answer `No configuration`: there is a `master.cf`, and no `main.cf`. On a machine of your own, **`sudo dpkg-reconfigure postfix`** asks the questions again, for a site sending and taking mail itself, one sending through a smarthost, or one with local mail only, and writes a `main.cf` from the answers. Here it is done by hand, from the file the package keeps for it.

## main.cf

The package keeps Ubuntu's starting `main.cf` in **`/usr/share/postfix/`**, with Postfix's own sample, `main.cf.dist`, every parameter with a comment, and `main.cf.tls`, the TLS lines *Relaying and security* uses. On node 1, the lines of Ubuntu's that are not comments:

```console runnable node=1
$ ls /usr/share/postfix/
dynamicmaps.cf  main.cf.debian  main.cf.dist  main.cf.tls  makedefs.out  master.cf.dist  postinst.functions

$ grep -Ev '^(#|$)' /usr/share/postfix/main.cf.debian
compatibility_level = 3.9
myorigin = $myhostname
smtpd_banner = $myhostname ESMTP $mail_name (Ubuntu)
inet_protocols = all
mynetworks_style = host
mynetworks = 127.0.0.0/8
mydestination = $myhostname, localhost.$mydomain, localhost
mailbox_size_limit = 51200000
mailbox_command =
alias_maps = $alias_database, nis:mail.aliases
alias_database = hash:/etc/aliases
biff = no
recipient_delimiter =
relayhost =
cyrus_sasl_config_path = /etc/postfix/sasl
```

One by one:

- **`compatibility_level`** keeps the defaults of the Postfix version named, so that an upgrade does not change how a server behaves until its admin raises it.
- **`myorigin`** is the domain added to mail from local users with a bare name, `learner` becoming `learner@` and it.
- **`smtpd_banner`** is the `220` line. **`inet_protocols`** is IPv4 and IPv6.
- **`mynetworks`** is the clients trusted to send mail anywhere through this server, *Relaying and security*'s subject: here, the machine itself.
- **`mydestination`** is the domains this server delivers to its own users. Mail for any other goes on to that domain's server.
- **`mailbox_size_limit`** is the largest a mailbox may grow, in bytes, about 50 MB. **`mailbox_command`**, empty, leaves delivery to `local` itself.
- **`alias_maps`** is where `local` looks aliases up, and **`alias_database`** the file `newaliases` builds.
- **`biff`** is the old `comsat` service that told logged-in users of new mail. **`recipient_delimiter`** set to `+` would make `learner+lists` an address of `learner`'s; empty, it is off. **`relayhost`**, empty, sends mail straight to each domain's MX.
- **`cyrus_sasl_config_path`** is where the Cyrus SASL library looks for its settings, which this module does not use.

A value can name another parameter as `$name`, and a parameter the file does not set has a default, which for some comes from the machine. On node 1, the file goes in place, and **`postconf`** prints what Postfix will use:

```console runnable node=1
$ sudo cp /usr/share/postfix/main.cf.debian /etc/postfix/main.cf

$ postconf myhostname mydomain myorigin mydestination
myhostname = lab1.localdomain
mydomain = localdomain
myorigin = $myhostname
mydestination = $myhostname, localhost.$mydomain, localhost
```

`myhostname` defaults to the machine's name, with `.localdomain` added when, as here, it has no dot, and `mydomain` to that name without its first part. Neither is right for `north.test`. **`postconf -e`** edits `main.cf`, a parameter at a time, changing its line or adding one:

```console runnable node=1
$ sudo postconf -e 'myhostname = mail.north.test' 'mydomain = north.test' 'myorigin = /etc/mailname' 'mydestination = $myhostname, $mydomain, localhost' 'alias_maps = hash:/etc/aliases'

$ echo north.test | sudo tee /etc/mailname
north.test

$ postconf -n
alias_database = hash:/etc/aliases
alias_maps = hash:/etc/aliases
biff = no
compatibility_level = 3.9
cyrus_sasl_config_path = /etc/postfix/sasl
inet_protocols = all
mailbox_command =
mailbox_size_limit = 51200000
mydestination = $myhostname, $mydomain, localhost
mydomain = north.test
myhostname = mail.north.test
mynetworks = 127.0.0.0/8
mynetworks_style = host
myorigin = /etc/mailname
recipient_delimiter =
relayhost =
smtpd_banner = $myhostname ESMTP $mail_name (Ubuntu)

$ postconf -x mydestination
mydestination = mail.north.test, north.test, localhost

$ postconf -d message_size_limit mailbox_size_limit
message_size_limit = 10240000
mailbox_size_limit = 51200000

$ postconf -h myorigin
/etc/mailname

$ postconf | wc -l
967
```

`myorigin` reads the domain from **`/etc/mailname`**, as Debian's packages do: `learner`'s mail is from `learner@north.test`. `mydestination` takes the server's own name and the bare domain, so `learner@north.test` is delivered here. `alias_maps` loses `nis:mail.aliases`, the aliases of NIS, an old directory service the lab has none of: Postfix would log a warning at every delivery.

`postconf` takes a name or several:

- With no option it prints what Postfix uses, from `main.cf` or the default.
- **`-n`** prints only what `main.cf` sets, the lines to read when a server misbehaves.
- **`-d`** prints the defaults, whatever the file says.
- **`-x`** expands the `$name`s.
- **`-h`** prints the value alone, for scripts.
- **`-e`** sets, and **`-X`** removes a line, back to the default.

`postconf` alone prints every parameter, close to a thousand of them, as `wc -l` counted. `main.cf` can also be edited by hand; a line starting with a space or a tab goes on the line before it.

## master.cf

**`master.cf`** is the services: each line one that `master` runs, with eight columns. On node 1, its header, and the first lines **`postconf -M`** prints, without the comments:

```console runnable node=1
$ grep -A2 '^# service' /etc/postfix/master.cf
# service type  private unpriv  chroot  wakeup  maxproc command + args
#               (yes)   (yes)   (no)    (never) (100)
# ==========================================================================

$ postconf -M | head -n 5
smtp       inet  n       -       n       -       -       smtpd
pickup     unix  n       -       n       60      1       pickup
cleanup    unix  n       -       n       -       0       cleanup
qmgr       unix  n       -       n       300     1       qmgr
tlsmgr     unix  -       -       n       1000?   1       tlsmgr
```

- **service** and **type**: a name and how it is reached, `inet` a TCP port, by its name in `/etc/services`, `unix` a socket in the queue directory, `fifo` or `pass`. The first line is port `smtp`, 25, served by `smtpd`.
- **private**: `n` makes a `unix` socket other programs may use too. **unpriv**: `n` runs as root, `-` as the `postfix` user.
- **chroot**: whether the program runs shut inside `/var/spool/postfix`. Ubuntu's is `n` for every service.
- **wakeup**: seconds between wake-ups that `master` sends, so `pickup` looks at the `maildrop` directory each minute at least. **maxproc**: the most processes at once, `-` the default, 100, and `0` no limit.
- **command**: the program, in `/usr/lib/postfix/sbin/`, and `-o` options that override `main.cf` for this service alone.

The rest are the queue's services, the delivery agents, and some that only start when used. *IMAP and POP3* adds a service, `submission` on port 587, with `postconf -M`.

## Aliases, and starting Postfix

`local` reads aliases from **`/etc/aliases`**, a line each: a local name, a colon, and where its mail goes. Ubuntu leaves it to the package's questions, so on node 1 it gets the two lines every server has, `postmaster`, the address RFC 5321 says every domain has to take, and `root`, whose mail goes to a person:

```console runnable node=1
$ printf '%s\n' 'postmaster: root' 'root: learner' | sudo tee /etc/aliases
postmaster: root
root: learner

$ sudo newaliases

$ ls -l /etc/aliases /etc/aliases.db
-rw-r--r-- 1 root root    31 Nov  1 03:20 /etc/aliases
-rw-r--r-- 1 root root 12288 Nov  1 03:20 /etc/aliases.db
```

`local` never reads `/etc/aliases` itself: it reads **`/etc/aliases.db`**, an indexed copy, which **`newaliases`** builds. After every change to the file, `newaliases` again, or nothing changes. Postfix is ready. On node 1, **`postfix check`** looks over its files and permissions first, and then it starts, with rsyslog, which the lab machine has off:

```console runnable node=1
$ sudo postfix check
updating /etc/localtime => /var/spool/postfix//etc/localtime
updating /etc/services => /var/spool/postfix//etc/services
updating /etc/resolv.conf => /var/spool/postfix//etc/resolv.conf
updating /etc/hosts => /var/spool/postfix//etc/hosts
updating /etc/host.conf => /var/spool/postfix//etc/host.conf
updating /etc/nsswitch.conf => /var/spool/postfix//etc/nsswitch.conf

$ sudo systemctl enable --now rsyslog postfix
Synchronizing state of postfix.service with SysV service script with /usr/lib/systemd/systemd-sysv-install.
Executing: /usr/lib/systemd/systemd-sysv-install enable postfix
Created symlink '/etc/systemd/system/syslog.service' → '/usr/lib/systemd/system/rsyslog.service'.
Created symlink '/etc/systemd/system/multi-user.target.wants/rsyslog.service' → '/usr/lib/systemd/system/rsyslog.service'.
Created symlink '/etc/systemd/system/multi-user.target.wants/postfix.service' → '/usr/lib/systemd/system/postfix.service'.

$ sudo postfix status
postfix/postfix-script: the Postfix mail system is running: PID: 771
```

`postfix check` found nothing wrong, and copied the files a chrooted service would need into `/var/spool/postfix/etc/`, which Ubuntu does whether a service uses it or not. Without rsyslog, Postfix's lines would reach the journal alone, and there would be no `/var/log/mail.log`. **`postfix`** itself is the control command: `start`, `stop`, `status`, `reload`, which makes the daemons read `main.cf` again, and `flush`.

## Local mail

On node 1, two messages to `learner`, one with `mail` and one with **`sendmail -t`**, which takes the recipients from the message's `To:`, `Cc:` and `Bcc:` headers:

```console runnable node=1
$ echo "The first local message." | mail -s "First" learner

$ printf 'To: learner\nCc: root\nSubject: Two copies\n\nOne for learner, one for root.\n' | sendmail -t

$ sudo grep -F 'status=sent' /var/log/mail.log
2026-11-01T03:20:56.613994+00:00 lab1 postfix/local[815]: 9520896: to=<learner@north.test>, orig_to=<learner>, relay=local, delay=0, delays=0/0/0/0, dsn=2.0.0, status=sent (delivered to mailbox)
2026-11-01T03:20:56.771617+00:00 lab1 postfix/local[815]: BC2989C: to=<learner@north.test>, orig_to=<learner>, relay=local, delay=0, delays=0/0/0/0, dsn=2.0.0, status=sent (delivered to mailbox)
2026-11-01T03:20:56.772398+00:00 lab1 postfix/local[815]: BC2989C: to=<learner@north.test>, orig_to=<root>, relay=local, delay=0, delays=0/0/0/0, dsn=2.0.0, status=sent (delivered to mailbox)
```

`orig_to=` is the address before the aliases: the second message went to `learner` and to `root`, which is `learner` too, so `learner` has it twice. `mail` with no address reads the mailbox: it lists the messages, and waits at a `&` for a command. On node 1, **`1`** prints the first, **`d`** deletes it, and **`q`** quits:

```console runnable node=1
$ mail
Mail version 8.1.2 01/15/2001.  Type ? for help.
"/var/mail/learner": 3 messages 3 new
>N  1 learner@north.tes  Sun Nov  1 03:20   17/527   First
 N  2 learner@north.tes  Sun Nov  1 03:20   15/466   Two copies
 N  3 learner@north.tes  Sun Nov  1 03:20   15/460   Two copies
& 1
Message 1:
From learner@north.test  Sun Nov  1 03:20:56 2026
X-Original-To: learner
To: learner@north.test
Subject: First
MIME-Version: 1.0
Content-Type: text/plain; charset="UTF-8"
Content-Transfer-Encoding: 8bit
Date: Sun, 01 Nov 2026 03:20:56 +0000 (UTC)
From: learner@north.test

The first local message.

& d
& q
Held 2 messages in /var/mail/learner
```

Each line of the list is a message: `N` new, `>` the current one, its number, sender, date, lines and bytes, and subject. `mail` hides some headers, as `/etc/mail.rc` tells it, `Received:` among them. Its commands: a number or **`p`** prints, **`h`** lists again, **`r`** replies, **`m ADDRESS`** writes a new one, **`d`** deletes, **`q`** quits, and **`x`** quits without changing anything. On `q`, messages read and not deleted move to `~/mbox`, and unread ones stay: here, two were held.

## The sendmail commands

Every MTA installs a **`sendmail`**, with the options Sendmail had, so that programs written for Sendmail, `mail`, `cron`, a web shop, work with any of them. Postfix's is a front end to its own commands:

| Command | Does |
| ------- | ---- |
| `sendmail ADDRESS...` | sends the message on standard input to the addresses |
| `sendmail -t` | sends it to the addresses in its `To:`, `Cc:` and `Bcc:` headers |
| `sendmail -f ADDRESS` | sets the envelope sender |
| `sendmail -bv ADDRESS` | sends nothing: mails the sender a report of where the address would go |
| `sendmail -bp`, `mailq` | lists the queue, as `postqueue -p` |
| `sendmail -q` | tries the queue again now, as `postqueue -f` |
| `sendmail -bi`, `newaliases` | rebuilds the aliases, as `postalias` on `alias_database` |

On node 1, where `postmaster` goes:

```console runnable node=1
$ sendmail -bv postmaster
Mail Delivery Status Report will be mailed to <learner>.

$ grep -F 'expanded from' /var/mail/learner
<learner@north.test> (expanded from <postmaster>): delivery via local: delivers
```

`postmaster` is `root`, which is `learner`, delivered by `local` to a mailbox.

## More aliases

An alias can name more than one place, separated by commas: users, addresses on other servers, a file the message is added to, a command it is piped to, or `:include:` and a file with more of them. On node 1, a second user, `kim`, and three more aliases:

```console runnable node=1
$ sudo useradd -m kim 2>/dev/null

$ printf '%s\n' 'team: learner, kim' 'sales: kim, alex@south.test' 'notify: "|/usr/bin/logger -t notify"' | sudo tee -a /etc/aliases
team: learner, kim
sales: kim, alex@south.test
notify: "|/usr/bin/logger -t notify"

$ sudo newaliases

$ postalias -q team hash:/etc/aliases
learner, kim

$ echo "For the whole team." | mail -s "Team" team

$ echo "Ring the bell." | mail -s "Notify" notify

$ sudo grep -F -e 'orig_to=<team>' -e 'orig_to=<notify>' /var/log/mail.log
2026-11-01T03:21:02.345467+00:00 lab1 postfix/local[943]: 52D32C3: to=<learner@north.test>, orig_to=<team>, relay=local, delay=0.01, delays=0/0.01/0/0, dsn=2.0.0, status=sent (delivered to mailbox)
2026-11-01T03:21:02.345583+00:00 lab1 postfix/local[943]: 52D32C3: to=<kim@north.test>, orig_to=<team>, relay=local, delay=0.01, delays=0/0.01/0/0, dsn=2.0.0, status=sent (delivered to mailbox)
2026-11-01T03:21:02.498484+00:00 lab1 postfix/local[943]: 78B82C8: to=<notify@north.test>, orig_to=<notify>, relay=local, delay=0, delays=0/0/0/0, dsn=2.0.0, status=sent (delivered to command: /usr/bin/logger -t notify)

$ sudo journalctl -t notify -o cat --no-pager
From learner@north.test  Sun Nov  1 03:21:02 2026
Return-Path: <learner@north.test>
X-Original-To: notify
Delivered-To: notify@north.test
Received: by mail.north.test (Postfix, from userid 1000)
	id 78B82C8; Sun, 01 Nov 2026 03:21:02 +0000 (UTC)
To: notify@north.test
Subject: Notify
MIME-Version: 1.0
Content-Type: text/plain; charset="UTF-8"
Content-Transfer-Encoding: 8bit
Message-Id: <20261101032102.78B82C8@mail.north.test>
Date: Sun, 01 Nov 2026 03:21:02 +0000 (UTC)
From: learner@north.test

Ring the bell.
```

**`postalias -q`** looks a name up the way `local` does, in the `.db`: the alias is loaded. `team` went to both users, and `notify` to `logger`, which read the whole message on its standard input, headers and body, and wrote each line to the journal. A command or a file named in `/etc/aliases` runs as `nobody`, Postfix's `default_privs`, never as root. `sales` has an address on another server, which the queue below sends to. Aliases are for local names alone: they apply to the domains in `mydestination`, and never to mail passing through.

## ~/.forward

A user without root can forward their own mail with **`~/.forward`**, a file in their home directory with the same right side an alias has. A name with a **`\`** in front is delivered to that user's mailbox and not looked up again, which is how a user keeps a copy. On node 1, `kim` keeps a copy and sends one to `learner`:

```console runnable node=1
$ printf '%s\n' '\kim, learner' | sudo -u kim tee /home/kim/.forward
\kim, learner

$ echo "Kim keeps a copy." | mail -s "Forwarded" kim

$ sudo grep -F 'orig_to=<kim>' /var/log/mail.log
2026-11-01T03:21:03.106698+00:00 lab1 postfix/local[943]: 19DD8CB: to=<kim@north.test>, orig_to=<kim>, relay=local, delay=0, delays=0/0/0/0, dsn=2.0.0, status=sent (delivered to mailbox)
2026-11-01T03:21:03.107225+00:00 lab1 postfix/local[943]: 19DD8CB: to=<kim@north.test>, orig_to=<kim>, relay=local, delay=0, delays=0/0/0/0, dsn=2.0.0, status=sent (forwarded as 1A13BCD)
2026-11-01T03:21:03.107764+00:00 lab1 postfix/local[943]: 1A13BCD: to=<learner@north.test>, orig_to=<kim>, relay=local, delay=0, delays=0/0/0/0, dsn=2.0.0, status=sent (delivered to mailbox)
```

`kim` had it in the mailbox, and `local` sent `learner`'s copy on as a new message, `forwarded as` and its queue ID. Without the `\`, `kim` in `kim`'s own `.forward` would be looked up again, which `local` stops as a loop, and nothing would be kept. `local` ignores a `.forward` that everyone can write to, with `warning: file /home/kim/.forward is world writable` in the log, and delivers to the mailbox. Postfix reads `.forward` files for local users alone, and `/etc/aliases` before them: an alias wins. On node 1, `kim`'s goes, so that the rest of `kim`'s mail stays with `kim`:

```console runnable node=1
$ sudo rm /home/kim/.forward
```

## The logs

On node 1, the mail-related logs in `/var/log/`, the files rsyslog writes for the `mail` facility:

```console runnable node=1
$ ls -l /var/log/mail.*
-rw-r----- 1 syslog adm 5921 Nov  1 03:21 /var/log/mail.log
```

**`/var/log/mail.log`** has every line, and **`/var/log/mail.err`** only the errors, so it appears with the first one. Both belong to the `adm` group, which the first user of an Ubuntu machine is in, and which `learner` here is not, so it reads them with `sudo`. The journal has the same lines, and **`journalctl -t postfix/smtp`** shows one program's. A machine without syslog, such as a container, can have Postfix write its own file: **`maillog_file = /var/log/postfix.log`**, which its `postlogd` writes.

## The queue

Mail for another domain waits in the queue until that domain's server takes it. On node 2, `lab2` gets Postfix for `south.test`, a user `alex`, and its Postfix stopped, so that lab1's mail for it waits:

```console runnable node=2
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/mail-lab postfix

$ sudo useradd -m alex 2>/dev/null

$ sudo systemctl stop postfix
```

On node 1, a message to `sales`, which is `kim` here and `alex` on lab2:

```console runnable node=1
$ echo "The numbers for the quarter." | mail -s "Sales" sales

$ sudo grep -F 'orig_to=<sales>' /var/log/mail.log
2026-11-01T03:21:09.495766+00:00 lab1 postfix/local[943]: 78C6CD0: to=<kim@north.test>, orig_to=<sales>, relay=local, delay=0, delays=0/0/0/0, dsn=2.0.0, status=sent (delivered to mailbox)
2026-11-01T03:21:09.496157+00:00 lab1 postfix/local[943]: 78C6CD0: to=<sales@north.test>, orig_to=<sales>, relay=local, delay=0, delays=0/0/0/0, dsn=2.0.0, status=sent (forwarded as 79053D2)
2026-11-01T03:21:09.501557+00:00 lab1 postfix/smtp[1064]: 79053D2: to=<alex@south.test>, orig_to=<sales>, relay=none, delay=0, delays=0/0/0/0, dsn=4.4.1, status=deferred (connect to mail.south.test[10.200.2.2]:25: Connection refused)

$ mailq
-Queue ID-  --Size-- ----Arrival Time---- -Sender/Recipient-------
79053D2         524 Sun Nov  1 03:21:09  learner@north.test
               (connect to mail.south.test[10.200.2.2]:25: Connection refused)
                                         alex@south.test

-- 0 Kbytes in 1 Request.
```

`local` expanded the alias: it delivered `kim`'s copy, and handed `alex@south.test`, an address on another server, back to the queue as a new message, `forwarded as` again, which `smtp` could not deliver, `dsn=4.4.1, status=deferred`. **`mailq`** lists the queue: each message's queue ID, size in bytes, arrival and sender, and under it each recipient it still has, with the reason it is waiting. `alex`'s copy waits, because nothing listens on lab2's port 25. It is `postqueue -p`, and `sendmail -bp`. **`postqueue -j`** prints the same as JSON, a line for each message, for scripts; on node 1, made readable with Python's `json.tool`:

```console runnable node=1
$ postqueue -j | python3 -m json.tool
{
    "queue_name": "deferred",
    "queue_id": "79053D2",
    "arrival_time": 1793503269,
    "message_size": 524,
    "forced_expire": false,
    "sender": "learner@north.test",
    "recipients": [
        {
            "address": "alex@south.test",
            "delay_reason": "connect to mail.south.test[10.200.2.2]:25: Connection refused"
        }
    ]
}
```

The message is in the **`deferred`** queue. `/var/spool/postfix/` has a directory for each queue: **`maildrop`**, where `sendmail` drops local mail for `pickup`; **`incoming`**, where `cleanup` writes finished messages; **`active`**, the ones `qmgr` is delivering, at most 20000; **`deferred`**, the ones that failed for now, which `qmgr` tries again from five minutes after to about an hour apart, for five days; **`hold`**, set aside by the admin; and **`corrupt`**, files it could not read. On node 1, the message's ID into a variable, and the message read with **`postcat`**: **`-q`** finds it by its ID, **`-h`** shows the headers alone:

```console runnable node=1
$ id=$(mailq | awk 'NR==2 {print $1}')

$ sudo postcat -hq "$id"
Received: by mail.north.test (Postfix)
	id 79053D2; Sun, 01 Nov 2026 03:21:09 +0000 (UTC)
Delivered-To: sales@north.test
Received: by mail.north.test (Postfix, from userid 1000)
	id 78C6CD0; Sun, 01 Nov 2026 03:21:09 +0000 (UTC)
To: sales@north.test
Subject: Sales
MIME-Version: 1.0
Content-Type: text/plain; charset="UTF-8"
Content-Transfer-Encoding: 8bit
Message-Id: <20261101032109.78C6CD0@mail.north.test>
Date: Sun, 01 Nov 2026 03:21:09 +0000 (UTC)
From: learner@north.test

$ sudo find /var/spool/postfix/deferred -type f
/var/spool/postfix/deferred/7/79053D2
```

The copy `local` forwarded carries a `Delivered-To:` with the alias it was delivered to, which `local` reads to catch a loop, and a second `Received:` line, for the new message. The queue file is named by the ID, in a subdirectory of its first character, so that no directory grows too large. `postcat` without `-h` shows the envelope too, and the rest. **`postsuper`** works on the queue as root: **`-h`** puts a message on hold, where `qmgr` leaves it alone, **`-H`** releases it, and **`-d`** deletes, by ID or `ALL`, in every queue or only the one named after it. On node 1, the sales message held, a second message sent by mistake, and the deferred ones deleted:

```console runnable node=1
$ sudo postsuper -h "$id"
postsuper: 79053D2: placed on hold
postsuper: Placed on hold: 1 message

$ echo "Ignore the last one." | mail -s "Oops" alex@south.test

$ mailq
-Queue ID-  --Size-- ----Arrival Time---- -Sender/Recipient-------
B19BADA         390 Sun Nov  1 03:21:10  learner@north.test
               (connect to mail.south.test[10.200.2.2]:25: Connection refused)
                                         alex@south.test

79053D2!        524 Sun Nov  1 03:21:09  learner@north.test
               (connect to mail.south.test[10.200.2.2]:25: Connection refused)
                                         alex@south.test

-- 0 Kbytes in 2 Requests.

$ sudo postsuper -d ALL deferred
postsuper: Deleted: 1 message

$ sudo postsuper -H ALL
postsuper: Released from hold: 1 message
```

A **`!`** after an ID is a held message, and a **`*`** one in the active queue. The second message failed as the first had, and `-d ALL deferred` deleted it, the only one in `deferred`, and left the held one, which `-H ALL` released. On node 2, lab2's Postfix starts again:

```console runnable node=2
$ sudo systemctl start postfix
```

On node 1, **`postqueue -f`** flushes the queue: every deferred message is tried now, without waiting for its next turn:

```console runnable node=1
$ sudo postqueue -f

$ mailq
Mail queue is empty
```

On node 2, `alex` has the sales message:

```console runnable node=2
$ sudo grep -E '^(Subject|X-Original-To):' /var/mail/alex
X-Original-To: alex@south.test
Subject: Sales
```

## Size limits

**`message_size_limit`** is the largest message Postfix takes, 10 MB by default, which `smtpd` announces as `SIZE` and refuses above with `552 5.3.4 Message size exceeds fixed limit`; **`mailbox_size_limit`** is the largest a mailbox file may grow, and postconf(5) says it must not be smaller. On node 1, the first set to 20 kB, and a message of 30 kB:

```console runnable node=1
$ sudo postconf -e 'message_size_limit = 20000'

$ sudo postfix reload
postfix/postfix-script: refreshing the Postfix mail system

$ head -c 30000 /dev/zero | tr '\0' 'x' | fold -w 70 | mail -s "Too big" learner
postdrop: warning: uid=1000: File too large
sendmail: warning: mail_stream_cleanup: close error
sendmail: fatal: learner(1000): message file too big
Can't send mail: sendmail process failed with error code 75

$ sudo cat /var/log/mail.err
2026-11-01T03:21:14.421847+00:00 lab1 postfix/sendmail[1271]: fatal: learner(1000): message file too big

$ sudo postconf -X message_size_limit

$ sudo postfix reload
postfix/postfix-script: refreshing the Postfix mail system
```

`head`, `tr` and `fold` made 30000 `x`s in lines of 70. The message never got into the queue: `postdrop`, which writes local mail into `maildrop`, stopped at the limit, and the error is the first line of `/var/log/mail.err`. **`postfix reload`** makes the daemons read `main.cf` again, after a change, without dropping the mail being delivered, and `postconf -X` took the line out, back to 10 MB.

## A second domain

`west.test` has no machine of its own: its MX is lab1. A server can take mail for a domain without delivering it to users of that name: a **virtual alias domain** is one whose every address is mapped to another, local or not, and whose other addresses are refused. On node 1, `west.test`'s two addresses, in a map file:

```console runnable node=1
$ printf '%s\n' 'info@west.test    learner' 'shop@west.test    kim, alex@south.test' | sudo tee /etc/postfix/virtual
info@west.test    learner
shop@west.test    kim, alex@south.test

$ sudo postmap /etc/postfix/virtual

$ sudo postconf -e 'virtual_alias_domains = west.test' 'virtual_alias_maps = hash:/etc/postfix/virtual'

$ sudo postfix reload
postfix/postfix-script: refreshing the Postfix mail system

$ postmap -q shop@west.test hash:/etc/postfix/virtual
kim, alex@south.test
```

A map is a file of keys and values, which Postfix reads in its indexed form: **`postmap`** builds `virtual.db` from it, as `newaliases` builds `aliases.db`, and has to run after each change. `hash:` is its type, Berkeley DB; Postfix has others, `lmdb:`, `cdb:`, `regexp:`, `pcre:`, and ones that ask a database, some in packages of their own. **`virtual_alias_domains`** names the domains, and **`virtual_alias_maps`** the maps. A key can be a whole address, or `@west.test` alone to catch every address of the domain. Postfix's Virtual Domain Hosting Howto says never to list a virtual alias domain in `mydestination` as well, and Postfix does not warn when it is.

On node 2, `lab2` sends to two addresses of `west.test` with `curl`, as in *How email moves*:

```console runnable node=2
$ printf 'From: alex@south.test\nTo: info@west.test\nSubject: For west\n\nHello, west.\n' > /tmp/west.eml

$ curl -sS --mail-from alex@south.test --mail-rcpt info@west.test -T /tmp/west.eml smtp://mail.north.test/mail.south.test

$ curl -sS --mail-from alex@south.test --mail-rcpt nobody-here@west.test -T /tmp/west.eml smtp://mail.north.test/mail.south.test
curl: (55) RCPT failed: 550
```

On node 1:

```console runnable node=1
$ sudo grep -F -e 'orig_to=<info@west.test>' -e 'nobody-here' /var/log/mail.log
2026-11-01T03:21:19.066294+00:00 lab1 postfix/local[1408]: 0F68DE8: to=<learner@north.test>, orig_to=<info@west.test>, relay=local, delay=0.01, delays=0/0/0/0, dsn=2.0.0, status=sent (delivered to mailbox)
2026-11-01T03:21:19.194462+00:00 lab1 postfix/smtpd[1403]: NOQUEUE: reject: RCPT from lab2[10.200.2.2]: 550 5.1.1 <nobody-here@west.test>: Recipient address rejected: User unknown in virtual alias table; from=<alex@south.test> to=<nobody-here@west.test> proto=ESMTP helo=<mail.south.test>
```

`info@west.test` was delivered to `learner`, and `nobody-here@west.test`, with no line in the map, refused while lab2 was still connected: `User unknown in virtual alias table`. Postfix has a second kind, the **virtual mailbox domain**, whose addresses have mailboxes of their own with no Linux user behind them, which large hosting servers use with Dovecot.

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
- **Editing `/etc/aliases` and stopping there.** `local` reads `aliases.db`: run `newaliases`, and check with `postalias -q`.
- **Editing a map without `postmap`.** `/etc/postfix/virtual` is read in its `.db` form too, rebuilt by `postmap` after each change.
- **Changing `main.cf` and not reloading.** Long-running daemons keep the old values until `postfix reload`.
- **Reading `postconf` for what `main.cf` says.** It prints defaults too; `postconf -n` is the file's own lines.
- **Putting a domain in `mydestination` and `virtual_alias_domains` both.** Postfix's documentation forbids it, and nothing warns: a domain is one kind or the other.
- **A `.forward` anyone can write to.** `local` ignores it, logs `is world writable`, and delivers to the mailbox.
- **`postsuper -d ALL` for the deferred mail.** It deletes every queue's, held messages included; `postsuper -d ALL deferred` is the deferred queue alone.
- **Leaving `nis:mail.aliases` on a machine without NIS.** Every delivery logs `NIS domain name not set`; `alias_maps = hash:/etc/aliases` is all a machine without NIS needs.
```

```quiz
id: pf-mydestination
question: "lab1 has `mydestination = $myhostname, $mydomain, localhost`, with `myhostname = mail.north.test` and `mydomain = north.test`. Which message does lab1 deliver to a local user?"
options:
  - text: "One for `kim@mail.north.test`"
    correct: true
  - "One for `kim@south.test`"
  - "One for `kim@lab1.north.test`"
  - "One for `kim@west.test`, since west.test's MX is lab1"
explain: "`mydestination` is the domains delivered to local users: the server's name, the bare domain and `localhost`. `west.test` needs a line of its own, or a virtual alias domain, whatever its MX says."
```

```quiz
id: pf-postconf-n
question: "Which command prints the settings an admin wrote in `main.cf`, and nothing else?"
options:
  - text: "`postconf -n`"
    correct: true
  - "`postconf`"
  - "`postconf -d`"
  - "`postconf -x`"
explain: "`-n` is the parameters set in the file. `postconf` alone prints every parameter with the value in use, `-d` the defaults, and `-x` expands the `$name`s in the values."
```

```quiz
id: pf-newaliases
question: "An admin added `support: learner, kim` to `/etc/aliases`, and mail for `support` still bounces as an unknown user. What was missed?"
options:
  - text: "`newaliases`, which builds `/etc/aliases.db`, the file Postfix reads"
    correct: true
  - "`postfix reload`, so that `local` rereads `/etc/aliases`"
  - "`postmap /etc/aliases`, since aliases are a map"
  - "A line `support` in `mydestination`"
explain: "`local` looks aliases up in the indexed `aliases.db`, which `newaliases`, or `sendmail -bi`, rebuilds from the text file. It sees the new `.db` with no reload."
```

```quiz
id: pf-forward
question: "`kim`'s `~/.forward` is `\\kim, sam@south.test`. What happens to mail for `kim`?"
options:
  - text: "It goes to `kim`'s own mailbox and to `sam@south.test`"
    correct: true
  - "It goes to `sam@south.test` alone, since a `.forward` replaces the mailbox"
  - "It loops: `kim` forwards to `kim` again"
  - "It bounces: a backslash is not allowed in a `.forward`"
explain: "A name with a backslash is delivered to that mailbox and not looked up again, so `kim` keeps a copy. Without a `kim` in the file, nothing is kept."
```

```quiz
id: pf-mailq-marks
question: "`mailq` shows `3F2A1B0!` and `4C5D6E7*`. What are the two messages?"
options:
  - text: "The first is on hold, the second is being delivered, in the active queue"
    correct: true
  - "The first failed for good, the second will be tried again"
  - "The first is urgent, the second is a bounce"
  - "The first is too large, the second is waiting for its MX"
explain: "`!` marks a message in the hold queue, which `postsuper -H` releases, and `*` one in the active queue. Deferred messages have no mark."
```

```quiz
id: pf-sendmail-t
question: "A script pipes a message with `To: ops@north.test` and `Bcc: audit@north.test` into `sendmail -t`. Who gets it?"
options:
  - text: "`ops` and `audit`, and the copies show no `Bcc:` header"
    correct: true
  - "`ops` alone: `-t` reads the `To:` header"
  - "Nobody: `-t` needs the addresses on the command line too"
  - "`ops` and `audit`, each copy showing the `Bcc:` line"
explain: "`-t` takes the recipients from `To:`, `Cc:` and `Bcc:`, and `cleanup` takes the `Bcc:` header out of the message, as an MUA would."
```

```quiz
id: pf-postsuper
question: "The queue has a held message and five deferred ones. Which command deletes the five and keeps the held one?"
options:
  - text: "`postsuper -d ALL deferred`"
    correct: true
  - "`postsuper -d ALL`"
  - "`postqueue -f`"
  - "`postsuper -H ALL`"
explain: "`-d ALL` with a queue name deletes that queue's messages alone; without one it deletes every queue's. `postqueue -f` tries them again, and `-H` releases held ones."
```

```quiz
id: pf-virtual-unknown
question: "lab1 has `virtual_alias_domains = west.test` and a map with `info@west.test learner` alone. What does it do with mail for `sales@west.test`?"
options:
  - text: "Refuse it while the sender is connected, `550 5.1.1 ... User unknown in virtual alias table`"
    correct: true
  - "Deliver it to a local user `sales`, if there is one"
  - "Relay it to west.test's MX"
  - "Accept it and bounce it later"
explain: "Every address of a virtual alias domain needs a line in the map, or a catch-all `@west.test`. The others are refused at `RCPT TO`."
```

```task
id: pf-aliases
title: Aliases for the help desk
goal: |
  On `lab1`, make mail for `help@north.test` reach both `learner` and `kim`, and make `abuse` an alias for `root`. `kim` is a user already, and Postfix is running for `north.test`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/mail-lab postfix; useradd -m kim' >/dev/null 2>&1
hints:
  - '`/etc/aliases` has a line for each name: `name: where, where`.'
  - 'Postfix reads `/etc/aliases.db`: `sudo newaliases` after each change.'
  - '`postalias -q help hash:/etc/aliases` shows what the name is now.'
checks:
  - name: mail for help reaches learner and kim
    timeout: 60
    run: |
      lab run 'echo check | mail -s check-help help; for u in kim learner; do i=0; until grep -q "^Subject: check-help" /var/mail/$u 2>/dev/null || [ $i -ge 50 ]; do i=$((i+1)); sleep 0.1; done; grep -q "^Subject: check-help" /var/mail/$u 2>/dev/null && echo $u; done'
    expect: |
      kim
      learner
  - name: abuse is root
    run: |
      lab run 'postalias -q abuse hash:/etc/aliases'
    expect: "root"
solution: |
  lab run 'printf "%s\n" "help: learner, kim" "abuse: root" >> /etc/aliases; newaliases'
```

```task
id: pf-queue
title: Clear the queue but one
goal: |
  On `lab1`, Postfix is holding back mail for other domains, and three messages from `root` to `alex@south.test` are waiting in its queue: `Report 1`, `Report 2` and `Urgent`. Put the one with the subject `Urgent` on hold, and delete the other two, with Postfix running.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/mail-lab postfix; postconf -e "defer_transports = smtp"; postfix reload; for s in "Report 1" "Report 2" "Urgent"; do echo report | mail -s "$s" alex@south.test; done; i=0; until [ "$(postqueue -j | grep -c "\"deferred\"")" -ge 3 ] || [ $i -ge 100 ]; do i=$((i+1)); sleep 0.1; done' >/dev/null 2>&1
hints:
  - '`mailq` lists each message''s ID; `sudo postcat -hq ID` shows its headers, with the subject.'
  - '`sudo postsuper -h ID` puts one on hold.'
  - '`sudo postsuper -d ID` deletes one, and `-d ALL deferred` every deferred one.'
checks:
  - name: one message is held, and it is the urgent one
    run: |
      lab run 'ids=$(ls /var/spool/postfix/hold); [ $(echo "$ids" | grep -c .) -eq 1 ] && postcat -hq $ids | grep "^Subject:"'
    expect: "Subject: Urgent"
  - name: nothing else is in the queue
    run: |
      lab run 'cd /var/spool/postfix && find maildrop incoming active deferred -type f | wc -l'
    expect: "0"
  - name: Postfix is running
    run: |
      lab run 'systemctl is-active postfix'
    expect: "active"
solution: |
  lab run 'for id in $(mailq | awk "/^[0-9A-F]/ {print \$1}"); do if postcat -hq $id | grep -q "^Subject: Urgent"; then postsuper -h $id; else postsuper -d $id; fi; done'
```

```task
id: pf-virtual
title: Take mail for west.test
goal: |
  On `lab1`, take mail for `west.test` as a virtual alias domain: `info@west.test` goes to `learner`, `orders@west.test` to `kim`, and every other address of `west.test` is refused. Do not add `west.test` to `mydestination`. `kim` is a user already, and Postfix is running for `north.test`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/mail-lab postfix; useradd -m kim' >/dev/null 2>&1
hints:
  - 'A map file such as `/etc/postfix/virtual`, a line each: `address   where`; then `sudo postmap` on it.'
  - '`virtual_alias_domains` names the domain, and `virtual_alias_maps` the map, as `hash:/etc/postfix/virtual`.'
  - '`sudo postfix reload` after `postconf -e`.'
checks:
  - name: info@west.test reaches learner, and orders@west.test kim
    timeout: 60
    run: |
      lab run 'printf "Subject: check-west\n\nwest\n" > /tmp/check.eml; for a in info orders; do curl -s --mail-from check@south.test --mail-rcpt $a@west.test -T /tmp/check.eml smtp://mail.north.test/check; done; for u in learner kim; do i=0; until grep -q "^Subject: check-west" /var/mail/$u 2>/dev/null || [ $i -ge 50 ]; do i=$((i+1)); sleep 0.1; done; grep -q "^Subject: check-west" /var/mail/$u 2>/dev/null && echo $u; done'
    expect: |
      learner
      kim
  - name: other west.test addresses are refused
    run: |
      lab run 'printf "Subject: check-west\n\nwest\n" > /tmp/check2.eml; curl -sS --mail-from check@south.test --mail-rcpt someone-else@west.test -T /tmp/check2.eml smtp://mail.north.test/check 2>&1 | grep -o "RCPT failed: 550"'
    expect: "RCPT failed: 550"
  - name: west.test is not in mydestination
    run: |
      lab run 'postconf -xh mydestination | grep -c west.test'
    expect: "0"
solution: |
  lab run 'printf "%s\n" "info@west.test learner" "orders@west.test kim" > /etc/postfix/virtual; postmap /etc/postfix/virtual; postconf -e "virtual_alias_domains = west.test" "virtual_alias_maps = hash:/etc/postfix/virtual"; postfix reload'
```
