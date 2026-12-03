---
id: expansions
title: The order of expansions
summary: "Before a command runs, Bash rewrites the words you typed: braces become lists, `~` your home, `$name` a value, `$(...)` a command's output, and `*` file names, and then it splits and unquotes the result. Watch each step with `set -x` and `printf`, learn what each one does, and see why the order they run in decides what a line means: why `{1..$n}` stays as it is, why an unquoted `$v` can turn into several words or into file names, and how to get the line you meant."
minutes: 35
objectives:
  - Show the words a command gets with `printf '[%s]\n'` and `(set -x; ...)`
  - Name Bash's expansions in the order it applies them, and say which of them can change the number of words
  - Use brace, tilde, parameter, arithmetic and command substitution, and process substitution
  - Predict how word splitting and pathname expansion treat the result of an unquoted expansion, and control them with quotes and `IFS`
  - Explain why `{1..$n}` is not expanded, and build the list with `seq` instead
sources:
  - title: "Bash Reference Manual: Shell Expansions"
    url: https://www.gnu.org/software/bash/manual/html_node/Shell-Expansions.html
  - title: "Bash Reference Manual: Brace Expansion"
    url: https://www.gnu.org/software/bash/manual/html_node/Brace-Expansion.html
  - title: "Bash Reference Manual: Tilde Expansion"
    url: https://www.gnu.org/software/bash/manual/html_node/Tilde-Expansion.html
  - title: "Bash Reference Manual: Word Splitting"
    url: https://www.gnu.org/software/bash/manual/html_node/Word-Splitting.html
  - title: "Bash Reference Manual: Filename Expansion"
    url: https://www.gnu.org/software/bash/manual/html_node/Filename-Expansion.html
resources:
  - title: "Greg's Wiki: Word Splitting"
    url: https://mywiki.wooledge.org/WordSplitting
    kind: article
    note: "What splitting does to unquoted expansions, with the examples that trip people up, and why quoting them is the rule."
  - title: "Bash Reference Manual: Command Substitution"
    url: https://www.gnu.org/software/bash/manual/html_node/Command-Substitution.html
    kind: docs
    note: "$(...) and backquotes, how the output's newlines are trimmed, and the ${ ...; } form that runs in the current shell."
  - title: "Bash Reference Manual: Arithmetic Expansion"
    url: https://www.gnu.org/software/bash/manual/html_node/Arithmetic-Expansion.html
    kind: docs
    note: "The $(( )) form and the operators, bases and precedence it takes, from Shell Arithmetic."
---

## Seeing the words

A command never sees the line you typed. Bash reads the line, cuts it into words, and then **expands** them: it replaces `~` with your home, `$name` with a value, `*.md` with file names, and more, and only then starts the command with the words that are left. This lesson takes those steps one at a time. Make its folder and two files to work with:

```console runnable
$ mkdir -p ~/lab/the-command-line/expansions

$ cd ~/lab/the-command-line/expansions

$ touch notes.md todo.md
```

Two tools show what a command gets. The first is `printf` with the format `'[%s]\n'`. `printf` uses its format once for each argument after it, so each word comes out on its own line, in brackets that show where it starts and ends:

```console runnable
$ printf '[%s]\n' one 'two three' four
[one]
[two three]
[four]
```

Three words: the quotes kept `two three` together as one, and are gone from what `printf` got.

The second is the shell option `xtrace`, `set -x`. With it on, Bash prints each command after expanding it, on a line that starts with `+`, before running it. Run it in parentheses, which start a **subshell**, a copy of this shell with the same variables, so that the option is on only for the commands inside:

```console runnable
$ (set -x; echo ~ *.md)
+ echo /home/learner notes.md todo.md
/home/learner notes.md todo.md
```

The `+` line is what `echo` was given: `~` had become `/home/learner`, and `*.md` the two file names. The line under it is `echo`'s output.

Why the parentheses? `set -x` on its own traces everything this shell runs, and at every prompt it runs more than your command:

```console runnable
$ declare -p PROMPT_COMMAND PS0
declare -a PROMPT_COMMAND=([0]="" [1]="__systemd_osc_context_precmdline")
declare -- PS0="\$(__systemd_osc_context_ps0)"
```

