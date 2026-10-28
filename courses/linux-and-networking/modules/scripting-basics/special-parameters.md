---
id: special-parameters
title: Special parameters
summary: "A script gets its arguments as the positional parameters $1, $2 and on, and Bash keeps a handful of other values under one-character names. Read $0, $1 to ${10}, $# and $?, pass every argument on unchanged with \"$@\", see what $*, \"$*\" and an unquoted $@ do to names with spaces, drop arguments with shift, set them with set --, find the files beside a script from $0, and read $$, $! and $_."
minutes: 40
objectives:
  - Read a script's name and arguments with `$0`, `$1` to `${10}` and `$#`, and set them in a shell with `set --`
  - Pass every argument on unchanged with `"$@"`, and say what `"$*"`, `$@` and `$*` do instead
  - Drop the first arguments with `shift` and `shift N`
  - Use `$?`, `PIPESTATUS`, `$$`, `$!` and `$_`, and find the folder a script lives in from `$0`
sources:
  - title: "Bash Reference Manual: Positional Parameters"
    url: https://www.gnu.org/software/bash/manual/html_node/Positional-Parameters.html
  - title: "Bash Reference Manual: Special Parameters"
    url: https://www.gnu.org/software/bash/manual/html_node/Special-Parameters.html
  - title: "POSIX Shell Command Language: Special Parameters"
    url: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html#tag_19_05_02
  - title: "LPIC-1 objective 105.2"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "BashFAQ/028: How do I determine the location of my script?"
    url: https://mywiki.wooledge.org/BashFAQ/028
    kind: article
    note: "Why $0 is not always the script's own path, and what to do instead when it matters."
---

## A script's arguments

The words after a script's name are its **arguments**, and the script reads them as **positional parameters**: `$1` is the first, `$2` the second, and so on. `$0` is the name the script was run by, and `$#` is how many arguments there are:

```sh runnable
mkdir -p ~/lab/scripting-basics/special-parameters
cd ~/lab/scripting-basics/special-parameters
cat > args.sh <<'EOF'
#!/bin/bash
echo "script: $0"
echo "first: $1, second: $2"
echo "count: $#"
EOF
chmod +x args.sh
```

```console runnable
$ ./args.sh red green blue
script: ./args.sh
first: red, second: green
count: 3

$ ./args.sh 'light red'
script: ./args.sh
first: light red, second:
count: 1

$ bash args.sh
script: args.sh
first: , second:
count: 0
```

- With three words, `$1` and `$2` were the first two, and `$#` counted all three; `blue` was `$3`.
- `'light red'` was one argument, as the quotes made it, so `$1` held the space and `$2` was empty.
- With none, both expanded to nothing and `$#` was 0. `$0` is whatever started the script: `./args.sh` by its path, `args.sh` when `bash` was given the name.

Past `$9`, the number needs braces. `$10` is `$1` with a `0` after it. **`set -- WORD…`** sets the positional parameters of the shell you are in, which makes them easy to try at the prompt:

```console runnable
$ set -- a b c d e f g h i j k

$ echo "$# parameters; \$10 is $10, \${10} is ${10}"
11 parameters; $10 is a0, ${10} is j

$ set -- one 'two three'; echo "$#: [$1] [$2]"
2: [one] [two three]
```

`\$` printed a dollar sign as it is. `set --` with nothing after it clears them all.

## All of them: "$@" and "$*"

Four ways of writing "every argument" give different words. This script prints each word it is given on its own line, in brackets, so the edges show:

```sh runnable
cat > forms.sh <<'EOF'
#!/bin/bash
echo "$# arguments"
echo 'as "$@":'; printf '  [%s]\n' "$@"
echo 'as "$*":'; printf '  [%s]\n' "$*"
echo 'as $@ or $*:'; printf '  [%s]\n' $@
EOF
chmod +x forms.sh
```

```console runnable
$ ./forms.sh 'my file.txt' notes.txt ''
3 arguments
as "$@":
  [my file.txt]
  [notes.txt]
  []
as "$*":
  [my file.txt notes.txt ]
as $@ or $*:
  [my]
  [file.txt]
  [notes.txt]
```

