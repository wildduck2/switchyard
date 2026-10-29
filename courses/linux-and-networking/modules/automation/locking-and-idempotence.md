---
id: locking-and-idempotence
title: Locking and idempotence
summary: "Keep a scheduled job from running twice at once, and make it safe to run again. See two copies of a job overlap, put a lock around it with flock, give up at once with -n or after a time with -w, take the lock inside a script on a file descriptor, see what holds a lock and what lets it go, and write a script that leaves things the same however many times it runs, with a file replaced in one step by mv."
minutes: 45
objectives:
  - Show two copies of a job overlapping, and say what goes wrong when they do
  - Run a command under a lock with `flock`, and choose to wait, give up at once with `-n`, or give up after `-w` seconds, with the status `-E` sets
  - Take a lock inside a script with `exec 9>FILE` and `flock -n 9`, and say which processes hold it and when it is let go
  - Say why a lock from `flock` cannot go stale as a PID file can, where lock files go, and why a script never deletes its lock file
  - Write a script that is safe to run twice, with `mkdir -p`, `rm -f`, `ln -sfn` and a check before each change
  - Replace a file in one step with `mktemp` and `mv` in the same folder, so that nothing reads it half written
sources:
  - title: "flock(1)"
    url: https://man7.org/linux/man-pages/man1/flock.1.html
  - title: "flock(2)"
    url: https://man7.org/linux/man-pages/man2/flock.2.html
  - title: "rename(2)"
    url: https://man7.org/linux/man-pages/man2/rename.2.html
  - title: "mktemp(1)"
    url: https://man7.org/linux/man-pages/man1/mktemp.1.html
  - title: "Filesystem Hierarchy Standard 3.0: /run"
    url: https://refspecs.linuxfoundation.org/FHS_3.0/fhs/ch03s15.html
  - title: "Filesystem Hierarchy Standard 3.0: /var/lock"
    url: https://refspecs.linuxfoundation.org/FHS_3.0/fhs/ch05s09.html
resources:
  - title: "BashFAQ 045: run only one copy of a script"
    url: https://mywiki.wooledge.org/BashFAQ/045
    kind: docs
    note: "The ways people lock scripts, and why most of them, PID files and mkdir among them, have a gap that flock does not."
---

## Two copies at once

cron starts a job when its time comes, and it does not look to see whether the last copy has finished. A job that runs every five minutes and takes seven, on a day the disk is slow, has two copies running at once. Both write the same backup, or the same report, at the same time, and what is left is a mix of the two.

This lesson works in the node. Make a folder for it:

```console runnable
$ mkdir -p ~/lab/automation/locking-and-idempotence; cd ~/lab/automation/locking-and-idempotence
```

Here is a job that takes three seconds. It writes a line to `job.log` when it starts and when it ends, with its PID, `$$`, so that you can tell two copies apart:

```sh runnable
cat > slow.sh <<'EOF'
#!/bin/bash
# slow.sh: a job that takes three seconds; it notes its start and end in job.log
echo "$$ start $(date +%T)" >> job.log
sleep 3
echo "$$ end   $(date +%T)" >> job.log
EOF
chmod +x slow.sh
```

Start two copies at once, as cron would if the first had not finished. `&` runs each in the background, and `wait` waits for both. The parentheses run the three in a subshell, so that the shell prints no job numbers:

```console runnable
$ ( ./slow.sh & ./slow.sh & wait )

$ cat job.log
15509 start 19:12:07
15508 start 19:12:07
15509 end   19:12:10
15508 end   19:12:10
```

Both started in the same second and ran side by side. For `slow.sh` that does no harm. For a job that copies a database, or rotates a log, two at once is a broken copy or a lost file.

## flock

**`flock FILE COMMAND`** takes a lock on `FILE`, runs `COMMAND`, and lets the lock go when `COMMAND` ends. Only one process may hold the lock at a time, so a second `flock` on the same file waits until the first lets go. `flock` makes the file if it is not there.

Run the two copies again, each under a lock on `job.lock`:

