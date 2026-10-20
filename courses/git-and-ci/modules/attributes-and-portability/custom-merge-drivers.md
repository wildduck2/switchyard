---
id: custom-merge-drivers
title: "Custom merge drivers"
summary: "When two branches change the same file, Git runs a merge driver over the three versions it has. The default one works on lines, which is right for source code and wrong for a great many other things. This lesson uses the two drivers Git ships besides the default, writes one of its own for a file whose rows mean more than its lines, and ends with the setting that stops a line-ending change from conflicting with everything."
minutes: 80
objectives:
  - "Say which three versions of a file a merge driver is given, and which one it writes"
  - "Switch a path to the built-in `union` and `binary` drivers with `merge=`"
  - "Configure `merge.<name>.driver` and `merge.<name>.name`, and expand `%O`, `%A`, `%B`, `%L` and `%P`"
  - "Report a conflict from a driver with a non-zero exit status, and write the markers yourself"
  - "Label those markers with `%S`, `%X` and `%Y`"
  - "Use `merge.renormalize` so a line-ending difference does not conflict with every line"
  - "Explain why the driver command lives in the config and not in `.gitattributes`"
sources:
  - title: "gitattributes(5), performing a three-way merge"
    url: https://git-scm.com/docs/gitattributes#_performing_a_three_way_merge
  - title: "git-config(1), merge.<driver>.driver"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-mergeltdrivergtdriver
  - title: "git-config(1), merge.renormalize"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-mergerenormalize
resources:
  - title: "gitattributes(5), defining a custom merge driver"
    url: https://git-scm.com/docs/gitattributes#_defining_a_custom_merge_driver
    kind: reference
    note: "Every placeholder, and what Git does with the exit status."
  - title: "git-merge-file(1)"
    url: https://git-scm.com/docs/git-merge-file
    kind: reference
    note: "The three-way merge of three files on their own, which is what a driver replaces and a good way to test one."
  - title: "git-merge(1), --abort and merge strategies"
    url: https://git-scm.com/docs/git-merge
    kind: reference
    note: "Getting back to where you started, which this lesson does after every experiment."
---

## Three files and a result

A merge is not two files being combined. It is three: the version the branches last agreed on, the version on your branch, and the version on theirs. Git works out what each side changed relative to the common ancestor, and if the two sets of changes do not overlap it applies both.

The program that does that work for one file is a **merge driver**. The default one compares lines, which suits anything where a line is a meaningful unit. For a file where it is not — a list whose order does not matter, a format where one line holds the whole document, an image — the line-by-line answer is somewhere between useless and wrong.

Attributes are how a path says which driver it wants. The lab has three files that each want a different one.

```console runnable
$ git log --oneline --graph --all
* 1f20957 The yard opens earlier
| * d28868b The bins are emptied on Monday
|/  
| * 2e0c8ab Damson jam goes up to 3.50
|/  
| * 6b4d3cb Damson jam goes up to 3.25
|/  
* 7de580e Add the cheese stall
| * 2f3be3a Add the honey stall
|/  
* 49b5122 Start the yard book

$ cat prices.csv
stall,item,price
bread,sourdough,4.50
jam,damson,3.00
cheese,tomme,6.00

$ cat CHANGELOG.md
# Changes

- The cheese stall arrives.
- The yard opens at five.
```

Five branches. `main` and `night` have each added a row, a changelog line and a new picture; `dawn` and `dusk` have each set a different price for the same jam; `winsrv` was committed from a machine that writes CRLF.

## What happens with no driver at all

```console runnable
$ git merge night
Auto-merging CHANGELOG.md
CONFLICT (content): Merge conflict in CHANGELOG.md
warning: Cannot merge binary files: logo.png (HEAD vs. night)
Auto-merging logo.png
CONFLICT (content): Merge conflict in logo.png
Auto-merging prices.csv
CONFLICT (content): Merge conflict in prices.csv
Automatic merge failed; fix conflicts and then commit the result.

$ git status --short
UU CHANGELOG.md
UU logo.png
UU prices.csv

$ cat prices.csv
stall,item,price
bread,sourdough,4.50
jam,damson,3.00
<<<<<<< HEAD
cheese,tomme,6.00
=======
honey,heather,5.00
>>>>>>> night

$ cat CHANGELOG.md
# Changes

<<<<<<< HEAD
- The cheese stall arrives.
=======
- The honey stall arrives.
>>>>>>> night
- The yard opens at five.

$ git merge --abort
```

Three files, three conflicts, and only one of them is a real disagreement.

