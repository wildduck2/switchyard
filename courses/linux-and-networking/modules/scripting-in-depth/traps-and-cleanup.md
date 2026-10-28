---
id: traps-and-cleanup
title: Traps and cleanup
summary: "A script that makes temporary files should leave none behind, whether it ends well, fails half way, or is stopped with Ctrl-C. Make them safely with mktemp, remove them from a trap on EXIT, decide what INT and TERM do, and see why a trap can wait for the command in the foreground. Then have an ERR trap name the line and the command that failed."
minutes: 45
objectives:
  - Make temporary files and folders with `mktemp`, and remove them from a `trap … EXIT`
  - Handle `INT` and `TERM` with traps that end the script with the right status, and know when a trap runs
  - Report the line, the command and the status of a failure from an `ERR` trap, with `set -E` for functions
sources:
  - title: "Bash Reference Manual: Bourne Shell Builtins (trap)"
    url: https://www.gnu.org/software/bash/manual/html_node/Bourne-Shell-Builtins.html
  - title: "Bash Reference Manual: Signals"
    url: https://www.gnu.org/software/bash/manual/html_node/Signals.html
  - title: "mktemp(1)"
    url: https://man7.org/linux/man-pages/man1/mktemp.1.html
resources:
  - title: "BashFAQ 062: How can I create a temporary file in a safe way?"
    url: https://mywiki.wooledge.org/BashFAQ/062
    kind: article
    note: "Why a fixed name in /tmp is unsafe, and mktemp with a trap as the answer."
  - title: "SignalTrap on Greg's Wiki"
    url: https://mywiki.wooledge.org/SignalTrap
    kind: article
    note: "Traps in depth: when they run, what a handler should end with, and the wait trick for long commands."
---

## Temporary files with mktemp

A script often needs a file for a moment: a list to sort before it goes back, a download to check before it replaces the old one. A fixed name like `/tmp/report.txt` is the wrong place for it. Two runs of the script at once write the same file. And `/tmp` is a folder every user can write to, so another user can make `/tmp/report.txt` first, as a link to a file of yours, and your script writes over that file. **`mktemp`** makes a new file with a name no one has used, that only you can read and write, and prints its name:

```console runnable
$ mkdir -p ~/lab/scripting-in-depth/traps-and-cleanup; cd ~/lab/scripting-in-depth/traps-and-cleanup
$ t=$(mktemp); echo "$t"; ls -l "$t"
/tmp/tmp.AL4Kd9Sv5M
-rw------- 1 learner learner 0 Oct 28 17:21 /tmp/tmp.AL4Kd9Sv5M
$ d=$(mktemp -d); ls -ld "$d"
drwx------ 2 learner learner 4096 Oct 28 17:21 /tmp/tmp.SSC9SNm9hw
$ r=$(mktemp -t report.XXXXXX); echo "$r"
/tmp/report.6ZnSPV
$ n=$(mktemp notes.XXXXXX); echo "$n"
notes.LcSJYB
$ v=$(TMPDIR=/var/tmp mktemp); echo "$v"
/var/tmp/tmp.d8W4EEynmC
$ mktemp bad; echo "status $?"
mktemp: too few X's in template ‘bad’
status 1
```

- With no arguments, `mktemp` made `/tmp/tmp.` and ten random letters, with mode `-rw-------`: yours alone. Save the name in a variable, because nothing else will tell you what it was.
- `-d` makes a folder instead, `drwx------`. A script that needs several files makes one folder and puts them in it.
- A template names the file: its `X`s at the end become random letters. `-t` puts it in the temporary folder, `/tmp`, so the name says which script left it there.
- A template without `-t` is a path, here in the folder you are in.
- `mktemp` uses the folder in **`TMPDIR`** when it is set, and `/tmp` when it is not. `-p FOLDER` names one for a single call.
- A template needs at least three `X`s.

`mktemp -u` only prints a name, without making the file. Do not use it for a file you then create: between the two steps, someone else can make that name. Debian and Ubuntu also have an older command for this, which says what to use:

```console runnable
$ o=$(tempfile); echo "$o"
WARNING: tempfile is deprecated; consider using mktemp instead.
/tmp/file0dn2Bm
$ rm -rf -- "$t" "$d" "$r" "$n" "$v" "$o"
```

