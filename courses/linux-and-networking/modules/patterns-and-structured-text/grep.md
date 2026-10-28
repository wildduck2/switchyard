---
id: grep
title: Searching with grep
summary: "Find lines in files and whole directory trees with grep. Ignore case, match whole words or whole lines, invert the search, count, number and limit the matches, give several patterns at once or a file of them, and show the lines around each match. List the files that match or do not, search a tree with -r and choose its files with --include and --exclude-dir, deal with binary files and odd file names, use the exit status in scripts, and choose between basic, extended, fixed-string and Perl patterns, the jobs egrep and fgrep once did."
minutes: 45
objectives:
  - Search with `grep` and change what it prints with `-i`, `-v`, `-n`, `-c`, `-o`, `-m`, `-w` and `-x`
  - Give several patterns with `-e` and `-f`, show context with `-A`, `-B` and `-C`, and list files with `-l` and `-L`
  - Search a directory tree with `grep -r` or `rgrep`, choose files with `--include`, `--exclude` and `--exclude-dir`, and handle binary files and file names with spaces
  - Use `grep`'s exit status, `-q` and `-s` in a script, and say what status 2 means
  - Choose between `-G`, `-E`, `-F` and `-P`, and say what `egrep` and `fgrep` are on this machine
sources:
  - title: "GNU grep manual"
    url: https://www.gnu.org/software/grep/manual/grep.html
  - title: "GNU grep manual: Command-line Options"
    url: https://www.gnu.org/software/grep/manual/html_node/Command_002dline-Options.html
  - title: "GNU grep manual: Exit Status"
    url: https://www.gnu.org/software/grep/manual/html_node/Exit-Status.html
  - title: "grep(1)"
    url: https://man7.org/linux/man-pages/man1/grep.1.html
  - title: "LPIC-1 objective 103.7"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "GNU grep manual: Usage"
    url: https://www.gnu.org/software/grep/manual/html_node/Usage.html
    kind: docs
    note: "The grep maintainers' answers to common questions: searching for a pattern that starts with -, matching across lines, why grep reports a binary file, and what makes a search slow."
---

## Lines that match

`grep PATTERN FILE` prints every line of the file that has a match for the pattern. The pattern is a basic regular expression, as the last lesson showed, and a word with no special characters in it just matches itself. Make a small log to search:

```console runnable
$ mkdir -p ~/lab/patterns-and-structured-text/grep

$ cd ~/lab/patterns-and-structured-text/grep

$ printf '2026-10-28 09:00:01 INFO server started on port 8080\n2026-10-28 09:00:05 WARN disk 91%% full\n2026-10-28 09:01:12 ERROR database connection refused\n2026-10-28 09:01:13 INFO retrying in 5 seconds\n2026-10-28 09:01:18 ERROR database connection refused\n2026-10-28 09:01:23 INFO database connected\n2026-10-28 09:05:00 info cache warmed\n' > app.log

$ grep ERROR app.log
2026-10-28 09:01:12 ERROR database connection refused
2026-10-28 09:01:18 ERROR database connection refused
```

`%%` is how `printf` writes one `%`. In your terminal the matched word `ERROR` is in colour, because `grep` here is an alias, a short name the shell expands, set up in `~/.bashrc`:

```console runnable
$ type grep
grep is aliased to `grep --color=auto'
```

`--color=auto` colours matches only when the output goes to a terminal, so a file or a pipe gets plain text.

## Changing what is printed

**`-i`** ignores case, so `info` matches `INFO` and `info`. **`-v`** inverts the search and prints the lines that do *not* match. **`-n`** puts each line's number in front of it, with a colon:

```console runnable
$ grep -i info app.log
2026-10-28 09:00:01 INFO server started on port 8080
2026-10-28 09:01:13 INFO retrying in 5 seconds
2026-10-28 09:01:23 INFO database connected
2026-10-28 09:05:00 info cache warmed

$ grep -v INFO app.log
2026-10-28 09:00:05 WARN disk 91% full
2026-10-28 09:01:12 ERROR database connection refused
2026-10-28 09:01:18 ERROR database connection refused
2026-10-28 09:05:00 info cache warmed