`prices.csv` conflicts because both sides appended a line to the end of the file. As rows they do not clash at all — one is cheese, the other is honey — but as lines they occupy the same position, so Git cannot tell which should come first.

`CHANGELOG.md` conflicts for the same reason one line higher up.

`logo.png` conflicts because Git found a NUL byte, concluded it was binary, and refused to merge it at all. That message — `Cannot merge binary files` — is the built-in `binary` driver's behaviour, chosen automatically.

`git merge --abort` puts everything back, and every experiment in this lesson ends with it.

## Keeping both sides

```console runnable
$ printf "CHANGELOG.md merge=union\n" > .gitattributes

$ git merge night
Auto-merging CHANGELOG.md
warning: Cannot merge binary files: logo.png (HEAD vs. night)
Auto-merging logo.png
CONFLICT (content): Merge conflict in logo.png
Auto-merging prices.csv
CONFLICT (content): Merge conflict in prices.csv
Automatic merge failed; fix conflicts and then commit the result.

$ cat CHANGELOG.md
# Changes

- The cheese stall arrives.
- The honey stall arrives.
- The yard opens at five.

$ git merge --abort
```

`merge=union` is one of the three drivers Git has built in. It takes both sides' versions of every conflicting region and concatenates them, ours first, with no markers and no conflict.

That is exactly right for a changelog, a list of contributors, a set of imports, an append-only ledger. It is exactly wrong for anything where a duplicated line is a bug, because `union` will happily produce one. It never fails, so a file with `merge=union` can never stop a merge — which is the point, and the risk.

## Refusing to merge

```console runnable
$ printf "CHANGELOG.md merge=binary\n" > .gitattributes

$ git merge night
warning: Cannot merge binary files: CHANGELOG.md (HEAD vs. night)
Auto-merging CHANGELOG.md
CONFLICT (content): Merge conflict in CHANGELOG.md
warning: Cannot merge binary files: logo.png (HEAD vs. night)
Auto-merging logo.png
CONFLICT (content): Merge conflict in logo.png
Auto-merging prices.csv
CONFLICT (content): Merge conflict in prices.csv
Automatic merge failed; fix conflicts and then commit the result.

$ git status --short
UU CHANGELOG.md
UU logo.png
UU prices.csv
?? .gitattributes

$ cat CHANGELOG.md
# Changes

- The cheese stall arrives.
- The yard opens at five.

$ git merge --abort
```

`merge=binary` is the second built-in, and this is a plain markdown file. The driver does not look at the content: it declares the file unmergeable, leaves **our** version in the working tree, and records a conflict so that the merge stops and somebody has to choose.

That is the honest answer for a file where a half-merged result would be worse than no merge: a compiled asset, a dump, a document in a format that cannot survive having two edits interleaved. The resolution is `git checkout --ours` or `--theirs` and a human decision.

```quiz
id: merge-union-risk
question: "What is the risk of putting `merge=union` on a file?"
options:
  - text: "It can never report a conflict, so a genuine disagreement is silently merged into both versions"
    correct: true
  - "It discards our side when the branches disagree"
  - "It only works on files under a certain size"
  - "It requires the file to be sorted"
explain: "Good for append-only lists, dangerous for anything where a line appearing twice means something."
```

## A driver of your own

The third built-in is `text`, which is the default. Anything else has to be written, and a merge driver is simply a program.

