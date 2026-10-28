---
id: failing-safely
title: Failing safely
summary: "A script goes on after a command fails, and the next line works on what is not there. Stop it at the first failure with set -e, catch a misspelt variable with set -u, and see a failure inside a pipe with set -o pipefail. Then learn the places where -e does not look, the commands that end a script when nothing is wrong, how to report an error on standard error, which exit status to end with, and how timeout stops a command that would hang."
minutes: 45
objectives:
  - Start a script with `set -euo pipefail`, and say what each of the three options does
  - Know the places where `-e` does not stop a script, and the commands that end it when nothing is wrong
  - Report errors on standard error with the script's name, end with an exit status that tells the caller what happened, and limit a command's time with `timeout`
sources:
  - title: "Bash Reference Manual: The Set Builtin"
    url: https://www.gnu.org/software/bash/manual/html_node/The-Set-Builtin.html
  - title: "Bash Reference Manual: Exit Status"
    url: https://www.gnu.org/software/bash/manual/html_node/Exit-Status.html
  - title: "timeout(1)"
    url: https://man7.org/linux/man-pages/man1/timeout.1.html
resources:
  - title: "BashFAQ 105: Why doesn't set -e do what I expected?"
    url: https://mywiki.wooledge.org/BashFAQ/105
    kind: article
    note: "The places set -e stops a script and the places it does not, with an example of each."
  - title: "GNU Coreutils: timeout invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/timeout-invocation.html
    kind: reference
    note: "Every option of timeout, and the exit statuses it ends with."
---

## A script that goes on

Every command ends with an exit status, `0` for success and anything else for a failure, and [[scripting-basics]] read it from `$?`. A script reads it too, but only where you ask it to. Everywhere else, a failed command prints its message and the script runs the next line. Here is a script that cleans a folder of logs:

```console runnable
$ mkdir -p ~/lab/scripting-in-depth/failing-safely; cd ~/lab/scripting-in-depth/failing-safely
```

```sh runnable
cat > tidy.sh <<'EOF'
#!/bin/bash
# tidy.sh FOLDER: delete the .log files in FOLDER
cd "$1"
rm -f -- *.log
echo "tidied $1"
EOF
chmod +x tidy.sh
```

Give it a folder with two logs, and a log in the folder you are in that you want to keep:

```console runnable
$ mkdir -p logs; touch logs/a.log logs/b.log keep.log
$ ./tidy.sh logs; ls logs
tidied logs
$ ./tidy.sh /nowhere; echo "status $?"
./tidy.sh: line 3: cd: /nowhere: No such file or directory
tidied /nowhere
status 0
$ ls keep.log
ls: cannot access 'keep.log': No such file or directory
```

With `logs`, it went into the folder and deleted its two logs, and `ls logs` printed nothing. With `/nowhere`, `cd` failed and said so, and the script went on in the folder it had started in, which was this one. `rm` deleted `keep.log` there. Then the script said it had tidied `/nowhere`, and ended with status 0, because a script ends with the status of its last command, and that `echo` worked.

The fix for this one line is `cd "$1" || exit`: the right of `||` runs when the left fails, and `exit` with no number ends the script with the status of the last command, which is `cd`'s 1. Writing `|| exit` after every command that matters is a lot of writing, and the next one you forget is the one that fails. Bash can do it for every command.

## Stop at the first failure: set -e

`set -e`, whose long name is `set -o errexit`, makes the shell end the script as soon as a command fails, with that command's status. Put it at the top:

```sh runnable
cat > tidy.sh <<'EOF'
#!/bin/bash
# tidy.sh FOLDER: delete the .log files in FOLDER
set -e
cd "$1"
rm -f -- *.log
echo "tidied $1"
EOF
```

```console runnable
$ touch keep.log
$ ./tidy.sh /nowhere; echo "status $?"
./tidy.sh: line 4: cd: /nowhere: No such file or directory
status 1
$ ls keep.log
keep.log
```

`cd` failed, and that was the end: no `rm`, no `tidied`, and status 1, `cd`'s own. `keep.log` is still there.

Put `set -e` in the script, not on the first line as `#!/bin/bash -e`. That line is only read when the script runs as `./tidy.sh`, and someone who runs it as `bash tidy.sh` gets a script without it. And do not type `set -e` in your terminal: the first command that fails there ends your shell, and the terminal with it.

## Catch a misspelt variable: set -u

A variable that was never set expands to nothing, so a typo in its name goes by without a word:

```sh runnable
cat > typo.sh <<'EOF'
#!/bin/bash
# typo.sh: a misspelt variable
folder=~/lab/scripting-in-depth/failing-safely/logs
echo "cleaning [$foldr/]"
EOF
chmod +x typo.sh
```

```console runnable
$ ./typo.sh
cleaning [/]
$ bash -u ./typo.sh; echo "status $?"
./typo.sh: line 4: foldr: unbound variable
status 1
```

