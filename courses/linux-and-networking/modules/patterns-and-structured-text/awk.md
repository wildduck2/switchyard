---
id: awk
title: awk
summary: "Treat each line as a record of fields. Print fields by number with awk, choose lines with comparisons, regular expressions and ranges, and run an action only on the lines a pattern picks. Set the field separator for CSV, /etc/passwd and tabs, rebuild a line with a new output separator, and sum, count and average a column in an END block, by group too. Pass shell values in with -v, see why 85% compares as a string and 100% sorts before 80, and find out which awk this machine runs."
minutes: 45
objectives:
  - Split each line into fields with `awk`, print them with `$1`, `$NF` and `$0`, and use `NR` and `NF`
  - Choose lines with a comparison, a regular expression with `~` and `!~`, a range or `BEGIN` and `END`, and run an action only on them
  - Set the field separator with `-F` or `FS` and the output separator with `OFS`, and change a field to rebuild the line
  - Sum, count and average a column in an `END` block, and total it by the value of another field
  - Pass a value in with `-v`, tell when a comparison is between numbers and when between strings, and say which program `awk`, `nawk`, `gawk` and `mawk` are here
sources:
  - title: "POSIX.1-2024: awk"
    url: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/awk.html
  - title: "GNU Awk User's Guide: Examining Fields"
    url: https://www.gnu.org/software/gawk/manual/html_node/Fields.html
  - title: "GNU Awk User's Guide: Specifying How Fields Are Separated"
    url: https://www.gnu.org/software/gawk/manual/html_node/Field-Separators.html
  - title: "GNU Awk User's Guide: Variable Typing and Comparison Expressions"
    url: https://www.gnu.org/software/gawk/manual/html_node/Typing-and-Comparison.html
  - title: "GNU Awk User's Guide: Using Shell Variables in Programs"
    url: https://www.gnu.org/software/gawk/manual/html_node/Using-Shell-Variables.html
  - title: "gawk(1)"
    url: https://man7.org/linux/man-pages/man1/gawk.1.html
resources:
  - title: "The AWK Programming Language, Second Edition"
    url: https://www.awk.dev/
    kind: book
    note: "The book by Aho, Weinberger and Kernighan, the three people awk is named after. Its first chapter is a tutorial that covers this lesson and the next in thirty pages."
---

## Records and fields

`grep` picks lines and `sed` edits them. **`awk`** reads each line as a **record** made of **fields**, the words on it, and lets you pick and print by field: the second column, the last one, the lines whose third column is over a limit. Text laid out in columns is everywhere on Linux, in the output of `ps`, `df`, `ls -l` and `ip`, and in files such as `/etc/passwd`. A copy of some `ps` output is enough to start:

```console runnable
$ mkdir -p ~/lab/patterns-and-structured-text/awk

$ cd ~/lab/patterns-and-structured-text/awk

$ printf '  PID USER     %%CPU    RSS COMMAND\n    1 root      0.0  12000 init\n  412 www-data  1.5  54000 nginx\n  413 www-data 12.0  98000 nginx\n  977 ana       0.3  23000 bash\n 1204 postgres  4.2 150000 postgres\n' > procs.txt

$ cat procs.txt
  PID USER     %CPU    RSS COMMAND
    1 root      0.0  12000 init
  412 www-data  1.5  54000 nginx
  413 www-data 12.0  98000 nginx
  977 ana       0.3  23000 bash
 1204 postgres  4.2 150000 postgres

$ awk '{ print $2 }' procs.txt
USER
root
www-data
www-data
ana
postgres
```

The program is the text in single quotes, `{ print $2 }`. `awk` runs it once for each line of `procs.txt`, and **`$2`** is the second field of that line. By default fields are separated by any run of spaces and tabs, and the blanks at the start and the end of the line do not count, so `$2` is the user on every line however the columns are padded. `cut`, from the text-processing module, splits at every single delimiter, so the same job goes wrong:

```console runnable
$ cut -d ' ' -f 2 procs.txt





1204
```

Each line starts with spaces, so `cut`'s first field is the nothing before the first space and its second is the nothing between the first two. Only the last line, with one space in front, has a PID as its second field. For columns padded with blanks, use `awk`.

