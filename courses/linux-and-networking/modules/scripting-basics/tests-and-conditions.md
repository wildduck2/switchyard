---
id: tests-and-conditions
title: Tests and conditions
summary: "A condition in a script is a command, and its exit status is the answer. Run true, false and test, write test as [ … ], compare strings with = and -z and numbers with -eq and -lt, ask about files with -e, -f, -d, -s and -nt, combine tests with !, && and ||, and see where [ goes wrong with empty variables and < . Then use Bash's [[ … ]], which avoids those traps and matches globs with == and regular expressions with =~ and BASH_REMATCH."
minutes: 45
objectives:
  - Use `true`, `false`, `test` and `[ … ]`, and read their exit statuses
  - Compare strings with `=`, `!=`, `-z` and `-n`, numbers with `-eq`, `-ne`, `-lt`, `-le`, `-gt` and `-ge`, and test files with `-e`, `-f`, `-d`, `-L`, `-s`, `-r`, `-w`, `-x`, `-nt` and `-ot`
  - Combine tests with `!`, `&&` and `||`, and use any command's status as a condition
  - Use `[[ … ]]` for glob matches with `==` and regular expressions with `=~`, and read the groups from `BASH_REMATCH`
sources:
  - title: "Bash Reference Manual: Bash Conditional Expressions"
    url: https://www.gnu.org/software/bash/manual/html_node/Bash-Conditional-Expressions.html
  - title: "Bash Reference Manual: Conditional Constructs"
    url: https://www.gnu.org/software/bash/manual/html_node/Conditional-Constructs.html
  - title: "POSIX: test"
    url: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/test.html
  - title: "LPIC-1 objective 105.2"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "BashFAQ/031: What is the difference between test, [ and [[ ?"
    url: https://mywiki.wooledge.org/BashFAQ/031
    kind: article
    note: "The three side by side, with the cases where [ breaks and [[ does not."
  - title: "test(1)"
    url: https://manpages.debian.org/unstable/coreutils/test.1.en.html
    kind: reference
    note: "Every test the program form takes, for a #!/bin/sh script."
---

## A condition is a command

A script decides with exit statuses: 0 is yes, anything else is no. Two commands do nothing but answer. **`true`** always succeeds and **`false`** always fails:

```console runnable
$ mkdir -p ~/lab/scripting-basics/tests-and-conditions; cd ~/lab/scripting-basics/tests-and-conditions

$ true; echo $?; false; echo $?
0
1

$ true && echo "after true"; false || echo "after false"
after true
after false
```

`&&` runs the next command only when the one before succeeded, and `||` only when it failed, as [[getting-started]] showed. **`test`** works out a condition from its arguments and answers with its status; it prints nothing. [[files-and-directories]] used `test -e` and `test -L`. **`[`** is the same command under another name, and wants **`]`** as its last argument:

```console runnable
$ test 3 -gt 2; echo $?
0

$ [ 3 -gt 2 ]; echo $?
0

$ [ 3 -gt 5 ]; echo $?
1

$ type -a [ test true
[ is a shell builtin
[ is /usr/bin/[
[ is /bin/[
test is a shell builtin
test is /usr/bin/test
test is /bin/test
true is a shell builtin
true is /usr/bin/true
true is /bin/true
```

Each is built into Bash and also a program in `/usr/bin`, for shells and tools that run programs; it shows twice since `/bin` is a link to `/usr/bin`, as with `printf` in the first lesson of this module. Since `[` is a command, the spaces around it are not optional:

```console runnable
$ [3 -gt 2]
bash: [3: command not found
```

## Strings

| Test | True when |
|---|---|
| `[ "$a" = "$b" ]` | the strings are the same; Bash takes `==` too |
| `[ "$a" != "$b" ]` | they differ |
| `[ -z "$a" ]` | the string is empty |
| `[ -n "$a" ]` | it is not empty |

```console runnable
$ answer=yes; [ "$answer" = yes ] && echo "said yes"
said yes

$ empty=; [ -z "$empty" ] && echo "empty is empty"; [ -n "$answer" ] && echo "answer has a value"
empty is empty
answer has a value
```

The quotes matter. `[` is a command, so a variable without quotes is split into words, and one that is empty or unset disappears before `[` sees it:

```console runnable
$ unset name; [ $name = ana ]; echo "status $?"
bash: [: =: unary operator expected
status 2

$ [ "$name" = ana ]; echo "status $?"
status 1

$ [ -n $name ]; echo "status $?"
status 0
```

