---
id: running-commands
title: Running commands
summary: "Split a command line into its name, options and arguments the way the shell and the program do. Combine short options, give long ones their values, end the options with -- to reach a file called -r, and read every command's result from its exit status with echo $?, then let && and || act on it."
minutes: 35
objectives:
  - Split a command line into the command name, its options and its arguments
  - Quote an argument that contains a space so it stays one word
  - Combine short options, and give an option its value in each of the forms GNU programs accept
  - End the options with `--` so an argument that starts with a dash is not read as one
  - Read a command's exit status with `echo $?`, and what 0, 1, 2 and 127 mean
  - Run one command after another with `;`, `&&` and `||`
sources:
  - title: "LPIC-1 objective 103.1: Work on the command line"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
  - title: "GNU Bash manual: Simple Commands"
    url: https://www.gnu.org/software/bash/manual/html_node/Simple-Commands.html
  - title: "GNU Bash manual: Exit Status"
    url: https://www.gnu.org/software/bash/manual/html_node/Exit-Status.html
  - title: "GNU Bash manual: Lists of Commands"
    url: https://www.gnu.org/software/bash/manual/html_node/Lists.html
  - title: "POSIX: Utility Conventions"
    url: https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap12.html
  - title: "GNU coreutils: Common options"
    url: https://www.gnu.org/software/coreutils/manual/html_node/Common-options.html
  - title: "ls(1)"
    url: https://man7.org/linux/man-pages/man1/ls.1.html
  - title: "head(1)"
    url: https://man7.org/linux/man-pages/man1/head.1.html
resources:
  - title: "GNU C Library: Program Argument Syntax Conventions"
    url: https://www.gnu.org/software/libc/manual/html_node/Argument-Syntax.html
    kind: reference
    note: "The rules GNU programs follow for short and long options, which is why most commands on Linux read options the same way."
  - title: "The Linux Command Line, chapter 5: Working with Commands"
    url: https://linuxcommand.org/tlcl.php
    kind: book
    note: "Commands, options and arguments again, with more examples."
  - title: "GNU grep manual: Exit Status"
    url: https://www.gnu.org/software/grep/manual/html_node/Exit-Status.html
    kind: reference
    note: "grep's three exit statuses, and the one case where -q changes them."
---

## Words, options and arguments

The shell reads a command line as a list of **words**, separated by spaces. The first word is the **command name**, the program to run. The words after it are handed to that program, which decides what they mean: some are **options**, which change how it works, and the rest are **arguments**, the things it works on. Make a directory to work in:

```console runnable
$ mkdir -p ~/lab/getting-started/running-commands

$ cd ~/lab/getting-started/running-commands

$ mkdir two words

$ ls
two  words

$ rmdir two words

$ mkdir 'two words'

$ ls
'two words'
```

`mkdir two words` has three words, so `mkdir` receives two arguments and makes two directories, **`two`** and **`words`**, which `ls` lists side by side. `rmdir two words` removes both again. This module's lesson on working with files covers both commands; for now, notice that each was silent because it succeeded.

The quotes in **`mkdir 'two words'`** keep the space inside one word, so `mkdir` receives one argument and makes one directory whose name has a space in it. The quotes are for the shell: it removes them before `mkdir` runs, and they are not part of the name. `ls` shows the name as **`'two words'`** with quotes of its own, so you can see where it begins and ends; they are not in the name either.

Write a small file to work with:

```console runnable
$ printf 'one\ntwo\nthree\nfour\n' > numbers.txt

$ ls -l
total 8
-rw-r--r-- 1 learner learner   19 Oct 27 22:20  numbers.txt
drwxr-xr-x 2 learner learner 4096 Oct 27 22:20 'two words'
```

`printf` prints its first argument, the *format*, turning each **`\n`** into a newline, so `numbers.txt` gets four lines. `>` sends that into the file, as in the first lesson.

**`-l`** is an option: it asks `ls` for its long format, one line per file. The first line, **`total 8`**, is the disk space the listed files take, in blocks of 1 KiB. Then each line has the same columns:

- **`-rw-r--r--`** or **`drwxr-xr-x`**: the type, `-` for a file and `d` for a directory, then who may read, write and enter it. [[users-and-permissions]] reads these.
- **`1`** or **`2`**: how many names the file has, its *links*.
- **`learner learner`**: the owner and the group.
- **`19`** or **`4096`**: the size in bytes. The 19 bytes are the four words and their four newlines; a directory takes 4096 bytes, one block, however few names it holds.
- **`Oct 27 22:20`**: when it last changed.
- The name. `ls` puts a space before `numbers.txt` so the names line up with the quoted one.

## Short options, long options and their values

