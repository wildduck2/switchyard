---
id: auditing-with-auditd
title: Auditing with auditd
summary: "The kernel's audit system records what happened on a machine, from inside the kernel: which files were opened or changed, which system calls ran, who logged in, and under which login it all happened, even after `sudo`. Read its log with `ausearch` and `aureport`, watch files and system calls with `auditctl`, keep rules across boots in `/etc/audit/rules.d`, lock them, and set how `auditd` keeps its log."
minutes: 50
objectives:
  - Say what the audit system records that logs don't, and what the `auid` of an event is
  - Read `/var/log/audit/audit.log`, and search it with `ausearch` by type, key, user, time and result
  - Watch files with `auditctl -w` and system calls with `auditctl -a`, and tag them with keys
  - Summarise the log with `aureport`
  - Keep rules across boots with `/etc/audit/rules.d` and `augenrules`, and lock them with `-e 2`
  - Set the log's size, rotation and full-disk behaviour in `auditd.conf`
sources:
  - title: "auditctl(8)"
    url: https://man7.org/linux/man-pages/man8/auditctl.8.html
  - title: "audit.rules(7)"
    url: https://man7.org/linux/man-pages/man7/audit.rules.7.html
  - title: "ausearch(8)"
    url: https://man7.org/linux/man-pages/man8/ausearch.8.html
  - title: "aureport(8)"
    url: https://man7.org/linux/man-pages/man8/aureport.8.html
  - title: "auditd.conf(5)"
    url: https://man7.org/linux/man-pages/man5/auditd.conf.5.html
  - title: "augenrules(8)"
    url: https://man7.org/linux/man-pages/man8/augenrules.8.html
resources:
  - title: "The Linux audit project"
    url: https://github.com/linux-audit/audit-userspace
    kind: reference
    note: "The userspace tools' source, with sample rule sets for common standards in rules/."
  - title: "Red Hat: Auditing the system"
    url: https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/security_hardening/auditing-the-system_security-hardening
    kind: guide
    note: "The same tools, with every record type and field explained."
---

## What the kernel saw

A log holds what a program chose to write. A program that was never written to log a thing, or an intruder who edits the log, leaves no trace there. The kernel's **audit system** records events from inside the kernel instead: a file opened, a system call made, a login, an account changed, a security module's refusal. A daemon, **`auditd`**, writes them to its own log, where a program can't add to them. Security standards such as PCI DSS ask for it, and a few rules answer questions no log can, such as who changed this file and how.

Audit is one setting for the whole kernel, which in a container would reach every other container, so this lesson runs in the virtual machine. The image has the `auditd` package:

```console runnable
$ vm

$ systemctl is-active auditd
active

$ sudo auditctl -s
enabled 1
failure 1
pid 481
rate_limit 0
backlog_limit 8192
lost 0
backlog 0
backlog_wait_time 60000
backlog_wait_time_actual 0
loginuid_immutable 0 unlocked
```

`auditctl` talks to the kernel's side, and `-s` is its status:

- **`enabled`**: 1 is on, 0 off, and 2 is on and locked, which comes at the end.
- **`failure`**: what the kernel does if it can't record an event, for instance because the queue is full: 0 nothing, 1 a kernel message, 2 halt the machine, for systems where an unrecorded event is worse than a stop.
- **`backlog_limit`**: how many records the kernel holds for `auditd`; **`lost`** counts those dropped. A `lost` that grows means the rules record more than the system can write.
- **`pid`**: the `auditd` that receives them.

## The log

```console runnable
$ sudo ls -l /var/log/audit
total 232
-rw-r----- 1 root adm 232241 Nov 10 21:14 audit.log

$ sudo tail -n 1 /var/log/audit/audit.log
type=USER_START msg=audit(1794345299.852:288): pid=1297 uid=1000 auid=1000 ses=4 subj=unconfined msg='op=PAM:session_open grantors=pam_limits,pam_env,pam_env,pam_permit,pam_umask,pam_unix acct="root" exe="/usr/lib/cargo/bin/sudo" hostname=vm addr=? terminal=/dev/pts/0 res=success'UID="learner" AUID="learner"
```

Every line is one **record**: its `type`, then `msg=audit(TIME:SERIAL)`, the time in seconds since 1970 and a serial number, then `name=value` fields. One **event** is several records with the same time and serial. This one is `sudo` opening a PAM session for the `tail` itself, the last thing written before `tail` read the file. Ubuntu's `sudo` is **sudo-rs**, a rewrite in Rust, installed as `/usr/lib/cargo/bin/sudo`. Two fields matter in nearly every record:

