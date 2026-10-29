---
id: anacron-and-at
title: anacron and at
summary: "Run jobs that cron would miss, and jobs that run once, in the lab machine. Read /etc/anacrontab and see what starts anacron on Ubuntu, run an anacrontab of your own with its own timestamps, run a command later with at, list, read and remove waiting jobs with atq, at -c and atrm, run one when the machine is idle with batch, and control who may use crontab and at with cron.allow, cron.deny, at.allow and at.deny."
minutes: 50
objectives:
  - Say what cron misses on a machine that is off, and how anacron's periods in days and its timestamps make up for it
  - Read `/etc/anacrontab`, and say what starts anacron on Ubuntu and why it does not run on battery
  - Run jobs from an anacrontab of your own with `anacron -t` and `-S`, check it with `-T`, and use `-d`, `-n`, `-f` and `-u`
  - Run a command once, later, with `at`, list and read the waiting jobs with `atq` and `at -c`, remove one with `atrm`, and run one when the machine is idle with `batch`
  - Say who may use `crontab` and `at` from `cron.allow`, `cron.deny`, `at.allow` and `at.deny`, and what the files do not stop
sources:
  - title: "anacron(8)"
    url: https://manpages.debian.org/unstable/anacron/anacron.8.en.html
  - title: "anacrontab(5)"
    url: https://manpages.debian.org/unstable/anacron/anacrontab.5.en.html
  - title: "at(1)"
    url: https://manpages.debian.org/unstable/at/at.1.en.html
  - title: "at.allow(5)"
    url: https://manpages.debian.org/unstable/at/at.allow.5.en.html
  - title: "crontab(1)"
    url: https://manpages.debian.org/unstable/cron/crontab.1.en.html
  - title: "LPIC-1 objectives 107.2"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "ArchWiki: cron"
    url: https://wiki.archlinux.org/title/Cron
    kind: docs
    note: "Its anacron section shows the same files on another distribution, and how it differs: there, cron itself runs the hourly jobs and anacron the rest."
---

## When the machine is off

cron runs a job at its minute, or not at all. A laptop that is closed at 06:25 never runs the daily jobs in `/etc/cron.daily`, and one that is closed every morning never runs them at all.

**anacron** counts in days instead. Each of its jobs has a **period**, a number of days, and when anacron runs a job it writes the date in a **timestamp** file, one per job. Whenever anacron starts, it runs each job whose period has passed since that date, and then it exits. It is not a daemon: something else starts it, at boot and every hour or so, and a job that was due while the machine was off runs the next time it is on.

The price is that anacron knows only dates. It cannot run a job at a set time, or more than once a day. cron does that, and anacron catches up on what cron would miss.

**at** is for the other case: a command that runs once, later, at a time you give, such as "tonight at 23:30" or "in ten minutes".

## In the lab machine

Start the lab machine, and make a folder for the lesson:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ mkdir -p ~/lab/automation/anacron-and-at; cd ~/lab/automation/anacron-and-at
```

Every command below runs in `lab1`, until the last `exit`.

anacron and at mail a job's output, as cron does, and the lab machine has no mail system. Put back the stand-in from this module's previous lesson, which `lab stop` threw away, and make learner a mailbox:

```sh runnable
cat > sendmail <<'EOF'
#!/bin/sh
# sendmail: a stand-in for a mail system, for the lab machine only. It notes its
# arguments, and appends the message on standard input to /var/mail/NAME, for
# the last NAME in them, in one write, so that two messages at once do not mix.
printf '%s\n' "$*" >> /var/tmp/sendmail.log
for to; do :; done
msg=$(cat)
printf 'From cron %s\n%s\n\n' "$(date)" "$msg" >> "/var/mail/$to"
EOF
sudo install -m 755 sendmail /usr/sbin/sendmail
sudo install -m 662 -o learner -g mail /dev/null /var/mail/learner
```

## The system's anacrontab

anacron's jobs are in **`/etc/anacrontab`**:

```console runnable
$ cat /etc/anacrontab
# /etc/anacrontab: configuration file for anacron

# See anacron(8) and anacrontab(5) for details.

