---
id: variables-and-the-environment
title: Variables and the environment
summary: "A shell variable is a name for a piece of text, and it lives only in the shell that set it. Exported, it goes into the environment, the list of names and values every process passes to the processes it starts. Set and read variables, see why the spaces around = matter, tell an empty variable from an unset one, export and unexport, list what a shell has with set, env, printenv and declare -p, give a variable to one command only, start a program with a clean environment, and load a file of settings into the environment with set -a."
minutes: 40
objectives:
  - Set, read, change and unset variables, and tell an empty variable from an unset one with `declare -p`
  - Export a variable with `export`, and say what a child process gets and what never comes back
  - List variables with `set`, `env`, `printenv`, `declare -p` and `export -p`, and read `declare`'s flags
  - Give a variable to one command only with `NAME=value command`, and run a command with a changed or empty environment with `env`
  - Load a file of `NAME=value` lines into the environment with `set -a` and `source`
sources:
  - title: "Bash Reference Manual: Shell Parameters"
    url: https://www.gnu.org/software/bash/manual/html_node/Shell-Parameters.html
  - title: "Bash Reference Manual: Environment"
    url: https://www.gnu.org/software/bash/manual/html_node/Environment.html
  - title: "environ(7)"
    url: https://man7.org/linux/man-pages/man7/environ.7.html
  - title: "LPIC-1 objectives 103.1 and 105.1"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "env(1)"
    url: https://manpages.debian.org/unstable/coreutils/env.1.en.html
    kind: reference
    note: "env's options: -i, -u, -C, -S for a shebang with several arguments, and --debug to see what it runs."
  - title: "Bash Reference Manual: Bash Variables"
    url: https://www.gnu.org/software/bash/manual/html_node/Bash-Variables.html
    kind: docs
    note: "Every variable Bash sets or reads itself, from BASHPID to SHLVL."
---

## Setting and reading

A **variable** is a name for a piece of text. **`NAME=value`** sets it, and **`$NAME`** is replaced by the value wherever it appears, as [[the-command-line]] showed:

```console runnable
$ mkdir -p ~/lab/scripting-basics/variables-and-the-environment

$ cd ~/lab/scripting-basics/variables-and-the-environment

$ city=Lisbon

$ echo "I live in $city"
I live in Lisbon

$ city=Porto

$ echo "now in $city"
now in Porto
```

Setting it again replaced the value. There may be no spaces around the `=`. With them, the line is no longer an assignment: Bash reads the first word as a command to run, and the rest as its arguments:

```console runnable
$ city = Faro
bash: city: command not found

$ greeting=Hello world
bash: world: command not found

$ greeting='Hello world'

$ echo "$greeting"
Hello world
```

`city = Faro` ran a command called `city`. `greeting=Hello world` is stranger: the line ran the command `world`, with `greeting=Hello` set for that command alone, a form this lesson comes back to. A value with a space in it needs quotes, as any word does.

A name is letters, digits and underscores, and does not start with a digit. Names are case-sensitive, so `city` and `CITY` are two variables. By habit, the variables a script keeps for itself are lower case, and the ones in the environment, below, upper case, so a script's own names never clash with them:

```console runnable
$ 2city=Faro
bash: 2city=Faro: command not found

$ CITY=Braga; echo "$city and $CITY"
Porto and Braga
```

A value is always text. `$(...)`, a command substitution, puts a command's output in one, and `+=` adds to the end of one:

```console runnable
$ n=5; echo "$n + 1"
5 + 1

$ today=$(date +%Y-%m-%d); echo "$today"
2026-10-28

$ list=one; list+=",two"; echo "$list"
one,two
```

`$n + 1` is the text `5 + 1`; sums need arithmetic, the lesson after the next. The value of `today` is what `date` printed, with its newline removed.

## Empty and unset

A variable can be set to nothing, which is not the same as not being set at all. **`declare -p NAME`** prints a variable as a command that would make it again, or says it is not there:

```console runnable
$ empty=''

$ declare -p city empty nothere
declare -- city="Porto"
declare -- empty=""
bash: declare: nothere: not found

$ echo "[$empty] [$nothere]"
[] []
```

`$empty` and `$nothere` both expand to nothing, so `echo` cannot tell them apart; `declare -p` can. **`unset NAME`** removes a variable:

