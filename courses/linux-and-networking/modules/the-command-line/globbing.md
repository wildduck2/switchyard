---
id: globbing
title: Globbing
summary: "A word with `*`, `?` or `[` in it is a pattern, and Bash replaces it with the names of the files it matches before the command runs. Learn what each wildcard matches, character classes such as `[[:digit:]]`, and the rules about hidden files and patterns that match nothing; then change them with `shopt`: `nullglob` and `failglob` for no match, `dotglob` for hidden files, `nocaseglob` for case, `extglob` for patterns such as `!(*.txt)`, and `globstar` for `**`, which reaches into every folder below."
minutes: 30
objectives:
  - Match file names with `*`, `?`, `[...]`, `[!...]` and the character classes such as `[[:upper:]]`
  - Say which names a pattern skips, hidden files and `/`, and what Bash does when a pattern matches nothing
  - Read and change the glob options with `shopt`, `-s` and `-u`
  - Choose what no match gives with `nullglob` and `failglob`, and match hidden files and either case with `dotglob` and `nocaseglob`
  - Write `extglob` patterns such as `!(...)` and `@(a|b)`, and match at any depth with `globstar`'s `**`
sources:
  - title: "Bash Reference Manual: Filename Expansion"
    url: https://www.gnu.org/software/bash/manual/html_node/Filename-Expansion.html
  - title: "Bash Reference Manual: Pattern Matching"
    url: https://www.gnu.org/software/bash/manual/html_node/Pattern-Matching.html
  - title: "Bash Reference Manual: The Shopt Builtin"
    url: https://www.gnu.org/software/bash/manual/html_node/The-Shopt-Builtin.html
resources:
  - title: "Greg's Wiki: glob"
    url: https://mywiki.wooledge.org/glob
    kind: article
    note: "Globs against regular expressions, extglob and globstar, and the loops that should use a glob instead of ls."
  - title: "glob(7)"
    url: https://man7.org/linux/man-pages/man7/glob.7.html
    kind: reference
    note: "The POSIX rules that every shell shares, and the glob() function programs call to do the same matching."
---

## Patterns

The last lesson's step 4, pathname expansion, is called **globbing**, and a word that has `*`, `?` or `[` in it, outside quotes, is a **glob**: a pattern that Bash replaces with the names that match it. Make a folder with files of several kinds:

```console runnable
$ mkdir -p ~/lab/the-command-line/globbing

$ cd ~/lab/the-command-line/globbing

$ touch report-2025.txt report-2026.txt report-draft.txt notes.md todo.md

$ touch photo1.jpg photo2.jpg photo10.jpg Photo3.JPG .env .gitignore

$ mkdir -p src/lib/util docs

$ touch src/main.c src/lib/list.c src/lib/util/str.c docs/guide.md

$ ls
Photo3.JPG  docs  notes.md  photo1.jpg  photo10.jpg  photo2.jpg  report-2025.txt  report-2026.txt  report-draft.txt  src  todo.md

$ ls -A
.env  .gitignore  Photo3.JPG  docs  notes.md  photo1.jpg  photo10.jpg  photo2.jpg  report-2025.txt  report-2026.txt  report-draft.txt  src  todo.md
```

`ls -A` shows the two hidden files as well, the names that start with a dot. The order puts `Photo3.JPG` first: the terminal's locale is `C.UTF-8`, which `locale` prints as `LANG=C.UTF-8`, and in it names sort by character code, where every capital comes before every lower-case letter. Globs sort their matches the same way.

### `*`, any characters

`*` matches any run of characters, none included:

```console runnable
$ echo *.txt
report-2025.txt report-2026.txt report-draft.txt

$ echo report*
report-2025.txt report-2026.txt report-draft.txt
```

`echo` never saw a `*`: Bash put the names in its place. On its own, `*` is every name in the folder, except the hidden ones. A name that starts with a dot is matched only by a pattern that starts with a dot:

```console runnable
$ echo *
Photo3.JPG docs notes.md photo1.jpg photo10.jpg photo2.jpg report-2025.txt report-2026.txt report-draft.txt src todo.md

$ echo .*
.env .gitignore

$ shopt globskipdots
globskipdots        	on
```

