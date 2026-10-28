---
id: translating-and-formatting
title: Translating and formatting
summary: "Change characters with tr, by range or by class, and delete or squeeze them with -d and -s. Wrap long lines with fold and reflow whole paragraphs with fmt. Turn tabs into spaces and back with expand and unexpand, lay text out in pages and columns with pr, print sizes the way people read them with numfmt, and clean up the overstrikes of old printers with col and ul."
minutes: 40
objectives:
  - Change characters with `tr`, using ranges, `\n` and classes such as `[:lower:]`, and say why `tr` mangles UTF-8 letters
  - Delete characters with `tr -d`, squeeze runs with `tr -s`, and name every character outside a set with `-c`
  - Wrap lines with `fold -s` and reflow paragraphs with `fmt`, and tell which one joins short lines
  - Turn tabs into spaces with `expand` and spaces into tabs with `unexpand`, at the tab stops you choose
  - Lay text out in pages and columns with `pr`, print sizes with `numfmt`, and remove overstrikes with `col -b`
sources:
  - title: "GNU coreutils: tr invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/tr-invocation.html
  - title: "GNU coreutils: fold invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/fold-invocation.html
  - title: "GNU coreutils: fmt invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/fmt-invocation.html
  - title: "GNU coreutils: expand invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/expand-invocation.html
  - title: "GNU coreutils: pr invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/pr-invocation.html
  - title: "GNU coreutils: numfmt invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/numfmt-invocation.html
  - title: "col(1)"
    url: https://man7.org/linux/man-pages/man1/col.1.html
  - title: "ul(1)"
    url: https://man7.org/linux/man-pages/man1/ul.1.html
  - title: "LPIC-1 objective 103.2"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "GNU coreutils: Character sets in tr"
    url: https://www.gnu.org/software/coreutils/manual/html_node/Character-arrays.html
    kind: docs
    note: "Every escape, range and class tr understands, and how it pads a second set that is shorter than the first."
---

## Changing characters with tr

**`tr`** (translate) copies standard input to standard output with characters changed. It takes two *sets* of characters, and each character of the first set becomes the character in the same place in the second. `a-z` is a *range*, the 26 lower-case letters, so each one becomes its capital:

```console runnable
$ mkdir -p ~/lab/text-processing/translating-and-formatting

$ cd ~/lab/text-processing/translating-and-formatting

$ echo hello | tr a-z A-Z
HELLO
```

`\n` in a set is a newline, `\t` a tab and `\\` a backslash. Characters in neither set, such as the comma and the space in the second command, pass through as they are:

```console runnable
$ echo 'one two three' | tr ' ' '\n'
one
two
three

$ echo 'Hello, World' | tr 'A-Za-z' 'N-ZA-Mn-za-m'
Uryyb, Jbeyq
```

The second command is ROT13, an old way to hide spoilers: each letter moves 13 places on, A to N and N back round to A, so running it twice gives the text back.

`tr` changes single characters, never strings. When the second set is shorter than the first, GNU `tr` repeats the second set's last character to fill it, so `abc` and `x` turn all three letters into `x`:

```console runnable
$ echo abc | tr abc x
xxx
```

`tr` reads only standard input, and a file name is an error:

```console runnable
$ printf 'one\ntwo\n' > words.txt

$ tr a-z A-Z words.txt
tr: extra operand ‘words.txt’
Try 'tr --help' for more information.

$ tr a-z A-Z < words.txt
ONE
TWO
```

### Classes

*Classes* name sets by kind: `[:lower:]`, `[:upper:]`, `[:digit:]`, `[:alpha:]` (letters), `[:alnum:]` (letters and digits), `[:space:]` (spaces, tabs and newlines), `[:blank:]` (spaces and tabs) and `[:punct:]`. Put them in quotes. To the shell, `[:lower:]` is also a glob that matches a file whose name is one of the characters `:lower`, and a file called `l` in the folder changes the command:

```console runnable
$ echo hello | tr '[:lower:]' '[:upper:]'
HELLO

$ touch l

$ echo hello | tr [:lower:] [:upper:]
tr: misaligned [:upper:] and/or [:lower:] construct

$ rm l
```

Bash replaced `[:lower:]` with `l` before `tr` started, so `tr` got `l` and `[:upper:]`, a single letter and a class it cannot pair. Without the file, the same command works, until the day someone creates one.

### tr works on bytes

GNU `tr` handles a byte at a time. In UTF-8 a letter such as `é` is two bytes, `c3 a9`, so to `tr` it is two characters:

```console runnable
$ printf 'caf\xc3\xa9\n' | tr $'\xc3\xa9' e
cafee
```

`$'\xc3\xa9'` is bash's way of writing those two bytes, the same as typing `é`. `tr` turned `c3` into `e`, and `a9` into `e` as well, the second set's last character repeated. Use `tr` on ASCII text. `sed` in [[patterns-and-structured-text]] replaces whole UTF-8 characters, and this module's lesson Encodings and line endings converts text between encodings.

## Deleting and squeezing

**`-d`** deletes the characters in the set, and **`-s`** squeezes each run of the same character from the set into one:

```console runnable
$ echo 'room 101, floor 3' | tr -d '[:digit:]'
room , floor

$ echo 'too    many     spaces' | tr -s ' '
too many spaces

$ printf 'a\n\n\nb\n' | tr -s '\n'
a
b
```

Squeezing newlines removes empty lines. With two sets, `-s` translates first and then squeezes the characters of the second set, so `tr -s ' \t' ' '` turns every run of spaces and tabs into one space.

**`-c`** (complement) takes every character that is *not* in the set. With `-d` it keeps only the set:

```console runnable
$ echo 'Phone: +1 (555) 010-4477' | tr -cd '[:digit:]\n'
15550104477
```

The `\n` is in the set so that the newline at the end survives. `-c` with `-s` and a second set turns each run of characters outside the set into one of something else, such as a newline.

## Wrapping lines with fold

Here is a file with a paragraph of short lines and a paragraph on one long line:

```console runnable
$ cat > notes.txt << 'EOF'
> Backups run every night at two.
> They copy /home and /etc
> to the backup server,
> and keep thirty days.
>
> Restores are done by the on-call admin, who opens a ticket first and copies the files back to a scratch folder before anything is overwritten.
> EOF
```

**`fold`** breaks every line longer than a width, 80 unless **`-w`** says otherwise, at exactly that width:

```console runnable
$ fold -w 40 notes.txt
Backups run every night at two.
They copy /home and /etc
to the backup server,
and keep thirty days.

Restores are done by the on-call admin,
who opens a ticket first and copies the
files back to a scratch folder before an
ything is overwritten.
```

It cut `anything` in two. **`-s`** breaks at the last space that fits instead. `cat -A` shows each line's end as `$`, which shows that `fold -s` leaves the space on the end of the line it broke:

```console runnable
$ fold -s -w 40 notes.txt | cat -A
Backups run every night at two.$
They copy /home and /etc$
to the backup server,$
and keep thirty days.$
$
Restores are done by the on-call admin, $
who opens a ticket first and copies the $
files back to a scratch folder before $
anything is overwritten.$
```

`fold` only ever breaks lines. The short lines of the first paragraph stay short.

## Reflowing paragraphs with fmt

**`fmt`** treats lines that follow each other, with no empty line between them, as one *paragraph*: it joins them and breaks them again to fill the width, 75 unless **`-w`** says otherwise. Empty lines stay, so paragraphs stay apart:

```console runnable
$ fmt -w 40 notes.txt
Backups run every night at two.
They copy /home and /etc to the backup
server, and keep thirty days.

Restores are done by the on-call admin,
who opens a ticket first and copies the
files back to a scratch folder before
anything is overwritten.
```

`They` would have fitted on the first line. `fmt` does not fill each line as full as it can: it picks the breaks that make the lines the most even, and it avoids leaving the first word of a sentence alone at the end of a line.

**`-p`** reflows only the lines that start with a prefix and keeps the prefix, which suits the comments in a configuration file:

```console runnable
$ cat > workers.conf << 'EOF'
> # This setting controls how many
> # workers start.
> # Keep it low on small machines.
> workers = 4
> EOF

$ fmt -w 30 -p '#' workers.conf
# This setting controls how
# many workers start.  Keep
# it low on small machines.
workers = 4
```

When `fmt` joins a line that ends a sentence to the next, it puts two spaces after the full stop, an old typing convention. **`-u`** makes the spacing uniform everywhere: one space between words and two after a sentence:

```console runnable
$ echo 'one   two.  three  four' | fmt -u
one two.  three four
```

**`-s`** only splits long lines and never joins short ones, like `fold -s` without the trailing space. Use it on text whose line breaks matter, such as a list.

## Tabs and spaces: expand and unexpand

A tab is one character that moves the cursor to the next *tab stop*, every 8 columns unless set otherwise. Here is a table whose columns are separated by tabs:

```console runnable
$ printf 'name\tsize\tkind\nnotes.txt\t512\ttext\nbackup.tar.gz\t104857600\tarchive\n' > report.tsv

$ cat report.tsv
name	size	kind
notes.txt	512	text
backup.tar.gz	104857600	archive

$ cat -A report.tsv
name^Isize^Ikind$
notes.txt^I512^Itext$
backup.tar.gz^I104857600^Iarchive$
```

The columns do not line up, because each tab goes to the next multiple of 8 from wherever the text before it ended. `cat -A` shows each tab as `^I`. **`expand`** replaces each tab with the spaces that reach the same column, so the file looks the same everywhere, whatever tab width a program uses. **`-t`** sets the stops:

```console runnable
$ expand report.tsv | cat -A
name    size    kind$
notes.txt       512     text$
backup.tar.gz   104857600       archive$

$ expand -t 16 report.tsv
name            size            kind
notes.txt       512             text
backup.tar.gz   104857600       archive
```

With stops every 16 columns, every field fits before the next stop and the columns line up. **`unexpand`** goes the other way, and by default only for the spaces at the start of a line, the indentation:

```console runnable
$ printf '        eight\n    four\n' | unexpand | cat -A
^Ieight$
    four$

$ printf '    four\n' | unexpand -t 4 | cat -A
^Ifour$
```

Four spaces do not reach the first stop at 8 and stay spaces. `-t 4` sets the stops every 4 columns, and `-a` turns spaces after the text into tabs too.

## Pages and columns with pr

**`pr`** lays text out for printing on paper, in pages of 66 lines, the lines on a sheet of US letter paper at six lines an inch. The file is given a fixed date here with `touch -d`, so the header is the same every time:

```console runnable
$ seq 12 > twelve.txt

$ touch -d '2026-01-15 09:30' twelve.txt

$ pr twelve.txt | head -n 8


2026-01-15 09:30                    twelve.txt                    Page 1


1
2
3

$ pr twelve.txt | wc -l
66
```

Each page has a five-line header, two empty lines, a line with the time the file was last changed, its name and the page number, and two more empty lines, then the text, then five empty lines at the bottom. The 12 lines of `twelve.txt` became one full page. **`-t`** leaves the header and the bottom out, and **`-3`** lays the text out in three columns, down each column first:

```console runnable
$ pr -3 -t twelve.txt
1			5			9
2			6			10
3			7			11
4			8			12

$ pr -3 -t -s' ' twelve.txt
1 5 9
2 6 10
3 7 11
4 8 12
```

`pr` pads columns with tabs, to fill a page 72 columns wide. **`-s`** puts one character between the columns instead. **`-m`** puts files side by side, a line of each, like `paste`:

```console runnable
$ printf 'ana\nben\n' > names.txt

$ printf '5200\n6100\n' > pay.txt

$ pr -m -t -s, names.txt pay.txt
ana,5200
ben,6100
```

**`-n`** numbers the lines, **`-d`** leaves an empty line after each one, **`-h`** puts a title in the header in place of the file name, **`-l`** sets the page length and **`-o`** a left margin. `pr file | lpr` is how a text file goes to a printer.

