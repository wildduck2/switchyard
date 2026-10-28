---
id: if-and-case
title: if and case
summary: "if runs a list of commands and picks a branch by its exit status: then for 0, elif to try another list, else for the rest, and fi to end. Write if on one line and in a script, see why if [ false ] is true, send errors to standard error with a status, and guard a script with || exit. Then case matches one word against glob patterns, top to bottom, with | for choices, ;; to end a branch and *) for the rest, and ;& and ;;& to go on to the next."
minutes: 40
objectives:
  - Branch with `if`, `then`, `elif`, `else` and `fi` on the exit status of any command, and say what status `if` itself gives
  - Guard a script with `&&`, `||` and `exit`, with errors on standard error
  - Branch on a word with `case`, glob patterns, `|`, `;;` and `*)`, and go on with `;&` and `;;&`
sources:
  - title: "Bash Reference Manual: Conditional Constructs"
    url: https://www.gnu.org/software/bash/manual/html_node/Conditional-Constructs.html
  - title: "POSIX Shell Command Language: Compound Commands"
    url: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html#tag_19_09_04
  - title: "LPIC-1 objective 105.2"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "BashGuide: Tests and Conditionals"
    url: https://mywiki.wooledge.org/BashGuide/TestsAndConditionals
    kind: article
    note: "if, the tests and case, with the mistakes beginners make and why they go wrong."
  - title: "ShellCheck SC2164"
    url: https://www.shellcheck.net/wiki/SC2164
    kind: reference
    note: "Why cd in a script wants || exit after it, and what happens without it."
---

## if

**`if LIST; then COMMANDS; fi`** runs `LIST`, and when its exit status is 0 runs `COMMANDS`. `LIST` is any command, or several, and the last one's status decides. A test from the last lesson is the usual list, but any command will do:

```console runnable
$ mkdir -p ~/lab/scripting-basics/if-and-case; cd ~/lab/scripting-basics/if-and-case

$ if grep -q '^learner:' /etc/passwd; then echo "learner has an account"; fi
learner has an account

$ if [ -d /etc ]; then echo "a folder"; else echo "not a folder"; fi
a folder

$ if ! id ana > /dev/null 2>&1; then echo "there is no ana"; fi
there is no ana
```

**`else`** gives the commands for any other status, and **`!`** before the list turns its status round. `if` reads a status, not output: `grep -q` prints nothing, and its status said whether a line matched. In a script, each part goes on its own line, and the `;` before `then` is then a newline. Commands inside are indented two spaces, by custom:

```sh runnable
cat > look.sh <<'EOF'
#!/bin/bash
# look.sh PATH: says what is there
if [ ! -e "$1" ]; then
  echo "$1: nothing there" >&2
  exit 1
elif [ -d "$1" ]; then
  echo "$1 is a folder"
elif [ -s "$1" ]; then
  echo "$1 is a file of $(wc -c < "$1") bytes"
else
  echo "$1 is an empty file"
fi
EOF
chmod +x look.sh
touch empty.txt
echo 'twelve bytes' > note.txt
```

```console runnable
$ ./look.sh /etc; ./look.sh note.txt; ./look.sh empty.txt
/etc is a folder
note.txt is a file of 13 bytes
empty.txt is an empty file

$ ./look.sh nowhere; echo "status $?"
nowhere: nothing there
status 1
```

**`elif LIST; then`** is tried only when every list before it failed, and there can be any number of them. `twelve bytes` is 12 characters, and `echo` added a newline, so 13. The first list whose status is 0 picks its branch, and only that one runs; then the script goes on after `fi`:

```figure if-case-flow
Two flows. The top one is if. The if's list runs first; when its exit status is 0, the then commands under it run. When it is not 0, the elif's list runs, and a status of 0 there runs the elif's then commands. When that is not 0 too, the else commands run. Whichever branch ran, the script goes on after fi; only one branch ever runs. The bottom one is case. The word after case, here $answer, is matched against each pattern in turn: y|yes), then n|no), then *), which matches anything. The first pattern that matches runs its commands up to ;;, and the script goes on after esac. A pattern that does not match passes the word down to the next one.
```

`>&2` sent the error to standard error, from [[text-processing]], and `exit 1` ended the script with a status that says it failed. An error message goes there so that it shows in the terminal even when the output is in a pipe or a file:

```console runnable
$ ./look.sh nowhere > out.txt; wc -c < out.txt
nowhere: nothing there
0
```

### What if itself returns

`if`'s own status is the status of the last command in the branch that ran, or 0 when no branch ran. A branch needs at least one command, and **`:`**, which does nothing and succeeds, holds the place:

```console runnable
$ if false; then echo never; fi; echo "status $?"
status 0

$ if true; then fi
bash: syntax error near unexpected token `fi'

$ if true; then :; fi; echo "status $?"
status 0
```

### The list is a command

`if` runs its list. `[ false ]` is a test of the string `false`, which is not empty, and `$var` alone runs whatever the variable holds:

```console runnable
$ if [ false ]; then echo "[ false ] is true"; fi
[ false ] is true

$ ok=false; if $ok; then echo yes; else echo "ran the command false"; fi
ran the command false

$ if (( 3 > 2 )) && [[ $HOME == /home/* ]]; then echo "both"; fi
both
```

A variable that holds `true` or `false` works as a flag in `if $ok`, but only while it holds a command's name; `[ "$ok" = yes ]` says what it means. A list can join tests with `&&` and `||`, and use `(( ))` for numbers.

## Guards with &&, || and exit

For a single command, `&&` and `||` do what a short `if` does. A script checks what it needs at the top and stops at once when it is missing:

```sh runnable
cat > count.sh <<'EOF'
#!/bin/bash
# count.sh FOLDER: counts the entries in a folder
[ $# -eq 1 ] || { echo "usage: count.sh FOLDER" >&2; exit 2; }
cd "$1" || exit 1
echo "$(find . -mindepth 1 -maxdepth 1 -printf x | wc -c) entries in $PWD"
EOF
chmod +x count.sh
```

```console runnable
$ ./count.sh /etc/skel
3 entries in /etc/skel

$ ./count.sh; echo "status $?"
usage: count.sh FOLDER
status 2

$ ./count.sh /root; echo "status $?"
./count.sh: line 4: cd: /root: Permission denied
status 1
```

- `find . -mindepth 1 -maxdepth 1 -printf x`, from [[files-and-directories]], prints one `x` for each entry in the folder, hidden ones too, and none for `.` itself, so `wc -c` counts the entries. `/etc/skel` holds only hidden files, the ones copied into a new user's home. `ls | wc -l` counts lines, and a name can hold a newline; ShellCheck warns about reading `ls` in a script (SC2012).
- `{ …; }` groups two commands, so `||` runs both: the message and the `exit`. The `;` before `}` is needed.
- `cd "$1" || exit 1` stops when `cd` fails. Without it, the script would count the folder it was started in and say nothing was wrong. `cd` printed its own message. Status 2 for a wrong command line and 1 for a failure is the custom most commands follow.

## case

**`case WORD in PATTERN) COMMANDS ;; … esac`** matches one word against glob patterns, from the top down, and runs the commands of the first that matches, up to **`;;`**. **`|`** separates patterns that lead to the same commands, and **`*)`**, which matches anything, comes last to catch the rest. It ends with **`esac`**, `case` backwards, as `fi` is `if` backwards; the lower half of the figure above shows it:

```sh runnable
cat > answer.sh <<'EOF'
#!/bin/bash
# answer.sh ANSWER: reads a yes or a no
case ${1,,} in
  y|yes)
    echo "going ahead"
    ;;
  n|no)
    echo "stopping"
    ;;
  "")
    echo "no answer given"
    ;;
  *)
    echo "answer yes or no, not $1"
    ;;
esac
EOF
chmod +x answer.sh
```

```console runnable
$ ./answer.sh Y; ./answer.sh no; ./answer.sh ''; ./answer.sh maybe
going ahead
stopping
no answer given
answer yes or no, not maybe
```

`${1,,}` put the word in lower case first, so the patterns cover `Y`, `YES` and `Yes`. `""` matched an empty word. The patterns are globs, the same as in `[[ == ]]`, with `*`, `?` and `[…]`; quoted, a pattern is plain text. The word is matched as it is, without word splitting, so it needs no quotes:

```console runnable
$ case $BASH_VERSION in 5.*) echo "Bash 5, $BASH_VERSION" ;; 4.*) echo "Bash 4" ;; *) echo "something else" ;; esac
Bash 5, 5.3.9(1)-release

$ f='my notes.TXT'; case $f in *.[tT][xX][tT]) echo "a text file" ;; *) echo "not text" ;; esac
a text file

$ case report.txt in *) echo "anything" ;; *.txt) echo "a .txt" ;; esac
anything
```

The order matters: `*)` came first in the last one, and `*.txt)` was never tried. A short branch can go on one line, with `;;` before the next pattern.

### ;& and ;;&

Bash has two more ends for a branch. **`;&`** goes on into the next branch's commands without testing its pattern, and **`;;&`** goes on to test the next patterns:

```console runnable
$ case 3 in [0-9]) echo "one digit" ;;& [3-5]) echo "three to five" ;;& *) echo "and the end" ;; esac
one digit
three to five
and the end

$ case b in a) echo a ;& b) echo b ;& c) echo c ;; d) echo d ;; esac
b
c
```

With `;;&`, each pattern that matched ran its commands. With `;&`, `b` matched, and its `;&` ran `c`'s commands as well, until a `;;`.

### In a #!/bin/sh script

`case` is POSIX, so it works in dash, where `[[` does not, and is the way a `#!/bin/sh` script matches a pattern. `;&` and `;;&` are Bash's:

```console runnable
$ dash -c 'f=photo.jpg; case $f in *.jpg|*.png) echo image ;; *) echo other ;; esac'
image
```

`case`'s own status is the status of the last command it ran, or 0 when no pattern matched, the same as `if`.

## The forms

| Form | Does |
|---|---|
| `if LIST; then …; fi` | runs the commands when `LIST`'s status is 0 |
| `elif LIST; then …` | tried when every list before it failed |
| `else …` | when none did |
| `if ! LIST` | turns the status round |
| `:` | does nothing, succeeds: a branch that does nothing |
| `A \|\| { echo "…" >&2; exit 2; }` | a guard: a message on standard error, and a status |
| `cd "$d" \|\| exit 1` | stop when `cd` fails |
| `case WORD in P1\|P2) …;; *) …;; esac` | the first glob pattern that matches the word |
| `;&`, `;;&` | go on into the next branch; go on testing |

```quiz
id: ic-status
question: "if grep -q error app.log; then echo found; fi . What decides whether found is printed?"
options:
  - "Whether grep prints anything"
  - text: "grep's exit status: 0 when a line matched"
    correct: true
  - "Whether app.log exists"
  - "The number of lines that matched"
explanation: "if runs its list and reads the exit status. grep -q prints nothing; its status is 0 when a line matched."
```

```quiz
id: ic-false
question: "What does  if [ false ]; then echo yes; else echo no; fi  print?"
options:
  - text: "yes"
    correct: true
  - "no"
  - "An error"
  - "Nothing"
explanation: "[ false ] tests whether the string false is empty. It is not, so the test is true. if false; runs the command false, which fails."
```

```quiz
id: ic-empty
question: "Why does  if [ -f x ]; then fi  fail?"
options:
  - "x does not exist"
  - text: "A branch needs at least one command; fi came where one was expected"
    correct: true
  - "then must be on its own line"
  - "-f needs [[ ]]"
explanation: "Bash reports a syntax error near fi. A branch that should do nothing holds the command : instead."
```

```quiz
id: ic-order
question: "What does  case notes.txt in *.txt) echo text ;; notes*) echo notes ;; esac  print?"
options:
  - text: "text"
    correct: true
  - "notes"
  - "text, then notes"
  - "Nothing"
explanation: "The patterns are tried from the top, and the first that matches runs. With ;;& in place of the first ;; it would go on and print notes too."
```

```quiz
id: ic-guard
question: "A script has  cd \"$1\"  with nothing after it, and $1 does not exist. What happens next?"
options:
  - "The script stops"
  - text: "cd prints an error, and the script goes on in the folder it was already in"
    correct: true
  - "The script waits"
  - "The folder is made"
explanation: "A failed command does not stop a script by itself. cd \"$1\" || exit 1 stops it."
```

```mistakes
- **`if [ false ]`.** It tests a string, and is true. Write `if false`, or compare: `[ "$ok" = yes ]`.
- **`if $(command)`.** That runs the command's output as a new command. `if command` reads its status.
- **An empty branch.** `then fi` is a syntax error. Put `:` in it.
- **`else if`.** It starts a second `if`, which needs its own `fi`. Write `elif`.
- **`*)` before other patterns.** It matches everything, so the ones after it never run. Put it last.
- **No `;;`.** A branch without it runs into the next pattern as a syntax error. End every branch.
- **`cd` with nothing after it.** When it fails, the script goes on in the wrong folder. Write `cd "$d" || exit 1`.
- **Errors on standard output.** They go into the pipe or the file with the results. Write `echo "…" >&2`, and `exit` with a status that is not 0.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/scripting-basics/if-and-case`.

```task
id: ic-grade
title: A score into a grade
goal: |
  Write `~/lab/scripting-basics/if-and-case/grade.sh`, an executable Bash script that takes a score, a whole number from 0 to 100, and prints its grade: `A` for 90 to 100, `B` for 75 to 89, `C` for 50 to 74 and `F` below 50. Given anything else, such as `101`, `-1`, `abc` or nothing, it prints `not a score: ` and what it was given to standard error, prints nothing to standard output, and exits with status 2.
setup: |
  mkdir -p /home/learner/lab/scripting-basics/if-and-case
  cd /home/learner/lab/scripting-basics/if-and-case && rm -f grade.sh
hints:
  - 'Check the score first: `[[ $1 =~ ^[0-9]+$ ]]` for digits, and `(( $1 <= 100 ))`.'
  - '`if (( $1 >= 90 )); then … elif (( $1 >= 75 )); then …` takes the highest grade first.'
  - '`echo "not a score: $1" >&2` and `exit 2` for the rest.'
checks:
  - name: every grade, at each edge
    run: cd /home/learner/lab/scripting-basics/if-and-case && for s in 100 90 89 75 74 50 49 0; do ./grade.sh "$s" 2>&1; done | paste -sd ' ' -
    expect: A A B B C C F F
  - name: not a score gives status 2 and nothing on standard output
    run: cd /home/learner/lab/scripting-basics/if-and-case && for s in 101 -1 abc '' 7.5; do out=$(./grade.sh "$s" 2>/dev/null); st=$?; printf '%s[%s] ' "$st" "$out"; done
    expect: 2[] 2[] 2[] 2[] 2[]
  - name: the error names what it was given
    run: cd /home/learner/lab/scripting-basics/if-and-case && ./grade.sh abc 2>&1 >/dev/null; ./grade.sh 101 2>&1 >/dev/null
    expect: |
      not a score: abc
      not a score: 101
solution: |
  cd ~/lab/scripting-basics/if-and-case
  cat > grade.sh <<'EOF'
  #!/bin/bash
  if ! [[ $1 =~ ^[0-9]+$ ]] || (( $1 > 100 )); then
    echo "not a score: $1" >&2
    exit 2
  fi
  if (( $1 >= 90 )); then
    echo A
  elif (( $1 >= 75 )); then
    echo B
  elif (( $1 >= 50 )); then
    echo C
  else
    echo F
  fi
  EOF
  chmod +x grade.sh
  ./grade.sh 82
```

```task
id: ic-kind
title: What kind of file?
goal: |
  Write `~/lab/scripting-basics/if-and-case/kind.sh`, an executable Bash script that prints a line for each name it is given, `NAME: KIND`, where KIND comes from the end of the name, in upper or lower case: `image` for `.jpg`, `.jpeg`, `.png` and `.gif`; `archive` for `.tar`, `.tar.gz`, `.tgz` and `.zip`; `text` for `.txt` and `.md`; and `other` for anything else. `./kind.sh a.jpg notes.MD` prints `a.jpg: image` and `notes.MD: text`.
setup: |
  mkdir -p /home/learner/lab/scripting-basics/if-and-case
  cd /home/learner/lab/scripting-basics/if-and-case && rm -f kind.sh
hints:
  - '`for f in "$@"; do … done` takes each name in turn.'
  - '`case ${f,,} in *.jpg|*.jpeg|*.png|*.gif) …` matches the name in lower case.'
  - 'End with `*)` for the names nothing else matched.'
checks:
  - name: one of each kind
    run: cd /home/learner/lab/scripting-basics/if-and-case && ./kind.sh a.jpg backup.tar.gz notes.md data.bin 2>&1
    expect: |
      a.jpg: image
      backup.tar.gz: archive
      notes.md: text
      data.bin: other
  - name: upper case, and names with spaces
    run: cd /home/learner/lab/scripting-basics/if-and-case && ./kind.sh B.PNG 'my photo.JPEG' 'Old Site.ZIP' README.TXT 2>&1
    expect: |
      B.PNG: image
      my photo.JPEG: image
      Old Site.ZIP: archive
      README.TXT: text
  - name: the rest of the endings, and names with none
    run: cd /home/learner/lab/scripting-basics/if-and-case && ./kind.sh x.gif y.tgz z.tar README gif notes.txt.bak 2>&1
    expect: |
      x.gif: image
      y.tgz: archive
      z.tar: archive
      README: other
      gif: other
      notes.txt.bak: other
solution: |
  cd ~/lab/scripting-basics/if-and-case
  cat > kind.sh <<'EOF'
  #!/bin/bash
  for f in "$@"; do
    case ${f,,} in
      *.jpg|*.jpeg|*.png|*.gif) kind=image ;;
      *.tar|*.tar.gz|*.tgz|*.zip) kind=archive ;;
      *.txt|*.md) kind=text ;;
      *) kind=other ;;
    esac
    echo "$f: $kind"
  done
  EOF
  chmod +x kind.sh
  ./kind.sh a.jpg notes.MD
```

```task
id: ic-notes
title: A notes command
goal: |
  Write `~/lab/scripting-basics/if-and-case/notes.sh`, an executable Bash script that keeps notes in `notes.txt` in the folder it is run from. `./notes.sh add WORDS…` adds a line with the words after `add`; `./notes.sh list` prints the notes; `./notes.sh clear` empties the file. Any other command, no command, or `add` with no words, prints `usage: notes.sh add TEXT | list | clear` to standard error, changes nothing, and exits with status 2.
setup: |
  mkdir -p /home/learner/lab/scripting-basics/if-and-case
  cd /home/learner/lab/scripting-basics/if-and-case && rm -f notes.sh notes.txt
hints:
  - 'Keep `$1` in a variable, then `shift`: what is left in `"$*"` is the note, as one line.'
  - '`case $cmd in add) …;; list) …;; clear) …;; *) …;; esac`.'
  - '`>> notes.txt` adds a line; `: > notes.txt` empties the file.'
checks:
  - name: add two notes and list them
    run: cd /home/learner/lab/scripting-basics/if-and-case && ./notes.sh clear && ./notes.sh add buy milk && ./notes.sh add 'call ana' && ./notes.sh list 2>&1
    expect: |
      buy milk
      call ana
  - name: clear leaves nothing to list
    run: |-
      cd /home/learner/lab/scripting-basics/if-and-case && ./notes.sh add something && ./notes.sh clear && { ./notes.sh list 2>&1; echo "[end]"; }
    expect: "[end]"
  - name: a wrong command, none, or add with no words, gives status 2
    run: cd /home/learner/lab/scripting-basics/if-and-case && ./notes.sh remove 2>/dev/null; a=$?; ./notes.sh 2>/dev/null; b=$?; ./notes.sh add 2>/dev/null; c=$?; echo "$a $b $c"
    expect: 2 2 2
  - name: the usage is on standard error, and nothing changes
    run: cd /home/learner/lab/scripting-basics/if-and-case && ./notes.sh clear && ./notes.sh add kept && ./notes.sh remove 2>&1 >/dev/null; ./notes.sh add 2>/dev/null; ./notes.sh list 2>&1
    expect: |
      usage: notes.sh add TEXT | list | clear
      kept
solution: |
  cd ~/lab/scripting-basics/if-and-case
  cat > notes.sh <<'EOF'
  #!/bin/bash
  cmd=$1
  shift
  case $cmd in
    add)
      if [ $# -eq 0 ]; then
        echo "usage: notes.sh add TEXT | list | clear" >&2
        exit 2
      fi
      echo "$*" >> notes.txt
      ;;
    list)
      cat notes.txt
      ;;
    clear)
      : > notes.txt
      ;;
    *)
      echo "usage: notes.sh add TEXT | list | clear" >&2
      exit 2
      ;;
  esac
  EOF
  chmod +x notes.sh
  ./notes.sh add buy milk
  ./notes.sh list
```
