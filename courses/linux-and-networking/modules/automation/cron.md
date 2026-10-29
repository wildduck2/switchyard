---
id: cron
title: cron
summary: "Schedule commands with cron, in the lab machine. Write and install a crontab with crontab -e and crontab FILE, read its five time fields and the @ shortcuts, watch cron run a job in the journal, see where crontabs are kept and who may read them, and use the system's own: /etc/crontab, /etc/cron.d, and the cron.hourly, cron.daily, cron.weekly and cron.monthly folders that run-parts runs."
minutes: 55
objectives:
  - Say what the cron daemon does each minute, and start it with `systemctl`
  - List, edit, install and remove your crontab with `crontab -l`, `crontab -e`, `crontab FILE` and `crontab -r`, and check a file with `crontab -n`
  - Read and write the five time fields with `*`, numbers, ranges, lists, steps and names, say when a job with both day fields set runs, and use the `@` shortcuts
  - Watch a job run in the journal, and say where users' crontabs are kept and why you never edit them there
  - Write a system job with its user field in `/etc/crontab` or `/etc/cron.d`, and say why cron skips a file in `/etc/cron.d`
  - Put a script in `/etc/cron.daily` and the other folders, and see what `run-parts` will run with `--test` and `--list`
sources:
  - title: "crontab(1)"
    url: https://manpages.debian.org/unstable/cron/crontab.1.en.html
  - title: "crontab(5)"
    url: https://manpages.debian.org/unstable/cron/crontab.5.en.html
  - title: "cron(8)"
    url: https://manpages.debian.org/unstable/cron/cron.8.en.html
  - title: "run-parts(8)"
    url: https://manpages.debian.org/unstable/debianutils/run-parts.8.en.html
  - title: "LPIC-1 objectives 107.2"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "crontab.guru"
    url: https://crontab.guru/
    kind: tool
    note: "Type the five fields and it says in words when the job runs, and lists the next times. Check a line there before you trust it."
---

## What cron does

**cron** is a daemon: a program that runs in the background, with no terminal. Once a minute it wakes up, reads every crontab, and runs each job whose time is now. A **crontab**, from "cron table", is a file of jobs, one per line: five fields that say when, and then the command.

Every user may have a crontab of their own, which the `crontab` command installs, and the system has its own in `/etc`. The jobs run with nobody watching: no terminal, no prompt, and nobody to read an error. This lesson schedules jobs. The next one shows the world a job runs in, and where its output goes.

## In the lab machine

cron is a service that systemd starts, and the node has no systemd, so this lesson works in the lab machine, where `lab stop` throws every change away. Start it, and start cron in it:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ systemctl is-active cron
inactive

$ sudo systemctl start cron

$ systemctl is-active cron
active
```

Every command below runs in `lab1`, until the last `exit`.

On an installed Ubuntu, cron starts at boot. The lab machine starts with it stopped, so that you see it start: **`systemctl start`** starts a service now, and **`systemctl is-active`** prints its state. [[systemd]] shows services in full.

Make a folder for the lesson. `~/lab` in the lab machine is the same folder as in the node:

```console runnable
$ mkdir -p ~/lab/automation/cron; cd ~/lab/automation/cron
```

## Your crontab

**`crontab -l`** lists your crontab:

```console runnable
$ crontab -l
no crontab for learner
```

You have none yet. **`crontab -e`** opens your crontab in an editor, and installs it when you leave. It starts the editor named in `VISUAL` or `EDITOR`. Neither is set here, so Ubuntu asks you to choose one, once:

```console runnable
$ crontab -e
no crontab for learner - using an empty one
Select an editor.  To change later, run select-editor again.
  1. /bin/nano        <---- easiest
  2. /usr/bin/vim.basic
  3. /usr/bin/nvim

Choose 1-3 [1]: 1
crontab: installing new crontab
```

Type **1** and Enter for nano. nano opens a new crontab that is all comments: lines that start with `#`, which cron skips. Press **M-/** to go to the end, and type this line, with Enter after it:

```text
* * * * * date >> $HOME/lab/automation/cron/ticks.txt
```

Save with **Ctrl+O** and Enter, and leave with **Ctrl+X**. `crontab` checks the file, and installs it: `installing new crontab`. If the file has a mistake, it says so, and asks whether to edit it again.

The five `*` say "every minute of every hour of every day", and the rest of the line is the command: `date`, which prints the time, appended to `ticks.txt`. Look at what you installed:

```console runnable
$ crontab -l
# Edit this file to introduce tasks to be run by cron.
#
# Each task to run has to be defined through a single line
# indicating with different fields when the task will be run
# and what command to run for the task
#
# To define the time you can provide concrete values for
# minute (m), hour (h), day of month (dom), month (mon),
# and day of week (dow) or use '*' in these fields (for 'any').
#
# Notice that tasks will be started based on the cron's system
# daemon's notion of time and timezones.
#
# Output of the crontab jobs (including errors) is sent through
# email to the user the crontab file belongs to (unless redirected).
#
# For example, you can run a backup of all your user accounts
# at 5 a.m every week with:
# 0 5 * * 1 tar -zcf /var/backups/home.tgz /home/
#
# For more information see the manual pages of crontab(5) and cron(8)
#
# m h  dom mon dow   command
* * * * * date >> $HOME/lab/automation/cron/ticks.txt

$ cat ~/.selected_editor
# Generated by /usr/bin/select-editor
SELECTED_EDITOR="/bin/nano"
```

The comments explain the format, and their last line names the six parts of a job: **m**inute, **h**our, **d**ay **o**f **m**onth, **mon**th, **d**ay **o**f **w**eek, and the command. Your choice of editor is kept in `~/.selected_editor`, so `crontab -e` does not ask again. Set `EDITOR` and it wins: `EDITOR=vim crontab -e`.

## Watching a job run

cron runs a job at the start of the minute. This `sleep` waits until a few seconds into the next one: `date +%-S` prints the seconds, and 63 less that is the time to wait:

```console runnable
$ sleep $((63 - $(date +%-S)))

$ cat ticks.txt
Wed Oct 28 18:51:01 UTC 2026
```

There is a line for each minute since you installed the job, each written a second into the minute. cron writes a line to the journal for each job it starts:

```console runnable
$ sudo journalctl -u cron | grep CMD
Oct 28 18:51:01 lab1 CRON[205]: (learner) CMD (date >> $HOME/lab/automation/cron/ticks.txt)
```

- **`CRON[188]`** is the process cron started to run the job, a new one each time.
- **`(learner)`** is whose crontab the job is in, and whom it runs as.
- **`CMD (…)`** is the command as you wrote it. `$HOME` is still there: the shell that runs the job expands it, not cron.

When a job does not run, this is the first place to look. No `CMD` line means cron never started it. A `CMD` line means it started, and the trouble is in the command.

## The five fields

```figure cron-fields
A crontab line, */15 9-17 * * 1-5 ~/bin/report.sh, with each of its six parts labelled. The first field is the minute, 0 to 59, here every 15th: 0, 15, 30 and 45. The second is the hour, 0 to 23, here 9 to 17. The third is the day of the month, 1 to 31, and the fourth the month, 1 to 12 or jan to dec, both * for every one. The fifth is the day of the week, 0 to 7 with 0 and 7 both Sunday, or sun to sat, here 1-5, Monday to Friday. The rest of the line is the command, which /bin/sh runs. With both day fields set, a day that matches either one runs the job. Below the line, the world the job runs in: the user whose crontab it is, or the user field in /etc/crontab and /etc/cron.d; the user's home folder as the current folder; SHELL=/bin/sh, and HOME and LOGNAME from the account; the PATH from /etc/environment, not your terminal's; no terminal; and its output mailed to the user, or to MAILTO.
```

A job runs when the minute, the hour and the month match the time now, and the day matches too. The five fields are:

| Field | Values |
|---|---|
| minute | 0 to 59 |
| hour | 0 to 23 |
| day of month | 1 to 31 |
| month | 1 to 12, or `jan` to `dec` |
| day of week | 0 to 7, where 0 and 7 are both Sunday, or `sun` to `sat` |

Each field is written as one of these:

- **`*`**, every value.
- **A number**, `30`.
- **A range**, `9-17`, which includes both ends: 9, 10, … 17.
- **A list**, `1,15`, of numbers or ranges: `0-4,8-12`.
- **A step**, `/N` after a range or a `*`: every Nth value of the range, starting from its first. `*/15` in the minute field is 0, 15, 30 and 45, and `9-17/2` in the hour field is 9, 11, 13, 15 and 17.
- **A name**, in the month and day of week fields: the first three letters, in any case, `mon` or `Jan`.

Some lines, and when they run:

| Line | Runs |
|---|---|
| `30 6 * * *` | at 06:30, every day |
| `0 */2 * * *` | on the hour, every two hours: 00:00, 02:00, … 22:00 |
| `*/15 9-17 * * 1-5` | every 15 minutes from 09:00 to 17:45, Monday to Friday |
| `0 9 * * mon,wed,fri` | at 09:00 on Mondays, Wednesdays and Fridays |
| `0 0 1 * *` | at midnight on the first of each month |
| `0 0 1 1 *` | at midnight on 1 January |
| `0 0 13 * 5` | at midnight on the 13th, **and** on every Friday |

The last line is the trap. When both day fields are set, a day that matches **either** of them runs the job, so it is not "Friday the 13th". A field that starts with `*`, such as `*/2`, counts as not set for this rule: `0 0 */2 * sun` runs on Sundays that fall on an odd date only.

`*/15` is not "15 minutes from when I installed it". It is 0, 15, 30 and 45, whenever you install it. And `0 */7 * * *` runs at 00:00, 07:00, 14:00 and 21:00, and then at 00:00 again three hours later, since the step starts over each day.

Instead of the five fields, a line may start with one of these words:

| Word | Same as |
|---|---|
| `@reboot` | once, when cron starts |
| `@hourly` | `0 * * * *` |
| `@daily`, `@midnight` | `0 0 * * *` |
| `@weekly` | `0 0 * * 0` |
| `@monthly` | `0 0 1 * *` |
| `@yearly`, `@annually` | `0 0 1 1 *` |

`@reboot` means when cron starts at boot. Ubuntu's cron leaves a mark in `/run`, which is empty at each boot, so that a restart does not run the `@reboot` jobs again. The journal says so:

```console runnable
$ sudo systemctl restart cron

$ sudo journalctl -u cron | grep -i reboot
Oct 28 18:50:33 lab1 cron[115]: (CRON) INFO (Running @reboot jobs)
Oct 28 18:51:04 lab1 cron[246]: (CRON) INFO (Skipping @reboot jobs -- not system startup)
```

The first start, a few minutes ago, ran them. The restart skipped them.

### Checking a line

**`crontab -n FILE`** checks a file and installs nothing. Try three files of one line each:

```console runnable
$ echo '*/15 9-17 * * mon-fri echo work' > work.txt

$ crontab -n work.txt
The syntax of the crontab file was successfully checked.

$ echo '@every echo often' > often.txt

$ crontab -n often.txt
"often.txt":0: bad time specifier
errors in crontab file, can't install.

$ echo '61 * * * * echo late' > late.txt

$ crontab -n late.txt
The syntax of the crontab file was successfully checked.
```

`@every` is not one of the words, and `-n` says so, though the file's one line is line 1, not 0. Minute 61 does not exist, and `-n` passes it. Install the file:

```console runnable
$ crontab late.txt

$ crontab -l
61 * * * * echo late
```

`crontab` installed it, in place of everything you had: the `ticks.txt` job and the comments are gone, as the next part explains. And this job will never run, since no minute 61 ever comes, and nothing says so. This cron takes an hour of 24, a day of 32 and a step of `/0` as quietly. `crontab` and `crontab -n` check the shape of a line, five fields and a command or one of the `@` words, and not what the numbers mean. Check that yourself, with a tool such as crontab.guru from the resources, and when a job does not run, read its line again first.

The manual says names cannot be used in ranges and lists, and this cron takes `mon-fri` anyway. Numbers work in every cron, so write `1-5` in a crontab that other systems will read.

## Installing from a file

**`crontab FILE`** installs FILE as your crontab, and **`crontab -`** installs what it reads on standard input. Scripts install crontabs this way, with no editor. Both **replace** the whole crontab, as `late.txt` did:

```console runnable
$ crontab work.txt

$ crontab -l
*/15 9-17 * * mon-fri echo work
```

The minute 61 job is gone. To add a line and keep the rest, list the crontab, add the line, and install the lot:

```console runnable
$ { crontab -l; echo '* * * * * date >> $HOME/lab/automation/cron/ticks.txt'; } | crontab -

$ crontab -l
*/15 9-17 * * mon-fri echo work
* * * * * date >> $HOME/lab/automation/cron/ticks.txt
```

A crontab must end with a newline. An editor adds one, `echo` adds one, and `printf` adds one only when you write `\n`:

```console runnable
$ printf '@daily echo late' | crontab -
new crontab file is missing newline before EOF, can't install.
```

Your crontab is still the one before: `crontab` installs nothing it refused.

## Where crontabs live

