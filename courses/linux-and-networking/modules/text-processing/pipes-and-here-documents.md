---
id: pipes-and-here-documents
title: Pipes and here-documents
summary: "A pipe connects one command's standard output to the next one's standard input, and every stage of a pipeline runs at once. Send errors through a pipe or only errors, read each stage's exit status from PIPESTATUS or let pipefail report a failure, see why yes | head ends with status 141, copy a stream to files with tee, get lines through a buffer with stdbuf, and feed text to a command with here-documents, here-strings and process substitution."
minutes: 45
objectives:
  - Connect commands with `|`, send standard error through a pipe with `|&` or `2>&1`, and send only the errors
  - Read every stage's exit status from `PIPESTATUS`, and make a pipeline report a failure with `set -o pipefail`
  - Explain status 141 from a writer whose reader has gone, and why `echo x | read v` sets nothing
  - Copy a stream to files and on down the pipe with `tee` and `tee -a`, write a root-owned file with `sudo tee`, and line-buffer a stage with `stdbuf`
  - Feed text in with `<< EOF`, `<< 'EOF'`, `<<-` and `<<<`, read and write through `<(…)` and `>(…)`, and pass data through a named pipe
sources:
  - title: "GNU Bash manual: Pipelines"
    url: https://www.gnu.org/software/bash/manual/html_node/Pipelines.html
  - title: "GNU Bash manual: Redirections"
    url: https://www.gnu.org/software/bash/manual/html_node/Redirections.html
  - title: "pipe(7)"
    url: https://man7.org/linux/man-pages/man7/pipe.7.html
  - title: "signal(7)"
    url: https://man7.org/linux/man-pages/man7/signal.7.html
  - title: "GNU coreutils: tee invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/tee-invocation.html
  - title: "GNU coreutils: stdbuf invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/stdbuf-invocation.html
  - title: "LPIC-1 objective 103.4"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "GNU Bash manual: Process Substitution"
    url: https://www.gnu.org/software/bash/manual/html_node/Process-Substitution.html
    kind: docs
    note: "<(…) and >(…) in full: how the command's input or output becomes a /dev/fd name, and when the shell waits for it."
---

## One command into the next

A **pipe** connects two commands: `|` sends the first one's standard output into the second one's standard input.

```console runnable
$ mkdir -p ~/lab/text-processing/pipes-and-here-documents

$ cd ~/lab/text-processing/pipes-and-here-documents

$ printf 'cherry\napple\nbanana\n' | sort
apple
banana
cherry
```

The shell asked the kernel for a pipe, a buffer with a writing end and a reading end, and started both commands: `printf` with descriptor 1 on the writing end, and `sort` with descriptor 0 on the reading end. `sort` was given no file name, so it read standard input, and its own standard output was still the terminal. Neither program knows about the other.

`/dev/stdout` names a process's descriptor 1, and `stat -L` says what it leads to:

```console runnable
$ stat -L -c %F /dev/stdout
character special file

$ stat -L -c %F /dev/stdout | cat
fifo
```

On its own, `stat`'s output was the terminal, a *character special file*, the device type of [[files-and-directories]]. Piped into `cat`, it was a **fifo**, first in, first out: the kernel's name for a pipe.

Every command in a pipeline starts at once, and each one waits only when it has nothing to read:

```console runnable
$ sleep 2 | echo done
done
```

`echo` printed at once, without waiting for `sleep`, which never wrote anything. The prompt came back two seconds later: the shell waits for the whole pipeline to end.

## Errors stay out of the pipe

Only descriptor 1 goes into a pipe. Standard error still goes to the terminal:

```console runnable
$ ls /etc/hostname /nowhere | wc -l
ls: cannot access '/nowhere': No such file or directory
1

$ ls /etc/hostname /nowhere 2>&1 | wc -l
2

$ ls /etc/hostname /nowhere |& wc -l
2
```

- The first `wc -l` counted one line, `/etc/hostname`. The error reached the screen without going through `wc`.
- **`2>&1`** points descriptor 2 where 1 already points, and the shell connects the pipe before it does a command's own redirections, so 1 is the pipe by then. `wc` counted both lines.
- **`|&`** is Bash's short way to write `2>&1 |`.

