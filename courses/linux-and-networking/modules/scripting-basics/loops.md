---
id: loops
title: Loops
summary: "for runs its commands once for each word in a list: words you write, a brace range, the names a glob matches, or a script's arguments. while runs them for as long as a command succeeds, and until for as long as it fails, with sleep to wait between rounds. Read a file line by line with while IFS= read -r, split each line into fields, and avoid the pipe that loses the variables. Leave a loop with break, skip a round with continue, and answer a command's questions with yes."
minutes: 45
objectives:
  - Loop over words, brace ranges, glob matches and arguments with `for`, and handle a glob that matches nothing
  - Repeat while a command succeeds or until it does with `while` and `until`, and wait between rounds with `sleep`
  - Read a file line by line and field by field with `while IFS= read -r`, keeping spaces, backslashes and a last line without a newline
  - Leave or skip with `break` and `continue`, redirect a whole loop, and answer prompts with `yes`
sources:
  - title: "Bash Reference Manual: Looping Constructs"
    url: https://www.gnu.org/software/bash/manual/html_node/Looping-Constructs.html
  - title: "Bash Reference Manual: Bourne Shell Builtins (break, continue)"
    url: https://www.gnu.org/software/bash/manual/html_node/Bourne-Shell-Builtins.html
  - title: "Bash Reference Manual: Bash Builtins (read)"
    url: https://www.gnu.org/software/bash/manual/html_node/Bash-Builtins.html
  - title: "LPIC-1 objective 105.2"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "BashFAQ 001: How can I read a file line by line?"
    url: https://mywiki.wooledge.org/BashFAQ/001
    kind: article
    note: "Every form of while read, what IFS= and -r change, fields, and the last line with no newline."
  - title: "Bash Pitfalls"
    url: https://mywiki.wooledge.org/BashPitfalls
    kind: article
    note: "The first entries are for f in $(ls) and its relatives, with the loop to write instead."
---

## for

**`for NAME in WORDS; do COMMANDS; done`** sets the variable `NAME` to each word in turn and runs the commands once for each. The words go through the usual expansions first, so quotes keep two words together:

```console runnable
$ mkdir -p ~/lab/scripting-basics/loops; cd ~/lab/scripting-basics/loops

$ for fruit in apple 'blood orange' cherry; do echo "I like $fruit"; done
I like apple
I like blood orange
I like cherry

$ echo "after the loop, fruit is $fruit"
after the loop, fruit is cherry
```

The variable keeps the last word when the loop ends. In a script, `for … ; do` is usually one line, with the body indented under it and `done` on a line of its own, as with `if` and `fi`.

### Ranges

A brace range from [[the-command-line]] writes a list of numbers or letters, with leading zeros and a step when you ask for them. It is expanded before the variables are, so it cannot hold one; `seq` or the `for (( ))` loop from the arithmetic lesson of this module take a variable:

```console runnable
$ echo {1..5} {01..03} {a..e} {0..20..5}
1 2 3 4 5 01 02 03 a b c d e 0 5 10 15 20

$ n=3; echo {1..$n}
{1..3}

$ n=3; for i in $(seq "$n"); do echo "step $i of $n"; done
step 1 of 3
step 2 of 3
step 3 of 3
```

### Files

A glob gives `for` the names it matches, sorted, each one a single word however many spaces it has. That is the way to loop over files:

```sh runnable
touch a.txt 'b c.txt' notes.md
```

```console runnable
$ for f in *.txt; do echo "found: $f"; done
found: a.txt
found: b c.txt

$ for f in *.log; do echo "found: $f"; done
found: *.log
```

A glob that matches nothing stays as it is, as the globbing lesson of [[the-command-line]] showed, so the loop ran once with `f` set to `*.log`. Skip a name that is not there, or turn on `nullglob`, under which a glob that matches nothing gives no words, and the loop runs no times:

```console runnable
$ for f in *.log; do [ -e "$f" ] || continue; echo "found: $f"; done

$ shopt -s nullglob; for f in *.log; do echo "found: $f"; done; shopt -u nullglob
```

Both printed nothing. `continue`, below, goes on to the next word. Looping over `ls`'s output instead splits each name at its spaces:

```console runnable
$ for f in $(ls *.txt); do echo "found: $f"; done
found: a.txt
found: b
found: c.txt
```

