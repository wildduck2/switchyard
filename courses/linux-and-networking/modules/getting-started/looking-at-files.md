---
id: looking-at-files
title: Looking at files
summary: "Print a file with cat, count its lines, words and bytes with wc, read its first or last lines with head and tail, and page through a long one with less: move, search and quit. See what cat hides, such as a missing last newline, tabs and Windows line endings, with cat -A, and stop a command that waits, such as tail -f, with Ctrl-C."
minutes: 35
objectives:
  - Print one or more files with `cat`, numbered with `-n`, and join files into one
  - Count a file's lines, words and bytes with `wc`
  - Print the first or last lines of a file with `head` and `tail`, and everything from a given line with `tail -n +N`
  - Page through a long file with `less`, search it, and quit
  - Show tabs, line ends and Windows line endings with `cat -A`
  - Follow a growing file with `tail -f`, and stop it with Ctrl-C
sources:
  - title: "LPIC-1 objective 103.2: Process text streams using filters"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
  - title: "GNU coreutils: cat invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/cat-invocation.html
  - title: "GNU coreutils: head invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/head-invocation.html
  - title: "GNU coreutils: tail invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/tail-invocation.html
  - title: "GNU coreutils: wc invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/wc-invocation.html
  - title: "less(1)"
    url: https://man7.org/linux/man-pages/man1/less.1.html
resources:
  - title: "less's home page"
    url: https://www.greenwoodsoftware.com/less/
    kind: reference
    note: "The pager's own documentation and its full list of commands."
  - title: "The Linux Command Line, chapter 3: Exploring the System"
    url: https://linuxcommand.org/tlcl.php
    kind: book
    note: "less and the system's text files again, with a list of places worth reading."
---

## Printing a file: cat

`cat` prints files. Make a directory and two small files to look at:

```console runnable
$ mkdir -p ~/lab/getting-started/looking-at-files

$ cd ~/lab/getting-started/looking-at-files

$ printf 'first\nsecond\nthird\n' > three.txt

$ cat three.txt
first
second
third

$ cat -n three.txt
     1	first
     2	second
     3	third
```

**`cat three.txt`** prints the file as it is, three lines. **`-n`**, *number*, puts a line number in front of each, padded to six columns and followed by a tab.

The name is short for *concatenate*, to join one after another, which is what it does with several files:

```console runnable
$ printf 'fourth\n' > four.txt

$ cat three.txt four.txt
first
second
third
fourth

$ cat three.txt four.txt > all.txt

$ cat -n all.txt
     1	first
     2	second
     3	third
     4	fourth
```

**`cat three.txt four.txt`** prints the first file and then the second, as one stream of lines. With **`>`**, that stream goes into **`all.txt`**, which now holds all four lines: one file made of two. `cat` adds nothing between them, so a file that does not end in a newline runs straight into the next; the end of this lesson shows one.

## Counting: wc

`wc`, *word count*, counts lines, words and bytes:

```console runnable
$ wc all.txt
 4  4 26 all.txt

$ wc -l all.txt
4 all.txt

$ wc -w all.txt
4 all.txt

$ wc -c all.txt
26 all.txt
```

**`4  4 26 all.txt`** is **4** lines, **4** words and **26** bytes, then the file's name. A word is a run of characters between spaces, tabs or newlines. The 26 bytes are the 22 letters of `first`, `second`, `third` and `fourth` and their 4 newlines. **`-l`**, **`-w`** and **`-c`** ask for one count each: lines, words and bytes.

```console runnable
$ wc -l /usr/share/common-licenses/GPL-3 /etc/services
  674 /usr/share/common-licenses/GPL-3
  365 /etc/services
 1039 total
```

With several files `wc` prints a line for each and a **`total`**. **`/usr/share/common-licenses/GPL-3`** is the GNU General Public License, the licence Bash, the coreutils and many of the system's other programs are released under, **674** lines long; **`/etc/services`**, the list of network services and their port numbers that [[tcp-and-traffic]] reads, has **365**. Both are too long to read with `cat`: the start would scroll off the top before you saw it.

```quiz
id: looking-wc-columns
question: wc notes.txt prints 12 80 431 notes.txt. How many lines does notes.txt have?
options:
  - text: "12"
    correct: true
  - "80"
  - "431"
  - It depends on the terminal's width
explain: wc prints lines, words and bytes, in that order, then the name. 80 is the number of words and 431 the number of bytes. A line ends at a newline, however wide the terminal is.
```

## The start and the end: head and tail

