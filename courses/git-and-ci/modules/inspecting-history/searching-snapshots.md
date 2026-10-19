---
id: searching-snapshots
title: Searching snapshots
summary: "git grep searches a snapshot: the working tree, the index, or any commit you name. Learn the output forms, the three scopes and the exit status, combine patterns with --and and --all-match, pick the regular-expression dialect deliberately, pull in the surrounding function with -p and -W, and remember that the directory you are standing in is part of the query."
minutes: 45
objectives:
  - "Read every output form of git grep: -n, -c, -l, -L, --column and --heading --break"
  - "Search the working tree, the index with --cached and any commit by naming it before --"
  - "Include untracked files with --untracked, and leave Git out of it with --no-index"
  - "Combine patterns with -e, --or, --and, --not, grouping and --all-match, and say which of them are per line"
  - "Choose the pattern dialect on purpose with -F, -G, -E and -P, or set grep.patternType"
  - "Print the lines around a match with -A, -B and -C, and the enclosing function with -p and -W"
  - "Limit a search with a pathspec, and explain why the same command finds less inside a subdirectory"
  - Use the exit status of git grep in a script, with -q when the output is not wanted
sources:
  - title: "Pro Git, 7.2 Searching"
    url: https://git-scm.com/book/en/v2/Git-Tools-Searching
  - title: "git-grep"
    url: https://git-scm.com/docs/git-grep
  - title: "gitglossary"
    url: https://git-scm.com/docs/gitglossary
  - title: "git-config"
    url: https://git-scm.com/docs/git-config
resources:
  - title: "gitattributes"
    url: https://git-scm.com/docs/gitattributes
    kind: reference
    note: "The diff driver that gives a file type its function-name pattern, which is what -p and -W report."
  - title: "git-log"
    url: https://git-scm.com/docs/git-log
    kind: reference
    note: "The other half of searching: -S and -G look through changes, while git grep looks through snapshots."
---

## A repository built to be searched

`git grep` is `grep` that knows what Git tracks. It never walks into `node_modules`, never reads a file Git has not been told about, and takes a commit as an argument so you can search a snapshot you do not have checked out.

To see each of those, build a repository with a function that was renamed, a term that is staged but not committed, another that is edited but not staged, an untracked file, a subdirectory, and a `.gitattributes` that tells Git how to recognize a Python function.

```console runnable
$ mkdir -p ~/lab/inspecting-history/search/kitchen

$ cd ~/lab/inspecting-history/search

$ git init -b main -q

$ git config set --local user.name 'Hillside Bakery'

$ git config set --local user.email bakery@example.com

$ printf '*.py diff=python\n' > .gitattributes

$ printf 'DISCOUNT = 0.1\n\n\ndef total_loaves(orders):\n    return sum(int(o.split()[1]) for o in orders)\n\n\ndef discounted(total):\n    return total * (1 - DISCOUNT)\n' > orders.py

$ printf 'from orders import total_loaves\n\n\ndef preheat(minutes):\n    return minutes * 2\n\n\ndef capacity(orders):\n    return total_loaves(orders) // 2\n' > kitchen/oven.py

$ printf '# Yard notes\n\nThe morning delivery leaves at six.\nReturns are counted on arrival.\nThe evening delivery leaves at four.\n' > notes.md

$ printf 'item,price\nsourdough,3.20\nrye,2.80\nspelt,3920\n' > prices.csv

$ git add .

$ GIT_AUTHOR_DATE='2026-09-05T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-05T07:00:00+00:00' git commit -q -m 'Add the order functions and the yard notes'

$ sed -i 's/total_loaves/loaf_total/' orders.py kitchen/oven.py

$ GIT_AUTHOR_DATE='2026-09-06T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-06T07:00:00+00:00' git commit -q -a -m 'Rename total_loaves to loaf_total'

$ git log --oneline
bdd33f3 Rename total_loaves to loaf_total
1daa9c4 Add the order functions and the yard notes
```

Two commits: `1daa9c4` wrote the files, `bdd33f3` renamed `total_loaves` to `loaf_total`. Now add the three states that make searching interesting.

```console runnable
$ printf 'SURCHARGE = 0.05\n' >> orders.py

$ git add orders.py

$ printf 'REFUND = 0.0\n' >> orders.py

$ printf 'The late delivery is a guess, not a promise.\n' > scratch.md

$ git status --short
MM orders.py
?? scratch.md
```