SHELL=/bin/sh
HOME=/root
LOGNAME=root

# These replace cron's entries
1	5	cron.daily	run-parts --report /etc/cron.daily
7	10	cron.weekly	run-parts --report /etc/cron.weekly
@monthly	15	cron.monthly	run-parts --report /etc/cron.monthly
@yearly	20	cron.yearly	run-parts --report /etc/cron.yearly
```

Variables come first, as in a crontab, and then a job a line, in four fields:

- **The period**, in days: `1` is every day and `7` every week. A month is not a number of days, so **`@monthly`** and **`@yearly`** name those, and `@daily` and `@weekly` work too.
- **The delay**, in minutes. anacron waits this long before it starts the job, so that a machine that has just been switched on is not busy with every job at once.
- **The job identifier**, a name for the job. It names the job in messages, and its timestamp file.
- **The command**, the rest of the line, run with the `SHELL` above.

The four jobs are the folders that this module's first lesson showed `/etc/crontab` running only when anacron is not installed: `test -x /usr/sbin/anacron ||`. On Ubuntu, then, anacron is what runs `/etc/cron.daily`, `cron.weekly` and `cron.monthly`. cron runs only `cron.hourly`, which anacron cannot, since it counts in days.

The timestamps are in **`/var/spool/anacron`**, a file for each job. This machine is new, and anacron has never run here, so there are none yet:

```console runnable
$ ls -l /var/spool/anacron
total 0

$ sudo anacron -T; echo "status $?"
status 0
```

**`-T`**, for "test", reads the anacrontab and says what is wrong with it, without running anything. It printed nothing and exited with status 0: the file is fine.

## What starts anacron

anacron exits when it has run what was due, so something must start it again. The package gives cron a job for that, in `/etc/cron.d`:

```console runnable
$ cat /etc/cron.d/anacron
# /etc/cron.d/anacron: crontab entries for the anacron package

SHELL=/bin/sh

30 7-23 * * *   root	if [ -x /etc/init.d/anacron ] && ! [ -d /run/systemd/system ]; then exec /usr/sbin/invoke-rc.d anacron start >/dev/null; fi
```

At half past each hour from 07:30 to 23:30 it starts anacron, but only on a machine without systemd: `! [ -d /run/systemd/system ]`. Ubuntu has systemd, so the line does nothing there, and a systemd timer does the work instead, a unit that starts a service at set times, which [[systemd]] covers:

```console runnable
$ systemctl cat anacron.timer
# /usr/lib/systemd/system/anacron.timer
[Unit]
Description=Trigger anacron every hour

[Timer]
OnCalendar=*-*-* 07..23:30
RandomizedDelaySec=5m
Persistent=true

[Install]
WantedBy=timers.target
```

- **`OnCalendar=*-*-* 07..23:30`** is every day, at half past each hour from 07:30 to 23:30. The night is left alone.
- **`RandomizedDelaySec=5m`** adds up to five minutes at random, so that a room full of machines does not start at the same second.
- **`Persistent=true`** starts it at boot if a time passed while the machine was off.

The service the timer starts runs anacron itself:

```console runnable
$ systemctl cat anacron.service | grep -E '^(Condition|ExecStart)'
ConditionACPower=true
ExecStart=/usr/sbin/anacron -d -q $ANACRON_ARGS
```

**`ConditionACPower=true`** skips it while a laptop runs on battery, so that a long daily job does not empty it. The jobs wait until it is plugged in. The lab machine starts with the timer off, so that nothing runs behind your back, and an installed Ubuntu starts it at boot:

```console runnable
$ systemctl is-enabled anacron.timer
disabled
```

There is a third piece, in each folder anacron runs:

```console runnable
$ cat /etc/cron.daily/0anacron
#!/bin/sh
#
# anacron's cron script
#
# This script updates anacron time stamps. It is called through run-parts
# either by anacron itself or by cron.
#
# The script is called "0anacron" to assure that it will be executed
# _before_ all other scripts.