```console runnable
$ head /usr/share/common-licenses/GPL-3
                    GNU GENERAL PUBLIC LICENSE
                       Version 3, 29 June 2007

 Copyright (C) 2007 Free Software Foundation, Inc. <https://fsf.org/>
 Everyone is permitted to copy and distribute verbatim copies
 of this license document, but changing it is not allowed.

                            Preamble

  The GNU General Public License is a free, copyleft license for

$ head -n 3 /usr/share/common-licenses/GPL-3
                    GNU GENERAL PUBLIC LICENSE
                       Version 3, 29 June 2007

```

`head` prints the first **10** lines of a file, blank ones included: the title, the version and the date, the copyright notice, and the start of the preamble. **`-n 3`** asks for three, as in the earlier lesson on options, and the third is the blank line after the date.

```console runnable
$ tail -n 3 /usr/share/common-licenses/GPL-3
the library.  If this is what you want to do, use the GNU Lesser General
Public License instead of this License.  But first, please read
<https://www.gnu.org/licenses/why-not-lgpl.html>.

$ tail -n +672 /usr/share/common-licenses/GPL-3
the library.  If this is what you want to do, use the GNU Lesser General
Public License instead of this License.  But first, please read
<https://www.gnu.org/licenses/why-not-lgpl.html>.
```

`tail` is the other end: the last 10 lines, or **`-n 3`** for the last three. **`-n +672`**, with a plus, means *starting at line 672*, and prints to the end. The file has 674 lines, so that is lines 672, 673 and 674, the same three. `tail -n +2` is how you skip a file's first line, such as the column names at the top of a table.

Together they reach the middle of a file:

```console runnable
$ head -n 20 /usr/share/common-licenses/GPL-3 > top.txt

$ tail -n 5 top.txt
share and change all versions of a program--to make sure it remains free
software for all its users.  We, the Free Software Foundation, use the
GNU General Public License for most of our software; it applies also to
any other work released this way by its authors.  You can apply it to
your programs, too.
```

`top.txt` holds the first 20 lines, and the last 5 of those are lines **16 to 20** of the licence. [[text-processing]] joins the two with a pipe, `|`, with no file in between.

```quiz
id: looking-tail-plus
question: A file has 50 lines. Which lines does tail -n +45 print?
options:
  - The last 45, lines 6 to 50
  - text: Lines 45 to 50
    correct: true
  - Line 45 only
  - The first 45 lines
explain: With a + in front, the number is the line to start at, and tail prints from there to the end. Without it, tail -n 45 would print the last 45 lines.
```

## Reading a long file: less

`less` is a **pager**: it shows a file one screen at a time and waits for keys. Open the licence:

```console runnable
$ less /usr/share/common-licenses/GPL-3
```

`less` takes over the whole terminal. In a terminal 14 lines tall, it shows the first 13 lines of the file and, on the last line, its name:

```text
                    GNU GENERAL PUBLIC LICENSE
                       Version 3, 29 June 2007

 Copyright (C) 2007 Free Software Foundation, Inc. <https://fsf.org/>
 Everyone is permitted to copy and distribute verbatim copies
 of this license document, but changing it is not allowed.

                            Preamble

  The GNU General Public License is a free, copyleft license for
software and other kinds of works.

  The licenses for most software and other practical works are designed
/usr/share/common-licenses/GPL-3
```

Your terminal is likely taller and shows more. The last line is **`less`'s prompt**: the file's name at first, then a **`:`** once you move. Nothing you type goes to the shell while `less` runs; each key is a command to `less`. Press **Space** for the next screen:

```text
to take away your freedom to share and change the works.  By contrast,
the GNU General Public License is intended to guarantee your freedom to
share and change all versions of a program--to make sure it remains free
software for all its users.  We, the Free Software Foundation, use the
GNU General Public License for most of our software; it applies also to
any other work released this way by its authors.  You can apply it to
your programs, too.

  When we speak of free software, we are referring to freedom, not
price.  Our General Public Licenses are designed to make sure that you
have the freedom to distribute copies of free software (and charge for
them if you wish), that you receive source code or can get it if you
want it, that you can change the software or use pieces of it in new
:
```

The screen starts where the last one ended, and the prompt is now **`:`**. Press **b** to go back a screen. To search, type **`/`**, then the text, then Enter. `/warranty` looks from the top line of the screen down, jumps to the first line that holds `warranty`, and shows it at the top, the word highlighted:

```text
that there is no warranty for this free software.  For both users' and
authors' sake, the GPL requires that modified versions be marked as
changed, so that their problems will not be attributed erroneously to
authors of previous versions.

  Some devices are designed to deny users access to install or run
modified versions of the software inside them, although the manufacturer
can do so.  This is fundamentally incompatible with the aim of
protecting users' freedom to change the software.  The systematic
pattern of such abuse occurs in the area of products for individuals to
use, which is precisely where it is most unacceptable.  Therefore, we
have designed this version of the GPL to prohibit the practice for those
products.  If such problems arise substantially in other domains, we
:
```