The first run printed `/`, the root of the file system, where the script meant its folder. Had the line been `rm -rf "$foldr/"*`, it would have tried to delete every file under `/`. The second run is the same script with `-u` given to `bash`: **`set -u`**, long name `set -o nounset`, makes using an unset variable an error. The shell prints the name, and a script ends with status 1.

The forms that ask for a variable that may be missing still work under `-u`, and a script with options uses them all the time:

```sh runnable
cat > opt.sh <<'EOF'
#!/bin/bash
# opt.sh [NAME]: the forms set -u lets through
set -u
echo "arguments: $#"
for a in "$@"; do echo "argument [$a]"; done
name=${1:-world}
echo "hello, $name"
echo "COLOUR is [${COLOUR:-}]"
list=()
echo "list: [${list[*]}] ${#list[@]}"
echo "first: [$1]"
EOF
chmod +x opt.sh
```

```console runnable
$ ./opt.sh; echo "status $?"
arguments: 0
hello, world
COLOUR is []
list: [] 0
./opt.sh: line 11: $1: unbound variable
status 1
$ ./opt.sh ana; echo "status $?"
arguments: 1
argument [ana]
hello, ana
COLOUR is []
list: [] 0
first: [ana]
status 0
```

With no arguments, `$#` was 0, `"$@"` gave the loop nothing to do, `${1:-world}` took its default, `${COLOUR:-}` its empty one, and the empty array was fine too. Only the last line, a plain `$1` when there was no first argument, stopped the script. With `ana` every line worked. So under `-u`, write `${1:-}` or `${1:-default}` for an argument that may be missing, and test `$#` before you use `$1`.

## See a failure in a pipe: set -o pipefail

A pipe's exit status is its last command's. When an earlier command fails, the status says nothing about it:

```console runnable
$ grep ERROR /nowhere.log | sort; echo "status $?"
grep: /nowhere.log: No such file or directory
status 0
$ grep ERROR /nowhere.log | sort; echo "statuses ${PIPESTATUS[*]}"
grep: /nowhere.log: No such file or directory
statuses 2 0
$ set -o pipefail
$ grep ERROR /nowhere.log | sort; echo "status $?"
grep: /nowhere.log: No such file or directory
status 2
$ set +o pipefail
```

`grep` could not open the file and ended with 2, but `sort` sorted no lines and ended with 0, and that was the pipe's status. **`PIPESTATUS`** is an array of every command's status in the last pipe, here `2 0`. Read it on the very next command, because every command replaces it. **`set -o pipefail`** makes a pipe end with the status of the last command in it that failed, or 0 if none did: 2 here. `set +o pipefail` turned it off again in the terminal. Without `pipefail`, `set -e` never sees a failure on the left of a `|`.

## All three at the top

A Bash script that should stop when something goes wrong starts with this line, and the scripts in the rest of this course do:

```sh
#!/bin/bash
set -euo pipefail
```

`-euo pipefail` is `-e -u -o pipefail` written together. `pipefail` has no letter of its own, so it goes last, as the word after `-o`. `$-` holds the letters of the options that are on, and `set -o` prints every option with its state:

```console runnable
$ bash -euo pipefail -c 'echo "flags: $-"; set -o | grep -E "^(errexit|nounset|pipefail)"'
flags: ehuBc
errexit        	on
nounset        	on
pipefail       	on
```

The `e` and `u` are there, beside `h` (Bash remembers where it found commands), `B` (brace expansion) and `c` (the commands came from `-c`).

## Where -e does not stop a script

`set -e` stops at a failure only where a failure is not already being handled. A command that an `if`, a `while` or an `until` tests, the left side of `&&` and `||`, and a command after `!` are all allowed to fail, because there the script is asking a question, and "no" is an answer:

```sh runnable
cat > where.sh <<'EOF'
#!/bin/bash
# where.sh: the places set -e does not look
set -euo pipefail
if [ -e /nowhere ]; then echo "found"; fi
echo "1. after an if whose test failed"
while ls /nowhere 2>/dev/null; do break; done
echo "2. after a while whose test failed"
ls /nowhere 2>/dev/null || echo "3. the left of || failed, so the right ran"
ls /nowhere 2>/dev/null && echo "never printed"
echo "4. after a && whose left side failed"
! ls /etc >/dev/null
echo "5. after a ! that turned a success into a failure"
echo "6. [$(ls /nowhere 2>/dev/null)] a failed substitution inside an argument"
EOF
chmod +x where.sh
```

```console runnable
$ ./where.sh; echo "status $?"
1. after an if whose test failed
2. after a while whose test failed
3. the left of || failed, so the right ran
4. after a && whose left side failed
5. after a ! that turned a success into a failure
6. [] a failed substitution inside an argument
status 0
```

Six failures, and the script ran to the end with status 0. The last one is a different case: `$(ls /nowhere)` failed, but it was only an argument, and the command whose status counts is `echo`, which worked.

The place this goes wrong is a function. When a function is called from one of those places, `-e` is off for every line the function runs, and nothing the function does can turn it back on:

```sh runnable
cat > copy.sh <<'EOF'
#!/bin/bash
# copy.sh: set -e is off in a function that an if calls
set -euo pipefail
copy() {
  cp /nowhere/a.txt /tmp/
  echo "copy went on after cp failed"
}
if copy; then echo "copy worked, says the if"; fi
copy || echo "never printed"
copy
echo "never printed either"
EOF
chmod +x copy.sh
```

```console runnable
$ ./copy.sh; echo "status $?"
cp: cannot stat '/nowhere/a.txt': No such file or directory
copy went on after cp failed
copy worked, says the if
cp: cannot stat '/nowhere/a.txt': No such file or directory
copy went on after cp failed
cp: cannot stat '/nowhere/a.txt': No such file or directory
status 1
```

Called from the `if`, `copy` went on past its failed `cp`, and returned the status of its last line, the `echo`'s 0, so the `if` was told the copy worked. Called from the left of `||`, the same. Only the plain `copy` on a line of its own ran with `-e` on: `cp` failed and the script ended with 1. A function that may be tested in an `if` has to check its own commands, `cp … || return`, and not count on `-e`.

Command substitutions have two more:

```sh runnable
cat > subst.sh <<'EOF'
#!/bin/bash
# subst.sh: command substitutions and set -e
set -euo pipefail
show() {
  local out=$(ls /nowhere)
  echo "local hid the failure: [$out]"
  local list
  list=$(ls /nowhere)
  echo "never printed"
}
out=$(false; echo "the substitution went on after false")
echo "$out"
show
EOF
chmod +x subst.sh
```

```console runnable
$ ./subst.sh; echo "status $?"
the substitution went on after false
ls: cannot access '/nowhere': No such file or directory
local hid the failure: []
ls: cannot access '/nowhere': No such file or directory
status 2
```

Inside `$( )` the commands run in a subshell, and Bash turns `-e` off there, so `false` did not stop the `echo` after it. In `show`, `local out=$(ls /nowhere)` has the status of `local`, which worked, so the failed `ls` was lost. Declared first, with the assignment on a line of its own, `list=$(ls /nowhere)` has the status of the substitution, 2, and that ended the script. ShellCheck warns of the first form as SC2155. For the subshell, `shopt -s inherit_errexit` keeps `-e` on inside `$( )`:

```console runnable
$ bash -euo pipefail -c 'shopt -s inherit_errexit; out=$(false; echo "printed"); echo "out=$out"'; echo "status $?"
status 1
```

## Failures that are not errors

The other way round, some commands end with a status that is not 0 when nothing is wrong, and `set -e` stops the script for them. Three come up all the time. The first is `grep` when no line matches:

```console runnable
$ printf '%s\n' "ok start" "ok end" > run.log
$ grep -c ERROR run.log; echo "status $?"
0
status 1
$ bash -euo pipefail -c 'errors=$(grep -c ERROR run.log); echo "errors: $errors"'; echo "status $?"
status 1
$ bash -euo pipefail -c 'errors=$(grep -c ERROR run.log) || [ $? -eq 1 ]; echo "errors: $errors"'
errors: 0
$ bash -euo pipefail -c 'errors=$(grep -c ERROR nowhere.log) || [ $? -eq 1 ]; echo "errors: $errors"'; echo "status $?"
grep: nowhere.log: No such file or directory
status 1
```

`grep -c` printed `0` and ended with 1, its status for "no line matched", and the script that wanted the count stopped before it could print it. `grep` has three statuses: 0 for a match, 1 for none, 2 for trouble. `|| [ $? -eq 1 ]` lets the 1 through and nothing else: with `nowhere.log`, `grep`'s 2 made the test fail, and that ended the script. The shorter `|| true` lets the 2 through as well, and the script goes on with an empty count.

The second is `(( ))`, which ends with 1 when its value is 0:

```console runnable
$ bash -euo pipefail -c 'n=0; (( n++ )); echo "n is $n"'; echo "status $?"
status 1
$ bash -euo pipefail -c 'n=0; n=$(( n + 1 )); echo "n is $n"'; echo "status $?"
n is 1
status 0
```

`n++` has the value `n` had before it was added to, 0, so the first script stopped at the count of its first thing. `(( total += n ))` does the same whenever the total is still 0. An assignment, `n=$(( n + 1 ))`, always ends with 0.

The third is a test with `&&` as the last line of a function:

```sh runnable
cat > last.sh <<'EOF'
#!/bin/bash
# last.sh: a test with && as the last line of a function
set -euo pipefail
say() {
  [ -n "${VERBOSE:-}" ] && echo "verbose: $*"
}
say "starting"
echo "started"
EOF
chmod +x last.sh
```

```console runnable
$ VERBOSE=1 ./last.sh; echo "status $?"
verbose: starting
started
status 0
$ ./last.sh; echo "status $?"
status 1
```

With `VERBOSE` set, it worked. Without it, the test failed, which `-e` allows on the left of `&&`, but it was also the function's last command, so `say` returned 1, and the plain `say "starting"` ended the script without a word. Write `if [ -n "${VERBOSE:-}" ]; then …; fi`, which ends with 0 when its test fails, or end the function with `return 0`. A script whose last line is a test with `&&` ends with 1 the same way.

