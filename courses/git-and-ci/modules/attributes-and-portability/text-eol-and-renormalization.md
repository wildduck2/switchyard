---
id: text-eol-and-renormalization
title: "Text, EOL and renormalization"
summary: "Line endings are the oldest portability problem a repository has, and Git's answer is two layers: an attribute that says a file is text, and a conversion that happens on the way into the object database and on the way back out. This lesson fixes a repository whose files arrived with three different endings, reads the result out of git ls-files --eol, and settles which of core.autocrlf and the text attribute is the one to rely on."
minutes: 75
objectives:
  - "Read `git ls-files --eol` and say what each of its three columns means"
  - "Set `text`, `-text` and `text=auto`, and know how the automatic decision is made"
  - "Convert what is already committed with git add --renormalize"
  - "Choose what the working tree gets with the `eol` attribute"
  - "Compare `core.autocrlf` true, input and false, and say why the attribute is the better tool"
  - "Catch a conversion that would not survive the round trip with `core.safecrlf`"
  - "Keep a renormalization commit out of git blame"
sources:
  - title: "gitattributes(5), checking out and checking in"
    url: https://git-scm.com/docs/gitattributes#_checking_out_and_checking_in
  - title: "git-config(1), core.autocrlf"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-coreautocrlf
  - title: "git-add(1), --renormalize"
    url: https://git-scm.com/docs/git-add#Documentation/git-add.txt---renormalize
resources:
  - title: "git-ls-files(1), --eol"
    url: https://git-scm.com/docs/git-ls-files#Documentation/git-ls-files.txt---eol
    kind: reference
    note: "The table this lesson reads, and the meaning of every value that can appear in it."
  - title: "git-config(1), core.safecrlf and core.eol"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-coresafecrlf
    kind: reference
    note: "The guard against a lossy conversion, and the knob that picks what native means."
  - title: "git-blame(1), --ignore-revs-file"
    url: https://git-scm.com/docs/git-blame#Documentation/git-blame.txt---ignore-revs-fileltfilegt
    kind: reference
    note: "What a whole-tree renormalization commit needs, so it does not take the blame for every line."
---

## Two bytes, forever

A line of text ends with a line feed on Unix and with a carriage return followed by a line feed on Windows. Every tool in the world has an opinion about this, and a repository that several people commit to from different machines accumulates all of them. The result is files that differ from each other in no visible way, diffs where every line is changed, and merges that conflict on nothing.

Git's answer has two layers, and most of the confusion about it comes from treating them as one.

The first layer is a question about the file: **is it text?** That is the `text` attribute, and it is a property of the project, recorded in `.gitattributes` and shared with everybody.

The second layer is a question about the machine: **what should text look like in the working tree here?** That is `core.eol` and `core.autocrlf`, and it is a local setting.

When a file is text, Git stores it in the object database with LF endings, always, and converts on the way out to whatever the second layer asks for. Nothing else is converted at all.

The lab's repository has not had the first layer applied to it.

```console runnable
$ git log --oneline
0b31f97 Start the yard book

$ cat -A yard.md
The yard opens at five.$
The gate is locked at nine.$
The compost goes out on Thursday.$

$ cat -A windows.txt
Stall 1: bread^M$
Stall 2: jam^M$
Stall 3: cheese^M$

$ cat -A mixed.txt
Deck oven: 40 minutes^M$
Rack oven: 25 minutes$
Proving drawer: 90 minutes^M$
```

`cat -A` prints a `$` at the end of every line, and a carriage return as `^M`, so `^M$` is a CRLF ending and a plain `$` is LF. Three files, three different answers, and `mixed.txt` manages two of them at once.

## The table

There is a command that says all of that at once.

```console runnable
$ git ls-files --eol
i/-text w/-text attr/                 	logo.png
i/mixed w/mixed attr/                 	mixed.txt
i/crlf  w/crlf  attr/                 	windows.txt
i/lf    w/lf    attr/                 	yard.md

$ git config get core.autocrlf
false
```

`git ls-files --eol` prints three fields for every tracked file.

`i/` is what is in the **index**: the endings of the content Git has stored. Here `windows.txt` is stored with CRLF, because nothing told Git to convert it when it was committed.

`w/` is what is in the **working tree**: the endings of the file on disk right now.

`attr/` is the **attributes** that apply, which is empty for every file here.

