---
id: sed-in-depth
title: sed in depth
summary: "Go past one substitution per line. Keep text between cycles in sed's second buffer, the hold space, with h, H, g, G and x, and reverse a file with it. Read further lines with n and N, work on a window of two lines with P and D, and loop with labels and the b, t and T branches to join continued lines or put commas into numbers. Change only the first match in a file with 0,/re/, reuse the last pattern with //, read and write files from a script with r and w, and treat a whole file as one line with -z."
minutes: 45
objectives:
  - Keep text between cycles in the hold space with `h`, `H`, `g`, `G` and `x`, and follow a script that uses it, such as `1!G;h;$p`
  - Read more input with `n` and `N`, and work on two lines at once with `P` and `D`
  - Loop with a label and `b`, `t` and `T`, to repeat a substitution until it no longer matches
  - Change only the first match in a file with `0,/re/`, and reuse the last pattern with an empty `//`
  - Read a file into the output with `r`, write lines to a file with `w`, and handle several files with `-s` and a whole file with `-z`
sources:
  - title: "GNU sed manual: Advanced sed: cycles and buffers"
    url: https://www.gnu.org/software/sed/manual/html_node/advanced-sed.html
  - title: "GNU sed manual: Multiline techniques"
    url: https://www.gnu.org/software/sed/manual/html_node/Multiline-techniques.html
  - title: "GNU sed manual: Branching and flow control"
    url: https://www.gnu.org/software/sed/manual/html_node/Branching-and-flow-control.html
  - title: "GNU sed manual: Commands for sed gurus"
    url: https://www.gnu.org/software/sed/manual/html_node/Programming-Commands.html
  - title: "POSIX.1-2024: sed"
    url: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sed.html
  - title: "LPIC-1 objective 103.2"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "GNU sed manual: Some Sample Scripts"
    url: https://www.gnu.org/software/sed/manual/html_node/Examples.html
    kind: docs
    note: "Whole sed programs explained line by line: cat -s, tac, rev, wc and more, each built from the commands in this lesson."
---

## The second buffer: the hold space

The last lesson's scripts saw one line at a time: each cycle reads a line into the pattern space, runs the script and prints it, and the next cycle starts from nothing. `sed` has a second buffer, the **hold space**, which stays from one cycle to the next. It starts empty, and five commands move text between the two:

| Command | Does |
|---|---|
| `h` | copy the pattern space into the hold space, replacing what was there |
| `H` | append a newline and the pattern space to the hold space |
| `g` | copy the hold space into the pattern space |
| `G` | append a newline and the hold space to the pattern space |
| `x` | exchange the two |

The small letters replace, and the capitals append with a newline in between. Two short scripts show what happens:

```console runnable
$ mkdir -p ~/lab/patterns-and-structured-text/sed-in-depth

$ cd ~/lab/patterns-and-structured-text/sed-in-depth

$ printf 'one\ntwo\nthree\nfour\nfive\n' > five.txt

$ sed G five.txt | head -n 4
one

two


$ sed x five.txt

one
two
three
four
```

**`G`** appended a newline and the empty hold space to every line, which puts a blank line after each one. **`x`** swapped each line into the hold space and printed what was there: first the empty hold space, then each line one cycle late. `five` was swapped in at the end and never printed.

The two together **reverse** a file, as `tac` does:

```console runnable
$ sed -n '1!G;h;$p' five.txt
five
four
three
two
one
```

Read it one command at a time. `1!G` appends the hold space to every line but the first, `h` copies the result into the hold space, and `$p` prints it on the last line. So the hold space grows by one line at the front each cycle. **`--debug`** shows both buffers after each command, the hold space as `HOLD:` and a newline inside a buffer as `\n`:

```console runnable
$ sed --debug -n '1!G;h;$p' five.txt | head -n 20
SED PROGRAM:
  1! G
  h
  $ p
INPUT:   'five.txt' line 1
PATTERN: one
COMMAND: 1! G
COMMAND: h
HOLD:    one
COMMAND: $ p
END-OF-CYCLE:
INPUT:   'five.txt' line 2
PATTERN: two
COMMAND: 1! G
PATTERN: two\none
COMMAND: h
HOLD:    two\none
COMMAND: $ p
END-OF-CYCLE:
INPUT:   'five.txt' line 3
```

