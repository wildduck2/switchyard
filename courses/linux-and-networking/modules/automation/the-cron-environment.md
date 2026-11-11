---
id: the-cron-environment
title: The cron environment
summary: "Find out why a script that works in your terminal fails from cron, in the lab machine. See the few variables a job gets, where its PATH comes from, and what having no terminal means; watch cron throw output away with no mail system, and read it as mail through a stand-in; reproduce a job's world with env -i; and fix a job with PATH, SHELL and MAILTO lines, \\% for a percent sign, and output sent to a log of your own."
minutes: 50
objectives:
  - List the variables a cron job starts with, say where its `PATH` comes from, and say what a job without a terminal cannot do
  - Run a command in a job's environment with `env -i`, to see it fail without waiting for cron
  - Set `PATH`, `SHELL` and `MAILTO` in a crontab, and say why `PATH=$HOME/bin:$PATH` there does not work
  - Write a `%` in a job as `\%`, and say what an unescaped one does
  - Say where a job's output goes, read the mail cron sends, and keep the output in a log file instead
sources:
  - title: "crontab(5)"
    url: https://manpages.debian.org/unstable/cron/crontab.5.en.html
  - title: "cron(8)"
    url: https://manpages.debian.org/unstable/cron/cron.8.en.html
  - title: "pam_env(8)"
    url: https://manpages.debian.org/unstable/libpam-modules/pam_env.8.en.html
  - title: "environ(7)"
    url: https://man7.org/linux/man-pages/man7/environ.7.html
  - title: "LPIC-1 objectives 107.2"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "Debian Wiki: Exim"
    url: https://wiki.debian.org/Exim
    kind: docs
    note: "Debian's own notes on the mail system it suggests for a machine that only has to send its users' and cron's mail, with the questions its setup asks."
---

## Works in the terminal, fails from cron

You write a script, run it, and it works. You put it in your crontab, and nothing happens: no output, no error, no file. It is the most common cron question there is, and it has three answers:

- **The environment.** A job starts with a handful of variables, not yours. `PATH` is shorter, and nothing from your `~/.profile` or `~/.bashrc` is there.
- **No terminal.** Nobody types, nobody reads, and the job starts in your home folder.
- **The output.** cron mails it to you. With no mail system, it throws it away.

This lesson shows each one, and how to fix it. It works in the lab machine, as this module's first lesson did. Start it, and start cron:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo systemctl start cron

$ mkdir -p ~/lab/automation/the-cron-environment; cd ~/lab/automation/the-cron-environment
```

Every command below runs in `lab1`, until the last `exit`.

## What a job gets

Install a crontab with two jobs. The first writes down the job's variables, its terminal and its folder. The second prints a line, and fails, and sends both to wherever cron sends a job's output:

```sh runnable
crontab - <<'EOF'
* * * * * { env; tty; pwd; } > $HOME/lab/automation/the-cron-environment/job-env.txt 2>&1
* * * * * echo "hello from cron"; ls /nowhere
EOF
```

`crontab -` reads the crontab from standard input, and the here-document gives it two lines. Wait for the next minute:

```console runnable
$ sleep $((63 - $(date +%-S)))

$ cat job-env.txt
HOME=/home/learner
LOGNAME=learner
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/usr/games:/usr/local/games:/snap/bin
SHELL=/bin/sh
PWD=/home/learner
not a tty
/home/learner
```

That is all the job had:

- **`HOME`** and **`LOGNAME`**, from your account. Not `USER`: a script that reads `$USER` gets nothing.
- **`SHELL=/bin/sh`**, whatever your account's shell is. cron runs each job's line with `/bin/sh -c`, which on Ubuntu is dash, as [[scripting-in-depth]] showed.
- **`PATH`**, shown below.
- **`PWD`**, the current folder: your home folder, not the folder you were in when you installed the job.
- **`not a tty`**: `tty` names the terminal on standard input, and there is none.

Compare that with your terminal:

```console runnable
$ env | wc -l
24