test -x /usr/sbin/anacron || exit 0
anacron -u cron.daily
```

**`anacron -u`** updates a job's timestamp to today, and runs nothing. When something other than anacron runs `cron.daily`, this first script still tells anacron that today's run is done, so the jobs do not run twice.

## An anacrontab of your own

anacron is not only root's. A user can keep an anacrontab and a timestamps folder of their own, and point anacron at them: **`-t FILE`** for the table, and **`-S DIR`** for the timestamps. Make both, with three jobs:

```sh runnable
mkdir -p spool
cat > anacrontab <<'EOF'
# anacrontab: learner's own jobs, run by anacron -t anacrontab -S spool
SHELL=/bin/sh
PATH=/usr/bin:/bin
1        0  hello  echo hello from anacron
@weekly  2  tidy   echo tidy
3        0  quiet  true
EOF
```

The fields are split by spaces or tabs, any number of them. Check it, and check a broken one beside it:

```console runnable
$ anacron -T -t anacrontab; echo "status $?"
status 0

$ printf '1 5 ok echo ok\nbad line\n' > bad.tab; anacron -T -t bad.tab; echo "status $?"
anacron: Invalid syntax in bad.tab on line 2 - skipping this line
status 1
```

Now run it:

```console runnable
$ anacron -d -n -t anacrontab -S spool
Anacron 2.3 started on 2026-10-28
Will run job `hello'
Will run job `quiet'
Will run job `tidy'
Jobs will be executed sequentially
Job `hello' started
Job `hello' terminated (mailing output)
Job `quiet' started
Job `quiet' terminated
Job `tidy' started
Job `tidy' terminated (mailing output)
Normal exit (3 jobs run)
```

- **`-d`**, for "debug", keeps anacron in the foreground and prints its messages here as well as to the system log. Without it, anacron goes into the background at once, and prints nothing.
- **`-n`**, for "now", skips the delays, and runs the jobs one after another: `Jobs will be executed sequentially`.
- **`terminated (mailing output)`**: `hello` and `tidy` printed something, which anacron mailed. `quiet` ran `true`, which prints nothing, so there was no mail.

All three ran, since none had a timestamp. Now each has one, today's date:

```console runnable
$ ls -l spool
total 12
-rw------- 1 learner learner 9 Oct 28 19:25 hello
-rw------- 1 learner learner 9 Oct 28 19:25 quiet
-rw------- 1 learner learner 9 Oct 28 19:25 tidy

$ cat spool/hello
20261028
```

The date is year, month and day, and nothing else: anacron never knows at what hour a job ran. So a job with period 1 that ran at 23:50 runs again at 00:10, since that is another day. Run it again:

```console runnable
$ anacron -d -n -t anacrontab -S spool
Anacron 2.3 started on 2026-10-28
Normal exit (0 jobs run)
```

Nothing was due. **`-f`**, for "force", runs jobs whatever their timestamps say, and job identifiers after the options limit anacron to those jobs:

```console runnable
$ anacron -d -f -n -t anacrontab -S spool hello
Anacron 2.3 started on 2026-10-28
Will run job `hello'
Jobs will be executed sequentially
Job `hello' started
Job `hello' terminated (mailing output)
Normal exit (1 job run)
```

To see the catching up, make `tidy` look as if it last ran eight days ago, as it would after a week with the machine off. `date -d` prints a date other than today:

```console runnable
$ date -d '8 days ago' +%Y%m%d > spool/tidy

$ anacron -d -n -t anacrontab -S spool
Anacron 2.3 started on 2026-10-28
Will run job `tidy'
Jobs will be executed sequentially
Job `tidy' started
Job `tidy' terminated (mailing output)
Normal exit (1 job run)
```

The mail anacron sent is in your mailbox, and the stand-in noted how anacron called it:

```console runnable
$ cat /var/tmp/sendmail.log
-FAnacron -odi learner
-FAnacron -odi learner
-FAnacron -odi learner
-FAnacron -odi learner

$ tail -n 8 /var/mail/learner
From cron Wed Oct 28 19:25:04 UTC 2026
From: Anacron <learner>
To: learner
Subject: Anacron job 'tidy' on lab1
Content-Type: text/plain; charset=UTF-8

tidy

```

