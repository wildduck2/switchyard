---
id: debugging-and-shellcheck
title: Debugging and ShellCheck
summary: "When a script does the wrong thing, find out what it really ran. Check its grammar with bash -n, watch every command with its values filled in with bash -x, trace only part of it with set -x, and make the trace say where each line came from with PS4. Send the trace to a file of its own, and see a value exactly with declare -p. Then let ShellCheck find the bugs that a trace would only show you one run at a time, choose what it reports, and have it write some of the fixes."
minutes: 45
objectives:
  - Check a script's grammar with `bash -n`, and trace it with `bash -x` and `set -x`, reading the `+` lines
  - Make the trace show the file, line and function with `PS4`, and send it to a file with `BASH_XTRACEFD`
  - Run `shellcheck`, read and act on its findings, choose what it reports, and know what it cannot find
sources:
  - title: "Bash Reference Manual: The Set Builtin"
    url: https://www.gnu.org/software/bash/manual/html_node/The-Set-Builtin.html
  - title: "Bash Reference Manual: Bash Variables (PS4, BASH_XTRACEFD)"
    url: https://www.gnu.org/software/bash/manual/html_node/Bash-Variables.html
  - title: "shellcheck(1)"
    url: https://manpages.ubuntu.com/manpages/noble/man1/shellcheck.1.html
resources:
  - title: "ShellCheck wiki: the checks"
    url: https://www.shellcheck.net/wiki/
    kind: reference
    note: "A page for every SC code, with the problem, the fix, and the rare cases where the warning is wrong."
  - title: "BashFAQ 112: What are the advantages and disadvantages of using set -x?"
    url: https://mywiki.wooledge.org/BashFAQ/112
    kind: article
    note: "Tracing in practice: PS4, sending the trace to a file, and turning it on for part of a script."
---

## Check the grammar first: bash -n

Bash reads a script a command at a time and runs each one as it goes. A mistake in the grammar, such as an `if` without its `fi`, is found only when Bash gets to it, and every line before it has already run:

```console runnable
$ mkdir -p ~/lab/scripting-in-depth/debugging-and-shellcheck; cd ~/lab/scripting-in-depth/debugging-and-shellcheck
```

```sh runnable
cat > broken.sh <<'EOF'
#!/bin/bash
# broken.sh FILE...: say which arguments are files
echo "checking $# arguments"
for f in "$@"; do
  if [ -f "$f" ]; then
    echo "file $f"
  else
    echo "not a file $f"
done
EOF
chmod +x broken.sh
```

```console runnable
$ ./broken.sh broken.sh
checking 1 arguments
./broken.sh: line 9: syntax error near unexpected token `done'
./broken.sh: line 9: `done'
$ bash -n broken.sh; echo "status $?"
broken.sh: line 9: syntax error near unexpected token `done'
broken.sh: line 9: `done'
status 2
```

The first run printed its first line, and then stopped at the `done` on line 9, where Bash was still waiting for a `fi`. **`bash -n`**, long name `set -o noexec`, reads the whole script and runs none of it: it gave the same error, without the `checking` line, and status 2. Run it after every edit to a script that does something you cannot take back. It checks the grammar only. A mistake inside an expression is found when the line runs:

```sh runnable
cat > calc.sh <<'EOF'
#!/bin/bash
# calc.sh: an arithmetic mistake, found only when the line runs
echo "start"
echo "$(( 1 + ))"
EOF
chmod +x calc.sh
```

```console runnable
$ bash -n calc.sh; echo "status $?"
status 0
$ ./calc.sh; echo "status $?"
start
./calc.sh: line 4: 1 + : arithmetic syntax error: operand expected (error token is "+ ")
status 1
```

`bash -n` passed it with status 0, and the run printed `start` before it found the mistake on line 4.

## Trace a script: bash -x

A script whose grammar is fine can still do the wrong thing, and the question is always the same: what did it really run, with which values? **`bash -x`**, long name `set -o xtrace`, prints each command before it runs it, after the shell has filled in its variables, substitutions and globs:

```sh runnable
cat > sizes.sh <<'EOF'
#!/bin/bash
# sizes.sh FILE...: each FILE's size in bytes, and the total
set -euo pipefail
total=0
for f in "$@"; do
  size=$(wc -c < "$f")
  total=$(( total + size ))
  printf '%6d %s\n' "$size" "$f"
done
echo "total: $total"
EOF
chmod +x sizes.sh
printf 'abc\n' > a.txt
printf 'hello\n' > 'b c.txt'
```