- **`"$@"`** gave the three arguments exactly as they came: the space inside the first kept, and the empty third one still there.
- **`"$*"`** joined them into one word, with a space between each, so the empty one left a space at the end.
- **`$@` and `$*` without quotes** gave the words to word splitting, from [[the-command-line]]: `my file.txt` became two words, and the empty argument vanished.

`"$*"` joins with the first character of `IFS`, the variable that holds the characters word splitting cuts at, which is a space unless you change it. `bash -c 'SCRIPT' NAME ARG…` gives a one-line script arguments, `NAME` as its `$0`:

```console runnable
$ bash -c 'IFS=,; echo "$*"' joiner a b c
a,b,c
```

`"$@"` is the one a script almost always wants: to hand its arguments to another command untouched. A small wrapper shows the difference on a real file:

```console runnable
$ touch 'my file.txt' notes.txt

$ printf '#!/bin/bash\nls -l "$@"\n' > good.sh; printf '#!/bin/bash\nls -l $*\n' > bad.sh; chmod +x good.sh bad.sh

$ ./good.sh 'my file.txt'
-rw-r--r-- 1 learner learner 0 Oct 28 15:10 'my file.txt'

$ ./bad.sh 'my file.txt'
ls: cannot access 'my': No such file or directory
ls: cannot access 'file.txt': No such file or directory
```

`bad.sh` let the space split the name, and `ls` went looking for two files that are not there.

## shift

**`shift`** drops `$1`: every parameter moves down one place, and `$#` goes down by one. **`shift N`** drops the first N. A script whose first argument means something different from the rest takes that one and shifts it away, then uses `"$@"` for the rest:

```sh runnable
cat > tag.sh <<'EOF'
#!/bin/bash
# tag.sh TAG WORD...: prints each word with the tag before it
tag=$1
shift
echo "tag is $tag, $# words left"
printf '%s\n' "$@" | sed "s/^/$tag: /"
EOF
chmod +x tag.sh
```

```console runnable
$ ./tag.sh todo 'buy milk' 'call ana'
tag is todo, 2 words left
todo: buy milk
todo: call ana

$ set -- a b c d; shift 2; echo "$# left: $*"
2 left: c d

$ shift 5; echo "status $?, still $#"
status 1, still 2
```

`shift 5` with only two to drop did nothing, and failed with 1. In `tag.sh`, `printf` put each word on a line of its own and `sed`, from [[patterns-and-structured-text]], wrote the tag at the start of each line.

## The other special parameters

### $?: the last status

`$?` is the exit status of the last command, as [[getting-started]] showed. After a pipeline, it is the status of the last command in it. **`PIPESTATUS`**, from [[text-processing]], holds every status of the last pipeline; it is an array, which [[scripting-in-depth]] has a lesson on:

```console runnable
$ grep -q root /etc/passwd; echo $?
0

$ false | true; echo "$? and ${PIPESTATUS[@]}"
0 and 1 0

$ ls /nowhere | wc -l; echo "${PIPESTATUS[0]} ${PIPESTATUS[1]}"
ls: cannot access '/nowhere': No such file or directory
0
2 0
```

`false | true` succeeded, because `true` came last, though `false` failed. In the second pipeline `ls` failed with 2, `wc` counted no lines and succeeded, and only `PIPESTATUS` kept the 2. Every command sets `$?` again, `echo` too, so read it straight after the command you mean, or save it: `status=$?`.

### $$ and $!: process numbers

**`$$`** is the number of the shell's own process. **`$!`** is the number of the last command started in the background, with **`&`** after it: the shell starts the command and goes on to the next line without waiting. **`wait`** waits for it, and gives its status:

```sh runnable
cat > background.sh <<'EOF'
#!/bin/bash
echo "this script is process $$"
sleep 2 &
echo "started sleep in the background as process $!"
echo "the script goes on while it sleeps"
wait $!
echo "sleep ended with status $?"
EOF
chmod +x background.sh
```

```console runnable
$ ./background.sh
this script is process 207210
started sleep in the background as process 207211
the script goes on while it sleeps
sleep ended with status 0
```

