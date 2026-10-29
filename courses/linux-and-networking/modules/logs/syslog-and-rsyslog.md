---
id: syslog-and-rsyslog
title: "syslog and rsyslog"
summary: "Follow the journal's messages into the text files of /var/log. Read syslog's facilities and priorities, start rsyslog and see how it gets every message from journald, read the rules in /etc/rsyslog.conf and /etc/rsyslog.d that sort them into files, write rules of your own in both of rsyslog's languages and check them before a restart, know the usual files in /var/log, and see where syslog-ng fits."
minutes: 50
objectives:
  - Read a syslog message's facility and priority, and name the facilities a server uses
  - Start rsyslog, and say how it gets messages from journald and what `ForwardToSyslog=` does
  - Read `/etc/rsyslog.conf` and the rules in `/etc/rsyslog.d`, a selector and an action each
  - Write a rule that sends a facility to a file of its own and stops it there, and check it with `rsyslogd -N1`
  - Filter on the program and the priority with RainerScript's `if`
  - Name the usual files in `/var/log` and what writes each, and say where syslog-ng fits
sources:
  - title: "rsyslogd(8)"
    url: https://manpages.debian.org/unstable/rsyslog/rsyslogd.8.en.html
  - title: "rsyslog.conf(5)"
    url: https://manpages.debian.org/unstable/rsyslog/rsyslog.conf.5.en.html
  - title: "rsyslog documentation: Filter conditions"
    url: https://www.rsyslog.com/doc/configuration/filters.html
  - title: "syslog(3)"
    url: https://man7.org/linux/man-pages/man3/syslog.3.html
  - title: "journald.conf(5)"
    url: https://man7.org/linux/man-pages/man5/journald.conf.5.html
  - title: "RFC 5424: The Syslog Protocol"
    url: https://www.rfc-editor.org/rfc/rfc5424
  - title: "syslog-ng(8)"
    url: https://manpages.debian.org/unstable/syslog-ng-core/syslog-ng.8.en.html
  - title: "LPIC-1 objective 108.2: System logging"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "rsyslog documentation: Configuration"
    url: https://www.rsyslog.com/doc/configuration/index.html
    kind: reference
    note: "Every module, the properties a filter reads, templates, and both config formats side by side."
  - title: "RFC 3164: The BSD syslog Protocol"
    url: https://www.rfc-editor.org/rfc/rfc3164
    kind: reference
    note: "The old message format, which most programs still send, and where the facility numbers come from."
---

## syslog

Before the journal there was **syslog**: a C function, `syslog()`, that every Unix program calls to say something, a daemon that receives the messages, and a format for sending them across the network. All three are still everywhere. Programs still call `syslog()`; routers, printers and firewalls still send syslog over the network; and most servers still keep their logs as text files in `/var/log` that a syslog daemon writes.

Every syslog message carries two labels besides its text:

- **its priority**, called the severity in syslog: one of the eight from `emerg` to `debug` that *The journal* filtered on;
- **its facility**: which part of the system sent it.

| Facility | Number | Sent by |
|---|---|---|
| `kern` | 0 | the kernel |
| `user` | 1 | ordinary programs; the default |
| `mail` | 2 | the mail system |
| `daemon` | 3 | services with no facility of their own |
| `auth` | 4 | logins, `su`, `sudo` |
| `syslog` | 5 | the syslog daemon itself |
| `lpr` | 6 | printing |
| `cron` | 9 | cron and at |
| `authpriv` | 10 | logins, with details only root should read |
| `local0` to `local7` | 16 to 23 | yours: a site gives each its own use |

The two travel as one number, the **PRI**: the facility times 8, plus the priority. `<34>` at the start of a message on the wire is facility 4, `auth`, and priority 2, `crit`. A rule in the daemon sends each pair where it belongs: `auth` to one file, `mail` to another, everything of `err` and worse to the screen of root.

This lesson runs in the lab machine:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ mkdir -p ~/lab/logs/syslog-and-rsyslog; cd ~/lab/logs/syslog-and-rsyslog
```

Every command below runs in `lab1`, until the last `exit`.

## rsyslog

Ubuntu's syslog daemon is **rsyslog**. It comes with every installed Ubuntu and is on from the first boot; in the lab machine, which starts its packages' services only when a lesson asks, it is off, and `/var/log` has no syslog files yet:

```console runnable
$ ls /var/log
README  alternatives.log  apt  bootstrap.log  btmp  cups  dockerd.log  dpkg.log  journal  lastlog  private  suricata  sysstat  wtmp