$ env | cut -d= -f1 | sort | comm -23 - <(grep = job-env.txt | cut -d= -f1 | sort) | fmt -w 72
INVOCATION_ID LANG LESSCLOSE LESSOPEN LS_COLORS MAIL
MEMORY_PRESSURE_WATCH MEMORY_PRESSURE_WRITE OLDPWD SHLVL
SWITCHYARD_MOTD SYSTEMD_EXEC_PID TERM USER XDG_RUNTIME_DIR
XDG_SESSION_CLASS XDG_SESSION_ID XDG_SESSION_TYPE _
```

**`comm -23`** prints the lines of its first input that the second does not have: the names your terminal has and the job did not. **`fmt`** fills them into lines. Some of the missing ones change what programs do:

- **No `TERM`.** A program that draws on the screen, such as `top` or `less`, has no terminal to draw on, and fails or prints plain text.
- **No `LANG`.** Programs fall back to the C locale: English messages, ASCII only, and `sort` sorting by byte. A script that handles names with `é` in them may work in your terminal and not from cron.
- **Nothing you export.** Variables set in `~/.profile` or `~/.bashrc` are not there, because no login and no interactive shell ran.

And with no terminal, nothing can be asked. A command that waits for a password, or for `y`, waits for an input that is empty, and gets nothing.

## Where the PATH comes from

The job's `PATH` is not cron's own. cron starts each job as a short login, through **PAM**, the library Linux logins go through, and its module **pam_env** reads **`/etc/environment`**:

```console runnable
$ cat /etc/environment
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/usr/games:/usr/local/games:/snap/bin"
```

That is the job's `PATH`, word for word. Your terminal starts from the same file, and then your login's `~/.profile` adds to it. [[files-and-directories]] showed that it puts `~/.local/bin` first when the folder exists, for programs of your own. Make one, a program that prints the time in one fixed form:

```sh runnable
mkdir -p ~/.local/bin
cat > ~/.local/bin/stamp <<'EOF'
#!/bin/sh
# stamp: prints the date and the time, to the minute
date '+%Y-%m-%d %H:%M'
EOF
chmod +x ~/.local/bin/stamp
```

`~/.profile` runs at login, so log in again for `~/.local/bin` to be on your `PATH`:

```console runnable
$ exit
logout

$ lab
Ubuntu 26.04 LTS

$ cd ~/lab/automation/the-cron-environment

$ echo "$PATH"
/home/learner/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/usr/games:/usr/local/games:/snap/bin

$ stamp
2026-10-28 19:06
```

Your terminal finds `stamp`. A job will not.

## Where the output goes

The second job printed a line and an error. cron collects whatever a job writes to standard output and standard error, and **mails** it to the crontab's owner. Look in the journal:

```console runnable
$ sudo journalctl -u cron | grep -v pam_ | tail -n 3
Oct 28 19:06:01 lab1 CRON[142]: (learner) CMD (echo "hello from cron"; ls /nowhere)
Oct 28 19:06:01 lab1 CRON[141]: (learner) CMD ({ env; tty; pwd; } > $HOME/lab/automation/the-cron-environment/job-env.txt 2>&1)
Oct 28 19:06:01 lab1 CRON[137]: (CRON) info (No MTA installed, discarding output)
```

**MTA** is a mail transfer agent: the program that takes mail and delivers it, such as Postfix or Exim. This machine has none, so cron threw the output away. On a server with none, every job's errors go the same way, and a job fails for months with nobody told.

cron hands a job's output to the program **`/usr/sbin/sendmail`**, the name every mail system provides, whichever it is. [[email]] sets up a real one, Postfix. Until then, put a stand-in there, a script that does just enough: it writes down how cron called it, and appends each message to the recipient's mailbox in `/var/mail`:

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
sudo useradd -m ops
for u in learner ops; do sudo install -m 662 -o "$u" -g mail /dev/null "/var/mail/$u"; done
```

