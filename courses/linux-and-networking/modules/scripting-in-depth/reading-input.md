---
id: reading-input
title: Reading input
summary: "read takes a line from standard input and puts it in variables, splitting it into fields on the characters in IFS. Read a line whole with IFS= read -r, split it on : or , by setting IFS for that one read, and read words into an array with -a. Ask the person at the terminal with -p, read a password with -s, a single key with -n, and give up after a while with -t. Then keep the terminal and a file apart in a loop that does both, and see why read can drop a character from the end of a line."
minutes: 40
objectives:
  - Read lines and fields with `read`, keep a line whole with `IFS= read -r`, and set `IFS` for one `read`
  - Ask for input with `-p`, read secrets with `-s`, single keys with `-n`, and time out with `-t`
  - Read a file and the terminal in the same loop, and split a line on its first separator safely
sources:
  - title: "Bash Reference Manual: Bash Builtin Commands"
    url: https://www.gnu.org/software/bash/manual/html_node/Bash-Builtins.html
  - title: "Bash Reference Manual: Word Splitting"
    url: https://www.gnu.org/software/bash/manual/html_node/Word-Splitting.html
  - title: "POSIX: read"
    url: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/read.html
resources:
  - title: "BashFAQ 001: reading a file line by line"
    url: https://mywiki.wooledge.org/BashFAQ/001
    kind: article
    note: "Every way a while read loop goes wrong, and IFS= read -r, -d '' and a last line with no newline."
  - title: "BashFAQ 089: a loop that reads from the terminal and a file"
    url: https://mywiki.wooledge.org/BashFAQ/089
    kind: article
    note: "Why a command in a while read loop eats the loop's input, and how to keep them apart."
---

## A line into variables

**`read NAME`** waits for a line on standard input, and puts it in `NAME` without its newline. At the prompt, standard input is the terminal, so it waits for you: type two spaces, `ana maria` and two more spaces, and press Enter:

```console runnable
$ mkdir -p ~/lab/scripting-in-depth/reading-input; cd ~/lab/scripting-in-depth/reading-input

$ read name; echo "[$name]"
  ana maria
[ana maria]
```

The spaces at the two ends are gone. `read` splits the line into fields on the characters in **`IFS`**, the input field separator, which is a space, a tab and a newline unless you change it. With more names than one, each takes a field, and the last takes the rest of the line. A name with no field left is set to the empty string:

```console runnable
$ read first rest <<< "ana maria bo"; echo "first [$first] rest [$rest]"
first [ana] rest [maria bo]

$ read a b c <<< "one two"; echo "a [$a] b [$b] c [$c]"
a [one] b [two] c []

$ read <<< "  both ends  "; echo "REPLY [$REPLY]"
REPLY [  both ends  ]
```

`<<<` is the here-string from [[text-processing]]: it hands `read` the word as its input, which makes `read` easy to try. With no name at all, `read` puts the whole line in **`REPLY`**, and that one keeps its spaces.

### -r, and IFS= for a whole line

Without **`-r`**, `read` treats a backslash as an escape: it takes the backslash out, and a backslash at the end of a line joins the next line on. **`-r`** reads backslashes as plain characters, and is right nearly every time. **`IFS= read -r LINE`**, with `IFS` empty for this `read`, keeps the line exactly as it was:

```console runnable
$ read path <<< 'C:\new\table'; echo "[$path]"
[C:newtable]

$ read -r path <<< 'C:\new\table'; echo "[$path]"
[C:\new\table]

$ printf 'one \\\ntwo\n' | { read line; echo "[$line]"; }
[one two]

$ IFS= read -r line <<< "  both ends  "; echo "[$line]"
[  both ends  ]
```

The `printf` wrote `one \`, a newline and `two`: plain `read` took the backslash as "go on with the next line", and read both. The loops in [[scripting-basics]] used `while IFS= read -r line` to read a file for the same reasons.

`read` returns 0 when it read a line, and 1 when the input ended first. A last line with no newline at its end still sets the name, but `read` returns 1:

```console runnable
$ read x < /dev/null; echo "status $? [$x]"
status 1 []