`declare -p` prints variables as the commands that would set them. `PROMPT_COMMAND` is a list of commands Bash runs before it prints each prompt, and `PS0` is a string it expands and prints after you press Enter, before the command runs. On Ubuntu 26.04, systemd's `/etc/profile.d/80-systemd-osc-context.sh` sets both, to tell the terminal where each command starts and ends. Turn on `set -x` in the shell itself and those functions are traced too, a dozen or more `++` lines around every command:

```console
$ set -x
++ __systemd_osc_context_precmdline
++ local systemd_exitstatus=0 systemd_signal
…
$ echo ~ *.md
++ __systemd_osc_context_ps0
…
+ echo /home/learner notes.md todo.md
/home/learner notes.md todo.md
++ __systemd_osc_context_precmdline
…
$ set +x
…
+ set +x
```

`set +x` turns it off again. In a subshell, the trace stops when the subshell ends, before the next prompt.

## The order

Bash expands a line in this order:

1. **Brace expansion**: `{a,b}` becomes `a b`.
2. **Tilde expansion, parameter expansion, arithmetic expansion and command substitution**, together, from left to right: `~`, `$name`, `$((...))` and `$(...)`. **Process substitution**, `<(...)`, happens here too.
3. **Word splitting**: the results of unquoted expansions are split into words at spaces, tabs and newlines.
4. **Pathname expansion**: unquoted words with `*`, `?` or `[` in them become the file names they match.
5. **Quote removal**: the quotes and backslashes you typed are taken away.

Only brace expansion, word splitting and pathname expansion can turn one word into several. The others turn one word into one word, apart from `"$@"` and arrays, which come with scripts. Here is one line followed through the five steps, with `v` holding `one two`; the words a step changed are in amber:

```figure expansion-order
The line echo {a,b}.txt ~ $v "$v" *.md taken through Bash's expansions in order: braces first, then ~ and $v, then splitting of the unquoted $v, then the file names for *.md, and last the quotes taken away. echo gets eight words.
```

The rest of the lesson takes the steps one at a time, and then comes back to this line.

## 1. Brace expansion

A comma-separated list in braces becomes one word for each item, with whatever is joined to the braces before and after:

```console runnable
$ echo {a,b,c}
a b c

$ echo file-{a,b,c}.txt
file-a.txt file-b.txt file-c.txt
```

Two numbers or two letters with `..` between them make a **sequence**. It counts down if the first is larger, keeps the zeros of numbers written with them, and takes a step as a third part:

```console runnable
$ echo {1..5}
1 2 3 4 5

$ echo {5..1}
5 4 3 2 1

$ echo {01..12}
01 02 03 04 05 06 07 08 09 10 11 12

$ echo {a..e}
a b c d e

$ echo {0..20..5}
0 5 10 15 20
```

Two braces in one word give every pair, the first brace's items changing slowest:

```console runnable
$ echo {a,b}{1,2}
a1 a2 b1 b2

$ echo {jan,feb}-{1..3}
jan-1 jan-2 jan-3 feb-1 feb-2 feb-3
```

Brace expansion is only text. It does not look at the files, so it makes names that do not exist yet, which is what you need to create several at once:

```console runnable
$ mkdir -p site/{css,js,img}

$ touch site/{index,about}.html

$ ls site
about.html  css  img  index.html  js
```

`mkdir` got `site/css site/js site/img`, and `touch` got `site/index.html site/about.html`. An empty item makes a word with nothing in that place, so `notes.md{,.bak}` is `notes.md notes.md.bak`: a quick way to copy a file before you change it:

```console runnable
$ cp notes.md{,.bak}

$ ls
notes.md  notes.md.bak  site  todo.md
```

Braces stay as they are when they are not a list or a sequence: with one item, with a space inside, which splits them into two words before any expansion, or in quotes:

```console runnable
$ echo {a}
{a}

$ echo {a, b}
{a, b}

$ echo "{a,b}"
{a,b}
```

Brace expansion is Bash's own, not part of the POSIX shell. `sh` on Ubuntu is `dash`, which leaves the braces alone, so a script that starts with `#!/bin/sh` cannot use them:

```console runnable
$ sh -c 'echo {a,b}'
{a,b}
```

## 2. Tilde, parameters, arithmetic and commands

These four run together, from left to right, and each turns one word into one word. Their results go on to steps 3 and 4 unless they are in double quotes.

### Tilde expansion