A few names do most of the work. **`$0`** is the whole line, `$1` to `$9` and beyond are its fields, **`NF`** is the number of fields on the line and **`NR`** the number of the line, counted from 1:

```console runnable
$ awk '{ print $1, $NF }' procs.txt
PID COMMAND
1 init
412 nginx
413 nginx
977 bash
1204 postgres

$ awk '{ print $1 $NF }' procs.txt
PIDCOMMAND
1init
412nginx
413nginx
977bash
1204postgres

$ awk '{ print NR, NF }' procs.txt | head -n 2
1 5
2 5

$ awk '{ print $(NF-1) }' procs.txt
RSS
12000
54000
98000
23000
150000
```

**`$NF`** is the last field: `NF` is 5 here, so `$NF` is `$5`, and **`$(NF-1)`** is the one before it. The comma in `print $1, $NF` matters: with it `print` puts a space between the two, and without it the two are joined with nothing between them, which is how `awk` joins strings. A `$` in front of any number or expression picks that field, which is why the program is always in single quotes: in double quotes the shell would replace `$2` with its own second argument before `awk` saw it.

## Pattern and action

An `awk` program is a list of rules, each a **pattern** followed by an **action** in braces. For every line, `awk` runs the action of each rule whose pattern is true for that line. A rule can leave either part out: with no pattern the action runs on every line, as above, and with no action the line is printed, as `grep` would:

```console runnable
$ awk 'NR > 1 && $4 > 50000' procs.txt
  412 www-data  1.5  54000 nginx
  413 www-data 12.0  98000 nginx
 1204 postgres  4.2 150000 postgres

$ awk '$2 == "www-data" { print $1 }' procs.txt
412
413

$ awk '/nginx/' procs.txt
  412 www-data  1.5  54000 nginx
  413 www-data 12.0  98000 nginx
```

The first program prints the lines after the header whose fourth field, the memory a process uses, is over 50000. **`&&`** joins two conditions that must both be true, **`||`** two of which one is enough, and **`!`** turns a condition round. The second prints the PID of each process `www-data` runs: **`==`** compares, and a string in a program goes in double quotes. The third is a regular expression alone, which matches anywhere on the line, so `awk '/nginx/'` is `grep -E nginx`.

To match one field rather than the whole line, put **`~`** between the field and the expression, or **`!~`** for a field that does not match:

```console runnable
$ awk '$5 ~ /^n/' procs.txt
  412 www-data  1.5  54000 nginx
  413 www-data 12.0  98000 nginx

$ awk '$5 !~ /^n/ { print $5 }' procs.txt
COMMAND
init
bash
postgres
```

The expressions are the extended kind from the first lesson, so `+`, `?`, `|` and the parentheses need no backslash. The header line has a fifth field too, `COMMAND`, which does not start with `n`; a program that should skip it says `NR > 1`.

Two patterns with a comma between them are a **range**, every line from one where the first is true up to the next where the second is, as in `sed`. Two patterns are special: **`BEGIN`** runs its action before the first line is read and **`END`** after the last, and the sums and counts later in this lesson are printed from `END`. Three short programs do the jobs of `sed -n 2,3p`, `grep -v '^$'` and `cat`:

```console runnable
$ awk 'NR == 2, NR == 3' procs.txt
    1 root      0.0  12000 init
  412 www-data  1.5  54000 nginx

$ printf 'a\n\nb\n' | awk 'NF'
a
b

$ awk 1 procs.txt | head -n 2
  PID USER     %CPU    RSS COMMAND
    1 root      0.0  12000 init
```

A pattern does not have to be a comparison. Any value works: a number is true when it is not 0 and a string when it is not empty. **`NF`** is 0 on an empty line, so `awk 'NF'` drops the empty lines, and **`awk 1`** has a pattern that is always true and no action, so it prints every line.

| Operator | Means |
|---|---|
| `==`, `!=` | equal, not equal |
| `<`, `<=`, `>`, `>=` | less than, at most, greater than, at least |
| `~`, `!~` | matches, does not match a regular expression |
| `&&`, `!` | and; not |
| `+`, `-`, `*`, `/`, `%`, `^` | add, subtract, multiply, divide, remainder, power |