`pipefail` brings one of its own. `head` stops reading once it has its lines, and the command writing into the pipe is then killed by the signal `PIPE`:

```console runnable
$ bash -euo pipefail -c 'first=$(seq 100000 | head -n 1); echo "first: $first"'; echo "status $?"
status 141
```

141 is 128 + 13, the number of the `PIPE` signal, and with `pipefail` it is the pipe's status. A short output fits in the pipe before `head` leaves, and works. A long one is killed, so the script works on a small test and stops on the real thing. Have the last command read all of its input, `sed -n 1p` in place of `head -n 1`, or keep `head` out of pipes that run under `pipefail`.

## Report errors on standard error

When a script itself finds something wrong, it says so on **standard error**, where the shell sends the messages of every other command, so they reach the person, not the next command or a file. The message starts with the script's name, the way `ls: cannot access…` does, so that in a pipe of five commands you can tell which one is complaining:

```sh runnable
cat > need.sh <<'EOF'
#!/bin/bash
# need.sh FILE: print FILE's first line, or say why not
set -euo pipefail
die() {
  printf '%s: %s\n' "${0##*/}" "$*" >&2
  exit 1
}
[ $# -eq 1 ] || { echo "usage: ${0##*/} FILE" >&2; exit 2; }
[ -f "$1" ] || die "$1: no such file"
[ -r "$1" ] || die "$1: cannot read it"
head -n 1 -- "$1"
EOF
chmod +x need.sh
```

```console runnable
$ ./need.sh tidy.sh
#!/bin/bash
$ ./need.sh nowhere.txt; echo "status $?"
need.sh: nowhere.txt: no such file
status 1
$ ./need.sh nowhere.txt > out.txt; echo "status $?"; wc -c out.txt
need.sh: nowhere.txt: no such file
status 1
0 out.txt
$ ./need.sh nowhere.txt 2>/dev/null; echo "status $?"
status 1
$ touch secret.txt; chmod 000 secret.txt; ./need.sh secret.txt; echo "status $?"
need.sh: secret.txt: cannot read it
status 1
$ ./need.sh; echo "status $?"
usage: need.sh FILE
status 2
```

- `>&2`, short for `1>&2`, sends that one command's standard output to where standard error goes, as [[text-processing]] did for whole commands. `printf` writes the message, and `die` ends the script.
- `${0##*/}` is `$0`, the path the script was run as, with everything up to the last `/` taken off: `need.sh`, however it was called.
- With `> out.txt` the message still reached the terminal, and `out.txt` stayed empty, 0 bytes. With `2>/dev/null` the caller chose not to see it, and still has the status to go on.
- A wrong call gets the usage line and status 2, as in the last lesson. A file that is missing or cannot be read gets status 1.

A warning that does not stop the script goes to standard error the same way, `echo "${0##*/}: no config, using the defaults" >&2`, and the script goes on.

## Choose an exit status

The caller reads your script's status to decide what to do next, with `if`, `&&` or its own `set -e`, so make it mean something. The numbers run from 0 to 255, and some of them already have a meaning:

| Status | Meaning |
|---|---|
| 0 | It worked. |
| 1 | It failed: the general failure, or a "no" answer, as with `grep` |
| 2 | It was called wrongly: a usage error, for Bash's builtins, `grep`, `ls` and many more |
| 124 | `timeout` ended it, as the next section shows |
| 126 | A command was found and could not be run, such as a file without its `x` bit |
| 127 | A command was not found |
| 128 + N | It was ended by signal N: 130 for `INT` (Ctrl-C), 137 for `KILL`, 141 for `PIPE`, 143 for `TERM` |

`grep` is a good model: 0 found, 1 not found, 2 trouble, so a caller can tell "no" from "broken":

```console runnable
$ grep -q learner /etc/passwd; echo "status $?"
status 0
$ grep -q nobody-here /etc/passwd; echo "status $?"
status 1
$ grep -q learner /nowhere; echo "status $?"
grep: /nowhere: No such file or directory
status 2
```

The shell makes the others itself:

```console runnable
$ chmod -x tidy.sh; ./tidy.sh logs; echo "status $?"
bash: ./tidy.sh: Permission denied
status 126
$ chmod +x tidy.sh
$ tidy.sh logs; echo "status $?"
bash: tidy.sh: command not found
status 127
$ bash -c 'kill -TERM $$'; echo "status $?"
Terminated                 bash -c 'kill -TERM $$'
status 143
$ bash -c 'exit 300'; echo "status $?"
status 44
```

Without its `x` bit, `tidy.sh` was found and could not run: 126. Without the `./`, the shell looked for it in `PATH` only, and did not find it: 127. The `bash` that sent itself `TERM` was ended by it, and its parent shell printed `Terminated` and gave 143. And `exit 300` ended with 44, because only the last eight bits of the number are kept, 300 − 256. Keep your own statuses between 1 and 125, so they never look like one of the shell's.