- **`uid`**: who the process is running as. It's still `learner` here: `sudo` runs as root through setuid, but its real user stays the caller's until it starts the command.
- **`auid`**: the **audit user ID**, or **login UID**: who logged in to start the session. It is set at login, by `pam_loginuid`, and `sudo`, `su` and `setuid` programs don't change it. That's the point of it: a root process still says which person it came from. `ses` is the login session's number. A process started by the system, not a login, has `auid` unset, 4294967295.

The fields after `res=success` are the same IDs as names, which `auditd` adds when it writes the line, since a later reader may not have the same accounts. Reading raw lines is slow; **`ausearch`** finds events, and `-i` interprets them, turning numbers into names and times into dates:

```console runnable
$ sudo ausearch -m USER_LOGIN -i | tail -n 1
type=USER_LOGIN msg=audit(11/10/26 21:14:56.781:277) : pid=1170 uid=root auid=learner ses=4 subj=unconfined msg='op=login id=learner exe=/usr/lib/openssh/sshd-session hostname=10.0.2.2 addr=10.0.2.2 terminal=/dev/pts/0 res=success'
```

`-m` picks a record type. `vm` logs in over SSH, from 10.0.2.2, which is the node as QEMU's network shows it to the machine. The most used `ausearch` options:

| Option | Finds |
| --- | --- |
| `-m TYPE` | Records of a type, such as `USER_LOGIN`, `USER_AUTH`, `SYSCALL`, `AVC` |
| `-k KEY` | Events a rule tagged with this key |
| `-ua USER` | Events where `uid`, `euid` or `auid` is this user |
| `-ts START`, `-te END` | Events in a time range: a date and time, or `recent` (10 minutes), `today`, `yesterday`, `this-week` |
| `--success no` | Events that failed |
| `-p PID`, `-x PROGRAM`, `-f FILE` | Events for a process, an executable, a file name |
| `-i` | Interprets fields: names for numbers, dates for times |
| `--input-logs` | Reads the log files even when standard input is a pipe |

The last one matters in scripts. When its standard input is a pipe, `ausearch` searches what comes down the pipe instead of the log, and `aureport` does the same. Under `vm run`, or from `cron`, that pipe is empty, and both quietly find nothing.

## Watching a file

Out of the box the kernel has no rules, and records only what programs send it, such as logins and `sudo`:

```console runnable
$ sudo auditctl -l
No rules
```

A **watch** records every access of a kind to a file or a directory tree. Watch `/etc/hosts` for writes and attribute changes:

```console runnable
$ sudo auditctl -w /etc/hosts -p wa -k hosts-file
Old style watch rules are slower

$ sudo auditctl -l
-w /etc/hosts -p wa -k hosts-file
```

- **`-w PATH`**: the file, or a directory and everything under it.
- **`-p`**: which accesses: `r` read, `w` write, `x` execute, `a` attribute change, such as `chmod` or `chown`.
- **`-k KEY`**: a word stored with every event the rule records, to find them by. Keys are how a rule set stays searchable.

`Old style watch rules are slower` is `auditctl` warning about the cost of a watch: the kernel checks it on every system call the machine makes. The system call rules further down can name the calls to check, which costs less.

Change the file, then search by its key:

```console runnable
$ echo '10.0.2.50 db' | sudo tee -a /etc/hosts
10.0.2.50 db

$ sudo ausearch -k hosts-file -i
----
type=PROCTITLE msg=audit(11/10/26 21:15:01.383:301) : proctitle=auditctl -w /etc/hosts -p wa -k hosts-file
type=SYSCALL msg=audit(11/10/26 21:15:01.383:301) : arch=x86_64 syscall=sendto success=yes exit=1076 a0=0x4 a1=0x7fff28ffcef0 a2=0x434 a3=0x0 items=0 ppid=1340 pid=1341 auid=learner uid=root gid=root euid=root suid=root fsuid=root egid=root sgid=root fsgid=root tty=pts1 ses=4 comm=auditctl exe=/usr/sbin/auditctl subj=unconfined key=(null)
type=CONFIG_CHANGE msg=audit(11/10/26 21:15:01.383:301) : auid=learner ses=4 subj=unconfined op=add_rule key=hosts-file list=exit res=yes
----
type=PROCTITLE msg=audit(11/10/26 21:15:02.285:310) : proctitle=tee -a /etc/hosts
type=PATH msg=audit(11/10/26 21:15:02.285:310) : item=0 name=/etc/hosts inode=110 dev=fd:01 mode=file,644 ouid=root ogid=root rdev=00:00 nametype=NORMAL cap_fp=none cap_fi=none cap_fe=0 cap_fver=0 cap_frootid=0
type=CWD msg=audit(11/10/26 21:15:02.285:310) : cwd=/home/learner
type=SYSCALL msg=audit(11/10/26 21:15:02.285:310) : arch=x86_64 syscall=openat success=yes exit=3 a0=AT_FDCWD a1=0x7fff498bfac0 a2=O_WRONLY|O_CREAT|O_APPEND|O_CLOEXEC a3=0x1b6 items=1 ppid=1369 pid=1370 auid=learner uid=root gid=root euid=root suid=root fsuid=root egid=root sgid=root fsgid=root tty=pts1 ses=4 comm=tee exe=/usr/lib/cargo/bin/coreutils/tee subj=unconfined key=hosts-file
```