Four messages: `hello` twice, and `tidy` twice. The mail goes to the user who ran anacron, or to `MAILTO` if the anacrontab sets it, as in a crontab.

Without **`-S`**, anacron uses `/var/spool/anacron`, which is root's, so as learner it stops at the first job:

```console runnable
$ anacron -d -n -t anacrontab; echo "status $?"
Anacron 2.3 started on 2026-10-28
anacron: Can't open timestamp file for job hello: Permission denied
anacron: Aborted
status 1
```

An anacrontab of your own still needs something to start anacron. A user has no timer, but has a crontab, and a line that starts anacron every hour does it:

```text
@hourly /usr/sbin/anacron -s -t $HOME/lab/automation/anacron-and-at/anacrontab -S $HOME/lab/automation/anacron-and-at/spool
```

**`-s`**, for "serialize", runs the jobs one after another, and without `-d` anacron prints nothing, so cron has no output to mail. The jobs' own output anacron mails itself.

## at: once, later

**at** reads commands, and runs them once, at the time you give. Its daemon is **atd**, which is stopped in the lab machine. Start it:

```console runnable
$ sudo systemctl start atd

$ systemctl is-active atd
active
```

`at` reads the commands from standard input:

```console runnable
$ echo 'date > at-ran.txt' | at now + 1 minute
warning: commands will be executed using /bin/sh
job 1 at Wed Oct 28 19:26:00 2026
```

- **`now + 1 minute`** is the time. at works in whole minutes, so the job runs at the start of the next one, `19:11:00`.
- **`job 1`** is the job's number, which the other commands take.
- **`warning: commands will be executed using /bin/sh`** is printed every time, to remind you that the job runs in `sh`, dash, whatever your shell is. Bash's `{1..3}` and `[[ ]]` do not work there.

Typed with no input, `at now + 1 minute` asks for the commands at an `at>` prompt, a line at a time, until **Ctrl+D**.

**`atq`** lists the jobs that are waiting, and **`at -c`** prints a job in full:

```console runnable
$ atq
1	Wed Oct 28 19:26:00 2026 a learner

$ at -c 1 | head -n 4
#!/bin/sh
# atrun uid=1000 gid=1000
# mail learner 0
umask 2

$ at -c 1 | tail -n 6
cd /home/learner/lab/automation/anacron\-and\-at || {
	 echo 'Execution directory inaccessible' >&2
	 exit 1
}
date > at-ran.txt

```

`atq` prints the number, the time, the queue, `a`, and the user. `at -c` shows what at kept: a job is a shell script that sets the `umask`, exports every variable you had when you ran `at`, goes back to the folder you were in, and then runs your commands. at writes the folder's name with a `\` before each character that is not a letter or a digit, here each `-`, so that `sh` reads it as it is. This is where at differs most from cron: a job from cron starts in your home folder with almost no variables, and a job from at starts where you were, with the variables you had. `at-ran.txt` is written in this folder, not in your home.

Wait for the job. Bash may print `You have mail in /var/mail/learner` first, as in this module's previous lesson: anacron's messages came while you read.

```console runnable
$ sleep $((63 - $(date +%-S)))
You have mail in /var/mail/learner

$ cat at-ran.txt
Wed Oct 28 19:26:00 UTC 2026

$ atq
```

It ran at the start of the minute, and it is gone from the queue: an at job runs once.

### Its output

A job's output is mailed to you, as from cron. Empty the mailbox first:

```console runnable
$ : > /var/mail/learner

$ echo 'echo out; ls /nowhere' | at now
warning: commands will be executed using /bin/sh
job 2 at Wed Oct 28 19:26:00 2026

$ sleep 3; cat /var/mail/learner
From cron Wed Oct 28 19:26:04 UTC 2026
Subject: Output from your job        2
To: learner

out
ls: cannot access '/nowhere': No such file or directory

```

**`now`** runs the job at once. A job that prints nothing sends no mail. **`at -m`** sends one anyway, so that you know it ran.

### When

at understands many ways to say a time:

| Time | Runs |
|---|---|
| `23:30`, `11:30pm` | at 23:30 today, or tomorrow if that has passed |
| `noon`, `midnight`, `teatime` | at 12:00, 00:00 or 16:00, the next one to come |
| `now + 10 minutes` | in 10 minutes; also `hours`, `days`, `weeks` |
| `4pm + 3 days` | at 16:00, three days from today |
| `tomorrow`, `next week` | this time tomorrow, or a week from now |
| `10am Jul 31`, `9:30 2026-12-24` | on that date; a month name with no year means the next one |
| `-t 203001011200` | the time in digits, year, month, day, hour and minute, as `touch -t` takes it |

Ask for a job tonight, one tomorrow at teatime, and two that at refuses:

```console runnable
$ echo 'echo tonight' | at 23:30
warning: commands will be executed using /bin/sh
job 3 at Wed Oct 28 23:30:00 2026

$ echo 'echo teatime' | at teatime tomorrow
warning: commands will be executed using /bin/sh
job 4 at Thu Oct 29 16:00:00 2026

$ echo true | at 25:00
Problem in hours specification. Last token seen: 25:00
Garbled time

$ echo true | at 10:00 2026-01-01
at: refusing to create job destined in the past

$ atq
4	Thu Oct 29 16:00:00 2026 a learner
3	Wed Oct 28 23:30:00 2026 a learner
```

**`at -f FILE`** reads the commands from a file instead of standard input, and **`atrm`** removes a waiting job, by number:

```console runnable
$ atrm 3

$ atrm 99
Cannot find jobid 99

$ atq
4	Thu Oct 29 16:00:00 2026 a learner
```

`atq` and `atrm` are `at -l` and `at -r`, under names of their own.

### batch

**`batch`** takes commands like `at`, with no time. atd runs the job when the machine is not busy: when the **load average**, the number of processes running or waiting to run, averaged over the last minute, is below 1.5. `/proc/loadavg` holds it, over one, five and fifteen minutes:

```console runnable
$ cat /proc/loadavg
0.11 0.22 0.23 2/586 615

$ echo 'date > batch-ran.txt' | batch
warning: commands will be executed using /bin/sh
job 5 at Wed Oct 28 19:26:00 2026

$ sleep 2; cat batch-ran.txt
Wed Oct 28 19:26:09 UTC 2026
```

This machine was idle, so the job ran at once. On a machine running a heavy job, it would wait. A batch job waits in queue `b`, where `atq` shows it, and `=` while it runs. Queues go from `a` to `z`, and `at -q` picks one; a later letter runs with a lower priority, as with `nice`.

## Who may use cron and at

Four files say who may use `crontab` and `at`, one pair for each, in `/etc`:

- **If `cron.allow` exists**, only the users listed in it may use `crontab`. `cron.deny` is not read.
- **If not, but `cron.deny` exists**, everyone may, except the users listed in it.
- **If neither exists**, on Ubuntu everyone may use `crontab`.

`at.allow` and `at.deny` work the same way for `at`, `atq`, `atrm` and `batch`, except that with neither file only root may use `at`. root may always use both. Ubuntu ships an `at.deny`, and no others:

```console runnable
$ ls /etc/cron.allow /etc/cron.deny /etc/at.allow /etc/at.deny
ls: cannot access '/etc/cron.allow': No such file or directory
ls: cannot access '/etc/cron.deny': No such file or directory
ls: cannot access '/etc/at.allow': No such file or directory
/etc/at.deny

$ sudo head -n 5 /etc/at.deny
alias
backup
bin
daemon
ftp
```

It lists the system's accounts, which have no business running jobs. Make an account, ops, and keep it from both. **`sudo -u USER`** runs a command as another user:

```console runnable
$ sudo useradd -m ops

$ echo ops | sudo tee -a /etc/at.deny
ops

$ echo true | sudo -u ops at now + 1 hour
You do not have permission to use at.

$ echo learner | sudo tee /etc/cron.allow
learner

$ sudo -u ops crontab -l
You (ops) are not allowed to use this program (crontab)
See crontab(1) for more information

$ crontab -l
no crontab for learner

$ sudo crontab -l
no crontab for root
```

`cron.allow` names only learner, so ops is refused, and so would every other user be. root is not in it either, and still may.