$ printf 'no newline' | { read -r l; echo "status $? [$l]"; }
status 1 [no newline]
```

That is why a loop over a file is written `while IFS= read -r line || [ -n "$line" ]`, which reads that last line too.

## Fields: IFS for one read

`IFS=: read …` sets `IFS` for that one command, the way `TZ=UTC date` sets a variable for one command in [[scripting-basics]]. The shell's own `IFS` is left as it was. `printf %q`, from the same module, shows it with its tab and newline:

```console runnable
$ IFS=: read -r user _ uid _ <<< "root:x:0:0:root:/root:/bin/bash"; echo "$user has uid $uid"
root has uid 0

$ printf '%q\n' "$IFS"
$' \t\n'

$ IFS=, read -r name city age <<< "ana maria,Porto,31"; echo "$name, $age, from $city"
ana maria, 31, from Porto
```

`_` takes the fields the script does not want; the last `_` took the rest of the line. The two kinds of separator split differently. Spaces, tabs and newlines in `IFS` are trimmed from both ends, and a run of them is one separator. Any other character separates on its own, so two of them in a row have an empty field between them:

```console runnable
$ read -r a b c <<< "x   y"; echo "a [$a] b [$b] c [$c]"
a [x] b [y] c []

$ IFS=, read -r a b c <<< "x,,z"; echo "a [$a] b [$b] c [$c]"
a [x] b [] c [z]

$ IFS=, read -r a b c <<< ",y"; echo "a [$a] b [$b] c [$c]"
a [] b [y] c []
```

### A separator at the end

The last name takes the rest of the line with its separators in it, with one odd rule, which is POSIX's: when the rest is one field followed by one separator, the separator is dropped. A value that ends in `=`, as base64 text often does, loses it:

```console runnable
$ IFS== read -r key value <<< "token=abc=="; echo "[$value]"
[abc==]