## Numbers and strings

`awk` has no types to declare. A value is a number or a string, and a comparison is between numbers only when both sides are numbers. A field counts as a number when it looks like one, such as `98000` or `12.0`. When it does not, the comparison is between strings, letter by letter, as `sort` without `-n` compares. Some `df` output shows how that bites:

```console runnable
$ printf 'Filesystem     Size  Used Avail Use%% Mounted on\n/dev/sda1       40G   34G  6.0G  85%% /\n/dev/sda2      200G   18G  182G   9%% /home\ntmpfs          1.9G     0  1.9G   0%% /run/user\n/dev/sdb1      500G  500G     0 100%% /backup\n/dev/sdc1      100G   72G   28G  72%% /srv\n' > disk.txt

$ cat disk.txt
Filesystem     Size  Used Avail Use% Mounted on
/dev/sda1       40G   34G  6.0G  85% /
/dev/sda2      200G   18G  182G   9% /home
tmpfs          1.9G     0  1.9G   0% /run/user
/dev/sdb1      500G  500G     0 100% /backup
/dev/sdc1      100G   72G   28G  72% /srv

$ awk 'NR > 1 && $5 > 80 { print $6, $5 }' disk.txt
/ 85%
/home 9%
```

That is wrong twice: `/home` is 9% full and is listed, and `/backup` is full and is not. `85%` is not a number because of the `%`, so `$5 > 80` compares the strings `"85%"` and `"80"`. As strings, `9%` comes after `80` because `9` comes after `8`, and `100%` comes before it because `1` comes before `8`. **Adding 0** makes a number of the field: `awk` reads the digits at its start and ignores the rest:

```console runnable
$ awk 'NR > 1 { print $5 + 0 }' disk.txt
85
9
0
100
72

$ awk 'NR > 1 && $5 + 0 > 80 { print $6, $5 }' disk.txt
/ 85%
/backup 100%

$ echo '41G x' | awk '{ print $1 + 0, $2 + 0 }'
41 0
```

`41G` gives 41 and `x`, which has no digits at its start, gives 0. The opposite trap is a string in the program. A constant in double quotes is always a string, so `$4 > "50000"` compares as strings even though `$4` is a number, and `150000` starts with a `1`:

```console runnable
$ awk 'NR > 1 && $4 > "50000"' procs.txt
  412 www-data  1.5  54000 nginx
  413 www-data 12.0  98000 nginx

$ awk 'BEGIN { print "10" < "9", 10 < 9 }'
1 0
```

A true comparison is 1 and a false one 0. `BEGIN` ran the `print` before any input, so this program needs no file at all. Arithmetic is always on numbers, with **`%`** for the remainder and **`^`** for a power, and the numbers are floating point, so a division can leave a fraction:

```console runnable
$ echo '3 4' | awk '{ print $1 / $2, $1 % $2, $1 ^ 2 }'
0.75 3 9

$ awk 'BEGIN { print 10 / 3 }'
3.33333
```

`print` shows six significant digits. `printf`, in the next lesson, prints a number exactly as you ask.

## Separators: -F, FS and OFS

A file of comma-separated values has its fields between commas, and spaces are part of a field. **`-F`** sets the **field separator**:

```console runnable
$ printf 'date,region,product,units,price\n2026-10-01,north,widget,10,2.50\n2026-10-01,south,gadget,3,10.00\n2026-10-02,north,gadget,5,10.00\n2026-10-02,east,widget,7,2.50\n2026-10-03,south,widget,12,2.50\n2026-10-03,east,widget-pro,1,40.00\n' > sales.csv

$ awk -F, '{ print $2 }' sales.csv | head -n 3
region
north
south

$ awk '{ print NF }' sales.csv | head -n 3
1
1
1
```

Without `-F,` each line is one field, since there are no blanks in it, so `$2` is empty on every line, and a program that uses it prints empty lines or sums to nothing, with no error. The separator can be more than one character, and then it is an extended regular expression:

```console runnable
$ awk -F '[,-]' 'NR == 2 { print $1, $4 }' sales.csv
2026 north
```

