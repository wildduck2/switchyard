---
id: logging-from-scripts
title: Logging from scripts
summary: "Send a script's messages to the system log, in the lab machine, and find them afterwards. See logger lose a message where there is no log, read the journal without sudo, log with a tag, a priority and a facility, read messages back with journalctl's -t, -p, -o, --since and -g, run a command with its output in the journal with systemd-cat, and write a script that logs, from a terminal and from cron."
minutes: 45
objectives:
  - Say why a script run by cron or a timer should log, and what `logger` does where there is no system log
  - Let a user read the journal without `sudo`, with the `systemd-journal` group
  - Log a message with `logger`, with a tag, a priority and a facility, from an argument, standard input or a file
  - Find a script's messages with `journalctl -t`, `-p`, `-o cat`, `-o verbose`, `--since` and `-g`, and by field
  - Run a command with its output in the journal with `systemd-cat`, with its errors at a priority of their own, and send a whole script's output there
sources:
  - title: "logger(1)"
    url: https://man7.org/linux/man-pages/man1/logger.1.html
  - title: "systemd-cat(1)"
    url: https://manpages.debian.org/unstable/systemd/systemd-cat.1.en.html
  - title: "journalctl(1)"
    url: https://manpages.debian.org/unstable/systemd/journalctl.1.en.html
  - title: "systemd.journal-fields(7)"
    url: https://manpages.debian.org/unstable/systemd/systemd.journal-fields.7.en.html
  - title: "RFC 5424: The Syslog Protocol"
    url: https://www.rfc-editor.org/rfc/rfc5424
  - title: "LPIC-1 objectives 108.2"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
---

## Where a script's messages go

A script run by cron, or by anything else with nobody watching, has no terminal. What it prints is mailed, written to a file, or lost. The **system log** is a better place: it keeps every program's messages in one place, each with the time, the machine, the program's name and how serious it is, it is trimmed for you, and one command finds them again. On Ubuntu that log is the **journal**, which the service systemd-journald keeps.

Two commands write to it: **`logger`**, which logs a message, and **`systemd-cat`**, which runs a command with its output in the journal. **`journalctl`** reads it. [[logs]] covers the journal in full, how it is stored and trimmed, and rsyslog, which writes messages into files in `/var/log`. This lesson is about getting a script's messages there, and finding them.

## Not in the node

The node runs no systemd, and has no system log. Try `logger` there:

```console runnable
$ logger "hello from the node"; echo "status $?"
status 0

$ journalctl -n 1
No journal files were found.
-- No entries --
```

`logger` sends its message to a socket, `/dev/log`, and the system log listens there. The node has no `/dev/log`, so the message went nowhere, and `logger` said nothing about it, with status 0. Asked to, it says so:

```console runnable
$ logger --socket-errors=on "hello again"; echo "status $?"
logger: socket /dev/log: No such file or directory
status 1
```

So a script can log for years into nothing, in a container like this one. `--socket-errors=on` is how it would find out. The lab machine runs systemd, and its journal, so this lesson works there.

## In the lab machine

Start it, and make a folder for the lesson:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ mkdir -p ~/lab/automation/logging-from-scripts; cd ~/lab/automation/logging-from-scripts
```

Every command below runs in `lab1`, until the last `exit`.

### Reading the journal

The journal holds every program's messages, so not everyone may read it:

```console runnable
$ journalctl -n 1
Failed to search journal ACL: Operation not supported
No journal files were opened due to insufficient permissions.
```

`-n 1` asks for the last message, and there was none to show. A user reads only their own messages, and root and the members of the group **`systemd-journal`** read them all. On an installed Ubuntu the group `adm` may too, through an access list on the files, which this machine's file system does not keep: the first line. Add learner to `systemd-journal`:

```console runnable
$ sudo usermod -aG systemd-journal learner
```

A group counts from your next login, so leave the machine, and log in again. It keeps running, with your files:

```console runnable
$ exit
logout

$ lab
Ubuntu 26.04 LTS

$ cd ~/lab/automation/logging-from-scripts

$ id -nG
learner sudo systemd-journal docker

$ journalctl -n 1 -o cat
Started session-c3.scope - Session c3 of User learner.
```

`-o cat` prints only the message, and this one is the last thing the machine logged: systemd starting the session you just logged in to. `c3` is its name, and the number grows with each login.

## logger

**`logger`** logs its arguments as one message:

```console runnable
$ logger "backup started"