$ grep -n refused app.log
3:2026-10-28 09:01:12 ERROR database connection refused
5:2026-10-28 09:01:18 ERROR database connection refused
```

`-v` kept the small `info` line, because without `-i` it does not match `INFO`.

**`-c`** prints a count of matching lines instead of the lines, and with `-v` a count of the lines that do not match. It counts *lines*, not matches: a line with three matches counts once. To count matches, print each one on its own line with `-o` and count those lines with `wc -l`:

```console runnable
$ grep -c ERROR app.log
2

$ grep -c -v INFO app.log
4

$ echo 'a a a' | grep -c a
1

$ echo 'a a a' | grep -o a | wc -l
3
```

**`-m N`** stops after N matching lines, which saves time on a big file when you only need the first:

```console runnable
$ grep -m 1 ERROR app.log
2026-10-28 09:01:12 ERROR database connection refused
```

**`-w`** matches only whole words: the match must have a non-word character, or the start or end of the line, on each side, where a word character is a letter, digit or underscore. **`-x`** matches only whole lines, as if the pattern had `^` and `$` round it:

```console runnable
$ grep -c data app.log
3

$ grep -c -w data app.log
0

$ printf 'root\nroot2\nadmin\n' > users.txt

$ grep -x root users.txt
root
```

`data` is in every `database`, but never as a word of its own. `root2` has `root` in it, but it is not the whole line.

## Several patterns

**`-e PATTERN`** gives a pattern, and several `-e` give several; a line that matches any one of them is printed. **`-f FILE`** reads the patterns from a file, one a line:

```console runnable
$ grep -c -e ERROR -e WARN app.log
3

$ printf 'ERROR\nWARN\n' > levels.txt

$ grep -f levels.txt app.log
2026-10-28 09:00:05 WARN disk 91% full
2026-10-28 09:01:12 ERROR database connection refused
2026-10-28 09:01:18 ERROR database connection refused
```

`-e` is also how to search for a pattern that starts with a dash. `grep -v notes.txt` would take `-v` as the option and `notes.txt` as the pattern, and then wait for input from the keyboard, because no file was named. Either `-e` or **`--`**, which ends the options, makes it a pattern:

```console runnable
$ printf 'use -v to invert\n' > notes.txt

$ grep -e -v notes.txt
use -v to invert

$ grep -- -v notes.txt
use -v to invert
```

## Lines around a match

A log line often makes sense only with its neighbours. **`-A N`** prints N lines after each match, **`-B N`** N lines before it, and **`-C N`** N lines on each side:

```console runnable
$ grep -A 1 ERROR app.log
2026-10-28 09:01:12 ERROR database connection refused
2026-10-28 09:01:13 INFO retrying in 5 seconds
2026-10-28 09:01:18 ERROR database connection refused
2026-10-28 09:01:23 INFO database connected

$ grep -n -C 1 -e WARN -e cache app.log
1-2026-10-28 09:00:01 INFO server started on port 8080
2:2026-10-28 09:00:05 WARN disk 91% full
3-2026-10-28 09:01:12 ERROR database connection refused
--
6-2026-10-28 09:01:23 INFO database connected
7:2026-10-28 09:05:00 info cache warmed
```

With `-n`, a matching line has a colon after its number and a context line has a dash. A line of **`--`** separates groups that are not next to each other in the file; the two `-A 1` groups touched, lines 3 to 4 and 5 to 6, so there was none.

## Several files

With more than one file, `grep` puts the file's name and a colon in front of each line, so you can tell where it came from. **`-h`** leaves the names out and **`-H`** puts them in even for one file. A file that cannot be read gets a message on standard error:

```console runnable
$ printf '2026-10-27 23:59:02 ERROR backup failed\n' > old.log

$ grep ERROR app.log old.log
app.log:2026-10-28 09:01:12 ERROR database connection refused
app.log:2026-10-28 09:01:18 ERROR database connection refused
old.log:2026-10-27 23:59:02 ERROR backup failed

$ grep -h ERROR app.log old.log
2026-10-28 09:01:12 ERROR database connection refused
2026-10-28 09:01:18 ERROR database connection refused
2026-10-27 23:59:02 ERROR backup failed

$ grep -c ERROR app.log old.log
app.log:2
old.log:1
```

**`-l`** prints only the names of the files that match, each once, and **`-L`** the names of the files that do not:

```console runnable
$ grep -l WARN app.log old.log
app.log