`[,-]` splits at commas and at dashes, so the date `2026-10-01` is three fields and the region is the fourth. A single character other than a space is used as it is, so `-F.` and `-F'|'` need no backslash. Between two separators with nothing in them there is an empty field, where the default splitting by blanks would see one gap:

```console runnable
$ echo 'a|b|c' | awk -F'|' '{ print $3 }'
c

$ echo 'a||c' | awk -F'|' '{ print NF }'
3

$ printf 'a\tb c\td\n' | awk -F '\t' '{ print $2 }'
b c

$ printf 'a\tb c\td\n' | awk '{ print $2 }'
b

$ printf '  a   b  \n' | awk -F ' ' '{ print NF }'
2

$ printf '  a   b  \n' | awk -F '[ ]' '{ print NF }'
8
```

`-F '\t'` splits at tabs only, so a field can hold spaces, the way `cut`'s default does. One space, `-F ' '`, is not a separator of one space: it is the default, runs of blanks with the ends trimmed, which gives 2 fields. A space in brackets, `-F '[ ]'`, is one space each time, and the same line has 8 fields, most of them empty.

`/etc/passwd` has its seven fields between colons, the name first and the UID third, as the users module showed. **`FS`** is the variable `-F` sets, so setting it in `BEGIN` does the same:

```console runnable
$ awk -F: '$3 >= 1000 { print $1, $3 }' /etc/passwd
nobody 65534
learner 1000

$ awk 'BEGIN { FS = ":" } $3 >= 1000 && $3 < 65534 { print $1 }' /etc/passwd
learner
```

The output side has its own separator, **`OFS`**, a space unless you set it. `print` puts it between the values a comma separates, and **`-v`** sets a variable before the program starts:

```console runnable
$ awk -v OFS=, '{ print $1, $2 }' procs.txt | head -n 2
PID,USER
1,root

$ awk -v OFS=, '{ print }' procs.txt | head -n 2
  PID USER     %CPU    RSS COMMAND
    1 root      0.0  12000 init

$ awk -v OFS=, '{ $1 = $1; print }' procs.txt | head -n 2
PID,USER,%CPU,RSS,COMMAND
1,root,0.0,12000,init
```

A plain `print` prints `$0`, the line as it was read, and that has no `OFS` in it. **Assigning to a field** makes `awk` rebuild `$0` from the fields with `OFS` between them, and `$1 = $1` changes nothing but forces the rebuild: an idiom for turning blank-separated columns into commas or tabs. A rebuild loses the original padding, and it also follows a real change:

```console runnable
$ awk 'NR > 1 { $4 = $4 / 1000 "M"; print }' procs.txt
1 root 0.0 12M init
412 www-data 1.5 54M nginx
413 www-data 12.0 98M nginx
977 ana 0.3 23M bash
1204 postgres 4.2 150M postgres

$ awk '{ $1 = ""; print }' procs.txt | head -n 2
 USER %CPU RSS COMMAND
 root 0.0 12000 init

$ echo 'a b c' | awk '{ $5 = "e"; print; print NF }'
a b c  e
5

$ echo 'a b c' | awk '{ NF = 2; print }'
a b
```

`$4 / 1000 "M"` divides and then joins the `M` on. Emptying `$1` keeps its place, so the line starts with a separator. Assigning past the last field adds fields, with an empty `$4` between, and setting **`NF`** smaller drops fields from the end.

Real CSV puts a field that holds a comma in double quotes, and `-F,` does not know that. gawk 5.3 added **`--csv`**, which reads quoted fields as CSV means them:

```console runnable
$ printf 'name,city,amount\n"Smith, Ann",Leeds,40\nBo,York,15\n' > people.csv

$ awk -F, '{ print $2 }' people.csv
city
 Ann"
York

$ awk --csv '{ print $2 }' people.csv
city
Leeds
York
```

`--csv`, or `-k`, is a gawk option, and the other awks do not have it. For CSV with quoted fields on a machine without gawk 5.3, use a tool made for CSV rather than `-F,`.

## Sums, counts and averages

A variable needs no declaring. It starts empty, which is 0 when used as a number, so a total is a variable that each line adds to, printed in `END`:

```console runnable
$ awk '/nginx/ { n++ } END { print n }' procs.txt
2

$ awk 'NR > 1 { s += $4 } END { print s, s / (NR - 1) }' procs.txt
337000 67400

$ awk 'END { print NR }' procs.txt
6

$ awk '/nomatch/ { n++ } END { print n }' procs.txt


$ awk '/nomatch/ { n++ } END { print n + 0 }' procs.txt
0
```

**`n++`** adds one to `n` and **`s += $4`** adds the fourth field to `s`. The sum is 337000 kilobytes, over `NR - 1` processes, since the header is not one, for an average of 67400. In `END`, `NR` is the number of the last line, so `awk 'END { print NR }'` counts lines as `wc -l` does. When no line matched, `n` was never set, and `print n` prints an empty line. `n + 0` prints 0.

The `widget` sales show why a pattern should say exactly what it means:

```console runnable
$ awk -F, '$3 == "widget" { s += $4 * $5 } END { print s }' sales.csv
72.5

$ awk -F, '$3 ~ /widget/ { s += $4 * $5 } END { print s }' sales.csv
112.5
```

`$3 == "widget"` is the product called `widget` exactly: 10, 7 and 12 units at 2.50, 72.5 in all. `$3 ~ /widget/` matches anywhere in the field, so `widget-pro`'s 40.00 is counted too.

A total for each region needs one variable per region, and `awk` has those: an **array**, a variable with a key in square brackets, where the key can be any string. **`t[$2] += $4 * $5`** adds each sale to the total for its region, whatever regions the file has, and **`for (r in t)`** visits each key:

```console runnable
$ awk -F, 'NR > 1 { t[$2] += $4 * $5 } END { for (r in t) print r, t[r] }' sales.csv
east 57.5
south 60
north 75

$ awk -F, 'NR > 1 { t[$2] += $4 * $5 } END { for (r in t) print r, t[r] }' sales.csv | sort
east 57.5
north 75
south 60

$ awk 'NR > 1 { c[$2]++ } END { for (u in c) print u, c[u] }' procs.txt | sort
ana 1
postgres 1
root 1
www-data 2
```

`for (r in t)` takes the keys in an order of `awk`'s own, not the file's and not sorted, so pipe the output into `sort` when the order matters. `c[$2]++` counts the processes of each user, the job of `sort | uniq -c` done in one pass. `NR > 1` keeps the header out; without it there would be a `region` with a total of 0. The next lesson does more with arrays.

## Values from the shell: -v

A program in single quotes cannot see shell variables, which is what keeps `$2` safe. To give it one, use **`-v name=value`**:

```console runnable
$ limit=50000

$ awk -v limit="$limit" 'NR > 1 && $4 > limit { print $5 }' procs.txt
nginx
nginx
postgres

$ name=www-data

$ awk "\$2 == $name { print \$1 }" procs.txt

$ awk -v name="$name" '$2 == name { print $1 }' procs.txt
412
413
```

The middle command builds the program in double quotes, so the shell puts the value in and the fields need a backslash before their `$`. It printed nothing and no error: `awk` read `www-data` as the variable `www` minus the variable `data`, which is 0, and no user is 0. With `-v`, `name` is an `awk` variable holding the string, and nothing in the value can change the program. A value given with `-v` that looks like a number, as `limit` does, compares as a number.

## Which awk is this?

The first `awk` was written at Bell Labs in 1977 by Alfred Aho, Peter Weinberger and Brian Kernighan, and its name is their initials. The version of 1985, with functions and more, was called **`nawk`**, new awk, and POSIX describes the language of that one. Linux has two common programs that run it: **`gawk`**, GNU awk, with the most extensions, and **`mawk`**, Mike Brennan's smaller and faster one, which Debian and Ubuntu install as `awk`. On this machine the course's shell tools brought gawk, and Debian's alternatives, which the links and `sudo` lessons met, point `awk` and `nawk` at whichever has the higher priority:

```console runnable
$ readlink -f /usr/bin/awk /usr/bin/nawk
/usr/bin/gawk
/usr/bin/gawk

$ update-alternatives --display awk
awk - auto mode
  link best version is /usr/bin/gawk
  link currently points to /usr/bin/gawk
  link awk is /usr/bin/awk
  slave awk.1.gz is /usr/share/man/man1/awk.1.gz
  slave nawk is /usr/bin/nawk
  slave nawk.1.gz is /usr/share/man/man1/nawk.1.gz
/usr/bin/gawk - priority 10
  slave awk.1.gz: /usr/share/man/man1/gawk.1.gz
  slave nawk: /usr/bin/gawk
  slave nawk.1.gz: /usr/share/man/man1/gawk.1.gz
/usr/bin/mawk - priority 5
  slave awk.1.gz: /usr/share/man/man1/mawk.1.gz
  slave nawk: /usr/bin/mawk
  slave nawk.1.gz: /usr/share/man/man1/mawk.1.gz

$ awk --version | head -n 1
GNU Awk 5.3.2, API 4.0, PMA Avon 8-g1, (GNU MPFR 4.2.2, GNU MP 6.3.0)

$ mawk -W version | head -n 1
mawk 1.3.4 20260129
```

gawk has priority 10 and mawk 5, so in automatic mode `awk` is gawk and `man awk` opens gawk's page, which the **slave** links move with it. Without gawk, `awk` would be mawk, as on a fresh Ubuntu. Everything in this lesson runs the same in both except `--csv`, which mawk rejects:

```console runnable
$ mawk --csv '{ print $2 }' people.csv
mawk: not an option: --csv
```

A script meant for any machine sticks to what POSIX describes and runs as `awk`. The next lesson lists where the two differ.

## When awk complains

```console runnable
$ awk '{ print $1 }' nosuch.txt
awk: fatal: cannot open file `nosuch.txt' for reading: No such file or directory

$ echo $?
2

$ awk '{ print $1 ' procs.txt
awk: cmd. line:1: { print $1 
awk: cmd. line:1:            ^ unexpected newline or end of string

$ echo $?
1
```

A missing file is a fatal error with status 2, and a mistake in the program is reported with the program's line, here `cmd. line:1` for the text on the command line, and a caret under the place where gawk gave up, with status 1. The missing `}` was found at the end of the program, which is where gawk noticed. The commonest mistake prints no error at all, the program in double quotes:

```console runnable
$ awk "{ print $1 }" procs.txt | head -n 2
  PID USER     %CPU    RSS COMMAND
    1 root      0.0  12000 init
```

The shell replaced `$1` with its own first argument, which is empty, so `awk` ran `{ print  }` and printed whole lines. Keep `awk` programs in single quotes and give them values with `-v`.

## The commands

| Command | Does |
|---|---|
| `awk 'PROGRAM' files` | run the program on each line of the files, or of standard input |
| `pattern { action }` | run the action on the lines where the pattern is true |
| `$0`, `$1`, `$NF`, `$(NF-1)` | the whole line; the first field; the last; the one before it |
| `NR`, `NF` | the line's number; how many fields it has |
| `/re/`, `$3 ~ /re/`, `$3 !~ /re/` | the line matches; the field matches; it does not |
| `NR == 2, NR == 5` | a range of lines |
| `BEGIN { }`, `END { }` | before the first line; after the last |
| `-F SEP`, `FS` | the field separator: one character, `' '`, `'\t'` or a regular expression |
| `OFS`, `$1 = $1` | the output separator; rebuild the line with it |
| `-v name=value` | set an `awk` variable from the shell |
| `n++`, `s += $4`, `t[$2] += $4` | count; sum; sum by the value of a field |
| `for (k in t)` | each key of an array, in no fixed order |
| `$5 + 0` | the number at the start of a field |
| `awk 1`, `awk 'NF'` | print every line; the lines that are not empty |
| `--csv` | read CSV with quoted fields (gawk 5.3 and later) |
| `gawk`, `mawk`, `nawk` | GNU awk; Mike Brennan's awk; the name for new awk, here gawk |

```quiz
id: aw-fields-cut
question: "Columns in  ps  output are padded with spaces. Which command prints the second column of every line?"
options:
  - "cut -d ' ' -f 2"
  - text: "awk '{ print $2 }'"
    correct: true
  - "awk -F ' ' '{ print $1 }'"
  - "cut -f 2"