$ journalctl -t learner -n 1
Oct 28 19:29:30 lab1 learner[199]: backup started
```

- **`-t learner`** in `journalctl`, for "identifier", picks the messages with that **tag**, the name a message is logged under. `logger`'s is your user name, unless you give one.
- **The line** is the time, the machine, the tag, the PID of the process that logged it in brackets, and the message.

Give it a tag of its own with **`-t`**, the name of your script, so its messages can be told from everyone else's:

```console runnable
$ logger -t backup "copied 120 files"

$ journalctl -t backup
Oct 28 19:29:30 lab1 backup[220]: copied 120 files
```

### Priorities

Every message has a **priority**, how serious it is, one of eight, from the syslog standard:

| Number | Name | For |
|---|---|---|
| 0 | `emerg` | the system cannot be used |
| 1 | `alert` | something must be done at once |
| 2 | `crit` | a part has failed |
| 3 | `err` | an error: the job did not do its work |
| 4 | `warning` | something to look at, and the job went on |
| 5 | `notice` | normal, but worth noting |
| 6 | `info` | normal: what the job did |
| 7 | `debug` | detail for finding a fault |

`logger` uses `notice` unless **`-p`** says otherwise. A script needs three, mostly: `err` when it fails, `warning` when it went on despite something, and `info` for what it did. Log a failure:

```console runnable
$ logger -t backup -p err "disk full"

$ journalctl -t backup -p err
Oct 28 19:29:31 lab1 backup[241]: disk full
```

**`journalctl -p err`** shows messages at `err` and every more serious level, `crit`, `alert` and `emerg`: the ones to read first. A range, `-p warning..err`, shows just those. In a terminal, `journalctl` shows `err` and worse in red.

Each message is a set of **fields**, of which the line shows a few. **`-o verbose`** shows them all:

```console runnable
$ journalctl -t backup -n 1 -o verbose | grep -E 'PRIORITY|FACILITY|IDENTIFIER|_UID|_COMM|MESSAGE='
    PRIORITY=3
    _UID=1000
    SYSLOG_FACILITY=1
    SYSLOG_IDENTIFIER=backup
    _COMM=logger
    MESSAGE=disk full
```

`PRIORITY=3` is `err`, and `SYSLOG_IDENTIFIER` the tag. A field that starts with `_` was added by the journal, not by `logger`, so a program cannot lie about it: `_UID`, the user who logged it, and `_COMM`, the program. `journalctl` takes any field as `FIELD=VALUE`, so `journalctl SYSLOG_IDENTIFIER=backup` is the same as `-t backup`, and `journalctl _UID=1000` shows everything learner logged. A name `logger` does not know is an error:

```console runnable
$ logger -p loud "x"; echo "status $?"
logger: unknown priority name: loud
status 1
```

### Facilities

The `1` in `SYSLOG_FACILITY=1` is the **facility**, which part of the system the message is from: `kern`, `user`, `mail`, `daemon`, `auth`, `cron`, and others. `logger` uses `user`, number 1. **`local0`** to **`local7`** are left free for your own use, and `-p` takes the facility before the priority, `FACILITY.PRIORITY`:

```console runnable
$ logger -t backup -p local0.info "the nightly copy"

$ journalctl --facility=local0 -o cat
the nightly copy
```

The journal keeps the facility and lets you pick by it, and little else uses it. rsyslog does: its rules send each facility to a file of its own, so `local0` can be a log file just for your jobs, as [[logs]] shows.

## Reading them back

A script's messages are easiest to read without the rest of each line, with **`-o cat`**, and when to look is usually "since the last run", with **`--since`**:

```console runnable
$ journalctl -t backup -o cat
copied 120 files
disk full
the nightly copy

$ journalctl -t backup --since "10 min ago" -o short-iso
2026-10-28T19:29:30+00:00 lab1 backup[220]: copied 120 files
2026-10-28T19:29:31+00:00 lab1 backup[241]: disk full
2026-10-28T19:29:31+00:00 lab1 backup[283]: the nightly copy
```

`--since` takes `"10 min ago"`, `today`, `yesterday`, or a date and time, `"2026-10-28 18:00"`, and **`--until`** an end. **`-o short-iso`** writes the time with the year and the time zone, which a log you send to someone else should have.

**`-g`**, for "grep", keeps only the messages that match a pattern:

```console runnable
$ journalctl -t backup -g full -o cat
disk full

