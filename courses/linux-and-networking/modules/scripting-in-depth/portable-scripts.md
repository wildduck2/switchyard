---
id: portable-scripts
title: Portable scripts
summary: "Many scripts are run by sh, not by Bash, and on Ubuntu sh is dash, a small shell with almost none of Bash's extras. See what a Bash script does when sh runs it, and what to write instead of each Bash feature. Find the mistakes that do not stop the script, check a script for sh with ShellCheck, and make an EXIT trap work when a signal stops it. Then read the system's limits with getconf, and check that a file name works everywhere with pathchk."
minutes: 45
objectives:
  - Know when a script runs under `sh`, and that on Ubuntu `sh` is `dash`
  - Write POSIX `sh` in place of `[[ ]]`, arrays, `${x^^}`, `echo -e`, `source`, `&>` and the other Bash features, and check it with `dash` and `shellcheck`
  - Make an EXIT trap run under `sh` when a signal stops the script, and read limits with `getconf` and check names with `pathchk`
sources:
  - title: "POSIX.1-2024: Shell Command Language"
    url: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html
  - title: "dash(1)"
    url: https://manpages.ubuntu.com/manpages/noble/man1/dash.1.html
  - title: "GNU Coreutils: pathchk invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/pathchk-invocation.html
  - title: "getconf(1)"
    url: https://man7.org/linux/man-pages/man1/getconf.1p.html
  - title: "execve(2): limits on size of arguments and environment"
    url: https://man7.org/linux/man-pages/man2/execve.2.html
resources:
  - title: "Ubuntu wiki: Dash as /bin/sh"
    url: https://wiki.ubuntu.com/DashAsBinSh
    kind: article
    note: "Why Ubuntu made dash its sh, and a list of the Bash features that break under it, each with its sh form."
  - title: "Rich's sh (POSIX shell) tricks"
    url: https://www.etalabs.net/sh_tricks.html
    kind: article
    note: "Careful sh for the hard cases: printing any string, reading a file's last line, quoting a value for eval."
---

## sh is not Bash

Every Unix-like system has a shell called `sh`, and POSIX, the standard those systems share, says what its language is. Bash is one shell that speaks it, with many extras on top. On Ubuntu and Debian, `sh` is not Bash:

```console runnable
$ mkdir -p ~/lab/scripting-in-depth/portable-scripts; cd ~/lab/scripting-in-depth/portable-scripts
$ ls -l /bin/sh
lrwxrwxrwx 1 root root 4 Feb  2  2026 /bin/sh -> dash
$ readlink -f /bin/sh
/usr/bin/dash
$ ls -l /usr/bin/dash /usr/bin/bash
-rwxr-xr-x 1 root root 1609176 Feb 13  2026 /usr/bin/bash
-rwxr-xr-x 1 root root  133864 Feb  2  2026 /usr/bin/dash
```

`/bin/sh` is a link to **dash**, the Debian Almquist shell. It is about a twelfth of Bash's size, it starts and runs faster, and it has POSIX `sh` and very little more. Other systems choose another `sh`: on Fedora and Red Hat it is Bash, on Alpine and in many small container images it is BusyBox `ash`, and on macOS it is an old Bash 3.2. A script that only uses POSIX `sh` runs on all of them.

Your script runs under `sh`, not Bash, whenever:

- its first line is `#!/bin/sh`, or you start it with `sh script.sh`;
- a program runs a command line for you: `system()` in C, `os.system()` in Python, the lines of a Makefile, a Dockerfile's `RUN` in its plain form, and `sh -c`;
- cron runs a job's line, as the next module shows.

## A Bash script, run by sh

This script is Bash, and says so on its first line:

```sh runnable
cat > hello.sh <<'EOF'
#!/bin/bash
name=ana
if [[ $name == a* ]]; then
  echo "starts with a"
else
  echo "does not"
fi
words=(one two)
echo "${#words[@]} words, ${name^^}"
EOF
```

```console runnable
$ bash hello.sh; echo "status $?"
starts with a
2 words, ANA
status 0
$ sh hello.sh; echo "status $?"
hello.sh: 3: [[: not found
does not
hello.sh: 8: Syntax error: "(" unexpected
status 2
```

`sh hello.sh` ignored the `#!` line, which only counts when you run the file itself, and dash ran it:

- `[[` is not part of `sh`, so dash looked for a command called `[[`, and did not find one. The `if` took that failure as false, and printed `does not`: the wrong answer, before any error stopped the script.
- `words=(one two)` is not `sh` grammar at all, and that stopped it, with status 2. dash's messages say the file and the line: `hello.sh: 3:`.

`sh -n` reads the script without running it, as `bash -n` did in the last lesson. It finds the grammar mistake on line 8, and not the `[[`, which is only a command that is missing when it runs:

```console runnable
$ sh -n hello.sh; echo "status $?"
hello.sh: 8: Syntax error: "(" unexpected
status 2
```

## What to write instead

Each Bash feature has an `sh` form, with a test, a tool or a pattern:

| Bash | In `sh` |
| --- | --- |
| `[[ $a == b* ]]` | `case $a in b*) … ;; esac` |
| `[[ $x =~ ^[0-9]+$ ]]` | `case $x in ''\|*[!0-9]*) not a number ;; esac` |
| `[[ -n $x ]]`, `[ "$a" == "$b" ]` | `[ -n "$x" ]`, `[ "$a" = "$b" ]` |
| `(( n++ ))`, `(( n > 3 ))` | `n=$((n + 1))`, `[ "$n" -gt 3 ]` |
| `a=(x "y z")`, `"${a[@]}"`, `${#a[@]}` | `set -- x "y z"`, `"$@"`, `$#` |
| `${x^^}`, `${x,,}` | `printf '%s' "$x" \| tr '[:lower:]' '[:upper:]'` |
| `${x:1:3}`, `${x/a/b}` | `printf '%s' "$x" \| cut -c2-4`, `printf '%s\n' "$x" \| sed 's/a/b/'` |
| `echo -e "a\tb"`, `echo -n x`, `$'\t'` | `printf 'a\tb\n'`, `printf 'x'`, `$(printf '\t')` |
| `source lib.sh` | `. ./lib.sh` |
| `function f { … }` | `f() { … }` |
| `cmd &> file` | `cmd > file 2>&1` |
| `cmd <<< "$x"` | `printf '%s\n' "$x" \| cmd`, or a here-document |
| `diff <(cmd1) <(cmd2)` | two temporary files from `mktemp` |
| `{1..5}` | `seq 1 5`, or a `while` loop |
| `read -p "name? " n`, `read -a words` | `printf 'name? '; read -r n`, `set -- $line` |
| `$RANDOM`, `$SECONDS` | `od -An -N2 -tu2 /dev/urandom`, `date +%s` |

Two features sit in between. `local` is not POSIX, but dash, BusyBox `ash` and Bash all have it, so on Linux it is safe; ShellCheck still warns about it. `set -o pipefail` was added to POSIX in 2024, and this dash has it, but older `sh`s do not.

`set --` is the one array `sh` has: it replaces the script's arguments, and `"$@"` gives each one back whole. Here are six of these forms, in a script that `sh` runs:

```sh runnable
cat > posix.sh <<'EOF'
#!/bin/sh
# posix.sh: the sh way to write six Bash features
file="My Report.TXT"
case $file in
  *.txt|*.TXT) echo "a text file: $file" ;;
esac
n=0
n=$((n + 1))
[ "$n" -gt 0 ] && echo "n is $n"
set -- one "two three" four
echo "$# words, the second is: $2"
for w in "$@"; do printf '[%s]' "$w"; done; echo
lower=$(printf '%s' "$file" | tr '[:upper:]' '[:lower:]')
echo "lower case: $lower"
printf 'no newline after this'; echo
EOF
```

```console runnable
$ sh posix.sh
a text file: My Report.TXT
n is 1
3 words, the second is: two three
[one][two three][four]
lower case: my report.txt
no newline after this
```

## Mistakes that do not stop the script

The worst differences give no error at all. The script goes on, and does something else. `echo` is the first: dash's `echo` reads backslashes, and Bash's does not:

```console runnable
$ bash -c 'echo "one\ntwo"'
one\ntwo
$ sh -c 'echo "one\ntwo"'
one
two
$ sh -c 'echo -e "one\ntwo"'
-e one
two
```

