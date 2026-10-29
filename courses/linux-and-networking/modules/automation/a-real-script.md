---
id: a-real-script
title: A real script
summary: "Put this module and the last one together in a backup script that runs every night with no one watching. Read its options with getopts, check its arguments, take a lock, write the archive under a temporary name and check it, keep the newest copies and remove the rest, log to the journal, name the line that failed, clean up however it ends, and stay quiet when it works. Then install it for root in the lab machine, run it from /etc/cron.d, and see cron mail root the night it fails."
minutes: 50
objectives:
  - Say what a script that runs unattended must do that one run by hand need not, and which part of this module and the last one does each
  - Read a script's options with `getopts`, check its arguments, and end with status 2 and a usage line when they are wrong
  - Write an archive under a temporary name in its own folder, check it with `tar -t`, and rename it in one step, before any old copy is removed
  - Keep the newest KEEP archives, with names that sort by date, remove the rest, and show with a dry run what would go
  - Make a script quiet when it works and loud when it fails, logging both, so that cron mails only its failures
  - Install a script for root in `/usr/local/sbin`, owned by root and writable by no one else, and run it from `/etc/cron.d` with `MAILTO=root`
  - Say which shell runs a cron job's line and which runs the script, and why `sh SCRIPT` is the wrong way to run a Bash script
sources:
  - title: "bash(1): getopts, set, trap"
    url: https://man7.org/linux/man-pages/man1/bash.1.html
  - title: "tar(1)"
    url: https://man7.org/linux/man-pages/man1/tar.1.html
  - title: "flock(1)"
    url: https://man7.org/linux/man-pages/man1/flock.1.html
  - title: "execve(2): interpreter scripts"
    url: https://man7.org/linux/man-pages/man2/execve.2.html
  - title: "crontab(5)"
    url: https://manpages.debian.org/unstable/cron/crontab.5.en.html
  - title: "Filesystem Hierarchy Standard 3.0: /usr/local"
    url: https://refspecs.linuxfoundation.org/FHS_3.0/fhs/ch04s09.html
  - title: "LPIC-1 objective 105.2"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
  - title: "LPIC-2 objective 206.2"
    url: https://www.lpi.org/our-certifications/exam-201-202-objectives/
resources:
  - title: "BashGuide: practices"
    url: https://mywiki.wooledge.org/BashGuide/Practices
    kind: docs
    note: "Habits for scripts that others will run: quoting, choosing the shell, error checking, and not parsing ls, which this lesson's rotation keeps to."
---

## A script no one watches

A script you run by hand has you watching it. You see its errors, you notice when it hangs, and you run it again when it fails. At 02:30 no one is watching. The script must do for itself what you would have done:

| It must | With | From |
|---|---|---|
| take options, and refuse wrong ones with a usage line | `getopts`, `exit 2` | [[scripting-in-depth]] |
| stop at the first failure, and say which line | `set -Eeuo pipefail`, a trap on `ERR` | [[scripting-in-depth]] |
| run one copy at a time | `flock` | this module's locking lesson |
| never leave half an archive where a whole one should be | `mktemp`, then `mv` | this module's locking lesson |
| remove old copies only once the new one is checked | the order of its steps | this lesson |
| say what it did, somewhere you can look | `logger` | this module's logging lesson |
| print nothing when it works, so cron mails only failures | `[ -t 2 ]` | this lesson |
| leave nothing behind, however it ends | a trap on `EXIT` | [[scripting-in-depth]] |

This lesson puts all of it in one script that backs up a folder, and then runs it every night as root. The script is written and tried in the node, and scheduled in the lab machine, where cron and the journal run. Make a folder, and a little to back up:

```console runnable
$ mkdir -p ~/lab/automation/a-real-script; cd ~/lab/automation/a-real-script

$ mkdir -p data/photos; echo "buy milk" > data/todo.txt; echo "the plan" > data/notes.txt; echo "a cat" > data/photos/cat.txt
```

## The script

Here it is whole. The sections after it take it part by part:

```sh runnable
cat > backup.sh <<'EOF'
#!/bin/bash
# backup.sh [-n] [-k KEEP] SOURCE DEST: archives the folder SOURCE into the folder DEST,
# as NAME-DATE-TIME.tar.gz, and keeps the newest KEEP archives there, 7 unless -k says.
# -n shows what it would do, and does nothing. It prints only errors, unless on a terminal.
set -Eeuo pipefail
name=${0##*/}

usage() {
  echo "usage: $name [-n] [-k KEEP] SOURCE DEST" >&2
  exit 2
}

log() {
  # log LEVEL MESSAGE: to the journal, and to standard error for an error or on a terminal
  logger -t backup -p "user.$1" -- "$2" || true
  if [ "$1" = err ] || [ -t 2 ]; then
    echo "$name: $2" >&2
  fi
}

keep=7 dry=no
while getopts ":nk:" opt; do
  case $opt in
    n) dry=yes ;;
    k) keep=$OPTARG ;;
    :) echo "$name: -$OPTARG needs a value" >&2; usage ;;
    *) echo "$name: no option -$OPTARG" >&2; usage ;;
  esac
done
shift $((OPTIND - 1))
[ $# -eq 2 ] || usage
case $keep in
  "" | *[!0-9]* | 0*) echo "$name: KEEP is a whole number above 0, not $keep" >&2; usage ;;
esac
src=$1 dest=$2
[ -d "$src" ] || { log err "no folder $src"; exit 1; }
[ -d "$dest" ] || { log err "no folder $dest"; exit 1; }
base=$(basename -- "$src")

# one backup into DEST at a time; the lock is let go when the script ends, however it ends
exec 9> "$dest/.lock"
if ! flock -n 9; then
  log err "another backup into $dest is running"
  exit 1
fi

# from here on: name the line that failed, and leave no temporary file behind
tmp=
trap 'log err "line $LINENO: $BASH_COMMAND failed with status $?"' ERR
trap 'rm -f -- "$tmp"' EXIT

# the new archive: written under a temporary name in DEST, checked, then renamed in one step
archive=$dest/$base-$(date +%Y%m%d-%H%M%S).tar.gz
if [ "$dry" = yes ]; then
  log info "would write $archive"
else
  tmp=$(mktemp -- "$dest/.$base.XXXXXX")
  tar -czf "$tmp" -C "$(dirname -- "$src")" -- "$base"
  tar -tzf "$tmp" > /dev/null
  mv -- "$tmp" "$archive"
  log info "wrote $archive"
fi

# the old archives: the names sort by date, oldest first, and all but the newest KEEP go
shopt -s nullglob
all=("$dest/$base"-*.tar.gz)
if [ "$dry" = yes ]; then all+=("$archive"); fi
for (( i = 0; i < ${#all[@]} - keep; i++ )); do
  if [ "$dry" = yes ]; then
    log info "would remove ${all[i]}"
  else
    rm -- "${all[i]}"
    log info "removed ${all[i]}"
  fi
done
EOF
chmod +x backup.sh
```

The comment at the top is what `backup.sh` takes and what it does, and it is the first thing whoever finds the script at 02:30 reads. Everything below it is one of the rows in the table above.

## Options and arguments

`set -Eeuo pipefail` is the line from [[scripting-in-depth]]: stop at a failed command (`-e`), at an unset variable (`-u`), and at a failure anywhere in a pipe (`pipefail`), and let functions use the `ERR` trap (`-E`). `name=${0##*/}` is the script's name without its folders, for every message.

**`getopts ":nk:"`** reads `-n`, and `-k` with a value, as [[scripting-in-depth]] showed. The `:` in front turns off getopts' own messages, so the script writes its own. A missing value sets `opt` to `:`, and a letter that is not an option sets it to `?`, which the `*)` catches. Every wrong use ends in `usage`, which prints the usage line on standard error and ends with **status 2**, the status commands give for a wrong use. After the loop, `shift` drops the options, and exactly two arguments must be left.

`KEEP` is checked with a `case`, as [[scripting-in-depth]] did in its last lesson. **`*[!0-9]*`** matches a value with a character in it that is not a digit: in a bracket, a `!` first means "not these". **`0*`** catches `0`, and a value such as `08` that the shell's arithmetic would read as a number in base 8 and refuse. Try each wrong use:

```console runnable
$ ./backup.sh; echo "status $?"
usage: backup.sh [-n] [-k KEEP] SOURCE DEST
status 2

$ ./backup.sh -x data backups; echo "status $?"
backup.sh: no option -x
usage: backup.sh [-n] [-k KEEP] SOURCE DEST
status 2

$ ./backup.sh data backups -k; echo "status $?"
usage: backup.sh [-n] [-k KEEP] SOURCE DEST
status 2

$ ./backup.sh -k; echo "status $?"
backup.sh: -k needs a value
usage: backup.sh [-n] [-k KEEP] SOURCE DEST
status 2

$ ./backup.sh -k 0 data backups; echo "status $?"
backup.sh: KEEP is a whole number above 0, not 0
usage: backup.sh [-n] [-k KEEP] SOURCE DEST
status 2

$ ./backup.sh data backups; echo "status $?"
backup.sh: no folder backups
status 1
```

- **`data backups -k`** stopped getopts at `data`, the first word that is not an option, so `-k` was a third argument, and there must be two.
- **`no folder backups`** is not a wrong use but a failure of the job, so it goes through `log`, at priority `err`, with status 1. There is no `backups` yet.

## A first run

Make the folder for the archives, and run it:

```console runnable
$ mkdir backups

$ ./backup.sh data backups
backup.sh: wrote backups/data-20261028-194624.tar.gz

$ ls -lA backups
total 4
-rw-r--r-- 1 learner learner   0 Oct 28 19:46 .lock
-rw------- 1 learner learner 233 Oct 28 19:46 data-20261028-194624.tar.gz

$ tar -tzf backups/data-*.tar.gz
data/
data/photos/
data/photos/cat.txt
data/notes.txt
data/todo.txt
```