## Reading more lines: n and N

**`n`** prints the pattern space, unless `-n` is on, and replaces it with the next line of input. **`N`** appends a newline and the next line to the pattern space, so the script then sees two lines at once:

```console runnable
$ sed -n 'n;p' five.txt
two
four

$ sed 'n;d' five.txt
one
three
five

$ sed -n '/two/{n;p}' five.txt
three
```

`n;p` skips a line and prints the next, which leaves the even lines; `n;d` prints a line and deletes the next, which leaves the odd ones. `/two/{n;p}` prints the line after each match.

With **`N`**, a newline is in the pattern space, and **`\n`** matches it:

```console runnable
$ sed 'N;s/\n/ /' five.txt
one two
three four
five

$ sed --posix 'N;s/\n/ /' five.txt
one two
three four
```

Each cycle took two lines and joined them with a space. On `five` there was no next line. GNU `sed` then prints the pattern space and stops, but POSIX says `N` on the last line quits *without* printing, and **`--posix`** behaves that way: `five` is gone. **`$!N`**, "N on every line but the last", works the same in both:

```console runnable
$ sed '$!N;s/\n/ /' five.txt
one two
three four
five
```

## A window of two lines: P and D

**`P`** prints the pattern space up to its first newline. **`D`** deletes the pattern space up to its first newline and starts the next cycle, but if anything is left, it starts it *without* reading a new line. `$!N` with `P` and `D` slides a window of two lines down the file, which is how `sed` compares a line with the next one. This script does what `uniq` does:

```console runnable
$ printf 'a\na\nb\nc\nc\nc\na\n' > runs.txt

$ sed '$!N; /^\(.*\)\n\1$/!P; D' runs.txt
a
b
c
a
```

Each cycle, `$!N` appends the next line. `/^\(.*\)\n\1$/` matches when the two lines are the same: a group, a newline, and the group again. When they are *not* the same, `!P` prints the first one. Then `D` drops the first line and starts again with the second, which gets compared with the line after it. A line is printed only when the next line differs, so each run of equal lines comes out once.

## Loops: labels and branches

**`:NAME`** puts a label in a script. **`b NAME`** branches, jumping to the label; `b` with no name jumps to the end of the script, which ends the cycle. **`t NAME`** branches only if a substitution has succeeded since the last line was read or the last `t`, and **`T NAME`** (GNU) only if none has. A `t` after a substitution makes a loop that runs until the substitution stops matching.

Configuration files and shell scripts continue a long line with a backslash at its end. To join each continued line, append the next line while the pattern space ends with a backslash, and remove the backslash and the newline:

```console runnable
$ printf 'CFLAGS = -O2 \\\n  -Wall \\\n  -g\nLDFLAGS = -lm\n' > build.cfg

$ cat build.cfg
CFLAGS = -O2 \
  -Wall \
  -g
LDFLAGS = -lm

$ sed -e ':a' -e '/\\$/N; s/\\\n//; ta' build.cfg
CFLAGS = -O2   -Wall   -g
LDFLAGS = -lm
```

`/\\$/` is a backslash at the end of the pattern space, and `s/\\\n//` removes a backslash and the newline after it. If that worked, `ta` jumps back to `a` to look at the joined line again, which ends in a backslash once more, so three lines became one. The label goes in its own `-e`, because GNU `sed` reads a label up to a newline or a semicolon and other `sed`s only up to a newline. The same loop with braces and `b` reads "while it ends in a backslash":

```console runnable
$ sed ':a; /\\$/{N; s/\\\n//; ba}' build.cfg
CFLAGS = -O2   -Wall   -g
LDFLAGS = -lm
```

A loop also repeats a substitution that can only make one change at a time. This one puts a comma before the last three digits of a number, and the loop does it again until there is no group of four digits left:

```console runnable
$ echo 1234567 | sed -E 's/([0-9])([0-9]{3})($|[^0-9])/\1,\2\3/'
1234,567

$ echo 1234567 | sed -E ':a; s/([0-9])([0-9]{3})($|[^0-9])/\1,\2\3/; ta'
1,234,567

$ echo 'size 1234567 bytes, 89 files, 12345 dirs' | sed -E ':a; s/([0-9])([0-9]{3})($|[^0-9])/\1,\2\3/; ta'
size 1,234,567 bytes, 89 files, 12,345 dirs
```

`T` does the opposite of `t`. Here it skips the rest of the script on lines where the substitution failed, so only the changed lines are marked:

```console runnable
$ sed 's/o/0/;T;s/$/ (changed)/' five.txt
0ne (changed)
tw0 (changed)
three
f0ur (changed)
five
```

A loop that appends every line, `:a;N;$!ba`, reads the whole file into the pattern space before the rest of the script runs:

```console runnable
$ sed ':a;N;$!ba;s/\n/ /g' five.txt
one two three four five
```

## The first match only, and the last pattern again

`s` without `g` changes the first match on each *line*. To change only the first matching line in the whole *file*, GNU `sed` has the address **`0,/re/`**: a range from before the first line to the first line that matches. It looks like `1,/re/`, but it differs when the first line matches. A range looks for its end from the line after its start, so `1,/re/` runs on to the *next* match:

```console runnable
$ printf 'port=80\nhost=main\n[admin]\nport=8443\n' > ports.conf

$ sed '1,/^port=/s/^port=.*/port=9090/' ports.conf
port=9090
host=main
[admin]
port=9090

$ sed '0,/^port=/s/^port=.*/port=9090/' ports.conf
port=9090
host=main
[admin]
port=8443
```

An **empty pattern**, `//`, means the last pattern `sed` used, so the pattern need not be typed twice:

```console runnable
$ sed '0,/^port=/s//PORT=/' ports.conf
PORT=80
host=main
[admin]
port=8443
```

## Reading and writing files

**`r FILE`** reads a file into the output after the current line, at the end of the cycle. It is how a script puts one file into another at a marker. **`w FILE`** writes the pattern space to a file:

```console runnable
$ printf 'include extra.conf here:\n# INCLUDE\nend\n' > main.conf

$ printf 'extra=1\nextra=2\n' > extra.conf

$ sed -e '/^# INCLUDE$/r extra.conf' -e '/^# INCLUDE$/d' main.conf
include extra.conf here:
extra=1
extra=2
end

$ printf 'INFO a\nERROR b\nINFO c\nERROR d\n' > app.log

$ sed -n '/ERROR/w errors.txt' app.log

$ cat errors.txt
ERROR b
ERROR d
```

The `d` deleted the marker line, and the file read by `r` still came out, because `r` queues the file for the end of the cycle whatever happens to the line.

With several files, `sed` normally treats them as one long input, so `$` is the last line of the last file. **`-s`** (separate) treats each file on its own, and **`F`** (GNU) prints the name of the current file:

```console runnable
$ sed -n '$p' five.txt runs.txt
a

$ sed -s -n '$p' five.txt runs.txt
five
a

$ sed -s '1F' five.txt runs.txt | head -n 3
five.txt
one
two
```

`-i` implies `-s`, which is why `sed -i` edits each file on its own.

## Newlines in the text: \n and -z

GNU `sed` writes a newline for **`\n`** in a replacement, which splits one line into several:

```console runnable
$ echo 'red, green, blue' | sed 's/, /\n/g'
red
green
blue
```

**`-z`** ends a line at a NUL byte instead of a newline, for the NUL-separated lists of `find -print0`. A text file has no NUL bytes, so with `-z` the whole file is one line, and its newlines are ordinary characters a pattern can match:

```console runnable
$ printf 'a\nb\nc\n' | sed -z 's/\n/,/g' | od -c
0000000   a   ,   b   ,   c   ,
0000006

$ printf 'a\nb\nc\n' | paste -s -d ,
a,b,c
```

The last newline became a comma as well, so the output has no newline at the end, which `od -c` shows. `paste -s`, from [[text-processing]], is the simpler tool for this job.

A script that needs the hold space and branches is often a sign that the text has records and fields, and `awk`, the next two lessons, handles those more clearly. `sed` stays the tool for editing a stream or a file in place.

## The commands

