---
id: sorting-and-counting
title: Sorting and counting
summary: "Sort lines with sort: as text, as numbers, sizes, versions or months, by one field or several, in place, and check that a file is sorted. Shuffle them with shuf, collapse and count repeats with uniq, and count lines, words, bytes and characters with wc. Order tasks from pairs with tsort, search a sorted file with look, and fingerprint files with md5sum and sha256sum to tell whether they changed."
minutes: 45
objectives:
  - Sort lines as text, numbers, sizes, versions and months with `sort`, and say why capitals come first here
  - Sort by fields with `-t` and `-k`, check order with `-c`, and sort a file in place with `-o`
  - Count, keep or drop repeated lines with `uniq` and its `-c`, `-d`, `-u`, `-i` and `-f`, after `sort`
  - Count lines, words, bytes and characters with `wc`, and order pairs with `tsort`
  - Fingerprint files with `md5sum`, `sha256sum` and `sha512sum`, and check a list of sums with `-c`
sources:
  - title: "GNU coreutils: sort invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/sort-invocation.html
  - title: "GNU coreutils: uniq invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/uniq-invocation.html
  - title: "GNU coreutils: wc invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/wc-invocation.html
  - title: "GNU coreutils: shuf invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/shuf-invocation.html
  - title: "GNU coreutils: tsort invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/tsort-invocation.html
  - title: "GNU coreutils: sha2 utilities"
    url: https://www.gnu.org/software/coreutils/manual/html_node/sha2-utilities.html
  - title: "look(1)"
    url: https://man7.org/linux/man-pages/man1/look.1.html
  - title: "LPIC-1 objective 103.2"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "GNU coreutils FAQ: Sort does not sort in normal order!"
    url: https://www.gnu.org/software/coreutils/faq/coreutils-faq.html#Sort-does-not-sort-in-normal-order_0021
    kind: docs
    note: "Why the same sort gives different orders on different machines: the locale's collation rules, and how to choose them."
---

## Sorting lines

**`sort`** reads lines and writes them in order. It does not change the file; the sorted lines go to standard output:

```console runnable
$ mkdir -p ~/lab/text-processing/sorting-and-counting

$ cd ~/lab/text-processing/sorting-and-counting

$ printf 'banana\nApple\ncherry\napple\nBanana\n' > fruit.txt

$ sort fruit.txt
Apple
Banana
apple
banana
cherry
```

Every capital came before every small letter. The order depends on the *locale*, the language settings in `LANG` and the `LC_` variables. This machine's locale is `C.UTF-8`, which compares characters by their number, and all the capitals have lower numbers than all the small letters. A machine set to `en_US.UTF-8` sorts `apple`, `Apple`, `banana` and `Banana` together instead. [[time-locales-and-desktops]] sets locales; `sort --debug` names the rules in use.

**`-f`** (fold case) sorts capitals and small letters together, **`-r`** reverses the order, and **`-u`** keeps one line of each group of equal lines:

```console runnable
$ sort -f fruit.txt
Apple
apple
Banana
banana
cherry

$ sort -r fruit.txt
cherry
banana
apple
Banana
Apple

$ sort -f -u fruit.txt
Apple
banana
cherry
```

When two lines are equal by the rules given, `sort` breaks the tie by comparing the whole lines byte by byte, which put `Apple` before `apple` under `-f`. `-u` turns that last comparison off and keeps the first line of each group in the file's order, which is why `banana`, the file's first line, won over `Banana`.

## Numbers, sizes, versions and months

As text, `10` comes before `9`, because the character `1` comes before `9`. **`-n`** compares numbers by their value:

```console runnable
$ printf '10\n9\n100\n2\n' > nums.txt

$ sort nums.txt
10
100
2
9

$ sort -n nums.txt
2
9
10
100
```

**`-h`** reads the sizes that `ls -lh` and `du -h` print, with `K`, `M` and `G`. `-n` reads only the number in front, so `3M` comes before `12K`:

```console runnable
$ printf '1.5K\n200\n3M\n2G\n12K\n' > sizes.txt

$ sort -h sizes.txt
200
1.5K
12K
3M
2G

$ sort -n sizes.txt
1.5K
2G
3M
12K
200
```

**`-V`** sorts version numbers, comparing each run of digits as a number, so `2.9.10` comes after `2.9.3` and `2.10.0` after both. As text, the `1` of `10` sorts before the `9`:

```console runnable
$ printf '2.9.3\n2.10.0\n1.12.0\n2.10.1\n2.9.10\n' > versions.txt

$ sort -V versions.txt
1.12.0
2.9.3
2.9.10
2.10.0
2.10.1

$ sort versions.txt
1.12.0
2.10.0
2.10.1
2.9.10
2.9.3
```

**`-M`** sorts month names, `Jan` to `Dec`:

```console runnable
$ printf 'Mar\nJan\nFeb\n' | sort -M
Jan
Feb
Mar
```

`-g` sorts numbers written in scientific notation, such as `1.5e3`.

## Sorting by fields

By default `sort` compares whole lines. **`-t`** names the delimiter and **`-k START,END`** the fields to compare, counted from 1. A letter after the field applies to that key only, so `-k 3,3n` compares field 3 as a number:

```console runnable
$ printf 'ana,ops,5200\nben,dev,6100\ncai,dev,5800\neli,sales,4900\ndan,ops,6100\n' > staff.csv

$ sort -t , -k 3,3n staff.csv
eli,sales,4900
ana,ops,5200
cai,dev,5800
ben,dev,6100
dan,ops,6100
```

Several `-k` options sort by the first, then by the next among lines that tie. Here the department sorts first, and within each department `nr` puts the highest salary first:

```console runnable
$ sort -t , -k 2,2 -k 3,3nr staff.csv
ben,dev,6100
cai,dev,5800
dan,ops,6100
ana,ops,5200
eli,sales,4900
```

A key with no end runs to the end of the line. `-k 2` is field 2 and everything after it, so the salary takes part, and `cai` with 5800 comes before `ben` with 6100:

```console runnable
$ sort -t , -k 2 staff.csv
cai,dev,5800
ben,dev,6100
ana,ops,5200
dan,ops,6100
eli,sales,4900

$ sort -t , -k 2,2 staff.csv
ben,dev,6100
cai,dev,5800
ana,ops,5200
dan,ops,6100
eli,sales,4900
```

With `-k 2,2`, the two dev lines tie, and the last comparison of the whole lines puts `ben` first. **`--debug`** underlines the part of each line that each comparison used, the key and then the whole line:

```console runnable
$ sort --debug -t , -k 3,3n staff.csv | head -n 6
sort: text ordering performed using ‘C.UTF-8’ sorting rules
sort: numbers use ‘.’ as a decimal point in this locale
eli,sales,4900
          ____
______________
ana,ops,5200
        ____
____________
```

**`-s`** (stable) turns the last comparison off, so lines with equal keys stay in the order they were in:

```console runnable
$ printf 'b 1\na 2\nb 0\na 1\n' | sort -k 1,1
a 1
a 2
b 0
b 1

$ printf 'b 1\na 2\nb 0\na 1\n' | sort -s -k 1,1
a 2
a 1
b 1
b 0
```

## Checking and sorting in place

**`-c`** checks whether a file is already sorted, and reports the first line out of order; **`-C`** only sets the exit status:

```console runnable
$ sort -c fruit.txt
sort: fruit.txt:2: disorder: Apple

$ sort nums.txt > sorted.txt

$ sort -C sorted.txt && echo sorted
sorted
```

Sorting a file into itself with `>` empties it, because the shell empties the file before `sort` starts, as with every redirection. **`-o`** writes the output file only after `sort` has read all its input, so it can be the same file:

```console runnable
$ cp nums.txt copy.txt

$ sort -n copy.txt > copy.txt

$ wc -c copy.txt
0 copy.txt

$ cp nums.txt copy.txt

$ sort -n -o copy.txt copy.txt

$ cat copy.txt
2
9
10
100
```

## Random order with shuf

**`shuf`** writes lines in a random order. **`-n N`** stops after N lines, **`-e`** shuffles its arguments, and **`-i LO-HI`** a range of numbers. Each run gives a different order, so here it is once, and yours will differ:

```text
$ shuf -n 1 -e red green blue
green
$ shuf -i 1-6
4
1
6
3
2
5
```

Every number still comes out exactly once, which sorting the result back shows:

```console runnable
$ shuf -i 1-10 | sort -n | paste -s -d ' '
1 2 3 4 5 6 7 8 9 10
```

`sort -R` also shuffles, but keeps equal lines next to each other.

## Repeated lines with uniq

**`uniq`** drops a line that is the same as the line just before it. It only compares neighbours, so on lines that are not sorted it misses repeats:

```console runnable
$ printf 'GET /\nGET /about\nGET /\nPOST /login\nGET /\nGET /about\n' > requests.txt

$ uniq requests.txt
GET /
GET /about
GET /
POST /login
GET /
GET /about

$ sort requests.txt | uniq
GET /
GET /about
POST /login
```

No line of `requests.txt` repeats the one before it, so `uniq` alone changed nothing. After `sort` the repeats are neighbours. `sort -u` gives the same result in one command. **`-c`** counts each group, **`-d`** prints only the lines that repeat, and **`-u`** only those that do not:

```console runnable
$ sort requests.txt | uniq -c
      3 GET /
      2 GET /about
      1 POST /login

$ sort requests.txt | uniq -d
GET /
GET /about

$ sort requests.txt | uniq -u
POST /login
```

`sort | uniq -c | sort -rn` is the pipeline from this module's lesson Pipes and here-documents that lists the most common lines first. **`-i`** ignores case, and **`-f N`** skips the first N fields, separated by blanks, which leaves out a time at the start of each line:

```console runnable
$ printf 'Apple\napple\nAPPLE\n' | uniq -i -c
      3 Apple

$ printf '09:00 disk full\n09:05 disk full\n09:07 backup done\n' | uniq -f 1 -c
      2 09:00 disk full
      1 09:07 backup done
```

`uniq` prints the first line of each group.

## Counting with wc

**`wc`** (word count) prints the lines, words and bytes in a file, in that order, and the file's name:

```console runnable
$ printf 'h\xc3\xa9llo world\n' > hello.txt

$ wc hello.txt
 1  2 13 hello.txt

$ wc -m hello.txt
12 hello.txt

$ wc -L hello.txt
11 hello.txt
```

**`-l`**, **`-w`** and **`-c`** print only the lines, words or bytes. **`-m`** counts characters, 12 here against 13 bytes, because `é` is two bytes in UTF-8. **`-L`** prints the width of the longest line, without its newline. With standard input instead of a file name, there is no name to print, which suits a script:

```console runnable
$ wc -l < hello.txt
1

$ printf 'one\ntwo' | wc -l
1
```

`wc -l` counts newlines, not lines: a last line without a newline at its end is not counted. With several files, `wc` adds a total:

```console runnable
$ wc -l fruit.txt nums.txt
 5 fruit.txt
 4 nums.txt
 9 total
```

## Order from pairs: tsort

**`tsort`** takes pairs, `A B` meaning A must come before B, and prints an order that keeps every pair. Here each pair is a library and something that needs it built first:

```console runnable
$ printf 'libc libssl\nlibc app\nlibssl app\nzlib libssl\n' > deps.txt

$ tsort deps.txt
libc
zlib
libssl
app
```