- **`data-20261028-194624.tar.gz`** is the folder's name, then `date +%Y%m%d-%H%M%S`: year, month, day, hour, minute, second, largest first, with leading zeros. Names written that way sort by date, which the rotation needs. Two runs in the same second would write the same name, and the second would replace the first.
- **`-C "$(dirname -- "$src")" -- "$base"`** makes `tar` go to the folder that holds `data`, and archive `data` from there. The names in the archive are `data/…`, not the whole path of the folder, so the archive unpacks into a `data` folder wherever you are. `--` ends `tar`'s options, so a folder whose name starts with `-` is still a folder.
- **`rw-------`** is the mode `mktemp` gives its files, and the archive keeps it through `mv`: only its owner may read it, which a copy of someone's files should be.
- **`.lock`** is the file the lock is taken on, empty, as this module's locking lesson left its own. It stays.
- **`wrote …`** is printed because standard error is your terminal. It went to the journal too, but there is none in the node, so `logger` dropped it, as this module's logging lesson showed. The lab machine below has one.

### Write, check, rename

The archive is written in four steps, and the order is the point:

1. **`mktemp -- "$dest/.$base.XXXXXX"`** makes an empty file with a name no one looks for, `.data.` and six random characters, a hidden file in `backups` itself.
2. **`tar -czf "$tmp" …`** writes the archive into it. While it does, there is half an archive on the disk, under that name only.
3. **`tar -tzf "$tmp" > /dev/null`** reads the archive back. A file cut short, or one that is not a gzip archive, fails here, and `-e` stops the script.
4. **`mv -- "$tmp" "$archive"`** gives it its real name. In one folder, and so on one file system, `mv` is a rename, which happens in one step: there is never a file with the real name and half the content. Into `/tmp`, often a file system of its own, `mv` would copy the bytes instead, and the half-written file could be seen.

The old archives are looked at only after all four, so a failed run never removes the copies that came before it.

## Keeping the newest

The second half removes all but the newest KEEP archives:

- **`shopt -s nullglob`** makes a pattern that matches nothing give nothing. Without it, with no archive yet, `all` would hold the pattern itself, `backups/data-*.tar.gz`.
- **`all=("$dest/$base"-*.tar.gz)`** puts the archives in an array, as [[scripting-in-depth]] showed. Bash sorts a pattern's matches by name, which here is by date, so the oldest come first. Parsing `ls` would break on a name with a space or a newline in it. A pattern does not.
- **The loop** runs over the first `${#all[@]} - keep` of them, the number there are less the number to keep. With KEEP or fewer, it runs no times.
- **In a dry run** the new archive is not written, so its name is added to the end of the array, and the dry run counts the archives a real run would see.

Put eight older archives beside the first one. They are empty files, standing in for nights gone by, and the rotation looks only at their names:

```console runnable
$ for d in 20 21 22 23 24 25 26 27; do touch "backups/data-202610$d-023000.tar.gz"; done

$ ls backups
data-20261020-023000.tar.gz  data-20261022-023000.tar.gz  data-20261024-023000.tar.gz  data-20261026-023000.tar.gz  data-20261028-194624.tar.gz
data-20261021-023000.tar.gz  data-20261023-023000.tar.gz  data-20261025-023000.tar.gz  data-20261027-023000.tar.gz
```

Ask what keeping three would do, and then do it:

```console runnable
$ ./backup.sh -n -k 3 data backups
backup.sh: would write backups/data-20261028-194625.tar.gz
backup.sh: would remove backups/data-20261020-023000.tar.gz
backup.sh: would remove backups/data-20261021-023000.tar.gz
backup.sh: would remove backups/data-20261022-023000.tar.gz
backup.sh: would remove backups/data-20261023-023000.tar.gz
backup.sh: would remove backups/data-20261024-023000.tar.gz
backup.sh: would remove backups/data-20261025-023000.tar.gz
backup.sh: would remove backups/data-20261026-023000.tar.gz

$ ls backups | wc -l
9

$ ./backup.sh -k 3 data backups
backup.sh: wrote backups/data-20261028-194625.tar.gz
backup.sh: removed backups/data-20261020-023000.tar.gz
backup.sh: removed backups/data-20261021-023000.tar.gz
backup.sh: removed backups/data-20261022-023000.tar.gz
backup.sh: removed backups/data-20261023-023000.tar.gz
backup.sh: removed backups/data-20261024-023000.tar.gz
backup.sh: removed backups/data-20261025-023000.tar.gz
backup.sh: removed backups/data-20261026-023000.tar.gz

$ ls backups
data-20261027-023000.tar.gz  data-20261028-194624.tar.gz  data-20261028-194625.tar.gz
```

The dry run changed nothing, nine archives still, and named the seven a real run then removed: ten archives with the new one, less three. The three newest are left.

## When it fails

### A file it cannot read

Take away the read permission on one file, and run it again:

```console runnable
$ chmod 000 data/notes.txt

$ ./backup.sh -k 3 data backups; echo "status $?"
tar: data/notes.txt: Cannot open: Permission denied
tar: Exiting with failure status due to previous errors
backup.sh: line 58: tar -czf "$tmp" -C "$(dirname -- "$src")" -- "$base" failed with status 2
status 2

$ ls -A backups
.lock  data-20261027-023000.tar.gz  data-20261028-194624.tar.gz  data-20261028-194625.tar.gz

$ chmod 644 data/notes.txt
```

