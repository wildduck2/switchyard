---
id: awk-programs
title: awk programs
summary: "Write awk programs longer than one rule. Keep a program in a file, run it with -f or make it a command, and use the variables awk keeps, the record separator for paragraphs, if, for, while, next and exit. Work with arrays, keys that are pairs and the order a for loop visits them in, lay out columns with printf, cut and change strings with substr, split, sub, gsub and match, and write functions of your own. Send output to files and commands, read two files in one pass to join them, and see where gawk and mawk give different answers to the same program."
minutes: 50
objectives:
  - Keep an `awk` program in a file and run it with `-f` or as a command, and use `FILENAME`, `FNR`, `RS`, `ORS`, `ENVIRON` and the other built-in variables
  - Control a program with `if`, `for`, `while`, `next` and `exit`, and use arrays with `in`, `delete`, `split` and keys made of two values
  - Lay out output with `printf` and `sprintf`, and change strings with `length`, `substr`, `index`, `sub`, `gsub`, `match`, `toupper` and `tolower`
  - Write functions with local variables, send output to files and commands, and join two files with `NR == FNR`
  - Say where `gawk` and `mawk` differ, and check a program with `gawk --lint` and `--posix`
sources:
  - title: "POSIX.1-2024: awk"
    url: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/awk.html
  - title: "GNU Awk User's Guide: Built-in Variables"
    url: https://www.gnu.org/software/gawk/manual/html_node/Built_002din-Variables.html
  - title: "GNU Awk User's Guide: Arrays in awk"
    url: https://www.gnu.org/software/gawk/manual/html_node/Arrays.html
  - title: "GNU Awk User's Guide: Using printf Statements for Fancier Printing"
    url: https://www.gnu.org/software/gawk/manual/html_node/Printf.html
  - title: "GNU Awk User's Guide: String-Manipulation Functions"
    url: https://www.gnu.org/software/gawk/manual/html_node/String-Functions.html
  - title: "GNU Awk User's Guide: User-Defined Functions"
    url: https://www.gnu.org/software/gawk/manual/html_node/User_002ddefined.html
  - title: "mawk(1)"
    url: https://invisible-island.net/mawk/manpage/mawk.html
resources:
  - title: "GNU Awk User's Guide: A Library of awk Functions"
    url: https://www.gnu.org/software/gawk/manual/html_node/Library-Functions.html
    kind: docs
    note: "Functions written in awk for jobs the language leaves out, such as rounding, joining an array into a string and reading options, each explained and most of them portable to any awk."
---

## A program in a file

A program of more than a rule or two is easier to read in a file, one statement to a line and with comments. **`-f FILE`** runs the program in the file. The same `ps` output as the last lesson will do:

```console runnable
$ mkdir -p ~/lab/patterns-and-structured-text/awk-programs

$ cd ~/lab/patterns-and-structured-text/awk-programs

$ printf '  PID USER     %%CPU    RSS COMMAND\n    1 root      0.0  12000 init\n  412 www-data  1.5  54000 nginx\n  413 www-data 12.0  98000 nginx\n  977 ana       0.3  23000 bash\n 1204 postgres  4.2 150000 postgres\n' > procs.txt

$ cat > rss.awk << 'EOF'
> #!/usr/bin/awk -f
> # rss.awk: the processes and memory of each user, from ps-style text
> NR > 1 {
>     rss[$2] += $4
>     n[$2]++
> }
> END {
>     for (u in rss)
>         printf "%-10s %2d %8d\n", u, n[u], rss[u]
> }
> EOF

$ awk -f rss.awk procs.txt | sort
ana         1    23000
postgres    1   150000
root        1    12000
www-data    2   152000
```

A **`#`** starts a comment that runs to the end of the line. A newline ends a statement, as a `;` does on one line, and a rule's pattern and the `{` that opens its action go on the same line. The first line makes the file a command, as `#!/bin/bash` does for a shell script:

```console runnable
$ chmod +x rss.awk

$ ./rss.awk procs.txt | sort -k 3 -n
root        1    12000
ana         1    23000
postgres    1   150000
www-data    2   152000
```

The kernel runs `/usr/bin/awk -f ./rss.awk procs.txt`, so the `-f` on the first line is what tells `awk` that the next argument is a program file. gawk can also go the other way and lay a one-line program out as a file would hold it, which helps to read someone else's one-liner:

```console runnable
$ gawk -o- 'NR>1{s+=$4}END{print s}'
NR > 1 {
	s += $4
}

END {
	print s
}
```