## Sizes people can read: numfmt

**`numfmt`** writes numbers in the short forms that `ls -lh` and `df -h` use, and reads them back. **`--to=iec`** counts in 1024s, **`--to=si`** in 1000s:

```console runnable
$ numfmt --to=iec 1536 1048576 999
1.5K
1.0M
999

$ numfmt --to=si 1500000
1.5M

$ numfmt --to=iec-i --suffix=B 1048576
1.0MiB
```

`iec-i` writes the units as `Ki`, `Mi` and `Gi`, the names the standard gives to powers of 1024, and `--suffix` adds a `B`. `numfmt` rounds away from zero unless told otherwise, the way `ls -lh` does, so a size just past a whole number shows the next tenth up:

```console runnable
$ numfmt --to=iec 1025
1.1K

$ numfmt --to=iec --round=nearest 1025
1.0K
```

**`--from=iec`** reads the short forms back into bytes:

```console runnable
$ numfmt --from=iec 2K 1.5M
2048
1572864
```

On lines with more than a number on them, **`--field`** names the field to convert and leaves the rest as it is, and **`--padding`** right-aligns it in that many columns:

```console runnable
$ printf '512 notes.txt\n104857600 backup.tar.gz\n3221225472 disk.img\n' > sizes.txt

$ numfmt --to=iec --field=1 --padding=5 < sizes.txt
  512 notes.txt
 100M backup.tar.gz
 3.0G disk.img
```

## Overstrikes: col and ul

Printers once made bold text by printing a character, backing up one place and printing it again, and underlined it by printing `_` under the letter the same way. Text written for them holds a backspace, `\b`, between the two:

```console runnable
$ printf 'b\bbo\bol\bld\bd text\n' | od -c
0000000   b  \b   b   o  \b   o   l  \b   l   d  \b   d       t   e   x
0000020   t  \n
0000022

$ printf 'b\bbo\bol\bld\bd text\n' | col -b
bold text
```

**`col -b`** keeps only the last character printed in each place, which leaves plain text. **`ul`** does the opposite: it turns the overstrikes into the terminal's own underline and bold, and **`-i`** draws the underline on a line of its own below:

```console runnable
$ printf '_\bu_\bn_\bd_\be_\br text\n' | ul -i
under text
_____
```

`colcrt` does the same as `ul -i` for the screens of the 1970s, and `col` was first written to turn the reverse line feeds of old formatted output into plain lines; **`col -x`** also turns tabs into spaces. Old guides pipe `man` into `col -b` to save a manual page as plain text. `man` now leaves out its formatting by itself when its output is not a terminal, so `man ls > ls.txt` is enough.

## The commands

| Command | Does |
|---|---|
| `tr SET1 SET2` | each character of SET1 becomes the one in the same place in SET2 |
| `tr -d SET`, `tr -s SET`, `tr -cd SET` | delete, squeeze runs, delete all but SET |
| `a-z`, `\n`, `\t`, `'[:lower:]'`, `'[:digit:]'`, `'[:space:]'` | a range, a newline, a tab, classes |
| `fold -w N`, `fold -s -w N` | break lines at N columns, or at the last space before N |
| `fmt -w N`, `fmt -p PREFIX`, `fmt -u`, `fmt -s` | reflow paragraphs; only prefixed lines; even spacing; split only |
| `expand`, `expand -t N` | tabs to spaces, stops every 8 or N |
| `unexpand`, `unexpand -a`, `unexpand -t N` | leading spaces to tabs; all spaces; stops every N |
| `pr file`, `pr -t`, `pr -3`, `pr -m a b` | 66-line pages with headers; no headers; three columns; files side by side |
| `pr -s C`, `-n`, `-d`, `-h TITLE`, `-l N`, `-o N` | separator, numbers, double spacing, title, page length, margin |
| `numfmt --to=iec`, `--to=si`, `--from=iec` | bytes to 1.5K in 1024s or 1000s, and back |
| `numfmt --field=N --padding=W`, `--round=nearest` | convert field N, right-aligned in W; round to nearest |
| `col -b`, `col -x`, `ul`, `ul -i` | remove overstrikes, tabs to spaces, overstrikes to underline on screen or below |