```console runnable
$ unset city CITY

$ declare -p city
bash: declare: city: not found
```

A script can treat an unset variable as a mistake, with `set -u` from [[scripting-in-depth]], and give one a default, with forms from the lesson Parameter expansion.

## Shell variables and the environment

Every process has an **environment**: a list of `NAME=value` strings that the kernel copies to each program it starts. The shell's variables are not in it unless you put them there. A child process, here a `bash -c`, shows which ones it got:

```console runnable
$ color=blue

$ bash -c 'echo "the child sees [$color]"'
the child sees []

$ export color

$ bash -c 'echo "the child sees [$color]"'
the child sees [blue]

$ declare -p color
declare -x color="blue"
```

A plain variable is a **shell variable**: only this shell has it. **`export NAME`** marks it for the environment, so every command started from then on gets a copy. `declare -p` shows the mark as `-x`. `export NAME=value` sets and exports in one step, and **`export -n NAME`** takes the mark off and leaves the variable:

```console runnable
$ export -n color

$ declare -p color
declare -- color="blue"

$ export color=green

$ bash -c 'color=red; echo "the child changed it to $color"'; echo "the parent still has $color"
the child changed it to red
the parent still has green
```

The child gets a copy, not the variable. What the child does to its copy, it does to its own, and nothing a child sets or exports ever comes back to its parent. That is why `./visit.sh` in A first script could not change your shell, and why settings that should outlast a command go in `~/.profile` or `~/.bashrc`, the startup files of [[the-command-line]].

## Seeing what a shell has

Five commands list variables, and they list different things:

| Command | Lists |
|---|---|
| `env`, `printenv` | the environment: the exported variables only, as `NAME=value` |
| `printenv NAME…` | the values of those names, from the environment |
| `export -p` | the exported variables, as `declare -x` commands |
| `set` | every shell variable, exported or not, and then every function |
| `declare -p [NAME…]` | variables with their flags, all of them or the ones named |

`env` and `printenv` are programs, so they can only see what they were given, the environment:

```console runnable
$ env | sort | head -n 5
DEBIAN_FRONTEND=noninteractive
HOME=/home/learner
HOSTNAME=node1
LANG=C.UTF-8
LESSCLOSE=/usr/bin/lesspipe %s %s

$ printenv HOME color
/home/learner
green

$ secret=42; printenv secret; echo "status $?"
status 1
```

`printenv` printed nothing for `secret`, a shell variable, and ended with 1: not in the environment. `set` and `declare` are builtins, and see the shell itself:

```console runnable
$ set | grep -E '^(color|secret)='
color=green
secret=42

$ set | wc -l
2931

$ declare -p secret color HOME
declare -- secret="42"
declare -x color="green"
declare -x HOME="/home/learner"
```

`set` with no arguments printed nearly three thousand lines, most of them the functions bash-completion loads, from [[the-command-line]]; grep it for what you want. In `declare -p`'s output, `--` means a plain variable and `-x` an exported one. More flags come later in this module and the next: `-r` read-only, `-i` integer, `-a` an array and `-A` an associative array.

### Variables Bash sets itself

Bash sets and keeps some variables of its own:

```console runnable
$ echo "$HOME $USER $PWD"
/home/learner learner /home/learner/lab/scripting-basics/variables-and-the-environment

$ echo "uid $UID, shell level $SHLVL, this shell $$, parent $PPID"
uid 1000, shell level 1, this shell 202980, parent 0

$ bash -c 'echo "shell level $SHLVL, parent $PPID"'
shell level 2, parent 202980

$ echo "$RANDOM $RANDOM"; echo "this shell started $SECONDS seconds ago"
14593 7239
this shell started 1 seconds ago
```

- **`HOME`**, **`USER`** and **`PWD`**: your home, your name and the current folder. `cd` changes `PWD`, and keeps the folder before in **`OLDPWD`**.
- **`UID`**: your user number. **`PPID`**: the number of the shell's parent process. The terminal's shell has `0`, because the sandbox started it from outside the machine, where its parent is no process the machine can see; the `bash -c` inside it has your shell's `$$` as its parent.
- **`SHLVL`**: how many shells deep this one is; a Bash inside it counts one more.
- **`RANDOM`**: a new number from 0 to 32767 each time it is read. **`SECONDS`**: how long the shell has run.