**`-o`**, `--pretty-print`, writes the program to the file after it, and `-` is standard output. It is a gawk option, which is why the command says `gawk`.

## The variables awk keeps

`awk` sets some variables itself and reads others to decide how to work:

| Variable | Holds |
|---|---|
| `NR`, `FNR` | the record's number over all the files; in the current file |
| `NF`, `$0` | the number of fields; the record |
| `FILENAME` | the name of the file being read |
| `FS`, `OFS` | the input and the output field separator |
| `RS`, `ORS` | the input and the output record separator, both a newline |
| `OFMT`, `CONVFMT` | how `print` and a conversion to a string show a number with a fraction, `%.6g` |
| `SUBSEP` | what goes between the parts of a key such as `a[i, j]` |
| `RSTART`, `RLENGTH` | where the last `match` found its match, and how long it is |
| `ENVIRON` | an array of the environment variables, by name |

`FNR` starts again at 1 in each file and `NR` does not:

```console runnable
$ printf '1000:ana\n1001:ben\n' > names.txt

$ printf '1000 30\n1001 15\n1000 45\n' > logins.txt

$ awk '{ print FILENAME, FNR, NR }' names.txt logins.txt
names.txt 1 1
names.txt 2 2
logins.txt 1 3
logins.txt 2 4
logins.txt 3 5

$ awk -v ORS=';' '{ print $1 }' logins.txt; echo
1000;1001;1000;

$ awk 'BEGIN { print ENVIRON["HOME"] }'
/home/learner
```

**`ORS`** is what `print` writes after each record, so with `;` the three lines came out as one, and `echo` added the newline that ended it. **`ENVIRON`** reads the environment, and it is the other way to pass a value in. The two ways differ in one thing: `-v` treats backslashes as escapes, as a string in the program does, and `ENVIRON` gives the value exactly:

```console runnable
$ awk -v 's=one\ntwo' 'BEGIN { print s }'
one
two

$ s='one\ntwo' awk 'BEGIN { print ENVIRON["s"] }'
one\ntwo
```

For a value that may hold backslashes, such as a Windows path or a regular expression, pass it in the environment. A variable you never set is empty, which is 0 as a number, and that hides a misspelt name. gawk's **`--lint`** warns about it, and about other things that are allowed but probably wrong:

```console runnable
$ gawk --lint 'BEGIN { print x + 1 }'
gawk: cmd. line:1: warning: reference to uninitialized variable `x'
1

$ gawk --lint 'BEGIN { if (x = 1) print "assigned" }'
gawk: cmd. line:1: warning: assignment used in conditional context
assigned
```

The second program meant `==`. A single `=` assigns 1 to `x`, which is true, so the `print` always ran.

## Records that are not lines: RS

A record ends at **`RS`**, a newline unless you change it. An empty `RS` is **paragraph mode**: records are separated by blank lines, and a newline also separates fields, whatever `FS` is:

```console runnable
$ printf 'name: web1\nip: 10.0.0.1\n\nname: db1\nip: 10.0.0.2\n\nname: cache1\nip: 10.0.0.3\n' > inventory.txt

$ awk -v RS= '/db1/' inventory.txt
name: db1
ip: 10.0.0.2

$ awk -v RS= '{ print $2, $4 }' inventory.txt
web1 10.0.0.1
db1 10.0.0.2
cache1 10.0.0.3

$ printf 'a;b;c' | awk -v RS=';' '{ print NR, $0 }'
1 a
2 b
3 c
```

The first program printed the whole block that holds `db1`, as a `grep` for paragraphs would. In the second, each block's four fields are `name:`, the name, `ip:` and the address. Any other character in `RS` ends a record there, so the last turns a list separated by semicolons into records.

## Decisions and loops

The statements are the ones C made familiar. **`if`** and **`else`** choose, and **`cond ? a : b`** is an `if` that gives a value:

```console runnable
$ awk 'NR > 1 { if ($4 > 50000) print $5, "big"; else print $5, "small" }' procs.txt
init small
nginx big
nginx big
bash small
postgres big

$ awk 'NR > 1 { print $5, ($4 > 50000 ? "big" : "small") }' procs.txt | head -n 2
init small
nginx big
```

**`for`** with three parts counts, and it is how a program visits each field of a line, with **`while`** for a loop that only has a condition:

```console runnable
$ printf 'one two\nthree\n' | awk '{ for (i = 1; i <= NF; i++) w++ } END { print w, NR }'
3 2

