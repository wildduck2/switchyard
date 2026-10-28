---
id: xargs
title: xargs
summary: "Many commands take their work as arguments, not as input. xargs reads words from standard input and runs a command with them as arguments. See where it splits its input and why names with spaces break, read zero-terminated names with -0, choose how many arguments go to each command with -n, -L and -I, stay under the system's argument limit, skip empty input with -r, run commands in parallel with -P, read its exit status, and choose between xargs and find -exec."
minutes: 35
objectives:
  - Turn standard input into arguments with `xargs`, and watch the commands it runs with `-t`
  - Say how `xargs` splits its input, and pass names with spaces safely with `-d '\n'` and with `-0` after `find -print0`
  - Choose how many arguments go to each command with `-n`, `-L` and `-I`, and explain the limit `xargs` keeps under
  - Skip empty input with `-r`, run commands in parallel with `-P`, and read `xargs`'s exit status
  - Say when `find -exec … {} +` is the better tool
sources:
  - title: "GNU findutils manual: Invoking xargs"
    url: https://www.gnu.org/software/findutils/manual/html_node/find_html/Invoking-xargs.html
  - title: "xargs(1)"
    url: https://manpages.debian.org/unstable/findutils/xargs.1.en.html
  - title: "execve(2): limits on size of arguments"
    url: https://man7.org/linux/man-pages/man2/execve.2.html
  - title: "LPIC-1 objective 103.4"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "GNU findutils manual: Safe File Name Handling"
    url: https://www.gnu.org/software/findutils/manual/html_node/find_html/Safe-File-Name-Handling.html
    kind: docs
    note: "Why only a zero byte separates file names safely, and which tools read and write that format."
---

## Arguments from input

`sort` and `wc` read standard input, so a pipe can feed them. `touch`, `rm` and `mkdir` read nothing: they take their work as arguments on the command line. **`xargs COMMAND`** bridges the two. It reads words from its standard input and runs the command with those words added as arguments:

```console runnable
$ mkdir -p ~/lab/text-processing/xargs

$ cd ~/lab/text-processing/xargs

$ printf 'alpha\nbeta\ngamma\n' > names.txt

$ xargs echo < names.txt
alpha beta gamma

$ xargs touch < names.txt

$ ls
alpha  beta  gamma  names.txt
```

`xargs echo` ran `echo alpha beta gamma`, one command with all three words. `xargs touch` ran `touch alpha beta gamma`, which made the three files. With no command, `xargs` runs `echo`. **`-a FILE`** reads the words from a file instead of standard input, so the command keeps the terminal as its own input.

What a command reads and what it is given are different things:

```console runnable
$ printf 'names.txt\n' | wc -l
1

$ printf 'names.txt\n' | xargs wc -l
3 names.txt
```

The first `wc` counted the one line that came down the pipe. The second ran as `wc -l names.txt`, and counted the lines in the file. **`-t`** prints each command on standard error before running it:

```console runnable
$ xargs -t rm < names.txt
rm alpha beta gamma

$ ls
names.txt
```

## Where xargs splits

`xargs` cuts its input into words at spaces, tabs and newlines, and treats quotes and backslashes in it as the shell would. A file name with a space in it becomes two words:

```console runnable
$ printf 'my notes.txt\n' | xargs -t touch
touch my notes.txt

$ ls
my  names.txt  notes.txt

$ rm my notes.txt

$ echo "it's here" | xargs echo
xargs: unmatched single quote; by default quotes are special to xargs unless you use the -0 option
```

`touch` got two arguments, `my` and `notes.txt`, and made two files. The apostrophe in `it's` opened a quote that never closed, so `xargs` ran nothing at all.

**`-d '\n'`** makes each line one argument, whatever spaces or quotes are in it. `-t` then quotes an argument that needs quoting:

```console runnable
$ printf 'my notes.txt\n' | xargs -d '\n' -t touch
touch 'my notes.txt'

$ ls
'my notes.txt'   names.txt
```

One file, `my notes.txt`. `ls` quotes a name with a space in it, and moves the others one place right so the names line up past the quote. A file name may even hold a newline. The one byte it cannot hold is the zero byte, so the safe way to pass names is one zero byte after each. `find -print0` writes that, as [[files-and-directories]] showed, and **`xargs -0`** reads it, with no other splitting and no quotes:

```console runnable
$ mkdir -p docs/old; echo hello > 'docs/read me.txt'; echo plan > docs/old/plan.txt

$ find docs -name '*.txt' -print0 | sort -z | xargs -0 -t wc -c
wc -c docs/old/plan.txt 'docs/read me.txt'
 5 docs/old/plan.txt
 6 docs/read me.txt
11 total
```

`sort -z` sorted the zero-terminated names, as `find` lists them in no particular order. Other tools speak the same format: `grep -lZ`, `git ls-files -z` and `locate -0` write it, and `sort -z` and `du --files0-from` read it.

## How many at a time

By default `xargs` puts as many words on one command line as fit. Three options make smaller commands:

```console runnable
$ seq 7 | xargs -n 3 echo
1 2 3
4 5 6
7

$ printf 'a b\nc d\n' | xargs -L 1 echo
a b
c d

$ xargs -t -I {} touch {}.log < names.txt
touch alpha.log
touch beta.log
touch gamma.log

$ ls *.log
alpha.log  beta.log  gamma.log
```

- **`-n 3`** gave each `echo` at most three words, so there were three commands.
- **`-L 1`** gave each command one input line, whatever words were on it.
- **`-I {}`** ran the command once per line and put the whole line wherever `{}` stands, even inside a word, as in `{}.log`. Blanks at the start of the line are dropped, and quotes are still special.

### The system's limit

The kernel limits how long one command line, its arguments and environment together, may be. `getconf ARG_MAX` prints it, and a longer line fails before the command starts:

```console runnable
$ getconf ARG_MAX
2097152

$ ls $(seq 500000) > /dev/null
bash: /usr/bin/ls: Argument list too long

$ seq 500000 | xargs echo | wc -l
26
```

`$(seq 500000)` made half a million arguments, 3.4 MB of them, more than 2 MB, so `ls` never ran. `xargs` kept every command under its own limit and ran `echo` 26 times; each `echo` printed one line. `xargs --show-limits` prints the sizes it works with.

## When there is no input

With nothing on standard input, GNU `xargs` still runs the command once, with no arguments added. **`-r`** runs nothing instead:

```console runnable
$ find . -name '*.tmp' | xargs rm
rm: missing operand
Try 'rm --help' for more information.

$ find . -name '*.tmp' | xargs -r rm
```

There were no `.tmp` files. The first `rm` ran with no names and complained; the second never ran. Put `-r` on any `xargs` whose input may be empty.

## In parallel

**`-P N`** runs up to N commands at a time. Here each command sleeps for the number it is given, then prints it:

```console runnable
$ printf '3\n1\n2\n' | xargs -n 1 sh -c 'sleep "$1"; echo "$1"' sh
3
1
2

$ printf '3\n1\n2\n' | xargs -P 3 -n 1 sh -c 'sleep "$1"; echo "$1"' sh
1
2
3
```

**`sh -c 'SCRIPT' sh WORD`** runs a small script with `WORD` as its `$1`; the `sh` after the script fills `$0`, the name in its error messages. `xargs` added each number after it. The first run took six seconds, one command after another, in input order. The second took three: all three slept at once, and each printed when it woke. With `-P`, output comes in the order the commands finish, and lines from different commands can mix. **`-P 0`** runs as many at a time as it can.

Passing the names as arguments to `sh -c` keeps them out of the script's text. `-I {}` inside the script, as in `sh -c 'echo {}'`, pastes each name into the code, and a name with a `;` or `$(…)` in it would run as a command.

## The exit status

`xargs` sums up its commands' statuses in its own:

```console runnable
$ printf 'names.txt\nnowhere\n' | xargs ls > /dev/null; echo $?
ls: cannot access 'nowhere': No such file or directory
123
```

`ls` failed with 2, and `xargs` reported **123**: some command failed. The other values:

| Status | Means |
|---|---|
| 0 | every command succeeded |
| 123 | some command ended with a status from 1 to 125 |
| 124 | a command ended with 255, and `xargs` stopped there |
| 125 | a command was killed by a signal |
| 126 | the command was found but could not be run |
| 127 | the command was not found |

## xargs or find -exec