```console runnable
$ rm job.log

$ ( flock job.lock ./slow.sh & flock job.lock ./slow.sh & wait )

$ cat job.log
15554 start 19:12:11
15554 end   19:12:14
15564 start 19:12:14
15564 end   19:12:17

$ ls -l job.lock
-rw-r--r-- 1 learner learner 0 Oct 28 19:12 job.lock
```

The second copy started when the first ended: one at a time. The file `job.lock` is empty, and stays empty. The lock is not written in the file. The kernel keeps it, on the open file, for as long as a process has the file open, and the file is only a name that both copies agree on.

### Giving up: `-n`, `-w` and `-E`

Waiting is right for some jobs and wrong for a cron job. If each copy waits for the one before, a job that is always late builds a queue of waiting copies, one more each minute. Most cron jobs should give up, and let the next run do the work.

Hold the lock for a while, in the background:

```console runnable
$ flock job.lock sleep 8 &
[1] 15604

$ flock -n job.lock echo second; echo "status $?"
status 1

$ flock -n --verbose job.lock echo second
flock: failed to get lock

$ flock -w 1 -E 75 job.lock echo second; echo "status $?"
status 75

$ flock job.lock echo second
second
[1]+  Done                       flock job.lock sleep 8
```

- **`-n`**, for "non-blocking", gives up at once if another process holds the lock. It does not run the command, prints nothing, and exits with status 1.
- **`--verbose`** says why: `failed to get lock`.
- **`-w 1`** waits up to one second, and then gives up the same way. The seconds may have a fraction: `-w 0.5`.
- **`-E 75`** sets the status for giving up, here 75, so that a script can tell "the lock was busy" apart from the command failing with status 1.
- With neither `-n` nor `-w`, `flock` waits. The last command waited for `sleep 8` to finish, and then printed `second`.

In a crontab, the usual form is `flock -n` around the job's command:

```text
*/5 * * * * flock -n /run/lock/backup.lock /usr/local/bin/backup
```

## What holds a lock

A lock belongs to the open file, and every process that has the file open holds it. `flock` opens the file, takes the lock, and starts the command, and the command has the file open too: a child process gets a copy of its parent's open files. The lock is let go when the last of them closes the file or ends, however it ends:

```console runnable
$ flock job.lock sleep 300 &
[1] 15672

$ kill -9 $!
[1]+  Killed                     flock job.lock sleep 300

$ flock -n job.lock true; echo "status $?"
status 1

$ pkill -f 'sleep 300'

$ flock -n job.lock true; echo "status $?"
status 0
```

`$!` is the PID of the last job started with `&`, here `flock`'s, so `kill -9 $!` killed `flock` alone. The lock was still held, because `sleep 300`, which `flock` started, still had the file open. When `pkill -f` ended `sleep` too, the lock went with it. `pkill -f` matches the whole command line, `sleep 300`, as [[processes]] shows.

`kill -9 %1` would have freed the lock at once. `%1` names the whole job, `flock` and every process it started, so both die, and no process has the file open.

So a lock from `flock` cannot be left behind. If the job crashes, or the machine loses power, there is no process, so there is no lock, and the next run gets it.

The old way was a **PID file**: the job writes its PID to a file when it starts, and removes the file when it ends. A job killed with `kill -9`, or by a power cut, never removes it. The next run finds the file and refuses to start, every time, until someone removes it by hand. A script that checks whether that PID still runs can be fooled too, because the kernel gives old PIDs to new processes. A folder made with `mkdir` as a lock has the same gap.

### A lock inside a script

`flock FILE COMMAND` needs the person who writes the crontab to remember it. A script can take its own lock, so that it is safe however it is started. It opens the lock file on a file descriptor of its own, and locks that:

```sh runnable
cat > once.sh <<'EOF'
#!/bin/bash
# once.sh: slow.sh's work, one copy at a time; a second copy says so and exits with status 1
exec 9> "$HOME/lab/automation/locking-and-idempotence/once.lock"
if ! flock -n 9; then
  echo "once.sh: already running" >&2
  exit 1
fi
echo "$$ start $(date +%T)" >> job.log
sleep 3
echo "$$ end   $(date +%T)" >> job.log
EOF
chmod +x once.sh
```