## A script that leaves its files behind

This script puts a file into capitals by way of a temporary file, and removes the file at the end:

```sh runnable
cat > upper.sh <<'EOF'
#!/bin/bash
# upper.sh FILE: FILE in capitals, by way of a temporary file
set -euo pipefail
tmp=$(mktemp -t upper.XXXXXX)
echo "working in $tmp" >&2
tr '[:lower:]' '[:upper:]' < "$1" > "$tmp"
cat "$tmp"
rm -f -- "$tmp"
EOF
chmod +x upper.sh
printf '%s\n' "first line" "second line" > notes.txt
```

```console runnable
$ ./upper.sh notes.txt
working in /tmp/upper.rncmwP
FIRST LINE
SECOND LINE
$ ./upper.sh nowhere.txt; echo "status $?"
working in /tmp/upper.vyILbd
./upper.sh: line 6: nowhere.txt: No such file or directory
status 1
$ ls /tmp/upper.*
/tmp/upper.vyILbd
```

With `notes.txt` it worked, and the last line removed the file. With `nowhere.txt`, the `<` failed, `set -e` ended the script, and the `rm` at the end never ran. The file it made is still in `/tmp`, and every failed run leaves one more. A failure, a Ctrl-C, or a second `exit` someone adds later in the script all skip that last line.

## Clean up on the way out: trap … EXIT

**`trap 'COMMANDS' EXIT`** has the shell run COMMANDS when the script ends, however it ends: at its last line, at an `exit`, or when `set -e` stops it. Set it on the line after the `mktemp`:

```sh runnable
cat > upper.sh <<'EOF'
#!/bin/bash
# upper.sh FILE: FILE in capitals, by way of a temporary file
set -euo pipefail
tmp=$(mktemp -t upper.XXXXXX)
trap 'rm -f -- "$tmp"' EXIT
echo "working in $tmp" >&2
tr '[:lower:]' '[:upper:]' < "$1" > "$tmp"
cat "$tmp"
EOF
rm -f /tmp/upper.*
```

```console runnable
$ ./upper.sh notes.txt
working in /tmp/upper.2g0c21
FIRST LINE
SECOND LINE
$ ./upper.sh nowhere.txt; echo "status $?"
working in /tmp/upper.QUHGE6
./upper.sh: line 7: nowhere.txt: No such file or directory
status 1
$ ls /tmp/upper.*
ls: cannot access '/tmp/upper.*': No such file or directory
```

The failed run still ended with status 1, and it left nothing behind. The `rm` at the end is gone too, because the trap does it.

The commands are in single quotes, so `$tmp` is expanded when the trap runs, not when it is set. With double quotes the name would be put in at the `trap` line, which works until the variable changes later, or the name has a space in it; ShellCheck warns of it as SC2064. An EXIT trap does not change the script's status, and can read it from `$?`:

```sh runnable
cat > bye.sh <<'EOF'
#!/bin/bash
# bye.sh [STATUS]: an EXIT trap, and the status it sees
trap 'echo "the EXIT trap ran, with status $?"' EXIT
echo "working"
exit "${1:-0}"
EOF
chmod +x bye.sh
```

```console runnable
$ ./bye.sh; echo "status $?"
working
the EXIT trap ran, with status 0
status 0
$ ./bye.sh 3; echo "status $?"
working
the EXIT trap ran, with status 3
status 3
$ bash -c "trap 'echo one' EXIT; trap 'echo two' EXIT; trap -p"
trap -- 'echo two' EXIT
two
```

Each signal has one trap. A second `trap … EXIT` replaces the first, as `trap -p`, which prints the traps that are set, shows: only `echo two` ran. A script with more than one thing to clean up puts them all in a function, `cleanup() { rm -rf -- "$work"; kill "$pid"; }`, and sets `trap cleanup EXIT` once. `trap - EXIT` removes a trap.

## Ctrl-C and kill: INT and TERM

A process can be stopped from outside by a **signal**. Ctrl-C sends `INT` to every process of the command running in your terminal. `kill PID` sends `TERM`, and so do `timeout` and a system that is shutting down. Here is a long job with a folder to clean up. Run it, and press Ctrl-C while it sleeps:

```sh runnable
cat > slow.sh <<'EOF'
#!/bin/bash
# slow.sh [SECONDS]: a long job, with a folder to clean up
set -euo pipefail
work=$(mktemp -d -t slow.XXXXXX)
trap 'rm -rf -- "$work"; echo "removed $work"' EXIT
echo "working in $work"
sleep "${1:-30}"
echo "done"
EOF
chmod +x slow.sh
```

```console runnable
$ ./slow.sh
working in /tmp/slow.SHmIhk
^Cremoved /tmp/slow.SHmIhk
$ echo "status $?"
status 130
$ timeout 1 ./slow.sh; echo "status $?"
working in /tmp/slow.j4SzQV
removed /tmp/slow.j4SzQV
status 124
```

`^C` is the terminal showing the Ctrl-C. The `INT` ended `sleep` and the script, and Bash ran the EXIT trap on the way out, so the folder went. The status, 130, is 128 + 2, the number of `INT`. The `echo` is on a line of its own because Ctrl-C stops the whole command line in your terminal: an `; echo "status $?"` after `./slow.sh` would not have run. `timeout` sent `TERM`, and the trap ran again; 124 is `timeout`'s own status. Bash runs the EXIT trap when `INT`, `TERM` or `HUP` end a script. `sh`, which is dash, does not, as the last lesson of this module shows. Nothing runs after `KILL`, which cannot be caught.

To do more than end, trap the signals themselves. A handler for `INT` or `TERM` should end with an `exit`, and with the status the signal would have given, so the caller can still tell what happened:

```sh runnable
cat > slow2.sh <<'EOF'
#!/bin/bash
# slow2.sh [SECONDS]: slow.sh, with a word for INT and TERM
set -euo pipefail
work=$(mktemp -d -t slow.XXXXXX)
trap 'rm -rf -- "$work"; echo "removed $work"' EXIT
trap 'echo "slow2.sh: stopped by INT" >&2; exit 130' INT
trap 'echo "slow2.sh: stopped by TERM" >&2; exit 143' TERM
echo "working in $work"
sleep "${1:-30}"
echo "done"
EOF
chmod +x slow2.sh
```

```console runnable
$ timeout --preserve-status 1 ./slow2.sh; echo "status $?"
working in /tmp/slow.9Ed7Ec
Terminated                 sleep "${1:-30}"
slow2.sh: stopped by TERM
removed /tmp/slow.9Ed7Ec
status 143
```

`timeout` sent `TERM` to the script and to its `sleep`. Bash printed `Terminated` for the `sleep`, ran the `TERM` trap, whose `exit 143` ran the EXIT trap, and `--preserve-status` passed the 143 on. A handler without an `exit` is a different thing: the script goes on with the next line, as if the signal had only ended the command it was waiting for:

```sh runnable
cat > goon.sh <<'EOF'
#!/bin/bash
# goon.sh: an INT trap that does not exit
trap 'echo "got INT, going on"' INT
sleep 30
echo "done, status $?"
EOF
chmod +x goon.sh
```

```console runnable
$ ./goon.sh; echo "status $?"
^Cgot INT, going on
done, status 130
status 0
```

Ctrl-C ended the `sleep`, with status 130, and then the script went on, printed `done` and ended with 0. That is right for a script that must not be stopped half way through, and wrong almost everywhere else. With `set -e`, that 130 from the `sleep` would have ended the script after the trap, but only because the signal came while a command was running: one that comes between two commands leaves nothing to fail, so write the `exit`. `trap '' INT` ignores the signal altogether, and the commands the script runs ignore it too.

## A trap waits for the command in the foreground

Ctrl-C and `timeout` signal every process of the command, so the `sleep` ends at once and the trap runs. `kill PID` signals only that one process, the script's Bash, and Bash runs a trap only when the command it is waiting for has ended:

```console runnable
$ bash -c './slow2.sh 5 & sleep 1; kill $!; wait $!; echo "status $? after ${SECONDS}s"'
working in /tmp/slow.sIYtAT
slow2.sh: stopped by TERM
removed /tmp/slow.sIYtAT
status 143 after 5s
```