A `~` at the start of a word becomes your home directory, `$HOME`. Followed by a user name, it becomes that user's home, from the user database; a name with no such user is left alone:

```console runnable
$ echo ~
/home/learner

$ echo ~learner ~lp ~nosuch
/home/learner /var/spool/lpd ~nosuch

$ echo ~/notes.md
/home/learner/notes.md
```

`lp` is the account the printing system uses, and `/var/spool/lpd` its home. A `~` that is not at the start of a word, or is quoted, stays a `~`:

```console runnable
$ echo a~ "~" '~/x'
a~ ~ ~/x
```

`~+` is the current directory, `$PWD`, and `~-` the one you were in before, `$OLDPWD`, the one `cd -` goes back to:

```console runnable
$ echo ~+
/home/learner/lab/the-command-line/expansions

$ cd /tmp

$ cd -
/home/learner/lab/the-command-line/expansions

$ echo ~-
/tmp
```

In a variable assignment, a `~` after the `=`, or after a `:`, is expanded too, so a list of directories such as `PATH` can use it:

```console runnable
$ d=~/lab

$ echo "$d"
/home/learner/lab

$ p=~/bin:~/tools

$ echo "$p"
/home/learner/bin:/home/learner/tools
```

Bash also expands it in an argument that looks like an assignment, a name, `=` and a value. An option such as `--dir=~/lab` does not look like one, since `--dir` cannot be a variable's name, and keeps the `~`. Write `$HOME` there:

```console runnable
$ echo name=~/lab
name=/home/learner/lab

$ echo --dir=~/lab
--dir=~/lab

$ echo --dir=$HOME/lab
--dir=/home/learner/lab
```

### Parameter expansion

`$name` is replaced by the variable's value. Braces mark where the name ends, when letters follow it:

```console runnable
$ f=note

$ echo $f ${f}s $fs
note notes
```

`${f}s` is the value and an `s`. `$fs` is a variable called `fs`, which is not set, so it expands to nothing; and since it was not quoted, that nothing is not even an empty word: `echo` got two words, not three. Between the braces, more forms work on the value. Two of them:

```console runnable
$ echo ${#f}
4

$ echo "${missing:-no such variable}"
no such variable
```

`${#f}` is the length of the value, four characters. `${missing:-text}` is the value, or `text` when the variable is unset or empty. Trimming, replacing and the other forms have their own lesson, in [[scripting-basics]].

### Arithmetic expansion

`$((...))` works out an integer sum and is replaced by the answer:

```console runnable
$ echo $((6 * 7))
42

$ echo $((7 / 2)) $((7 % 2)) $((2 ** 10))
3 1 1024
```

The numbers are whole: `7 / 2` is `3`, with the remainder, `7 % 2`, `1`. `**` is a power. Inside, a variable's name is enough, without `$`:

```console runnable
$ i=5

$ echo $((i + 1)) $(( i * i ))
6 25
```

A number that starts with `0` is read in octal, base 8, so `010` is eight, and `08` is an error, since 8 is not an octal digit. `10#` in front reads a number in base 10:

```console runnable
$ echo $((010))
8

$ m=08

$ echo $((m + 1))
bash: 08: value too great for base (error token is "08")

$ echo $((10#$m + 1))
9
```

### Command substitution

`$(command)` runs the command and is replaced by what it printed:

```console runnable
$ echo "Today is $(date +%A)."
Today is Wednesday.

$ echo "files: $(ls | wc -l)"
files: 4
```

`date +%A` prints the day's name. `ls | wc -l` counts the four names in the folder: `notes.md`, `notes.md.bak`, `site` and `todo.md`. Your day will differ. The older form, in backquotes, does the same; `$(...)` is easier to read and to put one inside another. The newlines at the end of the output are removed, all of them:

```console runnable
$ echo `whoami`
learner

$ printf '[%s]\n' "$(printf 'a\n\n\n')"
[a]

$ echo $(echo $(whoami) at $(hostname))
learner at node1
```

`printf 'a\n\n\n'` printed `a` and three newlines, and the word was `a`. In the last line the inner `$(whoami)` and `$(hostname)` ran first, and their output became part of the outer command, `echo learner at node1`.

### Process substitution

`<(command)` runs the command with its output connected to a file name, and is replaced by that name. A command that wants file names can then read the output of commands:

```console runnable
$ echo <(true)
/dev/fd/63

$ diff <(printf 'a\nb\n') <(printf 'a\nc\n')
2c2
< b
---
> c
```