```console runnable
$ bash -x sizes.sh a.txt "b c.txt"
+ set -euo pipefail
+ total=0
+ for f in "$@"
++ wc -c
+ size=4
+ total=4
+ printf '%6d %s\n' 4 a.txt
     4 a.txt
+ for f in "$@"
++ wc -c
+ size=6
+ total=10
+ printf '%6d %s\n' 6 'b c.txt'
     6 b c.txt
+ echo 'total: 10'
total: 10
```

- Each `+` line is one command, as it was run. `size=4` and `total=4` show the values, where the script only says `$(wc -c < "$f")` and `$(( total + size ))`.
- The words are quoted where a word needs it: `'b c.txt'` is one argument with a space in it, and `'%6d %s\n'` is the format as `printf` got it. A word that split in two would show as two words.
- `++` is one level deeper: the `wc -c` ran inside the `$( )`. A redirection like `< "$f"` is not shown.
- `for f in "$@"` is shown once for each time round the loop. Compound commands, `if`, `while` and `case`, show their tests.
- The trace goes to standard error, so `2>/dev/null` hides it, and `2> trace.txt` saves it, with the script's own errors.

```console runnable
$ bash -x sizes.sh a.txt 2> trace.txt; wc -l < trace.txt
     4 a.txt
total: 4
8
```

`bash -x script.sh` traces the script without changing it. That works for `./script.sh` too, as long as you run it through `bash`.

## Trace one part: set -x and set +x

In a long script, the trace of the whole script is more than you want. `set -x` turns tracing on from that line, and `set +x` turns it off:

```sh runnable
cat > part.sh <<'EOF'
#!/bin/bash
# part.sh [NAME]: trace only the loop
set -euo pipefail
name=${1:-world}
set -x
for i in 1 2; do
  echo "hello $name $i"
done
set +x
echo "done"
EOF
chmod +x part.sh
```

```console runnable
$ ./part.sh ana
+ for i in 1 2
+ echo 'hello ana 1'
hello ana 1
+ for i in 1 2
+ echo 'hello ana 2'
hello ana 2
+ set +x
done
```

Only the loop was traced. `set +x` is traced too, as the last `+` line, because it is the command that turns tracing off. `set -v`, `verbose`, is the other option for this: it prints each line as Bash reads it, before any expansion, which shows the source, not the values.

## A better PS4

The `+` comes from the variable **`PS4`**, the prompt for the trace. Like the prompt in your terminal, it is expanded every time it is printed, so it can hold the line number, the file and the function:

```console runnable
$ PS4='+ ${BASH_SOURCE##*/}:${LINENO}: ' bash -x sizes.sh a.txt
+ sizes.sh:3: set -euo pipefail
+ sizes.sh:4: total=0
+ sizes.sh:5: for f in "$@"
++ sizes.sh:6: wc -c
+ sizes.sh:6: size=4
+ sizes.sh:7: total=4
+ sizes.sh:8: printf '%6d %s\n' 4 a.txt
     4 a.txt
+ sizes.sh:10: echo 'total: 4'
total: 4
```

`BASH_SOURCE` is the file the line came from, here with its folder taken off, and `LINENO` the line. The first character of `PS4` is repeated for each level, so the `wc` line starts with `++`. The single quotes keep the `$` for later: with double quotes, `PS4` would hold the line number of the line that set it, every time. `FUNCNAME[0]` adds the function, for a line in one:

```sh runnable
cat > greet.sh <<'EOF'
#!/bin/bash
# greet.sh NAME...: greet each NAME, from a function
greet() {
  echo "hello, $1"
}
for name in "$@"; do
  greet "$name"
done
EOF
chmod +x greet.sh
```

```console runnable
$ PS4='+ ${BASH_SOURCE##*/}:${LINENO}: ${FUNCNAME[0]:+${FUNCNAME[0]}(): }' bash -x greet.sh ana bo
+ greet.sh:6: for name in "$@"
+ greet.sh:7: greet ana
+ greet.sh:4: greet(): echo 'hello, ana'
hello, ana
+ greet.sh:6: for name in "$@"
+ greet.sh:7: greet bo
+ greet.sh:4: greet(): echo 'hello, bo'
hello, bo
$ sudo PS4='+ ${LINENO}: ' bash -x greet.sh ana
+ for name in "$@"
+ greet ana
+ echo 'hello, ana'
hello, ana
```

`${FUNCNAME[0]:+…}` prints the function's name and `(): ` only inside a function, so the lines of the loop have none, and the `echo` has `greet(): `. The last command is a surprise: as root, Bash does not take `PS4` from the environment, so a stranger cannot make root's trace run commands, and the trace had plain `+`. For a script run with `sudo`, set `PS4` inside the script, before its `set -x`.