Some of them may not be changed. **`readonly NAME`**, or `declare -r`, makes your own variables the same:

```console runnable
$ UID=0
bash: UID: readonly variable

$ readonly answer=42

$ answer=43
bash: answer: readonly variable

$ unset answer
bash: unset: answer: cannot unset: readonly variable
```

A read-only variable stays until the shell ends. Upper-case names belong to the environment and the shell, so a script that sets its own `PATH` by mistake breaks every command after it:

```console runnable
$ bash -c 'PATH=/home/learner/lab; ls'
bash: line 1: ls: command not found
```

## A variable for one command

**`NAME=value command`** puts the variable in the environment of that one command, and leaves the shell as it was. The variable needs no `export`:

```console runnable
$ color=yellow bash -c 'echo "the child sees $color"'; echo "here it is still $color"
the child sees yellow
here it is still green

$ TZ=UTC date -d @0
Thu Jan  1 00:00:00 UTC 1970

$ TZ=Asia/Tokyo date -d @0
Thu Jan  1 09:00:00 JST 1970
```

**`TZ`** names the time zone a program shows times in. `date -d @0` is second 0 of the Unix clock, and each `date` showed it in the zone it was given. Several assignments can come before one command, `LANG=C TZ=UTC date`. The variable goes to the command, not to the line it is typed on: `$color` in the command's own arguments is expanded by your shell first, before the assignment is made:

```console runnable
$ color=yellow echo "$color"
green
```

### The environment program: env

**`env`** runs a command with a changed environment:

```console runnable
$ env color=purple bash -c 'echo "$color"'
purple

$ env -u HOME printenv HOME; echo "status $?"
status 1

$ env -i /usr/bin/env

$ env -i PATH=/usr/bin:/bin bash -c 'echo "[$HOME] [$PATH] [$USER]"'
[] [/usr/bin:/bin] []
```

- **`env NAME=value COMMAND`** does what `NAME=value COMMAND` does, and works from programs that are not shells, such as `sudo`, `find -exec` and a shebang.
- **`-u NAME`** takes one variable out.
- **`-i`** starts the command with an empty environment. `env -i /usr/bin/env` printed nothing at all, and without `PATH` a command must be named by its full path. The `bash` after it had only the `PATH` it was given.

An empty environment is how to check that a script does not depend on something in yours, and how services start: systemd gives a service only the variables it is told to.

## A file of settings

Settings are often kept in a file of `NAME=value` lines. `source` reads the file into your shell, as A first script showed, but the variables it sets are plain shell variables, so commands you start do not get them. **`set -a`** turns on the shell option `allexport`: every variable set from then on is exported, until **`set +a`** turns it off:

```console runnable
$ printf 'DB_HOST=db1\nDB_PORT=5432\n' > db.env

$ source db.env; bash -c 'echo "child: [$DB_HOST:$DB_PORT]"'
child: [:]

$ set -a; source db.env; set +a

$ bash -c 'echo "child: [$DB_HOST:$DB_PORT]"'
child: [db1:5432]

$ declare -p DB_HOST
declare -x DB_HOST="db1"
```

The first `source` set `DB_HOST` and `DB_PORT` in your shell only. With `set -a` on, the same lines exported them. `set` is the builtin that lists variables when it has no arguments and changes the shell's options when it has; `set -o` lists those options, on or off, and the next module uses three more, `-e`, `-u` and `-x`. The file is read as shell code, so a line such as `NAME=$(rm -rf ~)` in it would run: source only files you trust.

## The commands

| Write | Does |
|---|---|
| `name=value`, `name='two words'` | set a shell variable, with no spaces around `=` |
| `$name`, `${name}` | the value |
| `name+=more` | add to the end |
| `unset name` | remove it |
| `export name`, `export name=value` | put it in the environment of every later command |
| `export -n name` | take it out of the environment, and keep it |
| `readonly name=value`, `declare -r` | a variable that cannot change |
| `declare -p name…` | show it, and its flags: `--` plain, `-x` exported, `-r` read-only |
| `env`, `printenv`, `printenv NAME` | the environment, or one value from it |
| `set`, `set \| grep NAME` | every shell variable, and the functions |
| `NAME=value command` | the variable for that command only |
| `env -i`, `env -u NAME`, `env NAME=value` | run a command with an empty or changed environment |
| `set -a; source file; set +a` | load a file of settings into the environment |