The third line came at once, and the last two seconds later. `$!` is how a script keeps track of what it started, to `wait` for it or end it with `kill $!`; [[processes]] covers jobs, signals and `kill`.

`$$` stays the same in every part of one script, even in a copy of the shell made for a pipeline or a `( … )` group. **`BASHPID`** is the number of the process actually running:

```console runnable
$ echo "$$ $BASHPID"; ( echo "$$ $BASHPID" )
207133 207133
207133 207216
```

`( … )` ran its command in a **subshell**, a copy of the shell in a process of its own. `$$` still said the parent's number; `BASHPID` gave the copy's.

### $_ and $-

**`$_`** is the last argument of the command before. **`$-`** lists the options the shell is running with, one letter each:

```console runnable
$ mkdir -p reports/2026; cd "$_"; pwd
/home/learner/lab/scripting-basics/special-parameters/reports/2026

$ cd ../..

$ echo "$-"
himBHs

$ bash -c 'echo "$-"'
hBc
```

`cd "$_"` went into the folder `mkdir` had just made. In `$-`, `i` means interactive, `h` remembers command paths in the hash table, `m` is job control, `B` brace expansion, `H` `!` history, `s` reads commands from standard input, and `c` runs them from `-c`. A script tests for `i` to know whether a person is typing to it.

## Where the script lives: $0

`$0` is the path the script was started by, so `dirname "$0"` is the folder it lives in, from wherever it was started. A script that reads a file kept beside it uses that, not the current folder:

```sh runnable
mkdir -p tool
printf '2.4.1\n' > tool/VERSION
cat > tool/version.sh <<'EOF'
#!/bin/bash
echo "$(basename "$0") is version $(cat "$(dirname "$0")/VERSION")"
echo "(run from $PWD)"
EOF
chmod +x tool/version.sh
```

```console runnable
$ ./tool/version.sh
version.sh is version 2.4.1
(run from /home/learner/lab/scripting-basics/special-parameters)

$ cd /tmp; ~/lab/scripting-basics/special-parameters/tool/version.sh
version.sh is version 2.4.1
(run from /tmp)

$ cd ~/lab/scripting-basics/special-parameters
```

`basename` and `dirname`, from [[files-and-directories]], split the path into its last part and the folders before it. `cat VERSION` alone would have looked in `/tmp`. `$0` is the path that was typed, which a link to the script, or `source`, changes; for those cases Bash also has `${BASH_SOURCE[0]}`, the file being read.

## The parameters

| Parameter | Is |
|---|---|
| `$0` | the name or path the script was started by |
| `$1` … `$9`, `${10}` | the arguments, by position |
| `$#` | how many arguments |
| `"$@"` | every argument, each as it came: what to pass on |
| `"$*"` | every argument joined into one word, by the first character of `IFS` |
| `$@`, `$*` unquoted | every argument, split again and globbed: rarely right |
| `$?` | the status of the last command; `PIPESTATUS` for each in the last pipeline |
| `$$` | the shell's process number; `BASHPID` for a subshell's own |
| `$!` | the process number of the last background command |
| `$_` | the last argument of the command before |
| `$-` | the shell's options, as letters |
| `shift`, `shift N` | drop the first one, or N, arguments |
| `set -- …` | set the positional parameters |

```quiz
id: sp-count
question: "A script is run as  ./copy.sh 'a b' c . What are $# and $1?"
options:
  - "3 and a"
  - text: "2 and a b"
    correct: true
  - "2 and a"
  - "1 and a b c"
explanation: "The quotes made 'a b' one argument, so there are two, and $1 is a b with its space."
```

```quiz
id: sp-forward
question: "A script runs another command with all of its own arguments, some of which hold spaces. Which should it write?"
options:
  - "cmd $*"
  - "cmd \"$*\""
  - text: "cmd \"$@\""
    correct: true
  - "cmd $@"
explanation: "\"$@\" expands to each argument as one word, exactly as it came. \"$*\" makes one word of them all, and the unquoted forms split names at spaces."
```