```console runnable
$ head -27 ~/lab/attributes-and-portability/mergedrivers/tools/merge-prices.py
#!/usr/bin/env python3
"""A merge driver for a price list, one row per stall and item.

Git runs this with the three versions of the file it wants merged, and expects
the result to be written over the second one. The arguments are whatever the
driver's command line asked for; this one asks for %O %A %B %L %P, which is the
common ancestor, our version, their version, the conflict marker size and the
path the file will have in the working tree. Three more are available, %S %X and
%Y, the labels Git writes on its own conflict markers, and this driver uses them
when the command line passes them.

Rows are matched on their first two fields rather than on their position, so two
branches that each added a row, or that changed rows in different places, merge
cleanly however the lines happen to be ordered. A row both sides changed to two
different values is a real disagreement: the driver writes conflict markers for
that row alone and exits non-zero, which is how a merge driver reports a
conflict to Git.
"""
import sys

ancestor, ours, theirs, marker_size, path = sys.argv[1:6]
size = int(marker_size)
# %S %X %Y, if the command line asked for them: the labels Git would have written on the
# conflict markers itself. A driver that is not given them has to invent its own
labels = sys.argv[6:9]
ours_label = labels[1] if len(labels) > 1 else "ours"
theirs_label = labels[2] if len(labels) > 2 else "theirs"

$ tail -n +28 ~/lab/attributes-and-portability/mergedrivers/tools/merge-prices.py


def read(name):
    with open(name) as handle:
        lines = [line.rstrip("\n") for line in handle if line.strip()]
    header = lines[0]
    rows = {}
    for line in lines[1:]:
        rows[",".join(line.split(",")[:2])] = line
    return header, rows


header, base = read(ancestor)
_, mine = read(ours)
_, yours = read(theirs)

out = [header]
clashes = []
for key in sorted(set(base) | set(mine) | set(yours)):
    was, a, b = base.get(key), mine.get(key), yours.get(key)
    if a == b:
        if a is not None:
            out.append(a)
    elif a == was:
        if b is not None:
            out.append(b)
    elif b == was:
        if a is not None:
            out.append(a)
    else:
        clashes.append(key)
        out.append("<" * size + " " + ours_label)
        if a is not None:
            out.append(a)
        out.append("=" * size)
        if b is not None:
            out.append(b)
        out.append(">" * size + " " + theirs_label)

with open(ours, "w") as handle:
    handle.write("\n".join(out) + "\n")

if clashes:
    sys.stderr.write(
        "merge-prices: %s: both sides changed %s\n" % (path, ", ".join(clashes))
    )
    sys.exit(1)
```

Git runs the command once per file that needs merging, with the placeholders expanded:

`%O` is a temporary file holding the common ancestor's version.

`%A` is a temporary file holding our version — **and the file the driver must write its result into**. This is the part people get wrong: there is no standard output to collect, and nothing else is read.

`%B` is a temporary file holding their version.

`%L` is the conflict marker length, normally 7, which a driver writing its own markers should honour.

`%P` is the path the file will have in the working tree, which is for messages; the driver must not write to it.

`%S`, `%X` and `%Y` are the labels Git would have put on its own conflict markers — the ancestor, ours and theirs.

The **exit status** is the whole of the driver's report. Zero means the result in `%A` is a clean merge. Anything else means a conflict: Git keeps the file the driver wrote, marks the path unmerged, and stops.

```console runnable
$ git config set --local merge.prices.name "price list, merged row by row"

$ git config set --local merge.prices.driver "python3 ~/lab/attributes-and-portability/mergedrivers/tools/merge-prices.py %O %A %B %L %P"

$ printf "CHANGELOG.md merge=union\nprices.csv merge=prices\n" > .gitattributes

$ git check-attr merge -- prices.csv CHANGELOG.md logo.png
prices.csv: merge: prices
CHANGELOG.md: merge: union
logo.png: merge: unspecified
```

Two config entries and one attribute. `merge.prices.name` is a human description, used in messages and in `git config` listings; it is optional but it makes a driver findable six months later. `merge.prices.driver` is the command line, and `%` placeholders in it are expanded before it runs.

As with diff drivers, the command lives in the config and the attribute lives in the repository. A `.gitattributes` that arrives in a clone can say `merge=prices`; if your config has no `merge.prices.driver`, Git silently falls back to the default driver rather than running anything. Nobody else's commit can make your machine execute a program.

```console runnable
$ git merge night
Auto-merging CHANGELOG.md
warning: Cannot merge binary files: logo.png (HEAD vs. night)
Auto-merging logo.png
CONFLICT (content): Merge conflict in logo.png
Auto-merging prices.csv
Automatic merge failed; fix conflicts and then commit the result.

$ cat prices.csv
stall,item,price
bread,sourdough,4.50
cheese,tomme,6.00
honey,heather,5.00
jam,damson,3.00

$ git status --short
M  CHANGELOG.md
UU logo.png
M  prices.csv
?? .gitattributes

$ git merge --abort
```

No conflict on `prices.csv`. Both rows are present, the file is sorted by key because that is what this driver does, and `git status` shows it staged rather than unmerged. `logo.png` still conflicts, because nothing was said about it.

```quiz
id: merge-driver-output
question: "Where does a merge driver put the merged result?"
options:
  - text: "It overwrites the file given as %A, our version"
    correct: true
  - "It writes it to standard output"
  - "It writes it to the path given as %P"
  - "It writes a new file and prints the name"
explain: "%A is both an input and the output. Writing to %P instead would clobber the working tree before Git is ready."
```

## Reporting a disagreement

