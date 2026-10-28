---
id: history
title: History
summary: "Bash keeps the commands you type in a numbered list. List it with history, run an entry again with !!, !n, !-n and !string, take words from the last command with !$, !^ and !*, fix the last command with ^old^new, and search the list with Ctrl-R. See where the list is saved, ~/.bash_history, and choose what goes into it with HISTCONTROL, HISTIGNORE and HISTTIMEFORMAT."
minutes: 35
objectives:
  - List the commands you have run with `history`, and the last few with `history N`
  - Run a command again with `!!`, `!n`, `!-n`, `!string` and `!?string?`, and print one without running it with `:p`
  - Take words from the last command with `!$`, `!^`, `!*` and `!:n`
  - Fix the last command with `^old^new` and `:s/old/new/`, and run it as root with `sudo !!`
  - Search the history with Ctrl-R
  - Say where the history is saved and when, and control it with `HISTSIZE`, `HISTFILESIZE`, `HISTCONTROL`, `HISTIGNORE` and `HISTTIMEFORMAT`
  - Write, delete and clear entries with `history -a`, `history -w`, `history -d` and `history -c`
sources:
  - title: "LPIC-1 objective 103.1: Work on the command line"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
  - title: "Bash Reference Manual: Bash History Facilities"
    url: https://www.gnu.org/software/bash/manual/html_node/Bash-History-Facilities.html
  - title: "Bash Reference Manual: History Expansion"
    url: https://www.gnu.org/software/bash/manual/html_node/History-Interaction.html
  - title: "Bash Reference Manual: Bash History Builtins"
    url: https://www.gnu.org/software/bash/manual/html_node/Bash-History-Builtins.html
resources:
  - title: "The Linux Command Line, chapter 8: Advanced Keyboard Tricks"
    url: https://linuxcommand.org/tlcl.php
    kind: book
    note: "History, history expansion and Ctrl-R, with the line-editing keys of the next lesson."
  - title: "bash(1): HISTORY and HISTORY EXPANSION"
    url: https://man7.org/linux/man-pages/man1/bash.1.html
    kind: reference
    note: "Every event designator, word designator and modifier, in the manual you have in the terminal as man bash."
---

## The history list

Bash keeps every command you type, in order, in a numbered list. Make a folder and a file to work with, and look at the list:

```console runnable
$ mkdir -p ~/lab/the-command-line/history

$ cd ~/lab/the-command-line/history

$ printf 'apple\nbanana\ncherry\n' > fruit.txt

$ wc -l fruit.txt
3 fruit.txt

$ history
    1  mkdir -p ~/lab/the-command-line/history
    2  cd ~/lab/the-command-line/history
    3  printf 'apple\nbanana\ncherry\n' > fruit.txt
    4  wc -l fruit.txt
    5  history

$ history 2
    5  history
    6  history 2
```

**`history`**, a builtin, prints the list: each command with its **number** in front, the oldest first. The last entry is `history` itself, since a command goes on the list as you press Enter, before it runs. **`history 2`** prints only the last two.

This list started empty, in a terminal that had run nothing. Yours counts every command your terminal has run, so your numbers are higher; use the ones your own `history` prints.

The list is also what the **Up** arrow walks through: Up puts the previous command on the line, again for the one before it, and **Down** goes forward. The next lesson covers editing the line once it is there.

## Running a command again

A **`!`** at the start of a word refers to an entry in the list, and Bash replaces it with that command before running anything. These are history **expansions**, and Bash prints the command it made before its output, so you see what ran:

```console runnable
$ grep -c a fruit.txt
2

$ !!
grep -c a fruit.txt
2

$ !4
wc -l fruit.txt
3 fruit.txt

$ !-2
grep -c a fruit.txt
2

$ !wc
wc -l fruit.txt
3 fruit.txt

$ !?banana?
printf 'apple\nbanana\ncherry\n' > fruit.txt

$ !gr:p
grep -c a fruit.txt
```

- **`grep -c a fruit.txt`** counts the lines with an `a` in them: `apple` and `banana`, **2**.
- **`!!`** is the previous command. It is the one people use most, as in `sudo !!` below.
- **`!4`** is entry **4** of the list, `wc -l fruit.txt`.
- **`!-2`** counts back from this line: two commands back, before the `!4`, was the `grep`.
- **`!wc`** is the most recent command that **starts** with `wc`.
- **`!?banana?`** is the most recent command that **contains** `banana` anywhere: the `printf`, which wrote the file again with the same three lines.
- **`:p`** at the end, *print*, shows the command without running it: **`!gr:p`** found the last command starting with `gr` and printed it. It is a safe way to check what a `!` will pick before you let it run.