```quiz
id: ve-spaces
question: "What does the line  name = ana  do in Bash?"
options:
  - "Sets name to ana"
  - "Sets name to  = ana"
  - text: "Runs a command called name, with = and ana as its arguments"
    correct: true
  - "Compares name with ana"
explanation: "An assignment has no spaces around =. With them, the first word is a command name, and Bash says name: command not found."
```

```quiz
id: ve-child
question: "In your shell,  stage=test  and nothing else. A script you run prints $stage. What does it print?"
options:
  - "test"
  - text: "Nothing: stage is a shell variable, and the script runs in a child process"
    correct: true
  - "An error: stage is not set"
  - "stage"
explanation: "A child gets the environment, and stage is not in it until export stage. Then the script would print test."
```

```quiz
id: ve-back
question: "A script you run does  export STAGE=prod  and ends. What does  echo $STAGE  print in your shell after it?"
options:
  - "prod"
  - text: "What it printed before: a child cannot change its parent's variables"
    correct: true
  - "An error"
  - "prod, but only in new terminals"
explanation: "The script's environment is its own copy. To change your own shell, source the file instead of running it."
```

```quiz
id: ve-lists
question: "Which commands show a variable you set but did not export?"
options:
  - text: "set"
    correct: true
  - "env"
  - text: "declare -p"
    correct: true
  - "printenv"
explanation: "set and declare are builtins and see the shell's own variables. env and printenv are programs, and see only the environment they were given."
```

```quiz
id: ve-one
question: "After  TZ=Asia/Tokyo date , what is TZ in your shell?"
options:
  - text: "What it was before: the assignment went to date's environment only"
    correct: true
  - "Asia/Tokyo, exported"
  - "Asia/Tokyo, not exported"
  - "Unset"
explanation: "NAME=value before a command puts the variable in that command's environment and leaves the shell as it was."
```

```mistakes
- **Spaces around `=`.** `name = value` runs a command called `name`. Write `name=value`.
- **A value with a space, unquoted.** `msg=Hello world` runs `world`. Quote it: `msg='Hello world'`.
- **Forgetting `export`.** A script or program you start sees only exported variables.
- **Expecting a script to set your variables.** Nothing comes back from a child. `source` the file instead.
- **`NAME=value echo $NAME`.** `$NAME` was expanded before the assignment. The command itself must read the variable.
- **Your own upper-case names.** `PATH=…` or `HOME=…` in a script breaks what follows. Keep a script's own variables in lower case.
- **Sourcing a file you did not write.** Every line in it runs as shell code.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/scripting-basics/variables-and-the-environment`.

```task
id: ve-one-command
title: Debug mode, once
goal: |
  `~/lab/scripting-basics/variables-and-the-environment/app.sh` adds a line to `app.log` each time it runs, with the mode and port it read from the variables `APP_MODE` and `APP_PORT`, or `production` and `8080` without them. Run it once with `APP_MODE` set to `debug` and `APP_PORT` set to `9000` for that run only, so its last line in `app.log` says so. Do not change `app.sh`.
setup: |
  mkdir -p /home/learner/lab/scripting-basics/variables-and-the-environment
  cd /home/learner/lab/scripting-basics/variables-and-the-environment && rm -f app.log && printf '%s\n' '#!/bin/bash' 'echo "mode=${APP_MODE:-production} port=${APP_PORT:-8080}" >> app.log' > app.sh && chmod 755 app.sh
hints:
  - 'Run `./app.sh` once and read `app.log` to see what it records.'
  - '`NAME=value ./app.sh` gives the variable to that one command. Two assignments can come before it.'
checks:
  - name: the last line of app.log has the debug mode and port 9000
    run: tail -n 1 /home/learner/lab/scripting-basics/variables-and-the-environment/app.log
    expect: mode=debug port=9000
  - name: app.sh is as it was
    run: cat /home/learner/lab/scripting-basics/variables-and-the-environment/app.sh
    expect: |
      #!/bin/bash
      echo "mode=${APP_MODE:-production} port=${APP_PORT:-8080}" >> app.log
solution: |
  cd ~/lab/scripting-basics/variables-and-the-environment
  APP_MODE=debug APP_PORT=9000 ./app.sh
  cat app.log
```