- **`tar`** archived the rest, said which file it could not open, and ended with status 2, which means some files are missing from the archive.
- **The `ERR` trap** named the line and the command, as [[scripting-in-depth]] showed, through `log`, so the message is in the journal as well, at `err`. `-e` then ended the script, with `tar`'s status.
- **The `EXIT` trap** removed the half-good archive under its temporary name: nothing but the three archives and `.lock` is left.
- **The old archives are all there.** The rotation never ran, so three good copies wait for the night the problem is fixed.

### A second copy

A run that takes longer than the time between two runs, on a night the disk is slow, would have two copies writing into one folder. Hold the lock from outside, as a long run would, and start one:

```console runnable
$ flock backups/.lock sleep 5 & sleep 1
[1] 50516

$ ./backup.sh data backups; echo "status $?"
backup.sh: another backup into backups is running
status 1

$ wait
[1]+  Done                       flock backups/.lock sleep 5
```

`flock -n 9` gave up at once, and the second copy ended without touching anything. The lock is on the destination's own `.lock`, since two backups into one folder are what must not happen: two into different folders may run side by side.

### Stopped half way

A big file makes the archive take a few seconds. Stop the script with `timeout` 0.3 seconds in, as a machine shutting down would with `TERM`:

```console runnable
$ head -c 100M /dev/urandom > data/big.bin

$ timeout 0.3 ./backup.sh data backups; echo "status $?"
status 124

$ ls -A backups
.lock  data-20261027-023000.tar.gz  data-20261028-194624.tar.gz  data-20261028-194625.tar.gz

$ rm data/big.bin
```

`timeout` sent `TERM` to the script and to `tar` with it, Bash ran the `EXIT` trap on the way out, and the temporary file went. 124 is `timeout`'s status for a command it stopped. Had something killed the script with `KILL`, which no trap sees, a `.data.XXXXXX` file would be left, and it would still never be taken for an archive: its name does not match `data-*.tar.gz`. The lock would go with the process, as with any lock from `flock`.

### Run with sh

The first line, `#!/bin/bash`, is read by the kernel when you run the file itself, `./backup.sh`, and it starts Bash. Name a shell before the file, and that shell runs it, and the first line is only a comment. **`/bin/sh`** on Ubuntu is dash:

```console runnable
$ sh backup.sh data backups; echo "status $?"
trap: ERR: bad trap
status 1

$ ls -l /bin/sh
lrwxrwxrwx 1 root root 4 Feb  2  2026 /bin/sh -> dash
```

- **`set -Eeuo pipefail` passed.** dash has `pipefail`, as the last lesson of [[scripting-in-depth]] showed, and it has a `-E` too, but dash's `-E` turns on emacs-style editing of the commands you type, which does nothing in a script. The same letter means something else, and nothing says so.
- **`trap … ERR`** is the first line dash refused: `ERR` is Bash's. dash stopped there, with status 1, before it wrote any archive. Its message names neither the script nor the line, so `bad trap` is the clue. Past it, the array `all=(…)` would have been a syntax error, as [[scripting-in-depth]] showed.

cron runs each job's line with `/bin/sh`, as this module's lesson on cron's environment showed, and that is not a problem: the line `/usr/local/sbin/backup /srv/data /var/backups/data` names the file, so the kernel reads its first line and starts Bash for it. Only the line itself is `sh`'s. Run a script by its path, and let its first line choose the shell.

## Quiet when it works

cron mails whatever a job prints. A job that prints `wrote …` every night sends a mail every night, and after a week no one reads them, the night it fails among them. So `log` prints an `info` message only when **`[ -t 2 ]`** is true, when standard error is a terminal, and an `err` message always. With no terminal, as under cron, a good run prints nothing:

```console runnable
$ ./backup.sh data backups > out.txt 2>&1; echo "status $?, $(wc -c < out.txt) bytes"
status 0, 0 bytes

$ ./backup.sh data nowhere > out.txt 2>&1; echo "status $?"; cat out.txt
status 1
backup.sh: no folder nowhere
```

That is what makes cron mail root only when something is wrong: no output, no mail. The journal has both, the good nights and the bad.

Last, ask ShellCheck, as [[scripting-in-depth]] did for every script:

```console runnable
$ shellcheck backup.sh; echo "status $?"
status 0
```

## Run it every night, as root

The lab machine has cron and a journal. Open it:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ cd ~/lab/automation/a-real-script
```

Every command below runs in `lab1`, until the last `exit`. `~/lab` is the same folder in both, so `backup.sh` is here.

cron mails the output of a job through `/usr/sbin/sendmail`, and this machine has no mail system. Put in the stand-in that this module's lesson on cron's environment wrote. It runs as the job's user, root here, and root may make its own mailbox:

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
```

### Install it

A script that root runs on a schedule is a program of the machine's, and goes with the others:

```console runnable
$ sudo install -m 755 backup.sh /usr/local/sbin/backup

$ ls -l /usr/local/sbin/backup
-rwxr-xr-x 1 root root 2283 Oct 28 19:46 /usr/local/sbin/backup
```