## The trace in a file of its own: BASH_XTRACEFD

The trace and the script's own error messages share standard error. **`BASH_XTRACEFD`** names another file descriptor for the trace, one the script has opened with `exec`, as in [[text-processing]]:

```sh runnable
cat > quiet-trace.sh <<'EOF'
#!/bin/bash
# quiet-trace.sh: the trace goes to trace.log, the rest where it always goes
exec 3> trace.log
BASH_XTRACEFD=3
PS4='+ ${LINENO}: '
set -x
echo "to standard output"
ls /nowhere
EOF
chmod +x quiet-trace.sh
```

```console runnable
$ ./quiet-trace.sh; echo "status $?"
to standard output
ls: cannot access '/nowhere': No such file or directory
status 2
$ cat trace.log
+ 7: echo 'to standard output'
+ 8: ls /nowhere
```

The script's output and the `ls` error went to the terminal as they always do, and the trace went to `trace.log`, with a line number on each line. `exec 3> trace.log` opened the file as descriptor 3 for the rest of the script, and `BASH_XTRACEFD=3` sent the trace there. A script can do this when a variable such as `TRACE` is set, and leave it off the rest of the time.

## See a value exactly: declare -p and printf %q

`echo "$x"` does not show what is in a variable when the trouble is a character you cannot see, such as a space at the end, a tab or the carriage return of a file from Windows. **`declare -p`** prints a variable the way you would write it, and **`printf %q`** quotes a value so every character shows:

```console runnable
$ x=$'abc\r'; y='a b  '
$ echo "[$x] [$y]"
] [a b  ]
$ declare -p x y
declare -- x=$'abc\r'
declare -- y="a b  "
$ printf '[%q]\n' "$x" "$y"
[$'abc\r']
[a\ b\ \ ]
```

The `echo` printed `abc`, and then the `\r` took the cursor back to the start of the line, so the rest wrote over the `[abc`: the line is wrong, and you cannot see why. `declare -p` showed `$'abc\r'` and the two spaces at the end of `y`, and `printf %q` showed the same, in a form you can paste back into the shell. `declare -p` also shows arrays whole, with their keys, as the arrays lesson did.

## ShellCheck: read its report

A trace shows what one run did. **ShellCheck** reads a script without running it, and finds the mistakes that would go wrong on another day, with other files: a variable without quotes, a `cd` that is not checked, a loop over the output of `ls`. It knows hundreds of them, each with a code:

```sh runnable
cat > bad.sh <<'EOF'
#!/bin/bash
# bad.sh FOLDER: list FOLDER's .txt files with their line counts
cd $1
for f in `ls *.txt`; do
  read -p "count $f? " answer
  echo $f: $(wc -l < $f)
done
EOF
```

```console runnable
$ shellcheck --version | head -n 2
ShellCheck - shell script analysis tool
version: 0.11.0
$ shellcheck bad.sh; echo "status $?"

In bad.sh line 3:
cd $1
^---^ SC2164 (warning): Use 'cd ... || exit' or 'cd ... || return' in case cd fails.
   ^-- SC2086 (info): Double quote to prevent globbing and word splitting.

Did you mean:
cd "$1" || exit


In bad.sh line 4:
for f in `ls *.txt`; do
         ^--------^ SC2045 (error): Iterating over ls output is fragile. Use globs.
         ^--------^ SC2006 (style): Use $(...) notation instead of legacy backticks `...`.
             ^-- SC2035 (info): Use ./*glob* or -- *glob* so names with dashes won't become options.

Did you mean:
for f in $(ls *.txt); do


In bad.sh line 5:
  read -p "count $f? " answer
  ^--^ SC2162 (info): read without -r will mangle backslashes.
                       ^----^ SC2034 (warning): answer appears unused. Verify use (or export if used externally).


In bad.sh line 6:
  echo $f: $(wc -l < $f)
       ^-- SC2086 (info): Double quote to prevent globbing and word splitting.
           ^-----------^ SC2046 (warning): Quote this to prevent word splitting.
                     ^-- SC2086 (info): Double quote to prevent globbing and word splitting.

Did you mean:
  echo "$f": $(wc -l < "$f")

For more information:
  https://www.shellcheck.net/wiki/SC2045 -- Iterating over ls output is fragi...
  https://www.shellcheck.net/wiki/SC2034 -- answer appears unused. Verify use...
  https://www.shellcheck.net/wiki/SC2046 -- Quote this to prevent word splitt...
status 1
```

For each line with findings, ShellCheck prints the line, a `^--^` under the part it means, the code, how serious it is, and what is wrong. Then, where it can, a **Did you mean** with the line fixed, and at the end links to the wiki pages of a few of the most serious codes. It ends with status 1 when it found something, and 0 when it did not. What it found here:

- **SC2164**: `cd $1` with nothing after it. If `cd` fails, the rest runs in the wrong folder, as the failing-safely lesson showed.
- **SC2086**: `$1` and `$f` without quotes split at spaces, and their `*` would be expanded. This is the code you will see most.
- **SC2045** and **SC2006**: a loop over `ls` output splits names at spaces, and the backticks are the old form of `$( )`. **SC2035**: a name that starts with `-` would be read as an option. All three are fixed by looping over the glob itself.
- **SC2162**: `read` without `-r` treats a backslash as an escape. **SC2034**: `answer` is set and never used.
- **SC2046**: the `$( )` without quotes splits, the same problem as SC2086.

The levels, from the most serious, are `error`, `warning`, `info` and `style`.

## Choose what ShellCheck reports

The full report is long. `-f gcc` gives one line for each finding, as `file:line:column: level: message [code]`, which editors and other tools read. `-S warning` shows only warnings and errors, and `-e` leaves codes out:

```console runnable
$ shellcheck -f gcc bad.sh
bad.sh:3:1: warning: Use 'cd ... || exit' or 'cd ... || return' in case cd fails. [SC2164]
bad.sh:3:4: note: Double quote to prevent globbing and word splitting. [SC2086]
bad.sh:4:10: error: Iterating over ls output is fragile. Use globs. [SC2045]
bad.sh:4:10: note: Use $(...) notation instead of legacy backticks `...`. [SC2006]
bad.sh:4:14: note: Use ./*glob* or -- *glob* so names with dashes won't become options. [SC2035]
bad.sh:5:3: note: read without -r will mangle backslashes. [SC2162]
bad.sh:5:24: warning: answer appears unused. Verify use (or export if used externally). [SC2034]
bad.sh:6:8: note: Double quote to prevent globbing and word splitting. [SC2086]
bad.sh:6:12: warning: Quote this to prevent word splitting. [SC2046]
bad.sh:6:22: note: Double quote to prevent globbing and word splitting. [SC2086]
$ shellcheck -S warning -f gcc bad.sh
bad.sh:3:1: warning: Use 'cd ... || exit' or 'cd ... || return' in case cd fails. [SC2164]
bad.sh:4:10: error: Iterating over ls output is fragile. Use globs. [SC2045]
bad.sh:5:24: warning: answer appears unused. Verify use (or export if used externally). [SC2034]
bad.sh:6:12: warning: Quote this to prevent word splitting. [SC2046]
$ shellcheck -e SC2086,SC2046 -S info -f gcc bad.sh | wc -l
5
```

The one-line format shows both `info` and `style` as `note`, so the `SC2006` line says `note`, though it is a style finding. There are ten findings, and four of them are warnings or errors. The last command left out the two quoting codes, four findings, and `-S info` left out the style finding, which leaves five. ShellCheck picks the rules for the shell named on the `#!` line: for `#!/bin/sh`, it also reports every Bash feature that `sh` does not have, as the next lesson shows. `-s bash` or `-s sh` chooses one for a file without a `#!` line.

Sometimes a finding is wrong for your line. A `$` in single quotes is often a mistake, so ShellCheck reports it, but in a message about a variable's name, it is the point:

```sh runnable
cat > tip.sh <<'EOF'
#!/bin/bash
# tip.sh: print a tip that names a variable
echo 'Write $HOME, not ~, inside double quotes'
EOF
cat > tip2.sh <<'EOF'
#!/bin/bash
# tip2.sh: the same tip, with ShellCheck told it is meant
# shellcheck disable=SC2016  # the $HOME is meant to be printed
echo 'Write $HOME, not ~, inside double quotes'
EOF
```

```console runnable
$ shellcheck -f gcc tip.sh; echo "status $?"
tip.sh:3:6: note: Expressions don't expand in single quotes, use double quotes for that. [SC2016]
status 1
$ shellcheck -f gcc tip2.sh; echo "status $?"
status 0
```

A `# shellcheck disable=CODE` comment on the line before a command turns that code off for that command, and before the first command, for the whole file. Write why after it, as the next reader will want to know. A **`.shellcheckrc`** file in the script's folder or a folder above it, or in your home, holds settings for every script under it: a line `disable=SC2016`, or `enable=all` for the optional checks, which `shellcheck --list-optional` lists. `--norc` ignores those files.

## Let ShellCheck write the fixes

For the findings that have a **Did you mean**, ShellCheck can write the change as a patch, with `-f diff`, and the `patch` command puts a patch into the file:

```console runnable
$ cp bad.sh fixed.sh
$ shellcheck -f diff fixed.sh
--- a/fixed.sh
+++ b/fixed.sh
@@ -1,7 +1,7 @@
 #!/bin/bash
 # bad.sh FOLDER: list FOLDER's .txt files with their line counts
-cd $1
-for f in `ls *.txt`; do
+cd "$1" || exit
+for f in $(ls *.txt); do
   read -p "count $f? " answer
-  echo $f: $(wc -l < $f)
+  echo "$f": $(wc -l < "$f")
 done
$ shellcheck -f diff fixed.sh | patch -p1
patching file fixed.sh
$ shellcheck -f gcc fixed.sh
fixed.sh:4:10: error: Iterating over ls output is fragile. Use globs. [SC2045]
fixed.sh:4:15: note: Use ./*glob* or -- *glob* so names with dashes won't become options. [SC2035]
fixed.sh:5:3: note: read without -r will mangle backslashes. [SC2162]
fixed.sh:5:24: warning: answer appears unused. Verify use (or export if used externally). [SC2034]
fixed.sh:6:14: warning: Quote this to prevent word splitting. [SC2046]
```

The patch quoted the variables and added `|| exit` after the `cd`, and replaced the backticks with `$( )`. `-p1` takes off the `a/` and `b/` in front of the names in the patch. What is left needs a person: a loop over `ls` cannot be patched into a loop over a glob, only you know whether `answer` should go, and the `-r` for `read` and the quotes around `$(wc …)` had no fix to offer. Written by hand, the script has no findings:

```sh runnable
cat > lines.sh <<'EOF'
#!/bin/bash
# lines.sh FOLDER: list FOLDER's .txt files with their line counts
set -euo pipefail
cd -- "$1"
for f in ./*.txt; do
  [ -e "$f" ] || continue
  printf '%s: %s\n' "${f#./}" "$(wc -l < "$f")"
done
EOF
chmod +x lines.sh
```

```console runnable
$ shellcheck lines.sh; echo "status $?"
status 0
$ ./lines.sh .
a.txt: 1
b c.txt: 1
trace.txt: 8
```

`trace.txt` is the trace saved earlier in this lesson. `./*.txt` is a glob, so the names arrive whole, spaces and all, and `b c.txt` stayed one name. The `./` keeps a name that starts with `-` from looking like an option. `[ -e "$f" ] || continue` skips the `./*.txt` that a folder with no `.txt` files leaves. Editors run ShellCheck as you type: in VS Code, the ShellCheck extension underlines each finding, with the code and the fix.

## What ShellCheck cannot see

ShellCheck knows the shell, not what your script is for. This script has no findings, and it is wrong:

```sh runnable
cat > backup-name.sh <<'EOF'
#!/bin/bash
# backup-name.sh FILE...: the name each FILE's backup gets
set -euo pipefail
for f in "$@"; do
  echo "$f -> ${f%%.*}.bak"
done
EOF
chmod +x backup-name.sh
```

```console runnable
$ shellcheck backup-name.sh; echo "status $?"
status 0
$ ./backup-name.sh notes.txt archive.tar.gz
notes.txt -> notes.bak
archive.tar.gz -> archive.bak
```

`archive.tar.gz` became `archive.bak`, where `archive.tar.bak` was meant: `%%` takes off the longest match of `.*`, from the first dot, and `%` the shortest, from the last. ShellCheck could not know which one you wanted, and a trace would show the name in the `echo`. Use both: ShellCheck for what the shell will do with your words, and a trace for what your script does with your data.

```quiz
id: ds-n
question: "What does  bash -n deploy.sh  do?"
options:
  - "Runs deploy.sh, and prints each command before it runs"
  - text: "Reads deploy.sh and reports grammar mistakes, without running any of it"
    correct: true
  - "Runs deploy.sh without reading ~/.bashrc"
  - "Reports every bug in deploy.sh, as ShellCheck would"
explanation: "-n is noexec: Bash reads the script and stops before running it. It finds an if without fi, but not a mistake inside an expression, or anything that only goes wrong when a command runs."
```

```quiz
id: ds-plus
question: "In a trace, a line starts with ++ . What does that mean?"
options:
  - "The command ran twice"
  - "The command failed"
  - text: "The command ran one level deeper, such as inside a $( )"
    correct: true
  - "The command came from a function"
explanation: "The first character of PS4 is repeated once for each level: + for the script's own commands, ++ for one inside a command substitution or subshell."
```