The files stop the commands, not the daemons. A crontab that a user installed before they were denied still runs every job in it, and their waiting at jobs still run. To stop those too, remove them as root: `sudo crontab -u ops -r`, and `sudo atrm` for each of their jobs, which `sudo atq` lists with everyone else's.

That is the lesson's work. Leave the machine, and stop it:

```console runnable
$ exit
logout

$ lab stop
```

## The commands

| To | Use |
|---|---|
| check an anacrontab | `anacron -T`, `anacron -T -t FILE` |
| run your own anacrontab, now, in the foreground | `anacron -d -n -t FILE -S DIR` |
| run jobs whatever their timestamps | `anacron -f`, and job names to pick some |
| mark jobs done today without running them | `anacron -u` |
| see when a job last ran | `cat /var/spool/anacron/JOB`, or `DIR/JOB` |
| run a command once, later | `echo 'COMMAND' \| at TIME`, `at -f FILE TIME` |
| list waiting jobs, and read one | `atq`, `at -c N` |
| remove a waiting job | `atrm N` |
| run a command when the machine is idle | `echo 'COMMAND' \| batch` |
| let only some users use crontab or at | `/etc/cron.allow`, `/etc/at.allow` |
| keep some users from them | `/etc/cron.deny`, `/etc/at.deny` |

```quiz
id: aa-midnight
question: "An anacron job has period 1. It last ran yesterday at 23:50, and anacron starts again today at 00:10. Does the job run?"
options:
  - "No: only twenty minutes have passed"
  - text: "Yes: the timestamp is yesterday's date, and anacron compares dates, not hours"
    correct: true
  - "Only with -f"
explanation: "A timestamp holds only the year, month and day. Period 1 means \"once on each day\", and it is a new day."
```

```quiz
id: aa-hourly
question: "You want a job to run every hour on a laptop that is often closed. Which fits?"
options:
  - "anacron, with period 1/24"
  - text: "cron, with @hourly or 0 * * * *"
    correct: true
  - "at, with now + 1 hour"
explanation: "anacron's periods are whole days. cron runs hourly jobs, and misses those that fall while the laptop is closed, which for an hourly job matters little. at runs a job once."
```

```quiz
id: aa-cwd
question: "You run  cd /srv/data; echo './clean.sh' | at 03:00 . Where does clean.sh run, and with which variables?"
options:
  - "In your home folder, with almost no variables, as a cron job does"
  - text: "In /srv/data, with the variables you had when you ran at"
    correct: true
  - "In /, as root"
explanation: "at saves the folder, the umask and your exported variables in the job, which at -c shows. A job that cannot go back to the folder stops with \"Execution directory inaccessible\"."
```

```quiz
id: aa-allow
question: "/etc/cron.allow lists only root, and /etc/cron.deny lists only ops. May learner use crontab?"
options:
  - "Yes: learner is not in cron.deny"
  - text: "No: when cron.allow exists, only the users in it may, and cron.deny is not read"
    correct: true
  - "Yes: the two files cancel each other out"
explanation: "An allow file is a list of the only users who may. A deny file is read only when there is no allow file. The same goes for at.allow and at.deny."
```

```quiz
id: aa-deny-running
question: "ops has a crontab with a job every minute. You add ops to /etc/cron.deny. What happens to the job?"
options:
  - "It stops at the next minute"
  - text: "It keeps running: the file stops ops using crontab, not cron running the crontab"
    correct: true
  - "cron removes ops's crontab"
explanation: "cron.deny is read by the crontab command. Remove the crontab as root, with sudo crontab -u ops -r."
```