The list stores what ran, not what you typed:

```console runnable
$ history 6
    8  wc -l fruit.txt
    9  grep -c a fruit.txt
   10  wc -l fruit.txt
   11  printf 'apple\nbanana\ncherry\n' > fruit.txt
   12  grep -c a fruit.txt
   13  history 6
```

Entry **8** is `wc -l fruit.txt`, which ran from `!4`; no entry holds a `!`. Two more things show here:

- **The `!!` has no entry.** Entry 7, off the top, is the first `grep`; the `!!` ran the same command again, and this account's settings skip a command that repeats the one just before it. The end of the lesson shows the setting, `ignoredups`.
- **Entry 12 is the `grep` that `!gr:p` printed.** `:p` adds the command to the list without running it, so `!!` or Up now gives it to you to run or change.

```quiz
id: history-event
question: "history ends with  41 cd /var/log,  42 ls -l,  43 grep error syslog,  44 history. What does !l run?"
options:
  - text: "ls -l"
    correct: true
  - "grep error syslog"
  - "cd /var/log"
  - "Entry 1 of the list"
explanation: "!string is the most recent command that starts with string. The last command starting with l is ls -l, entry 42. !?log? would find grep error syslog, the most recent one containing log."
```

## Words from the last command

A word designator after the `!` takes one or more words of a command instead of all of it. The words are numbered from **0**, the command's name. Without an event before them, `!$`, `!^`, `!*` and `!:n` take words from the previous command:

```console runnable
$ mkdir -p reports/2026/october

$ cd !$
cd reports/2026/october

$ pwd
/home/learner/lab/the-command-line/history/reports/2026/october

$ cd ../../..
```

**`!$`** is the previous command's **last** word: `reports/2026/october`. Making a directory and then going into it is where it saves the most typing. **`cd ../../..`** climbs back up the three levels.

```console runnable
$ cp fruit.txt fruit-copy.txt

$ cmp !* && echo same
cmp fruit.txt fruit-copy.txt && echo same
same

$ ls -l !^ !:2
ls -l fruit.txt fruit-copy.txt
-rw-r--r-- 1 learner learner 20 Oct 27 23:27 fruit-copy.txt
-rw-r--r-- 1 learner learner 20 Oct 27 23:27 fruit.txt

$ echo !^
echo -l
-l
```

- **`!*`** is every word but the command's name: both names from `cp`. **`cmp`**, *compare*, prints nothing for two files that are the same and exits 0, so `&& echo same` runs.
- **`!^`** is word **1**, and **`!:2`** is word **2**. In the previous line, `cmp fruit.txt fruit-copy.txt && echo same`, those are `fruit.txt` and `fruit-copy.txt`. The rest of the line counts as words too: `&&` is word 3, and that line's `!$` is `same`.
- **`echo !^`** takes word 1 of `ls -l fruit.txt fruit-copy.txt`, which is **`-l`**: an option is a word like any other, so `!^` after a command with options is the first option, not the first file.

## Fixing the last command

A typo in a long command does not mean typing it again. **`^old^new`** runs the previous command with the first `old` in it replaced by `new`:

```console runnable
$ cat fruti.txt
cat: fruti.txt: No such file or directory

$ ^fruti^fruit
cat fruit.txt
apple
banana
cherry

$ echo red green red
red green red

$ ^red^blue
echo blue green red
blue green red

$ !-2:gs/red/blue/
echo blue green blue
blue green blue
```

- **`^fruti^fruit`** turned `cat fruti.txt` into `cat fruit.txt`.
- **`^red^blue`** replaced only the **first** `red`, so the second stayed.
- **`:s/old/new/`** after any event does the same replacement on that event, and **`:gs`**, *global*, replaces every one. **`!-2:gs/red/blue/`** went back two commands, to `echo red green red`, and replaced both.

**`sudo !!`** runs the previous command again as root, for the times you forgot it needed root:

```console runnable
$ wc -l /etc/shadow
wc: /etc/shadow: Permission denied

$ sudo !!
sudo wc -l /etc/shadow
24 /etc/shadow
```

