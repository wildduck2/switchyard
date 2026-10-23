---
id: robust-machine-output
title: "Robust machine-readable output"
summary: "A repository whose filenames contain a space, an apostrophe, an accented letter and a newline, and every Git command that reports on it. This lesson reads the human output and shows what the C-style quoting does to a value you were about to use, then switches to `-z` everywhere: `git ls-files -z`, `git status --porcelain=v2 -z`, `git diff --name-status -z` and `git for-each-ref --format`, decoding each record field by field and counting them correctly."
minutes: 115
objectives:
  - "Recognise C-style quoted paths in Git's human output and explain why the quoted string is not the filename"
  - "Explain what `core.quotePath` does and does not control"
  - "Read NUL-separated output with `xargs -0`, and count records with `tr -dc` rather than `wc -l`"
  - "Decode a `git status --porcelain=v2` record field by field, including the rename form"
  - "Parse a `--porcelain=v2 -z` stream where one record can hold two paths"
  - "Explain why the `-z` rename field order differs between `git status` and `git diff --name-status`"
  - "Use `git for-each-ref --format` with `%00` or `--shell`, and say why refnames are the easy case"
sources:
  - title: "git-status(1)"
    url: https://git-scm.com/docs/git-status
  - title: "git-ls-files(1)"
    url: https://git-scm.com/docs/git-ls-files
  - title: "git-for-each-ref(1)"
    url: https://git-scm.com/docs/git-for-each-ref
resources:
  - title: "git-config(1), core.quotePath"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-corequotePath
    kind: reference
    note: "The variable that decides whether non-ASCII bytes come back as octal escapes."
  - title: "git-check-ref-format(1)"
    url: https://git-scm.com/docs/git-check-ref-format
    kind: reference
    note: "The rules that keep refnames free of the characters that make pathnames hard."
---

## Names that fight back

```console runnable
$ ls
walk.py
yard

$ cd yard; ls -1
README.md
a new file.txt
notes
two
lines.txt

$ git log --oneline
b5ba41e a second day
b260eda the awkward names
c526e64 a readme

$ git ls-files
README.md
notes/coffee.txt
notes/day one.txt
notes/it's mine.txt
"two\nlines.txt"

$ git status --short
R  "notes/caff\303\250.txt" -> notes/coffee.txt
 D "notes/it's mine.txt"
 M "two\nlines.txt"
?? "a new file.txt"
```

Four awkward names, each a different kind of awkward. `notes/day one.txt` has a space. `notes/it's mine.txt` has an apostrophe. `notes/caffè.txt` has a byte above 127. And one file is called `two`, newline, `lines.txt` — a perfectly legal filename on Linux, as `ls -1` demonstrates by printing it across two lines with no indication that it is one entry.

The working tree has one of each kind of change on top: a staged rename, a deletion, a modification and an untracked file. Everything from here is about reading that state from a script without the names lying to you.

`git ls-files` and `git status --short` both print something close to those names, but look carefully: `"two\nlines.txt"` is in double quotes, with a two-character backslash-n where the newline is, and `"notes/caff\303\250.txt"` has its two UTF-8 bytes written as octal escapes. Neither string is the name of a file.

## What the quoting is for

```console runnable
$ git -c core.quotePath=false status --short
R  notes/caffè.txt -> notes/coffee.txt
 D "notes/it's mine.txt"
 M "two\nlines.txt"
?? "a new file.txt"

$ git -c core.quotePath=false ls-files
README.md
notes/coffee.txt
notes/day one.txt
notes/it's mine.txt
"two\nlines.txt"

$ N=$(git ls-files | tail -1); print "the last name is $N"
the last name is "two
lines.txt"

$ ls $N
ls: cannot access '"two\nlines.txt"': No such file or directory

$ git ls-files | wc -l
5
```

This is Git being careful, not Git being unhelpful. Its line-based output would be ambiguous if a filename could contain a newline, so any path with "unusual" characters comes back as a C string literal: double quotes around it, backslash escapes inside. The output stays one record per line, and the price is that the record is now an encoding of the name rather than the name.