$ systemctl is-enabled rsyslog
disabled
```

Each name is a program's own file or folder, which it writes itself: `dpkg.log` and `apt` are dpkg's and apt's, `journal` is journald's, and none is a syslog daemon's. Start rsyslog:

```console runnable
$ sudo systemctl start rsyslog
A dependency job for rsyslog.service failed. See 'journalctl -xe' for details.
```

It fails, and not for rsyslog's sake. Its unit needs `syslog.socket`, the socket systemd keeps for whichever syslog daemon a machine has, and that socket starts the unit named **`syslog.service`**. No unit has that name yet: it is an alias, `Alias=syslog.service` in rsyslog's `[Install]` section, and an alias is made by `enable`, as a link. A disabled rsyslog cannot start. Enable it, and start it with `--now`:

```console runnable
$ sudo systemctl enable --now rsyslog
Created symlink '/etc/systemd/system/syslog.service' → '/usr/lib/systemd/system/rsyslog.service'.
Created symlink '/etc/systemd/system/multi-user.target.wants/rsyslog.service' → '/usr/lib/systemd/system/rsyslog.service'.

$ systemctl is-active rsyslog syslog.socket
active
active
```

The first link is the alias: `syslog.service` is now another name for rsyslog. A machine with syslog-ng instead has the same link to syslog-ng's unit, and `syslog.socket` does not care which.

## From journald to rsyslog

Programs on a systemd machine send their messages to journald, the `syslog()` ones included: `/dev/log` is journald's socket. rsyslog gets them from journald:

```console runnable
$ cat /usr/lib/systemd/journald.conf.d/syslog.conf
# Undo upstream commit 46b131574fdd7d77 for now. For details see
#  http://lists.freedesktop.org/archives/systemd-devel/2014-November/025550.html

[Journal]
ForwardToSyslog=yes

$ dpkg -S /usr/lib/systemd/journald.conf.d/syslog.conf
systemd: /usr/lib/systemd/journald.conf.d/syslog.conf

$ sudo ss -xlp | grep journal/syslog | tr -s ' '
u_dgr UNCONN 0 0 /run/systemd/journal/syslog 4916676 * 0 users:(("rsyslogd",pid=197,fd=3),("systemd",pid=1,fd=35))
```

- **`ForwardToSyslog=yes`** makes journald pass a copy of each message to the socket **`/run/systemd/journal/syslog`**. systemd itself made `no` its default in 2014, the commit the comment names; Debian's systemd package, and so Ubuntu's, turns it back on with this drop-in in `/usr/lib`. It is on whether a syslog daemon is installed or not, and with none on the socket, journald's copies go nowhere.
- **`ss`** shows who has that socket: systemd, which made it for `syslog.socket`, and rsyslogd, which got it from systemd when it started.

```figure log-flow
Where a message goes, from left to right. On the left, four kinds of sender: a program that calls syslog(), logger, sshd, sudo and cron among them, writing to /dev/log; a service's standard output and error, and systemd-cat; the journal's own API, with fields of its own; and the kernel, which writes into its ring buffer, which journald and dmesg both read. All four go to systemd-journald in the middle, which adds the fields a sender cannot fake and writes the binary journal files in /var/log/journal, or /run/log/journal when it is volatile, which journalctl reads. With ForwardToSyslog=yes, journald passes each message to rsyslogd, on the right, through /run/systemd/journal/syslog. rsyslog's rules sort the messages by facility and priority into text files, /var/log/syslog, auth.log and the rest, which logrotate rotates, and can send them on to a log server over the network.
```

```console runnable
$ sudo journalctl -u rsyslog -o cat
Dependency failed for rsyslog.service - System Logging Service.
rsyslog.service: Job rsyslog.service/start failed with result 'dependency'.
Starting rsyslog.service - System Logging Service...
Started rsyslog.service - System Logging Service.
imuxsock: Acquired UNIX socket '/run/systemd/journal/syslog' (fd 3) from systemd.  [v8.2512.0]
rsyslogd's groupid changed to 103
rsyslogd's userid changed to 100
[origin software="rsyslogd" swVersion="8.2512.0" x-pid="197" x-info="https://www.rsyslog.com"] start
```

- **`imuxsock`**, rsyslog's input for local messages, took the socket from systemd.
- **`userid changed to`** and **`groupid changed to`**: once it has its sockets and files open, rsyslogd gives up root and runs as the user `syslog`.
- The last line is rsyslog's own message that it started, which it writes into its files too.

```console runnable
$ ps -o user,pid,args -C rsyslogd
USER         PID COMMAND
syslog       197 /usr/sbin/rsyslogd -n -iNONE