Bash printed the `\n` as it is, and dash turned it into a new line. dash's `echo` has no `-e`, so it printed `-e` as a word. POSIX leaves `echo` with a backslash or an option up to each shell, and `printf` does the same in every one, so use `printf` for anything but plain words.

`&>` is worse. In `sh` it is two things: `&`, which runs the command in the background, and `> file`, a command of its own that empties the file:

```console runnable
$ sh -c 'ls /nowhere &> out.txt; wait'; wc -c < out.txt
ls: cannot access '/nowhere': No such file or directory
0
$ sh -c 'if ls /nowhere &> /dev/null; then echo "found it"; fi' 2> /dev/null
found it
```

The error went to the terminal, not to `out.txt`, which is empty. In the `if`, the test was the `> /dev/null`, which always works, so the script found a file that does not exist. Write `> file 2>&1`.

`.` finds its file the way the shell finds a command, in the folders of `PATH`, when the name has no `/` in it. Bash also looks in the current folder, and dash does not:

```console runnable
$ printf 'greet() { echo "hello from lib.sh"; }\n' > lib.sh
$ sh -c '. lib.sh; greet'
sh: 1: .: lib.sh: not found
$ sh -c '. ./lib.sh; greet'
hello from lib.sh
$ sh -c '[ abc == abc ] && echo same'
sh: 1: [: abc: unexpected operator
```

`. ./lib.sh` names the file in the current folder. A script that loads a file from its own folder, wherever it is run from, writes `. "$(dirname "$0")/lib.sh"`: `$0` is the path the script was started by. The last command is the `==` from the table: dash's `[` only knows `=`, says so, and the test is false.

## Check a script for sh

ShellCheck knows which features each shell has. It checks a `#!/bin/sh` script as `sh`, and `-s sh` makes it check any script as `sh`:

```console runnable
$ shellcheck -s sh -f gcc hello.sh; echo "status $?"
hello.sh:3:4: warning: In POSIX sh, [[ ]] is undefined. [SC3010]
hello.sh:3:13: warning: In POSIX sh, == in place of = is undefined. [SC3014]
hello.sh:8:7: warning: In POSIX sh, arrays are undefined. [SC3030]
hello.sh:9:27: warning: In POSIX sh, case modification is undefined. [SC3059]
status 1
```

The SC3000 codes, such as **SC3010** and **SC3030**, are all "this is not in POSIX `sh`". Do not test a script for `sh` with `bash --posix`: that is Bash with a few behaviours changed, and it still has every Bash feature:

```console runnable
$ bash --posix -c '[[ -n x ]] && echo "bash --posix runs [[ ]]"'
bash --posix runs [[ ]]
```

Test it the way it will run: `sh script.sh`, or `dash script.sh`, and `shellcheck`.

## The EXIT trap, under sh

In the traps lesson, Bash ran the EXIT trap when `INT` or `TERM` ended the script. dash does not:

```sh runnable
cat > keep.sh <<'EOF'
#!/bin/sh
# keep.sh: make a temporary file, and remove it on EXIT
tmp=$(mktemp ./left.XXXXXX)
trap 'rm -f -- "$tmp"; echo "removed it"' EXIT
echo "made a file"
sleep 5
EOF
```

```console runnable
$ timeout --preserve-status 1 sh keep.sh; echo "status $?"
made a file
status 143
$ ls left.* | wc -l
1
$ rm -f left.*
$ timeout --preserve-status 1 bash keep.sh; echo "status $?"
made a file
removed it
status 143
$ ls left.* 2>/dev/null | wc -l
0
```

Under `sh`, the `TERM` from `timeout` ended the script at once, with status 143, and the file stayed. Bash ran the trap, and the file went. The fix works in both: a trap for each signal that calls `exit`. `exit` ends the script the normal way, and that runs the EXIT trap:

```sh runnable
cat > keep2.sh <<'EOF'
#!/bin/sh
# keep2.sh: make a temporary file, and remove it however the script ends
tmp=$(mktemp ./left.XXXXXX)
trap 'rm -f -- "$tmp"; echo "removed it"' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
echo "made a file"
sleep 5
EOF
```

```console runnable
$ rm -f left.*
$ timeout --preserve-status 1 sh keep2.sh; echo "status $?"
made a file
Terminated
removed it
status 143
$ timeout --preserve-status -s INT 1 sh keep2.sh; echo "status $?"
made a file
removed it
status 130
$ ls left.* 2>/dev/null | wc -l
0
```