explanation: "awk's default splitting takes any run of blanks as one separator and ignores blanks at the ends. cut -d ' ' sees an empty field between each pair of spaces, and cut -f 2 splits at tabs."
```

```quiz
id: aw-string-compare
question: "Why does  awk '$5 > 80'  list a filesystem whose Use% field is 9%?"
options:
  - "awk rounds 9 up to 90"
  - "$5 is the wrong column"
  - text: "9% is not a number, so the comparison is between the strings \"9%\" and \"80\", and 9 comes after 8"
    correct: true
  - "> compares lengths"
explanation: "A field is compared as a number only when it looks like one. $5 + 0 > 80 turns 9% into 9 and 100% into 100 before comparing."
```

```quiz
id: aw-no-action
question: "What does  awk 'NR > 1' data.txt  print?"
options:
  - "The number of lines after the first"
  - "Only the first line"
  - text: "Every line except the first"
    correct: true
  - "Nothing, because there is no action"
explanation: "A rule with no action prints the lines its pattern is true for, and NR > 1 is true on line 2 and later."
```

```quiz
id: aw-ofs
question: "What does  echo 'a b c' | awk -v OFS=, '{ print }'  print?"
options:
  - "a,b,c"
  - text: "a b c"
    correct: true
  - ",a,b,c"
  - "a b c,"
explanation: "print alone prints $0 as it was read. OFS goes between the values of print a, b and into $0 when a field is assigned, so { $1 = $1; print } prints a,b,c."
```

```quiz
id: aw-empty-count
question: "awk '/ERROR/ { n++ } END { print n }' app.log  prints an empty line. What does that mean?"
options:
  - text: "No line matched, so n was never set, and an unset variable prints as an empty string"
    correct: true
  - "The file is empty"
  - "awk cannot count in END"
  - "n++ is not valid awk"
explanation: "An unset variable is 0 as a number and empty as a string. print n + 0 prints 0 instead."
```

```mistakes
- **`cut -d ' '` on padded columns.** Every space is a separator, so the fields are empty. Use `awk`, whose default splits at runs of blanks.
- **The program in double quotes.** The shell replaces `$1` and `$NF` before `awk` sees them. Use single quotes and `-v` for values.
- **Comparing `85%`, `41G` or `1.2k` with a number.** They are strings, and so is the comparison. Add 0 first: `$5 + 0 > 80`.
- **A number in double quotes.** `$4 > "50000"` compares strings. Write the number bare.
- **Forgetting `-F` on CSV.** The whole line is `$1` and the other fields are empty, with no error.
- **Counting the header.** Most columnar output starts with a header line. Skip it with `NR > 1`.
- **`~` where you meant `==`.** `$3 ~ /widget/` matches `widget-pro` too. Use `==` for the exact value or anchor the expression.
- **Expecting `for (k in a)` in order.** The order is `awk`'s own. Pipe the output into `sort`.
- **`-F,` on CSV with quoted commas.** It splits inside the quotes. Use `gawk --csv` or a CSV tool.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/patterns-and-structured-text/awk`.

```task
id: aw-full-disks
title: Find the full filesystems
goal: |
  `~/lab/patterns-and-structured-text/awk/df.txt` is the output of `df -h`, with a header line and the use of each filesystem as a percentage in the `Use%` column. Write `full.txt` in that folder with the mount point of every filesystem that is 80% full or more, one per line, in the order of `df.txt`.
setup: |
  mkdir -p /home/learner/lab/patterns-and-structured-text/awk
  cd /home/learner/lab/patterns-and-structured-text/awk && rm -f full.txt && printf 'Filesystem     Size  Used Avail Use%% Mounted on\n/dev/sda1       40G   34G  6.0G  85%% /\n/dev/sda2      200G   18G  182G   9%% /home\ntmpfs          1.9G     0  1.9G   0%% /run/user\n/dev/sdb1      500G  500G     0 100%% /backup\n/dev/sdc1      100G   79G   21G  79%% /srv\n/dev/sdd1       50G   40G   10G  80%% /var\n' > df.txt