The `TERM` came after one second, and the trap ran after five, when the `sleep` was done. With a `sleep 3600`, or a download, the script would ignore `kill` for an hour. The way round it is to run the long command in the background and **`wait`** for it, because `wait` returns as soon as a trapped signal comes. The trap then ends the command too:

```sh runnable
cat > slow3.sh <<'EOF'
#!/bin/bash
# slow3.sh [SECONDS]: a TERM trap that runs at once
set -euo pipefail
pid=
trap '[ -z "$pid" ] || kill "$pid" 2>/dev/null; echo "slow3.sh: stopped by TERM" >&2; exit 143' TERM
echo "sleeping"
sleep "${1:-30}" &
pid=$!
wait "$pid"
echo "done"
EOF
chmod +x slow3.sh
```

```console runnable
$ bash -c './slow3.sh 5 & sleep 1; kill $!; wait $!; echo "status $? after ${SECONDS}s"'
sleeping
slow3.sh: stopped by TERM
status 143 after 1s
```

`$!` is the process ID of the last command started with `&`. This time the trap ran at one second, and its `kill` ended the `sleep`, so nothing was left running.

## Name the line that failed: trap … ERR

`set -e` stops a script at a failure, and the failed command's own message says what went wrong, but not where. An **`ERR` trap** runs whenever a command fails in a place where `-e` would stop the script, so not in an `if` test or on the left of `||`, and three variables tell it about the failure: **`LINENO`**, the line number, **`BASH_COMMAND`**, the command as it is written in the script, and `$?`, its status:

```sh runnable
cat > steps.sh <<'EOF'
#!/bin/bash
# steps.sh [FILE]: an ERR trap that names the line that failed
set -euo pipefail
trap 'echo "${0##*/}: line $LINENO: $BASH_COMMAND failed with status $?" >&2' ERR
prepare() {
  mkdir -p out
  cp nowhere.txt out/
}
echo "step 1"
ls "${1:-/etc/hostname}" > /dev/null
echo "step 2"
prepare
echo "step 3"
EOF
chmod +x steps.sh
```

```console runnable
$ ./steps.sh /nowhere; echo "status $?"
step 1
ls: cannot access '/nowhere': No such file or directory
steps.sh: line 10: ls "${1:-/etc/hostname}" > /dev/null failed with status 2
status 2
$ ./steps.sh; echo "status $?"
step 1
step 2
cp: cannot stat 'nowhere.txt': No such file or directory
status 1
$ bash -E ./steps.sh; echo "status $?"
step 1
step 2
cp: cannot stat 'nowhere.txt': No such file or directory
steps.sh: line 7: cp nowhere.txt out/ failed with status 1
status 1
```

- With `/nowhere`, the `ls` on line 10 failed, and the trap said so, with the command as written, `"${1:-/etc/hostname}"` and the redirection with it, and `ls`'s status, 2.
- With no argument the `ls` worked, and the `cp` in `prepare` failed. The trap said nothing: an `ERR` trap is not used inside functions.
- **`set -E`**, long name `set -o errtrace`, makes functions use it. Given to `bash` as `-E`, it named line 7 and the `cp`. In a script, write `set -Eeuo pipefail`.
- The status is the same with the trap and without it: the trap only reports.

For a failed pipe, `BASH_COMMAND` names the last command of the pipe, though another one failed:

```sh runnable
cat > pipe.sh <<'EOF'
#!/bin/bash
# pipe.sh: an ERR trap and a failed pipe
set -Eeuo pipefail
trap 'echo "${0##*/}: line $LINENO: $BASH_COMMAND failed with status $?" >&2' ERR
grep ERROR /nowhere.log | sort
EOF
chmod +x pipe.sh
```

```console runnable
$ ./pipe.sh; echo "status $?"
grep: /nowhere.log: No such file or directory
pipe.sh: line 5: sort failed with status 2
status 2
```

`grep` failed, and the trap blamed `sort`, with `grep`'s status. The line number is right, and the command's own message, above it, says which one it was.

Put together, the top of a script that cleans up after itself and says where it failed looks like this:

```sh
#!/bin/bash
set -Eeuo pipefail
trap 'echo "${0##*/}: line $LINENO: $BASH_COMMAND failed with status $?" >&2' ERR
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
```