Every folder also holds the entries `.` and `..`, itself and its parent. The `globskipdots` option, new in Bash 5.2 and on from the start, keeps `.*` from matching them, so `.*` means the hidden names and nothing else. `shopt` with an option's name prints whether it is on.

### `?`, one character

`?` matches exactly one character, so the number of `?`s fixes the length:

```console runnable
$ echo photo?.jpg
photo1.jpg photo2.jpg

$ echo photo??.jpg
photo10.jpg

$ echo ????.md
todo.md
```

`notes.md` has five characters before `.md`, so `????.md` misses it.

### `[...]`, one character from a set

Square brackets match one character, any of the ones inside. A `-` between two characters makes a range, and a `!` or `^` first turns the set round, so that it matches any character not in it:

```console runnable
$ echo photo[12].jpg
photo1.jpg photo2.jpg

$ echo photo[0-9].jpg
photo1.jpg photo2.jpg

$ echo photo[0-9]*.jpg
photo1.jpg photo10.jpg photo2.jpg

$ echo [!p]*
Photo3.JPG docs notes.md report-2025.txt report-2026.txt report-draft.txt src todo.md

$ echo [^p]*
Photo3.JPG docs notes.md report-2025.txt report-2026.txt report-draft.txt src todo.md
```

`photo[0-9]*.jpg` is `photo`, one digit, anything, `.jpg`, so `photo10.jpg` matches too. `[!p]*` is every name that does not start with a lower-case `p`; `Photo3.JPG` starts with a capital, so it is in. `!` is the POSIX spelling, and works in every shell; `^` is Bash's.

Inside the brackets, a **character class** in `[:` and `:]` stands for a kind of character. The class goes inside the set's own brackets, which is why there are two pairs:

```console runnable
$ echo [[:upper:]]*
Photo3.JPG

$ echo *[[:digit:]].*
Photo3.JPG photo1.jpg photo10.jpg photo2.jpg report-2025.txt report-2026.txt
```

The second is any name with a digit just before a dot. The classes are:

| Class | Matches |
|---|---|
| `[:alpha:]` | a letter |
| `[:digit:]` | a digit, `0` to `9` |
| `[:alnum:]` | a letter or a digit |
| `[:upper:]` and `[:lower:]` | a capital, a lower-case letter |
| `[:space:]` | a space, a tab, a newline or another white space character |
| `[:punct:]` | a punctuation mark, such as `.`, `-` or `_` |
| `[:xdigit:]` | a hexadecimal digit, `0` to `9` and `a` to `f` in either case |

Ranges have a catch: in some locales `[a-z]` used to take capitals too, since the letters were sorted `aAbB…`. Bash's `globasciiranges` option, on from the start since Bash 5.0, makes a range mean the characters between in ASCII order, whatever the locale:

```console runnable
$ shopt globasciiranges
globasciiranges     	on

$ echo [a-z]*
docs notes.md photo1.jpg photo10.jpg photo2.jpg report-2025.txt report-2026.txt report-draft.txt src todo.md
```

### Patterns and folders

A `*` never matches a `/`, so each part of a path is matched on its own. A pattern can sit in any part, and a trailing `/` keeps only folders:

```console runnable
$ echo src/*.c
src/main.c

$ echo src/*
src/lib src/main.c

$ echo */
docs/ src/

$ echo */*.c
src/main.c
```

`*/*.c` is a `.c` file one folder down. `src/lib/list.c` is two down, so neither pattern reaches it; `globstar`, at the end of this lesson, does.

### A pattern that matches nothing

When no name matches, Bash leaves the pattern as it is, and the command gets the text:

```console runnable
$ echo *.pdf
*.pdf

$ ls *.pdf
ls: cannot access '*.pdf': No such file or directory
```

`ls` was asked for a file named `*.pdf`, with a star in its name, and there is none. The error is right, but it names the pattern, not the files you wanted.

```quiz
id: globbing-match
question: "A folder holds a.txt, b.txt, ab.txt and .c.txt. What does  echo ?.txt  print?"
options:
  - text: "a.txt b.txt"
    correct: true
  - "a.txt ab.txt b.txt"
  - "a.txt b.txt .c.txt"
  - "?.txt"
explanation: "? is exactly one character, so ab.txt, with two, does not match. .c.txt starts with a dot, and a hidden name is matched only by a pattern that starts with a dot. Bash would print ?.txt itself only if nothing matched."
```