`core.quotePath` controls part of that, and only part. Setting it to `false` prints the accented name as the UTF-8 it is — useful when a human is reading, and it is exactly what you want in a terminal — but the newline filename is still quoted, because that quoting is not about non-ASCII bytes, it is about the format staying parseable. Turning off `quotePath` makes the output nicer; it does not make it safe. This is one of the few configuration variables that changes what a command prints rather than what it does, which [[configuration-and-credentials]] calls out as a category to be careful with in scripts.

Then the trap itself: take the last line of `git ls-files`, put it in a variable, and try to use it. The shell dutifully passes the eight characters `"two\nlines.txt"` — with the quotes and the literal backslash — to `ls`, which says there is no such file. There is not. The file is called something else.

And notice what `wc -l` says: five, which is correct, because the quoting kept the newline inside one line. The line count survives; the values do not. That is the worst kind of bug, the one where the sanity check passes.

## The separator that cannot appear in a name

```console runnable
$ git ls-files -z | tr "\0" "@"; print
README.md@notes/coffee.txt@notes/day one.txt@notes/it's mine.txt@two
lines.txt@

$ git ls-files -z | xargs -0 -n1 printf "[%s]\n"
[README.md]
[notes/coffee.txt]
[notes/day one.txt]
[notes/it's mine.txt]
[two
lines.txt]

$ git ls-files -z | tr -dc "\0" | wc -c
5

$ for f in $(git ls-files); do printf "[%s]\n" "$f"; done
[README.md]
[notes/coffee.txt]
[notes/day]
[one.txt]
[notes/it's]
[mine.txt]
["two\nlines.txt"]
```

Every one of these commands takes `-z`, and `-z` changes two things at once: records are terminated by a NUL byte instead of a newline, and pathnames are printed exactly as they are, with no quoting at all. That is safe for one specific reason — a NUL is the one byte a Unix filename cannot contain, because it is what terminates the name in the kernel's own representation.

Piping NUL-separated output through `tr "\0" "@"` is only so you can see it here; `@` marks every record boundary, and the newline inside the fourth name is visibly inside a record rather than between two.

To actually consume it, `xargs -0` splits on NUL and hands each name to a command as one argument, newline and all. The output shows `[two` and `lines.txt]` on separate lines because the name really does contain a newline — the brackets prove it is one argument.

To count records, count the separators: `tr -dc "\0" | wc -c` deletes everything that is not a NUL and counts what is left. Five files, five NULs. Do not reach for `wc -l` on a `-z` stream; there are no lines in it, and a filename containing a newline would be counted twice.

Last, the classic. `for f in $(git ls-files)` splits the command's output on whitespace, so two files with spaces in their names become four words, and the quoted one arrives with its quotes attached — seven iterations for five files, none of which can be opened. Word splitting is not Git's fault and no Git option can fix it; the fix is to stop putting filenames through the shell's splitting rules.

## Porcelain v2, field by field

```console runnable
$ git status --porcelain=v2 --branch
# branch.oid b5ba41e5c06f84efcd7e493e9f93cb115d1423e9
# branch.head main
2 R. N... 100644 100644 100644 ff36468248af706561c14e34923520d680ea75c5 ff36468248af706561c14e34923520d680ea75c5 R100 notes/coffee.txt	"notes/caff\303\250.txt"
1 .D N... 100644 100644 000000 62d0df75ef897c2ee40f16509442e635581c7fa5 62d0df75ef897c2ee40f16509442e635581c7fa5 notes/it's mine.txt
1 .M N... 100644 100644 100644 067030b72d37dff867333c4c656df7e0d70bf469 067030b72d37dff867333c4c656df7e0d70bf469 "two\nlines.txt"
? a new file.txt

$ git status -z | tr "\0" "@"; print
R  notes/coffee.txt@notes/caffè.txt@ D notes/it's mine.txt@ M two
lines.txt@?? a new file.txt@
```

`--porcelain=v2` is the format to parse when you want more than names. With `--branch` it starts with header lines — `# branch.oid` and `# branch.head` here, plus `# branch.upstream` and `# branch.ab` when the branch has an upstream to compare against.

Then one record per changed entry, and every field is positional. Take the deletion:

`1 .D N... 100644 100644 000000 62d0df75... 62d0df75... notes/it's mine.txt`

The leading `1` says this is an ordinary changed entry. `.D` is the two-letter status, staged state first: nothing staged, deleted in the working tree. `N...` is the submodule field, and `N` means this is not a submodule. Then three octal file modes — in `HEAD`, in the index, in the working tree — and the working tree one is `000000` because the file is gone. Then two object ids, in `HEAD` and in the index, identical here because nothing was staged. Then the path, which is the last field and the only one allowed to contain spaces.

The rename record starts with `2` and carries two extra things: `R100`, a change letter and a similarity score, and a second path. Its leading `R.` says renamed in the index with nothing unstaged on top.

Below that, `git status -z` — which is porcelain **v1** with NUL separators, since `-z` implies v1 when you do not ask for v2 — shows the other half of what `-z` changes. The `->` between the rename's two paths is gone, and the two paths have swapped places: the new name comes first, then the original. The manual states that reversal explicitly, and it is the kind of detail that only shows up in production, on the one repository where somebody renamed a file.

## Four records, five NULs

```console runnable
$ git status --porcelain=v2 -z | tr "\0" "@"; print
2 R. N... 100644 100644 100644 ff36468248af706561c14e34923520d680ea75c5 ff36468248af706561c14e34923520d680ea75c5 R100 notes/coffee.txt@notes/caffè.txt@1 .D N... 100644 100644 000000 62d0df75ef897c2ee40f16509442e635581c7fa5 62d0df75ef897c2ee40f16509442e635581c7fa5 notes/it's mine.txt@1 .M N... 100644 100644 100644 067030b72d37dff867333c4c656df7e0d70bf469 067030b72d37dff867333c4c656df7e0d70bf469 two
lines.txt@? a new file.txt@

$ git status --porcelain=v2 -z | tr -dc "\0" | wc -c
5

$ cat ../walk.py
import sys
chunks = sys.stdin.buffer.read().split(b"\0")
i = 0
while i < len(chunks) and chunks[i]:
    rec = chunks[i]
    i += 1
    kind = rec[:1].decode()
    orig = None
    if kind == "1":
        path = rec.split(b" ", 8)[8]
    elif kind == "2":
        path = rec.split(b" ", 9)[9]
        orig = chunks[i]
        i += 1
    else:
        path = rec.split(b" ", 1)[1]
    print(kind, path, orig)

$ git status --porcelain=v2 -z | python3 ../walk.py
2 b'notes/coffee.txt' b'notes/caff\xc3\xa8.txt'
1 b"notes/it's mine.txt" None
1 b'two\nlines.txt' None
? b'a new file.txt' None
```

Here is where counting separators stops working. The `-z` v2 stream has five NULs but only four entries, because the rename record is `2 ... <path>` NUL `<origPath>` NUL — one record, two NUL-terminated fields. A parser that treats every NUL as a record boundary will read the original path as if it were a whole new record, fail to find a status letter at the front of it, and either crash or silently skip.

So the rule for v2 is: split on NUL, then walk the pieces, and when a piece starts with `2 `, consume the next piece as that record's original path. That is what the little reader does. Its field arithmetic is the manual's record layout, counted: a `1` record is eight space-separated fields and then the path, so `split(b" ", 8)` leaves the path intact in the ninth slot even when the path contains spaces; a `2` record has nine, because of the score; and `?` and `!` records have one.

The output is the four entries with their real names, and the bytes are visible rather than guessed at — `b'two\nlines.txt'` with a real newline in it, and `b'notes/caff\xc3\xa8.txt'` as the two UTF-8 bytes they always were. This is the point at which a shell pipeline stops being the right tool. A language that can hold a NUL byte in a string takes nine lines; a shell that cannot takes a great deal longer and is usually still wrong.

## The same information, two field orders

```console runnable
$ git diff --name-status
D	notes/it's mine.txt
M	"two\nlines.txt"

$ git diff --name-status -z | tr "\0" "@"; print
D@notes/it's mine.txt@M@two
lines.txt@

$ git diff --cached --name-status
R100	"notes/caff\303\250.txt"	notes/coffee.txt

$ git diff --cached --name-status -z | tr "\0" "@"; print
R100@notes/caffè.txt@notes/coffee.txt@
```