`crontab` keeps each user's crontab in **`/var/spool/cron/crontabs`**, in a file named after the user:

```console runnable
$ ls -ld /var/spool/cron/crontabs
drwx-wx--T 1 root crontab 60 Oct 28 18:51 /var/spool/cron/crontabs

$ ls /var/spool/cron/crontabs
ls: cannot open directory '/var/spool/cron/crontabs': Permission denied

$ sudo ls -l /var/spool/cron/crontabs
total 4
-rw------- 1 learner crontab 261 Oct 28 18:51 learner

$ ls -l /usr/bin/crontab
-rwxr-sr-x 1 root crontab 68152 Nov  5  2025 /usr/bin/crontab
```

- **The folder** is `drwx-wx--T`, owned by root and the group `crontab`. The group may add files (`w`) and reach them (`x`), and not list them (no `r`). Others may do nothing. The `T` is the sticky bit, from [[users-and-permissions]]: nobody may delete a file there that is not their own.
- **`crontab`** is setgid to the group `crontab`: the `s` where the group's `x` would be. It runs with the group's rights whoever starts it, and so it can write in the folder, which you cannot.
- **Your file** is `rw-------`: you may read it, and nobody else but root.

Look inside your file:

```console runnable
$ sudo head -n 4 /var/spool/cron/crontabs/learner
# DO NOT EDIT THIS FILE - edit the master and reinstall.
# (- installed on Wed Oct 28 18:51:05 2026)
# (Cron version -- $Id: crontab.c,v 2.13 1994/01/17 03:20:37 vixie Exp $)
*/15 9-17 * * mon-fri echo work
```

`crontab` writes three lines of its own at the top, and `crontab -l` leaves them out. Edit the file here and cron may never see the change: cron looks again only when the folder changes, and `crontab` changes it each time it installs. Always go through `crontab`. root reads and changes anyone's crontab with **`-u`**:

```console runnable
$ sudo crontab -u learner -l
*/15 9-17 * * mon-fri echo work
* * * * * date >> $HOME/lab/automation/cron/ticks.txt
```

**`crontab -r`** removes your crontab, and does not ask. **`-i`** with it asks first:

```console runnable
$ crontab -ri
crontab: really delete learner's crontab? (y/n) n

$ crontab -r

$ crontab -l
no crontab for learner
```

`-r` is next to `-e` on the keyboard, and it removes everything at once. Keep a copy: `crontab -l > crontab.bak`, and `crontab crontab.bak` puts it back.

## The system's crontab

The system has crontabs of its own, which no user owns and `crontab` does not install. The first is **`/etc/crontab`**:

```console runnable
$ cat /etc/crontab
# /etc/crontab: system-wide crontab
# Unlike any other crontab you don't have to run the `crontab'
# command to install the new version when you edit this file
# and files in /etc/cron.d. These files also have username fields,
# that none of the other crontabs do.

SHELL=/bin/sh
# You can also override PATH, but by default, newer versions inherit it from the environment
#PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

# Example of job definition:
# .---------------- minute (0 - 59)
# |  .------------- hour (0 - 23)
# |  |  .---------- day of month (1 - 31)
# |  |  |  .------- month (1 - 12) OR jan,feb,mar,apr ...
# |  |  |  |  .---- day of week (0 - 6) (Sunday=0 or 7) OR sun,mon,tue,wed,thu,fri,sat
# |  |  |  |  |
# *  *  *  *  * user-name command to be executed
17 *	* * *	root	cd / && run-parts --report /etc/cron.hourly
25 6	* * *	root	test -x /usr/sbin/anacron || { cd / && run-parts --report /etc/cron.daily; }
47 6	* * 7	root	test -x /usr/sbin/anacron || { cd / && run-parts --report /etc/cron.weekly; }
52 6	1 * *	root	test -x /usr/sbin/anacron || { cd / && run-parts --report /etc/cron.monthly; }
#
```

- **A sixth field**, `user-name`, comes between the time and the command: the user the job runs as. A user's crontab has none, since its jobs run as its owner.
- **`SHELL=/bin/sh`** is a variable for the jobs below it. The next lesson is about these.
- **The four jobs** run the four folders shown below: at 17 minutes past each hour, at 06:25 each day, at 06:47 on Sundays, and at 06:52 on the first of the month. `test -x /usr/sbin/anacron ||` runs the last three only where anacron is not installed. Where it is, anacron runs them, as the next lesson but one shows.

You edit `/etc/crontab` as root with any editor, and cron sees the change at the next minute. Package upgrades may replace it, though, so a job of your own goes in a file of its own, in `/etc/cron.d`.

## /etc/cron.d

Packages put their jobs in **`/etc/cron.d`**, a file each, in the same form as `/etc/crontab`, user field and all:

```console runnable
$ ls -l /etc/cron.d
total 8
-rw-r--r-- 1 root root 224 Oct 31  2025 anacron
-rw-r--r-- 1 root root 188 Feb 13  2026 e2scrub_all