```quiz
id: tc-quotes
question: "Why is it  trap 'rm -f -- \"$tmp\"' EXIT , in single quotes?"
options:
  - "trap only takes its commands in single quotes"
  - text: "So $tmp is expanded when the trap runs, not when it is set"
    correct: true
  - "So the trap also runs after KILL"
  - "So rm does not ask before it removes the file"
explanation: "In single quotes the shell keeps $tmp as it is, and expands it when the trap runs. Double quotes work too, but they put in the value the variable had at the trap line."
```

```quiz
id: tc-replace
question: "A script sets  trap 'rm -f a.tmp' EXIT , and later  trap 'rm -f b.tmp' EXIT . What runs when it ends?"
options:
  - "rm -f a.tmp, then rm -f b.tmp"
  - "rm -f b.tmp, then rm -f a.tmp"
  - text: "Only rm -f b.tmp"
    correct: true
  - "Only rm -f a.tmp"
explanation: "Each signal has one trap, and the second trap … EXIT replaced the first. Put both removals in one cleanup function, and trap that."
```

```quiz
id: tc-goon
question: "A script has  trap 'echo stopped' INT , and is running  sleep 30 . You press Ctrl-C. What happens?"
options:
  - "The script ends with status 130, after printing stopped"
  - text: "The sleep ends, stopped is printed, and the script goes on with its next line"
    correct: true
  - "Nothing: the INT is ignored, and the sleep goes on"
  - "The script ends with status 0, after printing stopped"
explanation: "The INT ends the sleep, and the handler runs. A handler without exit lets the script go on. To stop, end it with exit 130."
```

```quiz
id: tc-wait
question: "A script with a TERM trap is in a plain  sleep 600 . You run  kill  on the script's process ID only. When does the trap run?"
options:
  - "At once"
  - text: "When the sleep has ended, after up to ten minutes"
    correct: true
  - "Never, because the sleep was not signalled"
  - "When the next kill comes"
explanation: "Bash runs a trap when the command in the foreground has ended. Run the long command with & and wait for it, and wait returns at the signal."
```

```quiz
id: tc-errtrace
question: "A script's ERR trap reports failures in the script's own lines, but not in its functions. What does it need?"
options:
  - "set -e"
  - text: "set -E"
    correct: true
  - "set -u"
  - "shopt -s inherit_errexit"
explanation: "set -E, errtrace, makes functions, command substitutions and subshells use the ERR trap. Without it they run with no ERR trap at all."
```

```mistakes
- **A fixed name in `/tmp`.** Two runs share it, and another user can make it first. Use `mktemp`, and save the name it prints.
- **`mktemp -u`, then making the file.** Someone else can make that name in between. Let `mktemp` make it.
- **The `rm` at the end of the script.** A failure, Ctrl-C or an early `exit` skips it. Put it in a `trap … EXIT` right after the `mktemp`.
- **A trap in double quotes.** The variables are put in at the `trap` line. Use single quotes.
- **A second `trap … EXIT`.** It replaces the first. Use one `cleanup` function.
- **An `INT` or `TERM` handler without `exit`.** The script goes on after the signal. End it with `exit 130` or `exit 143`.
- **Expecting a trap during a long command.** `kill` on the script waits until the command ends. Run it with `&` and `wait`.
- **An `ERR` trap without `set -E`.** Failures inside functions are not reported. Write `set -Eeuo pipefail`.
- **Counting on an EXIT trap in an `sh` script for `TERM`.** dash does not run it then. Trap `INT` and `TERM` too, with an `exit`.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/scripting-in-depth/traps-and-cleanup`.

