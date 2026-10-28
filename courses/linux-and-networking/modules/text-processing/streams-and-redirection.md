---
id: streams-and-redirection
title: Streams and redirection
summary: "Every program starts with three open files: standard input, standard output and standard error, numbered 0, 1 and 2. The shell decides where they go before the program runs. Send output to a file or add it to the end, keep errors apart from results or put both in one file, throw either away in /dev/null, feed a file in as input, and open and close numbered descriptors of your own with exec."
minutes: 40
objectives:
  - Say what file descriptors 0, 1 and 2 are, and find where a process's descriptors point in `/proc`
  - Send standard output to a file with `>` and `>>`, and say why `>` empties the file before the command runs
  - Send standard error with `2>`, merge it into standard output with `2>&1` in the right order, and use `&>`, `&>>` and `/dev/null`
  - Feed a file to standard input with `<`, and write a script's own errors to standard error with `>&2`
  - Open, use and close descriptors of your own with `exec`, and protect files with `noclobber`
sources:
  - title: "GNU Bash manual: Redirections"
    url: https://www.gnu.org/software/bash/manual/html_node/Redirections.html
  - title: "bash(1)"
    url: https://manpages.debian.org/unstable/bash/bash.1.en.html
  - title: "stdin(3)"
    url: https://man7.org/linux/man-pages/man3/stdin.3.html
  - title: "proc_pid_fd(5)"
    url: https://man7.org/linux/man-pages/man5/proc_pid_fd.5.html
  - title: "null(4)"
    url: https://man7.org/linux/man-pages/man4/null.4.html
  - title: "LPIC-1 objective 103.4"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "dup2(2)"
    url: https://man7.org/linux/man-pages/man2/dup2.2.html
    kind: docs
    note: "The system call behind 2>&1: it makes one descriptor a copy of another, which is why the order of redirections matters."
---

## Three open files

A program that prints, prints to a file. When it starts, it already has three files open, each under a number, its **file descriptor**:

| Number | Name | Used for | In a terminal |
|---|---|---|---|
| **0** | standard input, *stdin* | what the program reads | your keyboard |
| **1** | standard output, *stdout* | what it prints | your screen |
| **2** | standard error, *stderr* | its error messages | your screen |

In a terminal all three are the terminal itself. `/proc/PID/fd` lists a process's descriptors as links to what they are, and `$$` is your shell's process number:

```console runnable
$ mkdir -p ~/lab/text-processing/streams-and-redirection

$ cd ~/lab/text-processing/streams-and-redirection

$ readlink /proc/$$/fd/0 /proc/$$/fd/1 /proc/$$/fd/2
/dev/pts/0
/dev/pts/0
/dev/pts/0

$ tty
/dev/pts/0
```

`/dev/pts/0` is your terminal, as `tty` says; yours may have another number. A program run from this shell gets copies of the shell's three descriptors, so it reads the same keyboard and prints to the same screen.

```figure file-descriptors
A process in the middle with three numbered descriptors on its left and right edges. Descriptor 0, standard input, comes in from the keyboard of the terminal /dev/pts/0. Descriptors 1, standard output, and 2, standard error, both go out to the screen of the same terminal. Below, the same process after the shell has run it as  cmd < in.txt > out.txt 2> err.txt : 0 now comes from in.txt, 1 goes to out.txt and 2 to err.txt. The program still reads 0 and writes 1 and 2; only the shell's redirections changed what the numbers point at.
```

**Redirection** is the shell changing that before the program starts: opening a file and putting it under 0, 1 or 2. The program writes to descriptor 1 as always, and never learns where it went.

## Output to a file

`/proc/self` is the process that reads it. `readlink /proc/self/fd/1` therefore prints where `readlink`'s own standard output goes:

```console runnable
$ readlink /proc/self/fd/1
/dev/pts/0

$ readlink /proc/self/fd/1 > where.txt

$ cat where.txt
/home/learner/lab/text-processing/streams-and-redirection/where.txt
```

