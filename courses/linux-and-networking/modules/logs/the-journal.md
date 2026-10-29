---
id: the-journal
title: The journal
summary: "Read the log that systemd keeps for the whole machine. Get the right to read all of it, read its newest lines and follow it live, write messages to it with logger and systemd-cat, and narrow it down: by program, by unit, by priority, by time, by boot and by any of the fields each message carries, and by a pattern in the text."
minutes: 45
objectives:
  - Say what systemd-journald collects, and who may read it with `journalctl`
  - Read the newest messages with `-n`, `-r` and `-e`, and follow new ones with `-f`
  - Write messages with a priority and a name with `logger` and `systemd-cat`
  - Filter by program with `-t`, by unit with `-u`, by priority with `-p`, by time with `-S` and `-U`, and by boot with `-b` and `--list-boots`
  - Filter on any field with `FIELD=value`, join matches with and, or and `+`, and list a field's values with `-F`
  - Search the text with `-g`, and change the output with `-o` and `-x`
sources:
  - title: "journalctl(1)"
    url: https://man7.org/linux/man-pages/man1/journalctl.1.html
  - title: "systemd-journald.service(8)"
    url: https://man7.org/linux/man-pages/man8/systemd-journald.service.8.html
  - title: "systemd.journal-fields(7)"
    url: https://man7.org/linux/man-pages/man7/systemd.journal-fields.7.html
  - title: "logger(1)"
    url: https://man7.org/linux/man-pages/man1/logger.1.html
  - title: "systemd-cat(1)"
    url: https://man7.org/linux/man-pages/man1/systemd-cat.1.html
  - title: "systemd.time(7)"
    url: https://man7.org/linux/man-pages/man7/systemd.time.7.html
  - title: "LPIC-1 objective 108.2: System logging"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "Arch Linux wiki: systemd/Journal"
    url: https://wiki.archlinux.org/title/Systemd/Journal
    kind: guide
    note: "Every filter in one page, with the settings of journald.conf and the common problems."
  - title: "How To Use journalctl to View and Manipulate systemd Logs"
    url: https://www.digitalocean.com/community/tutorials/how-to-use-journalctl-to-view-and-manipulate-systemd-logs
    kind: article
    note: "A tour of journalctl's filters and output formats, one example each."
---

## One log for the whole machine

Every part of a running system has something to say: the kernel finds a disk, a service starts or fails, someone logs in, a script reports what it did. On a machine with systemd, one program collects all of it: **`systemd-journald`**. It takes messages from:

- **the kernel**, through `/dev/kmsg`;
- **programs that call `syslog()`**, the old C interface, through the socket `/dev/log`;
- **programs that talk to the journal directly**, through `/run/systemd/journal/socket`;
- **the standard output and error of every service** systemd starts, so a `printf` in a service is a log line.

It keeps them in binary files, the **journal**, with the time, the machine, the program and a dozen other facts beside each message. **`journalctl`** reads it. This module's other lessons go further: *Journal storage* says where the files are and how big they get, *syslog and rsyslog* follows the messages into text files in `/var/log`, and *The kernel log* reads the kernel's own.

This lesson runs in the lab machine:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ mkdir -p ~/lab/logs/the-journal; cd ~/lab/logs/the-journal
```

Every command below runs in `lab1`, until the last `exit`.

## The right to read it

```console runnable
$ journalctl -n 3
Failed to search journal ACL: Operation not supported
No journal files were opened due to insufficient permissions.
```

The journal holds everyone's messages, passwords typed into the wrong prompt among them, so its files belong to root and the group **`systemd-journal`**, and nobody else may open them. root and that group's members read everything. On an installed Ubuntu, the group **`adm`**, which the first user is in, reads it too, through an access list on the journal's folder that its files inherit, and each user reads their own messages through one journald puts on their file. This machine's file system keeps no access lists: that is the first line, and why learner reads nothing at all. *Logging from scripts* met the same message. Join the group:

```console runnable
$ sudo usermod -aG systemd-journal learner
```

A new group counts from the next login. Leave the machine and come back; it keeps running:

```console runnable
$ exit
logout

$ lab
Ubuntu 26.04 LTS

$ cd ~/lab/logs/the-journal