- `[ $name = ana ]` became `[ = ana ]`, which is not a test, and `[` failed with 2, its status for an error.
- With quotes, it compared an empty string with `ana`, and said no.
- `[ -n $name ]` became `[ -n ]`. With a single argument, `[` asks only whether that string is empty, and `-n` is not, so the answer was yes for a variable with no value. Quote every variable in `[`.

`<` and `>` compare strings in sorted order, but on a command line they are redirections, so in `[` they need a backslash. Without one, `[` sees no comparison at all, and the shell makes a file:

```console runnable
$ [ apple \< banana ] && echo "apple sorts first"
apple sorts first

$ [ b > a ]; ls a
a

$ rm a
```

`[ b > a ]` was `[ b ]`, true since `b` is not empty, with its output sent to a new, empty file named `a`.

## Numbers

| Test | True when |
|---|---|
| `-eq`, `-ne` | equal, not equal |
| `-lt`, `-le` | less than, less or equal |
| `-gt`, `-ge` | greater than, greater or equal |

```console runnable
$ [ 10 -gt 9 ]; echo $?
0

$ [ 10 \> 9 ]; echo $?
1

$ [ 007 -eq 7 ] && echo "007 is 7"
007 is 7

$ [ abc -eq 1 ]; echo "status $?"
bash: [: abc: integer expected
status 2
```

`\>` compared the strings, and `10` sorts before `9`, since `1` comes before `9`. `-eq` read `007` as 7, in base 10, not octal as `$(( ))` would. Text that is not a number is an error. `(( 10 > 9 ))`, from the last lesson, compares numbers too, with the usual signs.

## Files

| Test | True when the path |
|---|---|
| `-e` | exists |
| `-f` | is a regular file, after following a link |
| `-d` | is a folder |
| `-L` | is a symbolic link |
| `-s` | exists and is not empty |
| `-r`, `-w`, `-x` | can be read, written, run (or entered) by you |
| `-O`, `-G` | is owned by you, by your group |
| `A -nt B`, `A -ot B` | A is newer, older, than B; a file that exists is newer than one that does not |
| `A -ef B` | A and B are the same file |
| `-t 0` | is a terminal, for a file descriptor |

```sh runnable
touch empty
echo hello > full
mkdir -p dir
ln -sf full link
touch -d '1 hour ago' old
touch new
```

```console runnable
$ [ -e full ] && echo "full exists"; [ -e missing ] || echo "missing does not exist"
full exists
missing does not exist

$ [ -f full ] && echo "full is a file"; [ -f dir ] || echo "dir is not a file"; [ -d dir ] && echo "dir is a folder"
full is a file
dir is not a file
dir is a folder

$ [ -s full ] && echo "full has data"; [ -s empty ] || echo "empty has none"
full has data
empty has none

$ [ -L link ] && [ -f link ] && [ link -ef full ] && echo "link is a link to full"
link is a link to full

$ [ new -nt old ] && echo "new is newer"; [ full -nt missing ] && echo "full is newer than missing"
new is newer
full is newer than missing

$ [ -r /etc/shadow ] || echo "you cannot read /etc/shadow"
you cannot read /etc/shadow

$ [ -x /usr/bin/ls ] && echo "you can run ls"
you can run ls
```

`-f link` followed the link to `full`; `-L` asked about the link itself. `-nt` called `full` newer than a file that does not exist, which is the answer a build script wants: a missing output is out of date. `-r` answered for you, `learner`; root can read `/etc/shadow`.

## Combining tests

**`!`** before a test turns its answer round. Two tests join with `&&` and `||` between two `[` commands:

```console runnable
$ [ ! -e missing ] && echo "nothing called missing"
nothing called missing

$ [ -f full ] && [ -s full ] && echo "a file with data"
a file with data

$ [ -d full ] || [ -L full ] || echo "full is neither a folder nor a link"
full is neither a folder nor a link
```

`[` also takes `-a` for and and `-o` for or inside one command, but POSIX calls them obsolete, since some combinations cannot be read one way only; `&&` and `||` between commands do the job.

Any command can be a condition, since each has an exit status. `grep -q` answers whether a line matched, and `id` whether an account exists:

```console runnable
$ grep -q '^learner:' /etc/passwd && echo "learner has an account"
learner has an account

$ id ana > /dev/null 2>&1 || echo "there is no ana"
there is no ana
```