Both `libc` and `zlib` come before `libssl`, and everything before `app`. Pairs that go round in a circle have no order, and `tsort` says so and fails:

```console runnable
$ printf 'a b\nb a\n' | tsort
tsort: -: input contains a loop:
tsort: a
tsort: b
a
b
```

## Searching a sorted file: look

**`look`** prints the lines that start with a string, in a file that is sorted. It does not read the whole file: it jumps to the middle and halves the part left to search, like opening a dictionary, which is quick on a large file:

```console runnable
$ sort fruit.txt > sorted-fruit.txt

$ look ap sorted-fruit.txt
apple

$ look -f ap sorted-fruit.txt
Apple
```

`-f` ignores case, but the file must be sorted the same way, with `sort -f`; on a file sorted with capitals first it misses lines. Without a file, `look` searches `/usr/share/dict/words`, a word list that this machine does not have.

## Fingerprints: md5sum and sha256sum

**`sha256sum`** reads a file and prints a *checksum*, a number written in hexadecimal that depends on every byte of the file, and the file's name; `-` means standard input. Two files with the same checksum have the same contents, and a change of one byte gives a completely different checksum:

```console runnable
$ printf 'hello\n' | sha256sum
5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03  -

$ printf 'hello' | sha256sum
2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824  -

$ printf 'hello\n' | md5sum
b1946ac92492d2347c6235b4d2611184  -
```

The two `hello`s differ only in the newline. **`md5sum`** and `sha1sum` make shorter sums and are older: people can now make two different files with the same MD5 or SHA-1 sum on purpose, so they still catch a download that went wrong but not a file someone changed. Use `sha256sum`, or **`sha512sum`** for a longer one. `b2sum` and `cksum -a sha256` are newer ways to the same kind of sum.

A list of sums checks a set of files later. Write it with `sha256sum`, then check it with **`-c`**:

```console runnable
$ printf 'one\n' > a.txt

$ printf 'two\n' > b.txt

$ sha256sum a.txt b.txt > SHA256SUMS

$ cat SHA256SUMS
2c8b08da5ce60398e1f19af0e5dccc744df274b826abe585eaba68c525434806  a.txt
27dd8ed44a83ff94d557f9fd0412ed5a8cbca69ea04922d88c01184a07300a5a  b.txt

$ sha256sum -c SHA256SUMS
a.txt: OK
b.txt: OK
```

Change a file, and `-c` says which one and exits with status 1. **`--quiet`** prints only the failures:

```console runnable
$ echo two >> b.txt

$ sha256sum -c SHA256SUMS
a.txt: OK
b.txt: FAILED
sha256sum: WARNING: 1 computed checksum did NOT match

$ sha256sum --quiet -c SHA256SUMS
b.txt: FAILED
sha256sum: WARNING: 1 computed checksum did NOT match
```

Projects publish a `SHA256SUMS` file next to their downloads for this: download both, run `sha256sum -c`, and only use what says `OK`.

## The commands

| Command | Does |
|---|---|
| `sort file`, `sort -f`, `-r`, `-u` | sort as text; ignore case; reverse; one of each |
| `sort -n`, `-h`, `-V`, `-M`, `-g` | numbers, sizes such as 12K, versions, months, scientific numbers |
| `sort -t D -k 2,2 -k 3,3nr` | by field 2, then field 3 as numbers, highest first |
| `sort -s`, `--debug` | keep the file's order for equal keys; show the keys |
| `sort -c`, `sort -C`, `sort -o file file` | report disorder; status only; sort a file in place |
| `shuf`, `shuf -n N`, `-e ARGS`, `-i LO-HI` | random order; N lines; shuffle arguments or numbers |
| `uniq`, `uniq -c`, `-d`, `-u`, `-i`, `-f N` | drop repeats of the line before; count; only repeated; only single; ignore case; skip N fields |
| `wc`, `wc -l`, `-w`, `-c`, `-m`, `-L` | lines, words and bytes; one of them; characters; longest line |
| `tsort pairs` | an order that keeps every `A B` pair |
| `look PREFIX sorted-file` | lines that start with PREFIX, by halving the search |
| `sha256sum files > SUMS`, `sha256sum -c SUMS` | write checksums; check files against them |
| `md5sum`, `sha1sum`, `sha512sum`, `b2sum` | other checksums |