- **`exec 9> FILE`** opens `FILE` for writing, on file descriptor 9, for the rest of the script. `exec` with only a redirection changes the script's own open files, as [[scripting-basics]] showed. Any number from 3 to 9 does; 9 is the usual one in examples.
- **`flock -n 9`**, with a number in place of a file, locks the file open on descriptor 9. It fails at once if another process holds it.
- **The lock is held until the script ends**, since nothing closes descriptor 9 before then. Every command the script starts has descriptor 9 too, and holds the lock while it runs.
- **The path is spelled out in full**, not `once.lock`. cron starts a job in the home folder, so a name with no folder would be a different file from the one you test with in another folder.

Start two at once:

```console runnable
$ rm job.log

$ ( ./once.sh & sleep 0.5; ./once.sh; echo "status $?"; wait )
once.sh: already running
status 1

$ cat job.log
15765 start 19:12:30
15765 end   19:12:33
```

The second copy said so on standard error, and exited with status 1 at once. One copy ran.

A script that starts a long-lived program of its own, a server say, should close descriptor 9 for it, so that the program does not keep the lock after the script ends: `server 9>&-`. The `9>&-` closes descriptor 9 for that one command.

flock(1) has a one-line form for the top of a script that locks the script's own file, `"$0"`:

```text
[ "${FLOCKER}" != "$0" ] && exec env FLOCKER="$0" flock -en "$0" "$0" "$@" || :
```

The first time it runs, `FLOCKER` is unset, so the script starts itself again under `flock -en "$0"`, with `FLOCKER` set to its name, and that second start skips the line. It works, and the four lines of `once.sh` say the same thing more plainly.

### Where lock files go

```console runnable
$ ls -ld /run/lock /var/lock
drwxrwxrwt 1 root root 4096 Oct 28 18:21 /run/lock
lrwxrwxrwx 1 root root    9 Sep 27 10:27 /var/lock -> /run/lock
```

- **`/run/lock`** is for lock files. `/run` is in memory and is emptied at each boot, so no lock file outlives the machine's last start. It is `drwxrwxrwt`: everyone may make files there, and the `t`, the sticky bit, keeps them from deleting each other's. `/var/lock` is the old name, a link to it.
- **A user's own job** can keep its lock file in its home folder, as `once.sh` does.
- **Not on a network file system.** NFS and CIFS may not keep `flock` locks, and flock(1) warns that it can fail there.

A script **never deletes its lock file**, not even when it ends. The lock is on the open file, not on the name. If one copy deletes the file while another waits on it, the next copy makes a new file with the same name, and locks that one at once. Two copies then each hold a lock, on two different files:

```console runnable
$ flock job.lock sleep 5 &
[1] 15809

$ rm job.lock

$ flock -n job.lock echo "a second lock, at the same time"
a second lock, at the same time

$ wait
[1]+  Done                       flock job.lock sleep 5
```

An empty file left in `/run/lock` costs nothing. Leave it there.

## Idempotence

A job is **idempotent** when running it twice leaves things as running it once did. Jobs get run again: by hand after a failure, by anacron catching up after a night the machine was off, or because the last run stopped halfway. A job that is safe to run again can be run without anyone first working out how far the last run got.

Here is a script that sets up an application's folders, a line of its config, and a link to its current release. It works once:

```sh runnable
cat > setup.sh <<'EOF'
#!/bin/bash
# setup.sh: the app's folders, a line of its config, and a link to the current release
set -e
cd ~/lab/automation/locking-and-idempotence
mkdir app app/releases app/releases/v2
echo 'retries=3' >> app/app.conf
ln -s releases/v2 app/current
EOF
chmod +x setup.sh
```

```console runnable
$ ./setup.sh; echo "status $?"
status 0

$ ./setup.sh; echo "status $?"
mkdir: cannot create directory ‘app’: File exists
mkdir: cannot create directory ‘app/releases’: File exists
mkdir: cannot create directory ‘app/releases/v2’: File exists
status 1
```