`git diff --name-status` has the same two modes and the same trap, with one extra wrinkle worth memorising.

Without `-z`, the fields are tab-separated and the paths are quoted; with `-z`, they are NUL-separated and raw. Both the status letter and the path are their own fields in the `-z` form, so a rename is three fields: `R100`, then a path, then another path.

And the order is **not** the order `git status -z` uses. Here it is `R100` NUL `<old>` NUL `<new>` — original first, the same order the human output prints it in. In `git status`'s `-z` output the rename is new first, old second. Two commands, two orders, both documented, neither guessable. If you are writing something that reads both, write the field order down next to the code.

Note also that the staged rename only appears under `--cached`: `git diff` with no arguments compares the working tree to the index, where the rename has already happened and nothing is left to say about it. That split is the same one [[everyday-git]] draws between the index and the tree, and it decides which of these commands can see which change.

## Refs are the easy case

```console runnable
$ git for-each-ref --format="%(refname) %(objecttype)"
refs/heads/main commit
refs/tags/v1 tag

$ git for-each-ref -z --format="%(refname)" 2>&1 | head -2
error: unknown switch `z'
usage: git for-each-ref [--count=<count>] [--shell|--perl|--python|--tcl]

$ git for-each-ref --format="%(refname)%00" | tr "\0" "@"
refs/heads/main@
refs/tags/v1@

$ git for-each-ref --shell --format="ref=%(refname) type=%(objecttype)"
ref='refs/heads/main' type='commit'
ref='refs/tags/v1' type='tag'

$ git check-ref-format --branch "a b"
fatal: 'a b' is not a valid branch name
```

After all of that, refs are a relief. `git for-each-ref --format=...` gives you exactly the fields you ask for, and refnames cannot contain a space, a newline, a tilde, a caret, a colon or a control character — `git check-ref-format` refuses `a b` as a branch name for that reason. Line-based parsing of refnames is safe in a way that line-based parsing of pathnames never is.

It still pays to be deliberate. `for-each-ref` has no `-z` — asking for one gets `error: unknown switch`. What it has instead is better: the format string takes `%00`, a literal NUL you can place wherever you want a separator, and `--shell`, which quotes every value the way the shell would need it quoted, so the output can be evaluated directly. Both are worth preferring over hand-assembled separators, because the day a value does contain something surprising — a tag message, an author name, a commit subject, none of which have refname rules — the format has already handled it.

One detail if you use `%00`: `for-each-ref` still ends each entry with a newline, so the stream is `<ref>` NUL newline, not a pure NUL-separated list. The same is true of any `%00` you put in a format; it adds a separator, it does not replace the line ending. [[refs-and-storage]] has the full refname grammar if you want to know exactly what else is forbidden.

## What the manual says

```console runnable
$ MANWIDTH=78 git help status 2>/dev/null | col -bx | sed -n "/^       -z$/,+3p"
       -z
           Terminate entries with NUL, instead of LF. This implies the
           --porcelain=v1 output format if no other format is given.


$ MANWIDTH=78 git help status 2>/dev/null | col -bx | sed -n "/^       The fields (including the ->)/,+6p"
       The fields (including the ->) are separated from each other by a
       single space. If a filename contains whitespace or other nonprintable
       characters, that field will be quoted in the manner of a C string
       literal: surrounded by ASCII double quote (34) characters, and with
       interior special characters backslash-escaped.

       There are three different types of states that are shown using this

$ MANWIDTH=78 git help status 2>/dev/null | col -bx | sed -n "/^       There is also an alternate -z format/,+9p"
       There is also an alternate -z format recommended for machine parsing.
       In that format, the status field is the same, but some other things
       change. First, the -> is omitted from rename entries and the field
       order is reversed (e.g from -> to becomes to from). Second, a NUL
       (ASCII 0) follows each filename, replacing space as a field separator
       and the terminating newline (but a space still separates the status
       field from the first filename). Third, filenames containing special
       characters are not specially formatted; no quoting or
       backslash-escaping is performed.