`Terminated` is dash saying that `sleep` was stopped by `TERM`. Each signal's trap exits with 128 + its number, the status the script would have had without a trap, so whoever ran it can still tell what happened: `HUP` is 1, when the terminal closes, `INT` is 2 and `TERM` is 15.

## The system's limits: getconf

Some limits differ from system to system, and from file system to file system. **`getconf`** prints them:

```console runnable
$ getconf ARG_MAX
2097152
$ ulimit -s
8192
$ bash -c 'ulimit -s 16384; getconf ARG_MAX'
4194304
$ getconf PATH
/bin:/usr/bin
$ getconf NAME_MAX /; getconf PATH_MAX /
255
4096
$ getconf NAME_MAX
Usage: getconf [-v specification] variable_name [pathname]
       getconf -a [pathname]
$ getconf LONG_BIT; getconf PAGESIZE
64
4096
$ getconf -a | wc -l
355
```

- **`ARG_MAX`** is the most bytes the arguments and the environment of one command can take together, 2 MiB here. On Linux it is a quarter of the stack limit, which `ulimit -s` shows in KiB: 8192, and with 16384 the limit doubled. When `rm *` says `Argument list too long`, `find` and `xargs`, from [[text-processing]], split the list into commands that fit.
- **`PATH`** is a `PATH` that finds every standard tool, for a script that cannot trust the one it was given. `command -p` runs a command with it.
- **`NAME_MAX`** and **`PATH_MAX`** are the longest file name, 255 bytes, and the longest path, 4096. They depend on the file system, so they take a path, and without one `getconf` prints its usage.
- **`LONG_BIT`** is the size of a number in C on this machine, 64 bits, and **`PAGESIZE`** the size of a memory page, 4096 bytes. `getconf -a` lists all 355 names.

## Names that work everywhere: pathchk

Linux allows any character in a file name but `/` and the zero byte. Other systems, tools and file systems allow fewer. **`pathchk`** checks names, whether or not the files exist. With **`-p`**, it checks against the smallest limits POSIX allows: names of at most 14 bytes, paths of at most 256, and only the characters `A`–`Z`, `a`–`z`, `0`–`9`, `.`, `_` and `-`:

```console runnable
$ getconf _POSIX_NAME_MAX; getconf _POSIX_PATH_MAX
14
256
$ pathchk -p 'a b'; echo "status $?"
pathchk: non-portable character ‘ ’ in file name 'a b'
status 1
$ pathchk -p 'résumé.txt'; echo "status $?"
pathchk: non-portable character ‘é’ in file name 'résumé.txt'
status 1
$ pathchk -p 'a-very-long-file-name.txt'; echo "status $?"
pathchk: limit 14 exceeded by length 25 of file name component ‘a-very-long-file-name.txt’
status 1
$ pathchk -p notes.txt; echo "status $?"
status 0
```

`é` is a letter, but not one of the 52 that `-p` allows. A name that passes prints nothing, with status 0. **`-P`** checks for the two names that trouble other programs: an empty one, and one that starts with `-`, which looks like an option. `--portability` is `-p` and `-P` together:

```console runnable
$ pathchk -P -- -x; echo "status $?"
pathchk: leading '-' in a component of file name '-x'
status 1
$ pathchk --portability 'my file.txt' -y ok.txt; echo "status $?"
pathchk: non-portable character ‘ ’ in file name 'my file.txt'
pathchk: leading '-' in a component of file name '-y'
status 1
$ pathchk -- 'a b' -y; echo "status $?"
status 0
$ pathchk /etc/passwd/x; echo "status $?"
pathchk: /etc/passwd/x: Not a directory
status 1
```

Without options, pathchk checks against this system's own limits, where `a b` and `-y` are fine. It also checks the folders in a path that exist: `/etc/passwd` is a file, so nothing can be under it.

```quiz
id: ps-sh
question: "On Ubuntu, a script starts with  #!/bin/sh . Which shell runs it?"
options:
  - "Bash, in POSIX mode"
  - text: "dash"
    correct: true
  - "Whichever shell your terminal runs"
  - "BusyBox ash"
explanation: "/bin/sh is a link to dash on Ubuntu and Debian. Bash runs it only if you run bash script.sh."
```

