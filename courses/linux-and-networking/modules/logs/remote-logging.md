---
id: remote-logging
title: "Remote logging"
summary: "Collect one machine's logs on another with rsyslog: a receiver on TCP with a file for each host, a sender with omfwd, what arrives and what the sender may fake, the messages lost while the server is down, a queue that keeps them, and where UDP, TLS, RELP and the journal's own upload fit."
minutes: 45
objectives:
  - Run an rsyslog receiver on TCP that writes each host's messages to a file of its own
  - Forward every message of a machine to a log server with `omfwd`, and check that they arrive
  - Say which fields of a received message the sender sets, and which the receiver knows
  - Show the messages a plain forward loses while the server is down, and keep them with a queue
  - Say what UDP, TLS, RELP and `systemd-journal-remote` change, and when each is the right one
sources:
  - title: "rsyslog: omfwd, syslog Forwarding Output Module"
    url: https://www.rsyslog.com/doc/configuration/modules/omfwd.html
  - title: "rsyslog: imtcp, TCP Syslog Input Module"
    url: https://www.rsyslog.com/doc/configuration/modules/imtcp.html
  - title: "rsyslog: Templates"
    url: https://www.rsyslog.com/doc/configuration/templates.html
  - title: "rsyslog: Understanding rsyslog Queues"
    url: https://www.rsyslog.com/doc/concepts/queues.html
  - title: "RFC 5424: The Syslog Protocol"
    url: https://www.rfc-editor.org/rfc/rfc5424
  - title: "RFC 6587: Transmission of Syslog Messages over TCP"
    url: https://www.rfc-editor.org/rfc/rfc6587
  - title: "RFC 5425: TLS Transport Mapping for Syslog"
    url: https://www.rfc-editor.org/rfc/rfc5425
  - title: "systemd-journal-remote.service(8)"
    url: https://man7.org/linux/man-pages/man8/systemd-journal-remote.service.8.html
resources:
  - title: "rsyslog: How reliable should reliable logging be?"
    url: https://www.rsyslog.com/doc/whitepapers/reliable_logging.html
    kind: guide
    note: "Why plain TCP can lose a message without an error, and what RELP does about it, by rsyslog's author."
  - title: "rsyslog: Encrypting Syslog Traffic with TLS"
    url: https://www.rsyslog.com/doc/tutorials/tls_cert_summary.html
    kind: guide
    note: "Making the certificates, and the sender's and the receiver's settings, step by step."
  - title: "rsyslog: omrelp, RELP Output Module"
    url: https://www.rsyslog.com/doc/configuration/modules/omrelp.html
    kind: reference
    note: "The output that waits for the receiver to confirm each message, with its TLS settings."
  - title: "systemd-journal-upload.service(8)"
    url: https://man7.org/linux/man-pages/man8/systemd-journal-upload.service.8.html
    kind: reference
    note: "The journal's own way to send its entries, every field kept, to a systemd-journal-remote."
---

## Why another machine

A machine's logs on its own disk have three weaknesses. They die with the disk. Someone who breaks in as root edits them, and the lines that show how are the first to go. And with fifty machines, a question about all of them is fifty logins. A **log server** fixes all three: every machine sends a copy of each message as it happens, and the server keeps them, out of reach of the machines that sent them.

This lesson uses both machines: **`node1`**, the machine your terminal opens on, is the log server, and the lab machine, `lab1`, sends to it. They are joined by a network of their own, `10.200.1.0/24`, on which `node1` is `10.200.1.1`.

## The receiver

On a real log server, the receiver is rsyslog itself, the system's service, listening on port **514**, syslog's. Here it is an rsyslogd of your own, run as learner with a configuration of its own, so that you can stop and start it as the lesson needs, on port **10514**:

```console runnable
$ mkdir -p ~/lab/logs/remote-logging/rx; cd ~/lab/logs/remote-logging
```