$ MANWIDTH=78 git help status 2>/dev/null | col -bx | sed -n "/^           Ordinary changed entries have the following format/,+6p"
           Ordinary changed entries have the following format:

               1 <XY> <sub> <mH> <mI> <mW> <hH> <hI> <path>

           Renamed or copied entries have the following format:

               2 <XY> <sub> <mH> <mI> <mW> <hH> <hI> <X><score> <path><sep><origPath>

$ MANWIDTH=78 git help status 2>/dev/null | col -bx | sed -n "/^       Pathname Format Notes and -z/,+9p"
       Pathname Format Notes and -z

           When the -z option is given, pathnames are printed as is and
           without any quoting and lines are terminated with a NUL (ASCII
           0x00) byte.

           Without the -z option, pathnames with "unusual" characters are
           quoted as explained for the configuration variable core.quotePath
           (see git-config(1)).
```

Five passages, and together they are the whole specification.

`-z` terminates entries with NUL instead of LF, and implies `--porcelain=v1` if no other format is given — which is why `git status -z` is v1 and not v2, a surprise exactly once.

The quoting rule for the short format: if a filename contains whitespace or other nonprintable characters, that field will be quoted in the manner of a C string literal, surrounded by double quotes and with interior special characters backslash-escaped. "In the manner of a C string literal" is the part to take seriously — undoing it means implementing C escape sequences, including the octal ones, which is a second reason to use `-z` instead.

The alternate `-z` format, in three numbered changes: the `->` is omitted and the field order is reversed; a NUL follows each filename, replacing both the space separator and the terminating newline, though a space still separates the status field from the first filename; and filenames containing special characters are not specially formatted, with no quoting or backslash-escaping performed.

The v2 record layouts, which are what the reader in this lesson counts fields against. And the note at the end of the v2 section, which says the same thing one more time: with `-z`, pathnames are printed as is and without any quoting; without it, unusual characters are quoted as explained for `core.quotePath`.

One more line from the v2 section worth carrying away, a few paragraphs above those layouts: tracked entries are printed in an undefined order, and parsers should allow for a mixture of the line types in any order. Do not assume the renames come first, or that untracked files come last. Read the leading character of each record and dispatch on it — which, conveniently, is also the only way to know how many NULs the record is going to use.

The next lesson stays with scripts but moves from output to input: validating a revision somebody handed you, keeping paths and options apart with `--`, and telling an expected non-zero exit status from a failure.

```task
id: rmo-count-them-properly
title: Count the files four ways and see which ones are right
goal: |
  `~/lab/debugging-and-automation/names` holds `yard`, a repository whose tracked filenames include a space, an apostrophe, an accented letter and a newline.

  Count and inspect the tracked files without ever assuming a filename is one line and one word. Write four files in the lab directory:

  - `count.txt`: how many files are tracked, counted from a NUL-separated listing by counting its separators;
  - `split.txt`: how many whitespace-separated words the plain listing produces — the number of iterations a `for` loop over it would do;
  - `quoted.txt`: how many lines of the plain listing are C-quoted, that is, begin with a double quote;
  - `odd.txt`: the one tracked path that contains a newline, with every newline in it replaced by `@`.
hints:
  - '`tr -dc` deletes every character that is not in the set it is given, so counting what is left counts the separators.'
  - '`wc -w` counts whitespace-separated words, which is exactly what the shell would split the output into.'
  - 'For the last one, swap the dangerous byte out before you change the separator: turn newlines into `@`, then turn the NULs into newlines, and the file you want is the line that now has an `@` in it.'
  - 'Do all of this from inside the repository; the paths are relative to its root.'
checks:
  - name: Five files, counted by their separators
    run: "cd /home/learner/lab/debugging-and-automation/names && cat count.txt"
    expect: "5"
  - name: And seven words, which is why a for loop over them fails
    run: "cd /home/learner/lab/debugging-and-automation/names && cat split.txt"
    expect: "7"
  - name: Only one name is quoted
    run: "cd /home/learner/lab/debugging-and-automation/names && cat quoted.txt"
    expect: "1"
  - name: And it is the one with a newline in it
    run: "cd /home/learner/lab/debugging-and-automation/names && cat odd.txt"
    expect: "two@lines.txt"