`find -exec COMMAND {} +`, from [[files-and-directories]], also packs many names into each command, and it handles any name without a pipe or `-0`. When the names come from `find`, it is the simpler choice. `sort -k 2` here sorts `wc`'s lines by the name, since `find`'s order is not fixed:

```console runnable
$ find docs -name '*.txt' -exec wc -c {} + | sort -k 2
 5 docs/old/plan.txt
 6 docs/read me.txt
11 total
```

`xargs` is the tool when the list comes from somewhere else, a file, `grep -l` or `git ls-files`; when commands should run in parallel with `-P`; or when each should get a set number of arguments with `-n`.

## The commands

| Write | Does |
|---|---|
| `cmd \| xargs other`, `xargs -a file other` | run `other` with the words as arguments |
| `xargs -t …` | print each command before running it |
| `xargs -d '\n' …` | one argument per line, spaces and quotes kept |
| `find … -print0 \| xargs -0 …` | zero-terminated names, any name safe |
| `xargs -n N …`, `xargs -L N …` | at most N words, or N lines, per command |
| `xargs -I {} cmd {} …` | one command per line, the line wherever `{}` is |
| `xargs -r …` | run nothing when the input is empty |
| `xargs -P N …` | up to N commands at a time; `-P 0` as many as possible |
| `xargs sh -c '…"$1"…' sh` | a script per command, the words as its arguments |
| `getconf ARG_MAX`, `xargs --show-limits` | the size limit on a command line |

```quiz
id: xa-split
question: "A file is called  summer photo.jpg . What does  printf 'summer photo.jpg\\n' | xargs rm  try to remove?"
options:
  - "summer photo.jpg"
  - text: "Two files, summer and photo.jpg"
    correct: true
  - "Nothing; xargs refuses names with spaces"
  - "Every .jpg file"
explanation: "xargs splits its input at blanks, so rm gets two arguments. -d '\\n' keeps each line whole, and find -print0 with xargs -0 handles any name."
```

```quiz
id: xa-empty
question: "find . -name '*.tmp' finds nothing. What does  find . -name '*.tmp' | xargs rm  do with GNU xargs?"
options:
  - "Nothing"
  - text: "Runs rm with no arguments, which complains: missing operand"
    correct: true
  - "Removes every file in the directory"
  - "Waits for input from the keyboard"
explanation: "GNU xargs runs the command once even with no input. -r, or --no-run-if-empty, runs nothing instead."
```

```quiz
id: xa-how-many
question: "How many times does  seq 10 | xargs -n 4 echo  run echo?"
options:
  - "Once"
  - "Twice"
  - text: "Three times: 1 to 4, 5 to 8, then 9 and 10"
    correct: true
  - "Ten times"
explanation: "-n 4 puts at most four words on each command line, and the last one gets what is left."
```

```quiz
id: xa-status
question: "xargs ran ls for you, and one of the ls commands failed with status 2. What status does xargs end with?"
options:
  - "2"
  - "1"
  - text: "123"
    correct: true
  - "0, since the other commands succeeded"
explanation: "xargs ends with 123 when any command ended with a status from 1 to 125. 124 means a command ended with 255, 125 one killed by a signal, and 126 and 127 a command that could not run or was not found."
```

```mistakes
- **`find … | xargs rm` on names with spaces.** `xargs` splits `my file` into `my` and `file`, and may remove the wrong files. Use `find … -print0 | xargs -0 rm`, or `find … -exec rm {} +`.
- **An apostrophe in the input.** `xargs` stops at an unmatched quote. Use `-d '\n'` or `-0`.
- **`xargs` on input that may be empty.** The command runs once with no arguments. Add `-r`.
- **`-I {}` inside `sh -c '…{}…'`.** The input becomes part of the script's code. Pass it as an argument: `xargs sh -c '… "$1" …' sh`.
- **Expecting order from `-P`.** Parallel commands finish, and print, in any order.
- **`xargs` with a command that asks questions.** A command run by `xargs` gets `/dev/null` as its standard input, so `rm -i` reads no answer. Use `-a FILE`, which leaves the terminal as its input, or `-o`, which reopens the terminal for it.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/text-processing/xargs`.