$ IFS== read -r key value <<< "token=abc="; echo "[$value]"
[abc]
```

To split a line on its first separator and keep everything after it, read the line whole and cut it with the parameter expansions from [[scripting-basics]]: `${line%%=*}` takes off the longest end that starts with `=`, and `${line#*=}` the shortest start that ends with one:

```console runnable
$ IFS= read -r line <<< "token=abc="; key=${line%%=*}; value=${line#*=}; echo "[$key] [$value]"
[token] [abc=]
```

### Into an array: -a

**`read -a NAME`** puts the fields in an indexed array, the kind the last lesson made, one field to an element. Unlike `words=($line)`, it does no globbing:

```console runnable
$ read -r -a words <<< "a * b"; echo "${#words[@]} words: [${words[1]}]"
3 words: [*]

$ IFS=, read -r -a parts <<< "x,y z,,w"; printf '[%s]\n' "${parts[@]}"
[x]
[y z]
[]
[w]
```

**`-d CHAR`** reads up to CHAR in place of a newline, and **`-d ''`** up to a zero byte, which is how a loop reads `find -print0`'s names. **`-n N`** stops after N characters:

```console runnable
$ read -r -d , first <<< "x,y"; echo "[$first]"
[x]

$ read -r -n 3 start <<< "abcdef"; echo "[$start]"
[abc]
```

## Asking the person at the terminal

**`-p PROMPT`** prints PROMPT, on standard error, before it waits. It prints it only when the input is a terminal: from a file or a pipe, there is nobody to ask. Type `bo`:

```console runnable
$ read -r -p "Your name: " name; echo "Hello, $name"
Your name: bo
Hello, bo

$ read -r -p "Your name: " name <<< cy; echo "Hello, $name"
Hello, cy
```

A prompt has no newline of its own. A default answer is a parameter expansion after the `read`: press Enter alone here, and the port is 8080:

```console runnable
$ read -r -p "Port [8080]: " port; port=${port:-8080}; echo "port $port"
Port [8080]:
port 8080
```

**`-s`** does not show what is typed, for a password. Type `s3cret`; nothing appears, and the `echo` after it ends the prompt's line:

```console runnable
$ read -r -s -p "Password: " pw; echo; echo "${#pw} characters"
Password:
6 characters
```

**`-n 1`** returns after one key, with no Enter. Press `y`:

```console runnable
$ read -r -n 1 -p "Go on? [y/n] " answer; echo; echo "[$answer]"
Go on? [y/n] y
[y]
```

**`-t SECONDS`** gives up after that long, with a status above 128, 142 here. Type nothing for three seconds:

```console runnable
$ read -r -t 3 -p "Quick, a number: " num; s=$?; echo; echo "status $s, num [$num]"
Quick, a number:
status 142, num []
```

**`-e`** reads the line with readline, the editing from [[the-command-line]]: the arrow keys and Tab completion work while you type. **`-i TEXT`** puts TEXT on the line to start with, for `-e` only. Press Enter to take it as it is:

```console runnable
$ read -r -e -i ~/lab -p "Folder: " dir; echo "[$dir]"
Folder: /home/learner/lab
[/home/learner/lab]
```

**`[ -t 0 ]`** tests whether standard input is a terminal, for a script that should ask only when there is someone to answer:

```console runnable
$ [ -t 0 ] && echo terminal || echo "not a terminal"
terminal

$ echo hi | { [ -t 0 ] && echo terminal || echo "not a terminal"; }
not a terminal
```

### Asking until the answer is good

A loop asks again until the answer is one it can use. `-p` and the messages go to standard error, so a script's output is only its result:

```sh runnable
cat > pick.sh <<'EOF'
#!/bin/bash
# pick.sh: asks for a number from 1 to 3 until it gets one, and prints it
while true; do
  read -r -p "Pick 1-3: " n || exit 1
  case $n in
    [1-3]) break ;;
    *) echo "not a number from 1 to 3: $n" >&2 ;;
  esac
done
echo "$n"
EOF
chmod +x pick.sh
```

Type `x`, then `7`, then `2`:

```console runnable
$ choice=$(./pick.sh); echo "you picked $choice"
Pick 1-3: x
not a number from 1 to 3: x
Pick 1-3: 7
not a number from 1 to 3: 7
Pick 1-3: 2
you picked 2
```

`$( )` read only standard output, the `2`; the prompts and the complaints came to the terminal on standard error. `read … || exit 1` ends the script when the input ends, Ctrl-D at the terminal, which would otherwise loop for ever.

## A file and the terminal in one loop

Every command in a `while read` loop gets the loop's standard input, the file. A `read` inside the loop, meant for the person, reads the file's next line instead:

```console runnable
$ printf '%s\n' a b c | while read -r x; do read -r y; echo "$x $y"; done
a b
c
```

The inner `read` took `b`, and found nothing after `c`. **`read -u FD`** reads from another file descriptor: the loop's file goes in on descriptor 3, with `3<`, the redirections of [[text-processing]], and standard input stays the terminal for the questions:

```sh runnable
touch old.log new.log
printf '%s\n' old.log new.log > list.txt
cat > tidy.sh <<'EOF'
#!/bin/bash
# tidy.sh LIST: asks, for each file named in LIST, whether to remove it
while IFS= read -r -u 3 f; do
  read -r -p "Remove $f? [y/n] " answer
  if [ "$answer" = y ]; then
    rm -- "$f" && echo "removed $f"
  fi
done 3< "$1"
EOF
chmod +x tidy.sh
```

Answer `y`, then `n`:

```console runnable
$ ./tidy.sh list.txt; ls *.log
Remove old.log? [y/n] y
removed old.log
Remove new.log? [y/n] n
new.log
```

`ssh` and `ffmpeg` are commands that read standard input as well, and swallow a loop's lines the same way; `< /dev/null` after one keeps it off them.

## The commands

| Command | Does |
|---|---|
| `read NAME…` | a line into names, split on `IFS`; the last takes the rest |
| `read` | the whole line into `REPLY`, spaces and all |
| `IFS= read -r line` | a line exactly as it is |
| `IFS=: read -r a b` | splits on `:` for this read only |
| `read -r -a arr` | the fields into an array |
| `read -d ''`, `-d ,` | up to a zero byte, or a comma |
| `read -n N` | at most N characters, no Enter needed |
| `read -p TEXT` | a prompt, on standard error, at a terminal only |
| `read -s` | does not show what is typed |
| `read -t N` | gives up after N seconds, with a status above 128 |
| `read -e -i TEXT` | readline editing, starting with TEXT |
| `read -u 3 … 3< FILE` | reads FILE on descriptor 3, leaving standard input alone |
| `${line%%=*}`, `${line#*=}` | the part before the first `=`, and everything after it |
| `[ -t 0 ]` | is standard input a terminal |

```quiz
id: ri-fields
question: "read -r a b <<< \"one two three\" . What is b?"
options:
  - "two"
  - text: "two three"
    correct: true
  - "three"
  - "Empty, since there are more words than names"
explanation: "Each name but the last takes one field. The last takes the rest of the line, separators and all."
```

```quiz
id: ri-r
question: "A file has the line  C:\\temp\\new . What does  while read line; do echo \"$line\"; done < file  print?"
options:
  - "C:\\temp\\new"
  - text: "C:tempnew"
    correct: true
  - "C:\\temp"
  - "An error"
explanation: "Without -r, read takes each backslash as an escape and removes it. while IFS= read -r line keeps the line as it is."
```

```quiz
id: ri-ifs
question: "After  IFS=, read -r x y <<< \"1,2\" , what is $IFS in the shell?"
options:
  - "A comma"
  - "Empty"
  - text: "What it was before: a space, a tab and a newline"
    correct: true
  - "A comma and a space"
explanation: "An assignment in front of a command applies to that command only. The shell's IFS never changed."
```

```quiz
id: ri-prompt
question: "A script runs  read -r -p \"Name: \" n . Run as  ./s.sh < names.txt , why is no prompt shown?"
options:
  - "-p needs -e"
  - "The prompt went to standard output"
  - text: "read prints the prompt only when its input is a terminal"
    correct: true
  - "names.txt is empty"
explanation: "From a file there is nobody to ask, so read skips the prompt and reads the line."
```

```quiz
id: ri-loop
question: "while read -r host; do ssh \"$host\" uptime; done < hosts.txt  runs ssh for the first host only. Why?"
options:
  - "ssh ends the loop with its exit status"
  - text: "ssh read the rest of hosts.txt from standard input, which is the loop's"
    correct: true
  - "read needs -u"
  - "hosts.txt needs a newline at the end"
explanation: "Every command in the loop shares its standard input. ssh -n, ssh … < /dev/null, or the file on another descriptor with read -u 3 and 3< hosts.txt keeps it off."
```

```mistakes
- **`read` without `-r`.** Backslashes vanish, and a line ending in one joins the next. Write `read -r`.
- **`read -r line` to keep a line as it is.** The spaces at its ends are trimmed. Write `IFS= read -r line`.
- **`IFS=,` on a line of its own.** It changes splitting for the rest of the script. Put it in front of the one `read`.
- **`IFS== read -r key value` for `key=value` lines.** A value ending in one `=` loses it. Read the line and use `${line%%=*}` and `${line#*=}`.
- **Losing the last line.** A last line with no newline makes `read` return 1. Write `while IFS= read -r line || [ -n "$line" ]`.
- **A prompt on standard output.** It ends up in the caller's `$( )`. `read -p` writes it to standard error.
- **Asking the person inside a `while read` loop.** The question reads the file. Read the file with `read -u 3` and `3< FILE`.
- **A question loop with no way out.** At the end of input, `read` fails every time. Write `read … || exit 1`.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/scripting-in-depth/reading-input`.

```task
id: ri-confirm
title: Yes or no
goal: |
  Write `~/lab/scripting-in-depth/reading-input/confirm.sh`, an executable Bash script. `confirm.sh QUESTION` asks QUESTION, followed by ` [y/n] `, and reads one answer from standard input.

  - `y` or `yes`, in any mix of upper and lower case, ends it with status 0.
  - `n` or `no`, in any case, ends it with status 1.
  - Anything else, an empty line too, prints `please answer y or n` to standard error and asks again.
  - When no answer comes, because the input ends or because 5 seconds pass with nothing, it prints `no answer` to standard error and ends with status 2.

  It prints nothing on standard output: the prompt, too, goes to standard error.
setup: |
  mkdir -p /home/learner/lab/scripting-in-depth/reading-input
  cd /home/learner/lab/scripting-in-depth/reading-input && rm -f confirm.sh
hints:
  - '`read -r -t 5 -p "$1 [y/n] " answer` asks, prints the prompt on standard error, and gives up after 5 seconds.'
  - 'When that `read` fails, the input ended or the time ran out: `echo "no answer" >&2; exit 2`.'
  - '`case $answer in [yY] | [yY][eE][sS]) exit 0 ;; … esac` inside `while true; do … done`.'
checks:
  - name: yes and no, in any case
    run: |-
      cd /tmp && for a in y Y yes YES Yes n N no NO nO; do printf '%s\n' "$a" | /home/learner/lab/scripting-in-depth/reading-input/confirm.sh "Go on?" > /dev/null 2>&1; printf '%s ' "$a=$?"; done; echo
    expect: y=0 Y=0 yes=0 YES=0 Yes=0 n=1 N=1 no=1 NO=1 nO=1
  - name: other answers are asked again, with the message on standard error
    run: |-
      cd /tmp && printf 'maybe\n\nyess\nNo\n' | /home/learner/lab/scripting-in-depth/reading-input/confirm.sh "Go on?" 2>&1 >/dev/null; echo "status $?"
    expect: |
      please answer y or n
      please answer y or n
      please answer y or n
      status 1
  - name: the end of the input is no answer, and nothing goes to standard output
    run: |-
      cd /tmp && /home/learner/lab/scripting-in-depth/reading-input/confirm.sh "Go on?" < /dev/null 2>&1; echo "status $?"; out=$(printf 'y\n' | /home/learner/lab/scripting-in-depth/reading-input/confirm.sh "Go on?" 2>/dev/null); echo "[$out]"
    expect: |
      no answer
      status 2
      []
  - name: five seconds with nothing is no answer
    run: |-
      cd /tmp && { sleep 8; echo y; } | /home/learner/lab/scripting-in-depth/reading-input/confirm.sh "Go on?" 2>&1; echo "status $?"
    expect: |
      no answer
      status 2
solution: |
  cd ~/lab/scripting-in-depth/reading-input
  cat > confirm.sh <<'EOF'
  #!/bin/bash
  # confirm.sh QUESTION: asks until the answer is yes or no; status 0 yes, 1 no, 2 no answer
  while true; do
    if ! read -r -t 5 -p "$1 [y/n] " answer; then
      echo "no answer" >&2
      exit 2
    fi
    case $answer in
      [yY] | [yY][eE][sS]) exit 0 ;;
      [nN] | [nN][oO]) exit 1 ;;
      *) echo "please answer y or n" >&2 ;;
    esac
  done
  EOF
  chmod +x confirm.sh
  echo yes | ./confirm.sh "Go on?"; echo "status $?"