setup: |
  AWKWARD_DIR=/home/learner/lab/debugging-and-automation/names
  @include shared/awkward-start.sh
solution: |
  cd ~/lab/debugging-and-automation/names/yard
  git ls-files -z | tr -dc "\0" | wc -c > ../count.txt
  git ls-files | wc -w > ../split.txt
  git ls-files | grep '^"' | wc -l > ../quoted.txt
  git ls-files -z | tr "\n" "@" | tr "\0" "\n" | grep "@" > ../odd.txt
```

```task
id: rmo-read-the-records
title: Take a porcelain v2 report apart
goal: |
  `~/lab/debugging-and-automation/records` holds the same repository, with a staged rename, a deleted file, a modified file and an untracked one.

  Read the state with `--porcelain=v2` and answer four questions about the report itself. Write four files in the lab directory:

  - `entries.txt`: how many changed entries the report has;
  - `nuls.txt`: how many NUL bytes the same report has when you ask for it with `-z`;
  - `kinds.txt`: the first character of each record, in the order they are printed, all on one line;
  - `modes.txt`: the three file modes of the ordinary record whose status is `.D`, in the order the format prints them, on one line.
hints:
  - 'Without `-z` the format is one line per entry, because awkward paths are quoted — so a line count is the entry count.'
  - 'With `-z` the rename record carries a second path in its own NUL-terminated field, which is why the two numbers differ.'
  - '`cut -c1` takes the first character of each line, and `xargs` puts them on one line.'
  - 'The fields of an ordinary record are the leading `1`, the two-letter status, the submodule field, then the three modes — `cut -d" "` can take a range of fields.'
checks:
  - name: Four entries changed
    run: "cd /home/learner/lab/debugging-and-automation/records && cat entries.txt"
    expect: "4"
  - name: But five NULs, because the rename carries two paths
    run: "cd /home/learner/lab/debugging-and-automation/records && cat nuls.txt"
    expect: "5"
  - name: A rename, two ordinary changes and an untracked file
    run: "cd /home/learner/lab/debugging-and-automation/records && cat kinds.txt"
    expect: "2 1 1 ?"
  - name: The deleted file is gone from the working tree only
    run: "cd /home/learner/lab/debugging-and-automation/records && cat modes.txt"
    expect: "100644 100644 000000"
setup: |
  AWKWARD_DIR=/home/learner/lab/debugging-and-automation/records
  @include shared/awkward-start.sh
solution: |
  cd ~/lab/debugging-and-automation/records/yard
  git status --porcelain=v2 | wc -l > ../entries.txt
  git status --porcelain=v2 -z | tr -dc "\0" | wc -c > ../nuls.txt
  git status --porcelain=v2 | cut -c1 | xargs > ../kinds.txt
  git status --porcelain=v2 | grep "^1 .D" | cut -d" " -f4,5,6 > ../modes.txt
```

```task
id: rmo-the-two-orders
title: Pin down which way round a rename is printed
goal: |
  `~/lab/debugging-and-automation/pairs` holds the same repository, with its staged rename.

  The `-z` forms of `git status` and `git diff --name-status` both report that rename, and they do not put the two paths in the same order. Record both, as well as the shape of the records. Write four files in the lab directory:

  - `sz.txt`: the whole first rename record from `git status -z` — the status field and both paths — on one line, with the NULs turned into spaces;
  - `dz.txt`: the same for the staged rename as `git diff --name-status -z` prints it, on one line;
  - `fields.txt`: how many NUL-terminated fields the whole `git diff --cached --name-status -z` output has;
  - `tabs.txt`: how many tab characters the same diff prints without `-z`.
hints:
  - '`head -z -n 2` takes the first two NUL-terminated records of a stream, the way `head -n 2` takes the first two lines.'
  - 'Turning the NULs into spaces and running the result through `xargs` collapses the separators into single spaces for you.'
  - 'Count NULs and tabs the same way: delete everything else with `tr -dc` and count the characters that are left.'
  - 'The staged rename is only visible to `git diff` with `--cached`.'
