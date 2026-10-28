---
id: finding-files
title: Finding files
summary: "find walks a directory tree and tests every name in it. Search by name, type, size, time, owner and permissions, read the rounding rules that make -size -1M and -mtime +1 surprise people, combine tests with -a, -o, ! and parentheses, skip a directory with -prune, and act on what it finds with -printf, -exec and -delete, in the order that does not delete everything."
minutes: 45
objectives:
  - Search a tree with `find` by name, type, size and time, and quote the patterns you give it
  - Predict which files `-size` and `-mtime` match, from how they round
  - Search by owner and by permissions, telling `-perm MODE`, `-perm -MODE` and `-perm /MODE` apart
  - Limit a search with `-maxdepth`, `-mindepth`, `-xdev` and `-prune`
  - Combine tests with `-a`, `-o`, `!` and parentheses, and say where `-o` needs them
  - Act on matches with `-printf`, `-exec … {} \;`, `-exec … {} +`, `-execdir` and `-delete`, safely
  - Search the whole system, and read what `find` says about directories it cannot read
sources:
  - title: "GNU findutils manual"
    url: https://www.gnu.org/software/findutils/manual/html_mono/find.html
  - title: "find(1)"
    url: https://man7.org/linux/man-pages/man1/find.1.html
  - title: "POSIX: find"
    url: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/find.html
resources:
  - title: "GNU findutils manual: Security Considerations"
    url: https://www.gnu.org/software/findutils/manual/html_node/find_html/Security-Considerations.html
    kind: docs
    note: "Why -execdir is safer than -exec on a tree other users can write to, and the races find guards against."
---

## A first search

**`find`** takes one or more directories to start from, and an *expression* that says what to look for and what to do with it. It walks every directory under the start, and tests every name it meets. Make a small project to search:

```console runnable
$ mkdir -p ~/lab/files-and-directories/finding-files

$ cd ~/lab/files-and-directories/finding-files

$ mkdir -p proj/{src,docs,build/cache,build/tmp,.git}

$ printf 'int main(void){return 0;}\n' > proj/src/main.c

$ printf '#include <stdio.h>\n' > proj/src/util.h

$ printf 'notes\n' > proj/docs/README.md

$ printf 'Guide\n' > proj/docs/Guide.MD

$ printf 'ref: refs/heads/main\n' > proj/.git/HEAD

$ printf '#!/bin/sh\necho building\n' > proj/build.sh

$ head -c 3000000 /dev/zero > proj/build/app.bin

$ head -c 1500 /dev/zero > proj/build/cache/obj.o

$ touch proj/build/empty.log

$ chmod 755 proj/build.sh

$ chmod 666 proj/docs/README.md

$ touch -d '2026-01-10 09:00' proj/docs/Guide.MD

$ touch -d '8 days ago' proj/src/util.h

$ touch -d '36 hours ago' proj/src/main.c
```

- **`proj/{src,docs,…}`** is brace expansion, from the module [[the-command-line]]: one `mkdir` makes five directories.
- **`head -c 3000000 /dev/zero`** writes 3,000,000 zero bytes, a large file; **`1500`** a small one.
- The `touch -d` lines give three files older times, so there is something to search by. GNU `touch` reads **`8 days ago`** and **`36 hours ago`** as well as dates.

With no expression, `find` lists everything:

```console runnable
$ find proj
proj
proj/docs
proj/docs/Guide.MD
proj/docs/README.md
proj/.git
proj/.git/HEAD
proj/src
proj/src/util.h
proj/src/main.c
proj/build
proj/build/empty.log
proj/build/cache
proj/build/cache/obj.o
proj/build/tmp
proj/build/app.bin
proj/build.sh
```

- Every name is printed as a path from the start, **`proj/…`**, beginning with the start itself. Start from `/home/learner/…` and the paths are absolute.
- Hidden names such as **`.git`** are included: `find` has no rule about dots.
- Each directory comes right before what is in it. The order is the order the directory stores its names, not sorted; pipe `find` into `sort` when the order matters.
- With no start, `find` starts from **`.`**, and with no action it does **`-print`**: `find` alone is `find . -print`.