```task
id: tc-dedupe
title: Edit a file in place, and leave nothing behind
goal: |
  Write `~/lab/scripting-in-depth/traps-and-cleanup/dedupe.sh`, an executable Bash script with the line `set -euo pipefail` near the top. `dedupe.sh FILE` removes the repeated lines from FILE in place: it keeps the first of each line, in the order they came.

  - It writes the result to a temporary file made with `mktemp`, and then puts it back into FILE. FILE keeps its permissions.
  - The temporary file is gone when the script ends: when it worked, when it failed, and when `timeout` or Ctrl-C stopped it.
  - A FILE that cannot be read: it ends with a status other than 0, and FILE is not changed.

  For the checks, `fake/mktemp` in that folder runs the real `mktemp` and notes each name it made in `fake/calls.txt`.
setup: |
  mkdir -p /home/learner/lab/scripting-in-depth/traps-and-cleanup
  cd /home/learner/lab/scripting-in-depth/traps-and-cleanup && rm -rf dedupe.sh fake locked.txt wait.fifo && mkdir fake && printf '%s\n' '#!/bin/sh' '# fake/mktemp: the real mktemp, noting each name it made in calls.txt beside it' 'p=$(/usr/bin/mktemp "$@") || exit' 'echo "$p" >> "$(dirname "$0")/calls.txt"' 'echo "$p"' > fake/mktemp && chmod 755 fake/mktemp && echo "secret" > locked.txt && chmod 000 locked.txt && mkfifo wait.fifo
hints:
  - '`awk ''!seen[$0]++'' FILE` prints each line the first time it is seen, in order.'
  - '`tmp=$(mktemp)`, then `trap ''rm -f -- "$tmp"'' EXIT` on the next line, then `awk … > "$tmp"`.'
  - '`mv "$tmp" FILE` would give FILE the temporary file''s mode, `600`. `cat "$tmp" > FILE` writes into FILE, and keeps its mode.'
checks:
  - name: the repeated lines go, the order and the permissions stay
    run: |-
      cd /home/learner/lab/scripting-in-depth/traps-and-cleanup && printf '%s\n' b a b "c d" a "c d" e > list.txt && chmod 640 list.txt && ./dedupe.sh list.txt; echo "status $?"; cat list.txt; stat -c %a list.txt
    expect: |
      status 0
      b
      a
      c d
      e
      640
  - name: a file that cannot be read fails, and is not changed
    run: |-
      cd /home/learner/lab/scripting-in-depth/traps-and-cleanup && chmod 000 locked.txt && ./dedupe.sh locked.txt 2>/dev/null; [ $? -ne 0 ] && echo "it failed"; chmod 600 locked.txt && cat locked.txt; chmod 000 locked.txt
    expect: |
      it failed
      secret
  - name: every temporary file it made is gone, when it worked, failed or was stopped
    run: |-
      cd /home/learner/lab/scripting-in-depth/traps-and-cleanup && rm -f fake/calls.txt && printf '%s\n' x y x > two.txt && PATH=$PWD/fake:$PATH ./dedupe.sh two.txt; PATH=$PWD/fake:$PATH ./dedupe.sh locked.txt 2>/dev/null; PATH=$PWD/fake:$PATH timeout 1 ./dedupe.sh wait.fifo; [ -s fake/calls.txt ] && echo "mktemp made its files"; while read -r p; do [ -e "$p" ] && echo "left behind: $p"; done < fake/calls.txt; echo "checked"
    expect: |
      mktemp made its files
      checked
  - name: it has the line set -euo pipefail
    run: cd /home/learner/lab/scripting-in-depth/traps-and-cleanup && grep -cx 'set -euo pipefail' dedupe.sh
    expect: "1"
solution: |
  cd ~/lab/scripting-in-depth/traps-and-cleanup
  cat > dedupe.sh <<'EOF'
  #!/bin/bash
  # dedupe.sh FILE: remove FILE's repeated lines in place, keeping the first of each
  set -euo pipefail
  tmp=$(mktemp)
  trap 'rm -f -- "$tmp"' EXIT
  awk '!seen[$0]++' "$1" > "$tmp"
  cat "$tmp" > "$1"
  EOF
  chmod +x dedupe.sh
```