```mistakes
- **Expecting cron to catch up.** A job whose minute passed while the machine was off does not run. Daily, weekly and monthly jobs on a machine that is not always on belong in anacron.
- **A period in hours.** anacron's periods are days, and its timestamps dates. Hourly jobs go in cron.
- **`anacron -t FILE` as a user without `-S`.** It tries root's `/var/spool/anacron`, and stops with `Can't open timestamp file`.
- **Testing without `-d`.** anacron goes into the background, prints nothing, and its prompt comes back before the jobs have run.
- **Bash in an at job.** It runs in `sh`. Put Bash in a script with `#!/bin/bash`, and have at run the script.
- **Forgetting that at starts where you were.** A job with `./script` runs only from the folder you submitted it in. Give full paths.
- **`at` with atd stopped.** The job is queued and never runs. `systemctl is-active atd` first.
- **A user in both `cron.allow` and `cron.deny`, expecting the deny.** When `cron.allow` exists, only it counts.
- **Denying a user, and leaving their jobs.** The allow and deny files stop the commands. Remove the crontab, and the waiting at jobs, as root.
```

## Practice

These tasks work in the lab machine. Each one's setup stops it first, so it starts fresh, with cron and atd stopped. Make the change with `lab` and `sudo`, or from the node with `lab run`, which runs a command as root in the machine, then press **Check my work**.

```task
id: aa-daily
title: A daily job that catches up
goal: |
  In the lab machine, give learner an anacron of their own. The table `~/lab/automation/anacron-and-at/anacrontab` has one job, named `notes`, that runs `~/lab/automation/anacron-and-at/backup-notes.sh` once a day, with its timestamps in the folder `~/lab/automation/anacron-and-at/spool`. learner's crontab starts that anacron every hour, and cron must be running.
setup: |
  lab stop
  mkdir -p /home/learner/lab/automation/anacron-and-at
  cd /home/learner/lab/automation/anacron-and-at
  rm -rf anacrontab spool backups.log
  printf '%s\n' '#!/bin/sh' '# backup-notes.sh: notes the time of each backup in backups.log' 'date >> /home/learner/lab/automation/anacron-and-at/backups.log' > backup-notes.sh
  chmod 755 backup-notes.sh
hints:
  - 'An anacrontab line is a period in days, a delay in minutes, the job name, and the command.'
  - 'The folder for `-S` must exist, and be learner''s: `mkdir`.'
  - 'The crontab line runs `/usr/sbin/anacron -s -t FILE -S DIR`, with `@hourly` or a minute and four `*`.'
checks:
  - name: cron is running
    run: lab run 'systemctl is-active cron'
    expect: active
  - name: the table passes anacron -T, read as learner
    run: lab run 'cd /home/learner && runuser -u learner -- anacron -T -t /home/learner/lab/automation/anacron-and-at/anacrontab 2>&1; echo "status $?"'
    expect: status 0
  - name: the table has one daily job named notes, which runs backup-notes.sh
    run: lab run 'grep -v "^[[:space:]]*#" /home/learner/lab/automation/anacron-and-at/anacrontab | awk "(\$1 == \"1\" || \$1 == \"@daily\") && \$3 == \"notes\" && /backup-notes\.sh/" | wc -l'
    expect: "1"
  - name: learner's crontab starts anacron every hour, with that table and that folder
    run: lab run 'crontab -u learner -l 2>&1 | grep -v "^[[:space:]]*#" | grep anacron | grep -F /lab/automation/anacron-and-at/anacrontab | grep -F /lab/automation/anacron-and-at/spool | grep -cE "^[[:space:]]*(@hourly|[0-9*,/-]+[[:space:]]+\*[[:space:]]+\*[[:space:]]+\*[[:space:]]+\*)[[:space:]]"'
    expect: "1"
  - name: run twice with fresh timestamps, the table runs backup-notes.sh once, and stamps notes with today's date
    run: |
      lab run 'd=/home/learner/lab/automation/anacron-and-at; s=$(mktemp -d); chown learner $s; n=$(cat $d/backups.log 2>/dev/null | wc -l); cd /home/learner; for i in 1 2; do runuser -u learner -- anacron -d -n -t $d/anacrontab -S $s >/dev/null 2>&1; done; if [ "$(cat $s/notes 2>/dev/null)" = "$(date +%Y%m%d)" ]; then t=today; else t=missing; fi; echo "$(( $(cat $d/backups.log 2>/dev/null | wc -l) - n )) run, stamp $t"; rm -rf $s'
    expect: 1 run, stamp today