```quiz
id: tf-tr-file
question: "Why does  tr a-z A-Z notes.txt  fail with  extra operand ?"
options:
  - "a-z must be written as [:lower:]"
  - text: "tr reads only standard input and takes no file names: use tr a-z A-Z < notes.txt"
    correct: true
  - "tr needs -f to read a file"
  - "The sets must be in quotes"
explanation: "tr's only arguments are its sets. Give it the file on standard input, with < or through a pipe."
```

```quiz
id: tf-squeeze
question: "What does  echo 'a   b    c' | tr -s ' '  print?"
options:
  - "abc"
  - text: "a b c"
    correct: true
  - "a   b    c"
  - "a\nb\nc"
explanation: "-s squeezes each run of a character in the set into one, so every run of spaces becomes a single space. -d ' ' would delete them and print abc."
```

```quiz
id: tf-fold-fmt
question: "A paragraph has been typed with a line break after every few words. Which command joins its lines and rewraps them at 60 columns?"
options:
  - "fold -w 60"
  - "fold -s -w 60"
  - text: "fmt -w 60"
    correct: true
  - "expand -t 60"
explanation: "fold only breaks lines that are too long, and never joins short ones. fmt joins the lines of each paragraph and breaks them again to fill the width."
```

```quiz
id: tf-pr-pages
question: "twelve.txt has 12 lines, but  pr twelve.txt | wc -l  prints 66. Why?"
options:
  - "pr adds a line number to each line"
  - text: "pr makes pages of 66 lines, with a header and empty lines at the bottom"
    correct: true
  - "pr repeats the file until the page is full"
  - "wc counts the tabs pr adds"
explanation: "A pr page is 66 lines: five lines of header, the text, and five empty lines at the foot, padded with empty lines. -t leaves out the header and the foot."
```

```mistakes
- **`tr` with a file name.** It reads only standard input. Use `tr a-z A-Z < file`.
- **Classes without quotes, `tr [:lower:] [:upper:]`.** A one-letter file named after one of the characters turns the class into that letter. Quote them.
- **`tr 'cat' 'dog'` to replace a word.** `tr` changes characters, so every c, a and t changes, anywhere. Use `sed 's/cat/dog/g'` for strings.
- **`tr` on UTF-8 text.** It works on bytes, and a letter such as `é` is two of them. Use `sed`, or convert the text first.
- **`fold` without `-s`.** It breaks words in two. With `-s` it leaves a space at the end of each broken line.
- **`fmt` on lists, code or config files.** It joins lines that were meant to stay apart. Use `fmt -s`, or `-p` for the comments only.
- **`expand` on a Makefile.** `make` needs real tabs at the start of its recipe lines.
- **Reading `numfmt` and `ls -lh` sizes as exact.** They round up by default: 1025 bytes is `1.1K`.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/text-processing/translating-and-formatting`.

```task
id: tf-word-list
title: One word per line
goal: |
  `~/lab/text-processing/translating-and-formatting/memo.txt` holds a few sentences. Write `memo-words.txt` in that folder: every word of the memo on its own line, in lower case and in the memo's order, where a word is a run of letters. Nothing else goes on the lines: no punctuation, no spaces and no empty lines.
setup: |
  mkdir -p /home/learner/lab/text-processing/translating-and-formatting
  cd /home/learner/lab/text-processing/translating-and-formatting && rm -f memo-words.txt && printf 'Backups run at two. Restores need a ticket!\nAsk the on-call admin, then wait.\n' > memo.txt
hints:
  - '`tr -c` takes the characters outside a set, and `-s` squeezes what they become into one.'
  - '`tr -cs ''[:alpha:]'' ''\n''` turns each run of non-letters into one newline.'
  - 'A second `tr` turns `[:upper:]` into `[:lower:]`.'
checks:
  - name: memo-words.txt lists the words, one per line, in lower case
    run: cat /home/learner/lab/text-processing/translating-and-formatting/memo-words.txt
    expect: |
      backups
      run
      at
      two
      restores
      need
      a
      ticket
      ask
      the
      on
      call
      admin
      then
      wait
solution: |
  cd ~/lab/text-processing/translating-and-formatting
  tr -cs '[:alpha:]' '\n' < memo.txt | tr '[:upper:]' '[:lower:]' > memo-words.txt
  cat memo-words.txt
```