```quiz
id: ds-ps4
question: "Why is it  PS4='+ ${LINENO}: ' , with single quotes?"
options:
  - "PS4 is only read in single quotes"
  - text: "So ${LINENO} is expanded on every traced line, not once when PS4 is set"
    correct: true
  - "So the trace goes to standard error"
  - "So Bash takes PS4 from the environment when it runs as root"
explanation: "PS4 is expanded each time a trace line is printed. With double quotes, LINENO would be put in at the assignment, and every line would show the same number."
```

```quiz
id: ds-disable
question: "ShellCheck reports SC2016, \"Expressions don't expand in single quotes\", for  echo 'Set $PATH in ~/.profile' . What do you do?"
options:
  - "Change it to double quotes, as ShellCheck says"
  - text: "Keep it, with  # shellcheck disable=SC2016  and why on the line before"
    correct: true
  - "Run shellcheck with -S error from now on"
  - "Put the line in a .shellcheckrc file"
explanation: "Here the $PATH is meant to be printed as it is, so the finding is wrong for this line. A disable comment with a reason turns it off for that command only, and tells the next reader why."
```

```quiz
id: ds-logic
question: "Which of these mistakes can ShellCheck not find?"
options:
  - "rm $file , without quotes"
  - "cd \"$dir\"  with nothing to stop the script when it fails"
  - "for f in $(ls) "
  - text: "${f%%.*}  where  ${f%.*}  was meant"
    correct: true
explanation: "Both forms are correct shell, and only you know which part of the name you wanted. The other three are mistakes in any script, and ShellCheck reports them as SC2086, SC2164 and SC2045."
```

```mistakes
- **Running a script you have just edited, without `bash -n`.** A grammar mistake at line 40 is found after lines 1 to 39 have run.
- **Reading a trace for the redirections.** `bash -x` does not show `<` and `>`. Check the files they name another way.
- **`PS4` in double quotes.** The line number is put in once. Use single quotes.
- **Setting `PS4` on the command line before `sudo`.** Root does not take `PS4` from the environment. Set it in the script.
- **`echo` to look at a value.** Invisible characters stay invisible. Use `declare -p` or `printf '[%q]\n'`.
- **A trace on standard error, mixed with the errors.** Open a file with `exec 3> trace.log`, and set `BASH_XTRACEFD=3`.
- **Silencing ShellCheck to make it quiet.** Fix the finding. Disable a code only for a line where it is wrong, and say why.
- **`disable` in a `.shellcheckrc` for one line's sake.** It turns the code off for every script under that folder.
- **Taking a clean ShellCheck report as a working script.** It finds shell mistakes, not wrong logic. Test the script with real input.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/scripting-in-depth/debugging-and-shellcheck`.

```task
id: ds-ext
title: Find two bugs ShellCheck does not see
goal: |
  `~/lab/scripting-in-depth/debugging-and-shellcheck/ext.sh OLD NEW FILE...` should rename each FILE whose name ends in `.OLD` to end in `.NEW` instead, and print `FILE -> NEWNAME` for it. ShellCheck finds nothing in it, and it is wrong. Trace it with `bash -x` to see what it does, and fix it.

  - Only the end of the name changes: `my.list.txt` becomes `my.list.md`. Names with spaces work.
  - Each FILE that does not end in `.OLD` gets `ext.sh: skipping FILE` on standard error, and is left alone. Nothing else is skipped.
  - With fewer than three arguments: `usage: ext.sh OLD NEW FILE...` on standard error, and status 2.
  - ShellCheck still finds nothing in it.
setup: |
  mkdir -p /home/learner/lab/scripting-in-depth/debugging-and-shellcheck
  cd /home/learner/lab/scripting-in-depth/debugging-and-shellcheck && rm -rf ext.sh ext-files
  printf '%s\n' '#!/bin/bash' '# ext.sh OLD NEW FILE...: rename each FILE that ends in .OLD to end in .NEW' 'set -euo pipefail' 'old=$1 new=$2' 'for f in "$@"; do' '  if [[ $f == *."$old" ]]; then' '    mv -- "$f" "${f%%.*}.$new"' '    echo "$f -> ${f%%.*}.$new"' '  else' '    echo "ext.sh: skipping $f" >&2' '  fi' 'done' > ext.sh && chmod 755 ext.sh
hints:
  - 'Make a few files in a folder of their own, and run `bash -x ../ext.sh txt md notes.txt my.list.txt`. Look at what the loop goes round, and at the `mv` line.'
  - 'After `old=$1 new=$2`, `"$@"` still starts with OLD and NEW. `shift 2` takes them off.'
  - '`${f%%.*}` cuts from the first dot, `${f%.*}` from the last. Check `$#` before reading `$1` and `$2`.'