`MM orders.py` is the shape to notice: a modification in the index **and** a further modification in the working tree. `SURCHARGE` exists in both, `REFUND` only in the working tree, and neither exists in any commit. `scratch.md` is untracked, so as far as Git is concerned it is not part of the repository at all.

## The answers git grep gives

```console runnable
$ git grep DISCOUNT
orders.py:DISCOUNT = 0.1
orders.py:    return total * (1 - DISCOUNT)

$ git grep -n DISCOUNT
orders.py:1:DISCOUNT = 0.1
orders.py:9:    return total * (1 - DISCOUNT)

$ git grep -n loaf_total
kitchen/oven.py:1:from orders import loaf_total
kitchen/oven.py:9:    return loaf_total(orders) // 2
orders.py:4:def loaf_total(orders):

$ git grep -c loaf_total
kitchen/oven.py:2
orders.py:1

$ git grep -l loaf_total
kitchen/oven.py
orders.py

$ git grep -L loaf_total
.gitattributes
notes.md
prices.csv

$ git grep -n -i discount
orders.py:1:DISCOUNT = 0.1
orders.py:8:def discounted(total):
orders.py:9:    return total * (1 - DISCOUNT)

$ git grep -n -w total
orders.py:8:def discounted(total):
orders.py:9:    return total * (1 - DISCOUNT)

$ git grep -n -w DISCOUNT
orders.py:1:DISCOUNT = 0.1
orders.py:9:    return total * (1 - DISCOUNT)
```

The default output is `path:line-content`, one line per match, with the path **relative to where you are standing** and no line numbers. `-n` (or `--line-number`) adds them, and in practice you always want it; a few paragraphs down there is a setting that makes it permanent.

The other forms answer a different question about the same search:

- `-c` counts matches per file and prints only files with at least one. Two matches in `kitchen/oven.py`, one in `orders.py`.
- `-l` prints only the names of files that matched. This is the form to pipe into another command.
- `-L` inverts it: the tracked files that did **not** match, `.gitattributes` among them, which is a reminder that `git grep` searches every tracked file and not only the source.
- `-i` ignores case, which is how `discounted` joins a search for `DISCOUNT`.
- `-w` requires the match to be a whole word. `-w total` finds the parameter and the expression that use `total` on its own, and does **not** find `loaf_total` — the underscore is a word character, so `loaf_total` is one word, not two. `-w DISCOUNT` is unaffected because nothing in the file glues anything to it.

Those matches came from the files on disk, but only the tracked ones. Which snapshot `git grep` reads is the next question, and it has three answers.

## Three places the text can be

```console runnable
$ git grep -n SURCHARGE
orders.py:10:SURCHARGE = 0.05

$ git grep -n --cached SURCHARGE
orders.py:10:SURCHARGE = 0.05

$ git grep -n SURCHARGE HEAD --; echo "status $?"
status 1

$ git grep -n REFUND
orders.py:11:REFUND = 0.0

$ git grep -n --cached REFUND; echo "status $?"
status 1

$ git grep -n delivery
notes.md:3:The morning delivery leaves at six.
notes.md:5:The evening delivery leaves at four.

$ git grep -n --untracked delivery
notes.md:3:The morning delivery leaves at six.
notes.md:5:The evening delivery leaves at four.
scratch.md:1:The late delivery is a guess, not a promise.

$ git grep -n --no-index delivery
notes.md:3:The morning delivery leaves at six.
notes.md:5:The evening delivery leaves at four.
scratch.md:1:The late delivery is a guess, not a promise.
```

Three scopes, exactly like `git diff` in the previous lesson, and for the same reason:

- `git grep <pattern>` searches the **working tree**, restricted to tracked files.
- `--cached` searches the **index**: the content that `git commit` would write. `SURCHARGE` is there because it was staged; `REFUND` is not, so that search prints nothing and exits **1**.
- A revision before `--` searches that **commit's tree**. Neither term is committed yet, so `HEAD` gives nothing and exits 1 as well.

The `delivery` searches show the other boundary. By default an untracked file is invisible: `scratch.md` contains the word and does not appear. `--untracked` adds untracked files to the search, which is what you want when you are looking for something you may not have added yet; pair it with `--exclude-standard` to keep ignored files out. `--no-index` goes further and ignores Git altogether, searching the files in the directory the way `grep -r` would — useful on a directory that is not a repository at all, and the one mode where an ignored file can turn up.

## Searching a commit instead of a checkout

The rename in `bdd33f3` makes the old name unfindable in anything you can open in an editor.