## Limit the time: timeout

A command that waits for a network, a lock or an answer can wait for ever, and a script waits with it. `timeout DURATION COMMAND [ARG...]` runs the command, and sends it the signal `TERM` when DURATION runs out. It is part of coreutils, like `ls`. DURATION is in seconds, or with `s`, `m`, `h` or `d` after it, and may be a fraction like `0.5`:

```console runnable
$ timeout 5 sleep 1; echo "status $?"
status 0
$ timeout 2 sleep 10; echo "status $?"
status 124
$ timeout --preserve-status 1 sleep 10; echo "status $?"
status 143
$ timeout -s INT 1 sleep 10; echo "status $?"
status 124
$ timeout -k 1 1 sh -c 'trap "" TERM; sleep 10'; echo "status $?"
Killed                     timeout -k 1 1 sh -c 'trap "" TERM; sleep 10'
status 137
$ timeout 1 nosuch; echo "status $?"
timeout: failed to run command ‘nosuch’: No such file or directory
status 127
```

- A command that ends in time ends with its own status, 0 for the `sleep 1`.
- One that has to be stopped ends with **124**, `timeout`'s status for "it took too long", so a caller can tell a slow command from a failed one.
- `--preserve-status` gives the command's own status instead, 143 for the `TERM` that ended it, and `-s INT` sends another signal.
- `-k 1` sends `KILL` one second after the `TERM`, for a command that does not stop. That `sh` set `TERM` aside with `trap "" TERM`, which the next lesson explains, so only the `KILL` ended it, and Bash printed `Killed` and gave 137.
- A command that is not there gives 127, with `timeout`'s own message.

`timeout` starts a program, so it cannot run a shell function, which lives inside your shell:

```console runnable
$ slow() { sleep 10; }
$ timeout 1 slow; echo "status $?"
timeout: failed to run command ‘slow’: No such file or directory
status 127
```

Put the work that needs a limit in a script of its own, or in `timeout 1 bash -c '…'`.

```quiz
id: fs-pipe
question: "set -o pipefail is off. What is the status of  grep ERROR /nowhere.log | sort ?"
options:
  - text: "0"
    correct: true
  - "1"
  - "2"
  - "141"
explanation: "A pipe ends with its last command's status. sort worked, so the pipe's status is 0, though grep ended with 2. With pipefail it would be 2."
```

```quiz
id: fs-func
question: "A script has set -e, and runs  if backup; then echo done; fi . The cp in the middle of backup fails. What happens?"
options:
  - "The script ends at once, with cp's status"
  - "backup returns at once with cp's status, and the if sees the failure"
  - text: "backup goes on past the cp, and the if gets the status of backup's last command"
    correct: true
  - "Bash prints a warning, and backup returns 1"
explanation: "A function called from an if, a while, &&, || or ! runs with -e off for every line, so the failure is lost unless backup checks it itself, with cp … || return."
```

```quiz
id: fs-arith
question: "count is 0, and set -e is on. Which line ends the script?"
options:
  - "count=$(( count + 1 ))"
  - text: "(( count++ ))"
    correct: true
  - "(( ++count ))"
  - ": $(( count += 1 ))"
explanation: "(( )) ends with 1 when its value is 0, and count++ has the old value, 0. ++count has the new value, 1, and the two assignments always end with 0."
```

```quiz
id: fs-nounset
question: "A script with set -u was given no arguments. Which line ends it?"
options:
  - "echo \"arguments: $#\""
  - "for a in \"$@\"; do echo \"$a\"; done"
  - "name=${1:-world}"
  - text: "echo \"first: $1\""
    correct: true
explanation: "$1 is unset when there is no first argument, and -u makes that an error. $#, \"$@\" and ${1:-world} are all allowed to find nothing."
```

```quiz
id: fs-status
question: "timeout 30 ./fetch.sh  ends with status 124. What happened?"
options:
  - "fetch.sh was not found"
  - "fetch.sh ended with an error of its own"
  - text: "fetch.sh was still running after 30 seconds, and timeout stopped it"
    correct: true
  - "fetch.sh was killed by signal 124"
explanation: "124 is timeout's status for a command it had to stop. A command that ends in time gives its own status, a missing one 127, and a signal N gives 128 + N."
```