The values are `lf`, `crlf`, `mixed` for a file with both, and `-text` for content Git considers binary. `logo.png` gets `-text` without any rule being written, because it contains a NUL byte — that is the automatic test, and it is the same one `git diff` uses to decide whether to print a file.

`core.autocrlf` is `false`, so no conversion is happening in either direction. Whatever bytes a file has go in, and the same bytes come out.

```quiz
id: eol-index-column
question: "`git ls-files --eol` prints `i/crlf w/crlf attr/` for a file. What does the first field tell you?"
options:
  - text: "The content stored in the index has CRLF line endings"
    correct: true
  - "The file will be checked out with CRLF endings"
  - "The file's attributes ask for CRLF"
  - "Git has detected the file as a Windows file"
explain: "`i/` is what is stored, `w/` is what is on disk, `attr/` is what the rules say. All three can disagree."
```

## Declaring a file text

```console runnable
$ printf "*.txt text\n" > .gitattributes

$ git ls-files --eol
i/-text w/-text attr/                 	logo.png
i/mixed w/mixed attr/text             	mixed.txt
i/crlf  w/crlf  attr/text             	windows.txt
i/lf    w/lf    attr/                 	yard.md

$ git status --short
 M mixed.txt
 M windows.txt
?? .gitattributes
```

One line in `.gitattributes`, and the `attr/` column fills in — but nothing has moved yet. The index still holds CRLF, and `git status` has suddenly found two modified files.

Nothing was edited. What changed is how Git compares: with `text` set, it converts the working-tree file to LF before comparing it to the index, and for `windows.txt` and `mixed.txt` the converted content no longer matches what was committed. The attribute has made Git notice a difference that was always there.

## Converting what is already stored

```console runnable
$ git add --renormalize .

$ git status --short
M  mixed.txt
M  windows.txt
?? .gitattributes

$ git diff --cached --stat
 mixed.txt   | 4 ++--
 windows.txt | 6 +++---
 2 files changed, 5 insertions(+), 5 deletions(-)

$ git show :windows.txt | cat -A
Stall 1: bread$
Stall 2: jam$
Stall 3: cheese$

$ cat -A windows.txt
Stall 1: bread^M$
Stall 2: jam^M$
Stall 3: cheese^M$
```

`git add --renormalize` is `git add` with one difference: instead of taking the working-tree file as it is, it takes the content that is **already in the index**, runs it through the conversion the attributes now ask for, and stages the result. It is the command for exactly this moment — the rules changed, and the stored content has to catch up.

The staged diff is the whole of both files, because every line's ending changed. `git show :windows.txt` reads the staged content, and it is LF now. The working-tree file has not been touched: it is still CRLF on disk, and that is fine, because Git is converting when it compares.

Using plain `git add .` here would have worked too, because the conversion is the same either way. The difference shows when somebody has edited a file as well: `--renormalize` is explicitly about the stored bytes, so it can be run over a whole tree without quietly committing somebody's unfinished work. That is why the standard recipe is `git add --renormalize .` and not `git add .`.

```console runnable
$ git add .gitattributes

$ git commit -q -m "Store every text file with LF" && git log --oneline -1
92fa9a5 Store every text file with LF

$ rm windows.txt

$ git checkout -- windows.txt

$ cat -A windows.txt
Stall 1: bread$
Stall 2: jam$
Stall 3: cheese$

$ git ls-files --eol
i/lf    w/lf    attr/                 	.gitattributes
i/-text w/-text attr/                 	logo.png
i/lf    w/mixed attr/text             	mixed.txt
i/lf    w/lf    attr/text             	windows.txt
i/lf    w/lf    attr/                 	yard.md
```

The hash of that commit will not be the one printed above: you are making it now, with your own clock. Commit the conversion and the `.gitattributes` that caused it together — they belong in one commit, because the rule and the content it requires are the same change. Delete the file, check it out again, and the working tree now gets LF as well: the index has LF, `core.eol` is unset so native is used, and on this machine native is LF.

```quiz
id: eol-renormalize
question: "You add `* text=auto` to `.gitattributes` in an old repository. What does `git add --renormalize .` do that `git add .` does not?"
options:
  - text: "It converts the content already in the index, rather than taking whatever is in the working tree"
    correct: true
  - "It rewrites the line endings of past commits"
  - "It only stages files whose line endings changed"
  - "It skips files that are listed in .gitignore"
explain: "Which matters when somebody has uncommitted edits: a plain `git add .` would stage those too."
```