To send **only the errors** through, copy 2 to the pipe, then move 1 alone to `/dev/null`. The order is the one from this module's lesson Streams and redirection:

```console runnable
$ ls /etc/hostname /nowhere 2>&1 > /dev/null | wc -l
1
```

`2>&1` made 2 a copy of 1 while 1 was still the pipe. `> /dev/null` then moved 1 and left 2 on the pipe, so `wc` counted the one error line and the list was thrown away.

## Many stages

A pipeline can have any number of stages. Each one reads what the one before it wrote:

```console runnable
$ printf '/home\n/about\n/home\n/contact\n/home\n/about\n' > visits.txt

$ sort visits.txt | uniq -c | sort -rn | head -2
      3 /home
      2 /about
```

The four programs ran at the same time:

1. `sort visits.txt` opened the file by name and wrote its lines in order, so equal lines came next to each other.
2. **`uniq -c`** wrote each run of equal lines once, with how many there were in front: `3 /home`.
3. **`sort -rn`** sorted those lines as numbers (`-n`), largest first (`-r`).
4. `head -2` kept the first two.

`uniq` and `sort`'s options come in full in this module's lesson Sorting and counting.

```figure pipeline
The pipeline  sort visits.txt | uniq -c | sort -rn | head -2  as four processes in a row. sort opens visits.txt by name. Its descriptor 1 goes into a pipe whose other end is descriptor 0 of uniq -c; uniq's 1 goes into a second pipe to sort -rn's 0, and sort -rn's 1 into a third pipe to head -2's 0. Descriptor 2 of every one of the four goes to the terminal, and so does head's descriptor 1, the only output that reaches the screen. All four run at once. A pipe holds up to 64 KiB: a writer waits while it is full, and a reader while it is empty.
```

A pipe holds a limited amount, 64 KiB on Linux. A writer that gets ahead waits until the reader has taken some, and a reader that gets ahead waits for more, so the stages move together without any of them holding the whole output.

## The status of a pipeline

`$?` after a pipeline is the status of its **last** command only:

```console runnable
$ true | false; echo $?
1

$ false | true; echo $?
0
```

`false` failed in the second line, and `$?` said 0. Bash keeps every stage's status in the array **`PIPESTATUS`**, in order, until the next command replaces it:

```console runnable
$ ls /nowhere | wc -l; echo "${PIPESTATUS[@]}"
ls: cannot access '/nowhere': No such file or directory
0
2 0

$ echo "${PIPESTATUS[@]}"
0
```

`ls` ended with 2, its status for a name it cannot reach, and `wc` with 0. The second `echo` printed `0`: `PIPESTATUS` by then held the first `echo`'s status. Save it at once if you need it later, as in `codes=("${PIPESTATUS[@]}")`.

With **`set -o pipefail`**, a pipeline's status is the last non-zero status in it, or 0 when every stage succeeded:

```console runnable
$ set -o pipefail

$ ls /nowhere | wc -l; echo $?
ls: cannot access '/nowhere': No such file or directory
0
2

$ set +o pipefail
```

`wc` succeeded, and the pipeline still reported `ls`'s 2. Scripts turn `pipefail` on near the top, so that `download | tar -x` fails when the download does; `set +o pipefail` turned it off again here.

## When the reader stops first

`yes` prints `y` forever. `head` stops after the lines it wants:

```console runnable
$ yes | head -3
y
y
y

$ echo "${PIPESTATUS[@]}"
141 0

$ kill -l 141
PIPE
```

`head -3` printed three lines and exited, which closed the reading end. `yes`'s next write went into a pipe with no reader, and the kernel sent it the signal **SIGPIPE**, number 13, which ends a program. A command ended by a signal has the status 128 plus the signal's number, 141, and `kill -l` turns that back into the signal's name.

That is how a pipeline stops a writer that would never stop, and nothing went wrong. Under `pipefail` it still counts as a failure:

```console runnable
$ set -o pipefail; yes | head -1; echo $?; set +o pipefail
y
141
```

A script with `pipefail` and `set -e` stops at such a line. Write it so the writer stops by itself, as `head -1 file` does where `cat file | head -1` would not.