```quiz
id: sc-numeric
question: "nums.txt holds 10, 9 and 100, one per line. What does plain  sort nums.txt  print?"
options:
  - "9, 10, 100"
  - text: "10, 100, 9"
    correct: true
  - "100, 10, 9"
  - "9, 100, 10"
explanation: "Without -n, sort compares text, character by character, and 1 comes before 9. sort -n compares the numbers' values."
```

```quiz
id: sc-uniq-sorted
question: "A log has the same line on lines 1, 5 and 9, and different lines between them. What does  uniq log  do with them?"
options:
  - "Keeps only line 1"
  - text: "Keeps all three, because uniq only compares each line with the one before it"
    correct: true
  - "Keeps only line 9"
  - "Removes all three"
explanation: "uniq drops a line only when it equals the line just before it. Sort first, sort log | uniq, or use sort -u."
```

```quiz
id: sc-key-end
question: "What is the difference between  sort -k 2  and  sort -k 2,2 ?"
options:
  - "None: both sort by field 2"
  - text: "-k 2 compares from field 2 to the end of the line; -k 2,2 compares field 2 only"
    correct: true
  - "-k 2 sorts by the second character, -k 2,2 by the second field"
  - "-k 2,2 sorts by field 2 twice, for ties"
explanation: "A key runs from its start field to its end field, and to the end of the line when no end is given. Lines that tie on the key are then compared whole, unless -s is given."
```

```quiz
id: sc-checksum
question: "You downloaded image.iso and the project's SHA256SUMS. What tells you the download is whole?"
options:
  - "ls -l image.iso shows the size the project gives"
  - text: "sha256sum -c SHA256SUMS prints image.iso: OK"
    correct: true
  - "md5sum image.iso prints a sum"
  - "wc -c image.iso prints no error"
explanation: "-c recomputes each file's checksum and compares it with the list. A file of the right size can still have wrong bytes, and a sum on its own means nothing until it is compared with the published one."
```

```mistakes
- **Expecting the same order on every machine.** The locale decides it: capitals first in `C.UTF-8`, mixed in `en_US.UTF-8`. Set `LC_ALL=C` in a script that needs a fixed order.
- **`sort` without `-n` on numbers.** `10` comes before `9`. Use `-n`, or `-h` for sizes such as `12K`.
- **`sort file > file`.** The shell empties the file first. Use `sort -o file file`.
- **`-k 2` when you mean field 2 only.** It runs to the end of the line. Write `-k 2,2`.
- **`uniq` on lines that are not sorted.** It only drops repeats that are neighbours. Sort first.
- **Trusting `wc -l` on a file without a final newline.** The last line is not counted.
- **MD5 or SHA-1 to check that nobody changed a file.** Matching files can be made on purpose. Use SHA-256.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/text-processing/sorting-and-counting`.