$ printf 'one two\nthree\n' | wc -w
3

$ awk 'BEGIN { while (i < 3) print i++ }'
0
1
2

$ awk 'BEGIN { for (i = 1; i <= 10; i++) { if (i == 3) continue; if (i == 5) break; print i } }'
1
2
4
```

`w++` ran once for each field, so `w` counts words as `wc -w` does. `i++` gives the value of `i` and then adds one, which is why the `while` printed 0, 1 and 2. **`continue`** jumps to the next turn of the loop and **`break`** leaves it.

Two statements work on the input itself. **`next`** stops work on this record and reads the next, and **`exit`** stops reading altogether, but still runs `END`, and a number after it becomes the exit status:

```console runnable
$ awk 'NR == 1 { next } { print $5 }' procs.txt | head -n 2
init
nginx

$ awk 'NR == 3 { exit } { print NR } END { print "end" }' procs.txt
1
2
end

$ awk 'BEGIN { exit 3 }'

$ echo $?
3
```

## Arrays

An `awk` array maps keys to values, and the keys are always strings: `a[1]` and `a["1"]` are the same element. An element exists once the program uses it, so there is nothing to declare or size. The shortest useful program with one prints each line the first time it appears:

```console runnable
$ printf 'web1\ndb1\nweb1\ncache1\ndb1\nweb2\n' > hosts.txt

$ awk '!seen[$0]++' hosts.txt
web1
db1
cache1
web2
```

`seen[$0]++` gives the count of this line so far and then adds one. The first time, the count is 0, and `!` makes that true, so the line is printed; after that it is 1 or more and `!` makes it false. Unlike `sort -u`, it keeps the lines in the order they came, and unlike `uniq`, the repeats need not be next to each other.

Using an element creates it, even in a test. To ask whether a key is there, use **`in`**, which does not:

```console runnable
$ awk 'BEGIN { x["k"]; print length(x); if (x["z"] == "") print length(x) }'
1
2

$ awk 'BEGIN { if (!("k" in a)) print "not there"; print length(a) }'
not there
0

$ awk 'BEGIN { a["x"]; a["y"]; delete a["x"]; print length(a); delete a; print length(a) }'
1
0
```

Comparing `x["z"]` with `""` made a `z` element, and the array grew to 2. **`delete a[k]`** removes one element and **`delete a`** all of them. **`length(a)`** is the number of elements. **`split(s, a, sep)`** fills an array from a string, numbered from 1, and returns how many parts there were:

```console runnable
$ awk 'BEGIN { n = split("2026-10-28", d, "-"); print n, d[1], d[3] }'
3 2026 28

$ echo 'a1b22c333' | awk '{ n = split($0, parts, /[0-9]+/); print n, parts[1], parts[3] }'
4 a c
```

The separator can be a regular expression. `a1b22c333` ends in digits, so the fourth part is the empty string after them. A key can be two values at once, `a[i, j]`, which `awk` joins into one string with `SUBSEP` between, and `(i, j) in a` tests for one:

```console runnable
$ awk 'BEGIN { m["ana", "mon"] = 3; if (("ana", "mon") in m) print "yes"; for (k in m) { split(k, p, SUBSEP); print p[1], p[2], m[k] } }'
yes
ana mon 3
```

**`for (k in a)`** visits every key, in an order that depends on how the program stores the array, and the two awks on this machine disagree:

```console runnable
$ awk 'NR > 1 { c[$2]++ } END { for (u in c) print u, c[u] }' procs.txt
postgres 1
ana 1
www-data 2
root 1

$ mawk 'NR > 1 { c[$2]++ } END { for (u in c) print u, c[u] }' procs.txt
ana 1
root 1
postgres 1
www-data 2

$ gawk 'NR > 1 { c[$2]++ } END { PROCINFO["sorted_in"] = "@ind_str_asc"; for (u in c) print u, c[u] }' procs.txt
ana 1
postgres 1
root 1
www-data 2
```

For an order you can rely on, pipe the output into `sort`, which works in every awk. gawk also takes the order from **`PROCINFO["sorted_in"]`**: `@ind_str_asc` is by key as a string, `@val_num_desc` by value as a number from the largest, and there are more in its manual. mawk has no `PROCINFO`, and to it the line is an ordinary array that nothing reads, so it gives no error and no order.

## printf

`print` separates with `OFS` and shows numbers its own way. **`printf FORMAT, values`** prints exactly what the format says, as the shell's `printf` does, and it adds no newline unless the format has `\n`:

```console runnable
$ awk 'BEGIN { printf "%d|%5d|%-5d|%05.1f|%s|%10s|%-10s|%x|%o|%e|%c|%%\n", 42, 42, 42, 3.14159, "hi", "hi", "hi", 255, 8, 12345.678, 65 }'
42|   42|42   |003.1|hi|        hi|hi        |ff|10|1.234568e+04|A|%