- **`/usr/local/sbin`** is for programs the machine's own administrator adds, as opposed to the ones packages install in `/usr/sbin`, and `sbin` holds those for root. Updates never touch `/usr/local`. Programs every user may run go in `/usr/local/bin`.
- **`install`** copies the file and sets its mode in one step. Run with `sudo`, the copy is root's: `root root`.
- **`rwxr-xr-x`** lets only root change it. That matters more than anything else here: a script that root runs, and that another user can write to, runs that user's commands as root the next night. The same goes for every folder on its path.
- **No `.sh`.** A command's name says what it does, not what it is written in. If it is ever rewritten in another language, nothing that runs it changes.
- **No setuid.** The bit does nothing on a script, as [[users-and-permissions]] showed. cron runs it as root, and that is the only way it needs.

Make a folder to back up, and one for the archives:

```console runnable
$ sudo mkdir -p /srv/data /var/backups/data

$ echo "the accounts" | sudo tee /srv/data/accounts.txt
the accounts
```

### Schedule it

A job of the machine's own goes in a file of its own in `/etc/cron.d`, with the user field, as this module's first lesson showed. For the lesson it runs every minute. A real one runs at night, `30 2 * * *`, at 02:30:

```sh runnable
cat > backup.cron <<'EOF'
# /etc/cron.d/backup: /srv/data into /var/backups/data, keeping a week of archives
MAILTO=root
* * * * * root /usr/local/sbin/backup /srv/data /var/backups/data
EOF
sudo install -m 644 backup.cron /etc/cron.d/backup
```

- **`MAILTO=root`** sends the job's output to root. A job that runs as root mails root anyway, and the line says so where the next person will look, and keeps it so if the user field changes. It applies to the jobs below it in the file.
- **`/etc/cron.d/backup`** is root's and `rw-r--r--`, and its name has no dot, or cron would pass it by.
- **The line** names the script by its full path, so `PATH` does not matter, and gives it its two folders, so where cron starts it does not matter either. KEEP is the default, 7.

Start cron, and wait for the next minute:

```console runnable
$ sudo systemctl start cron

$ sleep $((63 - $(date +%-S)))

$ sudo ls /var/backups/data
data-20261028-194701.tar.gz

$ sudo journalctl -t backup -o cat
wrote /var/backups/data/data-20261028-194701.tar.gz

$ cat /var/tmp/sendmail.log
cat: /var/tmp/sendmail.log: No such file or directory
```

The job ran, wrote its archive, and logged it, and cron had nothing to mail: `sendmail` was never called. A night that works sends nothing.

### The night it fails

Move the folder away, as a disk that did not mount would, and wait for the next run:

```console runnable
$ sudo mv /srv/data /srv/data.away

$ sleep $((63 - $(date +%-S)))

$ sudo journalctl -t backup -p err -o cat
no folder /srv/data

$ sudo grep -E '^(To|Subject):|^backup:' /var/mail/root
To: root
Subject: Cron <root@lab1> /usr/local/sbin/backup /srv/data /var/backups/data
backup: no folder /srv/data
```

The error went to the journal at `err`, and to standard error, which cron collected and mailed to root. The message starts with `backup:`, the name the script was run by. On a machine with a real mail system, [[email]], `root` is an alias that sends to an administrator's own address, and this mail is the one they read in the morning.

Remove the job, leave the machine, and stop it:

```console runnable
$ sudo rm /etc/cron.d/backup

$ exit
logout

$ lab stop
```

## The commands

| To | Use |
|---|---|
| refuse a wrong use | a usage line on standard error, `exit 2` |
| check a number | `case $n in "" \| *[!0-9]* \| 0*) …` |
| name archives so they sort by date | `NAME-$(date +%Y%m%d-%H%M%S).tar.gz` |
| archive a folder by its own name | `tar -czf FILE -C "$(dirname -- "$src")" -- "$(basename -- "$src")"` |
| check an archive | `tar -tzf FILE > /dev/null` |
| replace a file in one step | `mktemp` in the same folder, then `mv` |
| keep the newest K | `shopt -s nullglob`, an array of the matches, remove the first `${#all[@]} - K` |
| print only on a terminal | `if [ -t 2 ]; then echo … >&2; fi` |
| install a script for root | `sudo install -m 755 FILE /usr/local/sbin/NAME` |
| schedule it, mailing root | `MAILTO=root` and `M H * * * root /usr/local/sbin/NAME ARGS` in `/etc/cron.d/NAME` |

```quiz
id: ar-order
question: "A backup script removes the oldest archive, then writes the new one. One night the disk fills while it writes. What is left?"
options:
  - "The same archives as the night before"
  - text: "One good archive fewer, and a broken one with the newest name"
    correct: true
  - "Nothing changes, since set -e stops the script"
explanation: "The old archive went before the new one was written, and set -e stopped the script after the failed write, leaving the broken file. Write under a temporary name, check it, rename it, and only then remove old ones."
```

```quiz
id: ar-noisy
question: "A job prints \"backup done\" every night, and cron mails it to root. What is the trouble?"
options:
  - "None: root knows it ran"
  - text: "A mail every night, and soon no one reads them, the night it fails among them"
    correct: true
  - "cron refuses to mail more than once a day"
explanation: "Print only errors, and log the rest. Then a mail from the job means something is wrong."
```