```task
id: sc-top-clients
title: The busiest clients
goal: |
  `~/lab/text-processing/sorting-and-counting/requests.log` has one request per line: the client's address, a space and the path. Write `top3.txt` in that folder with the three addresses that made the most requests, the busiest first, each on its own line as the number of requests and then the address, as in `9 10.0.0.1`.
setup: |
  mkdir -p /home/learner/lab/text-processing/sorting-and-counting
  cd /home/learner/lab/text-processing/sorting-and-counting && rm -f top3.txt && printf '10.0.0.7 /\n10.0.0.2 /about\n10.0.0.7 /login\n10.0.0.12 /\n10.0.0.9 /\n10.0.0.7 /\n10.0.0.2 /\n10.0.0.3 /contact\n10.0.0.12 /about\n10.0.0.7 /about\n10.0.0.2 /login\n10.0.0.9 /about\n10.0.0.12 /\n10.0.0.7 /\n10.0.0.2 /\n' > requests.log
hints:
  - '`cut -d '' '' -f 1` keeps the addresses.'
  - '`uniq -c` counts repeats, but only of lines that are next to each other, so `sort` first.'
  - '`sort -rn` puts the biggest count first, and `head -n 3` keeps three lines.'
checks:
  - name: top3.txt lists the three busiest addresses with their counts
    run: sed 's/^ *//; s/  */ /g' /home/learner/lab/text-processing/sorting-and-counting/top3.txt
    expect: |
      5 10.0.0.7
      4 10.0.0.2
      3 10.0.0.12
solution: |
  cd ~/lab/text-processing/sorting-and-counting
  cut -d ' ' -f 1 requests.log | sort | uniq -c | sort -rn | head -n 3 > top3.txt
  cat top3.txt
```

```task
id: sc-versions
title: Every release once, in order
goal: |
  `~/lab/text-processing/sorting-and-counting/releases.txt` lists version numbers such as `2.10.0`, in no order and some more than once. Write `releases-sorted.txt` in that folder with each version once, oldest first, so that `2.9.10` comes after `2.9.3` and `2.10.0` after both.
setup: |
  mkdir -p /home/learner/lab/text-processing/sorting-and-counting
  cd /home/learner/lab/text-processing/sorting-and-counting && rm -f releases-sorted.txt && printf '2.10.0\n2.9.3\n1.12.0\n2.10.1\n2.9.10\n2.9.3\n1.2.0\n2.10.0\n' > releases.txt
hints:
  - 'Plain `sort` and `sort -n` both get versions wrong.'
  - '`sort -V` compares each run of digits as a number, and `-u` keeps one of each.'
checks:
  - name: releases-sorted.txt lists each version once, oldest first
    run: cat /home/learner/lab/text-processing/sorting-and-counting/releases-sorted.txt
    expect: |
      1.2.0
      1.12.0
      2.9.3
      2.9.10
      2.10.0
      2.10.1
solution: |
  cd ~/lab/text-processing/sorting-and-counting
  sort -V -u releases.txt > releases-sorted.txt
  cat releases-sorted.txt
```

```task
id: sc-bad-download
title: Find the damaged download
goal: |
  `~/lab/text-processing/sorting-and-counting/downloads` holds three files and the `SHA256SUMS` list they were published with, and one of the files has changed since. Write the name of the file that no longer matches, as `SHA256SUMS` lists it, into `bad.txt` in `~/lab/text-processing/sorting-and-counting`.
setup: |
  mkdir -p /home/learner/lab/text-processing/sorting-and-counting/downloads
  cd /home/learner/lab/text-processing/sorting-and-counting/downloads && rm -f ../bad.txt && printf 'app 1.4\n' > app-1.4.tar.gz && printf 'docs 1.4\n' > docs-1.4.zip && printf 'release key\n' > release.asc && sha256sum app-1.4.tar.gz docs-1.4.zip release.asc > SHA256SUMS && printf 'x' >> docs-1.4.zip
hints:
  - '`sha256sum -c SHA256SUMS`, run inside `downloads`, checks every file in the list.'
  - '`--quiet` prints only the files that fail, as `name: FAILED`.'
  - '`cut -d : -f 1` keeps the name.'
checks:
  - name: bad.txt names the damaged file
    run: cat /home/learner/lab/text-processing/sorting-and-counting/bad.txt
    expect: docs-1.4.zip
solution: |
  cd ~/lab/text-processing/sorting-and-counting/downloads
  sha256sum --quiet -c SHA256SUMS | cut -d : -f 1 > ../bad.txt
  cat ../bad.txt
```