The same goes for `$(cat file)` and `$(find …)`: a command substitution is split into words at every space, tab and newline, and each word is globbed. Lines are read with `while read`, further down.

### Arguments

`for arg in "$@"` takes a script's arguments one at a time, each whole. `for arg` with no `in` means the same:

```sh runnable
cat > each.sh <<'EOF'
#!/bin/bash
# each.sh ARG...: one numbered line for each argument
n=0
for arg; do
  n=$(( n + 1 ))
  echo "$n: $arg"
done
EOF
chmod +x each.sh
```

```console runnable
$ ./each.sh one 'two words' three
1: one
2: two words
3: three
```

## while and until

**`while LIST; do COMMANDS; done`** runs `LIST`, and runs the commands for as long as its status is 0, testing again before each round. **`until`** is the same with the test turned round: it goes on while the status is not 0. The list is any command, as with `if`:

```console runnable
$ n=1; while (( n <= 3 )); do echo "round $n"; n=$(( n + 1 )); done
round 1
round 2
round 3

$ n=3; until (( n == 0 )); do echo "$n..."; n=$(( n - 1 )); done; echo "lift off"
3...
2...
1...
lift off
```

A loop whose test is false at the start runs no times. `while true` or `while :` runs forever, until a `break` inside it, or until you press Ctrl-C:

```console runnable
$ n=0; while :; do n=$(( n + 1 )); (( n * n > 50 )) && break; done; echo "$n"
8
```

### Waiting with sleep

**`sleep N`** waits `N` seconds. GNU `sleep` takes fractions, `sleep 0.5`, and the endings `s`, `m`, `h` and `d`, `sleep 2m`. A loop that waits for something tests, sleeps, and tests again. This script starts a background job, as in the special parameters lesson of this module, which makes a file a second and a half later:

```sh runnable
cat > wait.sh <<'EOF'
#!/bin/bash
# wait.sh: waits for ready.flag, which appears after a second and a half
rm -f ready.flag
( sleep 1.5; touch ready.flag ) &
until [ -e ready.flag ]; do
  echo "not yet"
  sleep 1
done
echo "ready.flag is here"
EOF
chmod +x wait.sh
```

```console runnable
$ ./wait.sh
not yet
not yet
ready.flag is here
```

It tested at 0 seconds, at 1, and at 2, when the file was there. A loop that waits for something that may never come needs a limit as well, a count of rounds, as the last task here asks for.

## Reading a file line by line

**`read NAME`** reads one line from standard input into a variable, and its status is 0 when it read a line. `while read` loops over every line, with the file sent to the whole loop by a redirection after `done`. Three things change what you get, and this file has each:

```sh runnable
printf '%s\n' 'first line' '  indented line' 'a back\slash' > lines.txt
printf 'no newline at the end' >> lines.txt
```

```console runnable
$ while read line; do echo "[$line]"; done < lines.txt
[first line]
[indented line]
[a backslash]

$ while IFS= read -r line || [ -n "$line" ]; do echo "[$line]"; done < lines.txt
[first line]
[  indented line]
[a back\slash]
[no newline at the end]
```

- **`-r`** keeps backslashes. Without it, `read` takes a backslash as an escape, removes it, and joins a line that ends in one to the next.
- **`IFS=`** keeps spaces at the start and end of the line. `read` removes the characters in `IFS` there, a space, a tab and a newline by default; `IFS=` before `read` empties it for that one command, as in the variables lesson of this module.
- **`|| [ -n "$line" ]`** keeps a last line with no newline. `read` fills the variable but returns 1 there, since it reached the end of the file first, and the loop would stop before that line.

`while IFS= read -r line` is the form to write. The last part is needed only for files that may lack the final newline, such as ones from editors on other systems; `wc -l` does not count that line either.

### Fields

With more than one name, `read` splits the line at the characters in `IFS` and gives each name a field; the last name gets the rest of the line. `IFS=:` splits `/etc/passwd`, and `_` is a name for fields you do not want:

```console runnable
$ head -n 3 /etc/passwd
root:x:0:0:root:/root:/usr/bin/zsh
daemon:x:1:1:daemon:/usr/sbin:/usr/sbin/nologin
bin:x:2:2:bin:/bin:/usr/sbin/nologin

$ while IFS=: read -r user _ uid _ _ home shell; do echo "$user has UID $uid, home $home, shell $shell"; done < <(head -n 3 /etc/passwd)
root has UID 0, home /root, shell /usr/bin/zsh
daemon has UID 1, home /usr/sbin, shell /usr/sbin/nologin
bin has UID 2, home /bin, shell /usr/sbin/nologin
```