$ ls -l /var/log/syslog
-rw-r----- 1 syslog adm 752 Oct 29 17:16 /var/log/syslog
```

The file belongs to `syslog`, which writes it, and the group **`adm`**, which may read it. rsyslog makes each file with the first message for it, so `auth.log` comes later. On an installed Ubuntu the first user is in `adm`, and reads `/var/log` without `sudo`; learner here is not.

## Where each message goes

Send a few, with different facilities:

```console runnable
$ logger -t demo -p user.warning "disk 80% full"

$ logger -t demo -p auth.info "a test login"

$ logger -t demo -p local3.err "the batch job failed"

$ sudo grep -H demo /var/log/syslog /var/log/auth.log
/var/log/syslog:2026-10-29T17:16:47.610982+00:00 lab1 demo: disk 80% full
/var/log/syslog:2026-10-29T17:16:47.938835+00:00 lab1 demo: the batch job failed
/var/log/auth.log:2026-10-29T17:16:47.780721+00:00 lab1 demo: a test login
/var/log/auth.log:2026-10-29T17:16:48.098656+00:00 lab1 sudo:  learner : TTY=pts/1 ; PWD=/home/learner/lab/logs/syslog-and-rsyslog ; USER=root ; COMMAND=/usr/bin/grep -H demo /var/log/syslog /var/log/auth.log
```

`-H` prints the file's name in front of each line. `user` and `local3` went to `/var/log/syslog`, and `auth` to `/var/log/auth.log` alone. The format is rsyslog's: the time to the microsecond with its time zone, the host, the name and the message. The rules that decided it:

```console runnable
$ grep -v '^#' /etc/rsyslog.conf | grep .
module(load="imuxsock") # provides support for local system logging
module(load="imklog" permitnonkernelfacility="on")
$RepeatedMsgReduction on
$FileOwner syslog
$FileGroup adm
$FileCreateMode 0640
$DirCreateMode 0755
$Umask 0022
$PrivDropToUser syslog
$PrivDropToGroup syslog
$WorkDirectory /var/spool/rsyslog
$IncludeConfig /etc/rsyslog.d/*.conf
```

- **`module(load="imuxsock")`** is the input above, and **`imklog`** reads the kernel's messages, which in a container it may not.
- The **`$`** lines are global settings, in rsyslog's oldest syntax: who owns the files it makes, the user and group it drops to, and the folder for its state.
- **`$IncludeConfig /etc/rsyslog.d/*.conf`** reads every `.conf` file there, in the order of their names. A package or an administrator adds a file there, and leaves `rsyslog.conf` as it came.

```console runnable
$ grep -v '^#' /etc/rsyslog.d/50-default.conf | grep .
auth,authpriv.*			/var/log/auth.log
*.*;auth,authpriv.none		-/var/log/syslog
kern.*				-/var/log/kern.log
mail.*				-/var/log/mail.log
mail.err			/var/log/mail.err
*.emerg				:omusrmsg:*
```

Each line is a rule: a **selector**, then an **action**.

- **The selector** is `facility.priority`. `mail.err` is `mail` at `err` and worse; `kern.*` is every priority; `*.emerg` every facility at `emerg`. `auth,authpriv.*` lists two facilities, and `;` adds another selector: `*.*;auth,authpriv.none` is everything, except anything from `auth` and `authpriv`. `none` takes a facility out. `mail.=err` would be `err` alone, and `mail.!err` everything below it.
- **The action** is a file's full path, most of the time. **`-`** in front, `-/var/log/syslog`, once meant "do not sync after each line"; rsyslog never syncs now, and keeps the dash for old files. **`:omusrmsg:*`** writes the message on the terminal of every logged-in user, the way `wall` does: an `emerg` is for everyone to see.

A message goes through every rule, and each one that matches writes it: `mail.err` lands in `mail.log`, `mail.err` and `syslog`. That is why the `auth` message missed `syslog`: the second rule leaves it out with `none`. A `kern` message lands in `kern.log` and in `syslog` both. `user.log` and `cron.log`, which other distributions write, have their rules commented out here, so those messages are in `syslog` alone.

## A rule of your own

An application on `local3` should have a file of its own, and stay out of `syslog`. A rule file before `50-default.conf`, so its rule runs first:

```sh runnable
sudo tee /etc/rsyslog.d/30-batch.conf > /dev/null <<'EOF'
local3.*    /var/log/batch.log
& stop
EOF
```

- **`local3.*  /var/log/batch.log`**: everything from `local3` goes to that file, which rsyslog makes with the owner and mode of the `$File` settings.
- **`& stop`**: `&` repeats the last selector, and `stop` ends the message's way through the rules. The rules of `50-default.conf` never see it.

Check the whole configuration before a restart: **`rsyslogd -N1`** reads it and reports, without logging anything.

```console runnable
$ sudo rsyslogd -N1
rsyslogd: version 8.2512.0, config validation run (level 1), master config /etc/rsyslog.conf
rsyslogd: End of config validation run. Bye.

$ sudo systemctl restart rsyslog

$ logger -t batch -p local3.notice "nightly run started"

$ sudo cat /var/log/batch.log
2026-10-29T17:16:50.019208+00:00 lab1 batch: nightly run started

$ sudo grep -c "nightly run" /var/log/syslog
0
```

The line is in `batch.log`, and `syslog` has none: `grep -c` counts 0. The `local3` line from before the rule is still in `syslog`; a rule changes only what comes after it. A mistake shows up in `-N1` before it takes effect:

```console runnable
$ echo 'local4.* /var/log/broken.log garbage' | sudo tee /etc/rsyslog.d/31-broken.conf
local4.* /var/log/broken.log garbage

$ sudo rsyslogd -N1; echo "status $?"
rsyslogd: version 8.2512.0, config validation run (level 1), master config /etc/rsyslog.conf
rsyslogd: invalid character in selector line - ';template' expected [v8.2512.0]
rsyslogd: error during parsing file /etc/rsyslog.d/31-broken.conf, on or before line 1: errors occurred in file '/etc/rsyslog.d/31-broken.conf' around line 1 [v8.2512.0 try https://www.rsyslog.com/e/2207 ]
status 1

$ sudo rm /etc/rsyslog.d/31-broken.conf
```

rsyslog names the file and the line, and exits with a status that is not 0. In the old syntax, a space after a file's name may only come before `;` and a template's name, so `garbage` is an error. A restart with that file would succeed too: rsyslog starts, leaves the broken line out, and says so only in the journal, so `-N1` is the easy way to find out.

## RainerScript

The selectors know only facilities and priorities. **RainerScript**, rsyslog's own language, filters on any property of a message: the program's name, the host, the text. One more rule:

```sh runnable
sudo tee /etc/rsyslog.d/32-web.conf > /dev/null <<'EOF'
if $programname == "web" and $syslogseverity <= 4 then {
    action(type="omfile" file="/var/log/web-problems.log")
}
EOF
```

- **`$programname`** is the name before the `:`, which `logger -t` sets. **`$syslogseverity`** is the priority as a number, so `<= 4` is `warning` and worse. Others: `$hostname`, `$syslogfacility-text`, `$msg`, the text; `contains` and `startswith` compare text.
- **`action(type="omfile" ...)`** is a file, written out. `omfwd` sends across the network, in *Remote logging*; each output is a module, `om` for output.
- No `stop`: the message still goes on to `syslog` as well.

```console runnable
$ sudo rsyslogd -N1 && sudo systemctl restart rsyslog
rsyslogd: version 8.2512.0, config validation run (level 1), master config /etc/rsyslog.conf
rsyslogd: End of config validation run. Bye.

$ logger -t web -p user.err "upstream timed out"

$ logger -t web -p user.info "GET / 200"

$ sudo cat /var/log/web-problems.log
2026-10-29T17:16:52.597941+00:00 lab1 web: upstream timed out

$ sudo grep web: /var/log/syslog
2026-10-29T17:16:52.597941+00:00 lab1 web: upstream timed out
2026-10-29T17:16:52.737742+00:00 lab1 web: GET / 200
```

The error is in its file, the `info` is not, and `syslog` has both. One more form, the **property filter**, does one comparison per line: `:programname, isequal, "web"  /var/log/web.log`. Old rules mix all three forms, and rsyslog reads them all.

## The usual files

On an installed Ubuntu server, `/var/log` holds:

| File | Written by | What |
|---|---|---|
| `syslog` | rsyslog | everything but `auth` |
| `auth.log` | rsyslog | logins, `sudo`, `su`, ssh |
| `kern.log` | rsyslog | the kernel's messages |
| `mail.log`, `mail.err` | rsyslog | the mail server |
| `dpkg.log`, `apt/` | dpkg and apt | each package installed, removed and upgraded |
| `journal/` | journald | the journal itself |
| `nginx/`, `apache2/`, `mysql/` | each service | access and error logs a service writes itself |
| `cloud-init.log` | cloud-init | a cloud machine's first boot |

The files a syslog daemon writes are copies: the journal has the same lines, with more fields. Some prefer the text, to read with `grep`, `less` and `tail -f`, to keep for years, to send elsewhere. *Log rotation* keeps them from growing for ever.

## syslog-ng

**syslog-ng** is the other syslog daemon a Linux machine may have. It does the same work, from the same `syslog.socket` and the same journal, with a configuration of named parts:

```
source s_local { system(); internal(); };
filter f_auth { facility(auth, authpriv); };
destination d_auth { file("/var/log/auth.log"); };
log { source(s_local); filter(f_auth); destination(d_auth); };
```

A **source** says where messages come from, a **filter** which ones, a **destination** where they go, and a **`log`** statement joins them. It is the default on a few distributions and appliances, and many prefer its syntax for large setups; installing `syslog-ng-core` on Ubuntu takes rsyslog off. Either one reads what the other's lines mean once you know facilities, priorities and where each file is.

Leave the machine:

```console runnable
$ exit
logout
```

```mistakes
- **`systemctl start rsyslog` on a machine where it is disabled.** `syslog.socket` wants `syslog.service`, which only `enable` makes. `enable --now`.
- **A rule in `50-default.conf`.** The package copies it from `/usr/share/rsyslog`, and an upgrade that changes it asks, through `ucf`, whether to keep yours or take the new one. A file of your own in `/etc/rsyslog.d`.
- **A restart without `rsyslogd -N1`.** A broken line is left out with a message in the journal, and the rule silently does nothing.
- **A rule after the one that writes `syslog`, expecting `stop` to keep it out.** The rules run in the order of their files' names; `30-` runs before `50-default.conf`, `60-` after it.
- **`*.err` expecting errors only.** It is `err` and worse; `*.=err` is the one priority.
- **Reading `/var/log/syslog` as a user not in `adm`.** Permission denied: `sudo`, or `adm`, and a new login.
- **Expecting `/var/log/messages`.** That is Red Hat's and SUSE's name; Ubuntu's is `syslog`.
```

```quiz
id: sr-pri
question: "A message arrives as `<86>...`. What are its facility and priority?"
options:
  - text: "Facility 10, `authpriv`, and priority 6, `info`"
    correct: true
  - "Facility 8 and priority 6"
  - "Facility 6, `lpr`, and priority 8"
  - "Facility 86, a local one"
explanation: "PRI is the facility times 8 plus the priority: 86 is 10 × 8 + 6. `authpriv` is for login details, and `info` is an ordinary message."
```

```quiz
id: sr-alias
question: "rsyslog is installed and disabled. `sudo systemctl start rsyslog` says a dependency job failed. Why?"
options:
  - text: "`syslog.socket` starts `syslog.service`, an alias that only `enable` makes"
    correct: true
  - "journald forbids a second logger"
  - "`/var/log` belongs to the wrong group"
  - "rsyslog needs a restart of journald first"
explanation: "`Alias=syslog.service` in rsyslog's `[Install]` becomes a link in `/etc/systemd/system` on `enable`. Without it, the socket has no service to hand its messages to and refuses to start, and rsyslog with it."
```

```quiz
id: sr-selector
question: "Which messages does the selector `*.*;auth,authpriv.none` match?"
options:
  - text: "Every message, except those from `auth` and `authpriv`"
    correct: true
  - "Only messages from `auth` and `authpriv`"
  - "Every message, and `auth` and `authpriv` twice"
  - "Nothing: `none` cancels the whole line"
explanation: "`;` adds selectors to the same rule, and `none` takes facilities out of what the earlier ones matched. It is Ubuntu's rule for `/var/log/syslog`, which keeps login details out of a file more people read."
```

```quiz
id: sr-stop
question: "`/etc/rsyslog.d/60-app.conf` has `local5.* /var/log/app.log` and `& stop`, and the app's lines still appear in `/var/log/syslog`. Why?"
options:
  - text: "`50-default.conf` comes first, and its rule wrote them to `syslog` before `stop` was reached"
    correct: true
  - "`& stop` only works in RainerScript"
  - "`local5` cannot be stopped"
  - "rsyslog reads `/etc/rsyslog.d` in reverse order"
explanation: "Files are read in name order, and each message goes through the rules in that order. A number below 50 puts the rule, and its `stop`, ahead of the default rules."
```

```quiz
id: sr-check
question: "What does `rsyslogd -N1` do?"
options:
  - text: "Reads the whole configuration and reports errors, without starting a daemon"
    correct: true
  - "Starts rsyslog with one worker"
  - "Sends one test message through the rules"
  - "Reloads the running daemon's configuration"
explanation: "`-N` is a config check, and 1 its level. It exits 0 when the configuration is good, so `rsyslogd -N1 && systemctl restart rsyslog` restarts only a working one."
```

```quiz
id: sr-where
question: "On an Ubuntu server with rsyslog, where are ssh's login messages written as text?"
options:
  - text: "`/var/log/auth.log`"
    correct: true
  - "`/var/log/syslog`"
  - "`/var/log/messages`"
  - "`/var/log/secure`"
explanation: "sshd logs to `auth` and `authpriv`, and Ubuntu's rules send those to `auth.log` and keep them out of `syslog`. Red Hat writes them to `/var/log/secure`, and its everything-file is `/var/log/messages`."
```

```task
id: sr-local5
title: A file for the inventory
goal: |
  On the lab machine, the inventory program logs on the facility `local5`. Make rsyslog write every `local5` message to `/var/log/inventory.log`, and none of them to `/var/log/syslog`, which must keep getting everything else. Leave `50-default.conf` as it is, and have rsyslog running, and starting at every boot.
setup: |
  lab stop
  lab boot > /dev/null 2>&1
hints:
  - 'rsyslog is installed and off: `sudo systemctl enable --now rsyslog`.'
  - 'A file of your own in `/etc/rsyslog.d`, with a name that sorts before `50-default.conf`.'
  - '`local5.* /var/log/inventory.log`, then `& stop` on the next line, and `rsyslogd -N1` before the restart.'
checks:
  - name: rsyslog runs, and starts at boot
    run: |
      lab run 'systemctl is-enabled rsyslog; systemctl is-active rsyslog'
    expect: |
      enabled
      active
  - name: a local5 message lands in inventory.log and not in syslog
    run: |
      lab run 'm="check-$(date +%s%N)"; logger -t inventory -p local5.info "$m"; for i in $(seq 1 25); do grep -qs "$m" /var/log/inventory.log && break; sleep 0.2; done; if grep -qs "$m" /var/log/inventory.log; then echo "in inventory.log"; else echo "not in inventory.log"; fi; if grep -qs "$m" /var/log/syslog; then echo "in syslog"; else echo "not in syslog"; fi'
    expect: |
      in inventory.log
      not in syslog
  - name: other messages still reach syslog
    run: |
      lab run 'm="check-$(date +%s%N)"; logger -t other -p user.notice "$m"; for i in $(seq 1 25); do grep -qs "$m" /var/log/syslog && break; sleep 0.2; done; if grep -qs "$m" /var/log/syslog; then echo "in syslog"; else echo "not in syslog"; fi'
    expect: in syslog
  - name: 50-default.conf is as it came
    run: |
      lab run 'if cmp -s /etc/rsyslog.d/50-default.conf /usr/share/rsyslog/50-default.conf; then echo "as it came"; else echo "changed"; fi'
    expect: as it came
solution: |
  lab run "printf '%s\n' 'local5.*    /var/log/inventory.log' '& stop' > /etc/rsyslog.d/30-inventory.conf && rsyslogd -N1 && systemctl enable --now rsyslog && systemctl restart rsyslog"
```

```task
id: sr-backup
title: The backup's problems
goal: |
  On the lab machine, the program `backup` logs at every priority. Have rsyslog write its messages of priority `warning` and worse to `/var/log/backup-problems.log`, and only those: none of its other messages, and nothing from other programs. Every message must still reach `/var/log/syslog` as well. rsyslog must run, and start at boot.
setup: |
  lab stop
  lab boot > /dev/null 2>&1
hints:
  - 'Facility and priority cannot say "only the program backup"; RainerScript''s `if` can, with `$programname`.'
  - '`$syslogseverity <= 4` is `warning` and worse.'
  - 'No `stop`, so the message goes on to the default rules too. `rsyslogd -N1`, then enable and restart.'
checks:
  - name: rsyslog runs, and starts at boot
    run: |
      lab run 'systemctl is-enabled rsyslog; systemctl is-active rsyslog'
    expect: |
      enabled
      active
  - name: backup's warning and error are in the file, and in syslog
    run: |
      lab run 't=$(date +%s%N); logger -t backup -p user.warning "w-$t"; logger -t backup -p daemon.err "e-$t"; for i in $(seq 1 25); do grep -qs "e-$t" /var/log/syslog && break; sleep 0.2; done; for m in w-$t e-$t; do if grep -qs "$m" /var/log/backup-problems.log; then echo "in the file"; else echo "not in the file"; fi; if grep -qs "$m" /var/log/syslog; then echo "in syslog"; else echo "not in syslog"; fi; done'
    expect: |
      in the file
      in syslog
      in the file
      in syslog
  - name: backup's notice and another program's error stay out of the file
    run: |
      lab run 't=$(date +%s%N); logger -t backup -p user.notice "n-$t"; logger -t restore -p user.err "r-$t"; for i in $(seq 1 25); do grep -qs "r-$t" /var/log/syslog && break; sleep 0.2; done; for m in n-$t r-$t; do if grep -qs "$m" /var/log/backup-problems.log; then echo "in the file"; else echo "not in the file"; fi; done'
    expect: |
      not in the file
      not in the file
solution: |
  lab run "printf '%s\n' 'if \$programname == \"backup\" and \$syslogseverity <= 4 then {' '    action(type=\"omfile\" file=\"/var/log/backup-problems.log\")' '}' > /etc/rsyslog.d/30-backup.conf && rsyslogd -N1 && systemctl enable --now rsyslog && systemctl restart rsyslog"
```

```task
id: sr-silent
title: The quiet syslog
goal: |
  On the lab machine, since someone added `/etc/rsyslog.d/20-everything.conf`, nothing new arrives in `/var/log/syslog`. Find out why, and fix it, so that every message reaches `/var/log/syslog` again, and `/var/log/everything.log` still gets every message too. rsyslog must run, and start at boot.
setup: |
  lab stop
  lab run "printf '%s\n' '*.*    /var/log/everything.log' '& stop' > /etc/rsyslog.d/20-everything.conf && systemctl enable --now rsyslog" > /dev/null 2>&1
hints:
  - 'Read `20-everything.conf`: what happens to a message after its first rule?'
  - '`stop` ends a message''s way through the rules, and `20-` comes before `50-default.conf`.'
  - 'Take the `& stop` line out, check with `rsyslogd -N1`, and restart rsyslog.'
checks:
  - name: rsyslog runs, and starts at boot
    run: |
      lab run 'systemctl is-enabled rsyslog; systemctl is-active rsyslog'
    expect: |
      enabled
      active
  - name: a message reaches both files
    run: |
      lab run 'm="check-$(date +%s%N)"; logger -t silent -p user.notice "$m"; for i in $(seq 1 25); do grep -qs "$m" /var/log/syslog && grep -qs "$m" /var/log/everything.log && break; sleep 0.2; done; if grep -qs "$m" /var/log/syslog; then echo "in syslog"; else echo "not in syslog"; fi; if grep -qs "$m" /var/log/everything.log; then echo "in everything.log"; else echo "not in everything.log"; fi'
    expect: |
      in syslog
      in everything.log
solution: |
  lab run "sed -i '/^& *stop/d' /etc/rsyslog.d/20-everything.conf && rsyslogd -N1 && systemctl restart rsyslog"
```