```console runnable
$ git grep -n total_loaves; echo "status $?"
status 1

$ git grep -n total_loaves HEAD~1 --
HEAD~1:kitchen/oven.py:1:from orders import total_loaves
HEAD~1:kitchen/oven.py:9:    return total_loaves(orders) // 2
HEAD~1:orders.py:4:def total_loaves(orders):

$ git grep -n total_loaves HEAD HEAD~1 --
HEAD~1:kitchen/oven.py:1:from orders import total_loaves
HEAD~1:kitchen/oven.py:9:    return total_loaves(orders) // 2
HEAD~1:orders.py:4:def total_loaves(orders):

$ git grep -n loaf_total HEAD~1 HEAD --
HEAD:kitchen/oven.py:1:from orders import loaf_total
HEAD:kitchen/oven.py:9:    return loaf_total(orders) // 2
HEAD:orders.py:4:def loaf_total(orders):

$ git grep -n total_loaves $(git rev-parse HEAD~1) --
1daa9c42987c45e539c7346093eec6725fd3d29a:kitchen/oven.py:1:from orders import total_loaves
1daa9c42987c45e539c7346093eec6725fd3d29a:kitchen/oven.py:9:    return total_loaves(orders) // 2
1daa9c42987c45e539c7346093eec6725fd3d29a:orders.py:4:def total_loaves(orders):
```

The working tree has no `total_loaves` and `git grep` says so with silence and a status of 1. Name the earlier commit, though, and the matches come back with a prefix: the revision **exactly as you wrote it**, then the path, then the line. `HEAD~1:kitchen/oven.py:1` is one field more than the two-field output above, which is worth remembering before piping this into `cut`.

Several revisions can be searched in one command, and each match is labelled with the revision it came from. A revision with no match contributes nothing at all — no header, no blank line — so `git grep total_loaves HEAD HEAD~1 --` and `git grep total_loaves HEAD~1 --` print the same three lines. The last run shows where the prefix comes from: give it a full hash and you get the full hash back, because Git echoes the name you used rather than canonicalizing it.

Type the `--`. Without it, a revision and a path are told apart by guessing, and the guess fails in exactly the confusing case: a file and a branch with the same name, which the revisions lesson covered.

One thing `git grep` cannot do is search **all** of history: it searches the snapshots you name, and there is no `--all`. The brute-force spelling, handing it every reference, reads every tree of every commit and is slow enough that it is rarely the right answer. The right answer is usually the pickaxe from the previous lesson: `git log -S` finds the commit where a string appeared or disappeared, which is the question you normally meant.

## More than one pattern

```console runnable
$ git grep -n -e DISCOUNT
orders.py:1:DISCOUNT = 0.1
orders.py:9:    return total * (1 - DISCOUNT)

$ git grep -n -e DISCOUNT -e SURCHARGE
orders.py:1:DISCOUNT = 0.1
orders.py:9:    return total * (1 - DISCOUNT)
orders.py:10:SURCHARGE = 0.05

$ git grep -n -e DISCOUNT --or -e SURCHARGE
orders.py:1:DISCOUNT = 0.1
orders.py:9:    return total * (1 - DISCOUNT)
orders.py:10:SURCHARGE = 0.05

$ git grep -n -e leaves --and -e evening
notes.md:5:The evening delivery leaves at four.

$ git grep -n -e leaves --and --not -e morning
notes.md:5:The evening delivery leaves at four.

$ git grep -n --all-match -e DISCOUNT -e def
orders.py:1:DISCOUNT = 0.1
orders.py:4:def loaf_total(orders):
orders.py:8:def discounted(total):
orders.py:9:    return total * (1 - DISCOUNT)

$ git grep -n --all-match -e DISCOUNT -e preheat; echo "status $?"
status 1

$ git grep -n -e def --and \( -e loaf -e discounted \)
orders.py:4:def loaf_total(orders):
orders.py:8:def discounted(total):
```

`-e` introduces a pattern explicitly. It is required for a pattern that begins with a dash, and it is how you give more than one — several `-e` patterns are an **or**, which `--or` spells out for a reader.

`--and` and `--not` build the other two combinations, and they work **per line**: `-e leaves --and -e evening` keeps the one line that has both words, and `--not -e morning` throws away the line that mentions the morning. Parentheses group, and the shell needs them escaped: `-e def --and \( -e loaf -e discounted \)` means *a line with `def` on it that also mentions either name*.