$ awk 'BEGIN { printf "[%-8s][%8s][%.3s]\n", "left", "right", "truncate" }'
[left    ][   right][tru]

$ awk 'BEGIN { printf "%s", "one"; printf "%s", "two" }'; echo
onetwo
```

| Format | Prints |
|---|---|
| `%s`, `%d`, `%f`, `%e` | a string; a whole number; a decimal; with an exponent |
| `%x`, `%o`, `%c`, `%%` | hexadecimal; octal; the character with that code; a `%` |
| `%5d`, `%-5d` | at least 5 columns, padded on the left; on the right |
| `%05.1f` | 5 columns padded with zeros, 1 digit after the point |
| `%.3s` | at most 3 characters of the string |

A **width** pads to that many columns and a **`-`** puts the padding on the right, which lines up text on the left and numbers on the right, as the `rss.awk` report did. The **precision** after the point is the digits after it for a number and the most characters for a string. `%d` cuts the fraction off and `%.0f` rounds, to the even neighbour when a number is exactly half way:

```console runnable
$ awk 'BEGIN { printf "%d %d %.0f %.0f\n", 41.9, -41.9, 2.5, 3.5 }'
41 -41 2 4

$ awk 'BEGIN { printf "%s %s\n", "only-one" }'
awk: cmd. line:1: fatal: not enough arguments to satisfy format string
	`%s %s
'
	    ^ ran out for this one

$ awk 'BEGIN { s = sprintf("%05d", 42); print s, length(s) }'
00042 5
```

A format with more `%` than there are values is a fatal error. **`sprintf`** builds the same text and gives it back as a string instead of printing it.

Without `printf`, a number with a fraction goes through **`OFMT`**, six significant digits, and the numbers are doubles, so most fractions are not exact:

```console runnable
$ awk 'BEGIN { x = 1234567.891; print x; OFMT = "%.2f"; print x }'
1.23457e+06
1234567.89

$ awk 'BEGIN { x = 0.1 + 0.2; print x, (x == 0.3); printf "%.17g\n", x }'
0.3 0
0.30000000000000004

$ awk 'BEGIN { print 1e6, 3.0, 2 ^ 53 }'
1000000 3 9007199254740992
```

`print` showed `0.3`, but the sum is a little more than 0.3, and `==` says so. Compare money and measurements to a tolerance or in whole cents. A number with no fraction prints in full, as the last line shows, up to 2^53, past which doubles cannot hold every whole number.

## Working with strings

| Function | Gives |
|---|---|
| `length(s)` | the number of characters; with no argument, of `$0` |
| `substr(s, start, n)` | `n` characters from position `start`, counted from 1; to the end without `n` |
| `index(s, t)` | where `t` starts in `s`, or 0 |
| `split(s, a, sep)` | fills `a` with the parts of `s` and gives how many |
| `sub(re, repl, s)`, `gsub(re, repl, s)` | replace the first match, or all, in `s` or `$0`, and give how many |
| `match(s, re)` | where `re` matches in `s`, or 0, and sets `RSTART` and `RLENGTH` |
| `tolower(s)`, `toupper(s)` | `s` in small letters; in capitals |
| `sprintf(fmt, ...)` | the text `printf` would print |

```console runnable
$ awk '{ print length($0), substr($0, 1, 3), index($0, "1"), toupper($0) }' hosts.txt | head -n 2
4 web 4 WEB1
3 db1 3 DB1

$ echo 'foo bar foo' | awk '{ n = gsub(/foo/, "baz"); print n, $0 }'
2 baz bar baz

$ echo 'foo bar foo' | awk '{ sub(/foo/, "baz"); print }'
baz bar foo

$ echo 'id=42 x' | awk '{ if (match($0, /[0-9]+/)) print RSTART, RLENGTH, substr($0, RSTART, RLENGTH) }'
4 2 42
```