$ grep -v '^#' /etc/cron.d/e2scrub_all
30 3 * * 0 root test -e /run/systemd/system || SERVICE_MODE=1 /usr/libexec/e2fsprogs/e2scrub_all_cron
10 3 * * * root test -e /run/systemd/system || SERVICE_MODE=1 /sbin/e2scrub_all -A -r
```

cron reads every file here, with no `crontab` command. It is careful about which: a file that anyone but root could change would let them run commands as root. So cron skips a file in `/etc/cron.d` that is:

- **owned by anyone but root**,
- **writable by its group or by others**,
- **named with anything but letters, digits, `_` and `-`**. A dot is enough: editors and packages leave backups such as `job.dpkg-old` and `job~`, and those must not run.

Write two files that break the rules, each a job that writes a line every minute, one writable by its group and one with a dot in its name:

```console runnable
$ echo '* * * * * root date >> /var/tmp/demo.txt' | sudo tee /etc/cron.d/demo
* * * * * root date >> /var/tmp/demo.txt

$ sudo chmod g+w /etc/cron.d/demo

$ echo '* * * * * root date >> /var/tmp/dotted.txt' | sudo tee /etc/cron.d/demo.conf
* * * * * root date >> /var/tmp/dotted.txt

$ ls -l /etc/cron.d/demo /etc/cron.d/demo.conf
-rw-rw-r-- 1 root root 41 Oct 28 18:51 /etc/cron.d/demo
-rw-r--r-- 1 root root 43 Oct 28 18:51 /etc/cron.d/demo.conf
```

**`sudo tee FILE`** writes what it reads to FILE as root, and prints it too. `sudo echo … > FILE` would not work: your own shell opens FILE, before `sudo` starts. Wait a minute, and look:

```console runnable
$ sleep $((63 - $(date +%-S)))

$ ls /var/tmp/demo.txt /var/tmp/dotted.txt
ls: cannot access '/var/tmp/demo.txt': No such file or directory
ls: cannot access '/var/tmp/dotted.txt': No such file or directory

$ sudo journalctl -u cron | grep -v pam_ | tail -n 2
Oct 28 18:51:04 lab1 cron[246]: (CRON) INFO (Skipping @reboot jobs -- not system startup)
Oct 28 18:52:01 lab1 cron[246]: (*system*demo) INSECURE MODE (group/other writable) (/etc/cron.d/demo)
```

Neither ran. cron says why for `demo`, in the journal: **INSECURE MODE**, and it says so again every minute until the file is fixed. It says nothing about `demo.conf`, which it skips without a word, so a file with a dot can sit there for years. Remove it, and take the group's `w` from `demo`:

```console runnable
$ sudo rm /etc/cron.d/demo.conf

$ sudo chmod g-w /etc/cron.d/demo

$ sleep $((63 - $(date +%-S)))

$ sudo journalctl -u cron | grep -v pam_ | tail -n 2
Oct 28 18:53:01 lab1 cron[246]: (*system*demo) RELOAD (/etc/cron.d/demo)
Oct 28 18:53:01 lab1 CRON[646]: (root) CMD (date >> /var/tmp/demo.txt)

$ ls -l /var/tmp/demo.txt
-rw-r--r-- 1 root root 29 Oct 28 18:53 /var/tmp/demo.txt
```

**RELOAD** is cron reading the file again, now that it is safe, and the job ran at once, as root, who owns the new file. cron needed no restart: it looks at `/etc/crontab` and `/etc/cron.d` every minute. `grep -v pam_` leaves out the lines that the login system writes for every job.

## The hourly, daily, weekly and monthly folders

The four jobs in `/etc/crontab` run four folders: **`/etc/cron.hourly`**, **`/etc/cron.daily`**, **`/etc/cron.weekly`** and **`/etc/cron.monthly`**. A script put in one of them runs that often, as root, with no time to write. Packages use them most:

```console runnable
$ ls /etc/cron.hourly /etc/cron.daily /etc/cron.weekly /etc/cron.monthly
/etc/cron.daily:
0anacron  apt-compat  dpkg  logrotate  man-db  plocate