$ grep -L WARN app.log old.log
old.log
```

## The exit status

[[scripting-basics]] runs commands on a condition, and `grep` is the most common condition there is. It exits with **0** when it selected a line, **1** when it selected none, and **2** when there was an error, such as a file it could not read. **`-q`** (quiet) prints nothing and only sets the status, and it stops at the first match:

```console runnable
$ grep -q ERROR app.log && echo 'errors found'
errors found

$ grep -q FATAL app.log

$ echo $?
1

$ grep ERROR app.log nosuch.log
app.log:2026-10-28 09:01:12 ERROR database connection refused
app.log:2026-10-28 09:01:18 ERROR database connection refused
grep: nosuch.log: No such file or directory

$ echo $?
2
```

The error wins: `grep` found lines in `app.log` and still exited with 2, because `nosuch.log` was missing. **`-s`** hides the messages about missing or unreadable files, but the status is still 2. `-q` is the one exception: with `-q`, a match makes the status 0 even when there was an error, because the question "is it there?" has been answered:

```console runnable
$ grep -s ERROR app.log nosuch.log
app.log:2026-10-28 09:01:12 ERROR database connection refused
app.log:2026-10-28 09:01:18 ERROR database connection refused

$ echo $?
2

$ grep -q ERROR app.log nosuch.log

$ echo $?
0
```

## Searching a directory tree

**`-r`** (recursive) searches every file under a directory, at any depth. Make a small project with a binary file and a hidden directory in it:

```console runnable
$ mkdir -p project/src project/docs project/.git

$ printf 'import os\n# TODO: handle timeout\n' > project/src/app.py

$ printf '#!/bin/sh\n# TODO remove\n' > project/src/util.sh

$ printf '# Notes\n- todo: write docs\n- TODO: release\n' > project/docs/plan.md

$ printf 'TODO in release notes\n' > 'project/docs/release notes.md'

$ printf '[core]\n# TODO nothing\n' > project/.git/config

$ printf 'ELF\000TODO\n' > project/src/tool.bin

$ printf 'A small project\n' > project/README

$ grep -r TODO project | sort
grep: project/src/tool.bin: binary file matches
project/.git/config:# TODO nothing
project/docs/plan.md:- TODO: release
project/docs/release notes.md:TODO in release notes
project/src/app.py:# TODO: handle timeout
project/src/util.sh:# TODO remove
```

`grep -r` visits files in the order the directory lists them, which is not alphabetical and can differ from machine to machine, so `sort` puts the lines in an order you can compare. The message about `tool.bin` came first because it went to standard error, straight to the terminal, while the matches waited in `sort`.

That message is about a **binary file**: `tool.bin` has a NUL byte in it, the `\000` the `printf` wrote, and `grep` does not print lines from a file that is not text, because they could fill the terminal with control characters. It only says that the file matches. **`-I`** skips binary files without a word, and **`-a`** (text) prints them as if they were text:

```console runnable
$ grep -rI -l TODO project | sort
project/.git/config
project/docs/plan.md
project/docs/release notes.md
project/src/app.py
project/src/util.sh

$ grep -a TODO project/src/tool.bin | od -c
0000000   E   L   F  \0   T   O   D   O  \n
0000011
```

`-r` searched the hidden `.git` directory too, which in a real project holds a lot of files nobody wants to search. Three options choose files by name, with a shell-style wildcard in quotes: **`--include=GLOB`** searches only files whose names match it, **`--exclude=GLOB`** skips files whose names match, and **`--exclude-dir=GLOB`** skips directories:

```console runnable
$ grep -r --include='*.py' TODO project
project/src/app.py:# TODO: handle timeout

$ grep -r --exclude-dir=.git -l TODO project | sort
project/docs/plan.md
project/docs/release notes.md
project/src/app.py
project/src/tool.bin
project/src/util.sh

$ grep -r -L TODO project
project/README
```

With no directory named, `grep -r` searches the current directory, `.`. **`-R`** is `-r` that also follows symbolic links to directories, which `-r` does not, and **`rgrep`** is a script that runs `grep -r`:

```console runnable
$ cat /usr/bin/rgrep
#!/bin/sh