```

```task
id: ri-people
title: Fields from a CSV file
goal: |
  Write `~/lab/scripting-in-depth/reading-input/people.sh`, an executable Bash script. `people.sh FILE` reads a CSV file: its first line is a header, which it skips, and every line after it is `NAME,CITY,AGE`. A field may have spaces and backslashes in it, but no comma. For each line it prints `NAME (AGE) lives in CITY`, or `NAME (AGE) lives somewhere` when CITY is empty. It skips empty lines, and reads a last line that has no newline at its end.
setup: |
  mkdir -p /home/learner/lab/scripting-in-depth/reading-input
  cd /home/learner/lab/scripting-in-depth/reading-input && rm -f people.sh
hints:
  - '`IFS=, read -r name city age` splits one line on commas, for that `read` only.'
  - 'Skip the header with one `read -r _` before the loop, inside a `{ …; } < "$1"` group, or with `tail -n +2`.'
  - '`while IFS=, read -r name city age || [ -n "$name" ]` reads a last line with no newline; `[ -n "$name" ] || continue` skips empty ones.'
checks:
  - name: names and cities with spaces and backslashes, and an empty city
    run: |-
      cd /tmp && printf '%s\n' "name,city,age" "ana maria,Porto,31" 'bo,C:\temp,27' "cy,,40" > /tmp/ri-people.csv && /home/learner/lab/scripting-in-depth/reading-input/people.sh /tmp/ri-people.csv 2>&1; rm -f /tmp/ri-people.csv
    expect: |
      ana maria (31) lives in Porto
      bo (27) lives in C:\temp
      cy (40) lives somewhere
  - name: any header is skipped, an empty line too, and a last line with no newline is read
    run: |-
      cd /tmp && printf 'who,where,years\ndee,Oslo,22\n\ned,Rome,50' > "/tmp/ri people.csv" && /home/learner/lab/scripting-in-depth/reading-input/people.sh "/tmp/ri people.csv" 2>&1; rm -f "/tmp/ri people.csv"
    expect: |
      dee (22) lives in Oslo
      ed (50) lives in Rome