/etc/cron.hourly:

/etc/cron.monthly:
0anacron

/etc/cron.weekly:
0anacron  man-db
```

`logrotate`, for one, keeps the files in `/var/log` from growing for ever, as [[logs]] shows. **`run-parts`** is what runs a folder: every file in it that is executable, one after another, in the order of their names. It has rules for names too: letters, digits, `_` and `-`, like `/etc/cron.d`. Make a script, and put it in `cron.daily` three ways: executable, executable with `.sh` in its name, and not executable:

```sh runnable
cat > tidy <<'EOF'
#!/bin/sh
# tidy: removes files older than a week from /var/tmp/drop
find /var/tmp/drop -type f -mtime +7 -delete
EOF
sudo install -m 755 tidy /etc/cron.daily/tidy
sudo install -m 755 tidy /etc/cron.daily/tidy.sh
sudo install -m 644 tidy /etc/cron.daily/tidy-off
```

**`install -m MODE FILE TARGET`** copies FILE to TARGET with that mode, in one step. Now ask `run-parts` what it would run, with **`--test`**, which runs nothing:

```console runnable
$ run-parts --test /etc/cron.daily
/etc/cron.daily/0anacron
/etc/cron.daily/apt-compat
/etc/cron.daily/dpkg
/etc/cron.daily/logrotate
/etc/cron.daily/man-db
/etc/cron.daily/plocate
/etc/cron.daily/tidy

$ run-parts --list /etc/cron.daily
/etc/cron.daily/0anacron
/etc/cron.daily/apt-compat
/etc/cron.daily/dpkg
/etc/cron.daily/logrotate
/etc/cron.daily/man-db
/etc/cron.daily/plocate
/etc/cron.daily/tidy
/etc/cron.daily/tidy-off
```

- **`tidy`** would run.
- **`tidy.sh`** is in neither list: the dot. Name scripts in these folders without `.sh`.
- **`tidy-off`** has a good name, so **`--list`** names it, and it is not executable, so `--test` leaves it out. A script you copied in without `chmod +x` never runs.

Names starting with `0` come first, which is why the packages' `0anacron` is named so. `--report` in `/etc/crontab` prints the name of each script that prints anything, so the output, mailed to root, says which script said what.

That is the lesson's work. Leave the machine, and stop it, which throws every crontab and file away:

```console runnable
$ exit
logout

$ lab stop
```

## The commands

| To | Use |
|---|---|
| list your crontab | `crontab -l` |
| edit it, and install it on leaving | `crontab -e` |
| install a file, or standard input | `crontab FILE`, `crontab -` |
| add a line, keeping the rest | `{ crontab -l; echo 'LINE'; } \| crontab -` |
| check a file's form, installing nothing, and not its numbers | `crontab -n FILE` |
| remove it, asking first | `crontab -ri` |
| another user's crontab, as root | `sudo crontab -u USER -l` |
| see which jobs cron started | `sudo journalctl -u cron \| grep CMD` |
| a system job, with a user field | a file in `/etc/cron.d`, root's, `rw-r--r--`, no dot in its name |
| a script that runs daily | a file in `/etc/cron.daily`, executable, no dot in its name |
| what a folder would run | `run-parts --test DIR`, and `run-parts --list DIR` |
| every system job, in each folder | `ls /etc/cron.{d,daily,hourly,monthly,weekly}/` |

```quiz
id: cr-step
question: "A job reads  */20 * * * * . You install it at 10:07. When does it first run?"
options:
  - "10:27"
  - text: "10:20"
    correct: true
  - "10:07"
  - "11:00"
explanation: "*/20 in the minute field is 0, 20 and 40, every hour. A step counts from the start of its range, not from when you installed the job."
```

```quiz
id: cr-days
question: "Which days does  0 8 1 * mon  run on?"
options:
  - "The first of the month, when it is a Monday"
  - text: "The first of every month, and every Monday"
    correct: true
  - "Only Mondays"
  - "None: the two day fields conflict"
explanation: "With both day fields set, a day that matches either one runs the job. Only a field that starts with * leaves the other to decide alone."
```

```quiz
id: cr-replace
question: "Your crontab has five jobs. You run  echo '@daily ~/bin/backup' | crontab - . How many jobs do you have now?"
options:
  - "Six"
  - text: "One"
    correct: true
  - "Five: crontab - refuses a crontab that is already there"
  - "None: @daily needs the five fields too"
