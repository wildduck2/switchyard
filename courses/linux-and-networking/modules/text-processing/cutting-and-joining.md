---
id: cutting-and-joining
title: Cutting and joining
summary: "Pull fields out of every line with cut, by delimiter or by position, and drop columns with colrm. Put files side by side with paste, or fold a file's lines into one. Merge two files on a shared key with join, and keep or list the lines that have no partner. Line text up as a table with column, or turn it into JSON, and cut a file into pieces by lines, size or pattern with split and csplit."
minutes: 45
objectives:
  - Pull fields out with `cut -d -f`, and positions with `-c` and `-b`, and say why runs of spaces defeat it
  - Put files side by side with `paste`, and join a file's lines into one with `paste -s`
  - Merge two sorted files on a key with `join`, and keep or list the lines without a partner with `-a`, `-v`, `-e` and `-o`
  - Line text up as a table with `column -t`, with another separator, right-aligned columns, or as JSON
  - Cut a file into pieces by lines, size or count with `split`, and at the lines that match a pattern with `csplit`
sources:
  - title: "GNU coreutils: cut invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/cut-invocation.html
  - title: "GNU coreutils: paste invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/paste-invocation.html
  - title: "GNU coreutils: join invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/join-invocation.html
  - title: "GNU coreutils: split invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/split-invocation.html
  - title: "GNU coreutils: csplit invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/csplit-invocation.html
  - title: "column(1)"
    url: https://man7.org/linux/man-pages/man1/column.1.html
  - title: "colrm(1)"
    url: https://man7.org/linux/man-pages/man1/colrm.1.html
  - title: "LPIC-1 objective 103.2"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "GNU coreutils: Operating on fields"
    url: https://www.gnu.org/software/coreutils/manual/html_node/Operating-on-fields.html
    kind: docs
    note: "The manual's chapter on cut, paste and join, with every option this lesson leaves out."
---

## Fields with cut

The commands so far in this module work on whole lines. This lesson's commands work on the pieces of a line: *fields*, with a character such as a comma or a colon between them, and *columns*, counted in characters from the left. Start with a small table in CSV form, values separated by commas:

```console runnable
$ mkdir -p ~/lab/text-processing/cutting-and-joining

$ cd ~/lab/text-processing/cutting-and-joining

$ cat > staff.csv << 'EOF'
> id,name,dept,salary
> 101,ana,ops,5200
> 102,ben,dev,6100
> 103,cai,dev,5800
> 104,eli,sales,4900
> EOF
```

**`cut`** prints part of every line. **`-d`** names the *delimiter*, the character between fields, and **`-f`** the fields to keep, counted from 1:

```console runnable
$ cut -d , -f 2 staff.csv
name
ana
ben
cai
eli
```

A list of fields takes commas, and a range takes a dash. A range with no end runs to the last field, and one with no start begins at the first:

```console runnable
$ cut -d , -f 2,4 staff.csv
name,salary
ana,5200
ben,6100
cai,5800
eli,4900

$ cut -d , -f 2- staff.csv
name,dept,salary
ana,ops,5200
ben,dev,6100
cai,dev,5800
eli,sales,4900
```

The fields always come out in the file's order, whatever order `-f` names them in:

```console runnable
$ cut -d , -f 4,2 staff.csv
name,salary
ana,5200
ben,6100
cai,5800
eli,4900
```

`cut` cannot swap two fields. `paste`, below, can put them back in another order, and `awk` in [[patterns-and-structured-text]] prints fields in any order.

**`--complement`** keeps every field except the ones named, and **`--output-delimiter`** puts another string between the fields it prints:

```console runnable
$ cut -d , -f 1 --complement staff.csv
name,dept,salary
ana,ops,5200
ben,dev,6100
cai,dev,5800
eli,sales,4900

$ cut -d , -f 2,4 --output-delimiter ': ' staff.csv
name: salary
ana: 5200
ben: 6100
cai: 5800
eli: 4900
```

The header line is a line like any other to `cut`. **`tail -n +2`** starts at line 2, which leaves it out:

```console runnable
$ tail -n +2 staff.csv | cut -d , -f 2
ana
ben
cai
eli
```

System files use other delimiters. [[users-and-permissions]] went through the seven fields of `/etc/passwd`, separated by colons; the first is the account's name and the sixth its home directory:

```console runnable
$ cut -d : -f 1,6 /etc/passwd | head -n 3
root:/root
daemon:/usr/sbin
bin:/bin
```

### The default delimiter is a tab