solution: |
  cd ~/lab/scripting-in-depth/reading-input
  cat > people.sh <<'EOF'
  #!/bin/bash
  # people.sh FILE: where each person in a name,city,age CSV file lives
  {
    read -r _
    while IFS=, read -r name city age || [ -n "$name" ]; do
      [ -n "$name" ] || continue
      if [ -n "$city" ]; then
        echo "$name ($age) lives in $city"
      else
        echo "$name ($age) lives somewhere"
      fi
    done
  } < "$1"
  EOF
  chmod +x people.sh
  printf '%s\n' "name,city,age" "ana,Porto,31" > people.csv
  ./people.sh people.csv
```

```task
id: ri-getval
title: A value from a settings file
goal: |
  Write `~/lab/scripting-in-depth/reading-input/getval.sh`, an executable Bash script. `getval.sh KEY FILE` reads a settings file of `key=value` lines and prints the value of the first line whose key is KEY. The key is everything before the first `=`, and the value everything after it: it may have spaces and more `=` in it, and may end in one. Lines that start with `#`, and empty lines, are not settings. KEY must match a whole key: `port` does not match `port2`. When no line has KEY, it prints `KEY not found` to standard error, with the key it was given, and ends with status 1.
setup: |
  mkdir -p /home/learner/lab/scripting-in-depth/reading-input
  cd /home/learner/lab/scripting-in-depth/reading-input && rm -f getval.sh