The second run failed at its first change, and `set -e` stopped it there. Without `set -e` it would go on, and each line does something wrong of its own: `echo >>` adds a second `retries=3`, and `ln -s` fails because `app/current` is there. Each change needs a form that is safe when the change is already made:

| Once only | Safe to run again |
|---|---|
| `mkdir app` | `mkdir -p app/releases/v2`: no error if it is there, and makes the folders above it |
| `rm FILE` | `rm -f FILE`: no error if it is gone |
| `ln -s TARGET LINK` | `ln -sfn TARGET LINK`: replaces the link |
| `echo LINE >> FILE` | `grep -qxF LINE FILE \|\| echo LINE >> FILE`: adds the line only if it is not there |
| `useradd NAME` | `id NAME >/dev/null 2>&1 \|\| useradd NAME`: makes the account only if there is none |
| `cp big dest` | `cp big dest.tmp && mv dest.tmp dest`: the next part shows why |

`grep -qxF` is **`-q`**, quiet, so that only the status counts, **`-x`**, the whole line must match, and **`-F`**, the text is plain, not a pattern, so that a `.` or `*` in it matches only itself. `||` runs the `echo` only when `grep` fails, which is when the line is not there.

### `ln -sfn`

`-f` replaces a link that is there. It is not enough on its own when the link points to a folder:

```console runnable
$ ln -sf releases/v2 app/current

$ ls -l app/releases/v2
total 0
lrwxrwxrwx 1 learner learner 11 Oct 28 19:12 v2 -> releases/v2
```

`ln` followed `app/current` to the folder it points to, `app/releases/v2`, and made the new link inside it: a link named `v2`, pointing to a folder that is not there. **`-n`** tells `ln` to treat a link to a folder as the link itself, so that `-f` replaces it:

```console runnable
$ rm app/releases/v2/v2

$ mkdir -p app/releases/v3; ln -sfn releases/v3 app/current

$ ls -l app/current
lrwxrwxrwx 1 learner learner 11 Oct 28 19:12 app/current -> releases/v3
```

Here is `setup.sh` again, safe to run any number of times:

```sh runnable
cat > setup.sh <<'EOF'
#!/bin/bash
# setup.sh: the app's folders, a line of its config, and a link to the current release; safe to run again
set -e
cd ~/lab/automation/locking-and-idempotence
mkdir -p app/releases/v2
grep -qxF 'retries=3' app/app.conf 2>/dev/null || echo 'retries=3' >> app/app.conf
ln -sfn releases/v2 app/current
EOF
```

`2>/dev/null` hides `grep`'s complaint on a first run, when `app.conf` is not there yet; `grep` fails, and `echo` makes the file. Run it twice from nothing, and look:

```console runnable
$ rm -r app

$ ./setup.sh; ./setup.sh; echo "status $?"
status 0

$ cat app/app.conf
retries=3

$ ls -l app/current
lrwxrwxrwx 1 learner learner 11 Oct 28 19:12 app/current -> releases/v2
```

One line in `app.conf`, and the link where it should be, after two runs or twenty. It is safe from where the last run left off, too: run it with `app/current` pointing at `releases/v3`, and it points it back at `releases/v2`.

## Replacing a file in one step

A job that writes a file a line at a time leaves it half written while it works. Anything that reads the file then, a web server or another job, reads half a report. This one takes three seconds to write `report.txt`:

```console runnable
$ for i in 1 2 3; do echo "line $i"; sleep 1; done > report.txt & sleep 1.5; cat report.txt; wait
[1] 16027
line 1
line 2
[1]+  Done                       for i in 1 2 3;
do
    echo "line $i"; sleep 1;
done > report.txt
```

`cat` ran halfway through and read two lines of three. The fix is to write the new file under another name, and give it the real name when it is complete. **`mv` in one folder** does that in one step: it is the `rename` system call, which the kernel does all at once. A reader opens either the old file or the new one, never part of one.