**n** jumps to the next match, further down:

```text
tells the user that there is no warranty for the work (except to the
extent that warranties are provided), that licensees may convey the
work under this License, and how to view a copy of this License.  If
the interface presents a list of user commands or options, such as a
menu, a prominent item in the list meets this criterion.

  1. Source Code.

  The "source code" for a work means the preferred form of the work
for making modifications to it.  "Object code" means any non-source
form of a work.

  A "Standard Interface" means an interface that either is an official
:
```

**G** goes to the end of the file, where the prompt says **`(END)`**:

```text
might be different; for a GUI interface, you would use an "about box".

  You should also get your employer (if you work as a programmer) or school,
if any, to sign a "copyright disclaimer" for the program, if necessary.
For more information on this, and how to apply and follow the GNU GPL, see
<https://www.gnu.org/licenses/>.

  The GNU General Public License does not permit incorporating your program
into proprietary programs.  If your program is a subroutine library, you
may consider it more useful to permit linking proprietary applications with
the library.  If this is what you want to do, use the GNU Lesser General
Public License instead of this License.  But first, please read
<https://www.gnu.org/licenses/why-not-lgpl.html>.
(END)
```

**g** goes back to the first line, and **q** quits. The terminal comes back as it was before `less` started, with the prompt under the `less` command line: `less` draws on a screen of its own and leaves none of the file behind.

| Key | What it does |
| --- | --- |
| Space, or f | Next screen |
| b | Previous screen |
| Down arrow or j, Up arrow or k | One line down, one line up |
| `/text` then Enter | Search forward for `text` |
| `?text` then Enter | Search backward |
| n, N | Next match, previous match |
| g, G | First line, last line |
| h | Help: every key `less` knows |
| q | Quit |

`less` is the pager the manual pages open in, so these keys work there too; this module's last lesson uses them. Its name is a play on an older pager, `more`, which it set out to improve on.

```quiz
id: looking-less-quit
question: You opened a file with less and the prompt at the bottom says (END). How do you get back to the shell?
options:
  - Press Ctrl-D
  - Type exit and press Enter
  - text: Press q
    correct: true
  - Press Enter
explain: q quits less from anywhere in the file. (END) only says you reached the last line; less keeps waiting for keys until you quit. Typing exit would be read as less commands, not passed to the shell.
```

## What cat does not show

A file whose last line has no newline puts the shell's prompt on the same line:

```console runnable
$ printf 'no newline' > nonl.txt

$ cat nonl.txt
no newlinelearner@node1:~/lab/getting-started/looking-at-files$
```

`printf` was given no `\n`, so `nonl.txt` is the 10 bytes **`no newline`** and nothing after. `cat` prints them, and the prompt starts right where they end. Nothing is wrong with the file or the terminal: the shell prints its prompt wherever the last output stopped. Most text files end in a newline, and programs that read lines may skip a last line without one.

Some characters print as space, or not at all. **`-A`**, *show all*, makes them visible:

```console runnable
$ printf 'name\tage\r\nann\t34\r\n' > win.txt

$ cat win.txt
name	age
ann	34

$ cat -A win.txt
name^Iage^M$
ann^I34^M$

$ cat -A three.txt
first$
second$
third$
```

`win.txt` has a **tab**, `\t`, between its columns, and each line ends with `\r\n`, a carriage return before the newline, as files written on Windows do. Plain `cat` shows the tab as spaces and the carriage return as nothing. `cat -A` shows a tab as **`^I`**, a carriage return as **`^M`**, and the end of each line as **`$`**. **`three.txt`** ends each line with **`$`** alone: the Linux line ending, a newline and nothing before it.

A Windows line ending is a common reason a script or a settings file fails on Linux while looking right on the screen: the program reads `age^M` where you see `age`. `file` from the last lesson reports it as `with CRLF line terminators`.

## Following a file: tail -f

`tail -f`, *follow*, prints the last lines and then waits, printing each line added to the file, until you stop it:

```console runnable
$ tail -f all.txt
first
second
third
fourth
^C

$ echo $?
130
```

`all.txt` has four lines, so `tail` prints all of them, and the prompt does not come back: `tail` is waiting for more. Nothing writes to `all.txt`, so nothing more comes. **Ctrl-C**, the Control key and C together, stops the command running in the terminal, and the terminal shows it as **`^C`**. The exit status is **130**: 128 plus 2, the number of the signal Ctrl-C sends, as [[processes]] explains. Ctrl-C is the way out of any command that waits; `tail -f` is how you watch a log as a program writes it, which [[logs]] does.

## When cat cannot read a file

```console runnable
$ cat nosuch.txt
cat: nosuch.txt: No such file or directory

$ cat /etc/shadow
cat: /etc/shadow: Permission denied
```