`gsub` changed both `foo`s in `$0` and gave 2, the number of changes, and `sub` changed the first. Both change their third argument, `$0` when it is left out, and so they need something that can be changed: a variable, a field or an array element, not a string in quotes. `match` found the digits at position 4, two characters long, and `substr` with `RSTART` and `RLENGTH` takes them out. In the replacement, **`&`** is the text that matched, as in `sed`, and `\\&` is a real `&`:

```console runnable
$ echo 'x=1' | awk '{ sub(/=/, " & "); print }'
x = 1

$ awk 'BEGIN { s = "a.b.c"; gsub(".", "-", s); print s }'
-----

$ awk 'BEGIN { s = "a.b.c"; gsub(/\./, "-", s); print s }'
a-b-c
```

The middle program is a trap: the first argument is always a regular expression, even in double quotes, and `.` matches any character. Write a pattern between slashes, with a backslash before the characters that are special.

## Functions of your own

A **`function`** goes outside the rules, anywhere in the program, and is called by name with the arguments in parentheses:

```console runnable
$ awk 'function cap(w) { return toupper(substr(w, 1, 1)) tolower(substr(w, 2)) } { for (i = 1; i <= NF; i++) $i = cap($i); print }' <<< 'hELLO big wORLD'
Hello Big World

$ awk 'function f(x) { return x * 2 } BEGIN { print f (3) }'
awk: cmd. line:1: error: function `f' called with space between name and `(',
or used as a variable or an array
```

`cap` gives a word back with its first letter a capital and the rest small, and the loop assigns it to each field, which rebuilds the line. A call needs the `(` right after the name: with a space, `awk` reads `f` as a variable and `(3)` as a string to join to it.

Every variable in `awk` is global except a function's parameters, and the language has no other way to declare a local. So the custom is to list the locals as extra parameters, after a few spaces, and pass nothing for them:

```console runnable
$ awk 'function f(n,   tmp) { tmp = n + 1; return tmp } BEGIN { print f(1), tmp "|" }'
2 |

$ awk 'function noop(n) { n = 99 } BEGIN { v = 1; noop(v); print v }'
1

$ awk 'function bump(arr) { arr["n"]++ } BEGIN { bump(a); bump(a); print a["n"] }'
2
```

`tmp` was local to `f`, so it is empty outside. A number or a string is passed as a copy, so `noop` could not change `v`, but an array is passed as itself, so `bump` changed `a`.

## Output to files and commands

`print` and `printf` can write somewhere other than standard output. **`> FILE`** writes to a file: it empties the file the first time the program writes to it and then keeps adding to it until the program ends, and **`>> FILE`** adds to what was there. **`| "command"`** sends the output into a command:

```console runnable
$ awk 'NR > 1 { print $1 > ($2 ".pids") }' procs.txt

$ ls *.pids
ana.pids  postgres.pids  root.pids  www-data.pids

$ cat www-data.pids
412
413

$ awk 'NR > 1 { print $5 | "sort -u" }' procs.txt
bash
init
nginx
postgres
```

The first program split the processes into one file per user. Put a file name built from parts in parentheses, so that the `>` cannot be read as part of the expression. Each file and each command stays open until the program ends, and **`close("name")`** closes one sooner: to read a file the program has written, to let a command such as `sort` finish before printing more, or because a system allows only so many files open at once.

Inside a program, `>` after `print` is always a redirection. A comparison to print needs parentheses:

```console runnable
$ awk 'BEGIN { print 5 > 3 }'

$ cat 3
5

$ awk 'BEGIN { print (5 > 3) }'
1
```

The first program wrote `5` into a file called `3`. Input can come from commands too. **`"command" | getline var`** reads a line of the command's output, and **`system("command")`** runs one and gives its exit status:

```console runnable
$ awk 'BEGIN { "date +%Y" | getline y; close("date +%Y"); print length(y) }'
4

$ awk 'BEGIN { r = system("exit 3"); print r }'
3
```

## Two files at once

`NR` counts across all the files and `FNR` starts again in each, so **`NR == FNR`** is true only while the first file is being read. That is how `awk` joins two files in one pass, reading the first into an array and looking the second up in it:

```console runnable
$ awk 'NR == FNR { name[$1] = $2; next } { m[$1] += $2 } END { for (u in m) print name[u], m[u] }' FS=: names.txt FS=' ' logins.txt | sort
ana 75
ben 15
```

The arguments **`FS=:`** and **`FS=' '`** are not files: an argument of the form `name=value` sets the variable when `awk` reaches it in the list, so `names.txt` is read with a colon separator and `logins.txt` with blanks. While `NR == FNR`, each line of `names.txt` stores a name under its UID, and `next` skips the second rule. Then each line of `logins.txt` adds its minutes to its UID, and `END` prints the totals by name, as `join` from the text-processing module would after sorting both files. The test fails in one case:

```console runnable
$ awk 'NR == FNR { next } { print }' /dev/null names.txt
```

The first file was empty, so `NR == FNR` was true on the second file's lines too, and every one was skipped. When the first file may be empty, test the file's name instead: `FILENAME == "names.txt"`.

## gawk and mawk

The last lesson ran the same programs in gawk and mawk. Most programs give the same answer in both, and where they do not, mawk is often silent about it:

```console runnable
$ awk 'BEGIN { print length("héllo"), toupper("héllo") }'
5 HÉLLO

$ mawk 'BEGIN { print length("héllo"), toupper("héllo") }'
6 HéLLO

$ echo 'Hello World' | gawk '{ print gensub(/(\w+) (\w+)/, "\\2 \\1", "g") }'
World Hello

$ echo 'Hello World' | mawk '{ print gensub(/(\w+) (\w+)/, "\\2 \\1", "g") }'
mawk: line 2: function gensub never defined

$ echo 'ERROR x' | mawk 'BEGIN { IGNORECASE = 1 } /error/'

$ echo 'cat concat' | mawk '{ n = gsub(/\<cat\>/, "X"); print n, $0 }'
0 cat concat

$ echo 'cat concat' | gawk '{ n = gsub(/\<cat\>/, "X"); print n, $0 }'
1 X concat
```

gawk counts characters in a UTF-8 locale and mawk counts bytes, and `é` is two bytes, so `length`, `substr` and `index` give different numbers on text that is not plain ASCII. **`gensub`** is gawk's `sub` that gives the result back and knows groups, `\\1` and `\\2`, and mawk does not have it. To mawk, `IGNORECASE` is a variable like any other and `\<` is not a word edge, so those two printed nothing useful and no error. `tolower($0) ~ /error/` ignores case in every awk.

| | gawk | mawk |
|---|---|---|
| `length`, `substr`, `index` on UTF-8 | characters | bytes |
| `gensub`, `asort`, `asorti`, `mktime` | yes | no, an error |
| `IGNORECASE`, `PROCINFO` | yes | ordinary variables, ignored |
| `\<`, `\>`, `\y` in a regular expression | word edges | not word edges |
| `--csv`, `-o`, `--lint`, `--posix` | yes | no |
| `strftime`, `systime`, `length(array)`, `delete array` | yes | yes |

**`--posix`** makes gawk keep to POSIX, so a program that runs with it should run in any awk:

```console runnable
$ gawk --posix '{ print gensub(/a/, "b", "g") }' <<< 'aaa'
gawk: cmd. line:1: warning: regexp constant for parameter #1 yields boolean value
gawk: cmd. line:1: (FILENAME=- FNR=1) fatal: function `gensub' not defined
```

Choose gawk when you want its extensions or need characters rather than bytes, and keep to POSIX when the program has to run as `awk` on machines you do not control. mawk is smaller, faster on most simple programs, and what Debian and Ubuntu install by default.

## The commands

| Command | Does |
|---|---|
| `awk -f FILE`, `#!/usr/bin/awk -f` | run a program from a file; make the file a command |
| `gawk -o-` | lay a program out as a file would hold it |
| `FNR`, `FILENAME` | the line's number in this file; the file's name |
| `RS=`, `RS=';'`, `ORS` | records are paragraphs; end at `;`; what `print` ends a record with |
| `ENVIRON["NAME"]` | an environment variable, exactly as it is |
| `if`, `?:`, `for`, `while`, `break`, `continue` | choose and loop |
| `next`, `exit N` | the next record; stop, run `END`, and leave with status N |
| `k in a`, `delete a[k]`, `delete a`, `length(a)` | test for a key; remove one; remove all; count them |
| `a[i, j]`, `SUBSEP`, `!seen[$0]++` | a key of two values; what joins them; each line once, in order |
| `printf`, `sprintf`, `%-10s`, `%8.1f` | formatted output; as a string; padded text; a number in 8 columns with one decimal |
| `substr`, `index`, `split`, `sub`, `gsub`, `match` | cut, find, split and replace strings |
| `function f(a,   local)` | a function, with a local variable |
| `> FILE`, `>> FILE`, `\| "cmd"`, `close()` | write to a file; add to it; into a command; close one |
| `"cmd" \| getline v`, `system("cmd")` | read a command's output; run one |
| `NR == FNR { ...; next }` | do this for the first file only |
| `gawk --lint`, `gawk --posix` | warn about doubtful code; refuse what POSIX does not define |

```quiz
id: ap-seen
question: "What does  awk '!seen[$1]++' logins.log  print?"
options:
  - "The lines whose first field appears only once"
  - text: "The first line for each value of the first field, in the order of the file"
    correct: true
  - "The last line for each value of the first field"
  - "Each value of the first field, sorted"
explanation: "seen[$1]++ gives 0 the first time a value is seen and then a larger number, so ! is true only on its first line. Nothing is sorted."
```

```quiz
id: ap-in-creates
question: "A program tests  if (a[\"x\"] == \"\")  and later prints length(a). Why is the count one more than expected?"
options:
  - "length counts the empty string"
  - text: "Using a[\"x\"], even in a test, creates the element. (\"x\" in a) tests without creating it"
    correct: true
  - "== assigns in awk"
  - "length(a) counts from 0"
explanation: "Any reference to an element creates it with an empty value. The in operator is the one test that does not."
```

```quiz
id: ap-printf-width
question: "What does  printf \"%-6s|%6.2f|\\n\", \"ab\", 3.14159  print?"
options:
  - "ab    |3.14  |"
  - "    ab|3.14159|"
  - text: "ab    |  3.14|"
    correct: true
  - "ab|3.14|"
explanation: "%-6s pads the string to 6 columns on the right. %6.2f gives two digits after the point and pads the number to 6 columns on the left."
```

```quiz
id: ap-redirect
question: "awk 'BEGIN { print 5 > 3 }'  prints nothing. What happened?"
options:
  - "5 > 3 is false"
  - "print needs a file to read"
  - text: "> after print is a redirection, so 5 went into a file called 3"
    correct: true
  - "awk needs a newline after BEGIN"
explanation: "In a print statement, > starts a redirection. print (5 > 3) prints the comparison, 1."
```

```quiz
id: ap-mawk-length
question: "On text in UTF-8, gawk's length(\"héllo\") is 5 and mawk's is 6. Why?"
options:
  - "mawk counts the newline"
  - text: "mawk counts bytes, and é is two bytes in UTF-8"
    correct: true
  - "gawk drops the accent"
  - "mawk counts from 0"
explanation: "gawk counts characters in a UTF-8 locale. mawk always counts bytes, as gawk does with LC_ALL=C or -b."
```

```mistakes
- **A local variable that is not a parameter.** It is global and keeps its value between calls. List locals as extra parameters, after a few spaces.
- **A space between a function's name and its `(`.** `awk` reads the name as a variable. Write `f(3)`.
- **`print a > b` meant as a comparison.** It writes `a` into a file named after `b`. Write `print (a > b)`.
- **Testing an element with `==`.** It creates the element. Use `k in a`.
- **Relying on the order of `for (k in a)`.** gawk and mawk give different orders. Pipe into `sort`, or use gawk's `PROCINFO["sorted_in"]` where only gawk runs it.
- **A dot in a string pattern.** `gsub(".", "-")` replaces every character. Use `/\./`.
- **Comparing fractions with `==`.** `0.1 + 0.2 == 0.3` is false. Compare to a tolerance or in whole units.
- **Reading a file the program wrote, or sorting before more output, without `close()`.** The output is still waiting in the open file or command.
- **`NR == FNR` with a first file that may be empty.** The test stays true in the second file. Test the file's name, `FILENAME == "names.txt"`.
- **gawk-only features in a script for any machine.** `gensub`, `IGNORECASE`, `PROCINFO` and `\<` fail or do nothing in mawk. Test with `gawk --posix`.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/patterns-and-structured-text/awk-programs`.

```task
id: ap-size-report
title: Report the sizes in KiB
goal: |
  `~/lab/patterns-and-structured-text/awk-programs/sizes.txt` has a file name and its size in bytes on each line. Write `report.txt` in that folder with one line for each file, in the same order: the name left-aligned in 12 columns, a space, and the size in KiB, 1024 bytes, with one digit after the point and right-aligned in 8 columns. End it with one more line in the same layout with the name `total` and the sum of the sizes.
setup: |
  mkdir -p /home/learner/lab/patterns-and-structured-text/awk-programs
  cd /home/learner/lab/patterns-and-structured-text/awk-programs && rm -f report.txt && printf 'app.log 1536\ndb.sqlite 1048576\nnotes.txt 300\nphoto.jpg 524288\n' > sizes.txt
hints:
  - '`printf "%-12s %8.1f\n", $1, $2 / 1024` lays out one line.'
  - 'Add each size to a variable as you go, and print the total line from `END`.'
  - '`%d` would cut the fraction off, and `print` would not pad the columns.'
checks:
  - name: report.txt has each size and the total in KiB, lined up
    run: cat /home/learner/lab/patterns-and-structured-text/awk-programs/report.txt
    expect: |
      app.log           1.5
      db.sqlite      1024.0
      notes.txt         0.3
      photo.jpg       512.0
      total          1537.8
solution: |
  cd ~/lab/patterns-and-structured-text/awk-programs
  awk '{ printf "%-12s %8.1f\n", $1, $2 / 1024; t += $2 } END { printf "%-12s %8.1f\n", "total", t / 1024 }' sizes.txt > report.txt
  cat report.txt
```

```task
id: ap-usage-by-name
title: Total the disk use by user name
goal: |
  In `~/lab/patterns-and-structured-text/awk-programs`, `users.txt` has a UID and a user name on each line, separated by a colon, and `usage.txt` has a UID and a number of megabytes on each line, separated by a space, with several lines for most UIDs. Write `per-user.txt` in that folder with one line for each UID in `usage.txt`: the user's name, a space, and the total megabytes, sorted with `sort`. A UID that `users.txt` does not list goes under the UID itself instead of a name.
setup: |
  mkdir -p /home/learner/lab/patterns-and-structured-text/awk-programs
  cd /home/learner/lab/patterns-and-structured-text/awk-programs && rm -f per-user.txt && printf '1000:ana\n1001:ben\n1002:cara\n' > users.txt && printf '1000 30\n1001 15\n1000 45\n1003 5\n1002 10\n1001 1\n' > usage.txt
hints:
  - 'Read `users.txt` first with `NR == FNR { name[$1] = $2; next }`, and give each file its separator with `FS=:` and `FS='' ''` between the file names.'
  - '`($1 in name) ? name[$1] : $1` is the name when there is one and the UID when there is not.'
  - 'Total by that in an array, print it from `END`, and pipe the output into `sort`.'
checks:
  - name: per-user.txt has each user's total, sorted
    run: cat /home/learner/lab/patterns-and-structured-text/awk-programs/per-user.txt
    expect: |
      1003 5
      ana 75
      ben 16
      cara 10
solution: |
  cd ~/lab/patterns-and-structured-text/awk-programs
  awk 'NR == FNR { name[$1] = $2; next } { u = ($1 in name) ? name[$1] : $1; t[u] += $2 } END { for (k in t) print k, t[k] }' FS=: users.txt FS=' ' usage.txt | sort > per-user.txt
  cat per-user.txt
```

```task
id: ap-first-logins
title: Keep each user's first login
goal: |
  `~/lab/patterns-and-structured-text/awk-programs/logins.log` has a time, a user name and a host on each line, in time order, and most users log in more than once. Write `first.txt` in that folder with only the first line for each user, whole and in the order of the log.
setup: |
  mkdir -p /home/learner/lab/patterns-and-structured-text/awk-programs
  cd /home/learner/lab/patterns-and-structured-text/awk-programs && rm -f first.txt && printf '08:58 ben db1\n09:00 ana web1\n09:02 ben web2\n09:05 dan web1\n09:07 ana db1\n09:09 cara web1\n09:11 dan db1\n09:15 ben web1\n' > logins.log
hints:
  - 'The user is the second field.'
  - '`sort -u -k 2,2` keeps one line per user, but in the order of the names, not of the log, and `uniq` only drops repeats that are next to each other.'
  - 'An array that counts the lines seen for each user, `!seen[$2]++`, is true on a user''s first line only.'
checks:
  - name: first.txt has each user's first line, in the log's order
    run: cat /home/learner/lab/patterns-and-structured-text/awk-programs/first.txt
    expect: |
      08:58 ben db1
      09:00 ana web1
      09:05 dan web1
      09:09 cara web1
solution: |
  cd ~/lab/patterns-and-structured-text/awk-programs
  awk '!seen[$2]++' logins.log > first.txt
  cat first.txt
```