$ journalctl -t backup -g FULL -o cat

$ journalctl -t backup -g FULL --case-sensitive=no -o cat
disk full
```

A pattern all in small letters matches either case, and one with a capital letter matches only as written, so `FULL` found nothing. **`--case-sensitive=no`** turns that off.

## More than one line

Without a message, `logger` reads standard input, and logs each line as a message of its own:

```console runnable
$ printf 'one\ntwo\n\nfour\n' | logger -t lines

$ journalctl -t lines -o cat
one
two

four

$ printf 'one\n\nthree\n' | logger -e -t skip; journalctl -t skip -o cat
one
three
```

The empty line was logged too, as an empty message. **`-e`** skips empty lines. **`-f FILE`** reads a file instead of standard input. A message that starts with `-` would be taken for an option, so put **`--`** before it:

```console runnable
$ logger -t backup -- "-n is not an option here"

$ journalctl -t backup -n 1 -o cat
-n is not an option here
```

**`-s`** prints the message on standard error as well:

```console runnable
$ logger -s -t backup "to the terminal too"
<13>Oct 28 19:29:33 backup: to the terminal too
```

`<13>` is the facility and the priority in one number, as the syslog protocol sends them: the facility times eight, plus the priority. `user` is 1 and `notice` is 5, so 13.

## systemd-cat

**`systemd-cat`** runs a command, and sends what it prints to the journal:

```console runnable
$ systemd-cat -t listing ls /nowhere; echo "status $?"
status 2

$ journalctl -t listing -o cat
ls: cannot access '/nowhere': No such file or directory
```

The terminal got nothing, the journal got the error, and the status is `ls`'s own, 2. Both of the command's streams go in at priority `info` unless you say otherwise: **`-p`** sets the priority, and **`--stderr-priority`** one for errors alone:

```console runnable
$ systemd-cat -t both --stderr-priority=err sh -c 'echo out; echo err >&2'

$ journalctl -t both -o verbose | grep -E 'PRIORITY|MESSAGE='
    PRIORITY=6
    MESSAGE=out
    PRIORITY=3
    MESSAGE=err
```

`ls /nowhere | systemd-cat -t listing` works too, reading standard input like `logger`, but it gets only the standard output, and the pipe's status is `systemd-cat`'s, not `ls`'s. Give `systemd-cat` the command.

A line that starts with a priority in angle brackets, `<3>`, is logged at that priority, and the brackets are dropped. A script that prints `<3>disk full` under `systemd-cat` logs an error, with no option at all.

## In a script

A script can log each message itself, with a small function:

```sh runnable
cat > tidy.sh <<'EOF'
#!/bin/bash
# tidy.sh: removes .tmp files more than a day old from FOLDER, and logs what it did
log() {
  # log LEVEL MESSAGE: to the journal, and to the terminal when there is one
  logger -t tidy -p "user.$1" -- "$2"
  if [ -t 2 ]; then echo "tidy: $2" >&2; fi
}
dir=${1:?usage: tidy.sh FOLDER}
if [ ! -d "$dir" ]; then
  log err "no folder $dir"
  exit 1
fi
n=$(find "$dir" -name '*.tmp' -mtime +1 -print -delete | wc -l)
log info "removed $n old files from $dir"
EOF
chmod +x tidy.sh
touch -d '2 days ago' a.tmp b.tmp; touch new.tmp
```

- **`log err "no folder $dir"`** logs at `err`, under the tag `tidy`, and `--` keeps a message that starts with `-` a message.
- **`[ -t 2 ]`** is true when standard error, descriptor 2, is a terminal. Run by hand, the script shows its messages too. From cron there is no terminal, so it prints nothing, and cron has nothing to mail.
- **`touch -d '2 days ago'`** gives two files an old time, so there is something to remove.

```console runnable
$ ./tidy.sh .
tidy: removed 2 old files from .

$ ./tidy.sh /nowhere; echo "status $?"
tidy: no folder /nowhere
status 1

$ ./tidy.sh . 2>&1 | cat

$ journalctl -t tidy -o cat
removed 2 old files from .
no folder /nowhere
removed 0 old files from .