```console runnable
$ ls -a
 .   ..   numbers.txt  'two words'

$ ls -l -a
total 16
drwxr-xr-x 3 learner learner 4096 Oct 27 22:20  .
drwxr-xr-x 5 learner learner 4096 Oct 27 22:20  ..
-rw-r--r-- 1 learner learner   19 Oct 27 22:20  numbers.txt
drwxr-xr-x 2 learner learner 4096 Oct 27 22:20 'two words'

$ ls -la
total 16
drwxr-xr-x 3 learner learner 4096 Oct 27 22:20  .
drwxr-xr-x 5 learner learner 4096 Oct 27 22:20  ..
-rw-r--r-- 1 learner learner   19 Oct 27 22:20  numbers.txt
drwxr-xr-x 2 learner learner 4096 Oct 27 22:20 'two words'

$ ls --all
 .   ..   numbers.txt  'two words'

$ ls -l --all
total 16
drwxr-xr-x 3 learner learner 4096 Oct 27 22:20  .
drwxr-xr-x 5 learner learner 4096 Oct 27 22:20  ..
-rw-r--r-- 1 learner learner   19 Oct 27 22:20  numbers.txt
drwxr-xr-x 2 learner learner 4096 Oct 27 22:20 'two words'
```

**`-a`** shows every name, including those that start with a dot, which `ls` hides by default. Every directory has two: **`.`**, the directory itself, and **`..`**, the one above it. The `total` grows to 16 because two more directories are listed.

A **short option** is a dash and one letter. You can give them separately, **`-l -a`**, or together after one dash, **`-la`**; the two outputs are the same. `-al` would be too: the order of options rarely matters.

A **long option** is two dashes and a word, such as **`--all`**, the long name of `-a`. Long names are easier to read in a script, and short ones quicker to type; most GNU programs have both for their common options, and some options have only a long name. You can mix the two kinds, as in **`ls -l --all`**.

Some options take a value. `head` prints the first lines of a file, ten unless told otherwise, and `-n` says how many:

```console runnable
$ head -n 2 numbers.txt
one
two

$ head -n2 numbers.txt
one
two

$ head --lines=2 numbers.txt
one
two

$ head --lines 2 numbers.txt
one
two

$ head --li=2 numbers.txt
one
two
```

All five print the first two lines, **`one`** and **`two`**. A short option's value can be the next word, **`-n 2`**, or follow the letter directly, **`-n2`**. A long option's value follows an `=`, **`--lines=2`**, or is the next word, **`--lines 2`**. GNU programs also accept any unambiguous start of a long name, so **`--li=2`** works because no other `head` option begins with `li`. Write long names in full in anything you keep; an abbreviation that is unique today can stop being unique when a later version adds an option.

GNU programs read options wherever they are on the line, even after the arguments:

```console runnable
$ ls -ld 'two words'
drwxr-xr-x 2 learner learner 4096 Oct 27 22:20 'two words'

$ ls -d 'two words' -l
drwxr-xr-x 2 learner learner 4096 Oct 27 22:20 'two words'
```

**`-d`** makes `ls` describe a directory itself instead of listing what is in it, and both commands print the same line. Programs on other Unix systems, and many outside GNU, stop reading options at the first argument, so put options first and your commands work everywhere.

## When a command fails

A command that cannot do what you asked says so. It also reports its result without printing anything: an **exit status**, a number from 0 to 255 it hands back to the shell as it ends. The shell keeps the last one in **`$?`**:

```console runnable
$ ls -j
ls: invalid option -- 'j'
Try 'ls --help' for more information.

$ echo $?
2

$ ls nosuchfile
ls: cannot access 'nosuchfile': No such file or directory

$ echo $?
2

$ ls numbers.txt
numbers.txt

$ echo $?
0

$ echo $?
0
```

Error messages start with the program's name. **`ls: invalid option -- 'j'`**: `ls` has no `-j`, and it points to `ls --help`. **`ls: cannot access 'nosuchfile': No such file or directory`**: the option was fine, but the argument names nothing. In both cases `ls` gave up, and `echo $?` prints its status, **`2`**.

**`0`** means success, and anything else means some kind of failure. What each other number means is up to the program, and its help or manual says. `ls --help` ends with its list: 0 if OK, 1 for minor problems such as an unreadable subdirectory, and **`2`** for serious trouble, which both an unknown option and a missing argument are.

`$?` is replaced after every command, including `echo`. That is why the second **`echo $?`** prints **`0`**: it reports the first `echo`, which succeeded. Read `$?` immediately after the command you care about.