Two events. The first is the rule being added, `auditctl` sending it to the kernel, and the `CONFIG_CHANGE` record says so: changes to the rules are audited too. The second is the write, as four records, which read from the bottom up:

- **`SYSCALL`**: the system call, `openat` with `O_WRONLY|O_CREAT|O_APPEND`, which worked (`success=yes`, and `exit=3` is the file descriptor). Who: `uid=root`, but `auid=learner`, from session 4. The terminal is `pts1`, not the session's `pts0`, because `sudo` runs its command in a new pseudo-terminal of its own; the `cat` further down, run without `sudo`, is on `pts0`. What: `comm` is the command's name, `exe` its program, which is in `/usr/lib/cargo/bin/coreutils` because Ubuntu's `tee`, like most of its basic commands, comes from the Rust rewrite of coreutils.
- **`CWD`**: the directory it ran in.
- **`PATH`**: one record per path the call touched, here the file, with its inode, mode and owner. A call that makes a new file has a second, for the directory it goes in.
- **`PROCTITLE`**: the whole command line.

Watches record failures as well, and an attempt is often what you want to know about. Watch `/etc/shadow` for reads, and try to read it without `sudo`:

```console runnable
$ sudo auditctl -w /etc/shadow -p r -k shadow-read
Old style watch rules are slower

$ cat /etc/shadow
cat: /etc/shadow: Permission denied

$ sudo ausearch -k shadow-read --success no -i | grep SYSCALL
type=SYSCALL msg=audit(11/10/26 21:15:03.477:321) : arch=x86_64 syscall=openat success=no exit=EACCES(Permission denied) a0=AT_FDCWD a1=0x7fff07f7cbb0 a2=O_RDONLY|O_CLOEXEC a3=0x0 items=1 ppid=1227 pid=1407 auid=learner uid=learner gid=learner euid=learner suid=learner fsuid=learner egid=learner sgid=learner fsgid=learner tty=pts0 ses=4 comm=cat exe=/usr/lib/cargo/bin/coreutils/cat subj=unconfined key=shadow-read
```

`--format text` turns events into sentences, which is the quickest way to read many of them:

```console runnable
$ sudo ausearch -k hosts-file --format text
At 21:15:01 11/10/26 learner, acting as root, successfully add_rule hosts-file using /usr/sbin/auditctl
At 21:15:02 11/10/26 learner, acting as root, successfully opened-file /etc/hosts using /usr/lib/cargo/bin/coreutils/tee

$ sudo ausearch -k shadow-read --format text
At 21:15:03 11/10/26 learner, acting as root, successfully add_rule shadow-read using /usr/sbin/auditctl
At 21:15:03 11/10/26 learner unsuccessfully opened-file /etc/shadow using /usr/lib/cargo/bin/coreutils/cat
At 21:15:03 11/10/26 learner, acting as root, successfully opened-file /etc/shadow using /usr/sbin/unix_chkpwd
At 21:15:04 11/10/26 learner, acting as root, successfully opened-file /etc/shadow using /usr/sbin/unix_chkpwd
At 21:15:04 11/10/26 learner, acting as root, successfully opened-file /etc/shadow using /usr/sbin/unix_chkpwd
```

"learner, acting as root" is the `auid` and the `uid` together. The `unix_chkpwd` lines are `sudo`'s: before each command, PAM's `pam_unix` checks that the account hasn't expired, and the small program it runs to do that reads `/etc/shadow`. Every `sudo` since the watch went in is there.