hints:
  - '`while IFS= read -r line || [ -n "$line" ]` reads each line whole.'
  - '`key=${line%%=*}` and `value=${line#*=}` split it on its first `=`; `IFS== read` would drop a last `=`.'
  - 'Print the value and `exit 0` at the first match; after the loop, the key was not found.'
checks:
  - name: values with spaces, more = signs, and one at the end
    run: |-
      cd /tmp && printf '%s\n' "# settings" "name=ana maria" "token=abc=" "url=https://x.org/?a=1&b=2" 'path=C:\new' > /tmp/ri.conf && for k in name token url path; do /home/learner/lab/scripting-in-depth/reading-input/getval.sh "$k" /tmp/ri.conf 2>&1; done; rm -f /tmp/ri.conf
    expect: |
      ana maria
      abc=
      https://x.org/?a=1&b=2
      C:\new
  - name: whole keys only, the first line wins, and comments are not settings
    run: |-
      cd /tmp && printf '%s\n' "#port=1" "" "port2=2" "port=80" "port=8080" > /tmp/ri.conf && /home/learner/lab/scripting-in-depth/reading-input/getval.sh port /tmp/ri.conf 2>&1; /home/learner/lab/scripting-in-depth/reading-input/getval.sh "#port" /tmp/ri.conf 2>&1; echo "status $?"; rm -f /tmp/ri.conf
    expect: |
      80
      #port not found
      status 1
  - name: a missing key, on standard error, with status 1
    run: |-
      cd /tmp && printf 'a=1' > "/tmp/ri conf" && /home/learner/lab/scripting-in-depth/reading-input/getval.sh a "/tmp/ri conf"; /home/learner/lab/scripting-in-depth/reading-input/getval.sh b "/tmp/ri conf" 2>&1 >/dev/null; echo "status $?"; rm -f "/tmp/ri conf"
    expect: |
      1
      b not found
      status 1
solution: |
  cd ~/lab/scripting-in-depth/reading-input
  cat > getval.sh <<'EOF'
  #!/bin/bash
  # getval.sh KEY FILE: the value of KEY in a file of key=value lines
  while IFS= read -r line || [ -n "$line" ]; do
    case $line in
      '' | '#'*) continue ;;
    esac
    if [ "${line%%=*}" = "$1" ]; then
      printf '%s\n' "${line#*=}"
      exit 0
    fi
  done < "$2"
  echo "$1 not found" >&2
  exit 1
  EOF
  chmod +x getval.sh
  printf '%s\n' "colour=blue" > my.conf
  ./getval.sh colour my.conf
```