Without `-d`, `cut` splits at tabs:

```console runnable
$ cut -f 2 staff.csv
id,name,dept,salary
101,ana,ops,5200
102,ben,dev,6100
103,cai,dev,5800
104,eli,sales,4900

$ cut -s -f 2 staff.csv
```

`staff.csv` has no tabs, and `cut` prints a line without the delimiter whole, so `-f 2` printed every line unchanged instead of failing. **`-s`** (only delimited) drops those lines, so the second command prints nothing.

### Runs of spaces

Each delimiter character ends a field, even when it follows another one. Two spaces in a row have an empty field between them:

```console runnable
$ printf 'ana   ops\nben  dev\n' > spaced.txt

$ cut -d ' ' -f 2 spaced.txt | cat -A
$
$
```

`cat -A` shows the end of each line as `$` (this module's lesson Encodings and line endings shows what else it marks), so both lines came out empty. To `cut`, `ana   ops` is four fields: `ana`, two empty ones, and `ops`. **`tr -s ' '`** squeezes each run of spaces into one first (this module's lesson Translating and formatting covers `tr`):

```console runnable
$ tr -s ' ' < spaced.txt | cut -d ' ' -f 2
ops
dev
```

Output lined up with spaces, such as `ls -l` or `ps`, needs the same squeeze. `awk '{ print $2 }'` splits at runs of blanks by itself.

### Characters and bytes

**`-c`** keeps characters by their position, for text laid out in fixed columns:

```console runnable
$ printf '%-6s%-6s%5s\n' ana ops 5200 ben dev 6100 > fixed.txt

$ cat fixed.txt
ana   ops    5200
ben   dev    6100

$ cut -c 1-3,13- fixed.txt
ana 5200
ben 6100
```

`printf` uses its format again for the arguments left over, so the six words made two lines. `%-6s` pads a word to six characters with spaces on its right, and `%5s` to five with spaces on its left. Columns 1 to 3 hold the name and 13 to the end the space and the salary.

**`colrm`** does the opposite: it removes the columns from its first number to its second, or to the end of the line when there is no second. It reads only standard input:

```console runnable
$ colrm 4 12 < fixed.txt
ana 5200
ben 6100

$ colrm 4 < fixed.txt
ana
ben
```