`< <(command)`, process substitution from [[text-processing]], gives the loop a command's output as its input.

### The loop that loses its variables

Each part of a pipeline runs in a subshell, as [[text-processing]] showed, and a `while` loop after a `|` is one of those parts. Variables it sets are gone when it ends; with `<` or `< <(…)` the loop runs in your shell:

```console runnable
$ count=0; cat lines.txt | while read -r line; do count=$(( count + 1 )); done; echo "$count"
0

$ count=0; while read -r line; do count=$(( count + 1 )); done < lines.txt; echo "$count"
3
```

It was 3, not 4, since that loop left out the `||` part for the last line.

### Commands that read the loop's input

Every command in the loop's body shares its standard input. A command that reads it takes the lines `read` was going to get:

```console runnable
$ while read -r line; do echo "got: $line; wc saw $(wc -l) more lines"; done < lines.txt
got: first line; wc saw 2 more lines

$ while read -r line; do echo "got: $line; wc saw $(wc -l < /dev/null) more lines"; done < lines.txt
got: first line; wc saw 0 more lines
got: indented line; wc saw 0 more lines
got: a back\slash; wc saw 0 more lines
```

`wc -l` counted the rest of the file, 2 newlines, and the loop had nothing left. Give such a command its own input, `< /dev/null`; `ssh`, which a later module uses, reads standard input in the same way and has `-n` for it.

## break and continue

**`break`** leaves the loop at once, and the script goes on after `done`. **`continue`** ends this round and starts the next one:

```sh runnable
cat > first-big.sh <<'EOF'
#!/bin/bash
# first-big.sh PATH...: names the first file of more than 100 bytes, skipping folders
for f in "$@"; do
  if [ -d "$f" ]; then
    echo "skipping the folder $f"
    continue
  fi
  if [ "$(wc -c < "$f")" -gt 100 ]; then
    echo "first big file: $f"
    break
  fi
  echo "$f is small"
done
EOF
chmod +x first-big.sh
seq 100 > big.txt
```

```console runnable
$ ./first-big.sh lines.txt /etc big.txt each.sh
lines.txt is small
skipping the folder /etc
first big file: big.txt
```

`each.sh` was never looked at. In a loop inside a loop, `break` and `continue` act on the inner one; **`break 2`** and **`continue 2`** act on the one around it:

```console runnable
$ for a in 1 2 3; do for b in 1 2 3 4; do (( a + b == 5 )) && { echo "$a + $b"; break; }; done; done
1 + 4
2 + 3
3 + 2

$ for a in 1 2 3; do for b in 1 2 3 4; do (( a + b == 5 )) && { echo "$a + $b"; break 2; }; done; done
1 + 4
```

## A loop's input and output

A redirection or a pipe after `done` applies to the whole loop, and the file is opened once:

```console runnable
$ for f in *.txt; do echo "$(wc -l < "$f") $f"; done | sort -n
0 a.txt
0 b c.txt
3 lines.txt
100 big.txt

$ for i in 1 2 3; do echo "line $i"; done > three.txt; cat three.txt
line 1
line 2
line 3
```

A loop's own status is the status of the last command its body ran, or 0 when it ran no times.

## yes

**`yes`** prints `y` on a line, again and again, until whatever reads it stops; `yes WORDS` prints the words instead. The pipes lesson of [[text-processing]] used it to show status 141. Piped into a command that asks questions, it answers every one:

```console runnable
$ yes | head -n 2
y
y

$ yes 'all good' | head -n 2
all good
all good

$ touch a.tmp b.tmp; yes | rm -i a.tmp b.tmp 2> /dev/null; ls *.tmp
ls: cannot access '*.tmp': No such file or directory

$ touch c.tmp; yes n | rm -i c.tmp 2> /dev/null; ls *.tmp
c.tmp
```

`rm -i` asks before each file, on standard error, which `2> /dev/null` hid; `yes` said y to both, and `yes n` said no. It answers questions you have not read, so a command's own option, such as `rm -f` or `apt-get -y`, says what you mean more plainly.

## The forms