**`> FILE`** made the shell open `where.txt` for writing and give it to `readlink` as descriptor 1. Nothing appeared on the screen, and `readlink` reported a file it never opened itself.

`>` creates the file if it is not there, and **empties it if it is**. **`>>`** adds to the end instead:

```console runnable
$ echo one > notes.txt; echo two > notes.txt; cat notes.txt
two

$ echo three >> notes.txt; cat notes.txt
two
three
```

The emptying happens when the shell opens the file, before the command runs, and whether or not the command then prints anything. A redirection with no command at all just makes an empty file:

```console runnable
$ ls /nowhere > notes.txt
ls: cannot access '/nowhere': No such file or directory

$ stat -c '%s %n' notes.txt
0 notes.txt

$ > empty.txt

$ stat -c '%s %n' empty.txt
0 empty.txt
```

`ls` failed and printed nothing to standard output, and `notes.txt` was already empty. That is also why a command cannot read and write the same file through `>`:

```console runnable
$ printf 'cherry\napple\nbanana\n' > fruit.txt

$ sort fruit.txt > fruit.txt

$ stat -c '%s %n' fruit.txt
0 fruit.txt
```

The shell emptied `fruit.txt`, then started `sort`, which read an empty file. Write to another file and rename it, or use the program's own option for it where it has one, as `sort -o fruit.txt fruit.txt` does.

### noclobber

Bash's **`noclobber`** option makes `>` refuse to overwrite a file that exists. **`>|`** overwrites anyway, and `>>` still appends:

```console runnable
$ printf 'cherry\napple\nbanana\n' > fruit.txt

$ set -o noclobber

$ echo oops > fruit.txt
bash: fruit.txt: cannot overwrite existing file

$ echo kiwi >> fruit.txt

$ echo sure >| fruit.txt; cat fruit.txt
sure

$ set +o noclobber
```

`set -o` turns an option on and `set +o` off. Put `set -o noclobber` in `~/.bashrc` to have it in every shell.

## Standard error

Error messages go to descriptor 2, so `>` does not catch them:

```console runnable
$ ls /etc/hostname /nowhere
ls: cannot access '/nowhere': No such file or directory
/etc/hostname

$ ls /etc/hostname /nowhere > out.txt
ls: cannot access '/nowhere': No such file or directory

$ cat out.txt
/etc/hostname
```

`ls` reports names it cannot find first, then lists the rest. That split is the point of having two streams: the results go where you send them, and the errors still reach you.

A number in front of `>` names the descriptor. **`2>`** sends standard error, and `1>` is the same as `>`:

```console runnable
$ ls /etc/hostname /nowhere 2> err.txt
/etc/hostname

$ cat err.txt
ls: cannot access '/nowhere': No such file or directory

$ ls /etc/hostname /nowhere > out.txt 2> err.txt

$ cat out.txt err.txt
/etc/hostname
ls: cannot access '/nowhere': No such file or directory
```

### /dev/null

**`/dev/null`** is a device that throws away whatever is written to it and gives nothing back when read. Send a stream there to silence it:

```console runnable
$ ls /etc/hostname /nowhere 2> /dev/null
/etc/hostname

$ ls /etc/hostname /nowhere > /dev/null
ls: cannot access '/nowhere': No such file or directory

$ stat -c '%F, mode %a' /dev/null
character special file, mode 666

$ wc -c /dev/null
0 /dev/null
```

Every account may write to it. `2> /dev/null` hides every error, the ones you did not expect too, so use it where you know what the errors are.

### Both in one file

**`2>&1`** makes descriptor 2 a copy of descriptor 1: errors go wherever standard output goes *at that moment*. Redirections are done from left to right, so the order decides the result:

```console runnable
$ ls /etc/hostname /nowhere > all.txt 2>&1

$ cat all.txt
ls: cannot access '/nowhere': No such file or directory
/etc/hostname

$ ls /etc/hostname /nowhere 2>&1 > all.txt
ls: cannot access '/nowhere': No such file or directory

$ cat all.txt
/etc/hostname
```

In the first, `> all.txt` points 1 at the file, then `2>&1` points 2 at the same place. In the second, `2>&1` copies 1 while it is still the terminal, and only then does `> all.txt` move 1. `&` in `2>&1` says that `1` is a descriptor; `2>1` would write to a file called `1`.

Bash has a short form for both: **`&> FILE`** is `> FILE 2>&1`, and **`&>> FILE`** appends both:

```console runnable
$ ls /etc/hostname /nowhere &> all.txt

$ ls /etc/hostname /nowhere &>> all.txt

$ cat all.txt
ls: cannot access '/nowhere': No such file or directory
/etc/hostname
ls: cannot access '/nowhere': No such file or directory
/etc/hostname
```

`&>` is Bash's own; a script run by `sh` reads `cmd &> file` as `cmd &`, in the background, then `> file`. Write `> file 2>&1` in scripts meant for any shell.

### Errors of your own

**`>&2`**, short for `1>&2`, sends a command's standard output to standard error. A script uses it for its warnings, so that whoever runs it can keep them apart from the results:

```console runnable
$ printf '#!/bin/sh\necho "total: 42"\necho "warning: the cache was cold" >&2\n' > report.sh

$ chmod +x report.sh

$ ./report.sh
total: 42
warning: the cache was cold

$ ./report.sh 2> /dev/null
total: 42

$ ./report.sh > /dev/null
warning: the cache was cold
```

## Standard input

**`< FILE`** opens the file for reading and gives it to the command as descriptor 0. A program that reads standard input when it has no file name, as most text tools do, then reads the file:

```console runnable
$ printf 'one\ntwo\nthree\n' > lines.txt

$ wc -l lines.txt
3 lines.txt

$ wc -l < lines.txt
3

$ readlink /proc/self/fd/0 < lines.txt
/home/learner/lab/text-processing/streams-and-redirection/lines.txt
```

Given a name, `wc` opens the file itself and prints the name. Given standard input, it has no name to print: the shell opened the file. `wc -l` counts lines; this module's lesson Sorting and counting covers it.

With no file and no redirection, such a program reads the keyboard until you press **Ctrl+D** at the start of a line, which ends the input:

```console
$ wc -l
one
two
2
```

A file name of **`-`** means standard input to most programs, so input can sit between files:

```console runnable
$ echo middle | cat lines.txt - where.txt
one
two
three
middle
/home/learner/lab/text-processing/streams-and-redirection/where.txt
```

The `|` before `cat`, a pipe, is the next lesson's subject: it gives `echo`'s output to `cat` as standard input. **`<>`** opens a file for reading and writing at once; it is rare outside `exec`, below.

## Descriptors of your own

Descriptors 3 and up are free for your own files. **`exec`** with only redirections, and no command, applies them to the shell itself, where they stay until you close them:

```console runnable
$ exec 3> steps.log

$ readlink /proc/$$/fd/3
/home/learner/lab/text-processing/streams-and-redirection/steps.log

$ echo "step 1: fetch" >&3

$ echo "step 2: build" >&3

$ exec 3>&-

$ cat steps.log
step 1: fetch
step 2: build

$ echo "step 3: test" >&3
bash: 3: Bad file descriptor
```

`exec 3> steps.log` opened the file once, and every `>&3` wrote to it without opening it again. **`3>&-`** closed it. The same works for reading: each `read` from the descriptor takes the next line, where `< FILE` on every `read` would start at the top each time:

```console runnable
$ exec 4< lines.txt

$ read -r first <&4; read -r second <&4

$ echo "$first, then $second"
one, then two

$ exec 4<&-
```

`read -r NAME` reads one line into a variable. Instead of picking a number, **`{NAME}>`** lets Bash pick a free one, 10 or above, and store it in the variable:

```console runnable
$ exec {log}>> steps.log

$ echo "log is descriptor $log"
log is descriptor 10

$ echo "step 3: test" >&$log

$ exec {log}>&-

$ cat steps.log
step 1: fetch
step 2: build
step 3: test
```

A program can expect a descriptor above 2 to be open. This script writes its progress to 3; run without it, every progress line fails:

```console runnable
$ printf '#!/bin/sh\necho "fetching" >&3\necho "result: ok"\necho "done" >&3\n' > progress.sh

$ chmod +x progress.sh

$ ./progress.sh
./progress.sh: 2: 3: Bad file descriptor
result: ok
./progress.sh: 4: 3: Bad file descriptor

$ ./progress.sh 3> progress.log
result: ok

$ cat progress.log
fetching
done
```

The script runs under `/bin/sh`, which is dash, and dash words its errors as script, line, then what failed: `./progress.sh: 2: 3: Bad file descriptor` is line 2 of `./progress.sh`, and the descriptor it could not write to, 3. The errors went to standard error, and `result: ok` still came out between them: a failed redirection skips only its own command. `3> progress.log` opened descriptor 3 before the script started, so both progress lines had somewhere to go.

### The whole shell at once

`exec > FILE` points the shell's own standard output at the file, so every command after it writes there. In a terminal that hides everything until you put it back, so try it in a subshell, the round brackets, whose redirections end with it:

```console runnable
$ ( exec > all-of-it.txt; echo first; echo second )

$ cat all-of-it.txt
first
second
```

Scripts use `exec > LOGFILE 2>&1` at the top to log everything they do.

## Where a redirection goes

A redirection belongs to one command and may stand anywhere in it, even first. To send several commands to one file, group them with braces, or redirect a whole loop after its `done`:

```console runnable
$ < lines.txt wc -l
3

$ { echo header; cat lines.txt; } > grouped.txt

$ for n in 1 2 3; do echo "line $n"; done > loop.txt

$ cat grouped.txt loop.txt
header
one
two
three
line 1
line 2
line 3
```

The braces need spaces inside them and a `;` before the `}`. The **shell** does every redirection, before the command starts, with the shell's permissions. So `sudo` cannot help one:

```console runnable
$ sudo install -m 644 /dev/null owned-by-root.txt

$ sudo echo hello > owned-by-root.txt
bash: owned-by-root.txt: Permission denied

$ sudo sh -c 'echo hello > owned-by-root.txt'

$ cat owned-by-root.txt
hello
```

`sudo` ran `echo` as root, but your shell, as learner, had already failed to open the file. `sh -c` runs the whole command line, redirection included, in a shell that `sudo` starts as root. The next lesson's `tee` is the usual way.

## The commands

| Write | Does |
|---|---|
| `cmd > file`, `cmd 1> file` | standard output to the file, emptied first |
| `cmd >> file` | standard output added to the end of the file |
| `cmd 2> file`, `cmd 2>> file` | standard error to the file |
| `cmd > file 2>&1`, `cmd &> file` | both to the file, errors where output goes |
| `cmd >> file 2>&1`, `cmd &>> file` | both added to the file |
| `cmd 2> /dev/null` | errors thrown away |
| `cmd < file` | the file as standard input |
| `echo msg >&2` | a message to standard error |
| `exec 3> file`, `exec 3< file`, `exec 3>&-` | open a descriptor for writing or reading, close it |
| `exec {name}> file` | open on a free descriptor, its number in `$name` |
| `set -o noclobber`, `cmd >\| file` | refuse to overwrite with `>`; overwrite anyway |