$ id -nG
learner sudo systemd-journal docker
```

`sudo journalctl` reads it too, as root. A group is better for a person who reads logs all day: no password, and no root shell for a pager that can run commands.

## The newest lines

`journalctl` on its own shows the whole journal, oldest first, in the pager `less`. On a machine that has run for months that is a long way from what just happened. **`-n N`** shows the last N lines, and no pager when they fit:

```console runnable
$ journalctl -n 5
Oct 29 16:56:24 lab1 systemd-logind[53]: Removed session c1.
Oct 29 16:56:24 lab1 systemd[1]: Started run-p162-i1723241.service - [systemd-run] /usr/bin/bash -l.
Oct 29 16:56:24 lab1 (bash)[164]: pam_unix(login:session): session opened for user learner(uid=1000) by learner(uid=0)
Oct 29 16:56:24 lab1 systemd-logind[53]: New session 'c3' of user 'learner' with class 'user' and type 'tty'.
Oct 29 16:56:24 lab1 systemd[1]: Started session-c3.scope - Session c3 of User learner.
```

Each line is one message:

- **the time** it arrived, in the machine's time zone;
- **the host name**, `lab1`;
- **who sent it**: a name, with the process ID in brackets;
- **the message**.

Three more ways to the end:

- **`-r`** turns the order round, newest first, so the first screen of the pager is what just happened.
- **`-e`** opens the pager at the end, and `less` scrolls back up from there.
- **`--no-pager`** prints everything at once, for a pipe or a file. `journalctl` leaves the pager out on its own when its output is not a terminal.

```console runnable
$ journalctl -r -n 3
Oct 29 16:56:24 lab1 systemd[1]: Started session-c3.scope - Session c3 of User learner.
Oct 29 16:56:24 lab1 systemd-logind[53]: New session 'c3' of user 'learner' with class 'user' and type 'tty'.
Oct 29 16:56:24 lab1 (bash)[164]: pam_unix(login:session): session opened for user learner(uid=1000) by learner(uid=0)
```

## Writing to it

Two commands send a message of your own. **`logger`** sends one line the way `syslog()` does, and **`systemd-cat`** runs a command and sends each line it prints:

```console runnable
$ logger -t shop "order 1041 paid"

$ logger -t shop -p user.err "payment gateway timed out"

$ logger -t shop -p user.warning "stock of item 77 below 5"

$ systemd-cat -t shop -p notice echo "nightly prices loaded"
```

- **`-t shop`** is the name the message goes under, its **identifier**. Without it, `logger` uses your user name, and `systemd-cat` the command's.
- **`-p`** is the priority. `logger` takes it as `facility.level`, `user.err`; `systemd-cat` takes the level alone. *syslog and rsyslog* is about facilities; here, `user` is the one for ordinary programs, and the default.

**`-t`** on `journalctl` reads one identifier back:

```console runnable
$ journalctl -t shop
Oct 29 16:56:25 lab1 shop[240]: order 1041 paid
Oct 29 16:56:25 lab1 shop[250]: payment gateway timed out
Oct 29 16:56:25 lab1 shop[260]: stock of item 77 below 5
Oct 29 16:56:25 lab1 shop[270]: nightly prices loaded
```

A script logs the same way: `logger -t backup "copied $n files"` at each step, and `journalctl -t backup` later reads the story of every run.

## By priority

Every message has one of eight priorities, from the syslog of the 1980s:

| Number | Name | For |
|---|---|---|
| 0 | `emerg` | the system cannot be used |
| 1 | `alert` | act now |
| 2 | `crit` | a critical condition, such as a disk failing |
| 3 | `err` | an error |
| 4 | `warning` | something may go wrong |
| 5 | `notice` | normal, but worth knowing |
| 6 | `info` | normal |
| 7 | `debug` | for the programmer |

**`-p LEVEL`** shows that level and every one more serious, so `-p warning` is 0 to 4. A range, **`-p FROM..TO`**, shows only those:

```console runnable
$ journalctl -t shop -p warning
Oct 29 16:56:25 lab1 shop[250]: payment gateway timed out
Oct 29 16:56:25 lab1 shop[260]: stock of item 77 below 5