`--all-match` changes the unit from the line to the **file**: every pattern must match somewhere in the file, and then every matching line is printed. `DISCOUNT` and `def` both appear in `orders.py`, so all four of its matching lines come out. `DISCOUNT` and `preheat` never share a file — one is in `orders.py`, the other in `kitchen/oven.py` — so the same command prints nothing and exits 1.

## Which regular expression you are writing

```console runnable
$ git grep -n '3.20' -- prices.csv
prices.csv:2:sourdough,3.20
prices.csv:4:spelt,3920

$ git grep -n -F '3.20' -- prices.csv
prices.csv:2:sourdough,3.20

$ git grep -n -E 'loaf_(total|count)'
kitchen/oven.py:1:from orders import loaf_total
kitchen/oven.py:9:    return loaf_total(orders) // 2
orders.py:4:def loaf_total(orders):

$ git grep -n 'loaf_\(total\|count\)'
kitchen/oven.py:1:from orders import loaf_total
kitchen/oven.py:9:    return loaf_total(orders) // 2
orders.py:4:def loaf_total(orders):

$ git grep -n -P '\bDISCOUNT\b'
orders.py:1:DISCOUNT = 0.1
orders.py:9:    return total * (1 - DISCOUNT)

$ git grep -n -P 'REFUND = \d\.\d'
orders.py:11:REFUND = 0.0

$ git config set grep.patternType perl

$ git grep -n 'SURCHARGE = \d'
orders.py:10:SURCHARGE = 0.05

$ git config unset grep.patternType
```

The default dialect is a basic regular expression, and the price list shows why that matters. `3.20` is not the price `3.20`: the dot matches any character, so the search also finds `3920`, a real typo in the spelt row. `-F` treats the pattern as a fixed string and finds only the price. When you are searching for a literal — a path, a version number, an identifier with dots in it — `-F` is both faster and correct.

The rest of the dialects:

- `-G` is the default, a basic regular expression, where grouping and alternation have to be escaped: `loaf_\(total\|count\)`.
- `-E` is extended, where they do not: `loaf_(total|count)`. The two runs above prove they are the same search written twice.
- `-P` is Perl-compatible, which buys the shorthands people actually remember: `\b` for a word boundary and `\d` for a digit. It needs a Git built with PCRE, which this one is.

`grep.patternType` sets the dialect for every search — `perl` here, so a pattern with `\d` works with no flag at all. The values are `basic`, `extended`, `fixed`, `perl` and `default`, and `git config unset` puts the default back. Setting it globally is a real choice: scripts in the repository that assume basic expressions will change meaning, so prefer the flag in anything you commit.

## Lines around the match, and the function around it

A match on its own is rarely enough to decide anything.

```console runnable
$ git grep -n -A2 DISCOUNT -- orders.py
orders.py:1:DISCOUNT = 0.1
orders.py-2-
orders.py-3-
--
orders.py:9:    return total * (1 - DISCOUNT)
orders.py-10-SURCHARGE = 0.05
orders.py-11-REFUND = 0.0

$ git grep -n -B1 loaf_total -- kitchen/oven.py
kitchen/oven.py:1:from orders import loaf_total
--
kitchen/oven.py-8-def capacity(orders):
kitchen/oven.py:9:    return loaf_total(orders) // 2

$ git grep -n -C1 arrival
notes.md-3-The morning delivery leaves at six.
notes.md:4:Returns are counted on arrival.
notes.md-5-The evening delivery leaves at four.

$ git grep -n -p DISCOUNT -- orders.py
orders.py:1:DISCOUNT = 0.1
orders.py=8=def discounted(total):
orders.py:9:    return total * (1 - DISCOUNT)

$ git grep -n -W DISCOUNT -- orders.py
orders.py:1:DISCOUNT = 0.1
--
orders.py=8=def discounted(total):
orders.py:9:    return total * (1 - DISCOUNT)
orders.py-10-SURCHARGE = 0.05
orders.py-11-REFUND = 0.0
```

`-A2`, `-B1` and `-C1` work the way they do in `grep`: lines after, before, or both. Two details are worth reading off the output. Context lines are printed with `-` instead of `:`, so you can tell a match from its neighbour even after the output is pasted somewhere. And when two matches are far apart, Git separates their blocks with a `--` line, which is why the first run has one.

`-p` (`--show-function`) answers *which function is this in?* instead of *what is nearby?* It prints the line that starts the enclosing function, marked with `=` rather than `-` or `:`. The first match is at the top of the file and has no enclosing function, so nothing is added; the second gets `orders.py=8=def discounted(total):`.