`A && B || C` looks like "if A then B, else C", but C also runs when B fails:

```console runnable
$ true && false || echo "this ran, though the test was true"
this ran, though the test was true
```

`B` is usually an `echo`, which does not fail, and then the shortcut is safe. The next lesson's `if` is the form that means "else".

## [[ … ]]

**`[[ … ]]`** is Bash's own test. It is a keyword, part of the shell's grammar rather than a command, so the shell reads what is inside before expanding it: a variable inside is not split into words or matched as a glob, `<` and `>` are comparisons, and `&&`, `||` and brackets combine tests inside it:

```console runnable
$ type [[
[[ is a shell keyword

$ unset name; [[ $name = ana ]]; echo "status $?"
status 1

$ [[ b > a && 10 -gt 9 ]] && echo "both"; ls a
both
ls: cannot access 'a': No such file or directory

$ [[ ( -f full || -d full ) && -s full ]] && echo "a file or folder, with data"
a file or folder, with data
```

The unquoted empty variable was no error, and `>` made no file.

### Globs: ==

With `==` or `=`, the right-hand side is a glob, matched against the whole string. Quoted, it is plain text:

```console runnable
$ f='report 2026.txt'; [[ $f == *.txt ]] && echo "a .txt file"
a .txt file

$ [[ $f == "*.txt" ]] || echo "not the text *.txt"
not the text *.txt

$ [ $f == *.txt ]
bash: [: too many arguments
```

In `[`, `$f` split into two words at its space, and `[` had too many to make a test of.

### Regular expressions: =~

**`=~`** matches the string against an extended regular expression, the kind `grep -E` takes in [[patterns-and-structured-text]]. Unlike `==`, it matches anywhere in the string unless `^` and `$` anchor it. The groups in brackets are kept in the array **`BASH_REMATCH`**: `${BASH_REMATCH[0]}` is the whole match and `${BASH_REMATCH[1]}` the first group:

```console runnable
$ v=5.3.9; [[ $v =~ ^([0-9]+)\.([0-9]+) ]] && echo "major ${BASH_REMATCH[1]}, minor ${BASH_REMATCH[2]}, matched ${BASH_REMATCH[0]}"
major 5, minor 3, matched 5.3

$ [[ 'id=4417' =~ [0-9]+ ]] && echo "found ${BASH_REMATCH[0]}"
found 4417
```

A quoted part of the regular expression is plain text, so `'^[0-9]+$'` in quotes would look for those characters. A regular expression with spaces or brackets is easiest kept in a variable, used without quotes:

```console runnable
$ re='^[0-9]+$'; [[ 42 =~ $re ]] && echo "42 is all digits"; [[ 4x2 =~ $re ]] || echo "4x2 is not"
42 is all digits
4x2 is not

$ [[ 42 =~ '^[0-9]+$' ]] || echo "a quoted pattern is plain text"
a quoted pattern is plain text
```

`[[` is Bash's: dash and other POSIX shells do not have it, as the first lesson of this module showed with `[[: not found`. A `#!/bin/sh` script uses `[`, with every variable quoted.

## The tests

| Form | Is |
|---|---|
| `true`, `false` | status 0, status 1 |
| `test …`, `[ … ]` | the test command; status 0 true, 1 false, 2 an error |
| `[ "$a" = "$b" ]`, `!=`, `-z`, `-n` | strings |
| `-eq`, `-ne`, `-lt`, `-le`, `-gt`, `-ge` | numbers |
| `-e`, `-f`, `-d`, `-L`, `-s`, `-r`, `-w`, `-x`, `-nt`, `-ot`, `-ef` | files |
| `!`, `[ … ] && [ … ]`, `[ … ] \|\| [ … ]` | not, and, or |
| `[[ … ]]` | Bash's test: no splitting inside, `<`, `>`, `&&`, `\|\|` and `( )` work |
| `[[ $s == glob ]]` | a glob match against the whole string |
| `[[ $s =~ regex ]]` | an extended regular expression; groups in `BASH_REMATCH` |

```quiz
id: tc-spaces
question: "What happens when a script runs  [-f notes.txt] ?"
options:
  - "It tests whether notes.txt is a file"
  - text: "bash: [-f: command not found"
    correct: true
  - "It always succeeds"
  - "It makes a file named notes.txt]"
explanation: "[ is a command, so it needs spaces round it, like any other command and its arguments. [-f is one word, and no command has that name."
```