```console runnable
$ true

$ echo $?
0

$ false

$ echo $?
1

$ grep -q three numbers.txt

$ echo $?
0

$ grep -q five numbers.txt

$ echo $?
1

$ grep -q three nosuchfile
grep: nosuchfile: No such file or directory

$ echo $?
2

$ nosuchcommand
bash: nosuchcommand: command not found

$ echo $?
127
```

- **`true`** does nothing and succeeds, **`0`**; **`false`** does nothing and fails, **`1`**. Scripts use them as fixed answers.
- `grep -q` searches quietly: **`-q`** tells it to print nothing and only set its status. It finds `three` in the file, **`0`**, and does not find `five`, **`1`**. For `grep`, 1 does not mean an error, only *no match*: a question with the answer no.
- With a file that is not there, `grep` prints an error and exits **`2`**, its status for trouble. So `grep`'s three answers are found, not found and could not look.
- **`bash: nosuchcommand: command not found`** comes from the shell itself, because there was no program to run. Bash sets **`127`** for that, and 126 for a program it found but could not run.

```quiz
id: commands-exit-status
question: You run grep -q error app.log and then echo $? prints 1. What does that tell you?
options:
  - grep failed to read app.log
  - text: grep read app.log and found no line containing error
    correct: true
  - grep found one matching line
  - The command does not exist
explain: grep exits 0 when it finds a match, 1 when it finds none, and 2 when something went wrong, such as a missing file. 127 would mean no grep at all.
```

## The end of the options: --

A program decides that a word is an option because it starts with a dash. That is a problem when an argument starts with one too:

```console runnable
$ touch ./-r

$ ls
 -r   numbers.txt  'two words'

$ rm -r
rm: missing operand
Try 'rm --help' for more information.

$ echo $?
1

$ rm -- -r

$ ls
 numbers.txt  'two words'

$ ls -- -l
ls: cannot access '-l': No such file or directory
```

`touch` makes an empty file. Writing the name as **`./-r`**, *in this directory, the file `-r`*, keeps it from starting with a dash, and `ls` shows a file called **`-r`**.

`rm -r` does not remove it. `rm` reads `-r` as its *recursive* option, which you will meet with directories, and then finds nothing left to remove: **`rm: missing operand`**, status **`1`**. An *operand* is what POSIX's conventions call an argument.

**`--`** on its own means *the options end here*: every word after it is an argument, whatever it starts with. **`rm -- -r`** removes the file, and `ls` no longer lists it. The same rule turns `-l` into a name: **`ls -- -l`** looks for a file called `-l` and reports **`cannot access '-l'`**. Almost every program on Linux follows this rule, which POSIX's utility conventions set out, so `--` is the general answer to a file name that looks like an option. `./-r` is the other, and it works for any program that takes a path.

Here is a command line with every kind of word, and what `ls` receives from it. `printf '<%s>\n'` prints each argument it is given on its own line, between angle brackets, so you can see where the shell split the line:

```console runnable
$ printf '<%s>\n' ls -l --all -- 'two words' numbers.txt
<ls>
<-l>
<--all>
<-->
<two words>
<numbers.txt>

$ printf '<%s>\n' ls -l --all -- two words numbers.txt
<ls>
<-l>
<--all>
<-->
<two>
<words>
<numbers.txt>

$ ls -l --all -- 'two words' numbers.txt
-rw-r--r-- 1 learner learner   19 Oct 27 22:20  numbers.txt

'two words':
total 8
drwxr-xr-x 2 learner learner 4096 Oct 27 22:20 .
drwxr-xr-x 3 learner learner 4096 Oct 27 22:20 ..
```

```figure command-words
The shell splits the line at the spaces outside quotes and removes the quotes; ls then reads -l and --all as options, stops at --, and takes the rest as arguments.
```

With the quotes there are six words, and **`<two words>`** is one of them, its space kept and its quotes gone. Without them there are seven: **`<two>`** and **`<words>`** are separate arguments, and `ls` would look for two names that do not exist. The shell does the splitting and the quote removal before the program starts; the program does the reading of options.

The real `ls` then lists both arguments: the file **`numbers.txt`** on one line, then, under the heading **`'two words':`**, the directory's contents, which are only its own `.` and `..` entries. `ls` lists files first and each directory after, under its name. [[the-command-line]] goes further into how the shell splits and quotes.

```quiz
id: commands-double-dash
question: A directory holds a file called -f. Which command deletes it?
options:
  - '`rm -f`'
  - text: '`rm -- -f`'
    correct: true
  - '`rm "-f"`'
  - '`rm --f`'
explain: The shell removes quotes before rm runs, so rm "-f" still receives -f and reads it as an option. After --, every word is an argument. rm ./-f works too.
```

## One command after another

The exit status is what lets one command depend on another:

```console runnable
$ grep -q three numbers.txt && echo found
found

$ grep -q five numbers.txt && echo found

$ grep -q five numbers.txt || echo missing
missing

$ ls numbers.txt; ls nosuchfile; echo done
numbers.txt
ls: cannot access 'nosuchfile': No such file or directory
done
```

- **`&&`** runs the command after it only if the one before it succeeded. `three` is in the file, so **`found`** is printed; `five` is not, so `echo` does not run and nothing is printed.
- **`||`** runs the command after it only if the one before it failed, so **`missing`** is printed.
- **`;`** runs the commands one after another whatever happens. The second `ls` fails, and **`done`** is printed anyway.

A line such as `mkdir build && cd build` reads naturally: make the directory, and only if that worked, go into it. [[scripting-basics]] builds whole scripts on these.

```mistakes
- **Leaving a space unquoted.** `mkdir two words` makes two directories. Quote a name with a space in it, `'two words'`.
- **Thinking quotes protect a leading dash.** The shell removes them, so the program still sees `-f`. Use `--`, or write the path as `./-f`.
- **Reading `$?` too late.** Every command replaces it, `echo` included. Check it right after the command you mean.
- **Treating every non-zero status as an error.** `grep` exits 1 when it simply finds nothing; check what the program's documentation says each number means.
- **Abbreviating long options in scripts.** `--li` works only while no other option starts with `li`. Write the full name.
- **Putting options after arguments everywhere.** GNU programs accept it; many others stop reading options at the first argument.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/getting-started/running-commands`.

```task
id: commands-record-statuses
title: Record three exit statuses
goal: |
  In `~/lab/getting-started/running-commands`, write `statuses.txt` with three lines: the exit status of `ls /etc/hostname`, then of `ls /etc/nosuchfile`, then of `grep -q nosuchuser /etc/passwd`. Run each command, then save its status.
setup: mkdir -p /home/learner/lab/getting-started/running-commands
hints:
  - 'Right after each command, `echo $?` prints its status.'
  - 'Send the first status into the file with `>`, and add the next two with `>>`.'
  - 'Do not run anything between a command and its `echo $?`: that would replace the status.'
checks:
  - name: statuses.txt holds 0, 2 and 1, one per line
    run: cat /home/learner/lab/getting-started/running-commands/statuses.txt
    expect: |
      0
      2
      1
solution: |
  cd ~/lab/getting-started/running-commands
  ls /etc/hostname
  echo $? > statuses.txt
  ls /etc/nosuchfile
  echo $? >> statuses.txt
  grep -q nosuchuser /etc/passwd
  echo $? >> statuses.txt
  cat statuses.txt
```

```task
id: commands-remove-dash-file
title: Delete a file whose name starts with a dash
goal: |
  The button below makes `~/lab/getting-started/running-commands/dashes`, holding a file called `-v` and a file called `notes.txt`. Delete `-v` and keep `notes.txt`.
setup: |
  d=/home/learner/lab/getting-started/running-commands/dashes
  mkdir -p "$d"
  [ -e "$d/notes.txt" ] || printf 'keep me\n' > "$d/notes.txt"
  [ -e "$d/-v" ] || : > "$d/-v"
hints:
  - '`rm -v` reads `-v` as an option, and quoting it does not help.'
  - '`--` ends the options, so the next word is a name. `./-v` works too.'
checks:
  - name: -v is gone
    run: test ! -e /home/learner/lab/getting-started/running-commands/dashes/-v && echo gone
    expect: gone
  - name: notes.txt is still there, unchanged, beside the removed file
    run: cd /home/learner/lab/getting-started/running-commands/dashes && test ! -e ./-v && cat notes.txt
    expect: keep me
solution: |
  cd ~/lab/getting-started/running-commands/dashes
  rm -- -v
  ls
```

```task
id: commands-quoted-argument
title: Read the top of a file with a space in its name
goal: |
  The button below makes `~/lab/getting-started/running-commands/my notes.txt`, with five lines. In that directory, write `top.txt` with its first three lines, using `head`.
setup: |
  d=/home/learner/lab/getting-started/running-commands
  mkdir -p "$d"
  [ -e "$d/my notes.txt" ] || printf 'buy bread\ncall the bank\nwater the plants\nbook the train\nreturn the library books\n' > "$d/my notes.txt"
hints:
  - "The name has a space in it, so quote it: `'my notes.txt'`."
  - '`head -n 3` and `head --lines=3` both print three lines.'
checks:
  - name: top.txt has the first three lines of my notes.txt
    run: cat '/home/learner/lab/getting-started/running-commands/top.txt'
    expect: |
      buy bread
      call the bank
      water the plants
solution: |
  cd ~/lab/getting-started/running-commands
  head --lines=3 'my notes.txt' > top.txt
  cat top.txt
```