checks:
  - name: the right files are renamed, at the end of their names only
    run: |-
      cd /home/learner/lab/scripting-in-depth/debugging-and-shellcheck && rm -rf ext-files && mkdir ext-files && cd ext-files && touch notes.txt my.list.txt "a b.txt" keep.md && ../ext.sh txt md notes.txt my.list.txt "a b.txt" keep.md 2>/dev/null; echo "status $?"; ls
    expect: |
      notes.txt -> notes.md
      my.list.txt -> my.list.md
      a b.txt -> a b.md
      status 0
      a b.md
      keep.md
      my.list.md
      notes.md
  - name: only the FILEs that do not match are skipped, on standard error
    run: |-
      cd /home/learner/lab/scripting-in-depth/debugging-and-shellcheck && rm -rf ext-files && mkdir ext-files && cd ext-files && touch notes.txt keep.md && ../ext.sh txt md keep.md notes.txt 2>&1 >/dev/null; echo "status $?"; ls
    expect: |
      ext.sh: skipping keep.md
      status 0
      keep.md
      notes.md
  - name: fewer than three arguments get the usage on standard error, and status 2
    run: |-
      cd /home/learner/lab/scripting-in-depth/debugging-and-shellcheck && for args in "" "txt" "txt md"; do ./ext.sh $args 2>&1 >/dev/null; echo "[$args] status $?"; done
    expect: |
      usage: ext.sh OLD NEW FILE...
      [] status 2
      usage: ext.sh OLD NEW FILE...
      [txt] status 2
      usage: ext.sh OLD NEW FILE...
      [txt md] status 2
  - name: ShellCheck finds nothing in it
    run: cd /home/learner/lab/scripting-in-depth/debugging-and-shellcheck && shellcheck --norc ext.sh; echo "status $?"
    expect: status 0