`-W` (`--function-context`) prints the whole function instead of a fixed number of lines, which is usually what a reviewer wants. Both options depend on Git knowing where a function starts, and that knowledge comes from the `*.py diff=python` line in `.gitattributes`: the built-in `python` driver carries the pattern. Without an attribute, Git falls back to a generic guess that is wrong for most languages, which makes a one-line `.gitattributes` one of the cheapest improvements available to a repository — the subject of [[attributes-and-portability]].

## Output a person can read, and output a script can read

```console runnable
$ git grep -n --heading --break loaf_total
kitchen/oven.py
1:from orders import loaf_total
9:    return loaf_total(orders) // 2

orders.py
4:def loaf_total(orders):

$ git grep -n --column DISCOUNT
orders.py:1:1:DISCOUNT = 0.1
orders.py:9:25:    return total * (1 - DISCOUNT)

$ git grep -h -n loaf_total
1:from orders import loaf_total
9:    return loaf_total(orders) // 2
4:def loaf_total(orders):

$ git grep -n loaf_total -- '*.py'
kitchen/oven.py:1:from orders import loaf_total
kitchen/oven.py:9:    return loaf_total(orders) // 2
orders.py:4:def loaf_total(orders):

$ git grep -n loaf_total -- ':(exclude)kitchen'
orders.py:4:def loaf_total(orders):

$ git config set grep.lineNumber true

$ git grep DISCOUNT
orders.py:1:DISCOUNT = 0.1
orders.py:9:    return total * (1 - DISCOUNT)

$ git config unset grep.lineNumber
```

`--heading --break` is the layout people reach for interactively: the filename on its own line, the matches under it, a blank line between files. Nothing else about the search changes.

`--column` inserts the column of the first match on the line, giving `path:line:column:content` — four fields, for an editor that wants to put the cursor in the right place. `-h` goes the other way and drops the filename entirely, which is only ever right when the output is going into something that does not care where the lines came from; `-H` forces the filename back on.

A pathspec after `--` limits the search, and every pathspec form works: `'*.py'` keeps the Python files, `':(exclude)kitchen'` drops a directory. Quote them, so Git expands the pattern against the whole repository rather than the shell expanding it against the current directory.

The `grep.*` settings make these choices permanent: `grep.lineNumber` for `-n`, and alongside it `grep.column`, `grep.fullName` and `grep.extendedRegexp`. Turning on `grep.lineNumber` is the single most useful one, and the run above shows a plain `git grep` printing line numbers once it is set.

## The current directory is part of the query

```console runnable
$ cd kitchen

$ git grep -n loaf_total
oven.py:1:from orders import loaf_total
oven.py:9:    return loaf_total(orders) // 2

$ git grep -n loaf_total -- :/
oven.py:1:from orders import loaf_total
oven.py:9:    return loaf_total(orders) // 2
../orders.py:4:def loaf_total(orders):

$ git grep -n --full-name loaf_total -- :/
kitchen/oven.py:1:from orders import loaf_total
kitchen/oven.py:9:    return loaf_total(orders) // 2
orders.py:4:def loaf_total(orders):

$ cd ..

$ git grep -q loaf_total; echo "status $?"
status 0

$ git grep -q total_loaves; echo "status $?"
status 1
```

This surprises people once and then never again. `git grep` searches **from the current directory down**, not from the root of the repository. Inside `kitchen`, the same pattern finds two matches instead of three, and the definition in `orders.py` is simply out of scope.

Two ways out. `-- :/` is the pathspec that means *the root of the repository*, so the search covers everything — but the paths are still printed relative to where you stand, which is why `../orders.py` appears. `--full-name` prints every path from the repository root instead, which is the form to use in anything saved or shared, and `grep.fullName` makes it the default.

Finally, `-q` is the form for a script: no output, and the answer in the exit status — 0 when something matched, 1 when nothing did. The same status comes back without `-q`, so remember that a search for something that is not there is a *failure* as far as the shell is concerned, and a bare `git grep` in a script running under `set -e` will stop it. Write `git grep -q <pattern> || echo absent`, or test the status explicitly.

```quiz
id: grep-w-underscore
question: Why does git grep -w total find the parameter named total but not the function loaf_total?
options:
  - "Because -w only matches at the start of a line"
  - text: "Because the underscore is a word character, so loaf_total is a single word and total is not part of it"
    correct: true
  - "Because loaf_total is defined rather than used"
  - "Because -w needs -i to match inside a longer identifier"
explain: "-w requires non-word characters on both sides of the match. Letters, digits and the underscore are word characters, so searching for one half of a snake_case name with -w finds nothing. Drop -w, or search for the whole identifier."
```