## Deciding what the working tree gets

```console runnable
$ git config set --local core.autocrlf true

$ rm yard.md && git checkout -- yard.md

$ cat -A yard.md
The yard opens at five.^M$
The gate is locked at nine.^M$
The compost goes out on Thursday.^M$

$ git ls-files --eol
i/lf    w/lf    attr/                 	.gitattributes
i/-text w/-text attr/                 	logo.png
i/lf    w/mixed attr/text             	mixed.txt
i/lf    w/lf    attr/text             	windows.txt
i/lf    w/crlf  attr/                 	yard.md

$ git status --short
```

`core.autocrlf true` is the Windows setting: convert to CRLF on checkout, convert back to LF on the way in. `yard.md` is CRLF on disk now, the index still has LF, and `git status` is clean — which is the whole point. The conversion is invisible as long as it is symmetrical.

```console runnable
$ git config set --local core.autocrlf input

$ rm yard.md && git checkout -- yard.md && cat -A yard.md
The yard opens at five.$
The gate is locked at nine.$
The compost goes out on Thursday.$

$ printf "Stall 4: honey\r\n" >> windows.txt

$ git add windows.txt
warning: in the working copy of 'windows.txt', CRLF will be replaced by LF the next time Git touches it

$ git show :windows.txt | cat -A
Stall 1: bread$
Stall 2: jam$
Stall 3: cheese$
Stall 4: honey$

$ git restore --staged windows.txt

$ git checkout -- windows.txt
```

`core.autocrlf input` does half of that: it converts CRLF to LF on the way in and leaves the working tree alone on the way out. It is the setting for somebody on Unix who wants to be sure they never commit a CRLF by accident, and the warning is Git saying that the file on disk and the file it would write back are not the same bytes.

That warning is worth reading rather than silencing. It means the next checkout of this file will change it.

## When the conversion loses something

```console runnable
$ git config set --local core.safecrlf true

$ printf "Deck oven: 42 minutes\r\nRack oven: 25 minutes\nProving drawer: 90 minutes\r\n" > mixed.txt

$ git add mixed.txt
fatal: CRLF would be replaced by LF in mixed.txt

$ git checkout -- mixed.txt

$ git config unset --local core.safecrlf

$ git config unset --local core.autocrlf
```

`core.safecrlf true` turns that warning into a refusal, and it is `mixed.txt` that trips it: a file with both kinds of ending cannot survive the round trip, because converting to LF and back to CRLF would give every line CRLF and the lone LF line would be gone. Git will not do a conversion it cannot undo while this is set.

`core.safecrlf warn` is the middle setting, and it is the default behaviour you already saw: say something, carry on.

## Overriding what the working tree gets

A local setting is the wrong tool when a particular file has to have particular endings wherever it is checked out — a fixture a test compares byte for byte, a script a Windows tool reads. The `eol` attribute says so in the project.

```console runnable
$ printf "windows.txt eol=crlf\n" >> .gitattributes

$ rm windows.txt && git checkout -- windows.txt

$ cat -A windows.txt
Stall 1: bread^M$
Stall 2: jam^M$
Stall 3: cheese^M$

$ git ls-files --eol
i/lf    w/lf    attr/                 	.gitattributes
i/-text w/-text attr/                 	logo.png
i/lf    w/lf    attr/text             	mixed.txt
i/lf    w/crlf  attr/text eol=crlf    	windows.txt
i/lf    w/lf    attr/                 	yard.md

$ git status --short
 M .gitattributes
```

`eol=crlf` on one path, and that file is now CRLF in every clone regardless of anybody's config. The index still holds LF: `eol` chooses the checkout side only, and there is no way to ask Git to store CRLF for a text file.

Note the clean `git status` for `windows.txt`. A CRLF working tree and an LF index agree with each other, because the comparison runs through the same conversion the checkout does.

```console runnable
$ git check-attr text eol windows.txt
eol: text: unspecified
windows.txt: text: set

$ git check-attr text eol -- windows.txt
windows.txt: text: set
windows.txt: eol: crlf
```

Two things in one block. `eol=crlf` implies `text` — setting an ending only makes sense for a file being converted, so Git sets the attribute that makes it one. That is why the `attr/` column says `text eol=crlf` when the file only mentions one of them.