```mistakes
- **`cd "$1"` in a script without `set -e` or `|| exit`.** When `cd` fails, every line after it works in the wrong folder.
- **Typing `set -e` in your terminal.** The first command that fails there closes the shell. Use it in scripts, and try it with `bash -e -c '…'`.
- **`#!/bin/bash -e` in place of `set -e`.** `bash script.sh` does not read that line. Put `set -euo pipefail` in the body.
- **Counting on `-e` in a function that an `if`, `&&`, `||` or `!` calls.** `-e` is off there. Check the function's own commands with `|| return`.
- **`local x=$(cmd)`.** The line has `local`'s status, so `cmd`'s failure is lost. Write `local x`, then `x=$(cmd)`.
- **`(( n++ ))` when `n` is 0, and `(( total += n ))` while the total is 0.** Both end with 1. Write `n=$(( n + 1 ))`.
- **`grep -c` or `grep -q` with no match under `-e`.** Status 1 ends the script. `|| true` hides a missing file too; write `|| [ $? -eq 1 ]`, or check the file first.
- **A test with `&&` as the last line of a function.** The function returns 1 when the test fails. Use `if … fi`.
- **`head` in a pipe under `pipefail`.** The command before it may be killed by `PIPE`, status 141, once its output is long enough.
- **Errors on standard output, or without the script's name.** Write them with `>&2`, as `name: what went wrong`.
- **`exit 256`, or a status above 125.** Only the last eight bits are kept, so `exit 256` is a success, and 126 and up mean what the shell means by them.
- **`timeout` with a shell function.** It runs programs only, and gives 127. Use a script, or `bash -c`.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/scripting-in-depth/failing-safely`.

```task
id: fs-report
title: Fix a script that stops too soon
goal: |
  `~/lab/scripting-in-depth/failing-safely/report.sh FILE...` counts the lines with `ERROR` in them in each FILE, and prints the total. It starts with `set -euo pipefail`, and it stops part of the way through. Fix it, and keep that line.

  - For each FILE it prints `FILE: N`, the number of lines in it with `ERROR`, and at the end `total: N`, with status 0. That holds when a count, or the total, is 0.
  - A FILE that is missing or cannot be read: when it gets to that FILE, it prints `report.sh: cannot read FILE` on standard error, and ends with status 1. The lines for the FILEs before it have been printed.
  - With no FILE at all, it prints `usage: report.sh FILE...` on standard error, and ends with status 2.
setup: |
  mkdir -p /home/learner/lab/scripting-in-depth/failing-safely
  cd /home/learner/lab/scripting-in-depth/failing-safely && rm -f report.sh locked.log nowhere.log && printf '%s\n' 'ERROR disk full' 'ok' 'ERROR disk full' > a.log && printf '%s\n' 'ok' 'ok' > b.log && printf '%s\n' 'ERROR no route' > c.log && cp a.log locked.log && chmod 000 locked.log
  printf '%s\n' '#!/bin/bash' '# report.sh FILE...: the ERROR lines in each FILE, and the total' 'set -euo pipefail' 'total=0' 'for f in "$@"; do' '  n=$(grep -c ERROR "$f")' '  (( total += n ))' '  echo "$f: $n"' 'done' 'echo "total: $total"' > report.sh && chmod 755 report.sh
hints:
  - 'Run `./report.sh b.log a.log; echo "status $?"` and see where it stops. Two lines end it, each when nothing is wrong.'
  - '`grep -c` ends with 1 when it counts 0 lines, and `(( total += n ))` ends with 1 when the total is 0. `total=$(( total + n ))` always ends with 0.'
  - 'Check the file before `grep` reads it, `if [ ! -r "$f" ]; then … >&2; exit 1; fi`; then `|| true` after the `grep` only lets "no match" through.'
checks:
  - name: every file is counted, zeros included
    run: |-
      cd /home/learner/lab/scripting-in-depth/failing-safely && ./report.sh b.log a.log c.log; echo "status $?"; ./report.sh b.log; echo "status $?"
    expect: |
      b.log: 0
      a.log: 2
      c.log: 1
      total: 3
      status 0
      b.log: 0
      total: 0
      status 0
  - name: a file that cannot be read stops it, with the message on standard error and status 1
    run: |-
      cd /home/learner/lab/scripting-in-depth/failing-safely && echo "out:" && ./report.sh a.log nowhere.log c.log 2>/dev/null; echo "status $?"; echo "err:"; ./report.sh a.log locked.log 2>&1 >/dev/null; echo "status $?"
    expect: |
      out:
      a.log: 2
      status 1
      err:
      report.sh: cannot read locked.log
      status 1
  - name: no FILE gets the usage on standard error, and status 2
    run: cd /home/learner/lab/scripting-in-depth/failing-safely && ./report.sh 2>&1 >/dev/null; echo "status $?"
    expect: |
      usage: report.sh FILE...
      status 2
  - name: it still starts with set -euo pipefail
    run: cd /home/learner/lab/scripting-in-depth/failing-safely && grep -cx 'set -euo pipefail' report.sh
    expect: "1"
