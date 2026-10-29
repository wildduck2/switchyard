---
id: log-rotation
title: "Log rotation"
summary: "Keep text logs from filling the disk with logrotate: its configuration and the timer that runs it, a rule of your own tested with -d and forced with -f, the state file, a program that keeps writing to the rotated file and the two ways to fix it, the folder logrotate refuses and su, and rotating your own logs without root."
minutes: 40
objectives:
  - Read logrotate's settings in `/etc/logrotate.conf` and `/etc/logrotate.d`, and the timer that runs it
  - Write a rule for an application's logs, with how often, how many, compression and the new file's mode
  - Test a rule with `logrotate -d`, force it with `-f`, and read the state file
  - Say why a program keeps writing to the rotated file, and fix it with `postrotate` or `copytruncate`
  - Fix the insecure folder error with `su`, and rotate your own logs with a state file of your own
sources:
  - title: "logrotate(8)"
    url: https://manpages.debian.org/unstable/logrotate/logrotate.8.en.html
  - title: "logrotate.conf(5)"
    url: https://manpages.debian.org/unstable/logrotate/logrotate.conf.5.en.html
  - title: "open(2)"
    url: https://man7.org/linux/man-pages/man2/open.2.html
resources:
  - title: "logrotate on GitHub"
    url: https://github.com/logrotate/logrotate
    kind: reference
    note: "The project's source, its changes from version to version, and the example configuration it ships."
  - title: "ArchWiki: Logrotate"
    url: https://wiki.archlinux.org/title/Logrotate
    kind: guide
    note: "Rules for common services, compression choices and running logrotate from a timer, kept current."
---

## Why rotate

The journal limits its own size, as *Journal storage* set. The text files of *syslog and rsyslog*, and the logs that services write themselves, do not: a program appends to its file until the disk is full. **Rotating** a log renames it, `app.log` to `app.log.1`, starts a new `app.log`, and deletes the oldest of the renamed ones, so the logs keep a few days or weeks and no more. On Ubuntu, **logrotate** does it, once a day.

This lesson runs in the lab machine:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ mkdir -p ~/lab/logs/log-rotation; cd ~/lab/logs/log-rotation
```

Every command below runs in `lab1`, until the last `exit`.

## Its settings

```console runnable
$ logrotate --version | head -n 1
logrotate 3.22.0

$ grep -v '^#' /etc/logrotate.conf | grep .
weekly
su root adm
rotate 4
create
include /etc/logrotate.d

$ ls /etc/logrotate.d
alternatives  apt  btmp  chrony  cups-daemon  dpkg  rsyslog  suricata  wtmp
```

- **`weekly`**, **`rotate 4`**: the defaults for every rule, a rotation a week and four old files kept, a month of logs.
- **`su root adm`**: rotate as the user root and the group `adm`, the group that may read the logs. `/var/log` itself is `root syslog` with mode `775`, a folder the group `syslog` may write in, and logrotate works in such a folder only with an `su`, as you will see below.
- **`create`**: after renaming a log, make a new, empty one with the old one's owner and mode.
- **`include /etc/logrotate.d`**: read every file in that folder. Each package puts its rules there, and so do you.

A package's rule, rsyslog's:

```console runnable
$ cat /etc/logrotate.d/rsyslog
/var/log/syslog
/var/log/mail.log
/var/log/kern.log
/var/log/auth.log
/var/log/user.log
/var/log/cron.log
{
	rotate 4
	weekly
	missingok
	notifempty
	compress
	delaycompress
	sharedscripts
	postrotate
		/usr/lib/rsyslog/rsyslog-rotate
	endscript
}

$ cat /usr/lib/rsyslog/rsyslog-rotate
#!/bin/sh

if [ -d /run/systemd/system ]; then
    systemctl kill -s HUP --kill-whom=main rsyslog.service