And the first command is a trap worth meeting once. `git check-attr` takes **one** attribute name followed by paths, so `eol` was read as a path and asked about `text`. Separate the two lists with `--` whenever you want more than one attribute, which is also the habit that keeps a file called `text` from being read as an attribute name.

## Letting Git decide

```console runnable
$ printf "* text=auto\n" > .gitattributes

$ git ls-files --eol
i/lf    w/lf    attr/text=auto        	.gitattributes
i/-text w/-text attr/text=auto        	logo.png
i/lf    w/lf    attr/text=auto        	mixed.txt
i/lf    w/crlf  attr/text=auto        	windows.txt
i/lf    w/lf    attr/text=auto        	yard.md

$ git check-attr text -- logo.png windows.txt
logo.png: text: auto
windows.txt: text: auto
```

`text=auto` is the recommended setting for a whole tree: it means *treat this as text if it looks like text*. The test is the same NUL-byte heuristic that gave `logo.png` its `-text` earlier, so the binary files sort themselves out and no list has to be maintained.

A top-level `.gitattributes` holding `* text=auto` is the one line most projects want, with explicit `-text` for anything the heuristic gets wrong and `eol=` for the handful of files that need a fixed ending. Doing it this way means a new contributor on any operating system gets the right result without configuring anything, which is precisely what `core.autocrlf` cannot promise.

```quiz
id: eol-attr-over-config
question: "Why is `* text=auto` in `.gitattributes` preferred over asking everybody to set `core.autocrlf`?"
options:
  - text: "The attribute is committed, so every clone gets the same behaviour without anybody configuring anything"
    correct: true
  - "core.autocrlf is deprecated and will be removed"
  - "The attribute converts faster"
  - "core.autocrlf cannot handle binary files"
explain: "A rule that lives in the repository cannot be forgotten by the next person who clones it."
```

## The commit that blames everything

A renormalization touches every line of every text file, which has a cost.

```console runnable
$ git checkout -- .gitattributes

$ git blame -- windows.txt
92fa9a51 (Day Baker 2026-10-20 10:27:33 +0000 1) Stall 1: bread
92fa9a51 (Day Baker 2026-10-20 10:27:33 +0000 2) Stall 2: jam
92fa9a51 (Day Baker 2026-10-20 10:27:33 +0000 3) Stall 3: cheese

$ git log --format=%H -1 --grep "Store every text file" > .git-blame-ignore-revs

$ cat .git-blame-ignore-revs
92fa9a5138f6eb4d500e6ee543a233d05397d82e

$ git config set --local blame.ignoreRevsFile .git-blame-ignore-revs

$ git blame -- windows.txt
^0b31f97 (Day Baker 2026-09-20 07:00:00 +0000 1) Stall 1: bread
^0b31f97 (Day Baker 2026-09-20 07:00:00 +0000 2) Stall 2: jam
^0b31f97 (Day Baker 2026-09-20 07:00:00 +0000 3) Stall 3: cheese
```

Every line of `windows.txt` is now attributed to the conversion commit — your own hash and date, from a moment ago — and the person who actually wrote those lines has vanished from the output. The fix is a file listing the commits blame should look straight through.

`.git-blame-ignore-revs` is the conventional name, one full hash per line, committed to the repository. `blame.ignoreRevsFile` points at it, and with that set, `git blame` skips the conversion and reaches the commit underneath. The caret on `^0b31f97` means that commit is the boundary of the search, which is the first commit here.

Set `blame.ignoreRevsFile` in the repository's config as part of the same change, and consider mentioning the file in the project's README: it is not automatic, and a colleague who has not set it will see the conversion commit instead.

## Where that leaves the lab

```console runnable
$ git config unset --local blame.ignoreRevsFile

$ rm -f .git-blame-ignore-revs

$ git status --short

$ git ls-files --eol
i/lf    w/lf    attr/                 	.gitattributes
i/-text w/-text attr/                 	logo.png
i/lf    w/lf    attr/text             	mixed.txt
i/lf    w/crlf  attr/text             	windows.txt
i/lf    w/lf    attr/                 	yard.md

$ cat .gitattributes
*.txt text
```