$ journalctl -t shop -p err..err
Oct 29 16:56:25 lab1 shop[250]: payment gateway timed out
```

The numbers work too: `-p 3` is `-p err`. In a terminal, `journalctl` prints errors in red and warnings in yellow. **`journalctl -b -p err`**, every error since the machine started, is a good first command on a machine that misbehaves:

```console runnable
$ journalctl -b -p err
Oct 29 16:56:25 lab1 shop[250]: payment gateway timed out
```

## By unit

**`-u UNIT`** shows what one systemd unit wrote, and what systemd wrote about it:

```console runnable
$ sudo systemctl start cron

$ journalctl -u cron
Oct 29 16:56:26 lab1 systemd[1]: Started cron.service - Regular background program processing daemon.
Oct 29 16:56:26 lab1 (cron)[330]: cron.service: Referenced but unset environment variable evaluates to an empty string: EXTRA_OPTS
Oct 29 16:56:26 lab1 cron[330]: (CRON) INFO (pidfile fd = 3)
Oct 29 16:56:26 lab1 cron[330]: (CRON) INFO (Running @reboot jobs)
```

The first line is systemd's own, under `systemd[1]`: it started the unit. The second is systemd too, from the process it was setting up for cron, `(cron)`, before cron itself ran; cron's unit file names a variable `EXTRA_OPTS` that nothing sets. The rest is cron. `systemctl status cron` ends with the same lines, the last ten of them. `-u` takes a pattern too, `-u 'ssh*'`, and comes more than once for several units.

## By time

**`-S`**, or `--since`, and **`-U`**, or `--until`, take a time:

- **a date and a time**: `"2026-10-29 16:00:00"`; the seconds, and the whole time, can be left out;
- **a word**: `today`, `yesterday`, `now`;
- **a time from now**: `-2min`, `-1h`, `"10 minutes ago"`.

```console runnable
$ journalctl -t shop -S -5min -o short-iso
2026-10-29T16:56:25+00:00 lab1 shop[240]: order 1041 paid
2026-10-29T16:56:25+00:00 lab1 shop[250]: payment gateway timed out
2026-10-29T16:56:25+00:00 lab1 shop[260]: stock of item 77 below 5
2026-10-29T16:56:25+00:00 lab1 shop[270]: nightly prices loaded

$ journalctl -t shop -U -10min
-- No entries --
```

The first shows everything `shop` logged in the last five minutes, with **`-o short-iso`**: the full date and the time zone in each line, which a line copied into a report needs. The second shows what it logged until ten minutes ago, and it had not started then. "Since 08:00 this morning until the restart at 08:20" is `-S 08:00 -U 08:20`.

## By boot

A journal that lives on the disk holds the machine's earlier boots too. **`--list-boots`** lists them, and **`-b`** shows one:

```console runnable
$ journalctl --list-boots
IDX BOOT ID                          FIRST ENTRY                 LAST ENTRY
  0 487d0c52380e42c4808b08c17a109f2e Thu 2026-10-29 16:56:22 UTC Thu 2026-10-29 16:56:26 UTC

$ journalctl -b -1
No journal boot entry found for the specified boot (-1).
```

- **`IDX`** counts back from this boot, `0`. `-b -1` is the boot before, `-b -2` the one before that, and `-b` alone is this one.
- **`BOOT ID`** is a random ID the kernel gives each boot; `-b ID` takes it too.
- **`FIRST ENTRY`** and **`LAST ENTRY`** are when that boot's messages start and stop.

Every boot of the lab machine starts with nothing that changed in the last, its journal too, so it has one boot. On a server, `journalctl -b -1 -p err` and `journalctl -b -1 -n 50` show the errors and the last words of the boot that crashed.

## By field

Each message carries more than a line shows. **`-o verbose`** prints all of it:

```console runnable
$ journalctl -t shop -n 1 -o verbose
Thu 2026-10-29 16:56:25.588786 UTC [s=19e03abb0d1d4b53a8ab28eb96954245;i=78;b=487d0c52380e42c4808b08c17a109f2e;m=614657b20;t=65efd8f625c32;x=2cb4d44df2f90886]
    _UID=1000
    _GID=1000
    _CAP_EFFECTIVE=0
    _BOOT_ID=487d0c52380e42c4808b08c17a109f2e
    _MACHINE_ID=6d0bd53cc0df4dad906d173f18dc4d74
    _HOSTNAME=lab1
    _RUNTIME_SCOPE=system
    PRIORITY=5
    SYSLOG_IDENTIFIER=shop
    _TRANSPORT=stdout
    _STREAM_ID=808fe9eaff934192a4838a2963686699
    MESSAGE=nightly prices loaded
    _PID=270
    _COMM=echo