## Watching system calls

A watch is about one path. A **system call rule** records a system call wherever it happens, filtered by fields. Record every file deletion by a person, whichever file it is:

```console runnable
$ sudo auditctl -a always,exit -F arch=b64 -S unlink,unlinkat,rename,renameat,renameat2 -F 'auid>=1000' -F 'auid!=unset' -k delete

$ touch notes.txt; rm notes.txt

$ sudo ausearch -k delete --format text | tail -n 1
At 21:15:05 11/10/26 learner successfully deleted /home/learner/notes.txt using /usr/bin/gnurm
```

The program can turn out to be `gnurm`. `rm` is one of the few basic commands this Ubuntu still takes from GNU's coreutils, and `/usr/bin/rm` is a link to it; audit names the file that really ran.

- **`-a always,exit`**: add the rule to the **`exit`** list, checked as each system call returns, when its result is known, and `always` record a match (`never` is for exceptions, which go first). The other lists are `user` and `exclude`, for filtering messages from programs and dropping record types.
- **`-F arch=b64`**: system call numbers differ between 64-bit and 32-bit calls, and a 64-bit machine runs both. A complete rule set has each rule twice, for `b64` and `b32`, or a 32-bit program gets past it.
- **`-S`**: the system calls, by name. `rm` uses `unlinkat`, and `mv` uses a `rename`; one name missing is a way round.
- **`-F auid>=1000 -F auid!=unset`**: only events from a person who logged in: Ubuntu's accounts for people start at 1000, and a daemon's events have `auid` unset. Without them, every temporary file every service deletes is recorded. The quotes are for the shell, which would take `>` for a redirection.

Other `-F` fields include `uid`, `euid`, `success`, `exit`, `path`, `dir`, `perm` and `key`. A watch is in fact a system call rule in short form: `-w /etc/hosts -p wa` is `-a always,exit -F path=/etc/hosts -F perm=wa`.

Each rule is checked against every system call, so a rule set costs time on every call the machine makes; rules without an `-S` are the expensive kind. `auditctl -d` deletes a rule, given the same words, and `-D` deletes them all:

```console runnable
$ sudo auditctl -D
No rules
```

## Reports

**`aureport`** counts events by kind, which is where an audit starts: how many logins, how many failures, which keys.

```console runnable
$ sudo aureport --summary | head -n 18

Summary Report
======================
Range of time in logs: 11/10/26 11:01:41.113 - 11/10/26 21:15:07.188
Selected time for report: 11/10/26 11:01:41 - 11/10/26 21:15:07.188
Number of changes in configuration: 13
Number of changes to accounts, groups, or roles: 3
Number of logins: 1
Number of failed logins: 0
Number of authentications: 0
Number of failed authentications: 0
Number of users: 3
Number of terminals: 8
Number of host names: 3
Number of executables: 17
Number of commands: 13
Number of files: 8
Number of AVC's: 173

$ sudo aureport -k

Key Report
===============================================
# date time key success exe auid event
===============================================
1. 11/10/26 21:15:01 hosts-file yes /usr/sbin/auditctl 1000 301
2. 11/10/26 21:15:02 hosts-file yes /usr/lib/cargo/bin/coreutils/tee 1000 310
3. 11/10/26 21:15:03 shadow-read yes /usr/sbin/auditctl 1000 319
4. 11/10/26 21:15:03 shadow-read no /usr/lib/cargo/bin/coreutils/cat 1000 321
5. 11/10/26 21:15:03 shadow-read yes /usr/sbin/unix_chkpwd 1000 324
6. 11/10/26 21:15:04 shadow-read yes /usr/sbin/unix_chkpwd 1000 329
7. 11/10/26 21:15:04 shadow-read yes /usr/sbin/unix_chkpwd 1000 334
8. 11/10/26 21:15:05 shadow-read yes /usr/sbin/unix_chkpwd 1000 339
9. 11/10/26 21:15:05 delete yes /usr/sbin/auditctl 1000 343
10. 11/10/26 21:15:05 delete yes /usr/bin/python3.14 1000 345
11. 11/10/26 21:15:05 delete yes /usr/bin/gnurm 1000 346
12. 11/10/26 21:15:06 shadow-read yes /usr/sbin/unix_chkpwd 1000 347
13. 11/10/26 21:15:06 shadow-read yes /usr/sbin/unix_chkpwd 1000 352
14. 11/10/26 21:15:06 hosts-file yes /usr/sbin/auditctl 1000 356
15. 11/10/26 21:15:06 shadow-read yes /usr/sbin/auditctl 1000 357
16. 11/10/26 21:15:06 delete yes /usr/sbin/auditctl 1000 358
```