## By name

**`-name PATTERN`** matches the last part of each path, the base name, against a pattern written the way the shell writes them: `*` for any characters, `?` for one, `[…]` for one of a set.

```console runnable
$ find proj -name '*.md'
proj/docs/README.md

$ find proj -iname '*.md'
proj/docs/Guide.MD
proj/docs/README.md

$ find proj -name '*.[ch]'
proj/src/util.h
proj/src/main.c
```

- **`-name`** is exact about case, so `Guide.MD` does not match. **`-iname`** ignores case.
- `find`'s `*` matches a leading dot too, unlike the shell's: `-name '*'` matches `.git`.

**Quote the pattern.** Without quotes, the shell expands it first, in the directory you are in, and `find` gets the result:

```console runnable
$ touch a.txt b.txt

$ find proj -name *.txt
find: paths must precede expression: `b.txt'
find: possible unquoted pattern after predicate `-name'?

$ rm a.txt b.txt
```

The shell turned `*.txt` into `a.txt b.txt`, so `find` saw `-name a.txt b.txt`, and `b.txt` makes no sense there. With one `.txt` file in the directory it is worse: no error, and `find` searches for that one name.

Two tests look at the whole path instead:

```console runnable
$ find proj -path '*/build/*'
proj/build/empty.log
proj/build/cache
proj/build/cache/obj.o
proj/build/tmp
proj/build/app.bin

$ find proj -regex '.*/[a-z]+\.c'
proj/src/main.c
```

- **`-path`** matches the whole path with a shell pattern, in which `*` matches slashes too: everything under any directory named `build`.
- **`-regex`** matches the whole path with a regular expression, which [[text-processing]] covers. It must match all of it, from the start, which is why it begins **`.*/`**.

## By type

**`-type`** tests what kind of file a name is, with one letter:

```console runnable
$ find proj -type d
proj
proj/docs
proj/.git
proj/src
proj/build
proj/build/cache
proj/build/tmp

$ find /usr/bin -type l | wc -l
187
```

| Letter | Type |
|---|---|
| `f` | Regular file |
| `d` | Directory |
| `l` | Symbolic link |
| `b`, `c` | Block and character devices, as in `/dev` |
| `p` | Named pipe |
| `s` | Socket |

`/usr/bin` holds **`187`** symbolic links, the `ls -> gnuls` kind from this module's lesson Links and inodes. **`-type l`** tests the link itself; **`-xtype l`** follows it, and is true only when the link is broken.

## By size

**`-size N`** with a unit after the number tests the size. **`+N`** means more than N, **`-N`** less than N, and a bare **`N`** exactly N:

```console runnable
$ find proj -type f -size +1M
proj/build/app.bin

$ find proj -type f -size +1k -size -2000k
proj/build/cache/obj.o

$ find proj -size 1500c
proj/build/cache/obj.o
```

| Unit | Means |
|---|---|
| `c` | Bytes |
| `k` | Kibibytes, 1024 bytes |
| `M` | Mebibytes, 1024 k |
| `G` | Gibibytes, 1024 M |
| none, or `b` | 512-byte blocks |

**`-type f`** keeps directories out of the answers. Two tests one after the other must both be true: more than 1 k and less than 2000 k leaves **`obj.o`**, 1500 bytes. **`1500c`** is exactly 1500 bytes.

The catch is rounding. `find` rounds each size *up* to a whole number of the unit before it compares:

```console runnable
$ find proj -type f -size -1M
proj/build/empty.log

$ find proj -type f -size -2k
proj/docs/Guide.MD
proj/docs/README.md
proj/.git/HEAD
proj/src/util.h
proj/src/main.c
proj/build/empty.log
proj/build.sh

$ find proj -size 3
proj/build/cache/obj.o
```