## Changing the rules with `shopt`

The rules above can be changed with options, which `shopt` reads and sets: `shopt -s` sets an option on, `shopt -u` unsets it, and `shopt` with names prints them:

```console runnable
$ shopt nullglob failglob dotglob nocaseglob extglob globstar
nullglob            	off
failglob            	off
dotglob             	off
nocaseglob          	off
extglob             	on
globstar            	off

$ bash -c 'shopt extglob'
extglob             	off
```

An option lasts as long as the shell, and starts off in each new one. `extglob` is on in this terminal because bash-completion, from the Completion lesson, runs `shopt -s extglob progcomp` as it loads; a script, such as the `bash -c` here, starts with it off. Put the options you want in every terminal in `~/.bashrc`, which this module's last lesson, Startup files, takes in turn. `shopt -p` prints options as the commands that set them, to save and put back:

```console runnable
$ shopt -p nullglob dotglob
shopt -u nullglob
shopt -u dotglob
```

### `nullglob` and `failglob`: when nothing matches

With `nullglob` on, a pattern that matches nothing is removed, and gives no word at all:

```console runnable
$ shopt -s nullglob

$ echo "matches:" *.pdf
matches:

$ ls *.pdf
Photo3.JPG  docs  notes.md  photo1.jpg  photo10.jpg  photo2.jpg  report-2025.txt  report-2026.txt  report-draft.txt  src  todo.md

$ shopt -u nullglob
```

That is what a loop over files wants: no files, no turns of the loop. It is also what makes it dangerous on the command line: `ls *.pdf` became `ls`, with no arguments, which lists the whole folder, and `rm *.pdf` would become `rm`. `failglob` takes the other way, and turns a pattern that matches nothing into an error, so the command does not run at all:

```console runnable
$ shopt -s failglob

$ echo *.pdf
bash: no match: *.pdf

$ shopt -u failglob
```

### `dotglob` and `nocaseglob`

`dotglob` lets patterns match hidden names; `.` and `..` stay out. `nocaseglob` matches letters in either case:

```console runnable
$ shopt -s dotglob

$ echo *
.env .gitignore Photo3.JPG docs notes.md photo1.jpg photo10.jpg photo2.jpg report-2025.txt report-2026.txt report-draft.txt src todo.md

$ shopt -u dotglob

$ shopt -s nocaseglob

$ echo photo*.jpg
Photo3.JPG photo1.jpg photo10.jpg photo2.jpg

$ shopt -u nocaseglob
```

### `extglob`: patterns of patterns

`extglob` adds five forms, each taking one or more patterns separated by `|`:

| Form | Matches |
|---|---|
| `?(p)` | zero or one of the patterns |
| `*(p)` | zero or more |
| `+(p)` | one or more |
| `@(p)` | exactly one |
| `!(p)` | anything except one of the patterns |

```console runnable
$ echo !(*.txt)
Photo3.JPG docs notes.md photo1.jpg photo10.jpg photo2.jpg src todo.md

$ echo @(notes|todo).md
notes.md todo.md

$ echo photo+([0-9]).jpg
photo1.jpg photo10.jpg photo2.jpg

$ echo photo?([0-9]).jpg
photo1.jpg photo2.jpg

$ echo report-*([0-9]).txt
report-2025.txt report-2026.txt
```

`!(*.txt)` is every name that is not a `.txt` file. `photo+([0-9]).jpg` is `photo`, one or more digits, `.jpg`: unlike `photo[0-9]*.jpg`, it would not take `photo1-old.jpg`. `photo?([0-9]).jpg` allows one digit or none, so `photo10.jpg` is out. `report-*([0-9]).txt` allows digits only, so `report-draft.txt` is out.

`!(...)` skips hidden names unless `dotglob` is on, like every other pattern. In a folder with `a.tmp`, `.cache`, `x.keep` and `.c.keep`:

```console
$ echo !(*.keep)
a.tmp

$ shopt -s dotglob

$ echo !(*.keep)
.cache a.tmp
```