```quiz
id: sr-order
question: "Which command puts both ls's list and its error message into all.txt?"
options:
  - "ls /etc/hostname /nowhere 2>&1 > all.txt"
  - text: "ls /etc/hostname /nowhere > all.txt 2>&1"
    correct: true
  - "ls /etc/hostname /nowhere 2> all.txt"
  - "ls /etc/hostname /nowhere > all.txt 2>1"
explanation: "Redirections run left to right. > all.txt points 1 at the file, then 2>&1 copies 1, the file. Written the other way round, 2 copies 1 while it is still the terminal. 2>1 writes the errors to a file named 1."
```

```quiz
id: sr-truncate
question: "You run  sort names.txt > names.txt . What is in names.txt afterwards?"
options:
  - "The names, sorted"
  - "The names, unsorted"
  - text: "Nothing: the shell emptied it before sort started reading"
    correct: true
  - "An error message from sort"
explanation: "The shell opens names.txt for > first, which empties it, and only then starts sort, which reads an empty file. Write to another file and rename it, or use sort -o names.txt names.txt."
```

```quiz
id: sr-exec-close
question: "After  exec 3> steps.log , what does  exec 3>&-  do?"
options:
  - "Deletes steps.log"
  - "Empties steps.log"
  - text: "Closes descriptor 3 in the shell; steps.log keeps what was written"
    correct: true
  - "Sends descriptor 3 to standard output"
explanation: "n>&- closes descriptor n. Anything written to it is in the file already; a later >&3 fails with Bad file descriptor until something opens 3 again."
```

```quiz
id: sr-sudo-redirect
question: "Why does  sudo echo hi > /etc/motd  fail for a user who may run anything with sudo?"
options:
  - "echo cannot be run with sudo"
  - text: "The user's own shell opens /etc/motd for the redirection, before sudo starts, and the user may not write it"
    correct: true
  - "sudo drops standard output"
  - "/etc/motd is immutable"
explanation: "Redirections are the shell's job and happen before the command runs, with the shell's permissions. sudo sh -c 'echo hi > /etc/motd' or echo hi | sudo tee /etc/motd does the opening as root."
```

```mistakes
- **`sort file > file`, or any command reading and writing one file through `>`.** The shell empties the file first. Write to a new file and `mv` it over, or use the program's own option (`sort -o`).
- **`2>&1` before `>`.** `cmd 2>&1 > file` still prints errors on the screen. Put `2>&1` after the redirection it should copy.
- **`2>1`.** Without the `&`, `1` is a file name, and the errors go into a file called `1`.
- **`&>` in an `sh` script.** It is Bash's; `sh` runs the command in the background and empties the file. Write `> file 2>&1`.
- **`2> /dev/null` on everything.** It hides the errors you did not expect along with the ones you did.
- **`sudo cmd > protected-file`.** The redirection is your shell's, not root's. Use `sudo sh -c '…'` or `| sudo tee`.
- **Forgetting to close a descriptor opened with `exec`.** It stays open, and the file busy, until the shell exits. Close it with `exec 3>&-`.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/text-processing/streams-and-redirection`.

```task
id: sr-split
title: Results apart from warnings
goal: |
  `~/lab/text-processing/streams-and-redirection/survey.sh` prints three result lines and, among them, two warnings. Run it once so that its results end up in `results.txt` and its warnings in `warnings.txt`, in that folder, with nothing else in either file.
setup: |
  mkdir -p /home/learner/lab/text-processing/streams-and-redirection
  cd /home/learner/lab/text-processing/streams-and-redirection && rm -f results.txt warnings.txt && printf '#!/bin/sh\necho "disk: 41%%"\necho "warning: /var is 93%% full" >&2\necho "memory: 2.1G free"\necho "warning: swap is off" >&2\necho "load: 0.30"\n' > survey.sh && chmod 755 survey.sh
hints:
  - 'Run `./survey.sh` first to see what it prints. The warnings go to standard error.'
  - '`>` takes standard output and `2>` standard error, both on one command line.'
checks:
  - name: results.txt holds the three results
    run: cat /home/learner/lab/text-processing/streams-and-redirection/results.txt
    expect: |
      disk: 41%
      memory: 2.1G free
      load: 0.30
  - name: warnings.txt holds the two warnings
    run: cat /home/learner/lab/text-processing/streams-and-redirection/warnings.txt
    expect: |
      warning: /var is 93% full
      warning: swap is off
solution: |
  cd ~/lab/text-processing/streams-and-redirection
  ./survey.sh > results.txt 2> warnings.txt
  cat results.txt warnings.txt
```