**`/etc/shadow`** holds the accounts' password hashes, and only root may read it, so `wc` was refused. **`sudo !!`** became `sudo wc -l /etc/shadow`, and counted its **24** lines, one per account, as in `/etc/passwd`.

## When a ! is just a !

History expansion happens first, before Bash does anything else with the line, and it happens inside double quotes too:

```console runnable
$ echo "Saved!now"
bash: !now: event not found

$ echo 'Saved!now'
Saved!now

$ echo "Done!"
Done!

$ echo Saved\!now
Saved!now

$ echo "Saved\!now"
Saved\!now
```

- **`"Saved!now"`** made Bash look for a command starting with `now`. There was none, so it printed **`event not found`** and ran nothing.
- **Single quotes** stop history expansion, so `'Saved!now'` prints as it is.
- **`"Done!"`** works, because a `!` followed by a space, the end of the line or a closing double quote starts no expansion.
- **A backslash** before the `!` stops it as well. Outside quotes the shell then drops the backslash, and **`Saved\!now`** prints `Saved!now`; inside double quotes the backslash stays, and **`"Saved\!now"`** prints `Saved\!now`. Single quotes are the simple way.

The quoting lesson later in this module covers what each kind of quote does to the rest of the line.

```quiz
id: history-words
question: "You ran  tar -czf backup.tgz notes/ .  What does  echo !$ !^  print?"
options:
  - text: ". -czf"
    correct: true
  - "notes/ backup.tgz"
  - "backup.tgz notes/"
  - ". tar"
explanation: "!$ is the last word, the . at the end. !^ is word 1, the first after the command's name, which is the option -czf: options are words too. !:2 would be backup.tgz."
```

## Searching: Ctrl-R

**Ctrl-R** searches the list backwards as you type. Press it and type `wc`; the line at the bottom of the terminal becomes:

```text
(reverse-i-search)`wc': sudo wc -l /etc/shadow
```

**`(reverse-i-search)`** is the search, *i* for incremental: it searches again with every letter you type. Between the quotes is what you typed, **`` `wc' ``**, and after the colon the most recent command containing it, **`sudo wc -l /etc/shadow`**. Press **Ctrl-R** again for the match before that one:

```text
(reverse-i-search)`wc': wc -l /etc/shadow
```

Then:

- **Enter** runs the command shown.
- **Escape** stops the search and leaves the command on the line, to change before you press Enter. After Ctrl-R and `cmp`, Escape left this, with the cursor on the line:

  ```text
  learner@node1:~/lab/the-command-line/history$ cmp fruit.txt fruit-copy.txt && echo same
  ```
- **Ctrl-G** gives up the search and leaves the line empty, as it was.

Ctrl-R finds a command by a word you remember from it, so you need no number and no `!`.

## Where the history is kept

The list lives in the shell's memory. Ubuntu's `~/.bashrc`, the file every new account gets, sets how it is kept:

```console runnable
$ sed -n 11,20p ~/.bashrc
# don't put duplicate lines or lines starting with space in the history.
# See bash(1) for more options
HISTCONTROL=ignoreboth

# append to the history file, don't overwrite it
shopt -s histappend

# for setting history length see HISTSIZE and HISTFILESIZE in bash(1)
HISTSIZE=1000
HISTFILESIZE=2000

$ echo $HISTFILE $HISTSIZE $HISTFILESIZE $HISTCONTROL
/home/learner/.bash_history 1000 2000 ignoreboth
```

**`sed -n 11,20p`** prints lines 11 to 20 of the file; [[patterns-and-structured-text]] covers `sed`. They set four things:

- **`HISTFILE`**, which `~/.bashrc` leaves at Bash's default, is the file the list is saved to: **`/home/learner/.bash_history`**. A new shell reads it as it starts, so the commands of a terminal you closed are there in the next.
- **`HISTSIZE=1000`** is how many commands the list in memory keeps, and **`HISTFILESIZE=2000`** how many lines the file keeps. The oldest go first.
- **`shopt -s histappend`** turns on a shell option, `histappend`: when the shell exits it **adds** its commands to the file, instead of writing the file afresh with its own list. Two terminals open at once each add theirs.
- **`HISTCONTROL=ignoreboth`** is `ignorespace` and `ignoredups` together: a command that starts with a **space** is not kept, and one that is the **same as the one before it** is not kept again.

Here are both, and the file:

```console runnable
$ echo one
one