```quiz
id: ar-sh
question: "/usr/local/sbin/backup starts with #!/bin/bash. sh /usr/local/sbin/backup fails with trap: ERR: bad trap, and /usr/local/sbin/backup works. Why?"
options:
  - "The file is not executable"
  - text: "sh, which is dash, ran it, and the #! line was only a comment. Run alone, the kernel read #!/bin/bash and started Bash"
    correct: true
  - "cron has changed SHELL"
explanation: "The first line chooses the shell only when the file itself is run. A shell named before the file reads it as a script of its own."
```

```quiz
id: ar-owner
question: "/etc/cron.d/backup runs /usr/local/sbin/backup as root every night. The script is learner's, rwxr-xr-x. What is wrong?"
options:
  - "Nothing: only root runs it"
  - text: "learner can change it, and what learner writes in it runs as root the next night"
    correct: true
  - "cron will not run a file that is not root's"
explanation: "A script root runs must be root's, and writable by no one else, and so must the folders on its path."
```

```quiz
id: ar-tmpdir
question: "Why does the script make its temporary file in the archives' folder, not in /tmp?"
options:
  - "/tmp is emptied at every boot"
  - text: "mv within one file system is a rename, in one step. Across file systems mv copies, and half an archive could be seen under the real name"
    correct: true
  - "mktemp cannot make files in /tmp"
explanation: "A rename never shows a file half written. That holds only inside one file system, so the temporary file goes beside its final name."
```

```mistakes
- **Removing old copies first.** A failed run then leaves fewer good copies, and a broken one. Write, check, rename, and remove last.
- **Writing straight to the final name.** A run stopped half way leaves half an archive that looks like a whole one. Write under a temporary name, and `mv`.
- **A job that talks when it works.** Every run mails root, and the mails stop being read. Print only errors, and log the rest.
- **Parsing `ls` to find the old archives.** A name with a space or a newline breaks it. Use a pattern into an array, with `nullglob`.
- **Names that do not sort.** `data-28-10-2026` puts the 1st of every month before the 2nd. Write the date largest part first, with leading zeros.
- **`sh SCRIPT` for a Bash script.** The `#!` line is ignored, and dash runs it. Run it by its path.
- **A root job's script that someone else may write.** They get to run anything as root. `install -m 755` it as root into `/usr/local/sbin`.
- **Testing only by hand.** On a terminal, the script prints more than under cron, and starts in your folder with your `PATH`. Run it as cron will, with no terminal: `SCRIPT > out.txt 2>&1`.
```

## Practice

The first two tasks work in the node, in `~/lab/automation/a-real-script`, and each one's setup puts the script there to change. The third works in the lab machine, through `lab run`, or `lab` and a shell in it.

```task
id: ar-rotate
title: Keep five, and never a broken one
goal: |
  `~/lab/automation/a-real-script/snap.sh` archives the folder `notes` into `snaps`, as `notes-DATE-TIME.tar.gz`, and keeps every archive forever. Change it:

  - It takes the option `-k KEEP`, 5 unless given. After it has written the new archive, it removes all but the newest KEEP archives in `snaps`, which their names put in order.
  - A KEEP that is not a whole number above 0, or any other option: a line starting `usage:` on standard error, status 2, and nothing written or removed.
  - When the archive cannot be written, for a file in `notes` it may not read: a status other than 0, nothing removed, and nothing new left in `snaps`, not even a hidden file.
setup: |
  mkdir -p /home/learner/lab/automation/a-real-script
  cd /home/learner/lab/automation/a-real-script
  rm -rf notes snaps snap.sh
  mkdir notes snaps
  echo "one" > notes/a.txt
  echo "two" > notes/b.txt
  printf '%s\n' '#!/bin/bash' '# snap.sh: archives the folder notes into snaps, as notes-DATE-TIME.tar.gz' 'set -euo pipefail' 'cd /home/learner/lab/automation/a-real-script' 'tar -czf "snaps/notes-$(date +%Y%m%d-%H%M%S).tar.gz" notes' > snap.sh
  chmod 755 snap.sh
hints:
  - 'Read the option with `while getopts ":k:" opt`, and check KEEP with `case $keep in "" | *[!0-9]* | 0*) usage ;; esac`.'
  - 'Write into `tmp=$(mktemp snaps/.notes.XXXXXX)`, with `trap ''rm -f -- "$tmp"'' EXIT`, then `mv` it to its name.'
  - '`all=(snaps/notes-*.tar.gz)` holds the archives oldest first. Remove `${all[i]}` for `i` from 0 while `i < ${#all[@]} - keep`.'