```

`MESSAGE` is the text; the rest are **fields**. The ones that start with `_` journald fills in itself, from the kernel's facts about the sender, so a program cannot lie in them: **`_PID`**, **`_UID`**, **`_COMM`**, the command's name, **`_SYSTEMD_UNIT`**, **`_HOSTNAME`**, **`_TRANSPORT`**, the way it came in. This is systemd-cat's line, so it came in as `stdout`, from `echo`; a message from a process that is still running has **`_EXE`** and **`_CMDLINE`** too, which `echo` was gone too soon to give. The others the sender sets: **`PRIORITY`**, 5 here, `notice`, **`SYSLOG_IDENTIFIER`**, which `-t` reads, and **`SYSLOG_FACILITY`**, which `logger` sends. `systemd.journal-fields(7)` lists them all.

**`FIELD=value`** matches one:

```console runnable
$ journalctl _UID=1000 -o cat
Queued start job for default target default.target.
Created slice app.slice - User Application Slice.
Reached target paths.target - Paths.
Reached target timers.target - Timers.
Listening on dirmngr.socket - GnuPG network certificate management daemon.
Listening on gpg-agent-browser.socket - GnuPG cryptographic agent and passphrase cache (access for web browsers).
Listening on gpg-agent-extra.socket - GnuPG cryptographic agent and passphrase cache (restricted).
Starting gpg-agent-ssh.socket - GnuPG cryptographic agent (ssh-agent emulation)...
Starting gpg-agent.socket - GnuPG cryptographic agent and passphrase cache...
Listening on keyboxd.socket - GnuPG public key management service.
Starting ssh-agent.socket - OpenSSH Agent socket...
Listening on systemd-ask-password.socket - Query the User Interactively for a Password.
Listening on systemd-importd.socket - Disk Image Download Service Socket.
Listening on systemd-machined.socket - Virtual Machine and Container Registration Service Socket.
Listening on gpg-agent.socket - GnuPG cryptographic agent and passphrase cache.
Listening on ssh-agent.socket - OpenSSH Agent socket.
Listening on gpg-agent-ssh.socket - GnuPG cryptographic agent (ssh-agent emulation).
Reached target sockets.target - Sockets.
Reached target basic.target - Basic System.
Reached target default.target - Main User Target.
Startup finished in 23ms.
 learner : TTY=pts/1 ; PWD=/home/learner/lab/logs/the-journal ; USER=root ; COMMAND=/usr/sbin/usermod -aG systemd-journal learner
pam_unix(sudo:session): session opened for user root(uid=0) by learner(uid=1000)
pam_unix(sudo:session): session closed for user root
order 1041 paid
payment gateway timed out
stock of item 77 below 5
nightly prices loaded
 learner : TTY=pts/1 ; PWD=/home/learner/lab/logs/the-journal ; USER=root ; COMMAND=/usr/bin/systemctl start cron
pam_unix(sudo:session): session opened for user root(uid=0) by learner(uid=1000)
pam_unix(sudo:session): session closed for user root