- **`-size -1M`** means less than one mebibyte *after rounding up*. Every file with a single byte in it rounds up to 1 M, which is not less than 1, so only the empty **`empty.log`** matches. To mean "under a megabyte", write **`-size -1024k`**, or count in bytes with `c`.
- **`-size -2k`** matches files that round up to 1 k or less, that is up to 1024 bytes. `obj.o`, 1500 bytes, rounds up to 2 k and is left out.
- With no unit, **`3`** means three 512-byte blocks: 1500 bytes rounds up to 3. Always write a unit.

**`-empty`** matches empty files and empty directories:

```console runnable
$ find proj -empty
proj/build/empty.log
proj/build/tmp
```

## By time

Each file has three times, which this module's lesson Listing in depth read with `stat`: modified, accessed, and changed. `find` tests each, in days or minutes:

| Test | Time | Counts in |
|---|---|---|
| `-mtime N`, `-mmin N` | Modified: the contents changed | Days, minutes |
| `-atime N`, `-amin N` | Accessed: the contents were read | Days, minutes |
| `-ctime N`, `-cmin N` | Changed: the contents or the inode changed | Days, minutes |

`util.h` was modified 8 days ago, `main.c` 36 hours ago, `Guide.MD` in January, and the rest a minute ago:

```console runnable
$ find proj -type f -mtime -1
proj/docs/README.md
proj/.git/HEAD
proj/build/empty.log
proj/build/cache/obj.o
proj/build/app.bin
proj/build.sh

$ find proj -type f -mtime 1
proj/src/main.c

$ find proj -type f -mtime +1
proj/docs/Guide.MD
proj/src/util.h

$ find proj -type f -mmin -60
proj/docs/README.md
proj/.git/HEAD
proj/build/empty.log
proj/build/cache/obj.o
proj/build/app.bin
proj/build.sh
```

`find` divides a file's age by 24 hours and throws the fraction away:

- `main.c`'s 36 hours is 1.5 days, which counts as **`1`**. So `-mtime 1` matches it, `-mtime -1` (less than 1, so 0: under 24 hours) does not, and nor does `-mtime +1`.
- **`-mtime +1`** means more than 1 whole day, so 2 days old or more: `util.h` and `Guide.MD`. In general, `-mtime +7` matches files at least 8 full days old.
- **`-mmin -60`** is modified in the last 60 minutes. Minutes are counted the same way.

Two more tests compare with a point in time instead of an age:

```console runnable
$ find proj -type f -newer proj/src/util.h
proj/docs/README.md
proj/.git/HEAD
proj/src/main.c
proj/build/empty.log
proj/build/cache/obj.o
proj/build/app.bin
proj/build.sh

$ find proj -type f -newermt '2026-06-01'
proj/docs/README.md
proj/.git/HEAD
proj/src/util.h
proj/src/main.c
proj/build/empty.log
proj/build/cache/obj.o
proj/build/app.bin
proj/build.sh
```

- **`-newer FILE`** matches what was modified after `FILE` was. A common trick: `touch` a marker file, do some work, then find what changed since the marker.
- **`-newermt DATE`**, *newer than modification time*, takes a date the way `touch -d` does: everything modified after 1 June 2026, so not `Guide.MD`.

## By owner and permissions

```console runnable
$ find proj -user learner -name '*.sh'
proj/build.sh

$ sudo chown 4242:4242 proj/build/app.bin

$ find proj -nouser
proj/build/app.bin

$ find proj -uid 4242
proj/build/app.bin

$ sudo chown learner:learner proj/build/app.bin
```

- **`-user NAME`** and **`-group NAME`** match the owner and group. **`-uid`** and **`-gid`** take the numbers.
- **`chown`** changes a file's owner, which [[users-and-permissions]] covers; giving a file away takes `sudo`. Owner 4242 has no account on this system, so **`-nouser`** matches it. Files like that are left behind when an account is deleted, and **`-nogroup`** finds the same for groups.

**`-perm`** tests the permission bits, and has three forms. A mode is either octal, as `stat -c %a` prints it, or symbolic: **`u`**, **`g`** and **`o`** for the user who owns the file, its group and everyone else, and **`r`**, **`w`** and **`x`** for read, write and run.