`/dev/fd/63` is file descriptor 63 of the command, a pipe to the inner command. `diff` compared two files it never knew were commands: `2c2` says line 2 of the first is changed to line 2 of the second, `<` marks the first's line and `>` the second's. Pipes and file descriptors come in [[text-processing]].

### From left to right

These four expansions run in the order they appear on the line, so an expansion that changes a variable changes what a later one sees:

```console runnable
$ i=0

$ echo $((i += 1)) $((i += 1)) $i
1 2 2
```

`+=` adds to `i` and gives the new value: the first is `1`, the second `2`, and `$i`, after both, is `2`.

## 3. Word splitting

The results of the expansions in step 2 that are **not in double quotes** are split into words. Text you typed is not split again; it was cut into words when the line was read:

```console runnable
$ v='one   two'

$ printf '[%s]\n' $v
[one]
[two]

$ printf '[%s]\n' "$v"
[one   two]
```

Unquoted, `$v` became two words, and the three spaces between them are gone. Quoted, it is one word with the spaces kept. Bash splits at the characters in the variable `IFS`, the *internal field separator*. `printf %q` prints a string quoted so that it can be read back, which makes the invisible characters show:

```console runnable
$ printf '%q\n' "$IFS"
$' \t\n'
```

A space, a tab and a newline, written in `$'...'` quotes, where `\t` is a tab and `\n` a newline. A run of these counts as one separator, and they are dropped at the start and end:

```console runnable
$ w='  spaced   out  '

$ printf '[%s]\n' $w
[spaced]
[out]
```

An unquoted expansion with nothing in it gives no word at all. Quoted, it gives one empty word:

```console runnable
$ e=

$ printf '[%s]\n' x $e y
[x]
[y]

$ printf '[%s]\n' x "$e" y
[x]
[]
[y]
```

Set `IFS` to other characters and the splitting changes. Do it in a subshell, so this shell keeps its own `IFS`; changed here, it would change how every later command splits. With a `:`, the directories of `PATH` come out one a word:

```console runnable
$ (IFS=:; printf '[%s]\n' $PATH)
[/usr/local/sbin]
[/usr/local/bin]
[/usr/sbin]
[/usr/bin]
[/sbin]
[/bin]

$ (IFS=,; echo a,b,c; list=a,b,c; printf '[%s]\n' $list)
a,b,c
[a]
[b]
[c]
```

The typed `a,b,c` stayed one word: only the result of `$list` was split. A separator that is not a space, a tab or a newline counts on its own: two in a row have an empty word between them, and the spaces next to it are kept:

```console runnable
$ (IFS=,; list='a,,b'; printf '[%s]\n' $list)
[a]
[]
[b]

$ (IFS=,; list=' a , b '; printf '[%s]\n' $list)
[ a ]
[ b ]
```

## 4. Pathname expansion

After splitting, each unquoted word with a `*`, `?` or `[` in it is a **pattern**, and is replaced by the names of the files it matches, sorted. A pattern that matches nothing is left as it is:

```console runnable
$ echo *.md
notes.md todo.md

$ echo *.zzz
*.zzz
```

This step comes after parameter expansion, so a `*` that came out of an unquoted variable is a pattern too. In double quotes it stays a `*`:

```console runnable
$ g='*.md'

$ echo $g
notes.md todo.md

$ echo "$g"
*.md
```

The patterns themselves, and the options that change what they match, are the next lesson, Globbing.

## 5. Quote removal

Last, Bash takes away the quotes and backslashes you typed, the ones that did their work in the steps before:

```console runnable
$ echo "one   two" 'three   four' five\ \ six
one   two three   four five  six
```

Three words, with their spaces kept. Quotes that came out of an expansion are not removed: they are part of the value, characters like any other:

```console runnable
$ q='"quoted"'

$ echo $q
"quoted"
```

The next lesson but one, Quoting, takes each kind of quote in turn.

## The order, proved

Knowing the order explains lines that do not do what they seem to say. A range from a variable:

```console runnable
$ n=3

$ echo {1..$n}
{1..3}
```

Brace expansion ran first and saw `{1..$n}`, which is not a sequence, since `$n` is not a number; it left the braces. Then step 2 replaced `$n` with `3`, and nothing came back to expand the braces. Build the list with `seq`, which prints the numbers from 1 up to its argument, one a line, and let command substitution and word splitting turn them into words:

```console runnable
$ echo $(seq $n)
1 2 3

$ printf 'part-%s.txt\n' $(seq $n)
part-1.txt
part-2.txt
part-3.txt
```

Here the splitting is what you want: one word for each number. `seq -f` gives each number a format, `%g` standing for the number:

```console runnable
$ seq -f 'disk%g' 3
disk1
disk2
disk3
```

`eval` would also work: it takes its arguments, after their expansion, as a new command line, and expands that again from the start:

```console runnable
$ eval echo {1..$n}
1 2 3
```

`eval` expands its line twice, so anything in a variable is run as shell code, a `;` or a `$(...)` included. Keep it for text you wrote yourself.

The same order explains why braces out of a variable stay as they are, while a `*` out of a command substitution becomes file names: brace expansion came before step 2, and pathname expansion after it. A `~` out of a variable stays too, for another reason: tilde expansion looks only at a `~` written in the command, at the start of a word, never at one that a variable's value puts there:

```console runnable
$ x='{a,b}'

$ echo $x
{a,b}

$ t='~'

$ echo $t
~

$ echo $(echo '*.md')
notes.md todo.md
```

And the line from the figure, traced:

```console runnable
$ v='one two'

$ (set -x; echo {a,b}.txt ~ $v "$v" *.md)
+ echo a.txt b.txt /home/learner one two 'one two' notes.md todo.md
a.txt b.txt /home/learner one two one two notes.md todo.md
```

Eight words, though the output looks like nine. The trace puts `'one two'` in quotes to show it is one word, the one `"$v"` gave; `echo` printed it without them, with a space between its words, so the output cannot show where one word ends and the next starts. `printf '[%s]\n'` or the trace can.

```quiz
id: expansions-range
question: "n=4. What does  echo file{1..$n}  print?"
options:
  - text: "file{1..4}"
    correct: true
  - "file1 file2 file3 file4"
  - "file{1..$n}"
  - "file"
explain: "Brace expansion runs first, and {1..$n} is not a sequence, since $n is not yet a number, so the braces stay. Then $n becomes 4. Nothing expands the braces after that. echo file$(seq $n) would not work either: it gives file1 2 3 4. printf 'file%s\\n' $(seq $n) gives the four names."
```

```quiz
id: expansions-words
question: "v='a  b', with two spaces. How many arguments does printf get after the format in  printf '[%s]\\n' $v \"$v\" ?"
options:
  - text: "3: a, b and a  b"
    correct: true
  - "2: a  b and a  b"
  - "4: a, b, a and b"
  - "1: a  b a  b"
explain: "The unquoted $v is split at the spaces into a and b; the run of two spaces counts as one separator. The quoted \"$v\" is not split, so it is one word with both spaces kept."
```

```quiz
id: expansions-pattern
question: "A folder holds notes.md and todo.md, and g='*.md'. What does  echo \"$g\" $g  print?"
options:
  - text: "*.md notes.md todo.md"
    correct: true
  - "*.md *.md"
  - "notes.md todo.md notes.md todo.md"
  - "$g notes.md todo.md"
explain: "Both become *.md in step 2. In double quotes it is not split or matched, so it stays *.md. Unquoted, pathname expansion runs on it after step 2 and turns it into the two file names."
```