```quiz
id: ps-quietly
question: "Under sh,  if grep -q x data.txt &> /dev/null; then echo found; fi  prints found. Why?"
options:
  - "grep -q always succeeds"
  - text: "& ran grep in the background, and the test was the  > /dev/null , which always works"
    correct: true
  - "sh sends &> to standard error"
  - "/dev/null always contains x"
explanation: "sh has no &>. The & ends the command and runs it in the background, and > /dev/null is a command of its own. Write  > /dev/null 2>&1 ."
```

```quiz
id: ps-dot
question: "Under dash,  . lib.sh  says  lib.sh: not found , though lib.sh is in the current folder. What do you write?"
options:
  - "source lib.sh"
  - text: ". ./lib.sh , or a path to the script's own folder"
    correct: true
  - "sh lib.sh"
  - ". lib.sh 2>/dev/null"
explanation: "A name without a / is looked for in PATH, like a command, and dash does not try the current folder. sh lib.sh would run lib.sh in a new shell, so its functions would not be in yours."
```

```quiz
id: ps-trap
question: "A  #!/bin/sh  script has  trap 'rm -f \"$tmp\"' EXIT  and nothing else. timeout stops it with TERM. What happens to $tmp?"
options:
  - "It is removed, as with any EXIT trap"
  - text: "It stays: dash does not run the EXIT trap when a signal ends it"
    correct: true
  - "It is removed, and the script goes on"
  - "timeout removes it"
explanation: "Add  trap 'exit 143' TERM , and the same for INT and HUP. exit ends the script normally, and that runs the EXIT trap, in dash and in Bash."
```

```quiz
id: ps-pathchk
question: "Which of these names passes  pathchk -p ?"
options:
  - "my notes.txt"
  - "résumé.txt"
  - text: "notes_2.txt"
    correct: true
  - "meeting-notes-2026.txt"
explanation: "-p allows only letters, digits, . _ and -, in names of at most 14 bytes. The space and the é are not allowed, and meeting-notes-2026.txt is 22 bytes."
```

```mistakes
- **`#!/bin/sh` on a script with Bash features.** It works where `sh` is Bash, and fails on Ubuntu. Write `#!/bin/bash`, or write `sh`.
- **`sh script.sh` for a Bash script.** The `#!` line does not count when you name the shell. Run `bash script.sh`, or `./script.sh`.
- **Taking `[[: not found` for a missing package.** It is a Bash test, run by `sh`.
- **`echo` with a backslash or `-e` in a `sh` script.** dash prints them differently. Use `printf`.
- **`&>` in a `sh` script.** It runs the command in the background. Write `> file 2>&1`.
- **`. lib.sh` with no `/`.** dash looks only in `PATH`. Write `. ./lib.sh`, or `. "$(dirname "$0")/lib.sh"`.
- **`==` in `[`.** dash's `[` only knows `=`, and the test is false.
- **Testing a `sh` script with `bash --posix`.** It still runs every Bash feature. Run it with `sh`, and run `shellcheck`.
- **Only an EXIT trap in a `sh` script.** A signal ends dash without running it. Add `trap 'exit 130' INT` and `trap 'exit 143' TERM`.
- **`getconf NAME_MAX` with no path.** It depends on the file system, so it needs one: `getconf NAME_MAX /`.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/scripting-in-depth/portable-scripts`.

```task
id: ps-report
title: Port a Bash script to sh
goal: |
  `~/lab/scripting-in-depth/portable-scripts/report.sh NAME SCORE...` is a Bash script that prints NAME in capitals, the scores, and their average. Rewrite it as a POSIX `sh` script that does the same under `dash`:

  - It starts with `#!/bin/sh`, and `shellcheck` finds nothing in it.
  - `report.sh ana 7 9 8` prints `name:`, a tab and `ANA`, then `scores: 7 9 8` and `average: 8`, as it does now. A NAME may have spaces in it.
  - A SCORE that is not a whole number of digits, such as `x`, `-3`, `1.5` or an empty one: `report.sh: not a number: SCORE` on standard error, and status 2.
  - With no SCORE: `usage: report.sh NAME SCORE...` on standard error, and status 2.