```task
id: tc-countdown
title: Stop with the right word and status
goal: |
  Write `~/lab/scripting-in-depth/traps-and-cleanup/countdown.sh`, an executable Bash script. `countdown.sh N` prints N, N−1 and so on down to 1, one a second, and then `liftoff`.

  - Stopped by `INT`, as Ctrl-C sends: it prints `countdown.sh: stopped at K` on standard error, where K is the last number it printed, and ends with status 130.
  - Stopped by `TERM`: the same message, and status 143.
  - With no N, or an N that is not a whole number above 0: `usage: countdown.sh N` on standard error, and status 2.
setup: |
  mkdir -p /home/learner/lab/scripting-in-depth/traps-and-cleanup
  cd /home/learner/lab/scripting-in-depth/traps-and-cleanup && rm -f countdown.sh out.txt err.txt
hints:
  - 'Print with `echo "$n"`, then `sleep 1`, then `n=$(( n - 1 ))`, while `(( n > 0 ))`.'
  - '`trap ''echo "countdown.sh: stopped at $n" >&2; exit 130'' INT`, and one like it for `TERM`.'
  - 'Check N with `[[ ${1:-} =~ ^[0-9]+$ ]]` and `(( $1 > 0 ))` before the loop.'
checks:
  - name: it counts down to liftoff
    run: cd /home/learner/lab/scripting-in-depth/traps-and-cleanup && ./countdown.sh 2; echo "status $?"
    expect: |
      2
      1
      liftoff
      status 0
  - name: INT and TERM stop it with the message and their own status
    run: |-
      cd /home/learner/lab/scripting-in-depth/traps-and-cleanup && { timeout --preserve-status -s INT 1.5 ./countdown.sh 5 2>&1; echo "status $?"; } | tail -n 2 | sed 's/at [0-9][0-9]*$/at K/'; { timeout --preserve-status 1.5 ./countdown.sh 5 2>&1; echo "status $?"; } | tail -n 2 | sed 's/at [0-9][0-9]*$/at K/'
    expect: |
      countdown.sh: stopped at K
      status 130
      countdown.sh: stopped at K
      status 143
  - name: the message is on standard error, and K is the last number printed
    run: |-
      cd /home/learner/lab/scripting-in-depth/traps-and-cleanup && timeout --preserve-status -s INT 2.5 ./countdown.sh 9 > out.txt 2> err.txt; echo "status $?"; tail -n 1 out.txt | grep -c stopped; [ "countdown.sh: stopped at $(tail -n 1 out.txt)" = "$(cat err.txt)" ] && echo "the message names the last number"
    expect: |
      status 130
      0
      the message names the last number
  - name: a wrong N gets the usage on standard error, and status 2
    run: |-
      cd /home/learner/lab/scripting-in-depth/traps-and-cleanup && for args in "" "0" "x" "-3" "2.5"; do timeout 5 ./countdown.sh $args 2>&1 >/dev/null; echo "[$args] status $?"; done
    expect: |
      usage: countdown.sh N
      [] status 2
      usage: countdown.sh N
      [0] status 2
      usage: countdown.sh N
      [x] status 2
      usage: countdown.sh N
      [-3] status 2
      usage: countdown.sh N
      [2.5] status 2
solution: |
  cd ~/lab/scripting-in-depth/traps-and-cleanup
  cat > countdown.sh <<'EOF'
  #!/bin/bash
  # countdown.sh N: count down from N to 1, a second apart, then liftoff
  set -euo pipefail
  if ! [[ ${1:-} =~ ^[0-9]+$ ]] || (( $1 == 0 )); then
    echo "usage: countdown.sh N" >&2
    exit 2
  fi
  n=$1
  trap 'echo "countdown.sh: stopped at $n" >&2; exit 130' INT
  trap 'echo "countdown.sh: stopped at $n" >&2; exit 143' TERM
  while (( n > 0 )); do
    echo "$n"
    sleep 1
    n=$(( n - 1 ))
  done
  echo "liftoff"
  EOF
  chmod +x countdown.sh
```