checks:
  - name: with -k 3 it writes a new archive and keeps the three newest
    run: |
      cd /home/learner/lab/automation/a-real-script
      rm -rf snaps; mkdir snaps
      for d in 01 02 03 04 05 06 07; do : > "snaps/notes-202610$d-023000.tar.gz"; done
      ./snap.sh -k 3; echo "status $?"
      ls snaps | head -n 2
      echo "$(ls -A snaps | wc -l) files"
    expect: |
      status 0
      notes-20261006-023000.tar.gz
      notes-20261007-023000.tar.gz
      3 files
  - name: with no option it keeps five
    run: |
      cd /home/learner/lab/automation/a-real-script
      rm -rf snaps; mkdir snaps
      for d in 01 02 03 04 05 06 07; do : > "snaps/notes-202610$d-023000.tar.gz"; done
      ./snap.sh; echo "status $?"
      ls snaps | head -n 1
      echo "$(ls -A snaps | wc -l) files"
    expect: |
      status 0
      notes-20261004-023000.tar.gz
      5 files
  - name: the newest archive holds the folder notes
    run: |
      cd /home/learner/lab/automation/a-real-script
      tar -tzf "snaps/$(ls snaps | tail -n 1)" | sort
    expect: |
      notes/
      notes/a.txt
      notes/b.txt
  - name: a wrong KEEP or option prints a usage line, ends with status 2, and changes nothing
    run: |
      cd /home/learner/lab/automation/a-real-script
      rm -rf snaps; mkdir snaps
      for d in 01 02 03 04 05 06 07; do : > "snaps/notes-202610$d-023000.tar.gz"; done
      for a in "-k x" "-k 0" "-k 08" "-x"; do
        err=$(./snap.sh $a 2>&1 >/dev/null); st=$?
        if printf '%s\n' "$err" | grep -q '^usage:'; then u="a usage line"; else u="no usage line"; fi
        echo "$a: status $st, $u, $(ls -A snaps | wc -l) files"
      done
    expect: |
      -k x: status 2, a usage line, 7 files
      -k 0: status 2, a usage line, 7 files
      -k 08: status 2, a usage line, 7 files
      -x: status 2, a usage line, 7 files
  - name: when a file cannot be read it fails, removes nothing, and leaves nothing new
    run: |
      cd /home/learner/lab/automation/a-real-script
      rm -rf snaps; mkdir snaps
      for d in 01 02 03 04 05 06 07; do : > "snaps/notes-202610$d-023000.tar.gz"; done
      echo "secret" > notes/locked.txt; chmod 000 notes/locked.txt
      ./snap.sh -k 3 2>/dev/null; st=$?
      rm -f notes/locked.txt
      if [ "$st" -ne 0 ]; then echo "it failed"; else echo "status 0"; fi
      echo "$(ls -A snaps | wc -l) files"
    expect: |
      it failed
      7 files