```sh runnable
cat > rx.conf <<'EOF'
module(load="imtcp")
input(type="imtcp" port="10514")
template(name="byhost" type="string" string="/home/learner/lab/logs/remote-logging/rx/%HOSTNAME%.log")
template(name="withip" type="string" string="%FROMHOST-IP% %HOSTNAME% %syslogtag%%msg%\n")
*.* action(type="omfile" dynaFile="byhost")
*.* action(type="omfile" file="/home/learner/lab/logs/remote-logging/rx/all.log" template="withip")
EOF
```

- **`module(load="imtcp")`**, **`input(type="imtcp" port="10514")`**: the input for syslog over TCP, on that port. `imudp` is the same for UDP.
- **`template(... type="string" ...)`**: a string with **properties** in `%`, filled in from each message. `byhost` is a file's name: **`%HOSTNAME%`**, the host the message says it comes from.
- **`dynaFile="byhost"`**: the file's name comes from the template, message by message, so each host gets a file of its own, made with its first message.
- **`withip`** is a line's format for `all.log`: **`%FROMHOST-IP%`**, the address the connection came from, then the host name, the tag, `%syslogtag%`, and the text, `%msg%`.

Check it, and start it:

```console runnable
$ rsyslogd -N1 -f rx.conf
rsyslogd: version 8.2512.0, config validation run (level 1), master config rx.conf
rsyslogd: End of config validation run. Bye.

$ rsyslogd -f ~/lab/logs/remote-logging/rx.conf -i ~/lab/logs/remote-logging/rx/rx.pid

$ ss -Hltn | tr -s ' ' | grep 10514
LISTEN 0 25 0.0.0.0:10514 0.0.0.0:*
LISTEN 0 25 [::]:10514 [::]:*
```

`-f` names the configuration, and `-i` the file it keeps its PID in, one a user may write, both with their full paths, as a daemon leaves the folder it was started in. It puts itself in the background and says nothing. `ss` shows it listening on every address, IPv4 and IPv6. A test from `node1` itself, with **`logger --tcp`** to a server and port:

```console runnable
$ logger --tcp -n 127.0.0.1 -P 10514 -t test "from the node"

$ cat rx/node1.log
2026-10-29T17:38:54.487712+00:00 node1 test from the node
```

The message is in `node1.log`, named after the host in it, with the receiver's usual line: the time, the host, the tag and the text. `logger` sent it in RFC 5424, the newer syslog format, so the time has its microseconds; more on the formats below.

## The sender

Now the lab machine:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ cd ~/lab/logs/remote-logging

$ ip route
default via 10.200.1.1 dev host0 proto static
10.200.1.0/24 dev host0 proto kernel scope link src 10.200.1.2
```

`default via 10.200.1.1`: the lab machine reaches `node1` at `10.200.1.1`. `~/lab` is the same folder in both machines, so the receiver's files can be read from here too. rsyslog is off in the lab machine, as in *syslog and rsyslog*; turn it on, and give it a rule that sends everything on:

```console runnable
$ sudo systemctl enable --now rsyslog
Created symlink '/etc/systemd/system/syslog.service' → '/usr/lib/systemd/system/rsyslog.service'.
Created symlink '/etc/systemd/system/multi-user.target.wants/rsyslog.service' → '/usr/lib/systemd/system/rsyslog.service'.
```

```sh runnable
sudo tee /etc/rsyslog.d/90-remote.conf > /dev/null <<'EOF'
*.* action(type="omfwd" target="10.200.1.1" port="10514" protocol="tcp")
EOF
```

**`omfwd`** is the forwarding output: **`target`** the server, by name or address, **`port`**, and **`protocol`**, `tcp` or `udp`. The selector `*.*` is every message, and the file's `90-` puts it after `50-default.conf`, so the local files are written as before and the server gets a copy.

```console runnable
$ sudo rsyslogd -N1 && sudo systemctl restart rsyslog
rsyslogd: version 8.2512.0, config validation run (level 1), master config /etc/rsyslog.conf
rsyslogd: End of config validation run. Bye.

$ logger -t shop "order 1042 paid"

$ ss -Htn | tr -s ' ' | grep 10514
ESTAB 0 0 10.200.1.2:35776 10.200.1.1:10514