```quiz
id: grep-cached-scope
question: A term is staged but not committed. Which search finds it?
options:
  - text: "git grep --cached <term>, because the index holds what the next commit will contain"
    correct: true
  - "git grep <term> HEAD --, because HEAD is updated by git add"
  - "git grep --untracked <term>, because the file is not committed yet"
  - "git grep --no-index <term>, because the index has to be bypassed"
explain: "Three scopes: the working tree by default, the index with --cached, and a commit's tree by naming it before --. --untracked is about files Git is not tracking, and --no-index ignores Git entirely."
```

```quiz
id: grep-all-match-unit
question: git grep --all-match -e DISCOUNT -e preheat prints nothing and exits 1, although both terms exist in the repository. Why?
options:
  - "Because --all-match requires the patterns to be on the same line"
  - text: "Because --all-match requires every pattern to match somewhere in the same file, and the two terms are in different files"
    correct: true
  - "Because --all-match only works with --cached"
  - "Because the second pattern needs -e twice to be counted"
explain: "--all-match works per file: each pattern must match somewhere in the file, and then all matching lines are shown. --and is the per-line operator; it would have found nothing here either, since no single line holds both."
```

```quiz
id: grep-fixed-string
question: Searching a price list for 3.20 also returns the row spelt,3920. What is the fix?
options:
  - "-w, because the match should be a whole word"
  - text: "-F, because the pattern is a literal and the dot in a regular expression matches any character"
    correct: true
  - "-E, because an extended expression treats the dot literally"
  - "--cached, because the working tree copy has the typo"
explain: "The default dialect is a basic regular expression, where . matches any character. -F searches for the pattern as a fixed string. For a pattern with dots in it, a version number or a path, -F is both correct and faster."
```

```quiz
id: grep-subdirectory-scope
question: The same git grep finds three matches at the top of a repository and two inside a subdirectory. Why?
options:
  - "Because the subdirectory has its own index"
  - text: "Because git grep searches from the current directory down, so matches above it are out of scope"
    correct: true
  - "Because paths outside the current directory need --untracked"
  - "Because a pathspec is required whenever the repository has subdirectories"
explain: "git grep is relative to where you stand. The pathspec :/ means the root of the repository and restores the full search; --full-name then prints the paths from the root instead of relative to the current directory."
```

```mistakes
- mistake: "Expecting git grep to search every commit."
  fix: "It searches the snapshots you name and has no --all. For the question when did this string appear, use git log -S or git log -G from the previous lesson."
- mistake: "Searching for a staged change in the working tree, or the reverse."
  fix: "git grep reads the working tree, --cached reads the index, and a revision before -- reads that commit. A file can differ in all three at once, which git status shows as MM."
- mistake: "Wondering why a new file does not turn up in a search."
  fix: "Untracked files are not searched. Add --untracked, with --exclude-standard to keep ignored files out, or git add the file."
- mistake: "Leaving out the -- before a pathspec."
  fix: "Git then has to guess whether an argument is a revision or a path, and guesses wrong in the one case that matters, when a branch and a file share a name. Type the --."
- mistake: "Searching for a literal with dots in it and trusting the result."
  fix: "The default dialect is a basic regular expression, so a dot matches anything. Use -F for literals, and -E or -P when you actually want grouping, alternation or \\d."
- mistake: "Using --and to mean the file contains both of these."
  fix: "--and is per line. --all-match is the per-file operator, and it prints every matching line of the files that satisfy all the patterns."
- mistake: "Running git grep in a script without handling the exit status."
  fix: "No match is exit 1, which stops a shell running under set -e. Use git grep -q <pattern> || <fallback>, or capture the status before acting on it."
- mistake: "Pasting a relative path from a git grep run into a shared document."
  fix: "Paths are printed relative to the current directory. Add --full-name, or set grep.fullName, so every path is written from the root of the repository."
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each task prepares its own copy of the search repository, with the same two commits, the same staged and unstaged terms and the same untracked file, so every listing below is the one you will see.

```task
id: search-three-scopes
title: Answer the same question in three scopes
goal: |
  The button below creates `~/lab/inspecting-history/search-scopes`: two commits, `SURCHARGE` staged but not committed, `REFUND` edited but not staged, and an untracked `scratch.md`.

  Write three files, none of them committed:

  - `staged.txt` — the match for `SURCHARGE` in the content the next commit would contain, with the line number
  - `untracked.txt` — the paths that contain `delivery` when files Git is not tracking are included, paths only
  - `status.txt` — one line: the exit status a search of the `HEAD` tree for `SURCHARGE` returns

  Search each scope rather than reading the files.