```mistakes
- **Putting a variable in a brace range.** `{1..$n}` and `{a..$z}` print themselves, since braces are expanded before variables. Use `$(seq "$n")`, or `seq -f` for names.
- **Leaving a variable unquoted.** A value with spaces becomes several words, an empty value no word at all, and a `*` or `?` in it file names. Write `"$v"` unless you want the splitting.
- **Changing `IFS` in your shell.** Every later unquoted expansion splits at the new characters, in this terminal, until you set it back. Change it in a subshell, `(IFS=:; ...)`.
- **A number with a leading zero in `$((...))`.** It is octal: `08` and `09` are errors, so `$(( $(date +%m) + 1 ))` fails in August and September. Write `$((10#$m + 1))`.
- **Expecting `~` to expand after `=` in an option.** `--dir=~/lab` keeps its `~`, because `--dir` is not a variable's name. Write `--dir="$HOME/lab"`.
- **Using braces in a `#!/bin/sh` script.** `sh` is `dash`, which has no brace expansion and leaves `{a,b}` as it is. Start the script with `#!/bin/bash`, or list the words.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/the-command-line/expansions`.

```task
id: expansions-tree
title: A project tree in two commands
goal: |
  In `~/lab/the-command-line/expansions`, make a folder `project` with three folders in it, `src`, `tests` and `docs`, and in `docs` two empty files, `intro.md` and `usage.md`. Use one `mkdir` and one `touch`, with braces.
setup: |
  mkdir -p /home/learner/lab/the-command-line/expansions
  rm -rf /home/learner/lab/the-command-line/expansions/project
hints:
  - '`mkdir -p project/{a,b}` makes `project`, `project/a` and `project/b`.'
  - 'Braces work in the middle of a path too: `touch project/docs/{intro,usage}.md`.'
checks:
  - name: project holds src, tests and docs, and docs holds the two files
    run: cd /home/learner/lab/the-command-line/expansions && find project -printf '%y %p\n' | LC_ALL=C sort -k2
    expect: |
      d project
      d project/docs
      f project/docs/intro.md
      f project/docs/usage.md
      d project/src
      d project/tests
solution: |
  cd ~/lab/the-command-line/expansions
  mkdir -p project/{src,tests,docs}
  touch project/docs/{intro,usage}.md
  find project
```

```task
id: expansions-stamp
title: A file named after today
goal: |
  In `~/lab/the-command-line/expansions`, make a file named `log-`, today's date as `YYYY-MM-DD`, and `.txt`, such as `log-2026-10-28.txt`. Put one line in it: `made by`, your user name, `on` and the machine's name, such as `made by learner on node1`. Let the shell fill in the date, the user name and the machine's name.
setup: |
  mkdir -p /home/learner/lab/the-command-line/expansions
  rm -f /home/learner/lab/the-command-line/expansions/log-*.txt
hints:
  - '`date +%F` prints the date as `YYYY-MM-DD`, and `$(...)` puts a command''s output into a word, a file name included.'
  - '`$USER` holds your user name, and `hostname` prints the machine''s name.'
checks:
  - name: today's file holds the line
    run: |
      f=/home/learner/lab/the-command-line/expansions/log-$(date +%F).txt
      if [ ! -f "$f" ]; then echo "no $f; the folder has: $(ls /home/learner/lab/the-command-line/expansions)"
      elif [ "$(cat "$f")" = "made by $USER on $(hostname)" ]; then echo "it says: made by $USER on this machine"
      else echo "it says: $(cat "$f")"; fi
    expect: "it says: made by learner on this machine"
solution: |
  cd ~/lab/the-command-line/expansions
  echo "made by $USER on $(hostname)" > log-$(date +%F).txt
  cat log-*.txt
```

```task
id: expansions-disks
title: As many folders as a file says
goal: |
  `~/lab/the-command-line/expansions/disks/count` holds a number. In `disks`, make the folders `disk1`, `disk2` and so on, up to that number, with a command that reads the number from the file. `mkdir disk{1..$n}` will not do it; if you try it, remove the folder it makes.
setup: |
  mkdir -p /home/learner/lab/the-command-line/expansions/disks
  cd /home/learner/lab/the-command-line/expansions/disks && rm -rf disk* && shuf -i 4-9 -n 1 > count
hints:
  - '`n=$(cat count)` puts the number in a variable.'
  - '`seq -f ''disk%g'' "$n"` prints the names one a line; in an unquoted `$(...)` they are split into one word each.'
  - '`rmdir ''disk{1..6}''` removes a folder with braces in its name: in quotes, the shell leaves the braces alone.'
checks:
  - name: disk1 up to the number in count, and no other disk folder
    run: |
      cd /home/learner/lab/the-command-line/expansions/disks || exit
      n=$(cat count)
      got=$(ls -d disk* 2>/dev/null | sort -V | paste -sd ' ' -)
      want=$(seq -f 'disk%g' "$n" | paste -sd ' ' -)
      if [ "$got" = "$want" ]; then echo "disk1 to disk$n"; else echo "the folder has: ${got:-no disk folders}; count says $n"; fi
    match: "disk1 to disk[4-9]"
solution: |
  cd ~/lab/the-command-line/expansions/disks
  n=$(cat count)
  mkdir $(seq -f 'disk%g' "$n")
  ls
```