```task
id: sr-append-both
title: One log for two runs
goal: |
  `~/lab/text-processing/streams-and-redirection/nightly.sh` counts its runs and prints three lines each time, one of them a warning on standard error. Run it twice, so that `nightly.log` in that folder holds everything both runs printed, output and warnings, in the order they printed it.
setup: |
  mkdir -p /home/learner/lab/text-processing/streams-and-redirection
  cd /home/learner/lab/text-processing/streams-and-redirection && rm -f nightly.log .nightly-count && printf '#!/bin/sh\nn=$(cat .nightly-count 2>/dev/null || echo 0)\nn=$((n + 1))\necho $n > .nightly-count\necho "run $n: start"\necho "run $n: 2 files skipped" >&2\necho "run $n: done"\n' > nightly.sh && chmod 755 nightly.sh
hints:
  - '`>` empties the file on every run; `>>` adds to it.'
  - 'Send standard error where standard output goes with `2>&1`, after the redirection of standard output. Bash''s `&>>` does both.'
  - 'Run `rm .nightly-count nightly.log` to start again.'
checks:
  - name: nightly.log holds both runs, warnings included, in order
    run: cat /home/learner/lab/text-processing/streams-and-redirection/nightly.log
    expect: |
      run 1: start
      run 1: 2 files skipped
      run 1: done
      run 2: start
      run 2: 2 files skipped
      run 2: done
solution: |
  cd ~/lab/text-processing/streams-and-redirection
  ./nightly.sh >> nightly.log 2>&1
  ./nightly.sh >> nightly.log 2>&1
  cat nightly.log
```

```task
id: sr-three-ways
title: Progress, result and errors
goal: |
  `~/lab/text-processing/streams-and-redirection/deploy.sh` writes its progress to file descriptor 3, its result to standard output and its errors to standard error. Run it once so that its progress goes into `deploy-progress.log` and its result into `deploy-result.txt`, in that folder, and its errors are thrown away rather than written to any file.
setup: |
  mkdir -p /home/learner/lab/text-processing/streams-and-redirection
  cd /home/learner/lab/text-processing/streams-and-redirection && rm -f deploy-progress.log deploy-result.txt .deploy-stderr && printf '#!/bin/sh\nreadlink /proc/$$/fd/2 > .deploy-stderr\necho "copying files" >&3\necho "cp: cannot stat old.conf: No such file" >&2\necho "restarting" >&3\necho "deployed version 1.4"\n' > deploy.sh && chmod 755 deploy.sh
hints:
  - '`3> FILE` opens a file as descriptor 3 for one command, as `>` does for 1.'
  - '`/dev/null` throws away whatever is written to it.'
  - 'The script notes where its standard error pointed in `.deploy-stderr`, with `readlink`; `cat .deploy-stderr` after a run.'
checks:
  - name: deploy-progress.log holds the progress
    run: cat /home/learner/lab/text-processing/streams-and-redirection/deploy-progress.log
    expect: |
      copying files
      restarting
  - name: deploy-result.txt holds the result, and the errors went to /dev/null
    run: cd /home/learner/lab/text-processing/streams-and-redirection && cat deploy-result.txt .deploy-stderr
    expect: |
      deployed version 1.4
      /dev/null
solution: |
  cd ~/lab/text-processing/streams-and-redirection
  ./deploy.sh 3> deploy-progress.log > deploy-result.txt 2> /dev/null
  cat deploy-progress.log deploy-result.txt
```