```quiz
id: tc-quotes
question: "name is empty. What does  [ $name = yes ]  do?"
options:
  - "Fails quietly with status 1"
  - "Succeeds, since an empty name matches anything"
  - text: "Prints  [: =: unary operator expected  and fails with status 2"
    correct: true
  - "Waits for input"
explanation: "Without quotes, the empty variable disappears and [ sees  = yes ] , which is not a test. [ \"$name\" = yes ] compares an empty string, and fails with 1."
```

```quiz
id: tc-numbers
question: "Why does  [ 10 \\> 9 ]  fail?"
options:
  - text: "\\> compares strings, and 10 sorts before 9"
    correct: true
  - "The backslash is wrong; it should be [ 10 > 9 ]"
  - "[ cannot compare numbers"
  - "10 is read as octal"
explanation: "< and > compare in sorted order, character by character. -gt compares numbers: [ 10 -gt 9 ] succeeds."
```

```quiz
id: tc-glob
question: "f='app.log' . Which succeeds?"
options:
  - text: "[[ $f == *.log ]]"
    correct: true
  - "[[ $f == \"*.log\" ]]"
  - "[[ $f =~ '*.log' ]]"
  - "[ $f == \"*.log\" ]"
explanation: "An unquoted glob on the right of == is a pattern. Quoted, it is the text *.log, which app.log is not."
```

```quiz
id: tc-regex
question: "After  [[ 'v2.14' =~ ([0-9]+)\\.([0-9]+) ]] , what is ${BASH_REMATCH[2]}?"
options:
  - "2.14"
  - "2"
  - text: "14"
    correct: true
  - "v2.14"
explanation: "BASH_REMATCH[0] is the whole match, 2.14; [1] is the first group, 2; [2] is the second, 14."
```