```sh runnable
cat > report.sh <<'EOF'
#!/bin/bash
# report.sh: writes report.txt in one step, through a temporary file in the same folder
set -e
cd ~/lab/automation/locking-and-idempotence
tmp=$(mktemp report.txt.XXXXXX)
trap 'rm -f "$tmp"' EXIT
for i in 1 2 3; do echo "line $i"; sleep 1; done > "$tmp"
chmod 644 "$tmp"
mv "$tmp" report.txt
EOF
chmod +x report.sh
```

- **`mktemp report.txt.XXXXXX`** makes a new, empty file with a name no other file has: it puts random letters and digits in place of the `X`s, and prints the name.
- **The temporary file is in the same folder.** `mv` to another file system, from `/tmp` to a disk say, cannot rename: it copies and then deletes, and a reader can see the copy half made.
- **`trap 'rm -f "$tmp"' EXIT`** removes the temporary file when the script ends, so a failure halfway leaves no `report.txt.Ab3dE9` behind. After the `mv` the name is gone, and `rm -f` does nothing. [[scripting-in-depth]] showed `trap`.
- **`chmod 644`**, because `mktemp` makes the file readable only by its owner, `rw-------`, and the old `report.txt` was readable by everyone.

Give the old report words of its own, so that the two can be told apart, and read it halfway through again:

```console runnable
$ echo "the old report" > report.txt

$ ./report.sh & sleep 1.5; cat report.txt; wait
[1] 16075
the old report
[1]+  Done                       ./report.sh

$ cat report.txt
line 1
line 2
line 3

$ ls
app  job.lock  job.log  once.lock  once.sh  report.sh  report.txt  setup.sh  slow.sh
```

Halfway through, `cat` read the old `report.txt`, whole. At the end there is the new one, whole, and no temporary file.

The same goes for a config file a service reads, a web page, or a copy of a backup: write it beside the old one, then `mv` it into place.

## Leave the folder

```console runnable
$ cd
```

## The commands in this lesson

| Command | What it does |
|---|---|
| `flock FILE COMMAND` | run `COMMAND` holding a lock on `FILE`, waiting for it if another process holds it |
| `flock -n FILE COMMAND` | give up at once, with status 1, if the lock is held |
| `flock -w SECONDS FILE COMMAND` | wait up to `SECONDS`, then give up |
| `flock -E STATUS ...` | the status to give up with, in place of 1 |
| `flock --verbose ...` | say why it gave up |
| `exec 9> FILE` | open `FILE` on descriptor 9 for the rest of the script |
| `flock -n 9` | lock the file open on descriptor 9 |
| `COMMAND 9>&-` | run `COMMAND` without descriptor 9, so that it does not hold the lock |
| `mkdir -p DIR` | make `DIR` and the folders above it, with no error if it is there |
| `rm -f FILE` | remove `FILE`, with no error if it is gone |
| `ln -sfn TARGET LINK` | make or replace a symbolic link, even one to a folder |
| `grep -qxF LINE FILE \|\| echo LINE >> FILE` | add a line once |
| `mktemp NAME.XXXXXX` | make a new empty file with a name nothing else has, and print it |
| `mv TEMP FILE` | in one folder, replace `FILE` with `TEMP` in one step |

```quiz
id: lk-wait
question: "A crontab has `* * * * * flock /run/lock/sync.lock /usr/local/bin/sync`, and `sync` has taken an hour each time for a week. What is the trouble?"
options:
  - "Two copies of sync run at once"
  - text: "Each minute another copy starts and waits for the lock, so dozens of them queue up"
    correct: true
  - "flock gives up at once, so sync never runs"
explanation: "Without `-n` or `-w`, `flock` waits for the lock. Only one `sync` runs at a time, but each minute adds a waiting copy. `flock -n` would make each one give up, and leave the work to the copy that is running."
```

```quiz
id: lk-kill
question: "A script takes a lock with `exec 9> /run/lock/job.lock; flock -n 9`, then runs `sleep 600`. Someone kills the script with `kill -9`. When can the next copy get the lock?"
options:
  - "At once, since the script that took the lock is dead"
  - text: "When `sleep 600` ends, since it has descriptor 9 open too"
    correct: true
  - "Never, until someone deletes /run/lock/job.lock"
explanation: "A child gets a copy of its parent's open files, and the lock belongs to the open file. It is let go when the last process with the file open closes it or ends. Deleting the file would not free it, and would let two copies run at once."
```