```task
id: tc-errline
title: Say where the script failed
goal: |
  `~/lab/scripting-in-depth/traps-and-cleanup/deploy.sh DIR` copies the folder `site` from the folder it is run in to DIR. When one of its commands fails, it stops, and only that command's own message says what went wrong. Add an `ERR` trap to it.

  - For a failure anywhere in it, in its functions too, it prints `deploy.sh: line N: COMMAND failed with status S` on standard error: N is the line in `deploy.sh`, COMMAND the command as it is written there, and S its status.
  - It still stops at the failure, with that status, and prints nothing more.
  - When it works, it prints `deployed to DIR`, and nothing on standard error.
setup: |
  mkdir -p /home/learner/lab/scripting-in-depth/traps-and-cleanup
  cd /home/learner/lab/scripting-in-depth/traps-and-cleanup && rm -rf deploy.sh site broken out plain.txt && mkdir -p site broken/site && echo "<h1>hi</h1>" > site/index.html && echo "h1 { color: teal }" > site/style.css && cp site/style.css broken/site/ && echo "a file" > plain.txt
  printf '%s\n' '#!/bin/bash' '# deploy.sh DIR: copy the folder site, from the folder this runs in, to DIR' 'set -euo pipefail' 'check() {' '  [ -d site ]' '  ls site/index.html > /dev/null' '}' 'copy() {' '  mkdir -p -- "$1"' '  cp -r site/. "$1"' '}' 'check' 'copy "$1"' 'echo "deployed to $1"' > deploy.sh && chmod 755 deploy.sh
hints:
  - 'In the trap, `$LINENO` is the line that failed, `$BASH_COMMAND` the command, and `$?` its status, if nothing runs before it reads them.'
  - 'Write `${0##*/}` for the name, so it says `deploy.sh` however the script was run.'
  - 'Without `set -E` the trap is not used inside `check` and `copy`. Make the `set` line `set -Eeuo pipefail`.'
checks:
  - name: when it works, only the deployed line
    run: cd /home/learner/lab/scripting-in-depth/traps-and-cleanup && rm -rf out && ./deploy.sh out 2>&1; echo "status $?"; ls out
    expect: |
      deployed to out
      status 0
      index.html
      style.css
  - name: a failed mkdir in copy is reported with its line, and the status stays 1
    run: |-
      cd /home/learner/lab/scripting-in-depth/traps-and-cleanup && ./deploy.sh plain.txt 2>/dev/null; echo "status $?"; msg=$(./deploy.sh plain.txt 2>&1 >/dev/null | grep "^deploy.sh: "); echo "$msg" | sed "s/line [0-9]*:/line N:/"; n=$(echo "$msg" | sed -n "s/^deploy.sh: line \([0-9][0-9]*\):.*/\1/p"); sed -n "${n:-0}p" deploy.sh | sed "s/^ *//"
    expect: |
      status 1
      deploy.sh: line N: mkdir -p -- "$1" failed with status 1
      mkdir -p -- "$1"
  - name: a failed ls in check is reported with its own status, 2, from any folder
    run: |-
      cd /home/learner/lab/scripting-in-depth/traps-and-cleanup/broken && ../deploy.sh out 2>/dev/null; echo "status $?"; msg=$(../deploy.sh out 2>&1 >/dev/null | grep "^deploy.sh: "); echo "$msg" | sed "s/line [0-9]*:/line N:/"; n=$(echo "$msg" | sed -n "s/^deploy.sh: line \([0-9][0-9]*\):.*/\1/p"); sed -n "${n:-0}p" ../deploy.sh | sed "s/^ *//"
    expect: |
      status 2
      deploy.sh: line N: ls site/index.html > /dev/null failed with status 2
      ls site/index.html > /dev/null
  - name: a missing site folder is reported on its line
    run: |-
      mkdir -p /tmp/tc-empty && cd /tmp/tc-empty && msg=$(/home/learner/lab/scripting-in-depth/traps-and-cleanup/deploy.sh out 2>&1 >/dev/null | grep "^deploy.sh: "); echo "$msg" | sed "s/line [0-9]*:/line N:/"; n=$(echo "$msg" | sed -n "s/^deploy.sh: line \([0-9][0-9]*\):.*/\1/p"); sed -n "${n:-0}p" /home/learner/lab/scripting-in-depth/traps-and-cleanup/deploy.sh | sed "s/^ *//"; cd / && rmdir /tmp/tc-empty
    expect: |
      deploy.sh: line N: [ -d site ] failed with status 1
      [ -d site ]
solution: |
  cd ~/lab/scripting-in-depth/traps-and-cleanup
  cat > deploy.sh <<'EOF'
  #!/bin/bash
  # deploy.sh DIR: copy the folder site, from the folder this runs in, to DIR
  set -Eeuo pipefail
  trap 'echo "${0##*/}: line $LINENO: $BASH_COMMAND failed with status $?" >&2' ERR
  check() {
    [ -d site ]
    ls site/index.html > /dev/null
  }
  copy() {
    mkdir -p -- "$1"
    cp -r site/. "$1"
  }
  check
  copy "$1"
  echo "deployed to $1"
  EOF
```