`windows.txt` is `i/lf w/crlf`, stored as LF and checked out as CRLF, which is the attribute still in the working copy of `.gitattributes` from the experiment above — the committed version has only the `*.txt text` line.

What to take away. Line endings are two layers: `text` says a file is text and belongs to the project, `core.autocrlf` and `core.eol` say what this machine wants and belong to the person. Store LF, check out whatever is asked for. `git ls-files --eol` shows the index, the working tree and the rules side by side, and is the only way to see all three at once. After changing the rules, `git add --renormalize .` converts what is already stored, and the resulting commit wants a line in `.git-blame-ignore-revs`. `core.safecrlf true` refuses a conversion that would lose something.

Blame and the commits it reaches are [[inspecting-history]]; turning a tree-wide conversion into a clean piece of history, rather than one enormous commit, is [[migration-and-history-repair]].

## Practice

```task
id: eol-read-the-table
title: Read the three columns
goal: |
  In the lab's `book`, write `../before.txt` with the line-ending table for every tracked file, as `git ls-files --eol` prints it.

  Then write `../bytes.txt` with the contents of `mixed.txt` shown so that its line endings are visible, using the `cat` option that prints a `$` at the end of every line.
hints:
  - 'The option that adds the line-ending columns to `git ls-files` is `--eol`.'
  - '`cat -A` shows the ends of lines, and a carriage return as `^M`.'
  - 'Both commands print to standard output, so a plain redirect is enough.'
setup: |
  EOL_DIR=/home/learner/lab/attributes-and-portability/reading
  @include shared/eol-start.sh
checks:
  - name: The table has all four files and their three columns
    run: "cat /home/learner/lab/attributes-and-portability/reading/before.txt"
    expect: |
      i/-text w/-text attr/                 	logo.png
      i/mixed w/mixed attr/                 	mixed.txt
      i/crlf  w/crlf  attr/                 	windows.txt
      i/lf    w/lf    attr/                 	yard.md
  - name: And the mixed file's endings are visible
    run: "cat /home/learner/lab/attributes-and-portability/reading/bytes.txt"
    expect: |
      Deck oven: 40 minutes^M$
      Rack oven: 25 minutes$
      Proving drawer: 90 minutes^M$
solution: |
  cd ~/lab/attributes-and-portability/reading/book
  git ls-files --eol > ../before.txt
  cat -A mixed.txt > ../bytes.txt
  cat ../before.txt ../bytes.txt
```

```task
id: eol-renormalize-the-tree
title: Store every text file with LF
goal: |
  In the lab's `book`, add a top-level `.gitattributes` holding the single line that asks Git to treat a file as text when it looks like text. Then convert what is already stored, so that every text file in the index has LF endings, and commit the attributes file and the conversion together with the message `Normalize line endings`.

  Write `../after.txt` with the line-ending table as it stands once you are finished.
hints:
  - 'The value that asks Git to decide for itself is `auto`, written `* text=auto`.'
  - 'The `git add` option that converts what is in the index, rather than what is on disk, is `--renormalize`.'
  - 'Stage the attributes file too; the rule and the content it requires belong in one commit.'
setup: |
  EOL_DIR=/home/learner/lab/attributes-and-portability/renormalize
  @include shared/eol-start.sh
checks:
  - name: Everything text is stored with LF, and the binary file was left alone
    run: "cat /home/learner/lab/attributes-and-portability/renormalize/after.txt"
    expect: |
      i/lf    w/lf    attr/text=auto        	.gitattributes
      i/-text w/-text attr/text=auto        	logo.png
      i/lf    w/mixed attr/text=auto        	mixed.txt
      i/lf    w/crlf  attr/text=auto        	windows.txt
      i/lf    w/lf    attr/text=auto        	yard.md
  - name: It is one commit, and the tree is clean
    run: "git -C /home/learner/lab/attributes-and-portability/renormalize/book log --oneline --format=%s; git -C /home/learner/lab/attributes-and-portability/renormalize/book status --porcelain | wc -l"
    expect: |
      Normalize line endings
      Start the yard book
      0
  - name: The stored content really changed
    run: "git -C /home/learner/lab/attributes-and-portability/renormalize/book show HEAD:windows.txt | cat -A"
    expect: |
      Stall 1: bread$
      Stall 2: jam$
      Stall 3: cheese$
solution: |
  cd ~/lab/attributes-and-portability/renormalize/book
  printf '* text=auto\n' > .gitattributes
  git add --renormalize .
  git add .gitattributes
  git commit -q -m 'Normalize line endings'
  git ls-files --eol > ../after.txt
  cat ../after.txt
```