$ journalctl -t tidy -p err -o cat
no folder /nowhere
```

With standard error sent into a pipe, the third run printed nothing, and still logged.

A script can also send everything it prints to the journal, with one line at the top. `exec` with redirections changes the script's own output, as [[scripting-basics]] showed, and `>(COMMAND)`, process substitution from [[text-processing]], is a file name whose writes go to a command:

```sh runnable
cat > nightly.sh <<'EOF'
#!/bin/bash
# nightly.sh: sends all it prints to the journal, its errors at priority err
exec > >(systemd-cat -t nightly) 2> >(systemd-cat -t nightly -p err)
echo "starting"
ls /nowhere
echo "done"
EOF
chmod +x nightly.sh
```

```console runnable
$ ./nightly.sh

$ sleep 1; journalctl -t nightly -o cat
starting
done
ls: cannot access '/nowhere': No such file or directory

$ journalctl -t nightly -p err -o cat
ls: cannot access '/nowhere': No such file or directory
```

The two `systemd-cat`s run beside the script, and may still be writing when it ends, which is why the `sleep 1`. They are two streams, so the error may come before or after the lines around it.

### From cron

cron can do the same for a script that knows nothing of logging. Start it, and have it run `tidy.sh` every minute:

```console runnable
$ sudo systemctl start cron

$ echo '* * * * * $HOME/lab/automation/logging-from-scripts/tidy.sh $HOME/lab/automation/logging-from-scripts' | crontab -

$ sleep $((63 - $(date +%-S)))

$ journalctl -t tidy -n 1 -o cat
removed 0 old files from /home/learner/lab/automation/logging-from-scripts

$ crontab -r
```

`tidy.sh` logged by itself, and printed nothing, since cron gives it no terminal. For a script that only prints, put `systemd-cat -t NAME` in front of it in the crontab line, or pipe it: `SCRIPT 2>&1 | logger -t NAME`. Either way, nothing is left for cron to mail.

That is the lesson's work. Leave the machine, and stop it:

```console runnable
$ exit
logout

$ lab stop
```

## The commands

| To | Use |
|---|---|
| log a message | `logger -t TAG "MESSAGE"` |
| at a priority, and a facility | `logger -t TAG -p err "…"`, `-p local0.info` |
| log each line of a command's output | `COMMAND \| logger -t TAG`, `-e` to skip empty lines |
| fail when there is no system log | `logger --socket-errors=on` |
| run a command with its output in the journal | `systemd-cat -t TAG COMMAND` |
| with its errors at a priority of their own | `systemd-cat -t TAG --stderr-priority=err COMMAND` |
| send a whole script's output there | `exec > >(systemd-cat -t TAG) 2> >(systemd-cat -t TAG -p err)` |
| read a tag's messages, just the text | `journalctl -t TAG -o cat` |
| only errors and worse | `journalctl -p err` |
| since a time, or matching a pattern | `journalctl --since "10 min ago"`, `journalctl -g PATTERN` |
| every field of a message | `journalctl -o verbose`, and `FIELD=VALUE` to match one |
| let a user read the whole journal | `sudo usermod -aG systemd-journal USER`, then log in again |

```quiz
id: lf-silent
question: "A script runs  logger -t backup \"done\"  in a container that has no /dev/log. What does logger do?"
options:
  - "It prints the message on standard error instead"
  - text: "It drops the message, prints nothing, and exits with status 0"
    correct: true
  - "It exits with status 1 and an error"
  - "It waits until a system log starts"
explain: "Unless asked with --socket-errors=on, logger does not report a missing socket when the machine was not started by systemd. The message is lost without a word."
```

```quiz
id: lf-tag
question: "ops runs  logger \"started\" , with no -t. Which command finds the message?"
options:
  - "journalctl -t logger"
  - text: "journalctl -t ops"
    correct: true
  - "journalctl -t user"
explain: "logger's tag is the user's name unless -t gives another. _COMM=logger would also find it, among every other logger message."
```

```quiz
id: lf-priority
question: "Which messages does  journalctl -p warning  show?"
options:
  - "Only those at warning"
  - text: "Those at warning, err, crit, alert and emerg"
    correct: true
  - "Those at warning, notice, info and debug"