```quiz
id: sp-ten
question: "A script has eleven arguments. What does  echo $10  print?"
options:
  - "The tenth argument"
  - text: "The first argument with a 0 after it"
    correct: true
  - "Nothing"
  - "An error"
explanation: "$10 is $1 followed by the character 0. Write ${10} for the tenth."
```

```quiz
id: sp-pipe
question: "After  ls /nowhere | wc -l , what is $? ?"
options:
  - "2, the status of ls"
  - text: "0, the status of wc, the last command in the pipeline"
    correct: true
  - "1"
  - "The number of lines"
explanation: "A pipeline's status is its last command's. ${PIPESTATUS[0]} keeps the 2 from ls."
```

```quiz
id: sp-bang
question: "A script runs  backup.sh &  and then  echo $! . What does it print?"
options:
  - "backup.sh's exit status"
  - "The script's own process number"
  - text: "The process number of backup.sh, running in the background"
    correct: true
  - "Nothing until backup.sh ends"
explanation: "$! is the number of the last process started with &. $$ is the script's own, and wait $! waits for backup.sh and sets $? to its status."
```

```mistakes
- **`$*` or unquoted `$@` to pass arguments on.** Names with spaces split, and empty arguments vanish. Write `"$@"`.
- **`$10` for the tenth argument.** It is `$1` and a `0`. Write `${10}`.
- **Reading `$?` late.** Every command, `echo` too, sets it again. Save it: `status=$?`.
- **Trusting `$?` after a pipeline.** It is the last command's. Look in `PIPESTATUS` for the others.
- **Reading files from the current folder in a script.** It is wherever the user was. Use `"$(dirname "$0")/file"`.
- **`shift` past the end.** With fewer arguments than it was told to drop, `shift` drops none and fails.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/scripting-basics/special-parameters`.

```task
id: sp-backup
title: Back up what you are given
goal: |
  Write `~/lab/scripting-basics/special-parameters/backup.sh`, an executable Bash script that copies every file it is given as an argument into the folder `vault` there, whatever is in their names. `./backup.sh 'my notes.txt' plan.txt` copies those two files into `vault`, with their names.
setup: |
  mkdir -p /home/learner/lab/scripting-basics/special-parameters
  cd /home/learner/lab/scripting-basics/special-parameters && rm -rf backup.sh vault && mkdir vault && echo notes > 'my notes.txt' && echo plan > plan.txt && echo '2026 budget' > '-budget.txt' && echo q3 > 'q3  report.txt'
hints:
  - '`cp FILE… vault/` copies files into a folder. The script passes its arguments to `cp`.'
  - '`"$@"` gives `cp` each argument as one word, spaces and all.'
  - 'A name may even start with `-`: `--` before the names tells `cp` they are not options.'
checks:
  - name: two names with spaces go into vault
    run: |-
      cd /home/learner/lab/scripting-basics/special-parameters && rm -rf vault/* && ./backup.sh 'my notes.txt' 'q3  report.txt' 2>&1 && ls vault && cat 'vault/q3  report.txt'
    expect: |
      my notes.txt
      q3  report.txt
      q3
  - name: a name that starts with - goes in too
    run: cd /home/learner/lab/scripting-basics/special-parameters && rm -rf vault/* && ./backup.sh plan.txt -budget.txt 2>&1 && ls vault
    expect: |
      -budget.txt
      plan.txt
solution: |
  cd ~/lab/scripting-basics/special-parameters
  printf '%s\n' '#!/bin/bash' 'cp -- "$@" vault/' > backup.sh
  chmod +x backup.sh
  ./backup.sh 'my notes.txt' plan.txt
  ls vault
```