```quiz
id: lk-pidfile
question: "Why is a lock from `flock` better than a PID file that a job writes when it starts and removes when it ends?"
options:
  - "A PID file is slower to read"
  - text: "A job killed with `kill -9` never removes its PID file, but its lock goes when it ends"
    correct: true
  - "flock works on every file system, and a PID file does not"
explanation: "The kernel lets go of a `flock` lock when the last process holding it ends, however it ends. A PID file stays after a crash, and blocks every later run until someone removes it."
```

```quiz
id: lk-lnsfn
question: "`app/current` is a link to the folder `releases/v2`. What does `ln -sf releases/v3 app/current` do?"
options:
  - "Points app/current at releases/v3"
  - text: "Makes a link named v3 inside releases/v2, and leaves app/current as it was"
    correct: true
  - "Fails, because app/current is there"
explanation: "`ln` follows a link to a folder and puts the new link inside the folder. `-n` treats the link as the link itself, so `ln -sfn releases/v3 app/current` replaces it."
```

```quiz
id: lk-mv
question: "A script writes `/tmp/page.new` and then runs `mv /tmp/page.new /srv/www/page.html`, and `/tmp` and `/srv` are different file systems. Can a reader see half a page?"
options:
  - "No: mv is always one step"
  - text: "Yes: across file systems mv copies and then deletes, and the copy can be read half made"
    correct: true
  - "No: the reader waits for mv to finish"
explanation: "`mv` is one step only when it can rename, inside one file system. Make the temporary file in the folder the real one is in, with `mktemp` there."
```

```mistakes
- **No lock on a job that can outlast its interval.** Two copies write the same files at once. Put `flock -n` around it, in the crontab or in the script.
- **`flock` without `-n` in a crontab.** The copies queue up, one more each minute. Give up with `-n`, or wait a short while with `-w`.
- **A lock file named with no folder.** cron starts a job in the home folder, so `job.lock` is not the file you tested with. Spell out the path.
- **Deleting the lock file at the end.** A copy that waits on the old file and a copy that makes a new one both get a lock. Leave the file.
- **A PID file or a `mkdir` folder as the lock.** Both outlive a crash and block every later run. `flock`'s lock goes with the process.
- **`ln -sf` to replace a link to a folder.** It puts the new link inside the folder. Use `ln -sfn`.
- **Appending with `>>` in a job that runs again.** Each run adds the line again. Check with `grep -qxF` first.
- **A temporary file in `/tmp` for a file elsewhere.** `mv` across file systems copies, and is not one step. Make it beside the real file.
```

## Practice

These tasks work in the node, in `~/lab/automation/locking-and-idempotence`. Each one's setup puts the script there to fix.