- **`for to; do :; done`** loops over the script's arguments and does nothing, `:`, so that `to` is the last one when it ends.
- **`msg=$(cat)`** reads the whole message, and one `printf` appends it, with a line `From cron` and the date before it: a mailbox file is the messages one after another, each starting with a line that begins `From `. Jobs that start in the same minute mail at the same moment, and a message written in pieces would mix with another's.
- **The mailboxes** are made for learner, and for a second account, ops, for later. A real mail system writes them as itself, and they are `rw-rw----`. The stand-in runs as whoever the job runs as, so these let anyone write. Not on a real machine.

Wait a minute, and read your mail:

```console runnable
$ sleep $((63 - $(date +%-S)))

$ cat /var/tmp/sendmail.log
-FCronDaemon -i -B8BITMIME -oem learner

$ cat /var/mail/learner
From cron Wed Oct 28 19:07:01 UTC 2026
From: root (Cron Daemon)
To: learner
Subject: Cron <learner@lab1> echo "hello from cron"; ls /nowhere
MIME-Version: 1.0
Content-Type: text/plain; charset=UTF-8
Content-Transfer-Encoding: quoted-printable
X-Cron-Env: <SHELL=/bin/sh>
X-Cron-Env: <HOME=/home/learner>
X-Cron-Env: <LOGNAME=learner>

hello from cron
ls: cannot access '/nowhere': No such file or directory

```

- **The arguments** are the ones every sendmail takes: `-F` is the sender's name, `CronDaemon`; `-i` keeps a line holding a single `.` from ending the message; `-B8BITMIME` says the body may hold any bytes; `-oem` reports a failure by mail; and last comes whom it is for, `learner`.
- **`Subject:`** names the user, the machine and the command, so a mailbox full of these says which job wrote which.
- **`X-Cron-Env:`** lines are the variables cron itself set for the job. `PATH` is not among them, since PAM set it.
- **`Content-Transfer-Encoding: quoted-printable`** is how the body is written. A line longer than 76 characters is cut, with an `=` at the end of each piece, and an `=` in the text is written `=3D`. A mail program puts it back together; `cat` shows it as it is.
- **The body** is everything the job printed, standard output and errors together.

Only a job that prints something sends mail. The first job sent everything to a file, so it sent none.

From now on, Bash may print `You have mail in /var/mail/learner` before a prompt. It looks at the mailbox named in the variable `MAIL` once a minute, and says so when mail has come since it last looked.

## Running a command as a job would

Now give cron a real script. This one counts the lines of a file, and writes down the time it did, with `stamp`:

```sh runnable
cat > count.sh <<'EOF'
#!/bin/bash
# count.sh: appends the time and the number of lines in notes.txt to counts.txt
echo "$(stamp) $(wc -l < notes.txt)" >> counts.txt
EOF
chmod +x count.sh
printf 'milk\nbread\neggs\n' > notes.txt
```

```console runnable
$ ./count.sh

$ cat counts.txt
2026-10-28 19:07 3
```

It works. Before you install it, run it the way cron would. You need not wait a minute to find out: `job-env.txt` holds the variables the job had, and **`env -i`** starts a command with no variables but the ones you give it, from [[the-command-line]]:

```console runnable
$ env -i $(grep = job-env.txt) /bin/sh -c 'cd && ~/lab/automation/the-cron-environment/count.sh'
/home/learner/lab/automation/the-cron-environment/count.sh: line 3: stamp: command not found
/home/learner/lab/automation/the-cron-environment/count.sh: line 3: notes.txt: No such file or directory

$ cat -A ~/counts.txt
 $

$ rm ~/counts.txt
```

`$(grep = job-env.txt)` puts the job's five variables on the command line, `/bin/sh -c` runs the line as cron does, and `cd` goes to the home folder first, as cron does. Two things broke:

- **`stamp: command not found`.** `~/.local/bin` is not on the job's `PATH`.
- **`notes.txt: No such file or directory`.** The script names `notes.txt` and `counts.txt` without a folder, so it looked in the folder it ran in, your home folder. It even wrote a line to `~/counts.txt` there: `cat -A` ends each line with a `$`, and this one holds a single space, the one between two empty answers.

Test every job like this before you install it, and again when it does not work.

## Variables in a crontab