```task
id: ve-load-settings
title: Settings for a child
goal: |
  `~/lab/scripting-basics/variables-and-the-environment/db.conf` holds three settings, `DB_HOST`, `DB_PORT` and `DB_USER`, as `NAME=value` lines, and `connect.sh` prints the connection it would make from those three variables in its environment. Write `start.sh` there, an executable Bash script that loads `db.conf` and then runs `./connect.sh`, so that `./start.sh` prints the connection from the file. Change neither `db.conf` nor `connect.sh`.
setup: |
  mkdir -p /home/learner/lab/scripting-basics/variables-and-the-environment
  cd /home/learner/lab/scripting-basics/variables-and-the-environment && rm -f start.sh && printf '%s\n' 'DB_HOST=db1.internal' 'DB_PORT=5432' 'DB_USER=app' > db.conf && printf '%s\n' '#!/bin/bash' 'echo "connecting to ${DB_HOST:-nowhere}:${DB_PORT:-0} as ${DB_USER:-nobody}"' > connect.sh && chmod 755 connect.sh
hints:
  - '`source db.conf` in the script sets the three as shell variables; `connect.sh` is a child, and sees only exported ones.'
  - '`set -a` before the `source` exports everything it sets, and `set +a` turns that off.'
checks:
  - name: ./start.sh prints the connection from db.conf
    run: cd /home/learner/lab/scripting-basics/variables-and-the-environment && env -u DB_HOST -u DB_PORT -u DB_USER ./start.sh 2>&1
    expect: connecting to db1.internal:5432 as app
  - name: start.sh reads db.conf, not a copy of its values
    run: |-
      cd /home/learner/lab/scripting-basics/variables-and-the-environment && cp db.conf db.conf.keep && printf '%s\n' 'DB_HOST=db2.internal' 'DB_PORT=6543' 'DB_USER=ops' > db.conf && env -u DB_HOST -u DB_PORT -u DB_USER ./start.sh 2>&1; mv db.conf.keep db.conf
    expect: connecting to db2.internal:6543 as ops
  - name: db.conf and connect.sh are as they were
    run: cd /home/learner/lab/scripting-basics/variables-and-the-environment && cat db.conf connect.sh
    expect: |
      DB_HOST=db1.internal
      DB_PORT=5432
      DB_USER=app
      #!/bin/bash
      echo "connecting to ${DB_HOST:-nowhere}:${DB_PORT:-0} as ${DB_USER:-nobody}"
solution: |
  cd ~/lab/scripting-basics/variables-and-the-environment
  printf '%s\n' '#!/bin/bash' 'set -a' 'source db.conf' 'set +a' './connect.sh' > start.sh
  chmod +x start.sh
  ./start.sh
```

```task
id: ve-clean-env
title: An empty environment
goal: |
  `~/lab/scripting-basics/variables-and-the-environment/probe` writes the environment it was started with to `probe.txt`. Run it so that the only variable it is given is `PATH`, set to `/usr/bin:/bin`.
setup: |
  mkdir -p /home/learner/lab/scripting-basics/variables-and-the-environment
  cd /home/learner/lab/scripting-basics/variables-and-the-environment && rm -f probe.txt && printf '%s\n' '#!/bin/sh' '# the environment this process was started with, one variable a line' 'tr "\0" "\n" < /proc/$$/environ | sort > probe.txt' > probe && chmod 755 probe
hints:
  - '`env -i` starts a command with nothing in its environment, and `NAME=value` after it adds one variable.'
  - 'With an empty `PATH`, name the program by its path, `./probe`.'
checks:
  - name: probe.txt holds PATH=/usr/bin:/bin and nothing else
    run: cat /home/learner/lab/scripting-basics/variables-and-the-environment/probe.txt
    expect: PATH=/usr/bin:/bin
solution: |
  cd ~/lab/scripting-basics/variables-and-the-environment
  env -i PATH=/usr/bin:/bin ./probe
  cat probe.txt
```