solution: |
  cd ~/lab/automation/a-real-script
  cat > snap.sh <<'EOF'
  #!/bin/bash
  # snap.sh [-k KEEP]: archives the folder notes into snaps, and keeps the newest KEEP archives
  set -euo pipefail
  usage() { echo "usage: snap.sh [-k KEEP]" >&2; exit 2; }
  keep=5
  while getopts ":k:" opt; do
    case $opt in
      k) keep=$OPTARG ;;
      *) usage ;;
    esac
  done
  case $keep in "" | *[!0-9]* | 0*) usage ;; esac
  cd /home/learner/lab/automation/a-real-script
  tmp=$(mktemp snaps/.notes.XXXXXX)
  trap 'rm -f -- "$tmp"' EXIT
  tar -czf "$tmp" notes
  mv -- "$tmp" "snaps/notes-$(date +%Y%m%d-%H%M%S).tar.gz"
  all=(snaps/notes-*.tar.gz)
  for (( i = 0; i < ${#all[@]} - keep; i++ )); do
    rm -- "${all[i]}"
  done
  EOF
```

```task
id: ar-quiet
title: Quiet unless it fails
goal: |
  `~/lab/automation/a-real-script/report.sh` counts the files in `notes` into `count.txt`, and prints two messages on the way. From cron, those would be a mail every run. Change it:

  - It logs each of its two messages with `logger -t report`.
  - It prints them on standard error only when standard error is a terminal. With no terminal, a run that works prints nothing at all.
  - A run that fails still ends with a status other than 0, with the error on standard error.

  For the checks, `fake/logger` in that folder notes its arguments in `fake/calls.txt`, in place of the real `logger`.
setup: |
  mkdir -p /home/learner/lab/automation/a-real-script
  cd /home/learner/lab/automation/a-real-script
  rm -rf notes notes.away fake count.txt out.txt err.txt report.sh
  mkdir notes fake
  echo "one" > notes/a.txt
  echo "two" > notes/b.txt
  echo "three" > notes/c.txt
  printf '%s\n' '#!/bin/sh' '# fake/logger: notes its arguments in calls.txt beside it, in place of logger' 'echo "$*" >> "$(dirname "$0")/calls.txt"' > fake/logger
  chmod 755 fake/logger
  printf '%s\n' '#!/bin/bash' '# report.sh: counts the files in notes, into count.txt' 'set -euo pipefail' 'cd /home/learner/lab/automation/a-real-script' 'echo "counting the files in notes"' 'n=$(find notes -type f | wc -l)' 'echo "$n" > count.txt' 'echo "wrote count.txt: $n files"' > report.sh
  chmod 755 report.sh
hints:
  - 'A function, `say() { logger -t report -- "$1"; … }`, in place of each `echo`.'
  - '`if [ -t 2 ]; then echo "$1" >&2; fi` prints only when standard error is a terminal.'
checks:
  - name: with no terminal, a run that works prints nothing and writes count.txt
    run: |
      cd /home/learner/lab/automation/a-real-script
      rm -f fake/calls.txt count.txt
      PATH=$PWD/fake:$PATH ./report.sh > out.txt 2> err.txt; echo "status $?, $(wc -c < out.txt) and $(wc -c < err.txt) bytes"
      cat count.txt
    expect: |
      status 0, 0 and 0 bytes
      3
  - name: both messages went to logger, with the tag report
    run: |
      cd /home/learner/lab/automation/a-real-script
      grep -E -- '(^| )(-t ?|--tag[= ])report( |$)' fake/calls.txt | grep -c -e 'counting the files in notes' -e 'wrote count.txt: 3 files'
    expect: "2"
  - name: on a terminal, it shows both messages
    run: |
      cd /home/learner/lab/automation/a-real-script
      script -qec "PATH=$PWD/fake:\$PATH ./report.sh" /dev/null | tr -d '\r' | grep -c -e 'counting the files in notes' -e 'wrote count.txt: 3 files'
    expect: "2"
  - name: a run that fails ends with a status other than 0, and says why on standard error only
    run: |
      cd /home/learner/lab/automation/a-real-script
      mv notes notes.away
      PATH=$PWD/fake:$PATH ./report.sh > out.txt 2> err.txt; st=$?
      mv notes.away notes
      if [ "$st" -ne 0 ]; then echo "it failed"; else echo "status 0"; fi
      if [ -s err.txt ]; then echo "an error on standard error"; else echo "nothing on standard error"; fi
      echo "$(wc -c < out.txt) bytes on standard output"
    expect: |
      it failed
      an error on standard error
      0 bytes on standard output
solution: |
  cd ~/lab/automation/a-real-script
  cat > report.sh <<'EOF'
  #!/bin/bash
  # report.sh: counts the files in notes, into count.txt; prints only on a terminal
  set -euo pipefail
  say() {
    logger -t report -- "$1"
    if [ -t 2 ]; then echo "$1" >&2; fi
  }
  cd /home/learner/lab/automation/a-real-script
  say "counting the files in notes"
  n=$(find notes -type f | wc -l)
  echo "$n" > count.txt
  say "wrote count.txt: $n files"
  EOF
```

```task
id: ar-install
title: Install it for root, and schedule it
goal: |
  `~/lab/automation/a-real-script/snapshot.sh` archives `/etc` into `/var/backups`, and prints only errors. In the lab machine:

  - Install it as the command `/usr/local/sbin/snapshot`, the same content, owned by root, group root, `rwxr-xr-x`.
  - Schedule it with a file of its own in `/etc/cron.d`, root's and `rw-r--r--`, with no dot in its name, that runs `/usr/local/sbin/snapshot` as root at 02:30 every night, and mails any output to root with a `MAILTO` line above the job.
setup: |
  lab stop
  mkdir -p /home/learner/lab/automation/a-real-script
  cd /home/learner/lab/automation/a-real-script
  printf '%s\n' '#!/bin/bash' '# snapshot.sh: archives /etc into /var/backups, as etc-DATE-TIME.tar.gz; prints only errors' 'set -euo pipefail' 'tmp=$(mktemp /var/backups/.etc.XXXXXX)' 'trap '\''rm -f -- "$tmp"'\'' EXIT' 'tar -czf "$tmp" -C / etc' 'mv -- "$tmp" "/var/backups/etc-$(date +%Y%m%d-%H%M%S).tar.gz"' > snapshot.sh
  chmod 755 snapshot.sh
hints:
  - '`install -m 755 FILE /usr/local/sbin/snapshot`, as root, makes a copy that is root''s.'
  - 'The file in `/etc/cron.d` has two lines: `MAILTO=root`, and the five time fields, the user, and the command.'
checks:
  - name: /usr/local/sbin/snapshot is snapshot.sh, root's, rwxr-xr-x
    run: |
      lab run 'stat -c "%U:%G %a" /usr/local/sbin/snapshot; cmp -s /usr/local/sbin/snapshot /home/learner/lab/automation/a-real-script/snapshot.sh && echo "the same content"'
    expect: |
      root:root 755
      the same content
  - name: a file in /etc/cron.d runs it as root at 02:30, below MAILTO=root
    run: |
      lab run 'for f in /etc/cron.d/*; do case ${f##*/} in *.*) continue ;; esac; [ "$(stat -c %U:%a "$f")" = root:644 ] || continue; echo "== $f"; cat "$f"; done' | awk '/^== / { f = $2 } /^MAILTO=root$/ { m[f] = 1 } m[f] && $1 == 30 && $2 == 2 && $3 == "*" && $4 == "*" && $5 == "*" && $6 == "root" && $7 == "/usr/local/sbin/snapshot" { j[f] = 1 } END { for (f in j) n++; print n + 0 }'
    expect: "1"
  - name: run as root, it works and prints nothing
    run: |
      lab run '/usr/local/sbin/snapshot; echo "status $?"; ls /var/backups | grep -c "^etc-[0-9]*-[0-9]*\.tar\.gz$"' | sed 's/^[1-9][0-9]*$/an archive/'
    expect: |
      status 0
      an archive
solution: |
  lab run 'install -m 755 /home/learner/lab/automation/a-real-script/snapshot.sh /usr/local/sbin/snapshot'
  lab run 'printf "%s\n" "MAILTO=root" "30 2 * * * root /usr/local/sbin/snapshot" > /etc/cron.d/snapshot'
```