GNU `cut` counts `-c` in bytes, the same as **`-b`**. In ASCII text a byte is a character, but in UTF-8 a letter such as `é` takes two bytes, `c3 a9` (`od` showed them in this module's lesson Viewing and paging):

```console runnable
$ printf 'h\xc3\xa9llo\n' | cut -c 1-3
hé

$ printf 'h\xc3\xa9llo\n' | cut -c 1-2 | od -c
0000000   h 303  \n
0000003
```

Positions 1 to 3 were `h` and both bytes of `é`. Positions 1 and 2 were `h` and only the first byte of `é`, `303` in octal, which is half a character and shows as nothing readable. On text that is not plain ASCII, cut by field.

## Side by side with paste

**`paste`** is the other half: it joins the lines of several files, the first line of each, then the second of each, with a tab between them:

```console runnable
$ cut -d , -f 2 staff.csv > names.txt

$ cut -d , -f 4 staff.csv > salaries.txt

$ paste names.txt salaries.txt
name	salary
ana	5200
ben	6100
cai	5800
eli	4900
```

**`-d`** sets the character between them, and the order of the files sets the order of the fields, so `cut` and `paste` together swap two columns:

```console runnable
$ paste -d , salaries.txt names.txt
salary,name
5200,ana
6100,ben
5800,cai
4900,eli
```

**`-s`** (serial) works the other way round: it puts all the lines of each file on one line:

```console runnable
$ paste -s -d , names.txt
name,ana,ben,cai,eli
```

A `-` in place of a file name reads standard input, and each `-` takes the next line, so `paste - - -` puts every three lines on one:

```console runnable
$ seq 6 | paste - - -
1	2	3
4	5	6

$ seq 6 | paste -d , - -
1,2
3,4
5,6
```

`paste -s -d +` turns a column of numbers into a sum, and `bc`, the calculator, works it out:

```console runnable
$ tail -n +2 salaries.txt | paste -s -d +
5200+6100+5800+4900

$ tail -n +2 salaries.txt | paste -s -d + | bc
22000
```

`paste` pairs lines by their position and never looks at what is on them. When one file runs out first, its side is left empty. When the lines of two files belong together because they share a value, such as an id, the tool is `join`.

## Merging on a key with join

Here are two files with an id first on each line, people and their pay. Neither is in order, cai has no pay yet, and id 105 has pay but no person:

```console runnable
$ printf '104 eli\n101 ana\n103 cai\n102 ben\n' > people.txt

$ printf '101 5200\n102 6100\n104 4900\n105 3000\n' > pay.txt

$ join people.txt pay.txt
join: people.txt:2: is not sorted: 101 ana
104 eli 4900
join: input is not in sorted order
```

**`join`** prints one line for each pair of lines, one from each file, that have the same *key*, the first field unless told otherwise. It reads both files once, top to bottom, side by side, and that only works when both are sorted on the key. Here it skipped `101` and `102` in `pay.txt` looking for `104`, paired `104`, and read on in `people.txt` to see whether the next line had `104` too. It found `101`, which belongs before `104`, and said so. It went on to the end, but the pairs for `101` and `102` were already behind it, so it printed only one, and it exits with status 1. Sort the file first:

```console runnable
$ sort people.txt > people-sorted.txt

$ join people-sorted.txt pay.txt
101 ana 5200
102 ben 6100
104 eli 4900
```

Each output line is the key, then the rest of the line from the first file, then the rest from the second. Lines with no partner are left out: `103 cai` and `105 3000` are missing. **`-a 1`** also prints the first file's lines that have no partner, and **`-v 1`** prints only those:

```console runnable
$ join -a 1 people-sorted.txt pay.txt
101 ana 5200
102 ben 6100
103 cai
104 eli 4900

$ join -v 1 people-sorted.txt pay.txt
103 cai

$ join -v 2 people-sorted.txt pay.txt
105 3000
```

`-v 1` answers "who has no pay", and `-v 2` "whose pay has no person". **`-o`** lists the fields to print: `0` is the key and `1.2` is field 2 of the first file. **`-e`** fills a field that `-o` names and a line has no value for:

```console runnable
$ join -a 1 -e none -o 0,1.2,2.2 people-sorted.txt pay.txt
101 ana 5200
102 ben 6100
103 cai none
104 eli 4900
```

**`-t`** sets the delimiter, and **`-1 N`** and **`-2 N`** choose the key's field in each file. Here `staff.csv` is joined to a list of floors on the department, field 3 of the first file and field 1 of the second. The first file must be sorted on that field, which `sort -t , -k 3,3` does (this module's lesson Sorting and counting explains `-k`):

```console runnable
$ printf 'dev,3\nops,1\nsales,2\n' > floors.csv

$ tail -n +2 staff.csv | sort -t , -k 3,3 > by-dept.csv

$ join -t , -1 3 -2 1 by-dept.csv floors.csv
dev,102,ben,6100,3
dev,103,cai,5800,3
ops,101,ana,5200,1
sales,104,eli,4900,2
```

Both dev lines found the same floor: a key that appears in several lines pairs with each of them.

## Lining up columns with column

**`column -t`** lines text up as a table, padding each column to its widest value. **`-s`** names the separator in the input; without it, runs of spaces and tabs separate:

```console runnable
$ column -t -s , staff.csv
id   name  dept   salary
101  ana   ops    5200
102  ben   dev    6100
103  cai   dev    5800
104  eli   sales  4900
```

**`-R`** right-aligns the columns it names, by number, which suits numbers, and **`-o`** sets what goes between the columns, two spaces unless told otherwise:

```console runnable
$ column -t -s , -R 4 staff.csv
id   name  dept   salary
101  ana   ops      5200
102  ben   dev      6100
103  cai   dev      5800
104  eli   sales    4900

$ column -t -s , -o ' | ' staff.csv
id  | name | dept  | salary
101 | ana  | ops   | 5200
102 | ben  | dev   | 6100
103 | cai  | dev   | 5800
104 | eli  | sales | 4900
```

**`-J`** prints the table as JSON, with the column names given to **`-N`**. Every value comes out as a string:

```console runnable
$ tail -n 2 staff.csv | column -s , -J -N id,name,dept,salary
{
   "table": [
      {
         "id": "103",
         "name": "cai",
         "dept": "dev",
         "salary": "5800"
      },{
         "id": "104",
         "name": "eli",
         "dept": "sales",
         "salary": "4900"
      }
   ]
}
```

Without `-t`, `column` fills the width with columns of words, the way `ls` lays out names, down each column first; **`-c`** sets the width and **`-x`** fills across first:

```console runnable
$ seq 10 | column -c 30
1	5	9
2	6	10
3	7
4	8
```