setup: |
  SEARCH_DIR=/home/learner/lab/inspecting-history/search-scopes
  @include shared/search-start.sh
hints:
  - 'The content of the next commit is the index, and the option for it is --cached.'
  - 'Paths only is -l; untracked files need their own option.'
  - 'A search of a commit names the revision before --, and echo "$?" prints the status of the command that just ran.'
checks:
  - name: staged.txt holds the staged match
    run: cd /home/learner/lab/inspecting-history/search-scopes && cat staged.txt
    expect: |
      orders.py:10:SURCHARGE = 0.05
  - name: untracked.txt lists both files
    run: cd /home/learner/lab/inspecting-history/search-scopes && cat untracked.txt
    expect: |
      notes.md
      scratch.md
  - name: status.txt records the failed search
    run: cd /home/learner/lab/inspecting-history/search-scopes && cat status.txt
    expect: |
      1
  - name: The three files exist, nothing was committed and orders.py is still staged
    run: cd /home/learner/lab/inspecting-history/search-scopes && ls -1 staged.txt status.txt untracked.txt && git rev-list --count HEAD && git diff --cached --name-only
    expect: |
      staged.txt
      status.txt
      untracked.txt
      2
      orders.py
solution: |
  cd /home/learner/lab/inspecting-history/search-scopes
  git grep -n --cached SURCHARGE > staged.txt
  git grep -l --untracked delivery > untracked.txt
  git grep -q SURCHARGE HEAD --; echo "$?" > status.txt
  cat staged.txt
  cat untracked.txt
  cat status.txt
```

```task
id: search-the-old-name
title: Find a name that no longer exists
goal: |
  In `~/lab/inspecting-history/search-old`, the second commit renamed `total_loaves` to `loaf_total`, so the old name is in no file you can open.

  Write two files:

  - `old.txt` — every match for `total_loaves` in the commit before the rename, with line numbers, exactly as Git prints them, prefix and all. Name the commit with a selector rather than a pasted hash.
  - `files.txt` — the same search reduced to the names of the files that matched

  Do not commit anything, and do not edit any tracked file.
setup: |
  SEARCH_DIR=/home/learner/lab/inspecting-history/search-old
  @include shared/search-start.sh
hints:
  - 'A revision goes before the -- and the pathspec after it; the commit before the last one is HEAD~1.'
  - 'Each line of the output is prefixed with the revision as you wrote it, so the selector you choose shows up in the file.'
  - 'The names-only form is -l.'
checks:
  - name: old.txt holds the three matches from the earlier tree
    run: cd /home/learner/lab/inspecting-history/search-old && cat old.txt
    expect: |
      HEAD~1:kitchen/oven.py:1:from orders import total_loaves
      HEAD~1:kitchen/oven.py:9:    return total_loaves(orders) // 2
      HEAD~1:orders.py:4:def total_loaves(orders):
  - name: files.txt names the two files
    run: cd /home/learner/lab/inspecting-history/search-old && cat files.txt
    expect: |
      HEAD~1:kitchen/oven.py
      HEAD~1:orders.py
  - name: Both files exist and the old name is still absent from the working tree
    run: cd /home/learner/lab/inspecting-history/search-old && ls -1 files.txt old.txt && git grep -q total_loaves; echo "status $?"
    expect: |
      files.txt
      old.txt
      status 1
solution: |
  cd /home/learner/lab/inspecting-history/search-old
  git grep -n total_loaves HEAD~1 -- > old.txt
  git grep -l total_loaves HEAD~1 -- > files.txt
  cat old.txt
  cat files.txt
```

```task
id: search-combine-and-narrow
title: Combine patterns, and stop a dot from matching
goal: |
  In `~/lab/inspecting-history/search-combine`, write four files:

  - `evening.txt` — the line that mentions leaving and does not mention the morning, with its line number
  - `defs.txt` — the lines that define something and mention either `loaf` or `discounted`, with line numbers, found with one grouped expression
  - `regex.txt` — the rows of `prices.csv` that a search for `3.20` finds when the pattern is a regular expression, with line numbers
  - `fixed.txt` — the rows the same pattern finds when it is a fixed string, with line numbers

  Do not commit anything.
setup: |
  SEARCH_DIR=/home/learner/lab/inspecting-history/search-combine
  @include shared/search-start.sh