```task
id: sp-stamp
title: One line in every file
goal: |
  Write `~/lab/scripting-basics/special-parameters/stamp.sh`, an executable Bash script whose first argument is a line of text and whose other arguments are files. It adds that line to the end of each of the files, and makes no other file. `./stamp.sh 'checked by ana' a.txt 'b c.txt'` adds the line `checked by ana` to both.
setup: |
  mkdir -p /home/learner/lab/scripting-basics/special-parameters
  cd /home/learner/lab/scripting-basics/special-parameters && rm -f stamp.sh a.txt 'b c.txt' d.txt && echo alpha > a.txt && echo bravo > 'b c.txt' && echo delta > d.txt
hints:
  - 'Keep `$1` in a variable, then `shift`, and the files are what is left in `"$@"`.'
  - '`tee -a FILE…` adds what it reads to the end of every file it is given; `> /dev/null` keeps its copy off the terminal.'
checks:
  - name: the line goes to the end of both files it names
    run: |-
      cd /home/learner/lab/scripting-basics/special-parameters && echo alpha > a.txt && echo bravo > 'b c.txt' && ./stamp.sh 'checked by ana' a.txt 'b c.txt' 2>&1 && cat a.txt 'b c.txt'
    expect: |
      alpha
      checked by ana
      bravo
      checked by ana
  - name: a file it is not given stays as it was
    run: cat /home/learner/lab/scripting-basics/special-parameters/d.txt
    expect: delta
  - name: with three files, all three get it, and no file named ok is made
    run: |-
      cd /home/learner/lab/scripting-basics/special-parameters && rm -f ok && printf 'x\n' > s1 && printf 'y\n' > 's 2' && printf 'z\n' > s3 && ./stamp.sh 'ok' s1 's 2' s3 2>&1 && cat s1 's 2' s3; test -e ok && echo 'a file named ok was made'; rm -f s1 's 2' s3 ok
    expect: |
      x
      ok
      y
      ok
      z
      ok
solution: |
  cd ~/lab/scripting-basics/special-parameters
  printf '%s\n' '#!/bin/bash' 'line=$1' 'shift' 'printf "%s\n" "$line" | tee -a -- "$@" > /dev/null' > stamp.sh
  chmod +x stamp.sh
  ./stamp.sh 'checked by ana' a.txt 'b c.txt'
  cat a.txt 'b c.txt'
```

```task
id: sp-beside
title: A file beside the script
goal: |
  `~/lab/scripting-basics/special-parameters/app/greeting.txt` holds a greeting. Write `app/hello.sh` there, an executable Bash script that prints the contents of the `greeting.txt` in its own folder, whichever folder it is run from: from the lab folder as `./app/hello.sh`, from `/tmp` by its full path, and from `app` itself as `./hello.sh`. A copy of the `app` folder put anywhere else prints the `greeting.txt` in the copy.
setup: |
  mkdir -p /home/learner/lab/scripting-basics/special-parameters
  cd /home/learner/lab/scripting-basics/special-parameters && rm -rf app && mkdir app && echo 'Good morning from app' > app/greeting.txt && echo 'the wrong greeting' > /tmp/greeting.txt && echo 'the wrong greeting' > greeting.txt
hints:
  - '`cat greeting.txt` reads from the folder the script is run from, which is not always `app`.'
  - '`$0` is the path the script was started by, and `dirname "$0"` is its folder.'
checks:
  - name: run from the lab folder
    run: cd /home/learner/lab/scripting-basics/special-parameters && ./app/hello.sh 2>&1
    expect: Good morning from app
  - name: run from /tmp by its full path
    run: cd /tmp && /home/learner/lab/scripting-basics/special-parameters/app/hello.sh 2>&1
    expect: Good morning from app
  - name: run from app itself
    run: cd /home/learner/lab/scripting-basics/special-parameters/app && ./hello.sh 2>&1
    expect: Good morning from app
  - name: a copy of app in /tmp prints the copy's greeting
    run: rm -rf /tmp/app-copy && cp -r /home/learner/lab/scripting-basics/special-parameters/app /tmp/app-copy && echo 'Hello from the copy' > /tmp/app-copy/greeting.txt && cd /home/learner && /tmp/app-copy/hello.sh 2>&1; rm -rf /tmp/app-copy
    expect: Hello from the copy
solution: |
  cd ~/lab/scripting-basics/special-parameters
  printf '%s\n' '#!/bin/bash' 'cat "$(dirname "$0")/greeting.txt"' > app/hello.sh
  chmod +x app/hello.sh
  ./app/hello.sh
  cd /tmp
  ~/lab/scripting-basics/special-parameters/app/hello.sh
```