$ journalctl _COMM=echo -o cat
nightly prices loaded
```

**`-o cat`** prints the message alone. Everything learner sent is in the first: the start of learner's own systemd, `systemd --user`, which the first login started; the three lines each `sudo` logs, since `_UID` is the sender's real user ID and `sudo` keeps learner's while it works as root; and logger's three and systemd-cat's one. The second is systemd-cat's line: systemd-cat runs `echo` with its output into the journal, so the process that sent it is `echo`, not `systemd-cat`.

The terms join like this:

- **two different fields**: both must match. `_UID=1000 PRIORITY=3` is learner's errors.
- **the same field twice**: either. `_COMM=logger _COMM=echo` is both commands' messages.
- **`+` between terms**: either side. `_COMM=cron + PRIORITY=3` is cron's messages and every error.

```console runnable
$ journalctl _COMM=cron + SYSLOG_IDENTIFIER=shop PRIORITY=3 -o cat
payment gateway timed out
```

`-u` and `-t` join with the terms as fields do, but `+` must sit between two terms, so this one needs `SYSLOG_IDENTIFIER=shop`, not `-t shop`. **`-F FIELD`** lists every value a field has, here every command that sent a message:

```console runnable
$ journalctl -F _COMM
echo
logger
sudo
systemd
(cron)
usermod
(systemd)
(bash)
systemd-logind
systemd-network
systemd-sysctl
systemd-journal
```

It reads the whole journal, and other filters on the line do not narrow it. `_COMM` is the kernel's name for the process, 15 characters at most, so `systemd-journal` is `systemd-journald` and `systemd-network` is `systemd-networkd`. A name in brackets is a process systemd had started and not yet turned into the program it runs, as `(cron)` was. **`-N`** lists every field name the journal has.

## Searching the text

**`-g PATTERN`**, or `--grep`, keeps the messages whose text matches a regular expression, Perl's kind:

```console runnable
$ journalctl -g "timed? out"
Oct 29 16:56:25 lab1 shop[250]: payment gateway timed out

$ journalctl -t shop -g "Paid"
-- No entries --
```

A pattern all in lowercase ignores case; one with a capital letter matches case exactly, so `Paid` finds nothing. **`--case-sensitive=false`** ignores case with capitals too. `-g` looks at the message alone, not the name or the time, and combines with every other filter.

## Following it

**`-f`** shows the last ten lines and then waits, printing each new message as it comes, as `tail -f` does for a file. Start a timer that logs a line in five seconds, with the accuracy of *Timers* so it does not wait for the rest of the minute, then follow:

```console runnable
$ sudo systemd-run --quiet --on-active=5 --timer-property=AccuracySec=100ms logger -t shop "order 1042 paid"

$ journalctl -f -t shop
Oct 29 16:56:25 lab1 shop[240]: order 1041 paid
Oct 29 16:56:25 lab1 shop[250]: payment gateway timed out
Oct 29 16:56:25 lab1 shop[260]: stock of item 77 below 5
Oct 29 16:56:25 lab1 shop[270]: nightly prices loaded
Oct 29 16:56:33 lab1 shop[485]: order 1042 paid
^C
```

The new line arrives on its own after a few seconds; Ctrl-C stops. `journalctl` catches the Ctrl-C and ends without a new line, so the prompt comes after the `^C`. `-f` with `-u`, `-p` and the rest follows only what they match. `journalctl -fu nginx` in one terminal while you restart nginx in another is the usual way to watch a service start.

## More in each line

**`-x`** adds an explanation under the messages that have one in the journal's **catalog**, systemd's own most of all:

```console runnable
$ journalctl -x -u cron -n 4
Oct 29 16:56:26 lab1 systemd[1]: Started cron.service - Regular background program processing daemon.
░░ Subject: A start job for unit cron.service has finished successfully
░░ Defined-By: systemd
░░ Support: http://www.ubuntu.com/support
░░
░░ A start job for unit cron.service has finished successfully.
░░
░░ The job identifier is 456.
Oct 29 16:56:26 lab1 (cron)[330]: cron.service: Referenced but unset environment variable evaluates to an empty string: EXTRA_OPTS
Oct 29 16:56:26 lab1 cron[330]: (CRON) INFO (pidfile fd = 3)
Oct 29 16:56:26 lab1 cron[330]: (CRON) INFO (Running @reboot jobs)
```

The lines that start with `░░` are the catalog's, under systemd's line that it started cron: a subject, who defined the message, where to find help, and what it means, here with the number of the job that started the unit. They say little a reader of this module does not know, and `-x` makes a long log longer, so it is for a message you do not understand. Other output formats:

- **`-o short-precise`**: the time to the microsecond.
- **`-o short-monotonic`**: seconds since the kernel started, as `dmesg` counts.
- **`-o verbose`**, **`-o json`**, **`-o json-pretty`**: every field. *Journal storage* reads them.
- **`-o cat`**: the message alone.

Leave the machine:

```console runnable
$ exit
logout
```

```mistakes
- **Reading the journal as a user who may not.** `No journal files were opened due to insufficient permissions` means nothing was read, not that nothing was logged. `sudo journalctl`, or join `systemd-journal` and log in again.
- **Scrolling from the top of a long journal.** `-e`, `-r` or `-n` start at the end.
- **`-p err` expecting errors only.** It shows `err` and everything worse; `-p err..err` is the one level.
- **`-u` with a program's name.** It takes a unit, `ssh.service` or `ssh`; a program that no unit started has none. `-t` or `_COMM=` find it.
- **`+` after `-t` or `-u`.** It joins terms, `FIELD=value`; write `SYSLOG_IDENTIFIER=` or `_SYSTEMD_UNIT=` instead.
- **A capital letter in `-g` by accident.** It turns on exact case, and `Error` misses `error`.
- **`-b -1` on a machine whose journal is not on the disk.** Only this boot is kept; *Journal storage* makes it keep more.
```

```quiz
id: tj-read
question: "As a user, `journalctl` prints `No journal files were opened due to insufficient permissions`. What does that say?"
options:
  - text: "The user may not open the journal's files, so nothing was read"
    correct: true
  - "The journal is empty"
  - "journald is not running"
  - "The journal's files are damaged"