fi
```

A rule is a list of files, then directives in `{ }` that apply to all of them and win over the defaults: six files, four old ones kept, weekly. **`postrotate`** to **`endscript`** is a script logrotate runs after the rotation; **`sharedscripts`** runs it once for all six files, not once for each. The script sends rsyslogd `SIGHUP`, on which it closes its files and opens them again by name, the new, empty ones. Why it must comes below.

## The timer

logrotate is no daemon: it runs, rotates what is due and exits. A timer, as in *Timers*, runs it:

```console runnable
$ systemctl cat logrotate.timer | grep -E '^(OnCalendar|RandomizedDelaySec|Persistent)='
OnCalendar=daily
RandomizedDelaySec=1h
Persistent=true

$ systemctl cat logrotate.service | grep -E '^(ExecStart|Nice)='
ExecStart=/usr/sbin/logrotate /etc/logrotate.conf
Nice=19

$ systemctl is-enabled logrotate.timer
disabled
```

- **`OnCalendar=daily`**, with up to an hour's **`RandomizedDelaySec=`** so that a thousand machines do not compress their logs in the same second, and **`Persistent=true`**, so a day the machine was off is made up at the next boot.
- **`ExecStart=`** runs it on `/etc/logrotate.conf`, which includes the rest, at the lowest priority, `Nice=19`.
- `disabled`: on an installed Ubuntu it is enabled; in the lab machine it is off, as rsyslog was. Turn it on:

```console runnable
$ sudo systemctl enable --now logrotate.timer
Created symlink '/etc/systemd/system/timers.target.wants/logrotate.timer' → '/usr/lib/systemd/system/logrotate.timer'.

$ systemctl list-timers logrotate.timer
NEXT                        LEFT LAST PASSED UNIT            ACTIVATES
Fri 2026-10-30 00:44:57 UTC   7h -         - logrotate.timer logrotate.service

1 timers listed.
Pass --all to see loaded but inactive timers, too.
```

The timer runs logrotate every day; `weekly` in a rule means that the run on the day a week has passed rotates it, and the other six runs do nothing to it.

## A rule of your own

A shop application writes `/var/log/shop/app.log`. Give it a log:

```console runnable
$ sudo mkdir /var/log/shop

$ seq 1 200 | sed 's/$/ order paid/' | sudo tee /var/log/shop/app.log > /dev/null