solution: |
  cd ~/lab/scripting-in-depth/debugging-and-shellcheck
  cat > ext.sh <<'EOF'
  #!/bin/bash
  # ext.sh OLD NEW FILE...: rename each FILE that ends in .OLD to end in .NEW
  set -euo pipefail
  if [ $# -lt 3 ]; then
    echo "usage: ext.sh OLD NEW FILE..." >&2
    exit 2
  fi
  old=$1 new=$2
  shift 2
  for f in "$@"; do
    if [[ $f == *."$old" ]]; then
      mv -- "$f" "${f%.*}.$new"
      echo "$f -> ${f%.*}.$new"
    else
      echo "ext.sh: skipping $f" >&2
    fi
  done
  EOF
```

```task
id: ds-lint
title: Make a script pass ShellCheck
goal: |
  `~/lab/scripting-in-depth/debugging-and-shellcheck/stats.sh DIR` prints, for each `.log` file in DIR, `NAME: N`, the file's name and the number of its lines with `ERROR` in them. It works for simple names, and ShellCheck has a lot to say about it. Fix it, so that:

  - `shellcheck stats.sh` reports nothing, with no `# shellcheck disable` comments and no `.shellcheckrc`.
  - It works for any name: one with a space, and one that starts with `-`. Files that do not end in `.log` are left out.
  - A DIR with no `.log` files prints nothing, with status 0. A DIR that does not exist ends with status 1.
setup: |
  mkdir -p /home/learner/lab/scripting-in-depth/debugging-and-shellcheck
  cd /home/learner/lab/scripting-in-depth/debugging-and-shellcheck && rm -rf stats.sh logs empty && mkdir logs empty && printf '%s\n' 'ERROR disk' 'ok' 'ERROR net' > logs/app.log && printf '%s\n' 'ok' 'ERROR disk' > "logs/my app.log" && printf '%s\n' 'ok' > logs/-a.log && printf '%s\n' 'ERROR' > logs/notes.txt
  printf '%s\n' '#!/bin/bash' '# stats.sh DIR: the ERROR lines in each .log file in DIR' 'cd $1' 'for f in $(ls *.log); do' '  n=`grep -c ERROR $f`' '  echo $f: $n' 'done' > stats.sh && chmod 755 stats.sh
hints:
  - 'Run `shellcheck stats.sh` and read each finding; `shellcheck -f diff stats.sh | patch -p1` writes the ones it can.'
  - 'Loop over the glob, `for f in ./*.log`, not over `ls`. The `./` keeps `-a.log` from looking like an option, and `${f#./}` takes it off again for printing.'
  - '`[ -e "$f" ] || continue` skips the `./*.log` an empty folder leaves. `cd -- "$1" || exit` ends with `cd`''s status, 1.'
checks:
  - name: ShellCheck reports nothing, and is not told to keep quiet
    run: |-
      cd /home/learner/lab/scripting-in-depth/debugging-and-shellcheck && shellcheck --norc stats.sh; echo "status $?"; grep -c "shellcheck *disable" stats.sh
    expect: |
      status 0
      0
  - name: every .log file is counted, whatever its name
    run: cd /home/learner/lab/scripting-in-depth/debugging-and-shellcheck && ./stats.sh logs 2>&1; echo "status $?"
    expect: |
      -a.log: 0
      app.log: 2
      my app.log: 1
      status 0
  - name: a folder with no .log files, and one that does not exist
    run: |-
      cd /home/learner/lab/scripting-in-depth/debugging-and-shellcheck && ./stats.sh empty 2>&1; echo "status $?"; ./stats.sh nowhere 2>/dev/null; echo "status $?"
    expect: |
      status 0
      status 1
solution: |
  cd ~/lab/scripting-in-depth/debugging-and-shellcheck
  cat > stats.sh <<'EOF'
  #!/bin/bash
  # stats.sh DIR: the ERROR lines in each .log file in DIR
  cd -- "$1" || exit
  for f in ./*.log; do
    [ -e "$f" ] || continue
    n=$(grep -c ERROR -- "$f")
    echo "${f#./}: $n"
  done
  EOF
```

```task
id: ds-trace
title: A trace that goes to its own file
goal: |
  `~/lab/scripting-in-depth/debugging-and-shellcheck/job.sh NAME` greets NAME on standard output, and says `job done` on standard error. Give it a trace switch:

  - When the variable `TRACE` is `1`, it writes a trace of the commands it runs to `job.trace`, in the folder it is run from. Each line starts with `+ `, the line number in `job.sh` and `: `, as in `+ 12: echo 'hello, ana'` when that `echo` is on line 12.
  - Its standard output and standard error stay as they were, with no trace in them.
  - Without `TRACE=1` it writes no `job.trace`.
setup: |
  mkdir -p /home/learner/lab/scripting-in-depth/debugging-and-shellcheck
  cd /home/learner/lab/scripting-in-depth/debugging-and-shellcheck && rm -f job.sh job.trace
  printf '%s\n' '#!/bin/bash' '# job.sh NAME: a small job that greets NAME' 'set -euo pipefail' 'name=${1:-world}' 'greeting="hello, $name"' 'echo "$greeting"' 'echo "job done" >&2' > job.sh && chmod 755 job.sh
hints:
  - '`if [ "${TRACE:-}" = 1 ]; then … fi` near the top, before the lines you want traced.'
  - 'Inside it: `exec 3> job.trace`, `BASH_XTRACEFD=3`, `PS4=''+ ${LINENO}: ''` and `set -x`.'
  - 'Keep `PS4` in single quotes, or every line gets the same number.'
checks:
  - name: without TRACE, the same output and no trace file
    run: |-
      cd /home/learner/lab/scripting-in-depth/debugging-and-shellcheck && rm -f job.trace && ./job.sh ana 2>&1; echo "status $?"; [ -e job.trace ] && echo "a trace was written"; echo "checked"
    expect: |
      hello, ana
      job done
      status 0
      checked
  - name: with TRACE=1, the same output, and the trace is not in it
    run: cd /home/learner/lab/scripting-in-depth/debugging-and-shellcheck && rm -f job.trace && TRACE=1 ./job.sh ana 2>&1; echo "status $?"
    expect: |
      hello, ana
      job done
      status 0
  - name: the trace has each command with the line it is on
    run: |-
      cd /home/learner/lab/scripting-in-depth/debugging-and-shellcheck && rm -f job.trace && TRACE=1 ./job.sh bo >/dev/null 2>&1; grep -c "^+ [0-9][0-9]*: echo 'hello, bo'$" job.trace; n=$(sed -n "s/^+ \([0-9][0-9]*\): echo 'hello, bo'$/\1/p" job.trace); sed -n "${n:-0}p" job.sh; n=$(sed -n "s/^+ \([0-9][0-9]*\): greeting='hello, bo'$/\1/p" job.trace); sed -n "${n:-0}p" job.sh
    expect: |
      1
      echo "$greeting"
      greeting="hello, $name"
solution: |
  cd ~/lab/scripting-in-depth/debugging-and-shellcheck
  cat > job.sh <<'EOF'
  #!/bin/bash
  # job.sh NAME: a small job that greets NAME
  set -euo pipefail
  if [ "${TRACE:-}" = 1 ]; then
    exec 3> job.trace
    BASH_XTRACEFD=3
    PS4='+ ${LINENO}: '
    set -x
  fi
  name=${1:-world}
  greeting="hello, $name"
  echo "$greeting"
  echo "job done" >&2
  EOF
```