### `globstar`: `**` at any depth

With `globstar` on, `**` as a whole part of a path matches any number of folders, none included:

```console runnable
$ shopt -s globstar

$ echo **/*.c
src/lib/list.c src/lib/util/str.c src/main.c

$ echo **/*.md
docs/guide.md notes.md todo.md

$ echo src/**
src/ src/lib src/lib/list.c src/lib/util src/lib/util/str.c src/main.c

$ echo src/**/
src/ src/lib/ src/lib/util/

$ shopt -u globstar
```

`**/*.c` found the `.c` files at every depth, and `**/*.md` the ones in this folder as well as `docs`, since `**` can be no folder at all. `src/**` is `src/` and everything under it, and with a `/` after it, the folders only. `**` skips hidden folders unless `dotglob` is on.

## Globs that are not yours

A glob is Bash's: it is expanded before the command starts. Some commands take a pattern of their own, and `find -name` is one: it matches each name it finds against its argument. Give it an unquoted pattern and Bash may expand it first:

```console runnable
$ cd src

$ find . -name *.c
./main.c

$ find . -name '*.c'
./main.c
./lib/list.c
./lib/util/str.c

$ cd ..
```

In `src`, `*.c` matched `main.c`, so `find` was asked for files named exactly `main.c`, and found one. Quoted, the pattern reached `find`, which matched it in every folder. In a folder with no `.c` file the unquoted one would have worked, by luck, since Bash would have left `*.c` as it was. Quote a pattern meant for a command. Any quoting stops a glob:

```console runnable
$ echo '*.txt' "*.txt" \*.txt
*.txt *.txt *.txt
```

```quiz
id: globbing-nullglob
question: "nullglob is on, and the folder has no .log files. What does  rm *.log  do?"
options:
  - text: "rm runs with no file names, and says it is missing an operand"
    correct: true
  - "rm removes a file named *.log"
  - "Bash prints  no match: *.log  and does not run rm"
  - "rm removes every file in the folder"
explanation: "nullglob removes a pattern that matches nothing, so the command is just rm, which complains that it was given nothing to remove. Without nullglob, rm would get the text *.log and say there is no such file; failglob would print no match and not run rm. ls is the one that changes meaning with no arguments: it lists the folder."
```

```quiz
id: globbing-extglob
question: "Which pattern matches every name in the folder except the .jpg and .png files?"
options:
  - text: "!(*.jpg|*.png)"
    correct: true
  - "!(*.jpg)|!(*.png)"
  - "[!.jpg.png]*"
  - "*.!(jpg|png)"
explanation: "!(p|q) is anything that matches neither pattern. Two !() joined with | is not one pattern. [!...] is one character not in the set, so [!.jpg.png]* is every name that does not start with . j p g or n. *.!(jpg|png) leaves out names with no dot, and still takes a name such as a.b.jpg: the * stops at the first dot, and b.jpg is neither jpg nor png."
```