## Each stage in its own shell

Every stage of a pipeline runs in a **subshell**, a copy of the shell that ends with it. A variable set in a stage is gone afterwards:

```console runnable
$ echo hello | read word; echo "word is '$word'"
word is ''
```

`read` set `word` in its own copy, which ended with the pipeline. The here-string later in this lesson does the same job in the shell itself. In a script, Bash's `shopt -s lastpipe` runs the last stage in the script's own shell instead.

## tee: a copy on the way through

**`tee FILE`** copies its standard input to standard output and to the file, like a T joint in a pipe:

```console runnable
$ sort visits.txt | tee sorted.txt | uniq -c
      2 /about
      1 /contact
      3 /home

$ cat sorted.txt
/about
/about
/contact
/home
/home
/home
```

The counts went on down the pipeline, and `sorted.txt` kept the step in between. **`tee -a`** adds to the end of the file instead of emptying it first, and `tee` takes several files:

```console runnable
$ echo /pricing | tee -a sorted.txt
/pricing

$ wc -l sorted.txt
7 sorted.txt

$ echo checked | tee one.txt two.txt > /dev/null

$ cat one.txt two.txt
checked
checked
```

`> /dev/null` threw away `tee`'s standard output when only the files were wanted.

### Writing a file that root owns

The previous lesson's `sudo echo text > file` failed because your own shell opened the file. `tee` opens its files itself, so `sudo tee` opens them as root:

```console runnable
$ sudo install -m 644 /dev/null root-notes.txt

$ echo "backup at 02:00" | sudo tee root-notes.txt
backup at 02:00

$ echo "backup at 03:00" | sudo tee -a root-notes.txt > /dev/null

$ cat root-notes.txt
backup at 02:00
backup at 03:00

$ stat -c '%U %n' root-notes.txt
root root-notes.txt
```

`echo` ran as learner and only `tee` as root. The first `tee` also printed the line it wrote; `> /dev/null` on the second kept the screen quiet.

## Buffers

A program printing to a terminal sends each line out at once. Printing to a pipe or a file, most programs collect their output in a buffer of a few kilobytes and write it when the buffer is full or the program ends, which costs fewer system calls. A slow source then shows nothing at the end of a pipeline for a long time:

```console runnable
$ printf 'echo one\nsleep 2\necho two\n' > slow.sh

$ ( sh slow.sh | tr a-z A-Z > up.txt & sleep 1; wc -c < up.txt; wait )
0

$ cat up.txt
ONE
TWO
```

`slow.sh` prints `one`, waits two seconds and prints `two`. The round brackets ran the test in a subshell: the pipeline in the background with `&`, then, one second in, `wc -c` on the file, then `wait` for the pipeline. `tr` had read `one` at once and turned it into `ONE`, but `up.txt` still had 0 bytes: `tr` was holding the line in its buffer. It wrote both lines when it ended. **`stdbuf -oL`** starts a program with its standard output buffered by line:

```console runnable
$ ( sh slow.sh | stdbuf -oL tr a-z A-Z > up.txt & sleep 1; wc -c < up.txt; wait )
4
```

After one second `up.txt` held `ONE` and its newline, 4 bytes. `-o0` turns the buffer off, and `-i` and `-e` set standard input's and standard error's. `stdbuf` works for programs that use the C library's buffered output and leave its settings alone; `tee`, `dd` and `cat` do their own writing and do not buffer. Some programs have their own option instead, as `grep --line-buffered` does.

## Here-documents

A **here-document** gives a command its standard input from the lines that follow it, up to a line holding only the word after `<<`. Typed in a terminal, Bash prompts for each line with `> `:

```console runnable
$ cat << EOF
> Hello, $USER.
> Your home is $HOME, and this is $(hostname).
> EOF
Hello, learner.
Your home is /home/learner, and this is node1.
```

The word, `EOF` by habit, can be anything that is not in the text. The lines went through parameter expansion, command substitution and arithmetic expansion, as in double quotes. **Quote the word** to take the lines exactly as written:

```console runnable
$ cat << 'EOF'
> Hello, $USER.
> EOF
Hello, $USER.
```