`mount | column -t` is the usual way to read the long lines of a command whose fields are separated by single spaces.

## Splitting a file with split

**`split`** cuts a file into pieces and leaves the file as it was. **`-l N`** puts N lines in each piece, and the last argument is the start of the pieces' names; `split` adds `aa`, `ab`, `ac` and on:

```console runnable
$ seq 10 > ten.txt

$ split -l 4 ten.txt part-

$ ls part-*
part-aa  part-ab  part-ac

$ wc -l part-*
 4 part-aa
 4 part-ab
 2 part-ac
10 total
```

The pieces' names sort in the order they were made, so a glob puts them back together, and `cmp` from [[files-and-directories]] confirms the copy is the same:

```console runnable
$ cat part-* > joined.txt

$ cmp ten.txt joined.txt && echo same
same
```

**`-d`** numbers the pieces instead, **`--additional-suffix`** adds an extension, and **`--verbose`** prints each name it makes:

```console runnable
$ split --verbose -d -l 4 --additional-suffix=.txt ten.txt ten-
creating file 'ten-00.txt'
creating file 'ten-01.txt'
creating file 'ten-02.txt'
```

### By size

**`-b`** cuts by bytes, to fit a size limit. `K` is 1024 bytes and `M` is 1024 K; `KB` and `MB` are 1000 and a million:

```console runnable
$ seq 100000 > big.txt

$ wc -c big.txt
588895 big.txt

$ split -b 200K -d big.txt block-

$ wc -c block-*
204800 block-00
204800 block-01
179295 block-02
588895 total
```

A byte count lands wherever it lands, usually inside a line:

```console runnable
$ tail -n 1 block-00; echo
35

$ head -n 1 block-01
985
```

`block-00` ends with `35` and no newline (the `echo` adds one for the screen), and `block-01` starts with the rest of `35985`. That is fine for pieces that are only put back together with `cat`, and wrong for pieces that are read on their own. **`-C`** fills each piece with as many whole lines as fit in the size, and **`-n l/N`** makes N pieces of whole lines:

```console runnable
$ split -C 200K -d big.txt piece-

$ wc -c piece-*
204798 piece-00
204798 piece-01
179299 piece-02
588895 total

$ split -n l/3 -d big.txt third-

$ wc -l third-*
 34568 third-00
 32716 third-01
 32716 third-02
100000 total
```

`-n l/3` divides the bytes into thirds and moves each cut to the end of its line, so the pieces hold about the same number of bytes, not of lines; the first lines of `big.txt` are short.

## Splitting at a pattern with csplit

**`csplit`** cuts where the content says to: at a line number or at lines that match a pattern. With a line number it makes two pieces, the lines before that line and the rest, and prints each piece's size in bytes:

```console runnable
$ csplit -f half- ten.txt 6
10
11

$ cat half-00
1
2
3
4
5
```

**`-f`** is the start of the pieces' names, `xx` when it is not given, and the pieces are numbered from `00`. A file of sections splits at the line that starts each one:

```console runnable
$ cat > app.ini << 'EOF'
> [server]
> port=8080
> [db]
> host=localhost
> user=app
> [log]
> level=info
> EOF

$ csplit app.ini '/^\[/' '{*}'
0
19
29
17

$ ls xx*
xx00  xx01  xx02  xx03
```

`/^\[/` is a *regular expression*, a pattern for a line that starts with `[` ([[patterns-and-structured-text]] covers them), and `'{*}'` repeats it as many times as it matches. Each piece starts at a matching line, so the piece before the first match, `xx00`, is empty: that is the `0`. **`-z`** leaves empty pieces out, and **`-b`** sets the number's format, here a plain number and an extension:

```console runnable
$ rm xx*

$ csplit -z -f section- -b '%d.ini' app.ini '/^\[/' '{*}'
19
29
17

$ head section-*.ini
==> section-0.ini <==
[server]
port=8080

==> section-1.ini <==
[db]
host=localhost
user=app

==> section-2.ini <==
[log]
level=info
```

Without `'{*}'`, `csplit` cuts only at the first match. When a pattern or a line number is not found, `csplit` removes the pieces it made and fails; **`-k`** keeps them.

## The commands