**`No such file or directory`**: nothing has that name here. **`Permission denied`**: `/etc/shadow` exists, but it holds the accounts' password hashes, so ordinary users may not read it. [[users-and-permissions]] reads it with `sudo`.

```mistakes
- **Using `cat` on a long file.** It scrolls past before you can read it. Use `less`, or `head` and `tail` for the ends.
- **Typing shell commands into `less`.** Every key is a `less` command. Press `q` first.
- **Confusing `tail -n 5` with `tail -n +5`.** The first prints the last five lines; the second prints from line 5 to the end.
- **Running `cat` on a program.** A binary file prints as garbage and can leave the terminal in a strange state. Check with `file` first; if it happens, the command `reset` puts the terminal right.
- **Missing a Windows line ending.** It is invisible to plain `cat`. `cat -A` shows `^M$` at the end of such lines.
- **Waiting for `tail -f` to finish.** It never does; Ctrl-C stops it.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/getting-started/looking-at-files`.

```task
id: looking-first-last
title: Save the first and last lines of a list
goal: |
  The button below makes `~/lab/getting-started/looking-at-files/guests.txt`, a list of twelve names. In that directory, write `first3.txt` with its first three lines and `last2.txt` with its last two.
setup: |
  d=/home/learner/lab/getting-started/looking-at-files
  mkdir -p "$d"
  printf '%s\n' Ada Ben Cleo Dev Eli Fay Gus Hana Ivo Jan Kim Lou > "$d/guests.txt"
hints:
  - '`head -n 3` prints the first three lines, and `tail -n 2` the last two.'
  - '`>` sends what a command prints into a file.'
checks:
  - name: first3.txt holds the first three names
    run: cat /home/learner/lab/getting-started/looking-at-files/first3.txt
    expect: |
      Ada
      Ben
      Cleo
  - name: last2.txt holds the last two names
    run: cat /home/learner/lab/getting-started/looking-at-files/last2.txt
    expect: |
      Kim
      Lou
solution: |
  cd ~/lab/getting-started/looking-at-files
  head -n 3 guests.txt > first3.txt
  tail -n 2 guests.txt > last2.txt
  cat first3.txt last2.txt
```

```task
id: looking-skip-header
title: Keep a table without its notes
goal: |
  The button below makes `~/lab/getting-started/looking-at-files/sales.csv`. Its first three lines are notes; the table starts on line 4, with its column names. Write `table.csv` in the same directory with everything from line 4 to the end.
setup: |
  d=/home/learner/lab/getting-started/looking-at-files
  mkdir -p "$d"
  printf '%s\n' '# sales, north region' '# typed in by hand' '# amounts in euros' 'date,amount' '2026-10-01,120' '2026-10-02,95' '2026-10-03,210' > "$d/sales.csv"
hints:
  - '`cat -n sales.csv` shows which line the table starts on.'
  - '`tail -n +4` prints from line 4 to the end; `tail -n 4` would print the last four lines, which is not the same.'
checks:
  - name: table.csv starts at the column names and holds every row
    run: cat /home/learner/lab/getting-started/looking-at-files/table.csv
    expect: |
      date,amount
      2026-10-01,120
      2026-10-02,95
      2026-10-03,210
solution: |
  cd ~/lab/getting-started/looking-at-files
  cat -n sales.csv
  tail -n +4 sales.csv > table.csv
  cat table.csv
```

```task
id: looking-find-crlf
title: Find the file with Windows line endings
goal: |
  The button below makes three files in `~/lab/getting-started/looking-at-files/inbox`: `note-1.txt`, `note-2.txt` and `note-3.txt`. They look the same with `cat`, but one has Windows line endings. Write its name, such as `note-1.txt`, into `~/lab/getting-started/looking-at-files/windows.txt`.
setup: |
  d=/home/learner/lab/getting-started/looking-at-files/inbox
  mkdir -p "$d"
  printf 'buy milk\nfeed the cat\n' > "$d/note-1.txt"
  printf 'buy milk\r\nfeed the cat\r\n' > "$d/note-2.txt"
  printf 'buy milk\tsoon\nfeed the cat\n' > "$d/note-3.txt"
hints:
  - '`cat -A` shows the end of each line as `$`, and a carriage return before it as `^M`.'
  - '`echo note-9.txt > windows.txt` writes a name into the file.'
checks:
  - name: windows.txt names the file with Windows line endings
    run: cat /home/learner/lab/getting-started/looking-at-files/windows.txt
    expect: note-2.txt
solution: |
  cd ~/lab/getting-started/looking-at-files
  cat -A inbox/note-1.txt inbox/note-2.txt inbox/note-3.txt
  echo note-2.txt > windows.txt
  cat windows.txt
```