$ grep shop rx/lab1.log rx/all.log
rx/lab1.log:2026-10-29T17:38:59+00:00 lab1 shop: order 1042 paid
rx/all.log:10.200.1.2 lab1 shop: order 1042 paid
```

`ESTAB`: one TCP connection, from the lab machine's `10.200.1.2` to `node1`'s port, kept open for every message. The message is on the server, in `lab1.log`.

## What arrives

The line in `lab1.log` has the time to the second, with no fraction: omfwd sends the old format of RFC 3164 unless told otherwise, `<PRI>MONTH DAY HH:MM:SS HOST TAG: TEXT`, which has no fraction, no year and no time zone, and the receiver fills the year and the zone in from its own clock. `RSYSLOG_SyslogProtocol23Format` as the action's `template=` sends RFC 5424 instead, with all of them, below.

`all.log` shows the two ways the receiver knows where a message is from:

- **`%HOSTNAME%`**, `lab1`, is in the message, and the sender writes it: any program that can reach the port can send a message that says `HOSTNAME` is the payroll server.
- **`%FROMHOST-IP%`**, `10.200.1.2`, is the address of the connection, which the receiver knows itself.

A server that files messages by `%HOSTNAME%` trusts every sender; one that files them by `%FROMHOST-IP%`, or only accepts some addresses, does not. A firewall that lets only your machines reach the port is the first defence, and TLS with certificates, below, the real one.

## When the server is down

Leave the lab machine, stop the receiver, and send from the lab machine again:

```console runnable
$ exit
logout

$ kill $(cat rx/rx.pid)

$ lab
Ubuntu 26.04 LTS

$ cd ~/lab/logs/remote-logging

$ logger -t shop "order 1043 paid"; sleep 1; logger -t shop "order 1044 paid"; sleep 1