checks:
  - name: Status puts the new name first
    run: "cd /home/learner/lab/debugging-and-automation/pairs && cat sz.txt"
    expect: "R notes/coffee.txt notes/caffè.txt"
  - name: And diff puts the old name first
    run: "cd /home/learner/lab/debugging-and-automation/pairs && cat dz.txt"
    expect: "R100 notes/caffè.txt notes/coffee.txt"
  - name: A rename is three fields
    run: "cd /home/learner/lab/debugging-and-automation/pairs && cat fields.txt"
    expect: "3"
  - name: Which are tab-separated when you do not ask for NULs
    run: "cd /home/learner/lab/debugging-and-automation/pairs && cat tabs.txt"
    expect: "2"
setup: |
  AWKWARD_DIR=/home/learner/lab/debugging-and-automation/pairs
  @include shared/awkward-start.sh
solution: |
  cd ~/lab/debugging-and-automation/pairs/yard
  git status -z | head -z -n 2 | tr "\0" " " | xargs > ../sz.txt
  git diff --cached --name-status -z | tr "\0" " " | xargs > ../dz.txt
  git diff --cached --name-status -z | tr -dc "\0" | wc -c > ../fields.txt
  git diff --cached --name-status | tr -dc "\t" | wc -c > ../tabs.txt
```

```task
id: rmo-refs-are-easier
title: Ask for refs in a form you can trust
goal: |
  `~/lab/debugging-and-automation/safe` holds the same repository, with one branch and one tag.

  Refnames cannot contain the characters that make pathnames hard, and `git for-each-ref` can hand them to you already quoted. Write four files in the lab directory:

  - `shellform.txt`: the first line of a `for-each-ref` listing that formats each ref as `ref=` followed by the refname, in a form the shell can evaluate;
  - `nulform.txt`: a listing of just the refnames with a NUL after each one, with the NULs turned into `@`, all on one line;
  - `noz.txt`: the first line Git prints when you ask `for-each-ref` for a `-z` option;
  - `badname.txt`: what `git check-ref-format --branch` says about the name `a b`.
hints:
  - '`--shell` quotes every value the way the shell would need it quoted.'
  - 'A format string can contain `%00`, which is a literal NUL byte; `xargs` will tidy the result onto one line.'
  - 'Both of the last two write to standard error, so redirect before taking the first line.'
  - 'There is no `-z` for this command, which is the answer the third file is recording.'
checks:
  - name: Shell-quoted output can be evaluated as it stands
    run: "cd /home/learner/lab/debugging-and-automation/safe && cat shellform.txt"
    expect: "ref='refs/heads/main'"
  - name: A format string can carry its own separator
    run: "cd /home/learner/lab/debugging-and-automation/safe && cat nulform.txt"
    expect: "refs/heads/main@ refs/tags/v1@"
  - name: There is no -z here
    run: "cd /home/learner/lab/debugging-and-automation/safe && cat noz.txt"
    expect: "error: unknown switch `z'"
  - name: And a refname could not hold a space anyway
    run: "cd /home/learner/lab/debugging-and-automation/safe && cat badname.txt"
    expect: "fatal: 'a b' is not a valid branch name"
setup: |
  AWKWARD_DIR=/home/learner/lab/debugging-and-automation/safe
  @include shared/awkward-start.sh
solution: |
  cd ~/lab/debugging-and-automation/safe/yard
  git for-each-ref --shell --format="ref=%(refname)" | head -1 > ../shellform.txt
  git for-each-ref --format="%(refname)%00" | tr "\0" "@" | xargs > ../nulform.txt
  git for-each-ref -z --format="%(refname)" 2>&1 | head -1 > ../noz.txt
  git check-ref-format --branch "a b" 2>&1 | head -1 > ../badname.txt
```

```quiz
id: rmo-what-quoting-costs
question: "A script reads `git ls-files` line by line and opens each path. One line comes back as `\"two\\nlines.txt\"`, quotes and backslash included. What has gone wrong?"
options:
  - id: a
    text: "Nothing in Git: that is the C-quoted form of a filename containing a newline, and the script has to unquote it before using it as a path"
    correct: true
  - id: b
    text: "The repository is corrupt; a filename cannot contain a newline, so Git has written a placeholder"
  - id: c
    text: "The terminal added the quotes for display, and the string the script received is the real name"
  - id: d
    text: "The file was committed from a system with different line endings, and the quoting is how Git records that"