A driver that never fails is a liability. This one fails when both sides changed the same row to different values, which is a disagreement no amount of cleverness can settle.

```console runnable
$ git switch dawn
Switched to branch 'dawn'

$ printf "prices.csv merge=prices\n" > .gitattributes

$ git merge dusk
merge-prices: prices.csv: both sides changed jam,damson
Auto-merging prices.csv
CONFLICT (content): Merge conflict in prices.csv
Automatic merge failed; fix conflicts and then commit the result.

$ cat prices.csv
stall,item,price
bread,sourdough,4.50
cheese,tomme,6.00
<<<<<<< ours
jam,damson,3.25
=======
jam,damson,3.50
>>>>>>> theirs

$ git status --short
UU prices.csv
?? .gitattributes

$ git merge --abort
```

The driver wrote its message to standard error, which Git passed straight through, and exited non-zero. Git then did what it does for any conflict: left the file as the driver wrote it, marked the path `UU`, and stopped the merge.

Notice that the conflict is one row rather than the whole file. That is the advantage of a driver that understands the format — the merge stops on the part that genuinely needs a decision, and everything else is already resolved.

```console runnable
$ git config set --local merge.prices.driver "python3 ~/lab/attributes-and-portability/mergedrivers/tools/merge-prices.py %O %A %B %L %P %S %X %Y"

$ git merge dusk
merge-prices: prices.csv: both sides changed jam,damson
Auto-merging prices.csv
CONFLICT (content): Merge conflict in prices.csv
Automatic merge failed; fix conflicts and then commit the result.

$ cat prices.csv
stall,item,price
bread,sourdough,4.50
cheese,tomme,6.00
<<<<<<< HEAD
jam,damson,3.25
=======
jam,damson,3.50
>>>>>>> dusk

$ git merge --abort

$ rm -f .gitattributes

$ git switch main
Switched to branch 'main'
```

The markers said `ours` and `theirs` because the driver invented those words. Add `%S %X %Y` to the command line and it receives the labels Git itself would have used — here `HEAD` and `dusk` — which is what makes a driver's conflicts look like every other conflict to the tools that read them.

## When every line looks changed

```console runnable
$ git show winsrv:yard.md | cat -A
The yard opens at five.^M$
The gate is locked at nine.^M$
The compost goes out on Thursday.^M$
The bins are emptied on Monday.^M$
The keys live in the office.^M$

$ git merge winsrv
Auto-merging yard.md
CONFLICT (content): Merge conflict in yard.md
Automatic merge failed; fix conflicts and then commit the result.

$ git merge --abort

$ printf "*.md text\n" > .gitattributes

$ git add .gitattributes

$ git commit -q -m "Markdown is text" && git log --oneline -1
17a6d88 Markdown is text

$ git merge winsrv
Auto-merging yard.md
CONFLICT (content): Merge conflict in yard.md
Automatic merge failed; fix conflicts and then commit the result.

$ git merge --abort

$ git config set --local merge.renormalize true

$ git merge winsrv
Auto-merging yard.md
Merge made by the 'ort' strategy.
 yard.md | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)

$ cat -A yard.md
The yard opens at half past four.$
The gate is locked at nine.$
The compost goes out on Thursday.$
The bins are emptied on Monday.$
The keys live in the office.$
```

`winsrv` was committed with CRLF endings. Every line of its `yard.md` differs from every line of ours, so there is nothing for the three-way merge to agree on, and the one real change — a different day for the bins — is buried in a whole-file conflict.

Declaring the file text is necessary but not sufficient: the attribute decides what gets stored from now on, and the commits that already exist are untouched.

`merge.renormalize` is the missing half. With it set, Git runs all three versions through the same conversion the `text` attribute asks for **before** merging them. The CRLF side becomes LF, the two real changes turn out to be four lines apart, and the merge is clean.

This is the companion to the renormalization commit from the previous lesson. Convert the tree, and set `merge.renormalize` while branches that predate the conversion are still in flight.

```quiz
id: merge-renormalize
question: "A colleague's branch was committed with CRLF endings and every merge from it conflicts on every line. You have already added `* text=auto`. What is still missing?"
options:
  - text: "`merge.renormalize`, so the three versions are converted before being compared"
    correct: true
  - "A commit that converts their branch"
  - "`core.autocrlf` set to true"
  - "The `binary` attribute on the affected files"
explain: "The attribute governs new content; renormalize governs how existing commits are read during a merge."
```

## Where that leaves the lab