Here-documents are the usual way to write a file from a script or a terminal: `cat` reads the lines, and `>` puts them in the file.

```console runnable
$ cat > greet.sh << 'EOF'
> #!/bin/sh
> echo "Hello, $USER"
> EOF

$ sh greet.sh
Hello, learner
```

The quotes kept `$USER` in the file for the script to expand when it runs. With `sudo tee FILE > /dev/null << 'EOF'`, the same writes a file only root may write.

**`<<-`** removes tabs, and only tabs, from the start of each line and of the closing line, so a here-document inside an indented script can be indented too. Typing a tab at a prompt starts completion, so this one is in a script, written with `printf`'s `\t`:

```console runnable
$ printf 'if true; then\n\tcat <<- END\n\t\tindented with tabs\n\tEND\nfi\n' > tabs.sh

$ bash tabs.sh
indented with tabs
```

## Here-strings

A **here-string**, `<<< word`, gives a command one word, with a newline after it, as standard input:

```console runnable
$ wc -w <<< 'one two three'
3

$ wc -c <<< 'hi'
3

$ read -r first rest <<< 'alpha beta gamma'; echo "$first / $rest"
alpha / beta gamma
```

`hi` was 3 bytes, with its newline. `read` ran in the shell itself, with no pipe, so `first` and `rest` were still set for the `echo`, where `echo alpha beta gamma | read …` would have set them in a subshell. The word is expanded as in double quotes: `<<< "$line"` feeds a variable to a command.

## Process substitution

The expansions lesson of [[the-command-line]] turned a command's output into a file name with `<(…)`. Unlike a pipe, which gives a command one standard input, it can give it several:

```console runnable
$ printf 'b\na\nc\n' > list-1.txt; printf 'c\nb\nd\n' > list-2.txt

$ diff <(sort list-1.txt) <(sort list-2.txt)
1d0
< a
3a3
> d

$ wc -l <(seq 5) <(seq 3)
      5 /dev/fd/63
      3 /dev/fd/62
      8 total
```

`diff` compared the two sorted lists without either being saved: `a` is only in the first, and `d` only in the second. `wc` named each input by its `/dev/fd` path, and padded the numbers to seven places: a pipe has no size to tell it how wide they could get.

**`>(…)`** works the other way: a file name that writes into a command. With `tee`, one stream goes to several commands:

```console runnable
$ seq 5 > numbers.txt

$ tee >(wc -l > count.txt) < numbers.txt > copy.txt; wait $!

$ cat count.txt
5

$ cat copy.txt
1
2
3
4
5
```

`tee` wrote the numbers to `copy.txt` and into `wc -l`. The shell does not wait for a process substitution, so `wait $!` waited for it, `$!` being the last command started in the background; without that, `count.txt` could still be empty on the next line.

## A pipe with a name

`mkfifo` makes a **named pipe**, a pipe that has a name in a directory, as [[files-and-directories]] listed one. Commands that never ran together can use it:

```console runnable
$ mkfifo queue

$ (echo "job 1" > queue &)

$ cat queue
job 1

$ stat -c '%F %s' queue
fifo 0
```

`echo` started in the background and waited at its `>`: opening a pipe's writing end waits until something opens the reading end. `cat` opened it, `echo` wrote, and `cat` printed. The name stays, and holds no data, 0 bytes; each pair of writer and reader passes new data through it.

## The commands

| Write | Does |
|---|---|
| `cmd1 \| cmd2` | standard output of `cmd1` into standard input of `cmd2` |
| `cmd1 2>&1 \| cmd2`, `cmd1 \|& cmd2` | output and errors into the pipe |
| `cmd1 2>&1 > /dev/null \| cmd2` | only the errors into the pipe |
| `echo "${PIPESTATUS[@]}"` | each stage's exit status in the last pipeline |
| `set -o pipefail` | a pipeline fails when any stage fails |
| `tee file`, `tee -a file`, `tee f1 f2` | copy standard input to files and to standard output |
| `cmd \| sudo tee file > /dev/null` | write a file as root |
| `stdbuf -oL cmd`, `stdbuf -o0 cmd` | standard output buffered by line, or not at all |
| `cmd << EOF`, `cmd << 'EOF'` | the following lines as input, expanded or as written |
| `cmd <<- EOF` | the same, with leading tabs removed |
| `cmd <<< "word"` | one word and a newline as input |
| `cmd <(other)`, `cmd >(other)` | another command's output or input as a file name |
| `mkfifo name` | a named pipe |