$ sudo journalctl -u rsyslog -o cat | tail -n 3
omfwd: [wrkr 0/281473097658432] no working target servers in pool available, suspending action [v8.2512.0 try https://www.rsyslog.com/e/2007 ]
action 'action-6-builtin:omfwd' suspended (module 'builtin:omfwd'), retry 1. There should be messages before this one giving the reason for suspension. [v8.2512.0 try https://www.rsyslog.com/e/2007 ]
cannot connect to 10.200.1.1:10514 (took 0.00 seconds): Connection refused [v8.2512.0 try https://www.rsyslog.com/e/2027 ]
```

rsyslog could not connect, `Connection refused`, and **suspended** the action: for the next 30 seconds it does not try again, and each message for the server is thrown away. The local files have them, the server does not. Start the receiver again:

```console runnable
$ exit
logout

$ rsyslogd -f ~/lab/logs/remote-logging/rx.conf -i ~/lab/logs/remote-logging/rx/rx.pid

$ grep -c order rx/lab1.log
1
```

One line: 1042. The server is back, and 1043 and 1044 are not on it, and never will be. A message logged in the 30 seconds after it came back would be lost as well, as the action is still suspended then. This is the default: a forward that loses everything while the server is down, and for up to 30 seconds after.

## A queue

Each action can have a **queue** of its own: messages wait in it while the action cannot send, and go once it can. Back in the lab machine, replace the rule with one that has a queue:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ cd ~/lab/logs/remote-logging
```

```sh runnable
sudo tee /etc/rsyslog.d/90-remote.conf > /dev/null <<'EOF'
*.* action(type="omfwd" target="10.200.1.1" port="10514" protocol="tcp"
           template="RSYSLOG_SyslogProtocol23Format"
           queue.type="LinkedList" queue.filename="fwd" queue.saveOnShutdown="on"
           action.resumeRetryCount="-1" action.resumeInterval="2")
EOF
```

- **`queue.type="LinkedList"`**: a queue in memory, which grows as it needs. The default, `Direct`, is no queue: the message is sent at once or not at all.
- **`queue.filename="fwd"`**: makes it **disk-assisted**: when the memory part is full, and with **`queue.saveOnShutdown="on"`** when rsyslog stops, the rest goes to files `fwd.*` in `/var/spool/rsyslog`, the `$WorkDirectory`, and rsyslog reads them when it starts again.
- **`action.resumeRetryCount="-1"`**: retry for ever, and keep the messages. The default, `0`, gives a suspended action's messages up.
- **`action.resumeInterval="2"`**: retry every 2 seconds, not 30, for this lesson.
- **`template="RSYSLOG_SyslogProtocol23Format"`**: send RFC 5424, with the full time.

Check it, and restart rsyslog to read it:

```console runnable
$ sudo rsyslogd -N1 && sudo systemctl restart rsyslog
rsyslogd: version 8.2512.0, config validation run (level 1), master config /etc/rsyslog.conf
rsyslogd: End of config validation run. Bye.

$ logger -t shop "order 1046 paid"; sleep 1

$ grep 1046 rx/lab1.log
2026-10-29T17:39:04.725806+00:00 lab1 shop order 1046 paid
```

The time has its fraction now, and the receiver writes the tag without its `:`, as RFC 5424 has the name in a field of its own. Stop the receiver once more:

```console runnable
$ exit
logout

$ kill $(cat rx/rx.pid)

$ lab
Ubuntu 26.04 LTS

$ cd ~/lab/logs/remote-logging

$ logger -t shop "order 1047 paid"; logger -t shop "order 1048 paid"; logger -t shop "order 1049 paid"

$ sudo ls -l /var/spool/rsyslog
total 0
```

The folder is empty: the three wait in memory, and would go to the disk only if there were too many, or rsyslog stopped. Start the receiver:

```console runnable
$ exit
logout

$ rsyslogd -f ~/lab/logs/remote-logging/rx.conf -i ~/lab/logs/remote-logging/rx/rx.pid; sleep 4

$ grep order rx/lab1.log
2026-10-29T17:38:59+00:00 lab1 shop: order 1042 paid
2026-10-29T17:39:04.725806+00:00 lab1 shop order 1046 paid
2026-10-29T17:39:06.473668+00:00 lab1 shop order 1047 paid
2026-10-29T17:39:06.474235+00:00 lab1 shop order 1048 paid
2026-10-29T17:39:06.474808+00:00 lab1 shop order 1049 paid
```

The messages from while the server was down arrived when it was back, within the 2 seconds of a retry. A queue still cannot keep everything. TCP tells the sender that its message was handed to the connection, not that the server read it: when a connection breaks, what was on its way in it is lost, and the sender does not know. Plain TCP, queue or not, can say whether a message could be sent, never whether it arrived.

## UDP, TLS, RELP and the journal

| Way | How | What it gives |
|---|---|---|
| UDP | `protocol="udp"`, or `*.* @server:514` in the old syntax | the oldest and the default of most devices: no connection, no error, and a message lost to a full network or a server that is down is never known to be lost |
| TCP | `protocol="tcp"`, or `*.* @@server:514` | a connection, an error when the server is down, and a queue to wait in; RFC 6587 |
| TLS | omfwd with `StreamDriver="gtls"` and certificates, imtcp the same | TCP, encrypted, and each side may check the other's certificate: the messages cannot be read or faked on the way; RFC 5425, port 6514 |
| RELP | `omrelp` and `imrelp`, package `rsyslog-relp` | the receiver confirms each message, and the sender sends again what was not confirmed: nothing is lost in the connection, the case above |
| the journal | `systemd-journal-upload` and `systemd-journal-remote`, package `systemd-journal-remote` | the journal's entries with every field, over HTTPS, into journal files on the server, read there with `journalctl -D` |

`@` and `@@` are the syntax of old configurations, `*.* @@logs.example.com:514`, and mean the same as the `omfwd` lines. The usual choice for servers is TCP with TLS, with a disk-assisted queue on each sender; RELP where no message may be lost, and the journal's own upload where every field matters more than a text file.

Put the lab machine back, leave it, and stop the receiver:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo rm /etc/rsyslog.d/90-remote.conf

$ sudo systemctl disable --now rsyslog
Removed '/etc/systemd/system/multi-user.target.wants/rsyslog.service'.
Removed '/etc/systemd/system/syslog.service'.

$ exit
logout

$ kill $(cat rx/rx.pid)
```

```mistakes
- **A forward with no queue, and trusting it.** Every message while the server is down, and for the 30 seconds after, is lost without a word on the server. A `LinkedList` queue with `action.resumeRetryCount="-1"`.
- **`queue.filename` expecting every message on the disk.** It is the overflow and the shutdown that go there; a crash loses what was in memory.
- **Filing by `%HOSTNAME%` and taking it as proof.** The sender writes it. `%FROMHOST-IP%`, a firewall, and TLS with certificates.
- **UDP for logs that matter.** Nothing says a message was lost. TCP, or RELP.
- **A forward rule, and rsyslog off.** A rule in `/etc/rsyslog.d` does nothing until rsyslog runs and has read it. `systemctl enable --now rsyslog`, and a restart after each change.
- **The forward rule in a file before `50-default.conf` with `& stop`.** The local files lose those messages. The forward is a copy; `90-` and no `stop`.
```

```quiz
id: rl-why
question: "Why send logs to another machine, when each machine already keeps its own?"
options:
  - text: "They survive the machine, someone who breaks in cannot edit them, and one search covers every machine"
    correct: true
  - "rsyslog cannot write to a local disk"
  - "Remote logs need no rotation"
  - "The journal is deleted at every boot"
explanation: "A copy kept elsewhere, as each message happens, is out of reach of root on the machine that sent it, and of its disk failing."
```

```quiz
id: rl-host
question: "A log server files messages by `%HOSTNAME%`. What can a machine on the network that is not yours do?"
options:
  - text: "Send messages that say they come from any host, and have them filed as that host's"
    correct: true
  - "Nothing: `%HOSTNAME%` is the connection's address"
  - "Read the other hosts' files"
  - "Stop the server with a long host name"
explanation: "`%HOSTNAME%` is a field of the message, which the sender writes. `%FROMHOST-IP%` is the address the receiver saw, and TLS with certificates proves who the sender is."
```

```quiz
id: rl-down
question: "rsyslog forwards with `omfwd` over TCP and no queue. The server is down for a minute. What happens to the messages of that minute?"
options:
  - text: "They are written to the local files, and lost for the server, with some seconds after it is back"
    correct: true
  - "rsyslog keeps them, and sends them when the server is back"
  - "rsyslog stops writing the local files until the server is back"
  - "They go to the server over UDP instead"
explanation: "With no queue, a failed send suspends the action, 30 seconds by default, and the action's messages are dropped. The other rules, the local files, are not held up."
```

```quiz
id: rl-queue
question: "Which two settings make an omfwd action keep its messages while the server is down?"
options:
  - text: "`queue.type=\"LinkedList\"` and `action.resumeRetryCount=\"-1\"`"
    correct: true
  - "`protocol=\"udp\"` and `port=\"514\"`"
  - "`template=\"RSYSLOG_SyslogProtocol23Format\"` and `& stop`"
  - "`queue.type=\"Direct\"` and `action.resumeInterval=\"30\"`"
explanation: "The queue is where the messages wait, and a retry count of -1 keeps retrying and keeping them. `queue.filename` adds the disk for an overflow and a restart."
```

```quiz
id: rl-relp
question: "Even with a queue, plain TCP can lose a message without an error. Which protocol fixes that?"
options:
  - text: "RELP, in which the receiver confirms each message"
    correct: true
  - "UDP"
  - "RFC 3164"
  - "TCP on port 6514"
explanation: "TCP accepts a message into a connection the other side has closed, and the sender finds out only on the next. RELP waits for the receiver's confirmation, and sends again what was not confirmed."
```

```task
id: rl-forward
title: Send it to the server
goal: |
  A log server runs in `node1`, the machine your terminal opens on: an rsyslog receiver on TCP port 10514, which writes each host's messages to `/home/learner/lab/logs/rx/HOST.log`. On the lab machine, make rsyslog send every message to it, at `10.200.1.1`, and keep writing its own files as before. rsyslog must run, and start at boot.
setup: |
  lab stop
  pkill -u learner -x rsyslogd; sleep 0.5; rm -rf /home/learner/lab/logs/rx; mkdir -p /home/learner/lab/logs/rx
  printf '%s\n' 'module(load="imtcp")' 'input(type="imtcp" port="10514")' 'template(name="byhost" type="string" string="/home/learner/lab/logs/rx/%HOSTNAME%.log")' '*.* action(type="omfile" dynaFile="byhost")' > /home/learner/lab/logs/rx.conf
  rsyslogd -f /home/learner/lab/logs/rx.conf -i /tmp/rl-rx.pid
  lab boot > /dev/null 2>&1
hints:
  - 'rsyslog is off in the lab machine: `sudo systemctl enable --now rsyslog`.'
  - 'A file of your own in `/etc/rsyslog.d`, after `50-default.conf` and with no `stop`, so the local files keep their copy.'
  - '`*.* action(type="omfwd" target="10.200.1.1" port="10514" protocol="tcp")`, then `rsyslogd -N1` and a restart.'
checks:
  - name: rsyslog runs in the lab machine, and starts at boot
    run: |
      lab run 'systemctl is-enabled rsyslog; systemctl is-active rsyslog'
    expect: |
      enabled
      active
  - name: a message from the lab machine reaches the server, and its own syslog
    run: |
      m="check-$(date +%s%N)"; lab run "logger -t check $m"; i=0; until grep -qs "$m" /home/learner/lab/logs/rx/lab1.log || [ $i -ge 25 ]; do i=$((i+1)); sleep 0.2; done; if grep -qs "$m" /home/learner/lab/logs/rx/lab1.log; then echo "on the server"; else echo "not on the server"; fi; if lab run "grep -qs $m /var/log/syslog"; then echo "in its syslog"; else echo "not in its syslog"; fi
    expect: |
      on the server
      in its syslog
solution: |
  lab run "printf '%s\n' '*.* action(type=\"omfwd\" target=\"10.200.1.1\" port=\"10514\" protocol=\"tcp\")' > /etc/rsyslog.d/90-remote.conf && systemctl enable --now rsyslog && systemctl restart rsyslog"
```

```task
id: rl-keep
title: Keep them while it is down
goal: |
  The lab machine forwards every message to the log server in `node1`, as `/etc/rsyslog.d/90-remote.conf` says, and loses all of them while the server is down. Change the forward so that messages logged while the server is down reach it once it is back, within half a minute. The server is an rsyslog receiver on TCP port 10514 in `node1`, which writes each host's messages to `/home/learner/lab/logs/rx/HOST.log`.
setup: |
  lab stop
  pkill -u learner -x rsyslogd; sleep 0.5; rm -rf /home/learner/lab/logs/rx; mkdir -p /home/learner/lab/logs/rx
  printf '%s\n' 'module(load="imtcp")' 'input(type="imtcp" port="10514")' 'template(name="byhost" type="string" string="/home/learner/lab/logs/rx/%HOSTNAME%.log")' '*.* action(type="omfile" dynaFile="byhost")' > /home/learner/lab/logs/rx.conf
  rsyslogd -f /home/learner/lab/logs/rx.conf -i /tmp/rl-rx.pid
  lab run "printf '%s\n' '*.* action(type=\"omfwd\" target=\"10.200.1.1\" port=\"10514\" protocol=\"tcp\")' > /etc/rsyslog.d/90-remote.conf && systemctl enable --now rsyslog && systemctl restart rsyslog" > /dev/null 2>&1
hints:
  - 'With no queue, a failed send suspends the action and its messages are dropped.'
  - '`queue.type="LinkedList"` gives the action a queue, and `action.resumeRetryCount="-1"` keeps retrying and keeping.'
  - '`action.resumeInterval="2"` retries every 2 seconds; the default is 30.'
checks:
  - name: messages from while the server was down arrive when it is back
    run: |
      m="check-$(date +%s%N)"; pkill -u learner -x rsyslogd; sleep 1; lab run "logger -t check first-$m; sleep 1; logger -t check $m; sleep 1"; rsyslogd -f /home/learner/lab/logs/rx.conf -i /tmp/rl-rx.pid; i=0; until grep -qsE "[: ]$m\$" /home/learner/lab/logs/rx/lab1.log || [ $i -ge 40 ]; do i=$((i+1)); sleep 1; done; if grep -qsE "[: ]$m\$" /home/learner/lab/logs/rx/lab1.log; then echo "kept while the server was down"; else echo "lost while the server was down"; fi
    expect: kept while the server was down
  - name: rsyslog runs in the lab machine
    run: |
      lab run 'systemctl is-active rsyslog'
    expect: active
solution: |
  lab run "printf '%s\n' '*.* action(type=\"omfwd\" target=\"10.200.1.1\" port=\"10514\" protocol=\"tcp\"' '  queue.type=\"LinkedList\" queue.filename=\"fwd\" queue.saveOnShutdown=\"on\"' '  action.resumeRetryCount=\"-1\" action.resumeInterval=\"2\")' > /etc/rsyslog.d/90-remote.conf && systemctl restart rsyslog"
```

```task
id: rl-receiver
title: A server of your own
goal: |
  The lab machine sends every message to `10.200.1.1`, `node1`, on TCP port 10515, where nothing listens yet. In `node1`, as learner, run an rsyslog receiver on that port that writes the messages of each host to a file of its own, `/home/learner/lab/logs/hosts/HOST.log`: the lab machine's to `lab1.log`, `node1`'s own to `node1.log`.
setup: |
  lab stop
  pkill -u learner -x rsyslogd; sleep 0.5; rm -rf /home/learner/lab/logs/hosts
  lab run "printf '%s\n' '*.* action(type=\"omfwd\" target=\"10.200.1.1\" port=\"10515\" protocol=\"tcp\"' '  queue.type=\"LinkedList\" action.resumeRetryCount=\"-1\" action.resumeInterval=\"2\")' > /etc/rsyslog.d/90-remote.conf && systemctl enable --now rsyslog && systemctl restart rsyslog" > /dev/null 2>&1
hints:
  - 'A configuration file of your own, with `module(load="imtcp")` and `input(type="imtcp" port="10515")`.'
  - 'A `template` with `%HOSTNAME%` in a file''s name, and `*.* action(type="omfile" dynaFile="...")`.'
  - '`rsyslogd -N1 -f FILE` checks it, and `rsyslogd -f FILE -i PIDFILE` runs it as you.'
checks:
  - name: rsyslogd runs as learner, on TCP 10515
    run: |
      if pgrep -u learner -x rsyslogd > /dev/null; then echo "runs as learner"; else echo "not running as learner"; fi; if ss -Hltn | grep -q ':10515 '; then echo "listens on 10515"; else echo "nothing on 10515"; fi
    expect: |
      runs as learner
      listens on 10515
  - name: the lab machine's message is in lab1.log
    run: |
      lab run 'systemctl restart rsyslog'; m="check-$(date +%s%N)"; lab run "logger -t check $m"; i=0; until grep -qs "$m" /home/learner/lab/logs/hosts/lab1.log || [ $i -ge 50 ]; do i=$((i+1)); sleep 0.2; done; if grep -qs "$m" /home/learner/lab/logs/hosts/lab1.log; then echo "in lab1.log"; else echo "not in lab1.log"; fi
    expect: in lab1.log
  - name: node1's own message is in node1.log
    run: |
      m="check-$(date +%s%N)"; logger --tcp -n 127.0.0.1 -P 10515 -t check "$m"; i=0; until grep -qs "$m" /home/learner/lab/logs/hosts/node1.log || [ $i -ge 25 ]; do i=$((i+1)); sleep 0.2; done; if grep -qs "$m" /home/learner/lab/logs/hosts/node1.log; then echo "in node1.log"; else echo "not in node1.log"; fi
    expect: in node1.log
solution: |
  mkdir -p /home/learner/lab/logs/hosts
  printf '%s\n' 'module(load="imtcp")' 'input(type="imtcp" port="10515")' 'template(name="h" type="string" string="/home/learner/lab/logs/hosts/%HOSTNAME%.log")' '*.* action(type="omfile" dynaFile="h")' > /home/learner/lab/logs/hosts.conf
  rsyslogd -f /home/learner/lab/logs/hosts.conf -i /home/learner/lab/logs/hosts/rx.pid
```