| Command | Does |
|---|---|
| `cut -d D -f LIST file` | fields LIST, split at D (a tab without `-d`) |
| `cut -c LIST`, `cut -b LIST` | positions LIST, in bytes in GNU `cut` |
| `cut -s`, `--complement`, `--output-delimiter S` | drop lines without D, keep the other fields, print S between fields |
| `colrm START [END]` | remove columns START to END from standard input |
| `paste a b`, `paste -d D a b` | line N of each file on one line, with a tab or D between |
| `paste -s -d D file`, `paste - - -` | all lines on one line; every three lines on one |
| `join a b` | lines with the same first field, both files sorted on it |
| `join -a 1`, `-v 1`, `-e X -o 0,1.2,2.2` | keep unpaired lines, only unpaired lines, chosen fields with X for missing |
| `join -t D -1 N -2 M` | delimiter D, key in field N of the first file and M of the second |
| `column -t -s D`, `-R N`, `-o S`, `-J -N names` | a table split at D, column N right-aligned, S between columns, JSON |
| `split -l N`, `-b SIZE`, `-C SIZE`, `-n l/N` | pieces of N lines, SIZE bytes, whole lines up to SIZE, N pieces |
| `split -d`, `--additional-suffix=.x`, `--verbose` | numbered names, an extension, print each name |
| `csplit file N`, `csplit file '/RE/' '{*}'` | cut at line N, or at every line matching RE |
| `csplit -f PREFIX -b FORMAT -z -k` | names, number format, no empty pieces, keep pieces on error |

```quiz
id: cj-field-order
question: "staff.csv has the fields id,name,dept,salary. What does  cut -d , -f 4,1 staff.csv  print for the line  101,ana,ops,5200 ?"
options:
  - "5200,101"
  - text: "101,5200"
    correct: true
  - "5200"
  - "An error: fields must be listed in order"
explanation: "cut prints the fields it keeps in the order they are in the line, whatever order -f lists them in. To swap them, cut each into its own file and paste them back in the order you want, or use awk."
```

```quiz
id: cj-join-sorted
question: "join stops with  join: input is not in sorted order . What fixes it?"
options:
  - "Add -a 1 so that unpaired lines are kept"
  - text: "Sort both files on the field join uses as the key"
    correct: true
  - "Use paste instead, which does the same job"
  - "Give the larger file first"
explanation: "join reads both files once, top to bottom, side by side, and can only pair them when both are in the order sort gives on the key. paste pairs lines by position and never looks at a key."
```

```quiz
id: cj-paste-serial
question: "names.txt holds the lines ana, ben and cai. What does  paste -s -d , names.txt  print?"
options:
  - text: "ana,ben,cai"
    correct: true
  - "ana, then ben, then cai, each on its own line followed by a comma"
  - "ana, ben and cai on one line, with tabs between them"
  - "Nothing: paste needs two files"
explanation: "-s pastes all of a file's lines into one line, and -d , puts a comma between them instead of a tab."
```

```quiz
id: cj-csplit-empty
question: "app.ini starts with its first [section] line. Why does  csplit app.ini '/^\\[/' '{*}'  make an empty xx00?"
options:
  - "csplit always makes one empty file for its own use"
  - text: "Each piece starts at a matching line, and nothing comes before the first match"
    correct: true
  - "The pattern did not match, so csplit wrote nothing"
  - "'{*}' adds an extra empty piece at the start"
explanation: "csplit cuts just before each matching line, so the lines before the first match are a piece of their own, empty here. -z leaves empty pieces out."
```

```mistakes
- **`cut -d ' '` on text lined up with several spaces.** Each space ends a field, so the fields are empty. Squeeze the spaces first with `tr -s ' '`, or use `awk`.
- **`cut -f` on a file with commas and no `-d`.** The default delimiter is a tab, and lines without one come out whole. Give `-d ,`, and add `-s` to drop lines without the delimiter.
- **Expecting `cut -f 3,1` to swap the fields.** They come out in the file's order. Use `paste` on two cuts, or `awk`.
- **`join` on files that are not sorted on the key.** It stops with an error, or with `--nocheck-order` quietly misses pairs. Sort both files the way `sort` does by default, not with `sort -n`.
- **`paste` to merge two files by id.** It pairs lines by position only. Use `join`.
- **`split -b` on a file whose pieces are read on their own.** It cuts inside lines. Use `-C` or `-n l/N`.
- **`csplit` with a pattern and no `'{*}'`.** It cuts only at the first match.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/text-processing/cutting-and-joining`.