explain: "-p shows that priority and every more serious one, numbers 0 to 4 here. -p warning..warning shows warning alone."
```

```quiz
id: lf-case
question: "Your script logged  Disk full . Which of these finds it?"
options:
  - "journalctl -g DISK"
  - text: "journalctl -g disk"
    correct: true
  - "Both"
explain: "A pattern all in small letters matches either case. One with a capital matches as written, so DISK misses Disk. --case-sensitive=no matches either way."
```

```quiz
id: lf-status
question: "What does  systemd-cat -t job ./job.sh; echo $?  print, when job.sh exits with status 3?"
options:
  - "0, systemd-cat's own status"
  - text: "3, job.sh's status"
    correct: true
  - "Nothing: systemd-cat sends echo's output to the journal too"
explain: "systemd-cat runs the command and exits with its status. In ./job.sh | systemd-cat -t job the status would be systemd-cat's, and only the standard output would be logged."
```

```mistakes
- **Trusting `logger` in a container.** With no `/dev/log` it drops every message and exits with status 0. Use `--socket-errors=on` where it matters.
- **No `-t`.** Every message is logged under your user name, mixed with every other one. Tag each script's messages with its name.
- **Everything at `notice`.** Then `journalctl -p err` finds none of the failures. Log failures at `err`, warnings at `warning`, and the rest at `info`.
- **A message that starts with `-`.** `logger` reads it as an option. Put `--` before it.
- **`COMMAND | systemd-cat`.** The errors are left out, and the status is `systemd-cat`'s. Give it the command: `systemd-cat -t TAG COMMAND`.
- **`journalctl` with `sudo` every time.** It logs every use, and gives far more than reading needs. Join `systemd-journal`, and log in again: a new group does not reach a shell that is already running.
- **Reading the journal before the writers finish.** A script that logs through `>(systemd-cat …)` may end before its last lines are in. Wait a moment.
```

## Practice

These tasks work in the lab machine. Each one's setup stops it first, so it starts fresh, with cron stopped. Make the change with `lab` and `sudo`, or from the node with `lab run`, which runs a command as root in the machine, then press **Check my work**.

```task
id: lf-missing
title: Report missing files to the journal
goal: |
  `~/lab/automation/logging-from-scripts/check-files.sh LIST` reads file names from LIST, one a line, and prints `missing: NAME` for each one that does not exist, exiting with status 1 if any is missing. It is about to run from cron. Change it to log each `missing: NAME` to the journal instead, with the tag `check-files` and the priority `err`, and to print nothing on standard output. Its exit statuses stay as they are.
setup: |
  lab stop
  mkdir -p /home/learner/lab/automation/logging-from-scripts
  cd /home/learner/lab/automation/logging-from-scripts
  printf '%s\n' '#!/bin/bash' '# check-files.sh: checks that each file named in LIST exists, and reports the missing ones' 'list=${1:?usage: check-files.sh LIST}' 'st=0' 'while read -r f; do' '  if [ ! -e "$f" ]; then echo "missing: $f"; st=1; fi' 'done < "$list"' 'exit $st' > check-files.sh
  chmod 755 check-files.sh
hints:
  - '`logger -t TAG -p PRIORITY "MESSAGE"` logs one message.'
  - 'The priority is `err`, or `user.err`.'
  - '`journalctl -t check-files -p err -o cat` shows what it logged.'
checks:
  - name: it prints nothing on standard output, and exits with status 1 when a file is missing and 0 when none is
    run: |
      lab run 'cd /home/learner/lab/automation/logging-from-scripts && printf "%s\n" /etc/hostname /nowhere/gone > /tmp/lf-list && printf "%s\n" /etc/hostname > /tmp/lf-all && a=$(runuser -u learner -- ./check-files.sh /tmp/lf-list 2>/dev/null); s=$?; b=$(runuser -u learner -- ./check-files.sh /tmp/lf-all 2>/dev/null); t=$?; echo "missing: status $s, $(printf %s "$a" | wc -c) bytes; none missing: status $t"'
    expect: "missing: status 1, 0 bytes; none missing: status 0"
  - name: each missing file is in the journal as missing NAME, tagged check-files, at priority err
    run: |
      lab run 'cd /home/learner/lab/automation/logging-from-scripts && m=/nowhere/gone-$$ && printf "%s\n" /etc/hostname "$m" > /tmp/lf-list && runuser -u learner -- ./check-files.sh /tmp/lf-list >/dev/null 2>&1; sleep 0.5; journalctl -t check-files PRIORITY=3 -o cat | grep -cxF "missing: $m"'
    expect: "1"