A crontab may set variables, on lines of their own of the form `NAME=value`, for the jobs below them. Try the fix that looks right, adding `~/.local/bin` to the `PATH`:

```sh runnable
crontab - <<'EOF'
PATH=$HOME/.local/bin:$PATH
* * * * * $HOME/lab/automation/the-cron-environment/count.sh
* * * * * echo {1..3}
EOF
: > /var/mail/learner
```

The second job uses Bash's braces, which [[the-command-line]] showed print `1 2 3`. `: > FILE` empties the mailbox, so that only new mail is in it. Wait, and read:

```console runnable
$ sleep $((63 - $(date +%-S)))

$ cat /var/mail/learner
From cron Wed Oct 28 19:08:01 UTC 2026
From: root (Cron Daemon)
To: learner
Subject: Cron <learner@lab1> echo {1..3}
MIME-Version: 1.0
Content-Type: text/plain; charset=UTF-8
Content-Transfer-Encoding: quoted-printable
X-Cron-Env: <PATH=$HOME/.local/bin:$PATH>
X-Cron-Env: <SHELL=/bin/sh>
X-Cron-Env: <HOME=/home/learner>
X-Cron-Env: <LOGNAME=learner>

{1..3}

From cron Wed Oct 28 19:08:01 UTC 2026
From: root (Cron Daemon)
To: learner
Subject: Cron <learner@lab1> $HOME/lab/automation/the-cron-environment/count.sh
MIME-Version: 1.0
Content-Type: text/plain; charset=UTF-8
Content-Transfer-Encoding: quoted-printable
X-Cron-Env: <PATH=$HOME/.local/bin:$PATH>
X-Cron-Env: <SHELL=/bin/sh>
X-Cron-Env: <HOME=/home/learner>
X-Cron-Env: <LOGNAME=learner>

/home/learner/lab/automation/the-cron-environment/count.sh: line 3: stamp=
: command not found
/home/learner/lab/automation/the-cron-environment/count.sh: line 3: notes=
.txt: No such file or directory

```

Both jobs went wrong, and the mail says why:

- **`PATH=$HOME/.local/bin:$PATH`**, word for word. cron does not expand variables in these lines: the value is the text after the `=`, so the job's `PATH` was that text, and no folder in it exists. Write a `PATH` line in full, every folder spelled out.
- **`{1..3}`**, not `1 2 3`. The line ran in `/bin/sh`, dash, which has no braces. `SHELL=/bin/bash` runs each line in Bash. The script itself always ran in Bash, because of its `#!` line.

The script's two errors are each cut in two, because they are longer than 76 characters, and quoted-printable ends the first piece with `=`. Joined, they read `count.sh: line 3: stamp: command not found`, since no folder in that `PATH` holds `stamp`, and `count.sh: line 3: notes.txt: No such file or directory`, since the job started in your home folder, as before. The two messages may come in either order, since both jobs ran in the same minute.

## A job that works

Fix the script first, so that it does not depend on the folder it starts in: **`cd "$(dirname "$0")"`** goes to the folder the script is in, as [[scripting-in-depth]] showed:

```sh runnable
cat > count.sh <<'EOF'
#!/bin/bash
# count.sh: appends the time and the number of lines in notes.txt to counts.txt
cd "$(dirname "$0")" || exit 1
echo "$(stamp) $(wc -l < notes.txt)" >> counts.txt
EOF
```

Then the crontab, with `SHELL` and a `PATH` in full. Add two jobs that print the time, to see one more rule:

```sh runnable
crontab - <<'EOF'
SHELL=/bin/bash
PATH=/home/learner/.local/bin:/usr/local/bin:/usr/bin:/bin
* * * * * $HOME/lab/automation/the-cron-environment/count.sh
* * * * * echo {1..3}
* * * * * echo "it is $(date +%H:%M)"
* * * * * echo "it is $(date +\%H:\%M)"
EOF
: > /var/mail/learner
```