The range starts before this boot: the log came with the machine's image, from when it was built. The `AVC`s are AppArmor's, which has a lesson of its own: it logs each profile it loads at boot as an `AVC` record with `apparmor="STATUS"`, and each refusal with `apparmor="DENIED"`. "No authentications" because `vm` logs in with a key and the learner's `sudo` needs no password, so no password was ever checked. Each report has a letter: `-l` logins, `-au` authentications, `-m` account changes, `-x` executables, `-f` files, `-u` users, `-k` keys; `--failed` and `--success` filter them, `-ts` and `-te` take a time range like `ausearch`, and `-i` interprets. The `auid` column is a number, as nothing interpreted it, and the last column is the event's serial, for `ausearch -a SERIAL -i` to show it whole. Entry 10 is nobody's typing: at the SSH login, the message of the day started Ubuntu's check for a new release in the background, `check-new-release`, a Python program. It runs as root, and as the login started it, with `learner`'s `auid`; it replaces APT's cache files by renaming a new copy over each, which the rule records.

## Rules that survive a reboot

`auditctl` changes the running kernel only, and the rules are gone at the next boot. Permanent ones go in files in **`/etc/audit/rules.d`**, one rule per line, in `auditctl`'s words. `/etc/audit` is root's alone, mode 750, so even listing it takes `sudo`:

```console runnable
$ sudo ls /etc/audit/rules.d
audit.rules

$ sudo grep -v '^#' /etc/audit/rules.d/audit.rules | grep .
-D
-b 8192
--backlog_wait_time 60000
-f 1
```

Ubuntu's file deletes any rules (`-D`), sets the backlog and how long to wait for room in it, and sets `failure` to 1. Add a file of your own:

```console runnable
$ printf '%s\n' '-w /etc/hosts -p wa -k hosts-file' '-w /etc/shadow -p r -k shadow-read' | sudo tee /etc/audit/rules.d/50-site.rules
-w /etc/hosts -p wa -k hosts-file
-w /etc/shadow -p r -k shadow-read

$ sudo augenrules --check
/usr/sbin/augenrules: Rules have changed and should be updated

$ sudo augenrules --load
No rules
enabled 1
failure 1
pid 481
rate_limit 0
backlog_limit 8192
lost 0
backlog 0
backlog_wait_time 60000
backlog_wait_time_actual 0
enabled 1
failure 1
pid 481
rate_limit 0
backlog_limit 8192
lost 0
backlog 4
backlog_wait_time 60000
backlog_wait_time_actual 0
Old style watch rules are slower
enabled 1
failure 1
pid 481
rate_limit 0
backlog_limit 8192
lost 0
backlog 0
backlog_wait_time 60000
backlog_wait_time_actual 0

$ sudo auditctl -l
-w /etc/hosts -p wa -k hosts-file
-w /etc/shadow -p r -k shadow-read
```

**`augenrules`** joins every `.rules` file in `rules.d`, in the order of their names, into **`/etc/audit/audit.rules`**, and `--load` loads that with `auditctl -R`; "No rules" is the `-D` at the top, each status after it is `auditctl` answering one of the three settings, `-b`, `--backlog_wait_time` and `-f`, and the warning is the watches again. At boot, `augenrules --load` runs as `auditd` starts, which is how the rules come back. Numbering the files orders them: `10-` for settings, `50-` for rules, `99-` for what must come last. Don't edit `audit.rules` itself, as the next `augenrules` overwrites it. Some systems load `audit.rules` directly with `auditctl -R`, and then that's the file to edit.

## Locking the rules

An intruder with root can delete the rules with `auditctl -D`, and the deletion is recorded, but nothing after it is. **`-e 2`** locks the configuration until the next reboot: no rule added or deleted, and auditing can't be turned off. It goes last, so it gets a file that sorts last:

```console runnable
$ echo '-e 2' | sudo tee /etc/audit/rules.d/99-finalize.rules
-e 2

$ sudo augenrules --load > /dev/null
Old style watch rules are slower

$ sudo auditctl -s | head -n 1
enabled 2

$ sudo auditctl -D
Error deleting rule (Operation not permitted)
There was an error while processing parameters
```