```mistakes
- **No spaces round `[` and `]`.** `[-f x]` is a command named `[-f`. Write `[ -f x ]`.
- **Unquoted variables in `[`.** An empty one vanishes, and `[ -n $x ]` is true for it. Quote them, or use `[[`.
- **`<` or `>` in `[`.** They redirect, and make a file. Write `\<`, or use `[[`.
- **`>` or `<` for numbers.** They compare text. Use `-gt` and `-lt`, or `(( ))`.
- **A quoted regular expression after `=~`.** It becomes plain text. Keep it in a variable and leave that unquoted.
- **`A && B || C` as if and else.** `C` runs when `B` fails too. Use `if`, from the next lesson.
- **`[[` in a `#!/bin/sh` script.** dash does not have it. Use `[` with quotes.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/scripting-basics/tests-and-conditions`.

```task
id: tc-number
title: Is it a whole number?
goal: |
  Write `~/lab/scripting-basics/tests-and-conditions/isnum.sh`, an executable Bash script that prints nothing, and exits with status 0 when its first argument is a whole number, one or more digits with an optional `-` in front, and with 1 when it is anything else. `42`, `-7` and `007` are numbers; `3.5`, `12a`, `+5`, an empty argument and `4 2` are not.
setup: |
  mkdir -p /home/learner/lab/scripting-basics/tests-and-conditions
  cd /home/learner/lab/scripting-basics/tests-and-conditions && rm -f isnum.sh
hints:
  - 'A script ends with the status of its last command, and a test is a command.'
  - '`[[ $1 =~ REGEX ]]` with a regular expression anchored at both ends: `^`, an optional `-`, one or more digits, `$`.'
  - 'Keep the regular expression in a variable, or leave it unquoted, so it is not read as plain text.'
checks:
  - name: numbers give 0
    run: cd /home/learner/lab/scripting-basics/tests-and-conditions && for x in 42 -7 007 0; do ./isnum.sh "$x"; printf '%s ' $?; done
    expect: 0 0 0 0
  - name: anything else gives 1
    run: cd /home/learner/lab/scripting-basics/tests-and-conditions && for x in '' 3.5 abc '4 2' 12a - +5 '42 '; do ./isnum.sh "$x"; printf '%s ' $?; done
    expect: 1 1 1 1 1 1 1 1
  - name: it prints nothing
    run: cd /home/learner/lab/scripting-basics/tests-and-conditions && out=$(./isnum.sh 42 2>&1; ./isnum.sh abc 2>&1); echo "printed [$out]"
    expect: printed []
solution: |
  cd ~/lab/scripting-basics/tests-and-conditions
  printf '%s\n' '#!/bin/bash' "re='^-?[0-9]+\$'" '[[ $1 =~ $re ]]' > isnum.sh
  chmod +x isnum.sh
  ./isnum.sh 42; echo $?
  ./isnum.sh 12a; echo $?
```

```task
id: tc-stale
title: Does it need building?
goal: |
  Write `~/lab/scripting-basics/tests-and-conditions/stale.sh`, an executable Bash script that takes a SOURCE file and a TARGET file, and prints `rebuild` when TARGET does not exist or is older than SOURCE, and `up to date` when TARGET is as new as SOURCE, or newer. `./stale.sh src.c out.bin` prints `rebuild` before `out.bin` has been made.
setup: |
  mkdir -p /home/learner/lab/scripting-basics/tests-and-conditions
  cd /home/learner/lab/scripting-basics/tests-and-conditions && rm -f stale.sh src.c out.bin 'my src.c' 'my out.bin' && touch src.c
hints:
  - '`[ A -nt B ]` is true when A is newer than B, and when A exists and B does not.'
  - '`TEST && echo rebuild || echo "up to date"` prints one or the other.'
checks:
  - name: no target yet
    run: cd /home/learner/lab/scripting-basics/tests-and-conditions && rm -f out.bin && touch src.c && ./stale.sh src.c out.bin 2>&1
    expect: rebuild
  - name: a target older than the source
    run: cd /home/learner/lab/scripting-basics/tests-and-conditions && touch -d '2 hours ago' out.bin && touch -d '1 hour ago' src.c && ./stale.sh src.c out.bin 2>&1
    expect: rebuild
  - name: a target newer than the source, and one made at the same time
    run: cd /home/learner/lab/scripting-basics/tests-and-conditions && touch -d '1 hour ago' src.c && touch out.bin && ./stale.sh src.c out.bin 2>&1 && touch -d '2026-01-01 10:00' src.c out.bin && ./stale.sh src.c out.bin 2>&1
    expect: |
      up to date
      up to date
  - name: names with spaces
    run: cd /home/learner/lab/scripting-basics/tests-and-conditions && touch -d '1 hour ago' 'my out.bin' && touch 'my src.c' && ./stale.sh 'my src.c' 'my out.bin' 2>&1
    expect: rebuild
solution: |
  cd ~/lab/scripting-basics/tests-and-conditions
  printf '%s\n' '#!/bin/bash' '[ "$1" -nt "$2" ] && echo rebuild || echo "up to date"' > stale.sh
  chmod +x stale.sh
  ./stale.sh src.c out.bin
```

```task
id: tc-confirm
title: Was that a yes?
goal: |
  Write `~/lab/scripting-basics/tests-and-conditions/confirm.sh`, an executable Bash script that prints nothing, and exits with status 0 when its first argument is `y` or `yes`, in any mix of upper and lower case, and with 1 for anything else. `Y`, `YES` and `yEs` are yes; `n`, `ye`, `yess` and `yes ` with a space are not.
setup: |
  mkdir -p /home/learner/lab/scripting-basics/tests-and-conditions
  cd /home/learner/lab/scripting-basics/tests-and-conditions && rm -f confirm.sh
hints:
  - '`${1,,}` is the argument in lower case, from the last lesson but one.'
  - '`[[ A || B ]]` is true when either test is; `==` without a glob compares the whole string.'
checks:
  - name: every way of writing yes gives 0
    run: cd /home/learner/lab/scripting-basics/tests-and-conditions && for a in y Y yes YES Yes yEs; do ./confirm.sh "$a"; printf '%s ' $?; done
    expect: 0 0 0 0 0 0
  - name: anything else gives 1
    run: cd /home/learner/lab/scripting-basics/tests-and-conditions && for a in '' n no ye yess 'yes ' ' y' oui; do ./confirm.sh "$a"; printf '%s ' $?; done
    expect: 1 1 1 1 1 1 1 1
  - name: it prints nothing
    run: cd /home/learner/lab/scripting-basics/tests-and-conditions && out=$(./confirm.sh yes 2>&1; ./confirm.sh no 2>&1); echo "printed [$out]"
    expect: printed []
solution: |
  cd ~/lab/scripting-basics/tests-and-conditions
  printf '%s\n' '#!/bin/bash' 'a=${1,,}' '[[ $a == y || $a == yes ]]' > confirm.sh
  chmod +x confirm.sh
  ./confirm.sh YES; echo $?
  ./confirm.sh nope; echo $?
```