explanation: "The files belong to root and `systemd-journal`. A member of that group, root through `sudo`, and on an installed Ubuntu the group `adm`, read them. A new member must log in again for the group to count."
```

```quiz
id: tj-prio
question: "Which messages does `journalctl -p warning` show?"
options:
  - text: "Those of priority `warning` and every more serious one: `err`, `crit`, `alert`, `emerg`"
    correct: true
  - "Only those of priority `warning`"
  - "`warning` and everything less serious, down to `debug`"
  - "Those that contain the word warning"
explanation: "A single level means that level and the ones above it, 0 to 4 here. `-p warning..warning` is the one level, and `-g warning` searches the text."
```

```quiz
id: tj-fields
question: "What does `journalctl _SYSTEMD_UNIT=ssh.service _SYSTEMD_UNIT=cron.service PRIORITY=3` show?"
options:
  - text: "Errors from either ssh.service or cron.service"
    correct: true
  - "Nothing: no message comes from two units"
  - "Everything from ssh.service, and errors from cron.service"
  - "Errors from both units, and every message of either"
explanation: "Two values of the same field mean either; a different field must match as well. With `+` the line splits in two: `_SYSTEMD_UNIT=ssh.service + PRIORITY=3` is everything from ssh and every error."
```

```quiz
id: tj-trust
question: "A program sends a message with `SYSLOG_IDENTIFIER=sshd`. Which field still says which program it really was?"
options:
  - text: "`_COMM`, which journald fills in from the kernel"
    correct: true
  - "`SYSLOG_IDENTIFIER`"
  - "`MESSAGE`"
  - "`PRIORITY`"
explanation: "Fields that begin with `_` are journald's own, from the sender's process: its command, PID, user and unit. The sender sets the others, and may set them to anything."
```

```quiz
id: tj-boot
question: "The server rebooted by itself in the night. Which command shows the last 50 messages before it went down?"
options:
  - text: "`journalctl -b -1 -n 50`"
    correct: true
  - "`journalctl -b -n 50`"
  - "`journalctl -n 50`"
  - "`journalctl --list-boots -n 50`"
explanation: "`-b -1` is the boot before this one, and `-n 50` its last 50 lines. `-b` alone is this boot. It needs a journal kept on the disk; one kept in memory went with the reboot."
```

```quiz
id: tj-grep
question: "`journalctl -g Timeout` finds nothing, and the messages say `connection timeout`. Why?"
options:
  - text: "A pattern with a capital letter matches case exactly"
    correct: true
  - "`-g` searches only the program's name"
  - "`-g` needs the whole message"
  - "`-g` only works with `-u`"
explanation: "`-g timeout`, in lowercase, ignores case. `--case-sensitive=false` ignores it for a pattern with capitals."
```

```task
id: tj-errors
title: The billing errors
goal: |
  On the lab machine, a program logs under the name `billing`, at every priority. Save the text of its messages of priority `err` and worse, and only those, oldest first, one to a line and with nothing else on it, in `/home/learner/lab/logs/billing-errors.txt`.