| Form | Does |
|---|---|
| `for x in a 'b c' d; do …; done` | once for each word |
| `for f in *.txt` | once for each name the glob matches; the pattern itself when none does |
| `[ -e "$f" ] \|\| continue`, `shopt -s nullglob` | skip the pattern that matched nothing |
| `for arg`, `for arg in "$@"` | once for each argument |
| `for i in {1..10}`, `$(seq "$n")`, `for (( … ))` | numbers; braces cannot hold a variable |
| `while LIST`, `until LIST` | while the status is 0; while it is not |
| `while :`, `while true` | forever, until `break` |
| `sleep 1`, `sleep 0.5`, `sleep 2m` | wait |
| `while IFS= read -r line; do …; done < file` | each line, as it is |
| `… \|\| [ -n "$line" ]` | and a last line with no newline |
| `while IFS=: read -r a b rest` | fields; the last name gets the rest |
| `done < <(cmd)` | a command's lines, with variables kept |
| `break`, `continue`, `break 2` | leave; next round; leave the loop around it |
| `done > file`, `done \| cmd` | the whole loop's output |
| `yes`, `yes n` | answer every question |

```quiz
id: lp-glob
question: "A folder has no .log files. What does  for f in *.log; do echo \"$f\"; done  print?"
options:
  - "Nothing"
  - text: "*.log"
    correct: true
  - "An error"
  - "Every file in the folder"
explanation: "A glob that matches nothing stays as it is, so the loop runs once with that word. [ -e \"$f\" ] || continue, or shopt -s nullglob, makes it run no times."
```

```quiz
id: lp-raw
question: "Why is read written with -r in  while IFS= read -r line?"
options:
  - "It reads faster"
  - text: "Without it, read removes backslashes and joins a line ending in one to the next"
    correct: true
  - "It reads the file from the end"
  - "It keeps the spaces at the start of each line"
explanation: "-r keeps backslashes as they are. Keeping the spaces at the ends of the line is what IFS= does."
```

```quiz
id: lp-pipe
question: "n=0; cat names.txt | while read -r x; do n=$((n+1)); done; echo $n . names.txt has 5 lines. What is printed?"
options:
  - "5"
  - text: "0"
    correct: true
  - "1"
  - "An error"
explanation: "The loop after the pipe runs in a subshell, and its n is gone when it ends. done < names.txt runs it in your shell, and prints 5."
```

```quiz
id: lp-until
question: "When does  until grep -q done status.txt; do sleep 5; done  stop?"
options:
  - "After 5 seconds"
  - "When grep fails"
  - text: "When grep finds done in status.txt and returns 0"
    correct: true
  - "Never; until needs a test in [ ]"
explanation: "until goes on while its list fails, and stops at the first status of 0. Any command can be the list."
```

```quiz
id: lp-break
question: "for a in 1 2; do for b in x y; do [ $b = y ] && break; echo \"$a$b\"; done; done . What does it print?"
options:
  - "1x"
  - text: "1x and 2x"
    correct: true
  - "1x, 1y, 2x and 2y"
  - "Nothing"
explanation: "break leaves the inner loop only, so the outer one goes on to 2. break 2 would have printed only 1x."
```

```mistakes
- **`for f in $(ls)` or `$(cat file)`.** The output is split at every space and globbed. Loop over a glob, `for f in *`, and read lines with `while IFS= read -r`.
- **A glob that matches nothing.** The loop runs once with the pattern itself. Add `[ -e "$f" ] || continue`, or `shopt -s nullglob`.
- **`"$f"` without quotes in the body.** A name with a space becomes two arguments. Quote it every time.
- **`read` without `-r`.** Backslashes go missing. Write `read -r`, and `IFS=` to keep spaces at the ends.
- **Losing the last line.** A file with no newline at the end loses it to `while read`. Add `|| [ -n "$line" ]`.
- **`cmd | while read`, then reading the variables.** The loop ran in a subshell. Write `done < file` or `done < <(cmd)`.
- **A command in the body that reads standard input.** It takes the loop's lines. Give it `< /dev/null`, or `ssh -n`.
- **A wait with no limit.** `until [ -e f ]; do sleep 1; done` waits forever when the file never comes. Count the rounds and give up.
- **`{1..$n}`.** Braces are expanded before variables. Use `seq "$n"` or `for (( i = 1; i <= n; i++ ))`.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/scripting-basics/loops`.