Changing the rules now needs a reboot. That is the trade: the rules can't be taken away, and they can't be fixed either, so a mistake in them stays until the machine restarts.

## How auditd keeps its log

`auditd`'s own settings are in **`/etc/audit/auditd.conf`**:

```console runnable
$ sudo grep -E '^(log_file|log_group|log_format|max_log_file|num_logs|max_log_file_action|space_left|space_left_action|admin_space_left|admin_space_left_action|disk_full_action) ' /etc/audit/auditd.conf
log_file = /var/log/audit/audit.log
log_group = adm
log_format = ENRICHED
max_log_file = 8
num_logs = 5
max_log_file_action = ROTATE
space_left = 75
space_left_action = SYSLOG
admin_space_left = 50
admin_space_left_action = SUSPEND
disk_full_action = SUSPEND
```

- **`log_group`**: the group that can read the log; on Ubuntu `adm`.
- **`log_format`**: `ENRICHED` adds the names after each line, `RAW` doesn't.
- **`max_log_file`** and **`max_log_file_action`**: at 8 MB, `ROTATE` renames `audit.log` to `audit.log.1` and so on, keeping **`num_logs`** files. `KEEP_LOGS` rotates without ever deleting, and `IGNORE`, `SYSLOG`, `SUSPEND` and `HALT` are the other choices.
- **`space_left`** and **`admin_space_left`**: free megabytes on the log's filesystem at which `auditd` acts, first with a warning to syslog, then by suspending: it stops writing, and events are lost. **`disk_full_action`** is for no space at all. A system that must not run unaudited sets these to `SINGLE` or `HALT`.

`logrotate` isn't used for this log: `auditd` rotates it itself.

A stopped `auditd` is the first thing an intruder wants. So the unit that comes with the audit package, which Red Hat's systems use, sets `RefuseManualStop=yes`, and there `systemctl stop auditd` is refused. Ubuntu's unit leaves that out, and the stop works, even with the rules locked:

```console runnable
$ systemctl show -p RefuseManualStop auditd
RefuseManualStop=no

$ sudo systemctl stop auditd

$ sudo auditctl -s | grep -E '^(enabled|pid)'
enabled 2
pid 0

$ sudo systemctl start auditd
```

`enabled` is still 2, so the kernel goes on auditing. But `pid 0` means no daemon is taking the records, so they go to the kernel's own log, at a limited rate, and the audit log gets none of them. `-e 2` locks the rules, not the daemon, so on a machine like this one it's worth checking that `auditd` is running.

Where the unit refuses, `auditctl --signal` sends `auditd` what it understands: `reload` to read `auditd.conf` again, `rotate` to start a new log now, `stop` to stop, which it records as it goes. `service auditd restart` does the same through its old script.

Leave the virtual machine:

```console runnable
$ exit
logout
```

```quiz
id: ad-auid
question: "A record says `uid=root auid=learner`. What happened?"
options:
  - text: "learner logged in, then the process became root, with sudo or su"
    correct: true
  - text: "root logged in as learner"
  - text: "learner and root ran the command together"
  - text: "The file belongs to learner and was opened by root"
explain: "auid is set at login and kept through sudo, su and setuid programs; uid is who the process is now."
```

```quiz
id: ad-unset
question: "Why does a rule have `-F auid>=1000 -F auid!=unset`?"
options:
  - text: "To record only what people who logged in did, leaving out daemons, whose auid is unset"
    correct: true
  - text: "To record only root's actions"
  - text: "To leave out failed calls"
  - text: "To record only 64-bit programs"
explain: "Unset is 4294967295, which is more than 1000, so it has to be excluded by name."
```

```quiz
id: ad-arch
question: "A rule for `unlinkat` has `-F arch=b64` and no `b32` twin. What gets past it?"
options:
  - text: "A 32-bit program deleting files, since 32-bit system calls have other numbers"
    correct: true
  - text: "Nothing: the kernel maps the two"
  - text: "Programs run by root"
  - text: "Deleting a directory"
explain: "A 64-bit kernel runs both, and the rule matches system call numbers for one architecture."
```

```quiz
id: ad-watch-fail
question: "`/etc/shadow` has a watch with `-p r`. What does it record when learner, without sudo, runs `cat /etc/shadow`?"
options:
  - text: "A failed openat, with exit EACCES and auid=learner"
    correct: true
  - text: "Nothing, as the read didn't happen"
  - text: "A successful read"
  - text: "Only a USER_AUTH record"
explain: "Watches record attempts as well as successes; ausearch --success no finds them."
```