setup: |
  mkdir -p /home/learner/lab/scripting-in-depth/portable-scripts
  cd /home/learner/lab/scripting-in-depth/portable-scripts && rm -f report.sh out.txt
  printf '%s\n' '#!/bin/bash' '# report.sh NAME SCORE...: NAME in capitals, the scores, and their average' 'if (( $# < 2 )); then' '  echo "usage: report.sh NAME SCORE..." >&2' '  exit 2' 'fi' 'name=${1^^}' 'shift' 'scores=("$@")' 'total=0' 'for s in "${scores[@]}"; do' '  if [[ ! $s =~ ^[0-9]+$ ]]; then' '    echo "report.sh: not a number: $s" >&2' '    exit 2' '  fi' '  (( total += s ))' 'done' 'echo -e "name:\t$name"' 'echo "scores: ${scores[*]}"' 'echo "average: $(( total / ${#scores[@]} ))"' > report.sh && chmod 755 report.sh
hints:
  - 'Run `shellcheck -s sh report.sh`: each SC3000 code is one line to change. Then run it with `dash ./report.sh ana 7 9 8`.'
  - 'The scores are already in `"$@"` after the `shift`, and `$#` counts them. `$((total + s))` adds.'
  - '`case $s in ''''|*[!0-9]*) … ;; esac` catches an empty SCORE and any that has a character other than a digit. `printf ''name:\t%s\n'' "$name"` writes the tab.'
checks:
  - name: it is a sh script, and ShellCheck finds nothing in it
    run: |-
      cd /home/learner/lab/scripting-in-depth/portable-scripts && head -n 1 report.sh && shellcheck --norc report.sh; echo "status $?"
    expect: |
      #!/bin/sh
      status 0
  - name: under dash, the same report
    run: |-
      cd /home/learner/lab/scripting-in-depth/portable-scripts && dash ./report.sh ana 7 9 8 > out.txt; echo "status $?"; sed 's/\t/<tab>/' out.txt; dash ./report.sh "ana maria" 10 5 | sed 's/\t/<tab>/'
    expect: |
      status 0
      name:<tab>ANA
      scores: 7 9 8
      average: 8
      name:<tab>ANA MARIA
      scores: 10 5
      average: 7
  - name: under dash, scores that are not numbers, and no scores
    run: |-
      cd /home/learner/lab/scripting-in-depth/portable-scripts && for args in "ana 7 x" "ana 5 -3" "ana 1.5"; do dash ./report.sh $args 2>&1 >/dev/null; echo "status $?"; done; dash ./report.sh ana "" 2>&1 >/dev/null; echo "status $?"; dash ./report.sh ana 2>&1 >/dev/null; echo "status $?"
    expect: |
      report.sh: not a number: x
      status 2
      report.sh: not a number: -3
      status 2
      report.sh: not a number: 1.5
      status 2
      report.sh: not a number:
      status 2
      usage: report.sh NAME SCORE...
      status 2
solution: |
  cd ~/lab/scripting-in-depth/portable-scripts
  cat > report.sh <<'EOF'
  #!/bin/sh
  # report.sh NAME SCORE...: NAME in capitals, the scores, and their average
  if [ $# -lt 2 ]; then
    echo "usage: report.sh NAME SCORE..." >&2
    exit 2
  fi
  name=$(printf '%s' "$1" | tr '[:lower:]' '[:upper:]')
  shift
  total=0
  for s in "$@"; do
    case $s in
      ''|*[!0-9]*)
        echo "report.sh: not a number: $s" >&2
        exit 2
        ;;
    esac
    total=$((total + s))
  done
  printf 'name:\t%s\n' "$name"
  echo "scores: $*"
  echo "average: $((total / $#))"
  EOF
```

```task
id: ps-names
title: A script and its library, under sh
goal: |
  `~/lab/scripting-in-depth/portable-scripts/names.sh NAME...` prints `not portable: NAME` for each NAME that `pathchk -p -P` rejects, and ends with status 1 if there was one. It loads its function `portable` from `checks.sh`, in its own folder. Both were written for Bash, and `names.sh` only works when it is run from that folder. Make them POSIX `sh`:

  - `names.sh` starts with `#!/bin/sh`, and works under `sh` from any folder, its own too.
  - A NAME that passes prints nothing. When every NAME passes, the status is 0. With no NAME: `usage: names.sh NAME...` on standard error, and status 2.
  - `shellcheck -s sh names.sh checks.sh`, run in that folder, finds nothing.
setup: |
  mkdir -p /home/learner/lab/scripting-in-depth/portable-scripts
  cd /home/learner/lab/scripting-in-depth/portable-scripts && rm -f names.sh checks.sh
  printf '%s\n' '# checks.sh: portable NAME says "not portable: NAME" when NAME is not a portable file name' 'function portable {' '  if ! pathchk -p -P -- "$1" &> /dev/null; then' '    echo "not portable: $1"' '    return 1' '  fi' '}' > checks.sh
  printf '%s\n' '#!/bin/bash' '# names.sh NAME...: say which NAMEs are not portable file names' 'source checks.sh' 'if [[ $# == 0 ]]; then' '  echo "usage: names.sh NAME..." >&2' '  exit 2' 'fi' 'bad=0' 'for n in "$@"; do' '  portable "$n" || bad=1' 'done' 'exit $bad' > names.sh && chmod 755 names.sh
hints:
  - '`shellcheck -s sh names.sh checks.sh` shows each Bash feature, in both files.'
  - 'The `&>` in `checks.sh` makes every NAME look not portable under `sh`. Write `> /dev/null 2>&1`.'
  - '`. "$(dirname "$0")/checks.sh"` loads the file from the folder `names.sh` is in, wherever it is run from.'
checks:
  - name: from another folder, the right names are reported
    run: |-
      cd /tmp && sh /home/learner/lab/scripting-in-depth/portable-scripts/names.sh notes.txt "my file.txt" -x a-very-long-file-name.txt ok_2.txt 2>&1; echo "status $?"
    expect: |
      not portable: my file.txt
      not portable: -x
      not portable: a-very-long-file-name.txt
      status 1
  - name: names that pass, from its own folder and another, and no names
    run: |-
      cd /home/learner/lab/scripting-in-depth/portable-scripts && sh names.sh notes.txt 2>&1; echo "status $?"; cd /tmp && sh /home/learner/lab/scripting-in-depth/portable-scripts/names.sh notes.txt ok_2.txt 2>&1; echo "status $?"; sh /home/learner/lab/scripting-in-depth/portable-scripts/names.sh 2>&1 >/dev/null; echo "status $?"
    expect: |
      status 0
      status 0
      usage: names.sh NAME...
      status 2
  - name: it is a sh script, and ShellCheck finds nothing in either file
    run: |-
      cd /home/learner/lab/scripting-in-depth/portable-scripts && head -n 1 names.sh && shellcheck --norc -s sh names.sh checks.sh; echo "status $?"
    expect: |
      #!/bin/sh
      status 0
solution: |
  cd ~/lab/scripting-in-depth/portable-scripts
  cat > checks.sh <<'EOF'
  # checks.sh: portable NAME says "not portable: NAME" when NAME is not a portable file name
  portable() {
    if ! pathchk -p -P -- "$1" > /dev/null 2>&1; then
      echo "not portable: $1"
      return 1
    fi
  }
  EOF
  cat > names.sh <<'EOF'
  #!/bin/sh
  # names.sh NAME...: say which NAMEs are not portable file names
  . "$(dirname "$0")/checks.sh"
  if [ $# -eq 0 ]; then
    echo "usage: names.sh NAME..." >&2
    exit 2
  fi
  bad=0
  for n in "$@"; do
    portable "$n" || bad=1
  done
  exit $bad
  EOF
```

```task
id: ps-upper
title: Clean up under sh, when a signal stops the script
goal: |
  `~/lab/scripting-in-depth/portable-scripts/upper.sh FILE` is a `sh` script that changes FILE to capitals in place, through a temporary file. Its trap removes the temporary file when the script ends, except when a signal stops it: under `sh`, a signal ends it without running the EXIT trap. Fix it:

  - Under `sh`, the temporary file is gone however the script ends: when it worked, when it failed, and when `INT` or `TERM` stopped it.
  - Stopped by `INT`, it ends with status 130, and by `TERM`, with 143.
  - It still works, and it stays a `#!/bin/sh` script that ShellCheck finds nothing in.

  For the checks, `fake/mktemp` in that folder runs the real `mktemp` and notes each name it made in `fake/calls.txt`. `wait.fifo` is a named pipe: reading it waits until something writes to it, so `upper.sh wait.fifo` waits until it is stopped.
setup: |
  mkdir -p /home/learner/lab/scripting-in-depth/portable-scripts
  cd /home/learner/lab/scripting-in-depth/portable-scripts && rm -rf upper.sh fake wait.fifo t.txt && mkdir fake && printf '%s\n' '#!/bin/sh' '# fake/mktemp: the real mktemp, noting each name it made in calls.txt beside it' 'p=$(/usr/bin/mktemp "$@") || exit' 'echo "$p" >> "$(dirname "$0")/calls.txt"' 'echo "$p"' > fake/mktemp && chmod 755 fake/mktemp && mkfifo wait.fifo
  printf '%s\n' '#!/bin/sh' '# upper.sh FILE: change FILE to capitals, in place' 'set -eu' 'tmp=$(mktemp)' "trap 'rm -f -- \"\$tmp\"' EXIT" "tr '[:lower:]' '[:upper:]' < \"\$1\" > \"\$tmp\"" 'cat "$tmp" > "$1"' > upper.sh && chmod 755 upper.sh
hints:
  - 'Try it: `timeout --preserve-status 1 sh ./upper.sh wait.fifo; echo "status $?"`, then `ls /tmp/tmp.*`.'
  - 'A trap for each signal that calls `exit` makes `sh` end the normal way, and that runs the EXIT trap.'
  - '`trap ''exit 130'' INT` and `trap ''exit 143'' TERM`, after the EXIT trap.'
checks:
  - name: it still works, and is still a clean sh script
    run: |-
      cd /home/learner/lab/scripting-in-depth/portable-scripts && printf '%s\n' "abc" "Def 1" > t.txt && sh ./upper.sh t.txt; echo "status $?"; cat t.txt; head -n 1 upper.sh; shellcheck --norc upper.sh; echo "shellcheck $?"
    expect: |
      status 0
      ABC
      DEF 1
      #!/bin/sh
      shellcheck 0
  - name: stopped by TERM, status 143 and nothing left behind
    run: |-
      cd /home/learner/lab/scripting-in-depth/portable-scripts && rm -f fake/calls.txt && PATH=$PWD/fake:$PATH timeout --preserve-status -s TERM 1 sh ./upper.sh wait.fifo 2>/dev/null; echo "status $?"; [ -s fake/calls.txt ] && echo "mktemp made its file"; while read -r p; do [ -e "$p" ] && echo "left behind: $p"; done < fake/calls.txt; echo "checked"
    expect: |
      status 143
      mktemp made its file
      checked
  - name: stopped by INT, status 130 and nothing left behind
    run: |-
      cd /home/learner/lab/scripting-in-depth/portable-scripts && rm -f fake/calls.txt && PATH=$PWD/fake:$PATH timeout --preserve-status -s INT 1 sh ./upper.sh wait.fifo 2>/dev/null; echo "status $?"; [ -s fake/calls.txt ] && echo "mktemp made its file"; while read -r p; do [ -e "$p" ] && echo "left behind: $p"; done < fake/calls.txt; echo "checked"
    expect: |
      status 130
      mktemp made its file
      checked
  - name: a FILE that cannot be read fails, and leaves nothing behind
    run: |-
      cd /home/learner/lab/scripting-in-depth/portable-scripts && rm -f fake/calls.txt && PATH=$PWD/fake:$PATH sh ./upper.sh nowhere.txt 2>/dev/null; [ $? -ne 0 ] && echo "it failed"; [ -s fake/calls.txt ] && echo "mktemp made its file"; while read -r p; do [ -e "$p" ] && echo "left behind: $p"; done < fake/calls.txt; echo "checked"
    expect: |
      it failed
      mktemp made its file
      checked
solution: |
  cd ~/lab/scripting-in-depth/portable-scripts
  cat > upper.sh <<'EOF'
  #!/bin/sh
  # upper.sh FILE: change FILE to capitals, in place
  set -eu
  tmp=$(mktemp)
  trap 'rm -f -- "$tmp"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  tr '[:lower:]' '[:upper:]' < "$1" > "$tmp"
  cat "$tmp" > "$1"
  EOF
```