hints:
  - 'The mount point is the sixth field and the use the fifth, and the first line is the header.'
  - '`85%` is not a number, so `$5 >= 80` compares strings, and `9%` would pass while `100%` would not.'
  - '`$5 + 0` is the number at the start of the field.'
checks:
  - name: full.txt has the mount points at 80% or more, in df's order
    run: cat /home/learner/lab/patterns-and-structured-text/awk/full.txt
    expect: |
      /
      /backup
      /var
solution: |
  cd ~/lab/patterns-and-structured-text/awk
  awk 'NR > 1 && $5 + 0 >= 80 { print $6 }' df.txt > full.txt
  cat full.txt
```

```task
id: aw-units-by-region
title: Total the units by region
goal: |
  `~/lab/patterns-and-structured-text/awk/orders.csv` has a header line and then one order per line: date, region, product and units, separated by commas. Write `units.txt` in that folder with one line for each region: its name, a space, and the total units ordered there, sorted by region name.
setup: |
  mkdir -p /home/learner/lab/patterns-and-structured-text/awk
  cd /home/learner/lab/patterns-and-structured-text/awk && rm -f units.txt && printf 'date,region,product,units\n2026-10-01,north,widget,10\n2026-10-01,south,gadget,3\n2026-10-02,north,gadget,5\n2026-10-02,east,widget,7\n2026-10-03,south,widget,12\n2026-10-03,east,widget pro,1\n2026-10-04,west,gadget,20\n2026-10-04,north,widget,4\n' > orders.csv
hints:
  - 'The fields are between commas, so `-F,`, and the units are the fourth field.'
  - 'An array keyed by region, `u[$2] += $4`, keeps one total for each region. Skip the header with `NR > 1`.'
  - 'Print the totals in `END` with `for (r in u)`, and pipe the output into `sort`.'
checks:
  - name: units.txt has each region's total, sorted by region
    run: cat /home/learner/lab/patterns-and-structured-text/awk/units.txt
    expect: |
      east 8
      north 19
      south 15
      west 20
solution: |
  cd ~/lab/patterns-and-structured-text/awk
  awk -F, 'NR > 1 { u[$2] += $4 } END { for (r in u) print r, u[r] }' orders.csv | sort > units.txt
  cat units.txt
```

```task
id: aw-login-accounts
title: List the people who can log in
goal: |
  `~/lab/patterns-and-structured-text/awk/passwd.txt` is a copy of a machine's `/etc/passwd`: seven fields separated by colons, the name first, the UID third and the login shell last. Write `people.txt` in that folder with the name of every account whose UID is 1000 or more and whose shell does not end in `nologin` or `false`, one per line, in the file's order.
setup: |
  mkdir -p /home/learner/lab/patterns-and-structured-text/awk
  cd /home/learner/lab/patterns-and-structured-text/awk && rm -f people.txt && printf 'root:x:0:0:root:/root:/bin/bash\ndaemon:x:1:1:daemon:/usr/sbin:/usr/sbin/nologin\nsvc:x:999:999:service:/var/lib/svc:/bin/bash\nana:x:1000:1000:Ana:/home/ana:/bin/bash\nbackup:x:1001:1001:backups:/var/backups:/usr/sbin/nologin\nben:x:1002:1002:Ben:/home/ben:/usr/bin/zsh\nci:x:1003:1003:ci:/home/ci:/bin/false\nnobody:x:65534:65534:nobody:/nonexistent:/usr/sbin/nologin\ndev:x:10001:10001:dev:/home/dev:/bin/sh\n' > passwd.txt
hints:
  - '`-F:` splits at colons. `$3` is the UID and `$NF`, or `$7`, the shell.'
  - 'Write 1000 without quotes: `"1000"` compares as a string, and `999` comes after it.'
  - '`$NF !~ /(nologin|false)$/` is true when the shell ends in neither.'
checks:
  - name: people.txt has the accounts that can log in, in order
    run: cat /home/learner/lab/patterns-and-structured-text/awk/people.txt
    expect: |
      ana
      ben
      dev
solution: |
  cd ~/lab/patterns-and-structured-text/awk
  awk -F: '$3 >= 1000 && $NF !~ /(nologin|false)$/ { print $1 }' passwd.txt > people.txt
  cat people.txt
```