```quiz
id: ad-persist
question: "After `auditctl -w /etc/hosts -p wa -k hosts`, the machine reboots. Is the watch there?"
options:
  - text: "No: auditctl changes only the running kernel; put it in /etc/audit/rules.d and run augenrules --load"
    correct: true
  - text: "Yes, auditctl writes it to audit.rules"
  - text: "Yes, if auditd was running"
  - text: "Only if it has a key"
explain: "augenrules builds /etc/audit/audit.rules from rules.d, and auditd's unit loads it at every start."
```

```quiz
id: ad-augenrules
question: "Why not edit `/etc/audit/audit.rules` on a system that uses augenrules?"
options:
  - text: "augenrules regenerates it from rules.d and overwrites the edit"
    correct: true
  - text: "It's read-only"
  - text: "auditd never reads it"
  - text: "Only the kernel may write it"
explain: "Rules go in rules.d files, ordered by their names."
```

```quiz
id: ad-immutable
question: "The rules end with `-e 2`. An administrator finds a mistake in a rule. What do they do?"
options:
  - text: "Fix the file in rules.d and reboot, as the rules can't change until then"
    correct: true
  - text: "Run auditctl -D and load them again"
  - text: "Restart auditd"
  - text: "Run auditctl -e 1"
explain: "-e 2 locks the audit configuration until the next boot, against an intruder and against fixes alike."
```

```quiz
id: ad-diskfull
question: "With `admin_space_left_action = SUSPEND`, what happens when the log's filesystem runs low?"
options:
  - text: "auditd stops writing events, and the machine carries on unaudited"
    correct: true
  - text: "The machine halts"
  - text: "auditd deletes the oldest log"
  - text: "auditd writes to syslog instead"
explain: "A system that must never run unaudited sets SINGLE or HALT; ROTATE and num_logs keep it from filling up in the first place."
```

```quiz
id: ad-key
question: "What is `-k` for in a rule?"
options:
  - text: "It tags every event the rule records with a word, to find them with ausearch -k and aureport -k"
    correct: true
  - text: "It encrypts the events"
  - text: "It names the file to watch"
  - text: "It sets which user the rule is for"
explain: "Keys keep a big rule set searchable."
```

## The commands

| Command | What it does |
| --- | --- |
| `auditctl -s` | The kernel side's status: enabled, failure mode, backlog, lost |
| `auditctl -l`, `-D`, `-d RULE` | Lists, deletes all, deletes one rule |
| `auditctl -w PATH -p rwxa -k KEY` | Watches a file or directory |
| `auditctl -a always,exit -F arch=b64 -S CALLS -F FIELD=VALUE -k KEY` | Records system calls |
| `auditctl -e 2` | Locks the rules until the next boot |
| `ausearch -m TYPE`, `-k KEY`, `-ua USER`, `-ts`, `--success no`, `-i` | Finds and interprets events |
| `ausearch --format text` | Events as sentences |
| `aureport --summary`, `-k`, `-l`, `-au`, `-x`, `--failed` | Counts events by kind |
| `/etc/audit/rules.d/*.rules`, `augenrules --load` | Permanent rules, built into `/etc/audit/audit.rules` |
| `/etc/audit/auditd.conf` | The log's place, size, rotation and full-disk actions |
| `auditctl --signal reload`, `rotate` | Tells auditd to reread its settings, or rotate now |

```mistakes
- **Reading `uid` as the person.** After `sudo` it's root; `auid` is who logged in.
- **Rules for one architecture.** A `b64` rule misses 32-bit programs; write `b32` too.
- **A system call list with a gap.** `rm` uses `unlinkat`, `mv` a `rename`; leave one out and that's the way round.
- **No `auid` filter.** Every daemon's temporary files fill the log, and `lost` climbs.
- **Rules only in `auditctl`.** They're gone at the next boot; put them in `rules.d`.
- **Editing `audit.rules`.** `augenrules` overwrites it.
- **`-e 2` before the rules are right.** Only a reboot undoes a mistake.
- **Trusting `-e 2` to keep auditd running.** It locks the rules, not the daemon. On Ubuntu `systemctl stop auditd` works, and the log goes quiet.
```

## Practice

Run these in the virtual machine. Each setup stops it first, so that the first check boots it. Make the change in a `vm` shell with `sudo`, or from the node with `vm run`, which runs a command as root in the machine.