explanation: "crontab FILE and crontab - replace the whole crontab. To add a line, install the old one and the new line together: { crontab -l; echo 'LINE'; } | crontab - ."
```

```quiz
id: cr-crond
question: "You write  /etc/cron.d/backup.cron , owned by root,  rw-r--r-- . The job never runs, and the journal says nothing. Why?"
options:
  - "Files in /etc/cron.d need crontab to install them"
  - text: "cron skips a name with a dot in it, without a word"
    correct: true
  - "Files in /etc/cron.d must be executable"
  - "The journal only shows jobs that ran"
explanation: "Only letters, digits, _ and - are allowed, so that backups such as job.dpkg-old never run. Name it backup. A file that is group-writable gets an INSECURE MODE line in the journal; a dotted one gets nothing."
```

```quiz
id: cr-user-field
question: "Which line belongs in /etc/cron.d, not in a user's crontab?"
options:
  - "0 3 * * * /usr/local/bin/backup"
  - text: "0 3 * * * root /usr/local/bin/backup"
    correct: true
  - "@daily /usr/local/bin/backup"
  - "0 3 * * * sudo /usr/local/bin/backup"
explanation: "/etc/crontab and the files in /etc/cron.d have a sixth field, the user the job runs as. In a user's crontab, root would be taken as the name of the command."
```

```mistakes
- **`crontab FILE` or `crontab -` to add a job.** It replaces the whole crontab. Install the old one with the new line: `{ crontab -l; echo 'LINE'; } | crontab -`.
- **`crontab -r` for `crontab -e`.** The keys are side by side, and `-r` removes everything without asking. Keep `crontab -l > crontab.bak`, and use `-ri`.
- **Trusting `crontab` with the numbers.** It installs a minute 61 or an hour 24, and the job never runs. Read the line, or check it with crontab.guru.
- **Reading `*/15` as "every 15 minutes from now".** It is 0, 15, 30 and 45 past each hour.
- **Setting both day fields and expecting both to hold.** `0 0 13 * 5` runs on every 13th and every Friday.
- **A user field in a user's crontab, or none in `/etc/cron.d`.** In a crontab, `root` becomes the command. In `/etc/cron.d`, the first word of the command becomes the user.
- **A dot in a file name in `/etc/cron.d` or `/etc/cron.daily`.** `backup.sh` and `job.conf` are skipped, without a word.
- **A group-writable file in `/etc/cron.d`.** It is skipped, and the journal says `INSECURE MODE`.
- **A script in `/etc/cron.daily` without `chmod +x`.** `run-parts` skips it. `run-parts --test` shows what will run.
- **Editing the file in `/var/spool/cron/crontabs`.** cron may not see it, and it is overwritten. Use `crontab -e`.
```

## Practice

These tasks work in the lab machine. Each one's setup stops it first, so it starts fresh, with cron stopped. Make the change with `lab` and `sudo`, or from the node with `lab run`, which runs a command as root in the machine, then press **Check my work**. The checks wait up to 75 seconds for a job to run.

```task
id: cr-ticks
title: A job every minute
goal: |
  In the lab machine, make cron add the date and time, as `date` prints it, to the end of `~/lab/automation/cron/ticks.txt` every minute. The job is in learner's own crontab, so it runs as learner, and cron must be running.
setup: |
  lab stop
  mkdir -p /home/learner/lab/automation/cron
  rm -f /home/learner/lab/automation/cron/ticks.txt
hints:
  - 'cron is stopped: `sudo systemctl start cron`.'
  - 'Five `*` mean every minute. `crontab -e`, or `echo LINE | crontab -`.'
  - 'Write the path in full, or with `$HOME`: a job starts in your home folder, not in the folder you are in now.'
checks:
  - name: cron is running
    run: lab run 'systemctl is-active cron'
    expect: active
  - name: learner's crontab has one job that writes ticks.txt
    run: lab run 'crontab -u learner -l 2>&1 | grep -v "^#" | grep -c ticks.txt'
    expect: "1"
  - name: the job runs every minute
    run: lab run 'crontab -u learner -l 2>&1 | grep -v "^#" | grep ticks.txt | grep -cE "^[[:space:]]*\*(/1)?[[:space:]]+\*[[:space:]]+\*[[:space:]]+\*[[:space:]]+\*[[:space:]]"'
    expect: "1"
  - name: a new line reaches ticks.txt, owned by learner, within 75 seconds
    timeout: 120
    run: |
      f=/home/learner/lab/automation/cron/ticks.txt
      n=$(cat "$f" 2>/dev/null | wc -l)
      i=0
      while [ "$(cat "$f" 2>/dev/null | wc -l)" -le "$n" ] && [ $i -lt 75 ]; do sleep 1; i=$((i + 1)); done
      if [ "$(cat "$f" 2>/dev/null | wc -l)" -gt "$n" ]; then echo "a line arrived, owned by $(stat -c %U "$f")"; else echo "no new line in $f after 75 s"; fi
    expect: a line arrived, owned by learner