```console runnable
$ git reset -q --hard HEAD@{1}

$ git log --oneline -1
17a6d88 Markdown is text

$ git status --short

$ git config list --local --name-only | grep merge
merge.prices.name
merge.prices.driver
merge.renormalize
```

The merge is undone, the tree is clean, and the three local config entries are still there — a driver's command and the renormalize setting are machine-local by design.

What to take away. A merge driver gets three files and writes its answer into `%A`; its exit status is how it reports a conflict. `merge=union` keeps both sides and never fails; `merge=binary` refuses and always fails; anything else is `merge.<name>.driver` in your config plus `merge=<name>` on a path. A driver that understands the file can conflict on one row instead of the whole file, and `%S %X %Y` make its markers look like Git's own. And `merge.renormalize` is what keeps a line-ending difference from conflicting with everything.

How the three-way merge reaches its answer in the first place is [[merge-engine]]; resolving the conflicts it does report is [[branches-and-merging]].

## Practice

```task
id: merge-keep-both-entries
title: Keep both changelog entries
goal: |
  In the lab's `book`, on `main`, make `CHANGELOG.md` merge by keeping both sides rather than conflicting, using the built-in driver that does that. Then merge `night`, which will still conflict over the other two files.

  Write `../changelog.txt` with the merged `CHANGELOG.md`, then abort the merge.
hints:
  - 'The driver that concatenates both sides is named after what it does to two sets.'
  - 'Read the file while the merge is still in progress; aborting puts the old one back.'
  - '`git merge --abort` returns the working tree to where it was.'
setup: |
  MERGE_DIR=/home/learner/lab/attributes-and-portability/bothsides
  @include shared/mergedrv-start.sh
checks:
  - name: Both entries survived, in our-then-theirs order
    run: "cat /home/learner/lab/attributes-and-portability/bothsides/changelog.txt"
    expect: |
      # Changes

      - The cheese stall arrives.
      - The honey stall arrives.
      - The yard opens at five.
  - name: The merge was aborted and only the attributes file is left
    run: "cat /home/learner/lab/attributes-and-portability/bothsides/changelog.txt > /dev/null; git -C /home/learner/lab/attributes-and-portability/bothsides/book status --short"
    expect: |
      ?? .gitattributes
solution: |
  cd ~/lab/attributes-and-portability/bothsides/book
  printf 'CHANGELOG.md merge=union\n' > .gitattributes
  git merge night
  cat CHANGELOG.md > ../changelog.txt
  git merge --abort
  cat ../changelog.txt
```

```task
id: merge-install-the-driver
title: Install the price-list driver
goal: |
  The lab folder has a merge driver for `prices.csv` in `tools/merge-prices.py`. In `book`, on `main`, set it up: give it the name `price list, merged row by row`, a command that runs it with `python3` and passes it the ancestor, our version, their version, the marker length and the path, and an attribute that points `prices.csv` at it.

  Then merge `night` and write `../merged.txt` with the resulting `prices.csv`, and `../state.txt` with what `git status --short` says about `prices.csv` alone. Abort the merge afterwards.
hints:
  - 'The two config keys are `merge.<name>.name` and `merge.<name>.driver`; the name after `merge.` is the one the attribute will use.'
  - 'The five placeholders, in that order, are `%O %A %B %L %P`.'
  - '`git status --short -- prices.csv` limits the report to one path.'
setup: |
  MERGE_DIR=/home/learner/lab/attributes-and-portability/pricedriver
  @include shared/mergedrv-start.sh
checks:
  - name: Both rows are there, merged by key
    run: "cat /home/learner/lab/attributes-and-portability/pricedriver/merged.txt"
    expect: |
      stall,item,price
      bread,sourdough,4.50
      cheese,tomme,6.00
      honey,heather,5.00
      jam,damson,3.00
  - name: Git treated it as merged, not conflicted
    run: "cat /home/learner/lab/attributes-and-portability/pricedriver/state.txt"
    expect: |
      M  prices.csv
  - name: The driver has both a name and a command
    run: "cat /home/learner/lab/attributes-and-portability/pricedriver/merged.txt > /dev/null; git -C /home/learner/lab/attributes-and-portability/pricedriver/book config list --local --name-only | grep -c '^merge\\.'"
    expect: |
      2
solution: |
  cd ~/lab/attributes-and-portability/pricedriver/book
  git config set --local merge.prices.name 'price list, merged row by row'
  git config set --local merge.prices.driver 'python3 ~/lab/attributes-and-portability/pricedriver/tools/merge-prices.py %O %A %B %L %P'
  printf 'prices.csv merge=prices\n' > .gitattributes
  git merge night
  cat prices.csv > ../merged.txt
  git status --short -- prices.csv > ../state.txt
  git merge --abort
  cat ../merged.txt ../state.txt
```

