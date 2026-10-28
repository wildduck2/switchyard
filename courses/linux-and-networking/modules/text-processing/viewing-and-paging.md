---
id: viewing-and-paging
title: Viewing and paging
summary: "Page any command's output with less, and set it up with options: line numbers, long lines cut instead of wrapped, colours, quitting when the text fits. Jump to a line, show only the lines that match, read compressed files through lesspipe, follow a log that gets rotated with tail -F or less +F, rerun a command on a timer with watch, number lines with nl, reverse them with tac and rev, and see the bytes in a file with od, hexdump and hd."
minutes: 45
objectives:
  - Page any command's output with `less`, and use `-N`, `-S`, `-R`, `-F`, `-X` and `-i`, on the command line or in `LESS`
  - Jump to a line, show only matching lines with `&`, start at a match, and read compressed files through `lesspipe`
  - Follow a log with `tail -f`, `tail -F` and `less +F`, and say which one keeps up when the log is rotated
  - Rerun a command on a timer with `watch`, and wait for its output to change with `watch -g`
  - Number lines with `nl`, reverse them with `tac` and `rev`, and read a file's bytes with `od`, `hexdump` and `hd`
sources:
  - title: "less(1)"
    url: https://manpages.debian.org/unstable/less/less.1.en.html
  - title: "lesspipe(1)"
    url: https://manpages.debian.org/unstable/less/lesspipe.1.en.html
  - title: "GNU coreutils: tail invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/tail-invocation.html
  - title: "watch(1)"
    url: https://man7.org/linux/man-pages/man1/watch.1.html
  - title: "GNU coreutils: nl invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/nl-invocation.html
  - title: "GNU coreutils: od invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/od-invocation.html
  - title: "hexdump(1)"
    url: https://man7.org/linux/man-pages/man1/hexdump.1.html
  - title: "LPIC-1 objective 103.2"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "less's home page: frequently asked questions"
    url: https://www.greenwoodsoftware.com/less/faq.html
    kind: docs
    note: "Colours, key bindings with lesskey, and why less clears the screen when it quits, answered by its author."
---

## Any output into less