| Command | Does |
|---|---|
| `h`, `H` | copy, or append, the pattern space to the hold space |
| `g`, `G` | copy, or append, the hold space to the pattern space |
| `x` | exchange the pattern space and the hold space |
| `n`, `N` | print and read the next line; append the next line |
| `P`, `D` | print, or delete, up to the first newline; `D` restarts without reading |
| `:a`, `b a`, `b` | a label; jump to it; jump to the end |
| `t a`, `T a` | jump if a substitution worked; if none did (GNU) |
| `0,/re/` | up to the first matching line, even line 1 (GNU) |
| `//` | the last pattern used |
| `r FILE`, `w FILE` | read a file in after the line; write the line to a file |
| `-s`, `F`, `--posix` | each file on its own; print the file name; POSIX behaviour only |
| `-z`, `\n` | lines end at NUL; a newline in a pattern or replacement |
| `sed -n '1!G;h;$p'`, `sed G` | reverse the lines; a blank line after each |

```quiz
id: sd-hold-commands
question: "Which command appends a newline and the hold space to the end of the pattern space?"
options:
  - "h"
  - "H"
  - "g"
  - text: "G"
    correct: true
explanation: "h and H write into the hold space, g and G read from it, and the capitals append with a newline instead of replacing. x exchanges the two."
```

```quiz
id: sd-n-vs-N
question: "What does  sed 'N;s/\\n/,/' list.txt  do with a list.txt of four lines a, b, c, d?"
options:
  - "Prints a,b,c,d on one line"
  - text: "Prints a,b and c,d"
    correct: true
  - "Prints a, b, c and d unchanged"
  - "Prints only a,b"
explanation: "Each cycle reads one line and N appends the next, so each cycle sees a pair. s replaces the newline between them, once per pair."
```

```quiz
id: sd-first-line
question: "conf has port=80 on line 1 and port=443 on line 9. Which command changes only line 1?"
options:
  - "sed '1,/^port=/s/=.*/=8080/' conf"
  - "sed 's/^port=.*/port=8080/' conf"
  - text: "sed '0,/^port=/s/=.*/=8080/' conf"
    correct: true
  - "sed '/^port=/,$s/=.*/=8080/' conf"
explanation: "A range looks for its end from the line after its start, so 1,/^port=/ runs to line 9. GNU sed's 0,/re/ can end on line 1 itself."
```

```quiz
id: sd-t-loop
question: "Why does  :a; s/X/Y/; ta  need the t?"
options:
  - "t prints the line after each change"
  - text: "t jumps back to :a while the substitution keeps succeeding, so it repeats until there is nothing left to change"
    correct: true
  - "t tests whether the line is the last"
  - "t turns on the g flag"
explanation: "t branches when a substitution has succeeded since the last input line or the last t. Without it, s runs once per cycle."
```

```mistakes
- **`H` then `x` and expecting one line.** `H` adds a newline before the text, so the hold space starts with a newline when it started empty.
- **`N` on the last line.** GNU `sed` prints and stops, POSIX `sed` stops without printing. Write `$!N`.
- **A label and more commands after a `;` in one `-e`.** Fine in GNU `sed`, not elsewhere. Put the label in its own `-e`.
- **`1,/re/` for the first match.** If line 1 matches, the range runs to the next match. Use `0,/re/`.
- **Expecting `r` to insert before the line.** It adds the file after the line, at the end of the cycle.
- **Long hold-space scripts.** If the text has fields and records, `awk` says it more clearly.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/patterns-and-structured-text/sed-in-depth`.

```task
id: sd-join-continued
title: Join the continued lines
goal: |
  `~/lab/patterns-and-structured-text/sed-in-depth/build.mk` continues some long lines on the next one with a backslash at the end of the line, sometimes over several lines. Write `joined.mk` in that folder with every continued line joined into one: take out each backslash at the end of a line and the newline after it, and change nothing else, the spaces included.
setup: |
  mkdir -p /home/learner/lab/patterns-and-structured-text/sed-in-depth
  cd /home/learner/lab/patterns-and-structured-text/sed-in-depth && rm -f joined.mk && printf 'CFLAGS = -O2 \\\n  -Wall \\\n  -g\nLDFLAGS = -lm\nSRC = main.c \\\n  util.c\nNAME = app\n' > build.mk
hints:
  - '`N` appends the next line, and `s/\\\n//` removes a backslash and the newline after it.'
  - 'One `N` joins only two lines. A label and `t` repeat it while the line still ends in a backslash.'
  - '`sed -e '':a'' -e ''...; ta''` keeps the label in its own expression.'