```task
id: lp-ext
title: Change an ending
goal: |
  Write `~/lab/scripting-basics/loops/ext.sh`, an executable Bash script that takes two endings, `FROM` and `TO`, and renames each file in the current folder whose name ends in `.FROM` so that it ends in `.TO` instead, printing `OLD -> NEW` for each. Names with spaces work, only the end of a name changes, and when no name matches it prints nothing, changes nothing, and exits 0. In a folder with `a.JPG` and `my trip.JPG`, `../ext.sh JPG jpg` prints `a.JPG -> a.jpg` and `my trip.JPG -> my trip.jpg`.
setup: |
  mkdir -p /home/learner/lab/scripting-basics/loops
  cd /home/learner/lab/scripting-basics/loops && rm -f ext.sh && rm -rf photos && mkdir photos
  cd photos && touch a.JPG 'my trip.JPG' b.png
hints:
  - '`for f in *."$1"; do` loops over the names ending in `.` and the first argument; the quotes keep the argument from being a pattern.'
  - '`${f%."$1"}` is the name without that ending, from the parameter expansion lesson.'
  - '`[ -e "$f" ] || continue` skips the pattern when nothing matched. `mv -- "$f" "$new"` renames.'
checks:
  - name: each match is renamed, spaces too
    run: cd /home/learner/lab/scripting-basics/loops && rm -rf photos && mkdir photos && cd photos && touch a.JPG 'my trip.JPG' b.png && ../ext.sh JPG jpg 2>&1 && ls
    expect: |
      a.JPG -> a.jpg
      my trip.JPG -> my trip.jpg
      a.jpg
      b.png
      my trip.jpg
  - name: no match prints nothing, exits 0 and changes nothing
    run: cd /home/learner/lab/scripting-basics/loops && rm -rf photos && mkdir photos && cd photos && touch b.png && ../ext.sh JPG jpg 2>&1; echo "status $?"; ls
    expect: |
      status 0
      b.png
  - name: only the end of the name changes
    run: cd /home/learner/lab/scripting-basics/loops && rm -rf photos && mkdir photos && cd photos && touch a.txt.txt notes.txt old.txt.bak txt x.TXT && ../ext.sh txt md 2>&1 && ls
    expect: |
      a.txt.txt -> a.txt.md
      notes.txt -> notes.md
      a.txt.md
      notes.md
      old.txt.bak
      txt
      x.TXT
solution: |
  cd ~/lab/scripting-basics/loops
  cat > ext.sh <<'EOF'
  #!/bin/bash
  for f in *."$1"; do
    [ -e "$f" ] || continue
    new="${f%."$1"}.$2"
    mv -- "$f" "$new"
    echo "$f -> $new"
  done
  EOF
  chmod +x ext.sh
  cd photos
  ../ext.sh JPG jpg
```