$ echo one
one

$  echo a secret word
a secret word

$ history 4
   32  sed -n 11,20p ~/.bashrc
   33  echo $HISTFILE $HISTSIZE $HISTFILESIZE $HISTCONTROL
   34  echo one
   35  history 4

$ history -a

$ tail -n 4 ~/.bash_history
echo $HISTFILE $HISTSIZE $HISTFILESIZE $HISTCONTROL
echo one
history 4
history -a
```

- **`echo one`** is there once: the second was the same as the first. **` echo a secret word`**, typed with a space in front, is not there at all. The space is how you keep a command with a password or a token in it out of the history.
- **`history -a`**, *append*, writes the commands this shell has added since it started, or since its last `-a`, to the end of the file now, instead of when the shell exits. **`tail -n 4`** shows them at the file's end, in the same form: no numbers, and without the two the list never had.

A shell writes the rest when it exits. Start a second Bash inside this one, run a command in it, and leave it:

```console runnable
$ bash

$ echo from the inner shell
from the inner shell

$ exit
exit

$ tail -n 3 ~/.bash_history
history -a
echo from the inner shell
exit
```

**`bash`** started a new shell, with the same prompt. It ran **`echo`**, and **`exit`** ended it, which added its two commands to the file after the outer shell's `history -a`. The outer shell's own commands since then are not in the file yet: they go in when its terminal closes.

## Choosing what is kept

Three more variables, and the rest of `history`'s options:

```console runnable
$ HISTIGNORE='ls:pwd:history*'

$ ls
fruit-copy.txt  fruit.txt  reports

$ pwd
/home/learner/lab/the-command-line/history

$ echo kept
kept

$ history 3
   39  tail -n 3 ~/.bash_history
   40  HISTIGNORE='ls:pwd:history*'
   41  echo kept
```

**`HISTIGNORE`** is a list of patterns, separated by colons, for commands not to keep. **`ls`** and **`pwd`** match exactly those commands alone; `ls -l` would still be kept. **`history*`**, with a `*` for anything after it, matches every `history` command, which is why `history 3` is not in its own output. The patterns are the shell's wildcards, the globbing lesson's subject.

```console runnable
$ HISTTIMEFORMAT='%F %T '

$ history 3
   40  2026-10-27 23:27:40 HISTIGNORE='ls:pwd:history*'
   41  2026-10-27 23:27:40 echo kept
   42  2026-10-27 23:27:41 HISTTIMEFORMAT='%F %T '

$ history -d 41

$ history 3
   39  2026-10-27 23:27:40 tail -n 3 ~/.bash_history
   40  2026-10-27 23:27:40 HISTIGNORE='ls:pwd:history*'
   41  2026-10-27 23:27:41 HISTTIMEFORMAT='%F %T '
```

- **`HISTTIMEFORMAT`** makes `history` show when each command ran, in the format given: **`%F`** is the date as year-month-day, **`%T`** the time, and the space keeps them apart from the command. Bash noted the time of every command all along; the variable only shows it, for the older entries too. The times are the sandbox's clock, in UTC.
- **`history -d 41`**, *delete*, took entry 41, `echo kept`, off the list, and the entries after it moved up a number: `HISTTIMEFORMAT=…` is 41 now.

```console runnable
$ unset HISTIGNORE HISTTIMEFORMAT

$ history -w saved.txt

$ tail -n 3 saved.txt
HISTTIMEFORMAT='%F %T '
unset HISTIGNORE HISTTIMEFORMAT
history -w saved.txt

$ wc -l saved.txt
43 saved.txt

$ history -c

$ history
    1  history
```

- **`unset`** removes the two variables, so every command is kept again and `history` shows no times.
- **`history -w saved.txt`**, *write*, writes the whole list to a file, as `~/.bash_history` holds it: one command a line, no numbers. With no name it writes to `$HISTFILE`, replacing what is there. **`wc -l`** counts all **43** entries.
- **`history -c`**, *clear*, empties the list in memory. The next `history` is entry **1**. `~/.bash_history` keeps what was written to it.

A variable you set at the prompt lasts until the shell exits. To keep a setting such as `HISTTIMEFORMAT` in every terminal, it goes in `~/.bashrc`, which this module's last lesson edits.

```quiz
id: history-saved
question: "With Ubuntu's ~/.bashrc, which of these commands does not go into the history list?"
options:
  - text: "export TOKEN=abc123, typed with a space before it"
    correct: true
  - "export TOKEN=abc123"
  - "history"
  - "A command that failed with an error"