```console runnable
$ sleep $((63 - $(date +%-S)))

$ tail -n 1 counts.txt
2026-10-28 19:09 3

$ grep -v -e '^X-Cron-Env' -e '^MIME' -e '^Content-' -e '^To:' /var/mail/learner
From cron Wed Oct 28 19:09:02 UTC 2026
From: root (Cron Daemon)
Subject: Cron <learner@lab1> echo "it is $(date +

/bin/bash: -c: line 2: unexpected EOF while looking for matching `)'

From cron Wed Oct 28 19:09:02 UTC 2026
From: root (Cron Daemon)
Subject: Cron <learner@lab1> echo "it is $(date +%H:%M)"

it is 19:09

From cron Wed Oct 28 19:09:02 UTC 2026
From: root (Cron Daemon)
Subject: Cron <learner@lab1> echo {1..3}

1 2 3

```

`grep -v -e … -e …` leaves out the headers you have seen. The script wrote its line, and sent no mail, because it printed nothing. Bash printed `1 2 3`. The two time jobs differ by a backslash:

- **`%`** ends a job's command. cron runs what comes before the first `%`, and gives what comes after it to the command as standard input, each further `%` a newline. The command was `echo "it is $(date +`, which is not finished, so Bash failed.
- **`\%`** is a `%` that cron leaves alone, and `date` got `+%H:%M`.

So every `%` in a crontab line is written `\%`, and `date +%F` is the one you will meet most. A script has no such rule: put the `date` call in a script, and the crontab line needs no `\`.

## MAILTO

**`MAILTO`** says whom cron mails a job's output to. Unset, it is the crontab's owner. Set it to an account, or an address on a machine with a real mail system, and the mail goes there instead. Set it to nothing, `MAILTO=""`, and cron sends none. Like the others, it holds for the jobs below it:

```sh runnable
crontab - <<'EOF'
MAILTO=ops
* * * * * echo "this one is for ops"
MAILTO=""
* * * * * echo "this one is for nobody"
EOF
: > /var/mail/learner
```

```console runnable
$ sleep $((63 - $(date +%-S)))

$ sudo grep -e '^To:' -e 'this one' /var/mail/ops
To: ops
Subject: Cron <learner@lab1> echo "this one is for ops"
this one is for ops

$ wc -c < /var/mail/learner
0
```

ops got the first job's line. The second job's output went nowhere, and learner got nothing.

`MAILTO=""` is how you silence a job that is meant to be quiet. Use it with care: a job that fails then fails without a word, so send its output somewhere first.

## Keeping the output

Mail is one place for a job's output. A file of your own is another, and works with no mail system at all. Send both standard output and errors to the end of a log, with `>> FILE 2>&1` from [[text-processing]]:

```text
* * * * * $HOME/bin/job >> $HOME/log/job.log 2>&1
```

The order matters: `2>&1` sends errors to where standard output goes *now*, so it comes after the `>>`. Each run adds to the log, which grows for ever unless something trims it. [[logs]] shows logrotate, which does, and a later lesson in this module sends a script's messages to the system's journal with `logger`, where they are kept and trimmed for you.

The rules for a job, then:

- **Name every program by its full path, or set `PATH` in full** at the top of the crontab, or in the script.
- **Name every file by its full path**, or `cd` to the script's folder at its start.
- **Set `SHELL=/bin/bash`** for Bash in the crontab's lines, or keep the lines plain and put the work in a script with a `#!` line.
- **Write `%` as `\%`.**
- **Send the output somewhere you will read it**: a log, or `MAILTO` with a working mail system.
- **Test it as a job**, with `env -i`, before cron does.

Variables in `/etc/crontab` hold for its own jobs only. The files in `/etc/cron.d` are crontabs of their own, and set their own.

That is the lesson's work. Leave the machine, and stop it:

```console runnable
$ exit
logout

$ lab stop
```

## The commands