solution: |
  lab run 'systemctl start cron'
  lab run "echo '* * * * * date >> \$HOME/lab/automation/cron/ticks.txt' | crontab -u learner -"
  lab run 'crontab -u learner -l'
```

```task
id: cr-workdays
title: Every quarter hour, on working days
goal: |
  In the lab machine, give learner a crontab that runs `~/lab/automation/cron/report.sh` every 15 minutes from 09:00 to the last run at 17:45, Monday to Friday, and at no other time. Keep the comments `crontab -e` starts you with, or not: only the job counts.
setup: |
  lab stop
hints:
  - 'Minute, hour, day of month, month, day of week. Which of the five are `*`?'
  - 'Every 15 minutes is a step in the minute field. 09:00 to 17:45 is a range in the hour field: 17:45 is in hour 17.'
  - 'Monday to Friday is `1-5`, or `mon-fri`.'
checks:
  - name: learner has a crontab, with one job
    run: lab run 'crontab -u learner -l 2>&1 | grep -v "^#" | grep -c .'
    expect: "1"
  - name: the job runs report.sh every 15 minutes, 09:00 to 17:45, Monday to Friday
    run: lab run 'crontab -u learner -l 2>&1 | grep -v "^#" | grep -ciE "^(\*/15|0?0,15,30,45|0?0-(59|45)/15)[[:space:]]+0?9-17[[:space:]]+\*[[:space:]]+\*[[:space:]]+(1-5|mon-fri|1,2,3,4,5|mon,tue,wed,thu,fri)[[:space:]]+.*report\.sh"'
    expect: "1"
solution: |
  lab run "echo '*/15 9-17 * * 1-5 \$HOME/lab/automation/cron/report.sh' | crontab -u learner -"
  lab run 'crontab -u learner -l'
```

```task
id: cr-heartbeat
title: The job that never runs
goal: |
  In the lab machine, someone wrote `/etc/cron.d/heartbeat.conf` to add the time to `/var/log/heartbeat.log` every minute, as root, and started cron. The log never appears. Make the job run, from a file in `/etc/cron.d`, without changing what it does.
setup: |
  lab stop
  lab run 'echo "* * * * * root date >> /var/log/heartbeat.log" > /etc/cron.d/heartbeat.conf && chmod 664 /etc/cron.d/heartbeat.conf && systemctl start cron'
hints:
  - 'There are two things wrong, and cron names only one of them in `sudo journalctl -u cron`.'
  - 'A name in `/etc/cron.d` may hold only letters, digits, `_` and `-`.'
  - 'cron skips a file its group or others may write. `ls -l` shows the mode.'
checks:
  - name: a file in /etc/cron.d without a dot writes heartbeat.log, root's and not writable by its group or others
    run: lab run 'grep -l heartbeat.log /etc/cron.d/* | while read -r f; do case ${f##*/} in *.*) ;; *) find "$f" -user root ! -perm /022; esac; done | wc -l'
    expect: "1"
  - name: a new line reaches /var/log/heartbeat.log within 75 seconds
    timeout: 120
    run: |
      lab run 'f=/var/log/heartbeat.log; n=$(cat $f 2>/dev/null | wc -l); i=0; while [ "$(cat $f 2>/dev/null | wc -l)" -le $n ] && [ $i -lt 75 ]; do sleep 1; i=$((i + 1)); done; if [ "$(cat $f 2>/dev/null | wc -l)" -gt $n ]; then echo "a line arrived"; else echo "no new line in $f after 75 s"; fi'
    expect: a line arrived
solution: |
  lab run 'journalctl -u cron | tail -n 3'
  lab run 'ls -l /etc/cron.d'
  lab run 'mv /etc/cron.d/heartbeat.conf /etc/cron.d/heartbeat && chmod 644 /etc/cron.d/heartbeat'
```