```task
id: lk-one-copy
title: One copy at a time
goal: |
  `~/lab/automation/locking-and-idempotence/sync.sh` copies `data` to `backup`, and takes four seconds. Make it run one copy at a time, with `flock` and the lock file `~/lab/automation/locking-and-idempotence/sync.lock`: a second copy started while one runs prints `sync.sh: already running` to standard error and exits with status 1 at once, without waiting. A copy started alone still does the work and exits with status 0.
setup: |
  mkdir -p /home/learner/lab/automation/locking-and-idempotence
  cd /home/learner/lab/automation/locking-and-idempotence
  rm -rf data backup sync.log sync.lock
  mkdir data backup
  echo "notes" > data/notes.txt
  printf '%s\n' '#!/bin/bash' '# sync.sh: copies the files in data to backup, slowly' 'cd /home/learner/lab/automation/locking-and-idempotence || exit 1' 'echo "$$ start" >> sync.log' 'sleep 4' 'cp -r data/. backup/' 'echo "$$ end" >> sync.log' > sync.sh
  chmod 755 sync.sh
hints:
  - 'Open the lock file on a descriptor of its own near the top: `exec 9> FILE`.'
  - '`flock -n 9` fails at once if another copy holds the lock. Print the message to standard error with `>&2`, then `exit 1`.'
checks:
  - name: sync.sh takes its lock with flock
    run: grep -c flock /home/learner/lab/automation/locking-and-idempotence/sync.sh | sed 's/^[1-9][0-9]*$/uses flock/'
    expect: uses flock
  - name: a second copy, started from another folder while one runs, says so and exits with status 1 at once
    run: |
      cd /home/learner/lab/automation/locking-and-idempotence
      rm -f sync.log
      ./sync.sh & p=$!
      sleep 1
      cd /home/learner
      s=$(date +%s)
      err=$(/home/learner/lab/automation/locking-and-idempotence/sync.sh 2>&1 >/dev/null)
      st=$?
      e=$(date +%s)
      wait $p
      if [ $((e - s)) -le 1 ]; then w="at once"; else w="after $((e - s)) s"; fi
      echo "status $st, $w: $err"
    expect: "status 1, at once: sync.sh: already running"
  - name: only the first copy did the work
    run: |
      cd /home/learner/lab/automation/locking-and-idempotence
      echo "$(grep -c start sync.log) start, $(grep -c end sync.log) end"
    expect: 1 start, 1 end
  - name: a copy alone copies data to backup, exits with status 0, and leaves sync.lock
    run: |
      cd /home/learner/lab/automation/locking-and-idempotence
      rm -f backup/notes.txt
      ./sync.sh
      echo "status $?, $(cat backup/notes.txt 2>&1), $(ls sync.lock 2>&1)"
    expect: status 0, notes, sync.lock
solution: |
  cd ~/lab/automation/locking-and-idempotence
  cat > sync.sh <<'EOF'
  #!/bin/bash
  # sync.sh: copies the files in data to backup, slowly, one copy at a time
  exec 9> /home/learner/lab/automation/locking-and-idempotence/sync.lock
  if ! flock -n 9; then
    echo "sync.sh: already running" >&2
    exit 1
  fi
  cd /home/learner/lab/automation/locking-and-idempotence || exit 1
  echo "$$ start" >> sync.log
  sleep 4
  cp -r data/. backup/
  echo "$$ end" >> sync.log
  EOF
```

```task
id: lk-safe-twice
title: Safe to run twice
goal: |
  `~/lab/automation/locking-and-idempotence/deploy.sh` sets up an app in `~/lab/automation/locking-and-idempotence/site`: the folder `site/releases/v4`, the config `site/site.conf` with the two lines `port=8080` and `workers=2`, and the link `site/current` pointing to `releases/v4`. It works once, and fails when run again. Change it so that it exits with status 0 and leaves exactly that every time it runs, whatever it finds: nothing, the result of an earlier run, or `site/current` pointing at an older release in `site/releases`, which stays where it is.
setup: |
  mkdir -p /home/learner/lab/automation/locking-and-idempotence
  cd /home/learner/lab/automation/locking-and-idempotence
  rm -rf site
  printf '%s\n' '#!/bin/bash' '# deploy.sh: the site folders, its config, and a link to the current release' 'set -e' 'cd /home/learner/lab/automation/locking-and-idempotence' 'mkdir site site/releases site/releases/v4' "echo 'port=8080' >> site/site.conf" "echo 'workers=2' >> site/site.conf" 'ln -s releases/v4 site/current' > deploy.sh
  chmod 755 deploy.sh
hints:
  - '`mkdir -p` makes all three folders, and is happy if they are there.'
  - 'Add each config line only if `grep -qxF` does not find it.'
  - '`ln -sfn` replaces a link, even one that points to a folder.'
checks:
  - name: from nothing, two runs both exit with status 0
    run: |
      cd /home/learner/lab/automation/locking-and-idempotence
      rm -rf site
      ./deploy.sh >/dev/null 2>&1; a=$?
      ./deploy.sh >/dev/null 2>&1; b=$?
      echo "first $a, second $b"
    expect: first 0, second 0
  - name: after them, the config has each line once and the link points to releases/v4
    run: |
      cd /home/learner/lab/automation/locking-and-idempotence
      sort site/site.conf | tr '\n' ' '
      echo "| $(readlink site/current) | $(ls site/releases | tr '\n' ' ')"
    expect: "port=8080 workers=2 | releases/v4 | v4 "
  - name: with site/current on an older release, a run points it back at releases/v4, and keeps the older one
    run: |
      cd /home/learner/lab/automation/locking-and-idempotence
      mkdir -p site/releases/v3
      ln -sfn releases/v3 site/current
      ./deploy.sh >/dev/null 2>&1
      echo "status $?, $(readlink site/current), releases: $(ls site/releases | tr '\n' ' ')| inside them: $(find site/releases -mindepth 2 | wc -l)"
    expect: "status 0, releases/v4, releases: v3 v4 | inside them: 0"
solution: |
  cd ~/lab/automation/locking-and-idempotence
  cat > deploy.sh <<'EOF'
  #!/bin/bash
  # deploy.sh: the site folders, its config, and a link to the current release; safe to run again
  set -e
  cd /home/learner/lab/automation/locking-and-idempotence
  mkdir -p site/releases/v4
  for line in port=8080 workers=2; do
    grep -qxF "$line" site/site.conf 2>/dev/null || echo "$line" >> site/site.conf
  done
  ln -sfn releases/v4 site/current
  EOF
```