| To | Use |
|---|---|
| see a job's variables | a job `* * * * * env > FILE` |
| see where a job's `PATH` comes from | `cat /etc/environment` |
| run a command as a job would | `env -i $(cat FILE) /bin/sh -c 'cd && COMMAND'` |
| set a variable for the jobs below | a line `NAME=value`, with nothing expanded |
| run the lines in Bash | `SHELL=/bin/bash` |
| mail the output to someone else | `MAILTO=NAME`, or `MAILTO=""` for none |
| a `%` in a job | `\%` |
| keep the output | `COMMAND >> FILE 2>&1` |
| see whether cron mailed or threw output away | `sudo journalctl -u cron \| grep -v pam_` |

```quiz
id: ce-path-line
question: "A crontab starts with  PATH=$HOME/bin:$PATH . What PATH do its jobs get?"
options:
  - "Your home's bin folder, then the usual PATH"
  - text: "The text $HOME/bin:$PATH itself, so programs are not found by name"
    correct: true
  - "The PATH from /etc/environment, since cron ignores PATH lines"
  - "The PATH of the shell you ran crontab in"
explain: "cron does not expand anything in a variable line. Write the PATH in full: PATH=/home/learner/bin:/usr/local/bin:/usr/bin:/bin."
```

```quiz
id: ce-percent
question: "A job reads  0 1 * * * tar -czf /backup/home-$(date +%F).tgz /home . What happens?"
options:
  - "It makes /backup/home-2026-10-28.tgz each night"
  - text: "The command ends at the %, so the shell sees an unfinished $( and fails"
    correct: true
  - "cron refuses to install the line"
  - "The file is named home-%F.tgz"
explain: "cron turns the first % into the end of the command, and the rest into standard input. Write \\%F, or put the command in a script."
```

```quiz
id: ce-folder
question: "A job runs  ./clean.sh , which is in /srv/app. It worked when you ran it from /srv/app. From cron it says  ./clean.sh: not found . Why?"
options:
  - "cron cannot run scripts"
  - text: "A job starts in the home folder of the crontab's owner, not in /srv/app"
    correct: true
  - "SHELL is /bin/sh, which cannot run ./ paths"
  - "The script has no #! line"
explain: "Use the full path, /srv/app/clean.sh, and have the script cd to its own folder if it names files without one."
```

```quiz
id: ce-mta
question: "A failing job's journal line says  (CRON) info (No MTA installed, discarding output) . What happened to the job's error message?"
options:
  - "It is in /var/mail"
  - "It is in the journal, under the job's name"
  - text: "It is gone: there is no mail system to hand it to"
    correct: true
  - "cron kept it, and mails it once an MTA is installed"
explain: "cron mails a job's output through /usr/sbin/sendmail, and with no mail system there is none. Redirect the output to a log with >> FILE 2>&1, or install a mail system."
```

```quiz
id: ce-variables
question: "Which variables does a user's cron job start with on Ubuntu, before any lines in the crontab?"
options:
  - "Everything your login shell exports"
  - text: "HOME, LOGNAME, SHELL and PWD from cron, and PATH from /etc/environment"
    correct: true
  - "Only PATH"
  - "The variables in ~/.profile"
explain: "No login shell runs for a job, so ~/.profile and ~/.bashrc are not read. TERM, LANG and USER are missing too."
```