explanation: "HISTCONTROL=ignoreboth includes ignorespace: a command starting with a space is not kept. history itself is kept unless HISTIGNORE says otherwise, and so is a command that fails: the history keeps what you typed, whatever it did."
```

```mistakes
- **Trusting a `!` blindly.** `!rm` runs the last command starting with `rm`, whatever it removed. Add `:p` first, or use Ctrl-R, which shows the command before you press Enter.
- **Writing `!` inside double quotes.** `echo "Hi!there"` fails with `event not found`. Use single quotes; a backslash inside double quotes stays in the output.
- **Taking `!^` for the first file.** It is word 1, which is often an option: after `ls -l notes.txt`, `!^` is `-l`. `!$` is safer for the last file.
- **Expecting `^old^new` to replace every match.** It replaces the first. For all of them, `!!:gs/old/new/`.
- **Looking for a terminal's commands in `~/.bash_history` while it is still open.** They are written when it exits, or when you run `history -a`.
- **Typing a secret without the space in front.** It stays in `~/.bash_history`. Delete it with `history -d`, then write the file again with `history -w`.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/the-command-line/history`. They use your terminal's own history, so run every command in the terminal, not in a script.

```task
id: history-hide-a-command
title: Keep a command out of the history
goal: |
  Run `echo visible-step`, and then `echo hidden-step` in a way that keeps it out of the history list. Then write this terminal's new commands to `~/.bash_history` now, without closing the terminal.
setup: mkdir -p /home/learner/lab/the-command-line/history
hints:
  - 'Ubuntu''s `HISTCONTROL=ignoreboth` leaves out a command that starts with a space.'
  - '`history -a` appends the commands this shell has added to `~/.bash_history`.'
checks:
  - name: ~/.bash_history has echo visible-step
    run: grep -qx 'echo visible-step' /home/learner/.bash_history && echo found
    expect: found
  - name: ~/.bash_history has no hidden-step
    run: grep -qx 'echo visible-step' /home/learner/.bash_history && grep -c 'echo hidden-step' /home/learner/.bash_history
    expect: "0"
solution: |
  cd ~/lab/the-command-line/history
  echo visible-step
   echo hidden-step
  history -a
```

```task
id: history-show-times
title: Show when commands ran
goal: |
  Make `history` show the date and time of each command, as `YYYY-MM-DD HH:MM:SS` before it, and save the last two entries of the list, with their times, in `~/lab/the-command-line/history/stamped.txt`.
setup: mkdir -p /home/learner/lab/the-command-line/history
hints:
  - '`HISTTIMEFORMAT` takes `date`''s format codes: `%F` is the date, `%T` the time. End it with a space.'
  - '`history 2` prints the last two entries; `>` sends them to a file.'
checks:
  - name: stamped.txt holds two numbered entries, each with a date and a time
    run: cat /home/learner/lab/the-command-line/history/stamped.txt
    match: ' *[0-9]+  [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} .+\n *[0-9]+  [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} .+'
solution: |
  cd ~/lab/the-command-line/history
  HISTTIMEFORMAT='%F %T '
  history 2 > stamped.txt
```

```task
id: history-write-the-list
title: Save the list to a file
goal: |
  Run `echo checkpoint-alpha`, then write this terminal's whole history list into `~/lab/the-command-line/history/saved.txt`, one command a line with no numbers, as `~/.bash_history` holds it.
setup: mkdir -p /home/learner/lab/the-command-line/history
hints:
  - '`history > file` would keep the numbers. One of `history`''s options writes the list as the history file holds it.'
  - '`history -w FILE` writes the list to FILE.'
checks:
  - name: saved.txt has echo checkpoint-alpha on a line of its own
    run: grep -qx 'echo checkpoint-alpha' /home/learner/lab/the-command-line/history/saved.txt && echo found
    expect: found
  - name: saved.txt has no entry numbers
    run: grep -qx 'echo checkpoint-alpha' /home/learner/lab/the-command-line/history/saved.txt && grep -c '^ *[0-9][0-9]*  ' /home/learner/lab/the-command-line/history/saved.txt
    expect: "0"
solution: |
  cd ~/lab/the-command-line/history
  echo checkpoint-alpha
  history -w saved.txt
```