```console runnable
$ find proj -type f -perm 666
proj/docs/README.md

$ find proj -type f -perm -u+x
proj/build.sh

$ find proj -type f -perm /o+w
proj/docs/README.md

$ find proj -type f -perm -644 | wc -l
9
```

| Form | Matches when | Example |
|---|---|---|
| `-perm MODE` | The mode is exactly `MODE` | `-perm 666`: `rw-rw-rw-` and nothing else |
| `-perm -MODE` | All of `MODE`'s bits are set, and maybe others | `-perm -u+x`: the owner can run it |
| `-perm /MODE` | Any of `MODE`'s bits is set | `-perm /o+w`: others can write it |

`-perm -644` matches all **`9`** files: each has at least `rw-r--r--`. `-perm /o+w` is the search for files anyone can change, which [[system-security]] runs over the whole system.

## How deep, and which filesystems

```console runnable
$ find proj -maxdepth 1
proj
proj/docs
proj/.git
proj/src
proj/build
proj/build.sh

$ find proj -mindepth 2 -maxdepth 2 -type d
proj/build/cache
proj/build/tmp
```

- **`-maxdepth 1`** goes one level down and no further: `proj` itself is depth 0, what is in it depth 1.
- **`-mindepth 2`** skips the levels above 2. Together they pick one level: the directories two down.
- Put them first in the expression: they are *options* that apply to the whole search, and GNU `find` warns when they come after a test.

**`-xdev`** stays on the filesystem the search started on:

```console runnable
$ find / -name hostname 2>/dev/null
/proc/sys/kernel/hostname
/etc/hostname
/usr/share/bash-completion/completions/hostname
/usr/share/doc/hostname
/usr/bin/hostname

$ find / -xdev -name hostname 2>/dev/null
/etc/hostname
/usr/share/bash-completion/completions/hostname
/usr/share/doc/hostname
/usr/bin/hostname
```

`/proc` is another filesystem, made up by the kernel, as this module's lesson The filesystem hierarchy showed. **`-xdev`** leaves it out, and with it `/sys`, `/dev` and any disk mounted under `/`. It stops `find` going *into* a directory on another filesystem; a single file mounted on its own, as `/etc/hostname` is in this sandbox, is still listed. Searching `/` with `-xdev` is quicker, and does not wander onto network or backup disks. `-mount` is another name for it.

## Combining tests

Tests written one after another must all be true: there is an invisible **`-a`**, *and*, between them. **`-o`** is *or*, and **`!`** or **`-not`** is *not*:

```console runnable
$ find proj -type f ! -name '*.bin' | wc -l
8

$ find proj -name '*.c' -o -name '*.h'
proj/src/util.h
proj/src/main.c

$ find proj -name '*.c' -o -name '*.h' -print
proj/src/util.h

$ find proj \( -name '*.c' -o -name '*.h' \) -print
proj/src/util.h
proj/src/main.c
```