```task
id: eol-one-file-with-crlf
title: One file that must keep CRLF
goal: |
  In the lab's `book`, make `windows.txt` check out with CRLF endings in every clone, whatever anybody's local configuration says, while it is still stored with LF. Leave `yard.md` and `mixed.txt` alone. Do not commit anything.

  Prove it: delete `windows.txt`, get it back from the index, and write `../checked-out.txt` with its contents shown so that the line endings are visible.

  Then write `../table.txt` with the line-ending table for `windows.txt` alone.
hints:
  - 'The attribute that chooses the checkout ending is `eol`, and it takes `lf` or `crlf`.'
  - 'There is no need to set `text` as well; asking for an ending implies it.'
  - '`git ls-files --eol` takes a path, after `--`.'
setup: |
  EOL_DIR=/home/learner/lab/attributes-and-portability/keepcrlf
  @include shared/eol-start.sh
checks:
  - name: The checkout produced CRLF
    run: "cat /home/learner/lab/attributes-and-portability/keepcrlf/checked-out.txt"
    expect: |
      Stall 1: bread^M$
      Stall 2: jam^M$
      Stall 3: cheese^M$
  - name: Stored with LF, checked out with CRLF, by the attribute
    run: "cat /home/learner/lab/attributes-and-portability/keepcrlf/table.txt"
    expect: |
      i/lf    w/crlf  attr/text eol=crlf    	windows.txt
  - name: The other two files were left as they were
    run: "cat /home/learner/lab/attributes-and-portability/keepcrlf/table.txt; git -C /home/learner/lab/attributes-and-portability/keepcrlf/book ls-files --eol -- yard.md mixed.txt"
    expect: |
      i/lf    w/crlf  attr/text eol=crlf    	windows.txt
      i/mixed w/mixed attr/                 	mixed.txt
      i/lf    w/lf    attr/                 	yard.md
solution: |
  cd ~/lab/attributes-and-portability/keepcrlf/book
  printf 'windows.txt eol=crlf\n' > .gitattributes
  git add --renormalize windows.txt
  rm windows.txt
  git checkout -- windows.txt
  cat -A windows.txt > ../checked-out.txt
  git ls-files --eol -- windows.txt > ../table.txt
  cat ../checked-out.txt ../table.txt
```

```task
id: eol-refuse-the-lossy-one
title: Refuse a conversion that loses something
goal: |
  In the lab's `book`, set the repository's own configuration so that Git refuses, rather than warns about, a line-ending conversion it could not undo. Then give every text file the `text` attribute and try to stage `mixed.txt`.

  Write `../refused.txt` with everything the attempt printed, standard error included, followed by the exit status on a line of its own in the form `exit 128`.

  Leave the setting in place and `mixed.txt` unstaged.
hints:
  - 'The setting is `core.safecrlf`, and the value that refuses is `true`.'
  - '`2>&1` sends standard error to the same place as standard output.'
  - '`$?` holds the exit status of the command that just finished.'
setup: |
  EOL_DIR=/home/learner/lab/attributes-and-portability/refuse
  @include shared/eol-start.sh
checks:
  - name: Git refused, and said why
    run: "cat /home/learner/lab/attributes-and-portability/refuse/refused.txt"
    expect: |
      fatal: CRLF would be replaced by LF in mixed.txt
      exit 128
  - name: The setting is in the repository's own config
    run: "git -C /home/learner/lab/attributes-and-portability/refuse/book config get --local core.safecrlf"
    expect: |
      true
  - name: And nothing was staged
    run: "cat /home/learner/lab/attributes-and-portability/refuse/refused.txt; git -C /home/learner/lab/attributes-and-portability/refuse/book diff --cached --name-only | wc -l"
    expect: |
      fatal: CRLF would be replaced by LF in mixed.txt
      exit 128
      0
solution: |
  cd ~/lab/attributes-and-portability/refuse/book
  git config set --local core.safecrlf true
  printf '*.txt text\n' > .gitattributes
  git add mixed.txt > ../refused.txt 2>&1
  printf 'exit %s\n' $? >> ../refused.txt
  cat ../refused.txt
```