```task
id: xa-batches
title: Three names at a time
goal: |
  `~/lab/text-processing/xargs/send.sh` sends a message to the names it is given as arguments, and refuses more than three at once. Send to every name in `names-to-send.txt`, in order, with as few runs of `send.sh` as possible. Each run it accepts adds a line to `sent.log` in that folder.
setup: |
  mkdir -p /home/learner/lab/text-processing/xargs
  cd /home/learner/lab/text-processing/xargs && rm -f sent.log && printf 'ana\nben\ncai\ndev\neli\nfay\ngus\nhal\n' > names-to-send.txt && printf '#!/bin/sh\nif [ $# -gt 3 ]; then echo "send.sh: at most 3 names, got $#" >&2; exit 1; fi\necho "$*" >> sent.log\n' > send.sh && chmod 755 send.sh
hints:
  - 'Run `xargs ./send.sh < names-to-send.txt` and read the error.'
  - '`-n N` gives each command at most N arguments.'
  - 'Run `rm sent.log` to start again.'
checks:
  - name: sent.log has three runs of three, three and two names, in order
    run: cat /home/learner/lab/text-processing/xargs/sent.log
    expect: |
      ana ben cai
      dev eli fay
      gus hal
solution: |
  cd ~/lab/text-processing/xargs
  xargs -n 3 ./send.sh < names-to-send.txt
  cat sent.log
```

```task
id: xa-zero
title: Move the photos
goal: |
  `~/lab/text-processing/xargs/photos` holds `.jpg` files in folders by year, some with spaces in their names, and a notes file. With one pipeline of `find` and `xargs`, move every `.jpg` file into `~/lab/text-processing/xargs/album`, keeping their names. Leave everything else in `photos`.
setup: |
  mkdir -p /home/learner/lab/text-processing/xargs
  cd /home/learner/lab/text-processing/xargs && rm -rf photos album && mkdir -p photos/2025 photos/2026 album && echo sand > 'photos/2025/beach day.jpg' && echo lights > photos/2026/city.jpg && echo fireworks > 'photos/2026/new year eve.jpg' && echo 'sort by month' > photos/2026/notes.txt
hints:
  - '`find photos -name ''*.jpg''` lists them. Plain `xargs` would split `beach day.jpg` in two.'
  - '`-print0` and `xargs -0` pass each name whole.'
  - '`mv -t album FILE…` moves files into `album`, with the folder named first, so `xargs` can add the names at the end.'
checks:
  - name: album holds the three photos
    run: cd /home/learner/lab/text-processing/xargs/album && ls && cat 'beach day.jpg'
    expect: |
      beach day.jpg
      city.jpg
      new year eve.jpg
      sand
  - name: photos keeps only the notes
    run: cd /home/learner/lab/text-processing/xargs && find photos -type f
    expect: photos/2026/notes.txt
solution: |
  cd ~/lab/text-processing/xargs
  find photos -name '*.jpg' -print0 | xargs -0 mv -t album
  ls album
```

```task
id: xa-copies
title: Back up the listed files
goal: |
  `~/lab/text-processing/xargs/conf/backup-list.txt` names some of the files in `conf`, one per line, one of them with a space in its name. Next to each file it names, make a copy with `.bak` added to the name, such as `site.conf.bak`, and leave the files it does not name alone.
setup: |
  mkdir -p /home/learner/lab/text-processing/xargs
  cd /home/learner/lab/text-processing/xargs && rm -rf conf && mkdir conf && cd conf && echo 'port=8080' > site.conf && echo 'host=db1' > db.conf && echo 'relay=mx1' > 'mail relay.conf' && printf 'site.conf\nmail relay.conf\n' > backup-list.txt
hints:
  - '`cd conf` first, so the names in the list are paths from where you are.'
  - '`-I {}` runs one command per line, with the whole line wherever `{}` stands, so `{}.bak` is the new name.'
checks:
  - name: conf has a .bak copy of the two listed files only
    run: cd /home/learner/lab/text-processing/xargs/conf && ls
    expect: |
      backup-list.txt
      db.conf
      mail relay.conf
      mail relay.conf.bak
      site.conf
      site.conf.bak
  - name: each copy matches its file
    run: cd /home/learner/lab/text-processing/xargs/conf && cmp site.conf site.conf.bak && cmp 'mail relay.conf' 'mail relay.conf.bak' && echo same
    expect: same
solution: |
  cd ~/lab/text-processing/xargs/conf
  xargs -t -I {} cp {} {}.bak < backup-list.txt
  ls
```