$ ls -l /var/log/shop
total 4
-rw-r--r-- 1 root root 2892 Oct 29 17:38 app.log
```

and a rule:

```sh runnable
sudo tee /etc/logrotate.d/shop > /dev/null <<'EOF'
/var/log/shop/*.log {
    daily
    rotate 3
    compress
    delaycompress
    missingok
    notifempty
    create 0640 root adm
}
EOF
```

- **`/var/log/shop/*.log`**: every `.log` file in the folder; a pattern, so a new log there is rotated too.
- **`daily`**, **`rotate 3`**: a rotation a day, three old files kept.
- **`compress`**: gzip the old files. **`delaycompress`** leaves the newest old one, `.1`, as it is until the next rotation: a program that has not reopened its file yet may still be writing to it, and a person reading yesterday's log reads it without `zcat`.
- **`missingok`**: no log, no error. Without it, a missing file is an error that fails the whole run.
- **`notifempty`**: an empty log is left alone, so the three old files are three days with something in them.
- **`create 0640 root adm`**: the new log's mode, owner and group.

## Testing it

**`logrotate -d`**, `--debug`, reads a rule and says what it would do, and does nothing:

```console runnable
$ sudo logrotate -d /etc/logrotate.d/shop
warning: logrotate in debug mode does nothing except printing debug messages!  Consider using verbose mode (-v) instead if this is not what you want.

reading config file /etc/logrotate.d/shop
Reading state from file: /var/lib/logrotate/status
state file /var/lib/logrotate/status does not exist
Allocating hash table for state file, size 64 entries

Handling 1 logs

rotating pattern: /var/log/shop/*.log after 1 days empty log files are not rotated, (3 rotations), old logs are removed
considering log /var/log/shop/app.log
Creating new state
  Now: 2026-10-29 17:38
  Last rotated at 2026-10-29 17:00
  log does not need rotating (log has already been rotated)
```

- **`rotating pattern:`** is the rule as logrotate understood it: `after 1 days` for `daily`, `empty log files are not rotated` for `notifempty`, `(3 rotations)`.
- **`log does not need rotating (log has already been rotated)`**: logrotate decides from its **state file**, `/var/lib/logrotate/status`, which holds the time each log was last rotated. A log it has never seen gets the time of now, rounded down to the hour, `Last rotated at`: logrotate takes it as rotated just now, and `daily` rotates it on a later day.

**`-v`** does the work and says so, and **`-f`** forces a rotation, due or not:

```console runnable
$ sudo logrotate -v -f /etc/logrotate.d/shop
reading config file /etc/logrotate.d/shop
Creating stub state file: /var/lib/logrotate/status
acquired lock on state file /var/lib/logrotate/status
Reading state from file: /var/lib/logrotate/status
Allocating hash table for state file, size 64 entries

Handling 1 logs

rotating pattern: /var/log/shop/*.log forced from command line empty log files are not rotated, (3 rotations), old logs are removed
considering log /var/log/shop/app.log
Creating new state
  Now: 2026-10-29 17:38
  Last rotated at 2026-10-29 17:00
  log needs rotating
rotating log /var/log/shop/app.log, log->rotateCount is 3
dateext suffix '-20261029'
glob pattern '-[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
previous log /var/log/shop/app.log.1 does not exist
renaming /var/log/shop/app.log.3.gz to /var/log/shop/app.log.4.gz (rotatecount 3, logstart 1, i 3),
old log /var/log/shop/app.log.3.gz does not exist
renaming /var/log/shop/app.log.2.gz to /var/log/shop/app.log.3.gz (rotatecount 3, logstart 1, i 2),
old log /var/log/shop/app.log.2.gz does not exist
renaming /var/log/shop/app.log.1.gz to /var/log/shop/app.log.2.gz (rotatecount 3, logstart 1, i 1),
old log /var/log/shop/app.log.1.gz does not exist
log /var/log/shop/app.log.4.gz doesn't exist -- won't try to dispose of it
renaming /var/log/shop/app.log to /var/log/shop/app.log.1
creating new /var/log/shop/app.log mode = 0640 uid = 0 gid = 4

$ ls -l /var/log/shop
total 4
-rw-r----- 1 root adm     0 Oct 29 17:38 app.log
-rw-r--r-- 1 root root 2892 Oct 29 17:38 app.log.1

$ sudo cat /var/lib/logrotate/status
logrotate state -- version 2
"/var/log/shop/app.log" 2026-10-29-17:38:35
```

logrotate renames each old file up by one, from the oldest, and deletes the one past `rotate 3`, `app.log.4.gz`. There are none yet, so each `renaming` line is followed by `does not exist`. Then it renamed `app.log` to `app.log.1` and made a new `app.log` with `create`'s mode, owner and group: `gid = 4` is `adm`. The `dateext` and `glob pattern` lines are for names by date, which this rule does not use. The state file has the log and the time of its rotation.

Three more days, a line a day:

```console runnable
$ for i in 1 2 3; do echo "day $i" | sudo tee -a /var/log/shop/app.log > /dev/null; sudo logrotate -f /etc/logrotate.d/shop; done

$ ls -l /var/log/shop
total 12
-rw-r----- 1 root adm  0 Oct 29 17:38 app.log
-rw-r----- 1 root adm  6 Oct 29 17:38 app.log.1
-rw-r----- 1 root adm 26 Oct 29 17:38 app.log.2.gz
-rw-r----- 1 root adm 26 Oct 29 17:38 app.log.3.gz

$ sudo zcat /var/log/shop/app.log.2.gz
day 2
```

`app.log.1` is plain and the older ones are compressed, `delaycompress`; there are three old files, `rotate 3`, and the 200 lines of the first file are gone. `zcat` prints a compressed file, and `zgrep` searches one. Once more, with `app.log` empty:

```console runnable
$ sudo logrotate -f /etc/logrotate.d/shop

$ ls -l /var/log/shop
total 12
-rw-r----- 1 root adm  0 Oct 29 17:38 app.log
-rw-r----- 1 root adm  6 Oct 29 17:38 app.log.1
-rw-r----- 1 root adm 26 Oct 29 17:38 app.log.2.gz
-rw-r----- 1 root adm 26 Oct 29 17:38 app.log.3.gz
```

Nothing changed: `notifempty` left the empty log alone, `-f` or not.

## A program that keeps its file open

A program opens its log once, when it starts, and writes to it for as long as it runs. Renaming the file does not change what it has open: a file descriptor points at the file itself, its inode, whatever its name. Start one that writes a line every 0.3 seconds:

```console runnable
$ sudo systemctl stop logrotate.timer

$ sudo rm /var/log/shop/*

$ sudo systemd-run --quiet --unit=shopd sh -c 'exec >>/var/log/shop/app.log; i=0; while sleep 0.3; do i=$((i+1)); echo tick $i; done'

$ sleep 2; sudo logrotate -f /etc/logrotate.d/shop; sleep 2

$ ls -l /var/log/shop
total 4
-rw-r----- 1 root adm    0 Oct 29 17:38 app.log
-rw-r--r-- 1 root root 103 Oct 29 17:38 app.log.1

$ sudo ls -l /proc/$(systemctl show -p MainPID --value shopd)/fd
total 0
lr-x------ 1 root root 64 Oct 29 17:38 0 -> /dev/null
l-wx------ 1 root root 64 Oct 29 17:38 1 -> /var/log/shop/app.log.1
lrwx------ 1 root root 64 Oct 29 17:38 2 -> 'socket:[5030647]'
```

The timer is stopped so that it cannot rotate the shop's log in the middle of this. `app.log` is new and empty, and `app.log.1` keeps growing: **`1 -> /var/log/shop/app.log.1`** is the program's standard output, now under the old file's new name. Two fixes:

- **`postrotate`**, with a command that makes the program open its file again: a signal it handles, as rsyslog's `SIGHUP`, or `systemctl reload` or `restart`. The best fix, for a program that has one.
- **`copytruncate`**: copy the log to `app.log.1`, then empty it, `truncate`, in place. The program keeps its file, and never knows. The lines it writes between the copy and the truncate are lost, and the program must have opened its file to append, `O_APPEND` in *open(2)*, `>>` in the shell: one that writes at its own place in the file goes on writing there, and the file fills with zero bytes up to it.

This program has no signal, so `copytruncate`. `create` makes no sense with it, and goes:

```console runnable
$ sudo sed -i 's/create 0640 root adm/copytruncate/' /etc/logrotate.d/shop

$ sudo systemctl stop shopd; sudo rm /var/log/shop/*

$ sudo systemd-run --quiet --unit=shopd sh -c 'exec >>/var/log/shop/app.log; i=0; while sleep 0.3; do i=$((i+1)); echo tick $i; done'

$ sleep 2; sudo logrotate -v -f /etc/logrotate.d/shop 2>&1 | tail -n 2; sleep 2
copying /var/log/shop/app.log to /var/log/shop/app.log.1
truncating /var/log/shop/app.log

$ ls -l /var/log/shop
total 8
-rw-r--r-- 1 root root 46 Oct 29 17:38 app.log
-rw-r--r-- 1 root root 49 Oct 29 17:38 app.log.1

$ sudo ls -l /proc/$(systemctl show -p MainPID --value shopd)/fd
total 0
lr-x------ 1 root root 64 Oct 29 17:38 0 -> /dev/null
l-wx------ 1 root root 64 Oct 29 17:38 1 -> /var/log/shop/app.log
lrwx------ 1 root root 64 Oct 29 17:38 2 -> 'socket:[5032767]'

$ sudo tail -n 1 /var/log/shop/app.log.1; sudo head -n 1 /var/log/shop/app.log
tick 7
tick 8
```

`copying` then `truncating`: the program still writes to `app.log`, which grew again from nothing, and `app.log.1` has the lines from before. `tick 7`, then `tick 8`: no line came between the copy and the truncate this time, so none was lost. Stop it:

```console runnable
$ sudo systemctl stop shopd
```

## Directives

| Directive | What |
|---|---|
| `daily`, `weekly`, `monthly`, `yearly` | how often |
| `size 100M` | when the log is that big, however often logrotate runs; and instead of the time |
| `maxsize 100M`, `minsize 1M` | with a time: rotate early when this big, or not until this big |
| `rotate N` | old files kept; `0` keeps none |
| `maxage 30` | delete old files older than that many days |
| `compress`, `delaycompress` | gzip the old files, but not the newest one |
| `missingok`, `notifempty` | no error for a missing log, and no rotation of an empty one |
| `create MODE USER GROUP`, `copytruncate` | a new file after the rename, or copy and empty the old one |
| `dateext`, `dateformat -%Y%m%d` | name old files by date, `app.log-20261029`, and not by number |
| `olddir FOLDER` | move the old files to another folder |
| `postrotate` ... `endscript`, `prerotate`, `sharedscripts` | scripts after and before, once for all the rule's files |
| `su USER GROUP` | the user and group to rotate as |

## The folder logrotate refuses

A folder that a group other than root's may write in is a risk for a program running as root: a member of that group could put a link there, and root's `create` or `chown` would follow it to a file of their choosing. logrotate refuses such a folder:

```console runnable
$ sudo groupadd shop

$ sudo chgrp shop /var/log/shop; sudo chmod 0775 /var/log/shop

$ echo again | sudo tee /var/log/shop/app.log > /dev/null

$ sudo logrotate -f /etc/logrotate.d/shop; echo "status $?"
error: skipping "/var/log/shop/app.log" because parent directory has insecure permissions (It's world writable or writable by group which is not "root") Set "su" directive in config file to tell logrotate which user/group should be used for rotation.
status 1
```

The error says what to do. **`su root shop`** in the rule makes logrotate work in that folder as the group `shop`, with no more rights than its members have:

```console runnable
$ sudo sed -i 's/^    daily$/    daily\n    su root shop/' /etc/logrotate.d/shop

$ sudo logrotate -f /etc/logrotate.d/shop; echo "status $?"
status 0

$ ls -l /var/log/shop
total 8
-rw-r--r-- 1 root root  0 Oct 29 17:38 app.log
-rw-r--r-- 1 root root  6 Oct 29 17:38 app.log.1
-rw-r--r-- 1 root root 44 Oct 29 17:38 app.log.2.gz
```

`app.log.1` is the `again` line, and the ticks of before are compressed in `app.log.2.gz`. When the timer runs logrotate on `/etc/logrotate.conf`, an error in one rule does not stop the others, but logrotate exits with 1, and `logrotate.service` fails: `systemctl --failed` shows it, and its journal has the error. `logrotate -d /etc/logrotate.conf` tests every rule at once.

## Your own logs

logrotate needs no root for files you own: give it a rule and a state file of your own with **`-s`**:

```console runnable
$ mkdir app; seq 1 50 > app/my.log

$ printf '%s\n' "$HOME/lab/logs/log-rotation/app/*.log {" '    rotate 2' '    compress' '}' > rotate.conf

$ logrotate -f -s state rotate.conf; echo "status $?"
status 0

$ ls app; cat state
my.log.1.gz
logrotate state -- version 2
"/home/learner/lab/logs/log-rotation/app/my.log" 2026-10-29-17:38:47
```

`my.log` is gone, and only `my.log.1.gz` is left: this rule has no `create`, and `/etc/logrotate.conf`'s, which would have made a new `my.log`, is not read when you name a file of rules. The program that writes the log makes it again the next time it opens it. A crontab line, as in *cron*, or a user timer runs it every day: `@daily logrotate -s $HOME/lab/logs/log-rotation/state $HOME/lab/logs/log-rotation/rotate.conf`.

Put the machine back, and leave it:

```console runnable
$ sudo rm -r /etc/logrotate.d/shop /var/log/shop

$ sudo systemctl disable --now logrotate.timer
Removed '/etc/systemd/system/timers.target.wants/logrotate.timer'.

$ exit
logout
```

```mistakes
- **A new rule, and nothing happens on the first run.** logrotate starts counting from the first time it sees a log. `-f` to rotate now.
- **Testing with `-v` and taking it for a dry run.** `-v` rotates; `-d` only says what it would do.
- **`create` for a program that never reopens its file.** It writes to `app.log.1` for ever. `postrotate` with its reload, or `copytruncate`.
- **`copytruncate` for a program that writes without `O_APPEND`.** It keeps writing at its old place, and the file fills with zero bytes. `>>`, or a reopen.
- **No `missingok` for a log that may not exist yet.** The run fails, and `logrotate.service` with it.
- **`chmod 777` on a log folder to make an error go away.** logrotate refuses it all the more. `su` with the folder's group.
- **`logrotate -d /etc/logrotate.d/app` and expecting the defaults.** A single file leaves out `/etc/logrotate.conf`'s `create`, `su` and the rest. `-d /etc/logrotate.conf` reads them all.
```

```quiz
id: lr-first
question: "A new rule in `/etc/logrotate.d/app` says `daily`, and the next morning `app.log` has not been rotated. What is the likeliest reason?"
options:
  - text: "logrotate saw the log for the first time on that run, and recorded it as rotated then"
    correct: true
  - "`daily` rotates once a week"
  - "A new rule needs a restart of logrotate"
  - "logrotate reads `/etc/logrotate.d` only at boot"
explanation: "The state file, `/var/lib/logrotate/status`, holds the last rotation of each log. A log missing from it gets the time of that run, and is due a day later. `logrotate -f` rotates it now."
```

```quiz
id: lr-open
question: "After rotation, `app.log` stays empty and `app.log.1` keeps growing. Why?"
options:
  - text: "The program has the file open, and its file descriptor follows the file under its new name"
    correct: true
  - "logrotate copied the log the wrong way round"
  - "`delaycompress` writes to `.1`"
  - "The new `app.log` has the wrong mode"
explanation: "A rename does not change an open file. The program must open `app.log` again, which a `postrotate` reload or restart makes it do, or the rule uses `copytruncate` and leaves it the same file."
```

```quiz
id: lr-copy
question: "What does `copytruncate` give up?"
options:
  - text: "The lines written between the copy and the truncate"
    correct: true
  - "Compression of the old files"
  - "The new file's mode"
  - "Nothing: it is always the better choice"
explanation: "logrotate copies the log, then empties it. Lines that arrive in between are in neither file. It also needs a program that appends: one that writes at its own offset leaves zero bytes before its next line."
```

```quiz
id: lr-delay
question: "Why does Ubuntu's rule for rsyslog's files use `delaycompress` with `compress`?"
options:
  - text: "rsyslogd may write to the newest old file until it reopens its files, and that file stays easy to read"
    correct: true
  - "gzip cannot compress a file in `/var/log`"
  - "It compresses twice, for a smaller file"
  - "`compress` alone deletes the old files"
explanation: "`delaycompress` leaves `.1` as it is until the next rotation. A program that writes a last line to it after the rename does not write into a compressed file, and yesterday's log needs no `zcat`."
```

```quiz
id: lr-insecure
question: "logrotate says `skipping ... because parent directory has insecure permissions`. What is the right fix?"
options:
  - text: "`su USER GROUP` in the rule, with the user and group that own the folder"
    correct: true
  - "`chmod 777` on the folder"
  - "Running logrotate with `-f`"
  - "`missingok` in the rule"
explanation: "A folder a group can write in lets its members plant links for root to follow. `su` makes logrotate work there with that group's rights only, and nothing more."
```

```quiz
id: lr-test
question: "Which command shows what a rule would do, without rotating anything?"
options:
  - text: "`logrotate -d /etc/logrotate.d/app`"
    correct: true
  - "`logrotate -v /etc/logrotate.d/app`"
  - "`logrotate -f /etc/logrotate.d/app`"
  - "`logrotate -s /dev/null /etc/logrotate.d/app`"
explanation: "`-d` is debug mode: it reads, decides and prints, and changes nothing, the state file included. `-v` and `-f` do the rotation."
```

```task
id: lr-rule
title: A rule for the inventory
goal: |
  The inventory program writes logs in `/var/log/inventory`, all named `*.log`. On the lab machine, write the rule `/etc/logrotate.d/inventory` for them: rotate weekly, keep 8 old files, compress them but not the newest of them, no error when there is no log, leave an empty log alone, and make each new log with mode `0640`, owner `root` and group `adm`.
setup: |
  lab stop
  lab run 'mkdir -p /var/log/inventory && seq 1 100 > /var/log/inventory/stock.log' > /dev/null 2>&1
hints:
  - '`weekly`, `rotate 8`, `compress` and `delaycompress`.'
  - '`missingok`, `notifempty`, and `create 0640 root adm`.'
  - '`sudo logrotate -d /etc/logrotate.d/inventory` shows the rule as logrotate reads it.'
checks:
  - name: logrotate reads the rule as weekly, 8 old files and no empty logs
    run: |
      lab run 'logrotate -d /etc/logrotate.d/inventory 2>&1 | grep -o "rotating pattern: .*"'
    expect: "rotating pattern: /var/log/inventory/*.log weekly empty log files are not rotated, (8 rotations), old logs are removed"
  - name: ten rotations of a copy keep 8 old files, the newest plain, and make new logs 0640 root adm
    run: |
      lab run 'rm -rf /tmp/lr; mkdir -p /tmp/lr; sed "s#/var/log/inventory/#/tmp/lr/#g" /etc/logrotate.d/inventory > /tmp/lr.conf; for i in 1 2 3 4 5 6 7 8 9 10; do echo "line $i" > /tmp/lr/app.log; logrotate -f -s /tmp/lr.state /tmp/lr.conf; done; ls /tmp/lr | sort -V | tr "\n" " "; echo; stat -c "%a %U %G" /tmp/lr/app.log'
    expect: |
      app.log app.log.1 app.log.2.gz app.log.3.gz app.log.4.gz app.log.5.gz app.log.6.gz app.log.7.gz app.log.8.gz
      640 root adm
  - name: no log is no error
    run: |
      lab run 'rm -rf /tmp/lr/*; logrotate -f -s /tmp/lr.state /tmp/lr.conf 2>&1; echo "status $?"'
    expect: status 0
solution: |
  lab run "printf '%s\n' '/var/log/inventory/*.log {' '    weekly' '    rotate 8' '    compress' '    delaycompress' '    missingok' '    notifempty' '    create 0640 root adm' '}' > /etc/logrotate.d/inventory"
```

```task
id: lr-meter
title: The meter keeps its file
goal: |
  On the lab machine, the service `meterd` writes a reading every half second to `/var/log/meter/meter.log`, and never opens the file again. Since `/etc/logrotate.d/meter` was added, `meter.log` stays empty after each rotation. Change the rule so that after a rotation `meter.log` grows again, and the rotated file has the readings from before; `meterd` must still be running.
setup: |
  lab stop
  lab run 'mkdir -p /var/log/meter; printf "%s\n" "[Unit]" "Description=Meter reader" "" "[Service]" "ExecStart=/bin/sh -c \"exec >>/var/log/meter/meter.log; i=0; while sleep 0.5; do i=\$\$((i+1)); echo reading \$\$i; done\"" > /etc/systemd/system/meterd.service; systemctl daemon-reload; systemctl start meterd; printf "%s\n" "/var/log/meter/*.log {" "    daily" "    rotate 3" "    missingok" "    create 0640 root adm" "}" > /etc/logrotate.d/meter' > /dev/null 2>&1
hints:
  - '`sudo ls -l /proc/$(systemctl show -p MainPID --value meterd)/fd` shows which file meterd writes to after a rotation.'
  - 'meterd has no signal to reopen its file: a `postrotate` that restarts it, or `copytruncate` in place of `create`. A test rotation before the fix leaves it writing to an old file: `sudo systemctl restart meterd` once.'
  - '`sudo logrotate -f /etc/logrotate.d/meter`, then `ls -l /var/log/meter` twice, a few seconds apart.'
checks:
  - name: meterd is running
    run: |
      lab run 'systemctl is-active meterd'
    expect: active
  - name: after a rotation, meter.log grows and meter.log.1 has the readings
    run: |
      lab run 'systemctl restart meterd; sleep 1.5; logrotate -f /etc/logrotate.d/meter; a=$(stat -c %s /var/log/meter/meter.log); sleep 2; b=$(stat -c %s /var/log/meter/meter.log); if [ "$b" -gt "$a" ]; then echo "meter.log grows"; else echo "meter.log stays at $b bytes"; fi; if grep -q reading /var/log/meter/meter.log.1 2>/dev/null; then echo "meter.log.1 has readings"; else echo "meter.log.1 has none"; fi'
    expect: |
      meter.log grows
      meter.log.1 has readings
solution: |
  lab run "sed -i 's/create 0640 root adm/copytruncate/' /etc/logrotate.d/meter"
```

```task
id: lr-su
title: The shared folder
goal: |
  On the lab machine, the shop's team, the group `shop`, may write in `/var/log/shopapp`, and logrotate skips its logs with an error. Make `sudo logrotate -f /etc/logrotate.d/shopapp` rotate them with status 0, and leave the folder's owner, group and mode as they are.
setup: |
  lab stop
  lab run 'groupadd -f shop; mkdir -p /var/log/shopapp; chgrp shop /var/log/shopapp; chmod 0775 /var/log/shopapp; seq 1 20 > /var/log/shopapp/app.log; printf "%s\n" "/var/log/shopapp/*.log {" "    daily" "    rotate 3" "    missingok" "    create 0664 root shop" "}" > /etc/logrotate.d/shopapp' > /dev/null 2>&1
hints:
  - '`sudo logrotate -f /etc/logrotate.d/shopapp` prints the error, and the directive it wants.'
  - 'The folder belongs to root and the group `shop`: those are the user and group to rotate as.'
  - '`su root shop` in the rule.'
checks:
  - name: the folder is still root, shop and 775
    run: |
      lab run 'stat -c "%U %G %a" /var/log/shopapp'
    expect: root shop 775
  - name: logrotate rotates the folder's logs with status 0
    run: |
      lab run 'echo check >> /var/log/shopapp/app.log; rm -f /var/log/shopapp/app.log.1; logrotate -f /etc/logrotate.d/shopapp 2>&1; echo "status $?"; if grep -q check /var/log/shopapp/app.log.1 2>/dev/null; then echo "rotated"; else echo "not rotated"; fi'
    expect: |
      status 0
      rotated
solution: |
  lab run "sed -i 's/^    daily$/    daily\n    su root shop/' /etc/logrotate.d/shopapp"
```