```quiz
id: pd-last-status
question: "After  false | true , what does  echo $?  print in Bash without pipefail?"
options:
  - "1, from false"
  - text: "0, the status of the last command, true"
    correct: true
  - "1 0"
  - "Nothing; a pipeline has no status"
explanation: "A pipeline's status is its last command's. PIPESTATUS holds every stage's, here 1 0, and with set -o pipefail the pipeline reports the last non-zero one."
```

```quiz
id: pd-sigpipe
question: "yes | head -1  prints y, then  echo ${PIPESTATUS[@]}  prints  141 0 . What ended yes?"
options:
  - "yes ran out of memory"
  - text: "SIGPIPE, signal 13: it wrote to a pipe whose reader, head, had exited, and 141 is 128 + 13"
    correct: true
  - "head sent it an error message on standard error"
  - "The shell killed it after one second"
explanation: "A writer into a pipe with no reader gets SIGPIPE, which ends it. A status above 128 is 128 plus the signal's number; kill -l 141 prints PIPE."
```

```quiz
id: pd-quoted-heredoc
question: "Which command writes the line  echo $HOME  into run.sh exactly as written?"
options:
  - "cat > run.sh << EOF (then the line, then EOF)"
  - text: "cat > run.sh << 'EOF' (then the line, then EOF)"
    correct: true
  - "cat > run.sh <<- EOF (then the line, then EOF)"
  - "cat > run.sh <<< echo $HOME"
explanation: "With the word after << quoted, the lines are taken as written. Unquoted, $HOME is expanded to /home/learner, with <<- as well, and the here-string expands it too."
```

```quiz
id: pd-read-subshell
question: "Why does  echo hello | read word; echo $word  print an empty line in Bash?"
options:
  - "read cannot read from a pipe"
  - "echo's output went to standard error"
  - text: "read ran in a subshell, a copy of the shell that ended with the pipeline, so word was set only there"
    correct: true
  - "word must be written $word in the read command"
explanation: "Every stage of a pipeline runs in a subshell. read word <<< hello, or read word < <(echo hello), runs read in the shell itself."
```

```mistakes
- **Counting errors through a pipe.** `cmd | wc -l` counts standard output only. Add `2>&1` or use `|&` to count both.
- **Reading `$?` for the first stage.** It is the last stage's status. Read `${PIPESTATUS[@]}` at once, or turn on `pipefail`.
- **`pipefail` with `head`.** A writer cut off by `head` ends with 141, and the pipeline fails. Let the first command stop by itself, `head -1 file`, where you can.
- **Setting variables in a pipeline.** `cmd | read v` and `cmd | while read …; do n=…; done` set them in a subshell. Use `<<<` or `< <(cmd)`.
- **`sudo cmd > file`.** Your shell opens the file. Use `cmd | sudo tee file > /dev/null`, and `tee -a` to add to it.
- **An unquoted here-document for a script.** `$` and backquotes in the text are expanded while writing it. Quote the word: `<< 'EOF'`.
- **Spaces before the closing word.** The closing line must be the word alone; `<<-` removes tabs, never spaces.
- **Waiting for output from a pipeline that buffers.** A stage writing to a pipe or file holds its output. Use `stdbuf -oL` or the program's own option, such as `grep --line-buffered`.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/text-processing/pipes-and-here-documents`.