```task
id: lk-atomic
title: A report in one step
goal: |
  `~/lab/automation/locking-and-idempotence/report.sh` writes `report.txt` a line a second, three lines, so a reader can catch it half written. Change it so that `report.txt` is replaced in one step: a reader sees the old report or the whole new one, never part of one, and no temporary file is left in the folder afterwards. The new report is the same three lines.
setup: |
  mkdir -p /home/learner/lab/automation/locking-and-idempotence
  cd /home/learner/lab/automation/locking-and-idempotence
  rm -f report.txt report.txt.*
  printf '%s\n' '#!/bin/bash' '# report.sh: writes the report, a line a second' 'cd /home/learner/lab/automation/locking-and-idempotence || exit 1' 'for i in 1 2 3; do' '  echo "line $i"' '  sleep 1' 'done > report.txt' > report.sh
  chmod 755 report.sh
hints:
  - 'Write the lines to a temporary file in the same folder, made with `mktemp report.txt.XXXXXX`.'
  - '`mv` the temporary file onto `report.txt` at the end, and `trap` its removal on `EXIT` for a run that fails.'
checks:
  - name: while report.sh runs, every read of report.txt finds a whole report
    run: |
      cd /home/learner/lab/automation/locking-and-idempotence
      echo "old report" > report.txt
      new=$(printf 'line 1\nline 2\nline 3')
      ./report.sh & p=$!
      bad=0 reads=0
      while kill -0 $p 2>/dev/null; do
        c=$(cat report.txt 2>/dev/null)
        reads=$((reads + 1))
        case $c in "old report"|"$new") ;; *) bad=$((bad + 1)) ;; esac
        sleep 0.2
      done
      wait $p
      if [ $reads -lt 5 ]; then echo "report.sh ended after $reads reads"; else echo "$bad partial reads"; fi
    expect: 0 partial reads
  - name: afterwards, report.txt is the three lines, readable by everyone, with no temporary file beside it
    run: |
      cd /home/learner/lab/automation/locking-and-idempotence
      echo "$(cat report.txt | tr '\n' ' ')| $(stat -c %A report.txt) | $(ls -A | grep -c '^report\.txt.')"
    expect: "line 1 line 2 line 3 | -rw-r--r-- | 0"
solution: |
  cd ~/lab/automation/locking-and-idempotence
  cat > report.sh <<'EOF'
  #!/bin/bash
  # report.sh: writes the report, a line a second, and puts it in place in one step
  set -e
  cd /home/learner/lab/automation/locking-and-idempotence
  tmp=$(mktemp report.txt.XXXXXX)
  trap 'rm -f "$tmp"' EXIT
  for i in 1 2 3; do
    echo "line $i"
    sleep 1
  done > "$tmp"
  chmod 644 "$tmp"
  mv "$tmp" report.txt
  EOF
```