setup: |
  lab stop
  lab run "logger -t billing -p user.info 'invoice 77 created' && logger -t billing -p user.err 'invoice 77: card declined' && logger -t billing -p user.warning 'invoice 78: address incomplete' && logger -t billing -p user.crit 'ledger file unreadable' && logger -t billing -p user.notice 'run finished' && logger -t billing -p user.err 'invoice 79: tax rate missing' && logger -t mailer -p user.err 'queue full'" > /dev/null 2>&1
  mkdir -p /home/learner/lab/logs && chown learner:learner /home/learner/lab/logs
  rm -f /home/learner/lab/logs/billing-errors.txt
hints:
  - '`-t billing` keeps the one program, and `-p err` is `err` and every priority above it.'
  - '`-o cat` prints the message alone.'
  - 'learner reads the journal after joining `systemd-journal` and logging in again; `sudo journalctl` reads it as it is.'
checks:
  - name: the file holds billing's err, crit and err, oldest first
    run: |
      cat /home/learner/lab/logs/billing-errors.txt
    expect: |
      invoice 77: card declined
      ledger file unreadable
      invoice 79: tax rate missing
solution: |
  lab run 'journalctl -t billing -p err -o cat > /home/learner/lab/logs/billing-errors.txt'
```

```task
id: tj-unit
title: Which service said it
goal: |
  On the lab machine, one of the services `alpha`, `beta` and `gamma` has logged `disk quota exceeded`. Write the name of its unit, such as `alpha.service`, alone in `/home/learner/lab/logs/quota-unit.txt`.
setup: |
  lab stop
  lab run 'u=$(shuf -n 1 -e alpha beta gamma); for s in alpha beta gamma; do if [ $s = $u ]; then m="disk quota exceeded"; else m="all quotas fine"; fi; systemd-run --quiet --wait --unit=$s --description="Quota check" -p Type=oneshot sh -c "echo $s starting; echo $m; echo $s done"; done; echo $u.service > /root/.quota-unit' > /dev/null 2>&1
  mkdir -p /home/learner/lab/logs && chown learner:learner /home/learner/lab/logs
  rm -f /home/learner/lab/logs/quota-unit.txt
hints:
  - '`journalctl -g "disk quota exceeded"` finds the line; its name in the brackets is the program, `sh`, not the unit.'
  - 'The unit is in the field `_SYSTEMD_UNIT`. `-o verbose` shows it, and so does `-u` tried on each of the three.'
  - '`journalctl -g "disk quota exceeded" -o json | jq -r ._SYSTEMD_UNIT` prints the field alone.'
checks:
  - name: the file names the unit that logged it
    run: |
      want=$(lab run 'cat /root/.quota-unit')
      got=$(cat /home/learner/lab/logs/quota-unit.txt 2>&1)
      if [ "$got" = "$want" ]; then echo "the right unit"; else echo "not the unit that logged it: $(printf '%s' "$got" | head -c 80)"; fi
    expect: the right unit
solution: |
  lab run 'journalctl -g "disk quota exceeded" -o json | jq -r ._SYSTEMD_UNIT > /home/learner/lab/logs/quota-unit.txt'
```

```task
id: tj-user
title: What amira sent
goal: |
  On the lab machine, root and the user `amira` have both logged under the name `deploy`. Save the text of the messages amira's processes sent, and none of root's, oldest first, one to a line, in `/home/learner/lab/logs/amira.txt`.
setup: |
  lab stop
  lab run "useradd -m amira && logger -t deploy 'release 4.2 tagged' && su amira -c \"logger -t deploy 'staging updated'\" && logger -t deploy 'database migrated' && su amira -c \"logger -t deploy 'smoke tests passed'\" && su amira -c \"logger -t deploy 'production updated'\"" > /dev/null 2>&1
  mkdir -p /home/learner/lab/logs && chown learner:learner /home/learner/lab/logs
  rm -f /home/learner/lab/logs/amira.txt
hints:
  - 'Who sent a message is in the field `_UID`, which journald fills in and nobody can fake.'
  - '`id -u amira` gives her user ID, and `_UID=` that number matches her messages.'
  - 'With `-t deploy` and `-o cat` as well, only the text of her deploy messages is left.'
checks:
  - name: the file holds amira's three messages, oldest first
    run: |
      cat /home/learner/lab/logs/amira.txt
    expect: |
      staging updated
      smoke tests passed
      production updated
solution: |
  lab run 'journalctl -t deploy _UID=$(id -u amira) -o cat > /home/learner/lab/logs/amira.txt'
```