```task
id: lp-people
title: The people in a passwd file
goal: |
  Write `~/lab/scripting-basics/loops/people.sh`, an executable Bash script that reads a file in the format of `/etc/passwd`, named as its argument, and prints `NAME SHELL` for each account whose UID is from 1000 to 60000, one a line, in the file's order. The comment field may hold spaces, and the last line may have no newline at the end. `accounts.txt` in that folder is one to try it on.
setup: |
  mkdir -p /home/learner/lab/scripting-basics/loops
  cd /home/learner/lab/scripting-basics/loops && rm -f people.sh
  printf '%s\n' 'root:x:0:0:root:/root:/bin/bash' 'ana:x:1001:1001:Ana Lopez,,,:/home/ana:/bin/bash' 'nobody:x:65534:65534:nobody:/nonexistent:/usr/sbin/nologin' > accounts.txt
  printf '%s' 'bo:x:1002:1002:Bo Chen:/home/bo:/bin/zsh' >> accounts.txt
hints:
  - '`while IFS=: read -r name _ uid _ _ _ shell; do … done < "$1"` gives each field a name.'
  - '`(( uid >= 1000 && uid <= 60000 )) || continue` skips the rest.'
  - 'Add `|| [ -n "$name" ]` after `read` for the last line.'
checks:
  - name: the accounts in range, with spaces in the comment field
    run: |-
      cd /home/learner/lab/scripting-basics/loops && printf '%s\n' 'root:x:0:0:root:/root:/bin/bash' 'ana:x:1001:1001:Ana Lopez,,,:/home/ana:/bin/bash' 'nobody:x:65534:65534:nobody:/nonexistent:/usr/sbin/nologin' 'svc:x:999:999::/var/lib/svc:/usr/sbin/nologin' 'bo:x:1002:1002:Bo Chen:/home/bo:/bin/zsh' > t1.txt && ./people.sh t1.txt 2>&1
    expect: |
      ana /bin/bash
      bo /bin/zsh
  - name: 1000 and 60000 are in, 999 and 60001 out, and the last line has no newline
    run: |-
      cd /home/learner/lab/scripting-basics/loops && printf 'a:x:999:1::/h:/bin/sh\nb:x:1000:1::/h:/bin/dash\nc:x:60001:1::/h:/bin/sh\nd:x:60000:1::/h:/bin/bash' > t2.txt && ./people.sh t2.txt 2>&1
    expect: |
      b /bin/dash
      d /bin/bash
  - name: a file named with a space, run from another folder
    run: |-
      cd /home/learner/lab/scripting-basics/loops && printf 'ana:x:1500:1500:,,,:/home/ana:/bin/fish\n' > 'my users.txt' && cd / && /home/learner/lab/scripting-basics/loops/people.sh '/home/learner/lab/scripting-basics/loops/my users.txt' 2>&1
    expect: ana /bin/fish
solution: |
  cd ~/lab/scripting-basics/loops
  cat > people.sh <<'EOF'
  #!/bin/bash
  while IFS=: read -r name _ uid _ _ _ shell || [ -n "$name" ]; do
    (( uid >= 1000 && uid <= 60000 )) || continue
    echo "$name $shell"
  done < "$1"
  EOF
  chmod +x people.sh
  ./people.sh accounts.txt
```

```task
id: lp-wait
title: Wait for a file, but not forever
goal: |
  Write `~/lab/scripting-basics/loops/waitfor.sh`, an executable Bash script that takes a file name and a number of seconds, and checks once a second whether that file exists. As soon as it does, the script prints `FILE is here` and exits 0. When the seconds are up and it is still not there, it prints `gave up on FILE after SECONDS seconds` to standard error and exits 1. `./waitfor.sh never.flag 2` gives up after about 2 seconds.
setup: |
  mkdir -p /home/learner/lab/scripting-basics/loops
  cd /home/learner/lab/scripting-basics/loops && rm -f waitfor.sh here.flag late.flag never.flag
hints:
  - '`until [ -e "$1" ]; do … done` loops while the file is missing.'
  - 'Count the rounds in a variable, and `sleep 1` in each.'
  - 'When the count reaches the limit, `echo "gave up on $1 after $2 seconds" >&2` and `exit 1`.'
checks:
  - name: a file that is there already
    run: cd /home/learner/lab/scripting-basics/loops && touch here.flag && ./waitfor.sh here.flag 5 2>&1; echo "status $?"
    expect: |
      here.flag is here
      status 0
  - name: a file that appears after a second and a half
    run: |-
      cd /home/learner/lab/scripting-basics/loops && rm -f late.flag && s=$(date +%s) && { (sleep 1.5; touch late.flag) & ./waitfor.sh late.flag 10 2>&1; echo "status $?"; } && [ $(( $(date +%s) - s )) -le 4 ] && echo "in time"
    expect: |
      late.flag is here
      status 0
      in time
  - name: giving up, on standard error, with status 1, after about that long
    run: |-
      cd /home/learner/lab/scripting-basics/loops && rm -f never.flag && s=$(date +%s) && ./waitfor.sh never.flag 2 2>&1 >/dev/null; st=$?; t=$(( $(date +%s) - s )); echo "status $st"; [ "$t" -ge 2 ] && [ "$t" -le 4 ] && echo "waited about 2 seconds"
    expect: |
      gave up on never.flag after 2 seconds
      status 1
      waited about 2 seconds
solution: |
  cd ~/lab/scripting-basics/loops
  cat > waitfor.sh <<'EOF'
  #!/bin/bash
  n=0
  until [ -e "$1" ]; do
    if (( n >= $2 )); then
      echo "gave up on $1 after $2 seconds" >&2
      exit 1
    fi
    sleep 1
    n=$(( n + 1 ))
  done
  echo "$1 is here"
  EOF
  chmod +x waitfor.sh
  ./waitfor.sh never.flag 2
```