solution: |
  cd ~/lab/scripting-in-depth/failing-safely
  cat > report.sh <<'EOF'
  #!/bin/bash
  # report.sh FILE...: the ERROR lines in each FILE, and the total
  set -euo pipefail
  if [ $# -eq 0 ]; then
    echo "usage: report.sh FILE..." >&2
    exit 2
  fi
  total=0
  for f in "$@"; do
    if [ ! -r "$f" ]; then
      echo "report.sh: cannot read $f" >&2
      exit 1
    fi
    n=$(grep -c ERROR -- "$f") || true
    total=$(( total + n ))
    echo "$f: $n"
  done
  echo "total: $total"
  EOF
```

```task
id: fs-retry
title: Try a command again, with a time limit
goal: |
  Write `~/lab/scripting-in-depth/failing-safely/retry.sh`, an executable Bash script with the line `set -euo pipefail` near the top. `retry.sh TRIES SECONDS COMMAND [ARG...]` runs COMMAND with its ARGs, up to TRIES times, and gives each run at most SECONDS seconds.

  - It stops at the first run that ends with status 0, and ends with status 0 itself.
  - After TRIES runs that all failed, it prints `retry.sh: COMMAND failed TRIES times` on standard error, and ends with the status of the last run: 124 when that run took too long.
  - With fewer than three arguments, or a TRIES or SECONDS that is not a whole number above 0, it prints `usage: retry.sh TRIES SECONDS COMMAND [ARG...]` on standard error, and ends with status 2.

  `flaky.sh FILE`, in the same folder, fails until it has been run three times, and keeps its count in FILE.
setup: |
  mkdir -p /home/learner/lab/scripting-in-depth/failing-safely
  cd /home/learner/lab/scripting-in-depth/failing-safely && rm -f retry.sh tries.txt && printf '%s\n' '#!/bin/sh' '# flaky.sh FILE: fails until it has been run three times, counting in FILE' 'n=$(( $(cat "$1" 2>/dev/null || echo 0) + 1 ))' 'echo "$n" > "$1"' 'echo "try $n"' '[ "$n" -ge 3 ]' > flaky.sh && chmod 755 flaky.sh
hints:
  - 'Take TRIES and SECONDS off with `shift 2`, and `"$@"` is the command and its arguments. `[[ $tries =~ ^[0-9]+$ ]]` checks for a whole number.'
  - '`timeout "$secs" "$@"` runs one try. In `if timeout …; then exit 0; else status=$?; fi`, `$?` in the `else` is the status of the try, and `-e` does not stop the script there.'
  - 'Count the tries with `for (( i = 1; i <= tries; i++ ))`, or `i=$(( i + 1 ))`. `(( i++ ))` on a line of its own ends the script when `i` is 0.'
checks:
  - name: a command that works the first time
    run: cd /home/learner/lab/scripting-in-depth/failing-safely && ./retry.sh 3 1 echo "hi there"; echo "status $?"
    expect: |
      hi there
      status 0
  - name: a command that works on its third try, and one that runs out of tries, with the message on standard error
    run: |-
      cd /home/learner/lab/scripting-in-depth/failing-safely && rm -f tries.txt && ./retry.sh 5 2 ./flaky.sh tries.txt; echo "status $?"; rm -f tries.txt; echo "out:"; ./retry.sh 2 2 ./flaky.sh tries.txt 2>/dev/null; echo "status $?"; rm -f tries.txt; echo "err:"; ./retry.sh 2 2 ./flaky.sh tries.txt 2>&1 >/dev/null
    expect: |
      try 1
      try 2
      try 3
      status 0
      out:
      try 1
      try 2
      status 1
      err:
      retry.sh: ./flaky.sh failed 2 times
  - name: it ends with the last run's status, 124 for a run that took too long
    run: |-
      cd /home/learner/lab/scripting-in-depth/failing-safely && ./retry.sh 2 1 sh -c 'exit 3' 2>&1; echo "status $?"; ./retry.sh 2 1 sleep 5 2>&1; echo "status $?"
    expect: |
      retry.sh: sh failed 2 times
      status 3
      retry.sh: sleep failed 2 times
      status 124
  - name: a wrong call gets the usage on standard error, and status 2
    run: |-
      cd /home/learner/lab/scripting-in-depth/failing-safely && for args in "" "3" "3 1" "x 1 true" "0 1 true" "3 0 true" "3 1.5 true"; do ./retry.sh $args 2>&1 >/dev/null; echo "[$args] status $?"; done
    expect: |
      usage: retry.sh TRIES SECONDS COMMAND [ARG...]
      [] status 2
      usage: retry.sh TRIES SECONDS COMMAND [ARG...]
      [3] status 2
      usage: retry.sh TRIES SECONDS COMMAND [ARG...]
      [3 1] status 2
      usage: retry.sh TRIES SECONDS COMMAND [ARG...]
      [x 1 true] status 2
      usage: retry.sh TRIES SECONDS COMMAND [ARG...]
      [0 1 true] status 2
      usage: retry.sh TRIES SECONDS COMMAND [ARG...]
      [3 0 true] status 2
      usage: retry.sh TRIES SECONDS COMMAND [ARG...]
      [3 1.5 true] status 2
  - name: it has the line set -euo pipefail
    run: cd /home/learner/lab/scripting-in-depth/failing-safely && grep -cx 'set -euo pipefail' retry.sh
    expect: "1"
solution: |
  cd ~/lab/scripting-in-depth/failing-safely
  cat > retry.sh <<'EOF'
  #!/bin/bash
  # retry.sh TRIES SECONDS COMMAND [ARG...]: run COMMAND until it works, TRIES times at most, SECONDS each
  set -euo pipefail
  usage() {
    echo "usage: retry.sh TRIES SECONDS COMMAND [ARG...]" >&2
    exit 2
  }
  if [ $# -lt 3 ]; then usage; fi
  tries=$1 secs=$2
  shift 2
  if ! [[ $tries =~ ^[0-9]+$ && $secs =~ ^[0-9]+$ ]] || (( tries == 0 || secs == 0 )); then usage; fi
  status=0
  for (( i = 1; i <= tries; i++ )); do
    if timeout "$secs" "$@"; then
      exit 0
    else
      status=$?
    fi
  done
  echo "retry.sh: $1 failed $tries times" >&2
  exit "$status"
  EOF
  chmod +x retry.sh
```

```task
id: fs-check
title: Report every problem, not only the first
goal: |
  Write `~/lab/scripting-in-depth/failing-safely/check.sh`, an executable Bash script with the line `set -euo pipefail` near the top. `check.sh FILE...` looks at each FILE in turn:

  - A regular file that can be read and is not empty: it prints `ok FILE` on standard output.
  - Anything else: it prints one line on standard error, the first of these that is true: `check.sh: FILE: missing` when there is nothing by that name, `check.sh: FILE: not a file` for a folder or another kind of file, `check.sh: FILE: cannot read`, or `check.sh: FILE: empty`.
  - It looks at every FILE, also after a bad one, and ends with status 0 when they were all ok, and 1 when any was not.
  - With no FILE at all, it prints `usage: check.sh FILE...` on standard error, and ends with status 2.
setup: |
  mkdir -p /home/learner/lab/scripting-in-depth/failing-safely
  cd /home/learner/lab/scripting-in-depth/failing-safely && rm -f check.sh locked.txt nowhere.txt && echo a > a.txt && echo b > b.txt && echo n > "my notes.txt" && : > empty.txt && mkdir -p sub && echo s > locked.txt && chmod 000 locked.txt
hints:
  - '`[ -e ]` is "there is something by that name", `[ -f ]` "a regular file", `[ -r ]` "can be read" and `[ -s ]` "not empty". One `if … elif … else … fi` puts them in order.'
  - 'Keep a `status=0`, and set it to 1 for a bad FILE. `(( bad++ ))` would end the script at the first bad one, because its value is 0.'
  - 'Write each problem with `>&2`, and `exit "$status"` after the loop.'
checks:
  - name: good files, a name with a space among them
    run: cd /home/learner/lab/scripting-in-depth/failing-safely && ./check.sh a.txt "my notes.txt" b.txt 2>&1; echo "status $?"
    expect: |
      ok a.txt
      ok my notes.txt
      ok b.txt
      status 0
  - name: every problem, in the order of the arguments, and it goes on past each
    run: |-
      cd /home/learner/lab/scripting-in-depth/failing-safely && ./check.sh nowhere.txt a.txt sub locked.txt empty.txt b.txt 2>&1; echo "status $?"
    expect: |
      check.sh: nowhere.txt: missing
      ok a.txt
      check.sh: sub: not a file
      check.sh: locked.txt: cannot read
      check.sh: empty.txt: empty
      ok b.txt
      status 1
  - name: the oks on standard output, the problems on standard error
    run: |-
      cd /home/learner/lab/scripting-in-depth/failing-safely && echo "out:" && ./check.sh a.txt empty.txt 2>/dev/null; echo "status $?"; echo "err:"; ./check.sh a.txt empty.txt 2>&1 >/dev/null
    expect: |
      out:
      ok a.txt
      status 1
      err:
      check.sh: empty.txt: empty
  - name: no FILE gets the usage on standard error, and status 2
    run: cd /home/learner/lab/scripting-in-depth/failing-safely && ./check.sh 2>&1 >/dev/null; echo "status $?"
    expect: |
      usage: check.sh FILE...
      status 2
  - name: it has the line set -euo pipefail
    run: cd /home/learner/lab/scripting-in-depth/failing-safely && grep -cx 'set -euo pipefail' check.sh
    expect: "1"
solution: |
  cd ~/lab/scripting-in-depth/failing-safely
  cat > check.sh <<'EOF'
  #!/bin/bash
  # check.sh FILE...: say which FILEs are regular files that can be read and are not empty
  set -euo pipefail
  if [ $# -eq 0 ]; then
    echo "usage: check.sh FILE..." >&2
    exit 2
  fi
  status=0
  problem() {
    echo "check.sh: $1: $2" >&2
    status=1
  }
  for f in "$@"; do
    if [ ! -e "$f" ]; then
      problem "$f" missing
    elif [ ! -f "$f" ]; then
      problem "$f" "not a file"
    elif [ ! -r "$f" ]; then
      problem "$f" "cannot read"
    elif [ ! -s "$f" ]; then
      problem "$f" empty
    else
      echo "ok $f"
    fi
  done
  exit "$status"
  EOF
  chmod +x check.sh
```