[[getting-started]] paged a file with `less`, moved with Space and **b**, searched with **/** and quit with **q**. `less` reads standard input when it is given no file, so it pages any command's output:

```console runnable
$ mkdir -p ~/lab/text-processing/viewing-and-paging

$ cd ~/lab/text-processing/viewing-and-paging

$ ls /usr/bin | less
```

The same keys work, and **q** brings back the prompt. A pipe into `less` is how to read output that scrolls past too fast.

Programs that page their own output, such as `man` and `git`, run the program named in the variable **`PAGER`**, and Debian's **`pager`** when it is not set. `pager` is a link to the system's choice:

```console runnable
$ readlink -f /usr/bin/pager
/usr/bin/less
```

## Options

`less` takes options on its command line. The screens here are from a terminal 90 columns wide and 12 lines tall. **`-N`** numbers the lines:

```console runnable
$ less -N /usr/share/common-licenses/GPL-3
```

```text
      1                     GNU GENERAL PUBLIC LICENSE
      2                        Version 3, 29 June 2007
      3
      4  Copyright (C) 2007 Free Software Foundation, Inc. <https://fsf.org/>
      5  Everyone is permitted to copy and distribute verbatim copies
      6  of this license document, but changing it is not allowed.
      7
      8                             Preamble
      9
     10   The GNU General Public License is a free, copyleft license for
     11 software and other kinds of works.
/usr/share/common-licenses/GPL-3
```

**`-S`**, *chop*, cuts long lines at the edge of the screen instead of wrapping them, so each line of a wide table stays on one screen line:

```console runnable
$ cat > wide.csv << 'EOF'
> id,name,email,city,country,signed_up,plan,seats,last_seen,notes
> 1,Amira Haddad,amira@example.com,Lisbon,Portugal,2025-03-14,team,12,2026-10-27,renewal call booked
> 2,Ben Okafor,ben.okafor@example.org,Lagos,Nigeria,2024-11-02,personal,1,2026-10-26,asked about yearly billing
> 3,Chen Wei,chen@example.net,Taipei,Taiwan,2026-01-20,team,40,2026-10-28,moving to the business plan
> EOF

$ less -S wide.csv
```

```text
id,name,email,city,country,signed_up,plan,seats,last_seen,notes
1,Amira Haddad,amira@example.com,Lisbon,Portugal,2025-03-14,team,12,2026-10-27,renewal ca>
2,Ben Okafor,ben.okafor@example.org,Lagos,Nigeria,2024-11-02,personal,1,2026-10-26,asked >
3,Chen Wei,chen@example.net,Taipei,Taiwan,2026-01-20,team,40,2026-10-28,moving to the bus>
~
~
~
~
~
~
~
(END)
```

A **`>`** at the right edge marks a line that goes on past it, and **`~`** marks screen lines past the end of the file. The prompt says **`(END)`**: the whole file is on the screen. The **Right arrow** moves the view half a screen to the right, here 45 columns, and **Left arrow** moves it back:

```text
ts,last_seen,notes
gal,2025-03-14,team,12,2026-10-27,renewal call booked
eria,2024-11-02,personal,1,2026-10-26,asked about yearly billing
6-01-20,team,40,2026-10-28,moving to the business plan
~
~
~
~
~
~
~
(END)
```

Other options worth knowing:

| Option | Does |
|---|---|
| **`-R`** | shows colours: passes a program's colour codes through instead of showing them as `ESC[…m`, as in `ls --color=always \| less -R` |
| **`-F`** | quits at once when the text fits on one screen |
| **`-X`** | leaves the text on the terminal when `less` quits, instead of clearing it |
| **`-i`** | searches ignore case, unless the search has a capital letter in it |
| **`+G`**, **`+/WORD`** | start at the end, or at the first match of WORD |

`-F` and `-X` together make `less` act like `cat` for short output:

```console runnable
$ printf 'one\ntwo\nthree\n' > short.txt

$ less -FX short.txt
one
two
three
```

The three lines fitted, so `less` printed them and quit, and `-X` left them on the screen. Options you always want go in the variable **`LESS`**, which `less` reads every time it starts, as in `export LESS=-iR` in `~/.bashrc`. Git sets `LESS=FRX` for its pager when `LESS` is not set. Inside `less`, typing an option such as `-N` and Enter switches it on or off.

## Moving and filtering

A number before a key repeats or aims it. Inside `less`:

| Keys | Do |
|---|---|
| `50g` | go to line 50 |
| `30%` | go to 30% of the way through the file |
| `=` | show the file name, the lines on the screen, and how far through you are |
| `ma`, then `'a` | mark the place as `a`, and come back to it later |
| `&WORD` then Enter | show only the lines that contain WORD; `&` and Enter alone shows all again |
| `F` | follow: wait for lines added to the file, as `tail -f` does |
| `v` | open the file in your editor |
| `:n`, `:p` | next and previous file, when `less` was given several |

On the licence's first screen, `=` replaced the prompt with this until Enter was pressed:

```text
/usr/share/common-licenses/GPL-3 lines 1-11/674 byte 425/35149 1%  (press RETURN)
```

Lines 1 to 11 of 674 were on the screen, the first 425 of its 35149 bytes, 1% of the way through.

**`&`** filters instead of jumping. In the licence, with `-N` still on, `&warranty` kept the lines with that word, and the numbers show where each one is in the file:

```text
     45 that there is no warranty for this free software.  For both users' and
    106 tells the user that there is no warranty for the work (except to the
    202 keep intact all notices of the absence of any warranty; and give all
    206 and you may offer support or warranty protection for a fee.
    330 requirement to continue to provide support service, warranty, or updates
    365     a) Disclaiming warranty or limiting liability differently from the
    614   If the disclaimer of warranty and limitation of liability provided
    618 Program, unless a warranty or assumption of liability accompanies a
    631 state the exclusion of warranty; and each file should have at least
    643     but WITHOUT ANY WARRANTY; without even the implied warranty of
~
& (END)
```

Ten of the 674 lines matched, and the prompt starts with **`&`** while a filter is on. The match is case-sensitive: line 643 is there for its lower-case `warranty`. `-i` would match `WARRANTY` too.

## Compressed files: lesspipe

`less` can show what is inside a file that is not text, through a helper named in the variable **`LESSOPEN`**:

```console runnable
$ echo "$LESSOPEN"
| /usr/bin/lesspipe %s
```

Ubuntu's `~/.bashrc` sets it by running **`lesspipe`**, which prints the commands to set `LESSOPEN` and `LESSCLOSE`. The `|` at the start means: run `lesspipe FILE` and page what it prints. For a `.gz` file it prints the text uncompressed, for a `.tar` file the list of members, and for a `.deb` package its description and files. Run it yourself to see what `less` would show:

```console runnable
$ gzip -c /usr/share/common-licenses/GPL-3 > gpl.txt.gz

$ lesspipe gpl.txt.gz | head -2
                    GNU GENERAL PUBLIC LICENSE
                       Version 3, 29 June 2007

$ less gpl.txt.gz
```

`less gpl.txt.gz` shows the licence as text, where without `lesspipe` it would show compressed bytes. **`lessfile`** does the same job, writing the result to a temporary file first. Two more helpers come with `less`: **`lesskey`** reads a file of your own key bindings, `~/.config/lesskey`, and **`lessecho`** expands file names the way `less`'s `:e` command does.

## Following a file

`tail -f` follows a file, as [[getting-started]] showed. Logs get **rotated**: the program that manages them renames `app.log` to `app.log.1` and starts a new, empty `app.log`. `tail -f` follows the open file, whatever it is now called. **`tail -F`** follows the *name*, and opens the new file when one replaces it:

```console runnable
$ printf 'line 1\nline 2\n' > app.log

$ ( (sleep 1; mv app.log app.log.1; echo 'line 3' > app.log) & ); tail -F app.log
line 1
line 2
tail: 'app.log' has been replaced;  following new file
line 3
^C
```

The round brackets started the rotation in the background, without the job number Bash prints for `&` on its own. One second in, `app.log` was renamed and a new one made with `line 3`. `tail -F` said so on standard error and printed the new file, some five seconds later: the sandbox's files are on *overlayfs*, where `tail` does not rely on the kernel's notices of changes, so it checks the file every second and looks the name up again after five checks with no news. On a disk's own file system, such as ext4, it notices at once. The same with `tail -f`:

```console runnable
$ ( (sleep 1; mv app.log app.log.1; echo 'line 4' > app.log) & ); tail -f app.log
line 3
^C
```

`tail -f` kept reading the file it had open, now named `app.log.1`, and never saw `line 4`. Use `-F` on logs. `tail --pid=PID -f FILE` stops following when the process PID ends.

**`less +F`** starts `less` in follow mode, the **F** key from the table. **Ctrl-C** stops following without leaving `less`, so you can scroll back and search, and **F** follows again:

```console runnable
$ less +F app.log
```

## Running a command again and again: watch

**`watch`** runs a command every two seconds and shows its output full-screen, until Ctrl-C:

```console runnable
$ watch -n 1 'wc -l app.log app.log.1'
```

The first line of the screen is `watch`'s title: the interval, the command, the host name and the time. **`-n 1`** runs the command every second. `watch` runs it with `sh -c`, so quote a command with pipes or redirections in it, as here. **`-d`** highlights what changed since the last run, and **`-t`** leaves out the title.

**`-g`** quits as soon as the output changes, which turns `watch` into a way to wait for something:

```console runnable
$ mkdir incoming

$ ( (sleep 3; touch incoming/report.csv) & ); watch -g -t ls incoming; echo "something arrived"
something arrived
```

`watch` showed the empty folder for three seconds. When `report.csv` appeared, the output of `ls incoming` changed, and `watch` quit. Its screen went away, so only the `echo` is left.

## Numbering lines: nl

**`nl`** prints a file with line numbers. By default it numbers only lines that have something on them:

```console runnable
$ printf 'roses are red\n\nviolets are blue\n' > poem.txt

$ nl poem.txt
     1	roses are red

     2	violets are blue

$ nl -b a -w 3 -s '. ' poem.txt
  1. roses are red
  2.
  3. violets are blue

$ cat -n poem.txt
     1	roses are red
     2
     3	violets are blue
```

- `nl`'s numbers are six places wide, then a tab, which the terminal shows as spaces to the next tab stop. The empty line got no number.
- **`-b a`** numbers *all* body lines, **`-w 3`** makes the numbers three places wide, and **`-s '. '`** puts `. ` between the number and the line instead of the tab.
- `cat -n` numbers every line, in `nl`'s layout.

**`-v 10`** starts at 10, and **`-i 10`** counts up by 10.

## Backwards: tac and rev

**`tac`**, `cat` spelled backwards, prints the lines last first. **`rev`** reverses the characters in each line:

```console runnable
$ tac poem.txt
violets are blue

roses are red

$ rev <<< 'stressed'
desserts
```

`tac` is the quick way to read a log newest first: `tac app.log | less`.

## The bytes in a file

Text on the screen hides bytes: a character that takes several bytes, a carriage return, a tab. **`od`**, *octal dump*, shows each one:

```console runnable
$ printf 'h\xc3\xa9llo\r\n' > word.txt

$ cat word.txt
héllo

$ od -c word.txt
0000000   h 303 251   l   l   o  \r  \n
0000010
```

`printf` wrote eight bytes, with `\x` giving two of them in hexadecimal. `cat` showed `héllo`. **`od -c`** shows a printable byte as itself and any other as a backslash code or a number in octal: `é` is two bytes, octal 303 and 251, its UTF-8 encoding, and the line ends with `\r`, a carriage return, before the `\n`. The numbers on the left are offsets, also in octal: `0000010` is 8, the length of the file.

Octal is `od`'s old default. **`-A d`** prints the offsets in decimal, and **`-t x1`** each byte as two hexadecimal digits:

```console runnable
$ od -A d -t x1 word.txt
0000000 68 c3 a9 6c 6c 6f 0d 0a
0000008
```

**`hexdump -C`**, the *canonical* layout, shows the hexadecimal and the text side by side, with a dot for each byte that is not printable. **`hd`** is the same command:

```console runnable
$ hexdump -C word.txt
00000000  68 c3 a9 6c 6c 6f 0d 0a                           |h..llo..|
00000008

$ hd word.txt
00000000  68 c3 a9 6c 6c 6f 0d 0a                           |h..llo..|
00000008

$ hexdump word.txt
0000000 c368 6ca9 6f6c 0a0d
0000008
```

The offsets are in hexadecimal. Without `-C`, `hexdump` groups the bytes in pairs and prints each pair with the second byte first, `c368` for `68 c3`, the order the processor keeps two-byte numbers in. Use `-C` or `hd` for files.

The first bytes of a file often say what it is. Every program on Linux starts with byte 127 and the letters `ELF`; **`-N 4`** reads four bytes:

```console runnable
$ od -c -N 4 /usr/bin/ls
0000000 177   E   L   F
0000004
```

The `file` command in [[files-and-directories]] reads these *magic numbers* to name a file's type.

## The commands

| Command | Does |
|---|---|
| `cmd \| less`, `less file` | page output or a file |
| `less -N`, `-S`, `-R`, `-F`, `-X`, `-i` | line numbers, chop long lines, colours, quit if it fits, keep the text, case-free search |
| `less +G file`, `less +/WORD file`, `less +F file` | start at the end, at a match, or following |
| `export LESS=-iR` | options for every `less` |
| `lesspipe`, `lessfile` | the helpers that let `less` show compressed and packed files |
| `tail -f file`, `tail -F file` | follow the open file, or the name across rotations |
| `watch -n N 'cmd'`, `watch -d`, `watch -t`, `watch -g` | rerun every N seconds, highlight changes, no title, quit on a change |
| `nl file`, `nl -b a -w N -s SEP file` | number the lines that have text, or all of them, N wide, with SEP |
| `tac file`, `rev file` | lines last first; each line's characters backwards |
| `od -c file`, `od -A d -t x1 file`, `od -N N` | bytes as characters, or as hexadecimal; only N bytes |
| `hexdump -C file`, `hd file` | hexadecimal and text side by side |

```quiz
id: vp-filter
question: "In less, what does typing  &ERROR  and Enter do?"
options:
  - "Jumps to the next line with ERROR in it"
  - text: "Shows only the lines that contain ERROR, until you filter again"
    correct: true
  - "Runs a command called ERROR in the background"
  - "Marks the current line as ERROR"
explanation: "& filters the lines shown; & and Enter on its own shows them all again. /ERROR jumps to a match and keeps every line."
```

```quiz
id: vp-follow-rotated
question: "A log is rotated: app.log is renamed app.log.1 and a new app.log is made. Which command goes on showing the lines written to the new app.log?"
options:
  - "tail -f app.log"
  - text: "tail -F app.log"
    correct: true
  - "tail -n 0 app.log"
  - "cat app.log"
explanation: "tail -f follows the file it opened, which is now app.log.1. tail -F follows the name, and reopens it when another file takes it."
```

```quiz
id: vp-od-offset
question: "od -c on an 8-byte file ends with the line  0000010 . Why 10?"
options:
  - "The file has 10 bytes"
  - text: "The offsets are in octal, and octal 10 is 8"
    correct: true
  - "od adds two bytes for the line ending"
  - "It is the number of lines"
explanation: "od prints offsets in octal unless -A says otherwise; -A d prints them in decimal. The last line is the offset just past the last byte, which is the file's length."
```

```quiz
id: vp-nl-blank
question: "Which command numbers every line of notes.txt, the empty ones too?"
options:
  - "nl notes.txt"
  - text: "nl -b a notes.txt"
    correct: true
  - "nl -s a notes.txt"
  - "tac -n notes.txt"
explanation: "nl numbers only lines with text on them by default; -b a numbers all of them, as cat -n does. -s sets what goes between the number and the line."
```

```mistakes
- **`tail -f` on a log that gets rotated.** It keeps reading the renamed file and shows nothing new. Use `tail -F`.
- **Colour codes in `less` as `ESC[01;34m`.** The program sent colours into a pipe. Add `-R` to `less`, or leave out `--color=always`.
- **A pipe or `>` in a `watch` command without quotes.** The shell runs the pipe on `watch`'s output instead. Quote the whole command: `watch 'ls | wc -l'`.
- **Expecting `nl` to number empty lines.** It skips them by default. Use `nl -b a`, or `cat -n`.
- **Reading `od`'s offsets as decimal.** They are octal. Use `-A d`, or `hexdump -C`, whose offsets are hexadecimal.
- **Plain `hexdump` on a file.** It swaps the bytes in each pair. Use `hexdump -C` or `hd`.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/text-processing/viewing-and-paging`.

```task
id: vp-numbered
title: Number every step
goal: |
  `~/lab/text-processing/viewing-and-paging/steps.txt` lists steps, with empty lines between some of them. Write `steps-numbered.txt` in that folder: every line of `steps.txt`, the empty ones too, numbered from 1, each number two places wide and followed by `) ` and the line, as in ` 1) Install the package.`
setup: |
  mkdir -p /home/learner/lab/text-processing/viewing-and-paging
  cd /home/learner/lab/text-processing/viewing-and-paging && rm -f steps-numbered.txt && printf 'Install the package.\n\nEdit the config file.\nRestart the service.\n\nCheck the log.\n' > steps.txt
hints:
  - '`nl` numbers lines, but by default not the empty ones.'
  - '`-b a` numbers all lines, `-w` sets the width and `-s` what comes after the number.'
checks:
  - name: steps-numbered.txt numbers all six lines
    run: cat /home/learner/lab/text-processing/viewing-and-paging/steps-numbered.txt
    expect: |2
       1) Install the package.
       2)
       3) Edit the config file.
       4) Restart the service.
       5)
       6) Check the log.
solution: |
  cd ~/lab/text-processing/viewing-and-paging
  nl -b a -w 2 -s ') ' steps.txt > steps-numbered.txt
  cat steps-numbered.txt
```

```task
id: vp-magic
title: Read a file's signature
goal: |
  `~/lab/text-processing/viewing-and-paging/mystery.bin` starts with the four bytes that say what kind of file it is. Write those four bytes into `magic.txt` in that folder, on one line, each as two hexadecimal digits with a space between them, as in `7f 45 4c 46`.
setup: |
  mkdir -p /home/learner/lab/text-processing/viewing-and-paging
  cd /home/learner/lab/text-processing/viewing-and-paging && rm -f magic.txt && printf 'hello\n' | gzip -n > mystery.bin
hints:
  - '`od -t x1` prints each byte as two hexadecimal digits.'
  - '`-N 4` reads only four bytes, and `-A n` leaves out the offsets.'
checks:
  - name: magic.txt holds the four bytes
    run: cat /home/learner/lab/text-processing/viewing-and-paging/magic.txt
    expect: 1f 8b 08 00
  - name: magic.txt is one line
    run: wc -l < /home/learner/lab/text-processing/viewing-and-paging/magic.txt
    expect: "1"
solution: |
  cd ~/lab/text-processing/viewing-and-paging
  od -A n -t x1 -N 4 mystery.bin > magic.txt
  cat magic.txt
```

```task
id: vp-newest-first
title: The latest events first
goal: |
  `~/lab/text-processing/viewing-and-paging/events.log` has one event per line, oldest first. Write `recent.txt` in that folder with its last three events, newest first.
setup: |
  mkdir -p /home/learner/lab/text-processing/viewing-and-paging
  cd /home/learner/lab/text-processing/viewing-and-paging && rm -f recent.txt && printf '09:00 service started\n09:05 user ana logged in\n09:12 backup finished\n09:20 user ben logged in\n09:31 disk 80%% full\n09:40 user ana logged out\n' > events.log
hints:
  - '`tail -n 3` keeps the last three lines.'
  - '`tac` turns lines around, last first.'
checks:
  - name: recent.txt holds the last three events, newest first
    run: cat /home/learner/lab/text-processing/viewing-and-paging/recent.txt
    expect: |
      09:40 user ana logged out
      09:31 disk 80% full
      09:20 user ben logged in
solution: |
  cd ~/lab/text-processing/viewing-and-paging
  tail -n 3 events.log | tac > recent.txt
  cat recent.txt
```