explanation: |
  Git's line-based output would be ambiguous if a path could contain a newline, so any path with whitespace or nonprintable characters comes back quoted in the manner of a C string literal — double quotes around it, backslash escapes inside. The line count stays honest, which is precisely why this bug survives review: the script counts the right number of files and then fails to open one of them. Undoing the quoting means implementing C escape sequences, octal escapes included. Asking for `-z` instead means the pathnames arrive exactly as they are, with a NUL between them, and NUL is the one byte a filename cannot contain.
```

```quiz
id: rmo-counting-nuls
question: "A script runs `git status --porcelain=v2 -z` and splits the output on NUL to get one entry per piece. When does that go wrong?"
options:
  - id: a
    text: "On rename and copy entries, which start with `2 ` and carry the original path as a second NUL-terminated field, so the record uses two separators"
    correct: true
  - id: b
    text: "On untracked files, which are listed without a trailing NUL"
  - id: c
    text: "Whenever a path contains a space, because the path field is not the last field"
  - id: d
    text: "Never: in v2 every NUL is a record boundary, which is the point of the format"
explanation: |
  Four changed entries can produce five NULs. The ordinary record — the one that starts with `1` — is eight space-separated fields followed by the path, all in one NUL-terminated piece, and the path is last so spaces in it are harmless. The rename record starts with `2`, has one extra field for the change letter and similarity score, and then puts the original path in its own NUL-terminated field after the new one. A parser that counts separators instead of reading the leading character will treat that original path as a record, find no status in it, and either crash or quietly drop an entry. Dispatch on the first character of each record; it tells you how many fields the record is going to use.
```

```quiz
id: rmo-the-rename-order
question: "A staged rename is reported by both `git status -z` and `git diff --cached --name-status -z`. What is the relationship between the two path orders?"
options:
  - id: a
    text: "They are opposite: `git status -z` prints the new path then the original, while `git diff -z` prints the original then the new"
    correct: true
  - id: b
    text: "They are the same; only the separator differs between the two commands"
  - id: c
    text: "`git diff -z` omits the original path entirely, since the rename is already staged"
  - id: d
    text: "The order depends on the similarity score, with the higher-scoring path printed first in both"
explanation: |
  The `git status` manual states the reversal outright: in the `-z` format the arrow is omitted from rename entries and the field order is reversed, so `from -> to` becomes `to from`. `git diff --name-status -z` does not reverse anything — it prints the status field, then the original path, then the new one, the same order as its human output. Nothing about either choice is guessable, and both are stable, documented behaviour that scripts rely on. If you are writing code that reads both, write the field order in a comment beside each parser; if you are reading someone else's code, that comment is the first thing to check when renames come out backwards.
```

```quiz
id: rmo-quotepath-is-not-safety
question: "Setting `core.quotePath=false` makes `git status` print an accented filename as readable UTF-8 instead of octal escapes. What else does it change?"
options:
  - id: a
    text: "Nothing that matters for parsing: paths with newlines or other control characters are still quoted, because that quoting is what keeps the line-based format unambiguous"
    correct: true
  - id: b
    text: "It turns off all quoting, so the output becomes safe to split on newlines"
  - id: c
    text: "It also applies to `-z` output, which then gains quoting for non-ASCII paths"
  - id: d
    text: "It changes the paths stored in the index, so later commands see the unquoted form"
explanation: |
  `core.quotePath` decides whether bytes above 127 are written as octal escapes. It is a display setting, and a good one: with it off, a terminal shows the name a person recognises. It does not and cannot turn off the escaping of control characters, because a newline inside an unquoted path would break the one guarantee the line-based format offers. So the output gets friendlier and stays exactly as unsafe to parse. The variable also has no effect under `-z`, where nothing is quoted at all. For a script the decision is not which quoting to use, it is not to be parsing the human format in the first place.
```