exec grep -r "$@"
```

`grep -l` prints one file name a line, which breaks when a name has a space in it, as [[text-processing]] showed with `xargs`. **`-Z`** ends each name with a NUL byte instead, for `xargs -0`:

```console runnable
$ grep -rl TODO project/docs | xargs wc -l
 3 project/docs/plan.md
wc: project/docs/release: No such file or directory
wc: notes.md: No such file or directory
 3 total

$ grep -rlZ TODO project/docs | xargs -0 wc -l | sort
 1 project/docs/release notes.md
 3 project/docs/plan.md
 4 total
```

## Which kind of pattern

`grep` reads its pattern in one of four ways:

| Option | Pattern | Example |
|---|---|---|
| `-G` (the default) | a basic regular expression | `grep 'ab\+'` |
| `-E` | an extended regular expression | `grep -E 'ab+'` |
| `-F` | fixed text: no character is special | `grep -F '1.5'` |
| `-P` | a Perl-compatible regular expression | `grep -P '\d+'` |

**`-F`** is for text you did not write, such as a list of addresses or a line copied from a log, where a `.` or a `[` should mean itself. With `-f`, it also searches for thousands of strings at once quickly. **`-P`** has things the POSIX flavours lack, such as **`\K`**, which drops what was matched so far from the printed match, and a look-ahead **`(?=...)`**, which checks what follows without making it part of the match:

```console runnable
$ grep -o -P 'port \K\d+' app.log
8080

$ grep -o -P '\d+(?=%)' app.log
91
```

The first printed only the number after `port `; the second the number in front of a `%`, without the `%`.

**`egrep`** and **`fgrep`** are the old names for `grep -E` and `grep -F`, from the time when they were separate programs. On this machine they are scripts:

```console runnable
$ cat /usr/bin/fgrep
#!/bin/sh
cmd=${0##*/}
exec grep -F "$@"
```

GNU `grep`'s own version of these scripts also prints a warning that the command is obsolescent; this machine's copy leaves the warning out, which is why `cmd` is set and never used. They still work, and you will meet them in old scripts, but POSIX does not have them, so write `grep -E` and `grep -F`.

## Compressed files and live logs

Old logs are often compressed with `gzip`, and `grep` sees only the compressed bytes. **`zgrep`** takes the same options and searches the text inside:

```console runnable
$ gzip -k app.log

$ grep -c ERROR app.log.gz
0

$ zgrep -c ERROR app.log.gz
2
```

`gzip -k` keeps the original and writes `app.log.gz` next to it.

When `grep` writes into a pipe or a file, it saves up its output and writes it in blocks of a few kilobytes, as [[text-processing]] showed for other programs. With a live log, `tail -f app.log | grep ERROR > errors.txt` can leave `errors.txt` empty for a long time. **`--line-buffered`** makes `grep` write each line as soon as it finds it:

```text
$ tail -f app.log | grep --line-buffered ERROR > errors.txt
```

## The commands

| Command | Does |
|---|---|
| `grep PATTERN files`, `-i`, `-v` | lines that match; ignoring case; lines that do not match |
| `grep -n`, `-c`, `-o`, `-m N` | line numbers; a count of lines; only the matches; stop after N lines |
| `grep -w`, `-x` | whole words only; whole lines only |
| `grep -e P1 -e P2`, `-f FILE`, `--` | several patterns; patterns from a file; end of options |
| `grep -A N`, `-B N`, `-C N` | N lines after, before, or round each match |
| `grep -h`, `-H`, `-l`, `-L` | no file names; always file names; files that match; files that do not |
| `grep -q`, `-s` | status only; no messages about unreadable files |
| `grep -r`, `-R`, `rgrep` | search a tree; following symbolic links; `grep -r` |
| `--include=GLOB`, `--exclude=GLOB`, `--exclude-dir=GLOB` | choose files and directories by name |
| `grep -I`, `-a`, `-Z` | skip binary files; treat them as text; NUL after each file name |
| `grep -G`, `-E`, `-F`, `-P` | basic; extended; fixed text; Perl-compatible |
| `egrep`, `fgrep` | old names for `grep -E` and `grep -F` |
| `zgrep`, `--line-buffered` | search compressed files; write each line at once |

```quiz
id: gr-count-lines
question: "access.log has one line with GET written three times in it, and no other GET. What does  grep -c GET access.log  print?"
options:
  - "3"
  - text: "1"
    correct: true
  - "0"
  - "The line itself, once"
explanation: "-c counts matching lines, not matches. grep -o GET access.log | wc -l counts the matches: 3."
```

```quiz
id: gr-status-error
question: "grep finds two matching lines in a.log, and b.log does not exist. What is the exit status of  grep ERROR a.log b.log ?"
options:
  - "0, because lines were found"
  - "1, because one file had no match"
  - text: "2, because there was an error"
    correct: true
  - "It depends on the order of the files"
explanation: "An error makes the status 2 whatever was found, and -s only hides the message. With -q, a match makes it 0 even with the error."
```

```quiz
id: gr-recursive-tree
question: "Which command lists the .conf files anywhere under /etc that contain the word Listen, without searching other files?"
options:
  - "grep -l Listen /etc/*.conf"
  - "grep -w Listen /etc"
  - text: "grep -r -l -w --include='*.conf' Listen /etc"
    correct: true
  - "grep -L -r Listen /etc --include=conf"
explanation: "-r goes into every directory, --include='*.conf' keeps the files with that ending, -l prints each file's name once and -w keeps Listen a whole word. /etc/*.conf only looks at /etc itself, and grep needs -r to search a directory."
```

```quiz
id: gr-fixed
question: "patterns.txt lists IP addresses such as 10.0.0.1. Why might  grep -F -w -f patterns.txt access.log  be better than  grep -f patterns.txt access.log ?"
options:
  - "-F makes grep read the file faster from disk"
  - "Without -F, grep reads only the first line of patterns.txt"
  - text: "-F treats each dot as a dot, not any character, and -w stops 10.0.0.1 matching inside 10.0.0.12"
    correct: true
  - "-w makes grep ignore case"
explanation: "As regular expressions, the dots in an address match any character. -F makes every pattern fixed text, and -w needs a non-word character or the line's edge on both sides of the match."
```

```quiz
id: gr-binary
question: "grep -r password . prints  grep: ./cache.db: binary file matches. What does that mean?"
options:
  - "cache.db is damaged"
  - text: "cache.db contains a match, but grep will not print its lines because the file is not text; -a would print them"
    correct: true
  - "grep could not open cache.db"
  - "cache.db matched only because -r was given"
explanation: "A file with NUL bytes in it counts as binary. grep reports that it matches instead of printing lines full of control characters. -I skips binary files and -a treats them as text."
```

```mistakes
- **Counting matches with `-c`.** It counts lines. Use `grep -o PATTERN | wc -l`.
- **A pattern that starts with `-`.** `grep` takes it for an option. Write `grep -e -v` or `grep -- -v`.
- **`grep PATTERN dir`.** A directory is not a file to search. Add `-r`.
- **Expecting `grep -r` in alphabetical order.** It follows the directory. Pipe it into `sort`.
- **`grep -l ... | xargs` with spaces in file names.** Use `grep -lZ ... | xargs -0`.
- **Taking status 1 to mean an error.** 1 is "no match"; an error is 2. With `-q`, a match is 0 even after an error.
- **`egrep` and `fgrep` in new scripts.** They are not in POSIX. Write `grep -E` and `grep -F`.
- **`tail -f | grep > file` and waiting.** `grep` saves its output in blocks. Add `--line-buffered`.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/patterns-and-structured-text/grep`.

```task
id: gr-error-files
title: Every file with an error
goal: |
  `~/lab/patterns-and-structured-text/grep/logs` holds log files, some of them in subfolders. Write `with-errors.txt` in `~/lab/patterns-and-structured-text/grep` with the path of each file under `logs`, at any depth, that has `ERROR` in capitals as a word of its own somewhere in it. A word such as `NOERROR` does not count. Write the paths as `logs/...`, one a line, sorted.
setup: |
  mkdir -p /home/learner/lab/patterns-and-structured-text/grep/logs/web /home/learner/lab/patterns-and-structured-text/grep/logs/db
  cd /home/learner/lab/patterns-and-structured-text/grep && rm -f with-errors.txt && printf 'INFO start\nERROR timeout\n' > logs/web/access.log && printf 'INFO start\nINFO stop\n' > logs/web/old.log && printf 'WARN slow query\nERROR deadlock\n' > logs/db/main.log && printf 'status NOERROR\n' > logs/db/dns.log && printf 'error: lowercase only\n' > logs/app.log && printf 'ERROR: disk full\n' > logs/system.log
hints:
  - '`-r` searches the folders inside `logs` too, and `-l` prints each matching file once.'
  - '`-w` keeps `ERROR` a word of its own, so `NOERROR` does not match.'
  - '`grep -r` lists files in the directory''s order; pipe it into `sort`.'
checks:
  - name: with-errors.txt lists the three files with the word ERROR, sorted
    run: cat /home/learner/lab/patterns-and-structured-text/grep/with-errors.txt
    expect: |
      logs/db/main.log
      logs/system.log
      logs/web/access.log
solution: |
  cd ~/lab/patterns-and-structured-text/grep
  grep -r -l -w ERROR logs | sort > with-errors.txt
  cat with-errors.txt
```

```task
id: gr-setting-counts
title: Count the settings in each file
goal: |
  `~/lab/patterns-and-structured-text/grep/conf` holds three `.conf` files. A setting is any line that is not blank and is not a comment, and a comment is a line whose first character other than spaces and tabs is `#`. Write `counts.txt` in `~/lab/patterns-and-structured-text/grep` with each file's count of settings, as `grep -c` prints counts for several files, such as `conf/web.conf:3`, in the order of the file names.
setup: |
  mkdir -p /home/learner/lab/patterns-and-structured-text/grep/conf
  cd /home/learner/lab/patterns-and-structured-text/grep && rm -f counts.txt && printf '# web\nport=80\n\n  # tls=off\ntls=on\nworkers=4\n' > conf/web.conf && printf '# db\n\n\nhost=db1\n\t# old=1\n' > conf/db.conf && printf 'level=info\n' > conf/log.conf
hints:
  - '`-v` selects the lines that do not match, and `-c` counts them for each file.'
  - 'One extended pattern can match both kinds of line to leave out: optional spaces or tabs, then a `#` or the end of the line. `[[:space:]]*` covers spaces and tabs.'
  - '`conf/*.conf` gives the files in name order.'
checks:
  - name: counts.txt has each file's number of settings
    run: cat /home/learner/lab/patterns-and-structured-text/grep/counts.txt
    expect: |
      conf/db.conf:1
      conf/log.conf:1
      conf/web.conf:3
solution: |
  cd ~/lab/patterns-and-structured-text/grep
  grep -c -v -E '^[[:space:]]*(#|$)' conf/*.conf > counts.txt
  cat counts.txt
```

```task
id: gr-blocked
title: Requests from blocked addresses
goal: |
  `~/lab/patterns-and-structured-text/grep/blocked.txt` lists IP addresses, one a line, and `requests.log` in the same folder has one request a line, starting with the client's address. Write `hits.txt` in that folder with every line of `requests.log` whose address is one of the blocked ones, in the log's order. An address must match whole: `10.0.0.12` is not `10.0.0.1`.
setup: |
  mkdir -p /home/learner/lab/patterns-and-structured-text/grep
  cd /home/learner/lab/patterns-and-structured-text/grep && rm -f hits.txt && printf '10.0.0.1\n192.168.7.20\n' > blocked.txt && printf '10.0.0.1 GET /login\n10.0.0.12 GET /\n192.168.7.20 POST /cart\n10.0.0.1 GET /admin\n192.168.7.200 GET /\n172.16.0.5 GET /\n' > requests.log
hints:
  - '`-f blocked.txt` uses every line of the file as a pattern.'
  - '`-F` makes each one fixed text, so a dot is a dot.'
  - '`-w` stops `10.0.0.1` matching the start of `10.0.0.12`.'
checks:
  - name: hits.txt has the three requests from blocked addresses
    run: cat /home/learner/lab/patterns-and-structured-text/grep/hits.txt
    expect: |
      10.0.0.1 GET /login
      192.168.7.20 POST /cart
      10.0.0.1 GET /admin
solution: |
  cd ~/lab/patterns-and-structured-text/grep
  grep -F -w -f blocked.txt requests.log > hits.txt
  cat hits.txt
```