```task
id: ad-sudoers
title: Who changes sudo's rules
goal: |
  In the virtual machine, record every write to and attribute change of `/etc/sudoers`, and of everything in `/etc/sudoers.d`, with the key `sudoers`. The rules must be loaded now and come back at every boot, from a file in `/etc/audit/rules.d`.

  The check reboots it.
setup: |
  vm stop
hints:
  - 'Two watches: `-w /etc/sudoers -p wa -k sudoers`, and the same for the directory.'
  - 'Put them in a file such as `/etc/audit/rules.d/50-sudoers.rules`, then `augenrules --load`.'
checks:
  - name: after a reboot, a chmod of /etc/sudoers is recorded under the key
    run: |
      vm reboot && vm run 'chmod 0440 /etc/sudoers; ausearch --input-logs -k sudoers -m SYSCALL -i 2>/dev/null | grep -m1 -c "comm=chmod"'
    expect: "1"
    timeout: 300
  - name: so is a new file in /etc/sudoers.d
    run: |
      vm run 'touch /etc/sudoers.d/zz-test; rm /etc/sudoers.d/zz-test; ausearch --input-logs -k sudoers -m SYSCALL -i 2>/dev/null | grep -m1 -c "comm=touch"'
    expect: "1"
    timeout: 300
solution: |
  vm run "printf '%s\n' '-w /etc/sudoers -p wa -k sudoers' '-w /etc/sudoers.d/ -p wa -k sudoers' > /etc/audit/rules.d/50-sudoers.rules && augenrules --load"
```

```task
id: ad-deletions
title: Every deletion a person makes
goal: |
  In the virtual machine, record every file deleted or renamed by someone who logged in, with the key `delete`: the 64-bit `unlink`, `unlinkat`, `rename`, `renameat` and `renameat2` system calls, for login UIDs of 1000 and up, leaving out processes with no login UID. Make it permanent, from a file in `/etc/audit/rules.d`.

  The check reboots it, deletes a file as learner and one from a service.
setup: |
  vm stop
hints:
  - '`-a always,exit -F arch=b64 -S unlink,unlinkat,rename,renameat,renameat2 ...`'
  - '`-F auid>=1000 -F auid!=unset -k delete`'
  - 'A file in `rules.d`, then `augenrules --load`.'
checks:
  - name: after a reboot, learner's deletion is recorded and a service's isn't
    run: |
      vm reboot && vm run 'su learner -c "touch /tmp/from-learner && rm /tmp/from-learner"; systemd-run -q --wait sh -c "touch /tmp/from-service && rm /tmp/from-service"; for f in from-learner from-service; do ausearch --input-logs -k delete -i 2>/dev/null | grep -m1 -c "name=/tmp/$f "; done'
    expect: |
      1
      0
    timeout: 300
solution: |
  vm run 'echo "-a always,exit -F arch=b64 -S unlink,unlinkat,rename,renameat,renameat2 -F auid>=1000 -F auid!=unset -k delete" > /etc/audit/rules.d/50-delete.rules && augenrules --load'
```

```task
id: ad-locked
title: Locked rules and a longer log
goal: |
  In the virtual machine, make the audit rules locked at every boot, so that they can't be changed until the next one, from a file in `/etc/audit/rules.d`. And make `auditd` keep 10 log files of 20 MB each, rotating.

  The check reboots it.
setup: |
  vm stop
hints:
  - '`-e 2`, in a file whose name sorts last, such as `99-finalize.rules`.'
  - '`max_log_file`, `num_logs` and `max_log_file_action` in `/etc/audit/auditd.conf`.'
checks:
  - name: after a reboot the rules are locked
    run: |
      vm reboot && vm run 'auditctl -s | grep "^enabled"; auditctl -D > /dev/null 2>&1 || echo refused'
    expect: |
      enabled 2
      refused
    timeout: 300
  - name: auditd keeps 10 files of 20 MB
    run: |
      vm run 'grep -E "^(max_log_file|num_logs|max_log_file_action) " /etc/audit/auditd.conf'
    expect: |
      max_log_file = 20
      num_logs = 10
      max_log_file_action = ROTATE
    timeout: 300
solution: |
  vm run 'printf "%s\n" "-e 2" > /etc/audit/rules.d/99-finalize.rules'
  vm run 'sed -i -e "s/^max_log_file = .*/max_log_file = 20/" -e "s/^num_logs = .*/num_logs = 10/" /etc/audit/auditd.conf'
```