solution: |
  lab run "sed -i 's/echo \"missing: \$f\"/logger -t check-files -p err -- \"missing: \$f\"/' /home/learner/lab/automation/logging-from-scripts/check-files.sh"
  lab run 'grep -n logger /home/learner/lab/automation/logging-from-scripts/check-files.sh'
```

```task
id: lf-cron-errors
title: A job's output, with its errors apart
goal: |
  In the lab machine, cron runs learner's job `~/lab/automation/logging-from-scripts/tick.sh` every minute, which prints a line on standard output and another on standard error, and there is no mail system. Change learner's crontab so that both go to the journal with the tag `tick`: the standard output at priority `info`, and the errors at priority `err`. Keep the one job, every minute.
setup: |
  lab stop
  mkdir -p /home/learner/lab/automation/logging-from-scripts
  printf '%s\n' '#!/bin/sh' '# tick.sh: says it ran, and complains' 'echo tick' 'echo "tock failed" >&2' > /home/learner/lab/automation/logging-from-scripts/tick.sh
  chmod 755 /home/learner/lab/automation/logging-from-scripts/tick.sh
  lab run "systemctl start cron && echo '* * * * * \$HOME/lab/automation/logging-from-scripts/tick.sh' | crontab -u learner -"
  # cron tells a changed crontab by its time, to the second: an edit made in the same second as
  # the table it loaded goes unseen, and the old one goes on running. End in the next second
  s=$(date +%s); while [ "$(date +%s)" = "$s" ]; do sleep 0.1; done
hints:
  - '`systemd-cat` runs a command with its output in the journal.'
  - 'Its `--stderr-priority` sets the errors'' priority apart. Standard output is `info` unless `-p` says otherwise.'
  - 'Edit the line with `crontab -e`, or replace the crontab with `echo LINE | crontab -`.'
checks:
  - name: learner's crontab has one job, every minute, that runs tick.sh
    run: lab run 'crontab -u learner -l 2>&1 | grep -v "^[[:space:]]*#" | grep tick.sh | grep -cE "^[[:space:]]*\*[[:space:]]+\*[[:space:]]+\*[[:space:]]+\*[[:space:]]+\*[[:space:]]"'
    expect: "1"
  - name: at its next run, tick reaches the journal at info and tock failed at err, within 75 seconds
    timeout: 120
    run: |
      lab run 'c() { journalctl -t tick PRIORITY=$1 -o cat | grep -cxF "$2"; }; a=$(c 6 tick); b=$(c 3 "tock failed"); i=0; while [ "$(c 3 "tock failed")" -le "$b" ] && [ "$(c 6 tick)" -le "$a" ] && [ $i -lt 75 ]; do sleep 1; i=$((i + 1)); done; sleep 2; echo "info: $(( $(c 6 tick) - a )) new, err: $(( $(c 3 "tock failed") - b )) new"'
    expect: "info: 1 new, err: 1 new"
solution: |
  lab run "echo '* * * * * systemd-cat -t tick --stderr-priority=err \$HOME/lab/automation/logging-from-scripts/tick.sh' | crontab -u learner -"
  lab run 'crontab -u learner -l'
```

```task
id: lf-reader
title: A reader for the journal
goal: |
  The lab machine has an account, ops, which looks after the jobs and needs to read the whole journal, every program's messages and not only its own, without `sudo`. Give ops that right, and no right to `sudo`.
setup: |
  lab stop
  lab run 'useradd -m ops'
hints:
  - 'root and the members of one group may read the whole journal.'
  - 'In the lab machine that group is `systemd-journal`. `adm` works on an installed Ubuntu, and not here.'
  - '`usermod -aG GROUP USER` adds a user to a group, keeping the others.'
checks:
  - name: ops reads a message root logged
    run: lab run 't=lf-reader-$$; logger -t $t "for ops"; sleep 0.5; cd / && runuser -u ops -- journalctl -t $t -o cat 2>&1 | tail -n 1'
    expect: for ops
  - name: ops is not in sudo
    run: lab run 'id -nG ops | tr " " "\n" | grep -cx sudo'
    expect: "0"
solution: |
  lab run 'usermod -aG systemd-journal ops'
  lab run 'id ops'
```
