---
id: command-lookup
title: How a command is found
summary: "`ls` can be an alias, a function, a program in `/usr/bin`, or all three, and `echo` is both a builtin and a program. See what kind of command a name is with `type`, the order in which Bash looks, how it searches the directories in `PATH` and remembers what it found in the hash table, and how to pick one kind on purpose with `command`, `builtin` and a path."
minutes: 30
objectives:
  - Tell aliases, keywords, functions, builtins and programs apart with `type`, `type -t` and `type -a`
  - Follow the order Bash looks a name up in, and why a function named after an alias needs `function name { ...; }`
  - Read `PATH`, see that the first match wins, and run a program of your own by name
  - Read and clear the hash table with `hash`, `hash -r` and `hash -d`
  - Force one kind with `\name`, `command`, `builtin` or a path, and read the 126 and 127 statuses
sources:
  - title: "Bash Reference Manual: Command Search and Execution"
    url: https://www.gnu.org/software/bash/manual/html_node/Command-Search-and-Execution.html
  - title: "Bash Reference Manual: Aliases"
    url: https://www.gnu.org/software/bash/manual/html_node/Aliases.html
  - title: "Bash Reference Manual: Bash Builtin Commands"
    url: https://www.gnu.org/software/bash/manual/html_node/Bash-Builtins.html
  - title: "Bash Reference Manual: Bourne Shell Builtins"
    url: https://www.gnu.org/software/bash/manual/html_node/Bourne-Shell-Builtins.html
resources:
  - title: "Bash Reference Manual: Exit Status"
    url: https://www.gnu.org/software/bash/manual/html_node/Exit-Status.html
    kind: docs
    note: "126, 127, 128 plus a signal number, and the other statuses Bash itself sets."
  - title: "Greg's Wiki: Why not use which?"
    url: https://mywiki.wooledge.org/BashFAQ/081
    kind: article
    note: "How to tell from a script whether a command exists, with command -v, type and hash, and why which is the wrong tool."
---

## What kind of command?

The first word of a command is a name, and Bash has to decide what that name means before anything runs. It can be one of five kinds of thing, and `type` says which:

```console runnable
$ mkdir -p ~/lab/the-command-line/command-lookup

$ cd ~/lab/the-command-line/command-lookup

$ type ls cd if date
ls is aliased to `ls --color=auto'
cd is a shell builtin
if is a shell keyword
date is /usr/bin/date
```

- An **alias** is a short name for some text: when `ls` is the first word, Bash replaces it with `ls --color=auto` before going on. Ubuntu's `~/.bashrc` sets a few, for colour and for `ll`, `la` and `l`.
- A **builtin** is a command that is part of Bash itself, so running it starts no new program. `cd` has to be one: a program runs as a process of its own, and could change only its own current directory, not the shell's.
- A **keyword**, or *reserved word*, is part of the shell's grammar: `if`, `then`, `for`, `while`, `[[` and `time` are read as the shape of a command, not looked up as commands.
- A **file** is a program on disk, found in one of the directories in `PATH`, here `/usr/bin/date`.
- A **function** is a list of commands with a name, defined in the shell; the Completion lesson's `_pack` was one.

`type -t` prints just the kind, one word a name:

```console runnable
$ type -t ls cd if date ll
alias
builtin
keyword
file
alias
```

`alias` with a name shows what the alias stands for, as the command that would define it:

```console runnable
$ alias ll
alias ll='ls -alF'

$ type [[ time
[[ is a shell keyword
time is a shell keyword
```

## Several things with one name

One name can be more than one kind at once. `type -a` lists everything a name could be, in the order Bash would try them:

```console runnable
$ type -a ls
ls is aliased to `ls --color=auto'
ls is /usr/bin/ls
ls is /bin/ls

$ type -a echo
echo is a shell builtin
echo is /usr/bin/echo
echo is /bin/echo
```

`echo` is a builtin, and a program too: the builtin wins, so `/usr/bin/echo` only runs when it is asked for by its path. Each program shows twice because `/bin` is a link to `/usr/bin`, the same folder under two names, and `PATH` lists both.

`which` is a program, not part of Bash, so it can only search `PATH`. It does not know about aliases, functions or builtins, and it names the file even when the shell would run something else:

```console runnable
$ which echo
/usr/bin/echo

$ which -a ls
/usr/bin/ls
/bin/ls
```

Inside Bash, `type -P` gives the file `PATH` would find, whatever else the name is, and `command -v` gives what the name means, in a form that suits scripts: an alias as its definition, a builtin or keyword as its name, a file as its path:

```console runnable
$ type -P ls
/usr/bin/ls

$ command -v ls cd ll date
alias ls='ls --color=auto'
cd
alias ll='ls -alF'
/usr/bin/date
```

## The order Bash looks in

For the first word of every command, Bash asks these questions in turn, and stops at the first yes:

```figure command-lookup
Bash tries an alias, a keyword, a name with a slash in it, a function, a builtin, the hash table, and the directories of PATH, in that order, and runs the first that matches; if none does, the command is not found, with status 127.
```

The alias comes first, even before the grammar. An alias named `if` turns the keyword into a command:

```console runnable
$ alias if='echo aliased'

$ if true; then echo the keyword won; fi
bash: syntax error near unexpected token `then'

$ unalias if

$ if true; then echo the keyword won; fi
the keyword won
```

With the alias, the line read `echo aliased true; then echo …`, and a `then` with no `if` before it is a syntax error. `unalias` removed it.

### Functions, and an alias in the way

A function is defined with a name, `()`, and its commands in braces. For a name that is also an alias, that form fails:

```console runnable
$ ls() { echo "my ls, not the program"; }
bash: syntax error near unexpected token `('
```

Bash expanded the alias as it read the line, so it saw `ls --color=auto() { …`. The other way to define a function, with the keyword `function` first, puts the name in a place where aliases are not expanded:

```console runnable
$ function ls { echo "my ls, not the program"; }

$ ls
my ls, not the program

$ type -a ls
ls is aliased to `ls --color=auto'
ls is a function
ls () 
{ 
    echo "my ls, not the program"
}
ls is /usr/bin/ls
ls is /bin/ls
```

Typing `ls` ran the alias, `ls --color=auto`, and that `ls` is not an alias again, since an alias is never expanded inside itself, so the next thing Bash found was the function. `type -a` lists all four, the function with its body.

### Choosing which one runs

A backslash before the name skips the alias, because a quoted word is never an alias. It does not skip the function:

```console runnable
$ \ls
my ls, not the program
```

`command` skips aliases and functions, and runs a builtin or a program from `PATH`. `unset -f` removes a function:

```console runnable
$ command ls -d /tmp
/tmp

$ unset -f ls

$ type -t ls
alias
```

The usual reason for `command` is a function that wraps a program of the same name. Without it, the function would call itself:

```console runnable
$ date() { echo "my date"; }

$ date
my date

$ type -t date
function

$ command date +%Y
2026

$ unset -f date
```

`builtin` runs a builtin and nothing else, and a path runs the file and nothing else, since a name with a `/` in it is never looked up:

```console runnable
$ builtin echo hi
hi

$ /usr/bin/echo hi
hi
```

## `PATH`

When a name is not an alias, keyword, function or builtin, Bash looks for a program file with that name in the directories listed in `PATH`, separated by `:`, from left to right:

```console runnable
$ echo $PATH
/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
```

The first directory that has the file wins. `/usr/local` comes first, so a program you install there by hand is found before the one the system's packages put in `/usr/bin`. `~/.profile` adds `~/bin` and `~/.local/bin` to the front at login, if they exist; this module's last lesson, Startup files, reads it. The current directory is not in `PATH`, so a program here runs only by a path such as `./name`: a file called `ls` in some folder cannot take over `ls` for whoever types it there.

Make two folders with a program called `greet` in each, and put both at the front of this terminal's `PATH`, `first` before `second`:

```console runnable
$ mkdir -p first second

$ printf '#!/bin/sh\necho "greet from second"\n' > second/greet

$ chmod +x second/greet

$ PATH=~/lab/the-command-line/command-lookup/first:~/lab/the-command-line/command-lookup/second:$PATH

$ greet
greet from second
```

The `printf` wrote a two-line script: `#!/bin/sh`, which tells the kernel to run the file with `sh`, and an `echo`. `chmod +x` makes it executable, which a file in `PATH` has to be. The new `PATH` lasts for this terminal only. `first` is empty, so the search went on to `second`.

## The hash table

Searching every directory for every command would be slow, so Bash remembers where it found each program, in the **hash table**. `hash` prints it, with how many times each has been used:

```console runnable
$ hash
hits	command
   1	/home/learner/lab/the-command-line/command-lookup/second/greet
```

The table explains a puzzle. Put a `greet` in `first`, which comes earlier in `PATH`:

```console runnable
$ sed 's/second/first/' second/greet > first/greet

$ chmod +x first/greet

$ type -a greet
greet is /home/learner/lab/the-command-line/command-lookup/first/greet
greet is /home/learner/lab/the-command-line/command-lookup/second/greet

$ greet
greet from second

$ type greet
greet is hashed (/home/learner/lab/the-command-line/command-lookup/second/greet)
```

`sed 's/second/first/'` copied the script with `second` replaced by `first`. `type -a` searches `PATH` afresh, and finds the new one first, but `greet` still ran the old one: the name was in the hash table, so Bash did not search. `hash -r` empties the table, and the next search finds `first/greet`:

```console runnable
$ hash -r

$ greet
greet from first

$ hash -t greet
/home/learner/lab/the-command-line/command-lookup/first/greet
```

`hash -t` prints the path remembered for a name. The table can also point at a file that is gone. Bash does not check before running a remembered path, unless the `checkhash` option is on, and it is off from the start:

```console runnable
$ rm first/greet

$ greet
bash: /home/learner/lab/the-command-line/command-lookup/first/greet: No such file or directory

$ hash -d greet

$ greet
greet from second
```

`hash -d` forgets one name, and the next `greet` searched again. The same happens when you install a program that already exists in another directory, or move one: if a terminal keeps running the old one, `hash -r`. A new terminal starts with an empty table.

## When nothing is found

When every question in the figure is answered no, Bash prints `command not found`, and the command's status is `127`. A file that is found but cannot be run gives `126`:

```console runnable
$ nosuchcommand
bash: nosuchcommand: command not found

$ echo $?
127

$ touch notexec

$ ./notexec
bash: ./notexec: Permission denied

$ echo $?
126

$ notexec
bash: notexec: command not found
```

`touch` made an empty file without execute permission: `./notexec` named it by its path, which found it, and running it was denied. Without the `./`, Bash searched `PATH`, which does not hold this folder, and found nothing.

```quiz
id: lookup-echo
question: "Which of these runs the program /usr/bin/echo, not the shell's builtin?"
options:
  - text: "/usr/bin/echo hi"
    correct: true
  - "command echo hi"
  - "\\echo hi"
  - "builtin echo hi"
explanation: "A name with a / in it is run as a file, with no lookup. command skips aliases and functions, but a builtin still comes before PATH, so command echo is the builtin. \\echo skips only an alias, and builtin echo asks for the builtin by name."
```

```quiz
id: lookup-hash
question: "In a terminal, tool has run /usr/bin/tool. You then install a newer tool in /usr/local/bin, which comes earlier in PATH. What does tool run now, in that terminal?"
options:
  - text: "/usr/bin/tool, until hash -r or a new terminal"
    correct: true
  - "/usr/local/bin/tool, since it comes first in PATH"
  - "Neither: Bash says the name is ambiguous"
  - "/usr/local/bin/tool, once type -a tool has searched again"
explanation: "Bash remembered /usr/bin/tool in its hash table, and does not search PATH for a name it remembers. hash -r empties the table; type -a searches PATH but does not change the table."
```

```quiz
id: lookup-status
question: "A folder holds run.sh, which is not executable, and the folder is not in PATH. In it you type  ./run.sh  and then  run.sh . What happens?"
options:
  - text: "Permission denied with status 126, then command not found with status 127"
    correct: true
  - "Both run the script with sh"
  - "Permission denied twice, status 126"
  - "command not found twice, status 127"
explanation: "./run.sh has a slash, so Bash runs that file, and is refused: 126. run.sh has none, so Bash looks it up, and the current folder is not in PATH: 127."
```

```mistakes
- **Asking `which` what the shell runs.** `which` searches `PATH` only, so it names `/usr/bin/echo` while Bash runs its builtin, and knows nothing of aliases and functions. Use `type -a`.
- **Defining a function with an alias's name as `name() { ...; }`.** The alias is expanded as the line is read, and the line is a syntax error. Write `function name { ...; }`, or `unalias name` first.
- **Calling the program a function wraps without `command`.** `cat() { echo hi; cat "$1"; }` calls itself, again and again. Write `command cat "$1"`.
- **Installing a program and still getting the old one.** The terminal remembered the old path. Run `hash -r`, or open a new terminal.
- **Adding a directory to the end of `PATH` to override a program.** The first match wins, so a program with the same name earlier in `PATH` still runs. Put the directory first: `PATH=~/bin:$PATH`.
- **Expecting a program in the current folder to run by name.** `.` is not in `PATH`. Run it as `./name`.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/the-command-line/command-lookup`.

```task
id: lookup-kinds
title: Name the kinds
goal: |
  Write into `~/lab/the-command-line/command-lookup/kinds.txt` the kind of each of the names `cd`, `if`, `ll` and `cat`, in that order, one a line, as one word each in the form `type -t` prints it.
setup: |
  mkdir -p /home/learner/lab/the-command-line/command-lookup
  rm -f /home/learner/lab/the-command-line/command-lookup/kinds.txt
hints:
  - '`type -t` takes several names and prints one line for each.'
  - '`>` sends its output to the file.'
checks:
  - name: kinds.txt names the four kinds in order
    run: cat /home/learner/lab/the-command-line/command-lookup/kinds.txt
    expect: |
      builtin
      keyword
      alias
      file
solution: |
  cd ~/lab/the-command-line/command-lookup
  type -t cd if ll cat > kinds.txt
  cat kinds.txt
```

```task
id: lookup-path
title: A program of your own, by name
goal: |
  Make a program `greet` in `~/lab/the-command-line/command-lookup/tools` that prints `hello, ` followed by the user name of whoever runs it, such as `hello, learner`. With `tools` at the front of `PATH`, typing `greet` in any folder must run it.
setup: |
  mkdir -p /home/learner/lab/the-command-line/command-lookup/tools
  rm -f /home/learner/lab/the-command-line/command-lookup/tools/greet
hints:
  - 'A script is a text file: `#!/bin/sh` on the first line, then the commands. `$USER` holds the user name.'
  - 'A program in `PATH` must be executable: `chmod +x`.'
  - 'Try it: `PATH=~/lab/the-command-line/command-lookup/tools:$PATH`, then `cd /tmp` and `greet`.'
checks:
  - name: greet runs by name from another folder
    run: PATH=/home/learner/lab/the-command-line/command-lookup/tools:$PATH; cd /tmp && greet 2>&1
    expect: hello, learner
solution: |
  cd ~/lab/the-command-line/command-lookup
  printf '#!/bin/sh\necho "hello, $USER"\n' > tools/greet
  chmod +x tools/greet
  PATH=~/lab/the-command-line/command-lookup/tools:$PATH
  cd /tmp
  greet
  cd ~/lab/the-command-line/command-lookup
```

```task
id: lookup-wrapper
title: A function that wraps a program
goal: |
  Write into `~/lab/the-command-line/command-lookup/funcs.sh` a function named `cat` that takes one file name, prints `--- `, the name and ` ---` on a line, and then the file, using the real `cat`. Load it with `. ./funcs.sh` and try it on `notes.txt`; `unset -f cat` removes it again.
setup: |
  mkdir -p /home/learner/lab/the-command-line/command-lookup
  cd /home/learner/lab/the-command-line/command-lookup && rm -f funcs.sh && printf 'one\ntwo\n' > notes.txt
hints:
  - 'In a function, `$1` is its first argument.'
  - 'Inside the function, a plain `cat` would be the function again. `command cat` runs the program.'
checks:
  - name: cat notes.txt prints the heading and the file
    run: cd /home/learner/lab/the-command-line/command-lookup && timeout 10 bash --norc -c 'FUNCNEST=20; . ./funcs.sh || exit; type -t cat; cat notes.txt' 2>&1
    expect: |
      function
      --- notes.txt ---
      one
      two
solution: |
  cd ~/lab/the-command-line/command-lookup
  echo 'cat() { echo "--- $1 ---"; command cat "$1"; }' > funcs.sh
  . ./funcs.sh
  cat notes.txt
  unset -f cat
```