```mistakes
- **`PATH=$HOME/bin:$PATH` in a crontab.** cron expands nothing, and the `PATH` is that text. Write it in full.
- **Counting on your terminal's `PATH`.** A program in `~/.local/bin`, `~/bin` or `/opt` is not found from cron. Use the full path, or set `PATH`.
- **Names of files without a folder.** A job starts in your home folder. Use full paths, or `cd "$(dirname "$0")"` in the script.
- **Bash in a crontab line.** The line runs in `/bin/sh`: braces, `[[` and `source` fail or do something else. Set `SHELL=/bin/bash`, or put the work in a script.
- **A `%` left as it is.** It ends the command. Write `\%`.
- **Waiting for the mail on a machine with no mail system.** The journal says `No MTA installed, discarding output`. Send the output to a file.
- **`MAILTO=""` on a job that may fail.** You will never hear of it.
- **`2>&1 >> FILE`.** Errors go to where standard output was before the `>>`: the mail. Write `>> FILE 2>&1`.
- **Fixing a job by trial, a minute a try.** Run it with `env -i` and the job's variables first.
```

## Practice

These tasks work in the lab machine. Each one's setup stops it first, so it starts fresh, and then sets up a broken job. Make the change with `lab`, or from the node with `lab run`, which runs a command as root in the machine, then press **Check my work**. The checks wait up to 75 seconds for the job to run.

```task
id: ce-path
title: A program cron cannot find
goal: |
  In the lab machine, learner's crontab runs `tally` every minute, and appends its output to `~/lab/automation/the-cron-environment/tally.log`. `tally` is a program in `~/lab/automation/the-cron-environment/tools`, and the log says it is not found. Make the job work, without moving `tally` and without changing the job's line: fix it with a line of its own in the crontab.
setup: |
  lab stop
  mkdir -p /home/learner/lab/automation/the-cron-environment/tools
  printf '#!/bin/sh\necho "tally ran"\n' > /home/learner/lab/automation/the-cron-environment/tools/tally
  chmod 755 /home/learner/lab/automation/the-cron-environment/tools/tally
  rm -f /home/learner/lab/automation/the-cron-environment/tally.log
  lab run 'echo "* * * * * tally >> \$HOME/lab/automation/the-cron-environment/tally.log 2>&1" | crontab -u learner - && systemctl start cron'
  # cron tells a changed crontab by its time, to the second: an edit made in the same second as
  # the table it loaded goes unseen, and the old one goes on running. End in the next second
  s=$(date +%s); while [ "$(date +%s)" = "$s" ]; do sleep 0.1; done
hints:
  - 'Read `tally.log`: the job runs, and its shell cannot find `tally` by name.'
  - 'A `PATH=` line in a crontab holds for the jobs below it.'
  - 'cron expands nothing in a variable line, so `$PATH` and `$HOME` stay as text. Spell out every folder: the tools folder, then `/usr/local/bin:/usr/bin:/bin`.'
checks:
  - name: the job's line is still there, as it was
    run: lab run 'crontab -u learner -l | grep -c -x -F "* * * * * tally >> \$HOME/lab/automation/the-cron-environment/tally.log 2>&1"'
    expect: "1"
  - name: the crontab has a PATH line with the tools folder in it
    run: lab run 'crontab -u learner -l | grep -c "^[[:space:]]*PATH[[:space:]]*=.*/lab/automation/the-cron-environment/tools"'
    expect: "1"
  - name: tally runs, and writes "tally ran" to the log within 75 seconds
    timeout: 120
    run: |
      f=/home/learner/lab/automation/the-cron-environment/tally.log
      i=0
      until tail -n 1 "$f" 2>/dev/null | grep -qx 'tally ran' || [ $i -ge 75 ]; do sleep 1; i=$((i + 1)); done
      if tail -n 1 "$f" 2>/dev/null | grep -qx 'tally ran'; then echo "tally ran"; else echo "after 75 s the log ends with: $(tail -n 1 "$f" 2>/dev/null)"; fi
    expect: tally ran
solution: |
  lab run '{ echo PATH=/home/learner/lab/automation/the-cron-environment/tools:/usr/local/bin:/usr/bin:/bin; crontab -u learner -l; } | crontab -u learner -'
  lab run 'crontab -u learner -l'
```

```task
id: ce-mailto
title: Mail for ops
goal: |
  In the lab machine, learner's crontab has a job that prints the machine's uptime every minute, and its mail goes to learner. The lab's stand-in `sendmail` is installed, and the account `ops` has a mailbox. Make the job's mail go to ops, and no longer to learner, keeping the job.
setup: |
  lab stop
  mkdir -p /home/learner/lab/automation/the-cron-environment
  cat > /home/learner/lab/automation/the-cron-environment/sendmail <<'EOF'
  #!/bin/sh
  for to; do :; done
  msg=$(cat)
  printf 'From cron %s\n%s\n\n' "$(date)" "$msg" >> "/var/mail/$to"
  EOF
  lab run 'install -m 755 /home/learner/lab/automation/the-cron-environment/sendmail /usr/sbin/sendmail'
  lab run 'useradd -m ops && for u in learner ops; do install -m 662 -o $u -g mail /dev/null /var/mail/$u; done'
  lab run 'echo "* * * * * uptime" | crontab -u learner - && systemctl start cron'
  # cron tells a changed crontab by its time, to the second: an edit made in the same second as
  # the table it loaded goes unseen, and the old one goes on running. End in the next second
  s=$(date +%s); while [ "$(date +%s)" = "$s" ]; do sleep 0.1; done
hints:
  - '`MAILTO=NAME` on a line of its own sends the mail of the jobs below it to NAME.'
  - 'Keep the `uptime` line: add a line above it.'
checks:
  - name: the uptime job is still in learner's crontab
    run: lab run 'crontab -u learner -l | grep -v "^#" | grep -c uptime'
    expect: "1"
  - name: within 75 seconds, ops gets the uptime job's mail, and learner gets none
    timeout: 120
    run: |
      lab run 'a=$(grep -c "^Subject: Cron <learner@lab1> uptime" /var/mail/ops); b=$(grep -c "^Subject:" /var/mail/learner); i=0; while [ "$(grep -c "^Subject: Cron <learner@lab1> uptime" /var/mail/ops)" -le $a ] && [ $i -lt 75 ]; do sleep 1; i=$((i + 1)); done; echo "ops: $(( $(grep -c "^Subject: Cron <learner@lab1> uptime" /var/mail/ops) - a )) new"; echo "learner: $(( $(grep -c "^Subject:" /var/mail/learner) - b )) new"' | sed 's/^ops: [1-9][0-9]* new$/ops: new mail/'
    expect: |
      ops: new mail
      learner: 0 new
solution: |
  lab run '{ echo MAILTO=ops; crontab -u learner -l; } | crontab -u learner -'
  lab run 'crontab -u learner -l'
```

```task
id: ce-day-file
title: A date in a file name
goal: |
  In the lab machine, learner's crontab has a job meant to append `date`'s output every minute to a file named for the day, such as `~/lab/automation/the-cron-environment/day-2026-10-28.log`, with the date from `date +%F`. No file appears. Fix the job's line, so that the file for today gets a line each minute.
setup: |
  lab stop
  mkdir -p /home/learner/lab/automation/the-cron-environment
  rm -f /home/learner/lab/automation/the-cron-environment/day-*.log
  lab run 'echo "* * * * * date >> \$HOME/lab/automation/the-cron-environment/day-\$(date +%F).log" | crontab -u learner - && systemctl start cron'
  # cron tells a changed crontab by its time, to the second: an edit made in the same second as
  # the table it loaded goes unseen, and the old one goes on running. End in the next second
  s=$(date +%s); while [ "$(date +%s)" = "$s" ]; do sleep 0.1; done
hints:
  - 'Run the job with `env -i` as the lesson did, or read the journal: what does cron run when a line has a `%` in it?'
  - 'cron ends the command at the first `%` that has no `\` before it.'
checks:
  - name: within 75 seconds, today's file gets a new line from date
    timeout: 120
    run: |
      f=/home/learner/lab/automation/the-cron-environment/day-$(date +%F).log
      n=$(cat "$f" 2>/dev/null | wc -l)
      i=0
      while [ "$(cat "$f" 2>/dev/null | wc -l)" -le "$n" ] && [ $i -lt 75 ]; do sleep 1; i=$((i + 1)); done
      if [ "$(cat "$f" 2>/dev/null | wc -l)" -gt "$n" ]; then echo "a line arrived"; else echo "no new line in $f after 75 s"; fi
    expect: a line arrived
  - name: the job still appends date to a file named with date +%F
    run: lab run 'crontab -u learner -l | grep -v "^#" | grep -c -E "date >>.*day-.*date [^ ]*\+[^ ]*F"'
    expect: "1"
solution: |
  lab run "crontab -u learner -l | sed 's/%F/\\\\%F/' | crontab -u learner -"
  lab run 'crontab -u learner -l'
```