solution: |
  lab run 'systemctl start cron'
  lab run "cd /home/learner/lab/automation/anacron-and-at && printf '%s\n' 'SHELL=/bin/sh' 'PATH=/usr/bin:/bin' '1 5 notes /home/learner/lab/automation/anacron-and-at/backup-notes.sh' > anacrontab && install -d spool && chown learner:learner anacrontab spool"
  lab run "echo '@hourly /usr/sbin/anacron -s -t \$HOME/lab/automation/anacron-and-at/anacrontab -S \$HOME/lab/automation/anacron-and-at/spool' | crontab -u learner -"
  lab run 'crontab -u learner -l'
```

```task
id: aa-tonight
title: Once, tonight
goal: |
  In the lab machine, as learner, have `~/lab/automation/anacron-and-at/rotate.sh` run once at 23:30, tonight, or tomorrow night if 23:30 has passed, with `at`. atd must be running, and learner has no other job waiting.
setup: |
  lab stop
  mkdir -p /home/learner/lab/automation/anacron-and-at
  printf '%s\n' '#!/bin/sh' '# rotate.sh: starts a new app.log, keeping the last one as app.log.1' 'cd /home/learner/lab/automation/anacron-and-at || exit 1' 'mv -f app.log app.log.1 2>/dev/null' ': > app.log' > /home/learner/lab/automation/anacron-and-at/rotate.sh
  chmod 755 /home/learner/lab/automation/anacron-and-at/rotate.sh
hints:
  - 'atd is stopped: `sudo systemctl start atd`.'
  - '`echo COMMAND | at TIME`, or `at -f FILE TIME`. Give the script''s full path.'
  - '`atq` lists your jobs, and `atrm N` removes one you did not mean.'
checks:
  - name: atd is running
    run: lab run 'systemctl is-active atd'
    expect: active
  - name: learner has one job waiting, at 23:30
    run: lab run 'cd /home/learner && q=$(runuser -u learner -- atq); echo "$(printf "%s\n" "$q" | grep -c .) waiting, $(printf "%s\n" "$q" | grep -c " 23:30:00 ") at 23:30"'
    expect: 1 waiting, 1 at 23:30
  - name: the job runs rotate.sh
    run: lab run 'cd /home/learner && n=$(runuser -u learner -- atq | cut -f1 | head -n 1); runuser -u learner -- at -c "$n" 2>/dev/null | sed "1,/^}/d" | grep -c rotate.sh'
    expect: "1"
solution: |
  lab run 'systemctl start atd'
  lab run 'cd /home/learner && echo /home/learner/lab/automation/anacron-and-at/rotate.sh | runuser -u learner -- at 23:30'
  lab run 'cd /home/learner && runuser -u learner -- atq'
```

```task
id: aa-keep-out
title: Keep ops out
goal: |
  The lab machine has an account, ops. Make it so that ops may use neither `crontab` nor `at`, while learner and root still may use both, with the allow and deny files in `/etc`.
setup: |
  lab stop
  lab run 'useradd -m ops && systemctl start atd'
hints:
  - 'Each command has its pair of files: `cron.allow` and `cron.deny`, `at.allow` and `at.deny`.'
  - 'An allow file lets in only who it lists. A deny file keeps out only who it lists.'
  - '`sudo -u ops crontab -l` and `sudo -u ops atq` show what ops may do.'
checks:
  - name: ops may not use crontab
    run: lab run 'cd / && runuser -u ops -- crontab -l 2>&1 | grep -c "not allowed"'
    expect: "1"
  - name: ops may not use at
    run: lab run 'cd / && runuser -u ops -- atq 2>&1 | grep -c "do not have permission"'
    expect: "1"
  - name: learner and root may use both
    run: lab run 'cd /; for u in learner root; do c=$(runuser -u $u -- crontab -l 2>&1 | grep -c "not allowed"); a=$(runuser -u $u -- atq 2>&1 | grep -c "do not have permission"); echo "$u crontab $c at $a"; done | paste -sd ";"'
    expect: learner crontab 0 at 0;root crontab 0 at 0
solution: |
  lab run 'echo ops >> /etc/at.deny'
  lab run 'echo ops >> /etc/cron.deny'
  lab run 'tail -n 1 /etc/at.deny /etc/cron.deny'
```