```task
id: cj-user-list
title: The users on one line
goal: |
  `~/lab/text-processing/cutting-and-joining/accounts.csv` has a header line and then one account per line, with the fields user, uid, home and shell separated by commas. Write `users.txt` in that folder: the user names, without the header, on one line with a comma between them, as in `ana,ben`.
setup: |
  mkdir -p /home/learner/lab/text-processing/cutting-and-joining
  cd /home/learner/lab/text-processing/cutting-and-joining && rm -f users.txt && printf 'user,uid,home,shell\nana,1001,/home/ana,/bin/bash\nben,1002,/home/ben,/bin/zsh\ncai,1003,/home/cai,/bin/bash\neli,1004,/home/eli,/usr/sbin/nologin\n' > accounts.csv
hints:
  - '`tail -n +2` leaves out the header line.'
  - '`cut -d , -f 1` keeps the first field.'
  - '`paste -s -d ,` puts all the lines on one line, with commas.'
checks:
  - name: users.txt lists the four users, comma-separated
    run: cat /home/learner/lab/text-processing/cutting-and-joining/users.txt
    expect: ana,ben,cai,eli
  - name: users.txt is one line
    run: wc -l < /home/learner/lab/text-processing/cutting-and-joining/users.txt
    expect: "1"
solution: |
  cd ~/lab/text-processing/cutting-and-joining
  tail -n +2 accounts.csv | cut -d , -f 1 | paste -s -d , > users.txt
  cat users.txt
```

```task
id: cj-directory
title: A phone directory
goal: |
  In `~/lab/text-processing/cutting-and-joining`, `team.txt` lists an id and a name on each line, and `phones.txt` an id and a phone number. Neither is in order, not everyone has a phone, and one phone belongs to nobody on the team. Write `directory.txt` in that folder: one line for each person in `team.txt`, in order of id, with the id, the name and the phone number separated by spaces, and `none` in place of the number for a person without one.
setup: |
  mkdir -p /home/learner/lab/text-processing/cutting-and-joining
  cd /home/learner/lab/text-processing/cutting-and-joining && rm -f directory.txt && printf '104 eli\n101 ana\n103 cai\n102 ben\n' > team.txt && printf '104 555-0104\n105 555-0105\n101 555-0101\n102 555-0102\n' > phones.txt
hints:
  - '`join` pairs lines on their first field, and both files must be sorted on it.'
  - '`-a 1` keeps the people with no phone.'
  - '`-e none -o 0,1.2,2.2` prints the id, the name and the phone, with `none` for a missing one.'
checks:
  - name: directory.txt lists everyone on the team, with a number or none
    run: cat /home/learner/lab/text-processing/cutting-and-joining/directory.txt
    expect: |
      101 ana 555-0101
      102 ben 555-0102
      103 cai none
      104 eli 555-0104
solution: |
  cd ~/lab/text-processing/cutting-and-joining
  sort team.txt > team-sorted.txt
  sort phones.txt > phones-sorted.txt
  join -a 1 -e none -o 0,1.2,2.2 team-sorted.txt phones-sorted.txt > directory.txt
  cat directory.txt
```

```task
id: cj-sections
title: One file per section
goal: |
  `~/lab/text-processing/cutting-and-joining/site.conf` has three sections, each starting with a line such as `[web]`. Split it into one file per section in a folder `sections` there: `sections/part-00`, `sections/part-01` and `sections/part-02`, each starting with its section's line, and nothing else in `sections`. Leave `site.conf` as it is.
setup: |
  mkdir -p /home/learner/lab/text-processing/cutting-and-joining
  cd /home/learner/lab/text-processing/cutting-and-joining && rm -rf sections && printf '[web]\nport=80\nroot=/srv/www\n[cache]\nsize=64M\n[mail]\nrelay=smtp.example.com\n' > site.conf
hints:
  - '`csplit` cuts at each line that matches a pattern when the pattern is followed by `{*}`.'
  - '`-f sections/part-` names the pieces, and `-z` leaves out the empty piece before the first section.'
  - 'Make the folder first with `mkdir`.'
checks:
  - name: sections holds part-00, part-01 and part-02, and nothing else
    run: ls /home/learner/lab/text-processing/cutting-and-joining/sections
    expect: |
      part-00
      part-01
      part-02
  - name: each part starts with its section's line
    run: cd /home/learner/lab/text-processing/cutting-and-joining/sections && head -q -n 1 part-00 part-01 part-02
    expect: |
      [web]
      [cache]
      [mail]
  - name: the parts together are site.conf
    run: cd /home/learner/lab/text-processing/cutting-and-joining && cat sections/part-* | cmp - site.conf && echo same
    expect: same
solution: |
  cd ~/lab/text-processing/cutting-and-joining
  mkdir -p sections
  csplit -z -f sections/part- site.conf '/^\[/' '{*}'
  ls sections
```