```task
id: tf-reflow
title: Narrow the notes
goal: |
  `~/lab/text-processing/translating-and-formatting/notes.txt` has two paragraphs with an empty line between them: one typed in short lines, one on a single long line. Write `notes-40.txt` in that folder with the same words in the same order and the same two paragraphs, the lines of each paragraph joined and broken again so that no line is longer than 40 characters.
setup: |
  mkdir -p /home/learner/lab/text-processing/translating-and-formatting
  cd /home/learner/lab/text-processing/translating-and-formatting && rm -f notes-40.txt && printf 'Backups run every night at two.\nThey copy /home and /etc\nto the backup server,\nand keep thirty days.\n\nRestores are done by the on-call admin, who opens a ticket first and copies the files back to a scratch folder before anything is overwritten.\n' > notes.txt
hints:
  - '`fold` breaks long lines but never joins short ones.'
  - '`fmt` joins the lines of each paragraph and wraps them again; `-w` sets the width.'
checks:
  - name: no line of notes-40.txt is longer than 40 characters
    run: '[ "$(wc -L < /home/learner/lab/text-processing/translating-and-formatting/notes-40.txt)" -le 40 ] && echo fits'
    expect: fits
  - name: the words are the same, in the same order
    run: tr -s ' \n' '  ' < /home/learner/lab/text-processing/translating-and-formatting/notes-40.txt
    expect: "Backups run every night at two. They copy /home and /etc to the backup server, and keep thirty days. Restores are done by the on-call admin, who opens a ticket first and copies the files back to a scratch folder before anything is overwritten."
  - name: the two paragraphs stay apart
    run: grep -c '^$' /home/learner/lab/text-processing/translating-and-formatting/notes-40.txt
    expect: "1"
  - name: the short lines were joined
    run: '[ "$(wc -l < /home/learner/lab/text-processing/translating-and-formatting/notes-40.txt)" -le 8 ] && echo joined'
    expect: joined
solution: |
  cd ~/lab/text-processing/translating-and-formatting
  fmt -w 40 notes.txt > notes-40.txt
  cat notes-40.txt
```

```task
id: tf-spaces
title: Tabs to spaces
goal: |
  `~/lab/text-processing/translating-and-formatting/inventory.tsv` separates its columns with tabs. Write `inventory.txt` in that folder with every tab replaced by the spaces that reach the same column, with a tab stop every 12 columns, so that the text looks the same with no tabs in it.
setup: |
  mkdir -p /home/learner/lab/text-processing/translating-and-formatting
  cd /home/learner/lab/text-processing/translating-and-formatting && rm -f inventory.txt && printf 'item\tcount\tshelf\ncables\t40\tA3\nadapters\t125\tB1\nmonitors\t8\tC2\n' > inventory.tsv
hints:
  - '`expand` turns tabs into spaces, with stops every 8 columns unless told otherwise.'
  - '`-t 12` sets a stop every 12 columns.'
checks:
  - name: inventory.txt has no tabs
    run: grep -c "$(printf '\t')" /home/learner/lab/text-processing/translating-and-formatting/inventory.txt
    expect: "0"
  - name: the columns start at 1, 13 and 25
    run: cat /home/learner/lab/text-processing/translating-and-formatting/inventory.txt
    expect: |
      item        count       shelf
      cables      40          A3
      adapters    125         B1
      monitors    8           C2
solution: |
  cd ~/lab/text-processing/translating-and-formatting
  expand -t 12 inventory.tsv > inventory.txt
  cat -A inventory.txt
```