hints:
  - 'Patterns given with -e can be joined with --and, --or and --not, and the shell needs the grouping parentheses escaped.'
  - 'The word that appears in both lines of the notes is leaves.'
  - 'One of the two price searches needs -F; the other is the default.'
checks:
  - name: evening.txt holds the one line that excludes the morning
    run: cd /home/learner/lab/inspecting-history/search-combine && cat evening.txt
    expect: |
      notes.md:5:The evening delivery leaves at four.
  - name: defs.txt holds the two definitions
    run: cd /home/learner/lab/inspecting-history/search-combine && cat defs.txt
    expect: |
      orders.py:4:def loaf_total(orders):
      orders.py:8:def discounted(total):
  - name: The regular expression finds the typo and the fixed string does not
    run: cd /home/learner/lab/inspecting-history/search-combine && cat regex.txt && echo ---- && cat fixed.txt
    expect: |
      prices.csv:2:sourdough,3.20
      prices.csv:4:spelt,3920
      ----
      prices.csv:2:sourdough,3.20
  - name: The four files exist and nothing was committed
    run: cd /home/learner/lab/inspecting-history/search-combine && ls -1 defs.txt evening.txt fixed.txt regex.txt && git rev-list --count HEAD
    expect: |
      defs.txt
      evening.txt
      fixed.txt
      regex.txt
      2
solution: |
  cd /home/learner/lab/inspecting-history/search-combine
  git grep -n -e leaves --and --not -e morning > evening.txt
  git grep -n -e def --and \( -e loaf -e discounted \) > defs.txt
  git grep -n '3.20' -- prices.csv > regex.txt
  git grep -n -F '3.20' -- prices.csv > fixed.txt
  cat evening.txt
  cat defs.txt
  cat regex.txt
  cat fixed.txt
```

```task
id: search-context-and-paths
title: Bring the function along, and the full path with it
goal: |
  In `~/lab/inspecting-history/search-context`, write three files:

  - `function.txt` — the search for `DISCOUNT` in `orders.py` with line numbers and the whole enclosing function rather than a fixed number of context lines
  - `grouped.txt` — the search for `loaf_total` with line numbers, laid out with the filename as a heading and a blank line between files
  - `fullname.txt` — the same `loaf_total` search run **from inside the `kitchen` directory**, covering the whole repository, with line numbers and every path written from the root of the repository

  Write each file in the repository root, and do not commit anything.
setup: |
  SEARCH_DIR=/home/learner/lab/inspecting-history/search-context
  @include shared/search-start.sh
hints:
  - 'The whole-function option is -W, and the heading layout is --heading --break.'
  - 'From a subdirectory, the pathspec :/ means the root of the repository.'
  - 'Relative paths become repository paths with --full-name.'
checks:
  - name: function.txt carries the enclosing function
    run: cd /home/learner/lab/inspecting-history/search-context && cat function.txt
    expect: |
      orders.py:1:DISCOUNT = 0.1
      --
      orders.py=8=def discounted(total):
      orders.py:9:    return total * (1 - DISCOUNT)
      orders.py-10-SURCHARGE = 0.05
      orders.py-11-REFUND = 0.0
  - name: grouped.txt groups the matches under their filenames
    run: cd /home/learner/lab/inspecting-history/search-context && cat grouped.txt
    expect: |
      kitchen/oven.py
      1:from orders import loaf_total
      9:    return loaf_total(orders) // 2

      orders.py
      4:def loaf_total(orders):
  - name: fullname.txt holds repository paths, not relative ones
    run: cd /home/learner/lab/inspecting-history/search-context && cat fullname.txt
    expect: |
      kitchen/oven.py:1:from orders import loaf_total
      kitchen/oven.py:9:    return loaf_total(orders) // 2
      orders.py:4:def loaf_total(orders):
  - name: The three files exist, in the root, and nothing was committed
    run: cd /home/learner/lab/inspecting-history/search-context && ls -1 fullname.txt function.txt grouped.txt && git rev-list --count HEAD && git status --short -- kitchen
    expect: |
      fullname.txt
      function.txt
      grouped.txt
      2
solution: |
  cd /home/learner/lab/inspecting-history/search-context
  git grep -n -W DISCOUNT -- orders.py > function.txt
  git grep -n --heading --break loaf_total > grouped.txt
  cd kitchen
  git grep -n --full-name loaf_total -- :/ > ../fullname.txt
  cd ..
  cat function.txt
  cat grouped.txt
  cat fullname.txt
```