```task
id: merge-let-it-fail
title: Let the driver report a conflict
goal: |
  In `book`, switch to `dawn` and set up the same driver for `prices.csv`, this time passing it the three conflict labels as well, so that its markers name the branches rather than the words ours and theirs.

  Merge `dusk`, which changed the same row to a different price. Write `../conflict.txt` with the resulting `prices.csv`, and `../status.txt` with the exit status of the merge on a line of its own in the form `exit 1`. Leave the merge in progress.
hints:
  - 'The three labels are `%S %X %Y`, and they go after the five you already know.'
  - '`$?` holds the exit status of the command that just finished, so read it before running anything else.'
  - 'Do not abort this one; the checks look at the conflicted file.'
setup: |
  MERGE_DIR=/home/learner/lab/attributes-and-portability/clash
  @include shared/mergedrv-start.sh
checks:
  - name: One row conflicted, with the branch names on the markers
    run: "cat /home/learner/lab/attributes-and-portability/clash/conflict.txt"
    expect: |
      stall,item,price
      bread,sourdough,4.50
      cheese,tomme,6.00
      <<<<<<< HEAD
      jam,damson,3.25
      =======
      jam,damson,3.50
      >>>>>>> dusk
  - name: The merge failed, as a conflicted merge should
    run: "cat /home/learner/lab/attributes-and-portability/clash/status.txt"
    expect: |
      exit 1
  - name: And Git has the path marked unmerged
    run: "cat /home/learner/lab/attributes-and-portability/clash/status.txt > /dev/null; git -C /home/learner/lab/attributes-and-portability/clash/book status --short -- prices.csv"
    expect: |
      UU prices.csv
solution: |
  cd ~/lab/attributes-and-portability/clash/book
  git switch dawn
  git config set --local merge.prices.driver 'python3 ~/lab/attributes-and-portability/clash/tools/merge-prices.py %O %A %B %L %P %S %X %Y'
  printf 'prices.csv merge=prices\n' > .gitattributes
  git merge dusk
  printf 'exit %s\n' $? > ../status.txt
  cat prices.csv > ../conflict.txt
  cat ../conflict.txt ../status.txt
```

```task
id: merge-ignore-the-endings
title: Merge across a line-ending change
goal: |
  In `book`, on `main`, merge the `winsrv` branch, which was committed with CRLF line endings. Done naively it conflicts over the whole of `yard.md`, although the two branches changed different lines.

  Make it merge cleanly: declare markdown files text in a committed `.gitattributes` with the message `Markdown is text`, set the repository configuration that converts all three versions before comparing them, and merge. Accept the default merge message.

  Write `../yard.txt` with the merged `yard.md` shown so that its line endings are visible.
hints:
  - 'The attribute is `text`, and it belongs in a commit because it describes the project.'
  - 'The setting that converts before merging is `merge.renormalize`.'
  - '`cat -A` marks the end of every line with a `$`.'
setup: |
  MERGE_DIR=/home/learner/lab/attributes-and-portability/endings
  @include shared/mergedrv-start.sh
checks:
  - name: Both changes are in, with LF endings throughout
    run: "cat /home/learner/lab/attributes-and-portability/endings/yard.txt"
    expect: |
      The yard opens at half past four.$
      The gate is locked at nine.$
      The compost goes out on Thursday.$
      The bins are emptied on Monday.$
      The keys live in the office.$
  - name: The merge commit was made and the tree is clean
    run: "git -C /home/learner/lab/attributes-and-portability/endings/book log --format=%s -1; git -C /home/learner/lab/attributes-and-portability/endings/book status --porcelain | wc -l"
    expect: |
      Merge branch 'winsrv'
      0
  - name: The attributes file is committed, and the setting is local
    run: "git -C /home/learner/lab/attributes-and-portability/endings/book ls-files -- .gitattributes; git -C /home/learner/lab/attributes-and-portability/endings/book config get --local merge.renormalize"
    expect: |
      .gitattributes
      true
solution: |
  cd ~/lab/attributes-and-portability/endings/book
  printf '*.md text\n' > .gitattributes
  git add .gitattributes
  git commit -q -m 'Markdown is text'
  git config set --local merge.renormalize true
  git merge --no-edit winsrv
  cat -A yard.md > ../yard.txt
  cat ../yard.txt
```