- **`! -name '*.bin'`** is every file but `app.bin`: **`8`** of the 9.
- `-o` works as expected on its own. Add an action, and it breaks: `-a` binds tighter than `-o`, so the third line means `-name '*.c' -o ( -name '*.h' -a -print )`. Only `.h` files reach `-print`, and **`util.h`** is all it prints.
- **`\( … \)`** groups the `-o` first. The parentheses must be separate words, with spaces round them, and escaped with **`\`** or quoted, because the shell treats a bare `(` as its own.

When you mix `-o` with anything else, put parentheses round it.

### Skipping a directory: -prune

```console runnable
$ find proj -type f -not -path '*/.git/*' | wc -l
8

$ find proj -name .git -prune -o -type f -print
proj/docs/Guide.MD
proj/docs/README.md
proj/src/util.h
proj/src/main.c
proj/build/empty.log
proj/build/cache/obj.o
proj/build/app.bin
proj/build.sh
```

- **`-not -path '*/.git/*'`** leaves out everything in `.git`, but `find` still walks through it all, and a `.git` can hold thousands of files.
- **`-prune`** tells `find` not to go into the directory it is looking at. Read the line as two branches: if the name is `.git`, prune it; *or* if it is a file, print it. Pruning is always true and prints nothing, so the `.git` directory itself is not printed either, as long as the second branch has its own `-print`.

## Acting on what it finds

Everything so far used the default action, `-print`. `find` has others.

```console runnable
$ find proj/src -type f -ls
    99074      4 -rw-r--r--   1 learner  learner        19 Oct 20 02:00 proj/src/util.h
    99073      4 -rw-r--r--   1 learner  learner        26 Oct 26 14:00 proj/src/main.c

$ find proj -type f -printf '%s %p\n' | sort -n | tail -3
26 proj/src/main.c
1500 proj/build/cache/obj.o
3000000 proj/build/app.bin

$ find proj -type f -printf '%M %u %TY-%Tm-%Td %f\n' | head -3
-rw-r--r-- learner 2026-01-10 Guide.MD
-rw-rw-rw- learner 2026-10-28 README.md
-rw-r--r-- learner 2026-10-28 HEAD
```

- **`-ls`** prints a line like `ls -dils`: the inode, the size in kibibyte blocks, then `ls -l`'s columns.
- **`-printf FORMAT`** prints what you ask for. **`%s`** is the size in bytes and **`%p`** the path, so sorting by number with **`sort -n`** and keeping the last three lines gives the three largest files. **`%M`** is the mode as `ls` writes it, **`%u`** the owner, **`%f`** the base name, and **`%T`** followed by a letter is a piece of the modification time: **`%TY`**, **`%Tm`** and **`%Td`** are the year, month and day. `printf` adds no newline, so the format ends with **`\n`**.

### Running a command: -exec

**`-exec COMMAND ;`** runs a command for every match, with **`{}`** in place of the path:

```console runnable
$ find proj -name '*.[ch]' -exec wc -l {} \;
1 proj/src/util.h
1 proj/src/main.c

$ find proj -name '*.[ch]' -exec wc -l {} +
 1 proj/src/util.h
 1 proj/src/main.c
 2 total

$ find proj -name '*.[ch]' -exec echo {} +
proj/src/util.h proj/src/main.c
```

- The command runs until **`;`**, which must be escaped, **`\;`**, or the shell takes it as the end of the whole line. Each match runs `wc` once: two runs, and no total.
- Ending with **`{} +`** instead puts as many paths as fit on one command line, the way `echo` shows: one `wc`, so it prints a **`total`**. It is much quicker on many files. `{}` must come last, just before the `+`.
- `find` hands each path to the command as one argument, so names with spaces in them are safe. They are not when you write `wc -l $(find …)`, which splits them at the spaces.

**`-execdir`** runs the command from the directory each match is in, and gives it the name as `./NAME`:

```console runnable
$ find proj -name '*.h' -execdir pwd \;
/home/learner/lab/files-and-directories/finding-files/proj/src

$ find proj -name '*.h' -execdir echo {} \;
./util.h
```

On a tree other users can write to, prefer `-execdir`: no one can swap a directory in the path for a link while the command runs. **`-ok`** works like `-exec`, but asks first, and runs the command for each match only if you answer `y`.

**`-print0`** ends each path with a zero byte instead of a newline, the one byte a file name cannot hold:

```console runnable
$ find proj -name '*.c' -print0 | od -c
0000000   p   r   o   j   /   s   r   c   /   m   a   i   n   .   c  \0
0000020
```

**`od -c`** shows each byte as a character, and the **`\0`** at the end is the zero byte. `xargs -0` reads that format, and turns the paths into arguments for another command; [[text-processing]] covers `xargs`.

**`-quit`** stops at the first match:

```console runnable
$ find / -name hostname -print -quit 2>/dev/null
/proc/sys/kernel/hostname
```

The `-print` comes first, so the match is printed before `find` stops. It is the quick way to ask whether a file exists anywhere at all.

### Deleting: -delete

**`-delete`** deletes each match. It is quick and safe with names of any kind, and it is also the easiest way to lose a tree. Run the search with `-print` first, read the list, then change `-print` to `-delete`:

```console runnable
$ find proj -type f -name '*.log' -print
proj/build/empty.log

$ find proj -type f -name '*.log' -delete

$ find proj -name '*.log'
```

The expression is read left to right, and an action does its work when `find` reaches it. Put `-delete` before the tests, and it runs on every name before any test is tried. On a copy:

```console runnable
$ cp -a proj proj-copy

$ find proj-copy -delete -name '*.log'

$ ls proj-copy
ls: cannot access 'proj-copy': No such file or directory
```

The whole copy is gone, `proj-copy` with it, because `find` deleted each name before it asked whether the name ended in `.log`. Two more rules:

```console runnable
$ find proj -type d -empty -delete

$ find proj -type d -empty

$ find proj -name .git -prune -o -name '*.tmp' -delete
find: The -delete action automatically turns on -depth, but -prune does nothing when -depth is in effect.  If you want to carry on anyway, just explicitly use the -depth option.
```

- **`-delete`** removes a directory only when it is empty, the way `rmdir` does. `build/tmp` was empty, and is gone.
- To delete a directory, `find` must first delete what is in it, so `-delete` turns on **`-depth`**: each directory is visited *after* what is in it. `-prune` cannot stop `find` going into a directory it has already been through, so `find` refuses to combine them. Use `-not -path` to skip a directory while deleting.

## Searching the whole system

Starting from `/` or `/etc` as `learner`, `find` meets directories it may not read:

```console runnable
$ find /etc -name passwd
/etc/passwd
/etc/pam.d/passwd
find: ‘/etc/ssl/private’: Permission denied

$ echo $?
1

$ find /etc -name passwd 2>/dev/null
/etc/passwd
/etc/pam.d/passwd

$ sudo find /etc -name passwd
/etc/passwd
/etc/pam.d/passwd
```

- `find` reports each directory it cannot read on its standard error, and goes on with the rest. Its exit status is **`1`** whenever something went wrong, even when it found what you asked for.
- **`2>/dev/null`** throws standard error away, which hides the noise but not the gaps: `/etc/ssl/private` was still not searched, and the exit status is still 1.
- **`sudo find`** runs as root, which can read everything, so the search is complete.

`/etc/pam.d/passwd` holds the login rules for the `passwd` command, which [[system-security]] reads.

```console runnable
$ find /usr/bin -type f -printf '%s %p\n' | sort -n | tail -3
7503184 /usr/bin/python3.14
9240738 /usr/bin/pebble
25543480 /usr/bin/shellcheck
```

The three largest programs on this system, by the same `-printf` and `sort -n` as before. Yours depend on what is installed.

```quiz
id: find-size-round
question: "proj holds notes.txt, 300 bytes, and empty.log, 0 bytes. What does  find proj -type f -size -1M  print?"
options:
  - text: "Only proj/empty.log"
    correct: true
  - "Both files"
  - "Nothing"
  - "Only proj/notes.txt"
explanation: "find rounds each size up to whole mebibytes before it compares. 300 bytes rounds up to 1 M, which is not less than 1 M, so only the empty file matches. -size -1024k or a size in bytes, with c, means what was meant."
```

```quiz
id: find-or-print
question: "What does  find . -name '*.jpg' -o -name '*.png' -print  print?"
options:
  - text: "Only the .png files: the -print belongs to the second test"
    correct: true
  - "Every .jpg and .png file"
  - "Only the .jpg files"
  - "Every file, because -o matches everything"
explanation: "Tests side by side are joined by an invisible -a, which binds tighter than -o, so the expression is  -name '*.jpg' -o ( -name '*.png' -a -print ) . Write  \\( -name '*.jpg' -o -name '*.png' \\) -print  instead."
```

```quiz
id: find-mtime-days
question: "A file was last modified 30 hours ago. Which of these tests match it?"
options:
  - text: "-mtime 1, and -mmin +1000"
    correct: true
  - "-mtime -1"
  - "-mtime +1"
  - "-mtime 2"
explanation: "find divides the age by 24 hours and drops the fraction: 30 hours is 1.25 days, which counts as 1. -mtime -1 needs 0, under 24 hours, and -mtime +1 needs 2 or more. 30 hours is 1800 minutes, more than 1000."
```

```mistakes
- **An unquoted pattern.** `find . -name *.txt` lets the shell expand the `*` first. Quote it: `-name '*.txt'`.
- **`-size -1M` for "under a megabyte".** Sizes round up to the unit, so it matches only empty files. Use `-size -1024k`, or bytes with `c`.
- **A size with no unit.** `-size 10` is ten 512-byte blocks.
- **`-mtime +1` for "older than a day".** It means 2 days or more. The fraction of a day is thrown away.
- **`-o` with an action and no parentheses.** The action belongs to the last test only. Group with `\( … \)`.
- **`-delete` before the tests.** It deletes every name it meets. Put it last, and run the search with `-print` first.
- **`-delete` without `-type f`.** It also deletes empty directories that match.
- **Reading `2>/dev/null` as success.** The directories `find` could not read are still unsearched. Use `sudo find` for a complete search.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/files-and-directories/finding-files`.

```task
id: find-clean
title: Clear out an old cache
goal: |
  `~/lab/files-and-directories/finding-files/cache` has grown. Delete every file under it, at any depth, whose name ends in `.tmp` and that was modified more than seven days ago. Leave everything else, directories included.
setup: |
  mkdir -p /home/learner/lab/files-and-directories/finding-files
  cd /home/learner/lab/files-and-directories/finding-files && rm -rf cache && mkdir -p cache/thumbs cache/web/old.tmp && printf 'x\n' > cache/a.tmp && printf 'x\n' > 'cache/report 1.tmp' && printf 'x\n' > cache/thumbs/t1.tmp && printf 'x\n' > cache/web/page.tmp && printf 'x\n' > cache/keep.txt && printf 'x\n' > cache/thumbs/index.db && printf 'x\n' > cache/web/new.tmp
  cd /home/learner/lab/files-and-directories/finding-files && touch -d '10 days ago' cache/a.tmp 'cache/report 1.tmp' cache/thumbs/t1.tmp cache/web/page.tmp cache/keep.txt cache/thumbs/index.db cache/web/old.tmp && touch -d '2 days ago' cache/web/new.tmp
hints:
  - '`find cache -name ''*.tmp''` lists every `.tmp` name, and one of them is a directory.'
  - '`-mtime +7` matches what was modified at least eight whole days ago; `-type f` keeps directories out.'
  - 'Run the search with `-print` first, then change it to `-delete`, last.'
checks:
  - name: the old .tmp files are gone
    run: cd /home/learner/lab/files-and-directories/finding-files/cache && for f in a.tmp 'report 1.tmp' thumbs/t1.tmp web/page.tmp; do if [ -e "$f" ]; then echo "$f is still there"; fi; done; echo checked
    expect: checked
  - name: everything else is still there
    run: cd /home/learner/lab/files-and-directories/finding-files/cache && find . | LC_ALL=C sort
    expect: |
      .
      ./keep.txt
      ./thumbs
      ./thumbs/index.db
      ./web
      ./web/new.tmp
      ./web/old.tmp
solution: |
  cd ~/lab/files-and-directories/finding-files
  find cache -type f -name '*.tmp' -mtime +7 -print
  find cache -type f -name '*.tmp' -mtime +7 -delete
  find cache
```

```task
id: find-collect
title: Gather the photos
goal: |
  `~/lab/files-and-directories/finding-files/camera` holds a directory for each month, and photos among other files. Copy every file under it whose name ends in `.jpg`, in capitals or not, into `~/lab/files-and-directories/finding-files/album`, which is there already. Put them in `album` itself, not in directories inside it, and leave `camera` as it is.
setup: |
  mkdir -p /home/learner/lab/files-and-directories/finding-files
  cd /home/learner/lab/files-and-directories/finding-files && rm -rf camera album && mkdir -p camera/2025-07 camera/2025-08 camera/2025-09/raw album && printf 'photo 1\n' > camera/2025-07/IMG_0001.jpg && printf 'photo 2\n' > camera/2025-07/IMG_0002.JPG && printf 'beach\n' > 'camera/2025-08/beach day.jpg' && printf 'video\n' > camera/2025-08/clip.mp4 && printf 'notes\n' > camera/2025-08/notes.txt && printf 'photo 100\n' > camera/2025-09/raw/IMG_0100.jpg
hints:
  - '`-iname` matches a pattern in any case.'
  - '`-exec cp {} album/ \;` copies each match; `-exec cp -t album {} +` copies them all with one `cp`.'
  - 'One of the names has a space in it, which `-exec` handles and `cp $(find …)` does not.'
checks:
  - name: album holds the four photos
    run: LC_ALL=C ls -A /home/learner/lab/files-and-directories/finding-files/album
    expect: |
      IMG_0001.jpg
      IMG_0002.JPG
      IMG_0100.jpg
      beach day.jpg
  - name: they are copies, and camera still has its six files
    run: cd /home/learner/lab/files-and-directories/finding-files && cmp album/IMG_0002.JPG camera/2025-07/IMG_0002.JPG && cmp 'album/beach day.jpg' 'camera/2025-08/beach day.jpg' && find camera -type f | wc -l
    expect: "6"
solution: |
  cd ~/lab/files-and-directories/finding-files
  find camera -type f -iname '*.jpg' -print
  find camera -type f -iname '*.jpg' -exec cp -t album {} +
  ls album
```

```task
id: find-writable
title: List the files anyone can change
goal: |
  Some files under `~/lab/files-and-directories/finding-files/shared` can be written by anyone: their mode lets others write. Write the path of each such file into `~/lab/files-and-directories/finding-files/world-writable.txt`, one per line, as `find` prints them when you start from `~/lab/files-and-directories/finding-files` (`shared/…`). Directories do not count. Leave every mode as it is.
setup: |
  mkdir -p /home/learner/lab/files-and-directories/finding-files
  cd /home/learner/lab/files-and-directories/finding-files && rm -rf shared world-writable.txt && mkdir -p shared/team shared/drop shared/scripts && printf 'plan\n' > shared/plan.txt && printf 'budget\n' > shared/budget.ods && printf 'roster\n' > shared/team/roster.csv && printf 'notes\n' > shared/team/notes.md && printf 'upload\n' > shared/drop/upload.bin && printf '#!/bin/sh\n' > shared/scripts/run.sh && printf '#!/bin/sh\n' > shared/scripts/check.sh
  cd /home/learner/lab/files-and-directories/finding-files/shared && chmod 644 plan.txt && chmod 666 budget.ods && chmod 664 team/roster.csv && chmod 646 team/notes.md && chmod 662 drop/upload.bin && chmod 777 scripts/run.sh drop && chmod 755 scripts/check.sh
hints:
  - '`ls -l` on each directory shows the modes; the last three letters are what others may do.'
  - '`-perm /o+w` matches when others have write permission, whatever the other bits are.'
  - '`> world-writable.txt` after the `find` puts its output in the file.'
checks:
  - name: world-writable.txt lists the four files
    run: cd /home/learner/lab/files-and-directories/finding-files && test -f world-writable.txt && sed -e "s|^$PWD/||" -e 's|^\./||' world-writable.txt | LC_ALL=C sort
    expect: |
      shared/budget.ods
      shared/drop/upload.bin
      shared/scripts/run.sh
      shared/team/notes.md
  - name: the modes are as they were
    run: cd /home/learner/lab/files-and-directories/finding-files && test -s world-writable.txt && cd shared && stat -c '%a %n' budget.ods team/notes.md drop/upload.bin scripts/run.sh drop plan.txt
    expect: |
      666 budget.ods
      646 team/notes.md
      662 drop/upload.bin
      777 scripts/run.sh
      777 drop
      644 plan.txt
solution: |
  cd ~/lab/files-and-directories/finding-files
  find shared -type f -perm /o+w
  find shared -type f -perm /o+w > world-writable.txt
  cat world-writable.txt
```