```task
id: pd-tee-count
title: Keep the list, count the lines
goal: |
  `~/lab/text-processing/pipes-and-here-documents/servers.sh` prints server names, one per line, in no order. With one pipeline, save its output sorted in `servers-sorted.txt` and the number of servers, the number alone, in `server-count.txt`, both in that folder.
setup: |
  mkdir -p /home/learner/lab/text-processing/pipes-and-here-documents
  cd /home/learner/lab/text-processing/pipes-and-here-documents && rm -f servers-sorted.txt server-count.txt && printf '#!/bin/sh\nfor s in web-2 db-1 web-1 cache-1 db-2; do echo "$s"; done\n' > servers.sh && chmod 755 servers.sh
hints:
  - '`sort` sorts what comes down the pipe, and `wc -l` counts lines, printing only the number when it reads standard input.'
  - '`tee FILE` saves a copy of the stream and passes it on.'
checks:
  - name: servers-sorted.txt holds the names in order
    run: cat /home/learner/lab/text-processing/pipes-and-here-documents/servers-sorted.txt
    expect: |
      cache-1
      db-1
      db-2
      web-1
      web-2
  - name: server-count.txt holds the number of servers
    run: cat /home/learner/lab/text-processing/pipes-and-here-documents/server-count.txt
    expect: "5"
solution: |
  cd ~/lab/text-processing/pipes-and-here-documents
  ./servers.sh | sort | tee servers-sorted.txt | wc -l > server-count.txt
  cat servers-sorted.txt server-count.txt
```

```task
id: pd-pipestatus
title: Both stages' status
goal: |
  `~/lab/text-processing/pipes-and-here-documents/fetch.sh` prints two names, reports a timeout on standard error and exits with a failure status. Run `./fetch.sh | sort > fetched.txt` in that folder, then save the exit status of both stages, in order and separated by a space, as one line in `status.txt` there.
setup: |
  mkdir -p /home/learner/lab/text-processing/pipes-and-here-documents
  cd /home/learner/lab/text-processing/pipes-and-here-documents && rm -f fetched.txt status.txt && printf '#!/bin/sh\necho "b.example"\necho "a.example"\necho "fetch: c.example timed out" >&2\nexit 3\n' > fetch.sh && chmod 755 fetch.sh
hints:
  - '`$?` holds only the last stage''s status.'
  - '`echo "${PIPESTATUS[@]}"` prints every stage''s status, as long as no other command ran after the pipeline.'
checks:
  - name: fetched.txt holds the sorted names
    run: cat /home/learner/lab/text-processing/pipes-and-here-documents/fetched.txt
    expect: |
      a.example
      b.example
  - name: status.txt holds both stages' status
    run: cat /home/learner/lab/text-processing/pipes-and-here-documents/status.txt
    expect: "3 0"
solution: |
  cd ~/lab/text-processing/pipes-and-here-documents
  ./fetch.sh | sort > fetched.txt
  echo "${PIPESTATUS[@]}" > status.txt
  cat status.txt
```

```task
id: pd-heredoc
title: A script from a here-document
goal: |
  In `~/lab/text-processing/pipes-and-here-documents`, write `motd.sh` with exactly three lines: `#!/bin/sh`, then `echo "Welcome, $USER"`, then `echo "Today is $(date +%A)"`, with `$USER` and `$(date +%A)` written as they are, for the script to expand when it runs. Make it executable.
setup: |
  mkdir -p /home/learner/lab/text-processing/pipes-and-here-documents
  rm -f /home/learner/lab/text-processing/pipes-and-here-documents/motd.sh
hints:
  - '`cat > FILE << WORD` writes the lines that follow, up to WORD, into FILE.'
  - 'Quote the word, `<< ''EOF''`, so the shell leaves `$USER` and `$(…)` alone.'
  - '`chmod +x motd.sh` makes it executable.'
checks:
  - name: motd.sh holds the three lines as written
    run: cat /home/learner/lab/text-processing/pipes-and-here-documents/motd.sh
    expect: |
      #!/bin/sh
      echo "Welcome, $USER"
      echo "Today is $(date +%A)"
  - name: motd.sh is executable
    run: cd /home/learner/lab/text-processing/pipes-and-here-documents && find motd.sh -perm -u+x
    expect: motd.sh
solution: |
  cd ~/lab/text-processing/pipes-and-here-documents
  cat > motd.sh << 'EOF'
  #!/bin/sh
  echo "Welcome, $USER"
  echo "Today is $(date +%A)"
  EOF
  chmod +x motd.sh
  ./motd.sh
```