```mistakes
- **Expecting `*` to match hidden files.** `*` and `?` never match a leading dot. Write `.*` for them, or set `dotglob`.
- **Not quoting a pattern meant for a command.** `find . -name *.c` gets Bash's matches from the current folder, if there are any, in place of the pattern. Write `'*.c'`.
- **Turning on `nullglob` in your terminal.** `ls *.pdf` with no PDFs lists everything, and a command with nothing left behaves as if you had given it no files. Keep it for scripts, around the loop that needs it.
- **Reading a glob as a regular expression.** In a glob `*` is any run of characters and `.` is a dot; in a regular expression, `.` is any character and `*` repeats what comes before it. Names ending in `.txt` are `*.txt` as a glob and `\.txt$` as a regular expression.
- **Writing `**` without `globstar`.** With it off, `**` is the same as `*`, so `**/*.c` matches one folder down only, and looks as if it worked.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in a folder in `~/lab/the-command-line/globbing`.

```task
id: globbing-archive
title: File a year's invoices
goal: |
  `~/lab/the-command-line/globbing/inbox` holds invoices, receipts and a summary. Move every invoice PDF of 2025, the files named `invoice-2025-` and a month, into `~/lab/the-command-line/globbing/archive/2025`, with one `mv` and a pattern. Leave everything else in `inbox`.
setup: |
  mkdir -p /home/learner/lab/the-command-line/globbing/inbox /home/learner/lab/the-command-line/globbing/archive/2025
  cd /home/learner/lab/the-command-line/globbing && rm -f inbox/* archive/2025/*
  cd inbox && touch invoice-2024-12.pdf invoice-2025-03.pdf invoice-2025-07.pdf invoice-2025-11.pdf invoice-2026-01.pdf invoice-2025-summary.txt receipt-2025-03.pdf
hints:
  - '`echo inbox/invoice-2025-*` shows what a pattern matches before you move anything.'
  - 'The summary is a `.txt`; end the pattern with `.pdf` to leave it out.'
checks:
  - name: the 2025 invoices are in archive/2025
    run: cd /home/learner/lab/the-command-line/globbing && LC_ALL=C ls archive/2025
    expect: |
      invoice-2025-03.pdf
      invoice-2025-07.pdf
      invoice-2025-11.pdf
  - name: everything else is still in inbox
    run: cd /home/learner/lab/the-command-line/globbing && LC_ALL=C ls inbox
    expect: |
      invoice-2024-12.pdf
      invoice-2025-summary.txt
      invoice-2026-01.pdf
      receipt-2025-03.pdf
solution: |
  cd ~/lab/the-command-line/globbing
  echo inbox/invoice-2025-*.pdf
  mv inbox/invoice-2025-*.pdf archive/2025/
  ls archive/2025 inbox
```

```task
id: globbing-scans
title: Copy the numbered scans
goal: |
  `~/lab/the-command-line/globbing/scans` holds scans with numbers of one, two and three digits, and some with no number. Copy into `~/lab/the-command-line/globbing/best` the ones named `scan`, a number of one or two digits, and `.png`, such as `scan7.png` and `scan12.png`, and no others.
setup: |
  mkdir -p /home/learner/lab/the-command-line/globbing/scans /home/learner/lab/the-command-line/globbing/best
  cd /home/learner/lab/the-command-line/globbing && rm -f scans/* best/*
  cd scans && touch scan1.png scan2.png scan7.png scan12.png scan100.png scanA.png scan-old.png scan5.jpg notes.txt
hints:
  - '`[0-9]` is one digit. One pattern for one digit and one for two, both on the same `cp` line, do it.'
  - 'With `extglob`, `scan@([0-9]|[0-9][0-9]).png` is the same in one pattern.'
checks:
  - name: best holds the one- and two-digit PNG scans
    run: cd /home/learner/lab/the-command-line/globbing && LC_ALL=C ls best
    expect: |
      scan1.png
      scan12.png
      scan2.png
      scan7.png
solution: |
  cd ~/lab/the-command-line/globbing
  echo scans/scan[0-9].png scans/scan[0-9][0-9].png
  cp scans/scan[0-9].png scans/scan[0-9][0-9].png best/
  ls best
```

```task
id: globbing-keep
title: Delete all but the keepers
goal: |
  `~/lab/the-command-line/globbing/junk` holds files to delete, some of them hidden, and files ending in `.keep`, one of them hidden too. Delete every file in `junk` except the `.keep` ones, hidden files included, with one `rm` and an `extglob` pattern.
setup: |
  mkdir -p /home/learner/lab/the-command-line/globbing/junk
  cd /home/learner/lab/the-command-line/globbing/junk && rm -rf ./* ./.[!.]*
  touch a.tmp b.log old.txt .cache .history list.keep .config.keep
hints:
  - '`!(*.keep)` is every name that does not end in `.keep`, but only names that do not start with a dot.'
  - '`shopt -s dotglob` lets patterns match hidden names; `shopt -u dotglob` afterwards.'
checks:
  - name: only the .keep files are left
    run: cd /home/learner/lab/the-command-line/globbing/junk && LC_ALL=C ls -A
    expect: |
      .config.keep
      list.keep
solution: |
  cd ~/lab/the-command-line/globbing/junk
  shopt -s dotglob
  echo !(*.keep)
  rm !(*.keep)
  shopt -u dotglob
  ls -A
```