checks:
  - name: joined.mk has each continued line on one line
    run: cat /home/learner/lab/patterns-and-structured-text/sed-in-depth/joined.mk
    expect: |
      CFLAGS = -O2   -Wall   -g
      LDFLAGS = -lm
      SRC = main.c   util.c
      NAME = app
solution: |
  cd ~/lab/patterns-and-structured-text/sed-in-depth
  sed -e ':a' -e '/\\$/N; s/\\\n//; ta' build.mk > joined.mk
  cat joined.mk
```

```task
id: sd-first-port
title: Change the first port only
goal: |
  `~/lab/patterns-and-structured-text/sed-in-depth/ports.conf` sets `port=` in several sections, and its very first line is one of them. Write `ports-new.conf` in that folder with the first `port=` line of the file changed to `port=9090`, and every other line, the other `port=` lines included, as it was.
setup: |
  mkdir -p /home/learner/lab/patterns-and-structured-text/sed-in-depth
  cd /home/learner/lab/patterns-and-structured-text/sed-in-depth && rm -f ports-new.conf && printf 'port=80\nhost=main\n[admin]\nport=8443\n[metrics]\nport=9100\n' > ports.conf
hints:
  - 'Without an address, `s/^port=.*/port=9090/` changes every `port=` line.'
  - 'The range `1,/^port=/` looks for its end from line 2, so it reaches the second `port=` line.'
  - 'GNU `sed`''s `0,/^port=/` ends at the first match, even on line 1.'
checks:
  - name: ports-new.conf has only its first port line changed
    run: cat /home/learner/lab/patterns-and-structured-text/sed-in-depth/ports-new.conf
    expect: |
      port=9090
      host=main
      [admin]
      port=8443
      [metrics]
      port=9100
solution: |
  cd ~/lab/patterns-and-structured-text/sed-in-depth
  sed '0,/^port=/s/^port=.*/port=9090/' ports.conf > ports-new.conf
  cat ports-new.conf
```

```task
id: sd-stamp-errors
title: Give each error its time
goal: |
  `~/lab/patterns-and-structured-text/sed-in-depth/stamps.log` writes a time on a line of its own, such as `[09:01:12]`, and then one or more message lines that happened at that time. Write `errors.txt` in that folder with one line for each message line that starts with `ERROR`: the time of its group, a space, and the message, such as `[09:01:12] ERROR refused`, in the log's order.
setup: |
  mkdir -p /home/learner/lab/patterns-and-structured-text/sed-in-depth
  cd /home/learner/lab/patterns-and-structured-text/sed-in-depth && rm -f errors.txt && printf '[09:00:01]\nINFO started\nINFO listening on 8080\n[09:01:12]\nERROR refused\n[09:01:13]\nINFO retry\nERROR refused again\nERROR gave up\n[09:02:00]\nINFO stopped\n' > stamps.log
hints:
  - 'Keep each time line in the hold space with `h` when you see it.'
  - 'On an `ERROR` line, `G` appends a newline and the time, so the pattern space is the message, a newline and the time.'
  - 'Swap the two parts with groups, `s/\(.*\)\n\(.*\)/\2 \1/`, and print with `-n` and `p`. `x` would lose the time for the second error of a group.'
checks:
  - name: errors.txt has each error with its time in front
    run: cat /home/learner/lab/patterns-and-structured-text/sed-in-depth/errors.txt
    expect: |
      [09:01:12] ERROR refused
      [09:01:13] ERROR refused again
      [09:01:13] ERROR gave up
solution: |
  cd ~/lab/patterns-and-structured-text/sed-in-depth
  sed -n '/^\[/h; /^ERROR/{G; s/\(.*\)\n\(.*\)/\2 \1/p}' stamps.log > errors.txt
  cat errors.txt
```
