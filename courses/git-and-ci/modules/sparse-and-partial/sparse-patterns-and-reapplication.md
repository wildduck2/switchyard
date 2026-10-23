---
id: sparse-patterns-and-reapplication
title: "Sparse patterns and reapplication"
summary: "Cone mode selects directories; the older pattern mode selects anything a gitignore file could match. This lesson compares the two, then works through the situation sparse checkouts are genuinely awkward in — a merge that conflicts in a file the working tree does not have — and puts the tree back with reapply."
minutes: 90
objectives:
  - "Watch a merge materialise paths that the sparse rules exclude"
  - "Read the three unmerged stages of an out-of-cone conflict in the index"
  - "See why `git sparse-checkout reapply` leaves unmerged paths alone"
  - "Understand why `git add` refuses a path outside the sparse definition, and what `--sparse` does"
  - "Resolve the conflict, commit it, and restore the narrow tree"
  - "Write raw patterns with `git sparse-checkout set --no-cone --stdin`"
  - "Exclude a single file with a negative pattern, which cone mode cannot do"
  - "Switch back to cone mode and know what changed"
sources:
  - title: "git-sparse-checkout(1), non-cone problems"
    url: https://git-scm.com/docs/git-sparse-checkout#_non_cone_problems
  - title: "git-add(1), --sparse"
    url: https://git-scm.com/docs/git-add#Documentation/git-add.txt---sparse
  - title: "gitignore(5), pattern format"
    url: https://git-scm.com/docs/gitignore#_pattern_format
resources:
  - title: "git-sparse-checkout(1), reapply"
    url: https://git-scm.com/docs/git-sparse-checkout#Documentation/git-sparse-checkout.txt-reapply
    kind: reference
    note: "What reapply recomputes, and the cases it deliberately refuses to touch."
  - title: "git-status(1), short format"
    url: https://git-scm.com/docs/git-status#_short_format
    kind: reference
    note: "The two status columns, including the unmerged combinations."
---

## Two files that will not merge

The repository is the one from the previous lesson, with one addition: two branches that changed the same line of `docs/handbook.md`.

```console runnable
$ cd ~/lab/sparse-and-partial/patterns/book

$ git log --oneline --graph --all
* 0be39ad docs: the day shift keeps the keys
| * 30621e2 docs: the night shift keeps the keys
|/  
* 2aeefac yard: note the compost day
* 315b2e5 tools: sweep and count
* 456793b docs: the handbook and the numbers
* 9d01ec6 bakery: ovens, flour and two recipes
* c1e8179 yard: opening and locking
* ece72ea book: start the yard book

$ cat docs/handbook.md
How the yard runs, for new hands.
Day shift keeps the keys.
```

A fork, and a line each. Merging them will conflict — which would be unremarkable, except for what we are about to do to the working tree.

```console runnable
$ git sparse-checkout set yard

$ ls
README.md
yard

$ git sparse-checkout list
yard
```

`docs` is not on disk any more. Now merge.

```console runnable
$ git merge nightwork
Auto-merging docs/handbook.md
CONFLICT (content): Merge conflict in docs/handbook.md
Automatic merge failed; fix conflicts and then commit the result.
```

## What a merge does to the paths it is not supposed to touch

```console runnable
$ ls
README.md
docs
yard

$ git status --short
M  bakery/ovens.md
UU docs/handbook.md

$ git ls-files -t | grep -v "^H"
S bakery/flour.md
S bakery/ovens.md
S bakery/recipes/bread.md
S bakery/recipes/buns.md
M docs/handbook.md
M docs/handbook.md
M docs/handbook.md
S docs/numbers.md
S tools/count.sh
S tools/sweep.sh
```

`docs` is back.

Git had no choice. A merge has to produce a result for every path both sides touched, and it cannot write a conflict into a file it refuses to create. So the sparse rules lose: paths involved in the merge are written out, and the working tree is temporarily wider than the rules say.

Two different things happened, and the status line for each is worth reading slowly.

`bakery/ovens.md` merged cleanly — only the other branch changed it — so Git updated the index and left the file skipped. The status column says `M` in the first position, meaning staged, and the file is still not on disk. A staged change to a file you cannot see is a strange object, and it is exactly what a sparse checkout is for.

`docs/handbook.md` conflicted, so it had to be written out with markers for a human to fix.

```console runnable
$ cat docs/handbook.md
How the yard runs, for new hands.
<<<<<<< HEAD
Day shift keeps the keys.
=======
Night shift keeps the keys.
>>>>>>> nightwork
```

In the index the same path now has three entries, which is what `M` three times means in `git ls-files -t`: the merge base, our side and theirs. [[merge-engine]] takes that structure apart properly.

```console runnable
$ git sparse-checkout reapply
warning: The following paths are unmerged and were left despite sparse patterns:
	docs/handbook.md

After fixing the above paths, you may want to run `git sparse-checkout reapply`.
```

`reapply` is the command that re-evaluates the rules and puts the tree back the way they describe. Here it declines, says exactly which path it left alone, and exits successfully.

That is the right behaviour. Removing a file with an unresolved conflict in it would destroy work that exists nowhere else — the conflicted content is not in any commit.

## The refusal that catches everybody

Resolve the conflict the ordinary way, by writing the file you want, and then stage it:

```console runnable
$ printf "%s\n" "How the yard runs, for new hands." "Day shift keeps the keys." "Night shift keeps the keys." > docs/handbook.md

$ git add docs/handbook.md
The following paths and/or pathspecs matched paths that exist
outside of your sparse-checkout definition, so will not be
updated in the index:
docs/handbook.md
hint: If you intend to update such entries, try one of the following:
hint: * Use the --sparse option.
hint: * Disable or modify the sparsity rules.
hint: Disable this message with "git config set advice.updateSparsePath false"

$ git status --short
M  bakery/ovens.md
UU docs/handbook.md
```

Read it carefully, because the wording is easy to skim past. Git did not fail to find the file. It found it, saw that the path is outside the sparse definition, and **declined to update the index for it**. The status is unchanged: still `UU`.

The reasoning is consistent with everything else here. The sparse rules say this path is not yours to be working on; a tool that quietly recorded changes to it would make the rules meaningless. The hint is the way through.

```console runnable
$ git add --sparse docs/handbook.md

$ git status --short
M  bakery/ovens.md
M  docs/handbook.md
```

`--sparse` says: I know, do it anyway. The path is staged, the conflict is resolved.

```console runnable
$ git commit -q -m "docs: both shifts keep the keys"

$ git status --short

$ ls
README.md
docs
yard
```

The commit goes through, and `docs` is still on disk — nothing has removed it. A merge leaves the tree wide, and it stays that way until you ask for it back.

```console runnable
$ git sparse-checkout reapply

$ ls
README.md
yard

$ git ls-files -t | grep -v "^H"
S bakery/flour.md
S bakery/ovens.md
S bakery/recipes/bread.md
S bakery/recipes/buns.md
S docs/handbook.md
S docs/numbers.md
S tools/count.sh
S tools/sweep.sh
```

Now reapply has nothing to object to. Eight paths go back to `S` and the working tree is narrow again. That is the loop worth remembering: **merge, resolve with `--sparse`, commit, reapply.**

## Patterns without the cone

Cone mode is a restriction, and it is a deliberate one: whole directories only, so that Git can answer which-files-are-in questions by walking directories rather than testing every path against a pattern list. The older mode has no such restriction.

```console runnable
$ printf "%s\n" "/docs/" "/tools/" | git sparse-checkout set --no-cone --stdin

$ git config get core.sparseCheckoutCone
false

$ git sparse-checkout list
/docs/
/tools/

$ ls
docs
tools
```

Note what is **not** there: `README.md`. Cone mode keeps the top-level files for you as a starting rule. Raw patterns keep exactly what they say and nothing else, and `/docs/` says nothing about files at the top.

```console runnable
$ printf '%s\n' '/*.md' '/yard/' '!/yard/gate.md' | git sparse-checkout set --no-cone --stdin

$ git sparse-checkout list
/*.md
/yard/
!/yard/gate.md

$ ls
README.md
yard

$ ls yard
open.md
```

Here is what the restriction costs. These are gitignore patterns: `/*.md` takes the top-level Markdown files, `/yard/` takes the directory, and `!/yard/gate.md` then takes one file back out. Cone mode cannot express that last line at any price.

The price of being able to is paid on every command that has to decide whether a path is in or out, because now each one has to be matched against the pattern list in order, last match winning. On a large repository that cost is the reason cone mode exists — and the reason the sparse index, in the next lesson, only works in cone mode.

```console runnable
$ git sparse-checkout set --cone yard

$ git config get core.sparseCheckoutCone
true

$ git sparse-checkout list
yard

$ ls
README.md
yard
```

Switching back is one command, and `core.sparseCheckoutCone` goes with it. The patterns were replaced, not merged: the negative rule is gone, and `yard` is a cone selection again.

```console runnable
$ git status --short

$ git log --oneline -3
fc20f1a docs: both shifts keep the keys
0be39ad docs: the day shift keeps the keys
30621e2 docs: the night shift keeps the keys
```

A clean tree, a merge commit's worth of history, and `docs` quietly skipped. [[monorepo-operations]] is where these controls stop being a curiosity and start being how people work.

## Practice

```task
id: patterns-merge-into-a-narrow-tree
title: Merge into a narrow tree and look at the damage
goal: |
  In the lab, work in `book`. Narrow the checkout to `yard`, then merge `nightwork`. It will conflict. Do not resolve it.

  Record what the merge did: write `git status --short` into `../merged.txt` and the top-level listing into `../tree.txt`.
hints:
  - 'The merge fails with a conflict; that is expected, and the recording comes after it.'
  - 'A merge has to write out the paths it touches, whatever the sparse rules say.'
  - '`git ls-files -t` marks an unmerged path once for each stage it holds.'
checks:
  - name: The merge staged one file and conflicted in another
    run: "cat /home/learner/lab/sparse-and-partial/merging/merged.txt"
    expect: |
      M  bakery/ovens.md
      UU docs/handbook.md
  - name: And pulled a whole directory back onto the disk
    run: "cat /home/learner/lab/sparse-and-partial/merging/tree.txt"
    expect: |
      README.md
      docs
      yard
  - name: The conflict is written out in full
    run: "cat /home/learner/lab/sparse-and-partial/merging/book/docs/handbook.md"
    expect: |
      How the yard runs, for new hands.
      <<<<<<< HEAD
      Day shift keeps the keys.
      =======
      Night shift keeps the keys.
      >>>>>>> nightwork
  - name: With three stages of it in the index
    run: "cd /home/learner/lab/sparse-and-partial/merging/book && git ls-files -t | grep -c '^M'"
    expect: "3"
setup: |
  PATT_DIR=/home/learner/lab/sparse-and-partial/merging
  @include shared/patterns-start.sh
solution: |
  cd ~/lab/sparse-and-partial/merging/book
  git sparse-checkout set yard
  git merge nightwork
  git status --short > ../merged.txt
  ls > ../tree.txt
  cat ../merged.txt
  cat ../tree.txt
```

```task
id: patterns-resolve-outside-the-cone
title: Resolve a conflict in a file you cannot see
goal: |
  In the lab, work in `book`. Narrow the checkout to `yard`, merge `nightwork`, and resolve the conflict so that `docs/handbook.md` holds these three lines, in this order:

  `How the yard runs, for new hands.`, `Day shift keeps the keys.`, `Night shift keeps the keys.`

  Commit the merge with the message `docs: both shifts keep the keys`, then put the working tree back to the narrow one the rules describe.
hints:
  - 'A plain `git add` will be refused for this path; read what the hint suggests.'
  - 'The merge leaves the tree wide even after the commit.'
  - '`git sparse-checkout reapply` is what narrows it again.'
checks:
  - name: The merge is committed
    run: "cd /home/learner/lab/sparse-and-partial/resolving/book && git log -1 --format=%s"
    expect: "docs: both shifts keep the keys"
  - name: With both lines recorded
    run: "cd /home/learner/lab/sparse-and-partial/resolving/book && git show HEAD:docs/handbook.md"
    expect: |
      How the yard runs, for new hands.
      Day shift keeps the keys.
      Night shift keeps the keys.
  - name: And the tree is narrow again
    run: "ls /home/learner/lab/sparse-and-partial/resolving/book"
    expect: |
      README.md
      yard
  - name: With eight paths skipped
    run: "cd /home/learner/lab/sparse-and-partial/resolving/book && git ls-files -t | grep -c '^S'"
    expect: "8"
setup: |
  PATT_DIR=/home/learner/lab/sparse-and-partial/resolving
  @include shared/patterns-start.sh
solution: |
  cd ~/lab/sparse-and-partial/resolving/book
  git sparse-checkout set yard
  git merge nightwork
  printf "%s\n" "How the yard runs, for new hands." "Day shift keeps the keys." "Night shift keeps the keys." > docs/handbook.md
  git add --sparse docs/handbook.md
  git commit -q -m "docs: both shifts keep the keys"
  git sparse-checkout reapply
  ls
```

```task
id: patterns-use-raw-patterns
title: Select with raw patterns
goal: |
  In the lab, work in `book`. Leave cone mode behind: set the sparse patterns from standard input to exactly `/docs/` and `/tools/`, in that order, and nothing else.
hints:
  - '`git sparse-checkout set --no-cone --stdin` reads one pattern per line.'
  - '`printf` with several arguments and one `%s\n` writes them as separate lines.'
  - 'Raw patterns keep exactly what they name — no top-level files come along.'
checks:
  - name: Only the two directories are on disk, and not the top-level file
    run: "ls /home/learner/lab/sparse-and-partial/listing/book"
    expect: |
      docs
      tools
  - name: The patterns are stored as written
    run: "cd /home/learner/lab/sparse-and-partial/listing/book && git sparse-checkout list"
    expect: |
      /docs/
      /tools/
  - name: Cone mode is off
    run: "cd /home/learner/lab/sparse-and-partial/listing/book && git config get core.sparseCheckoutCone"
    expect: "false"
  - name: Seven paths are skipped
    run: "cd /home/learner/lab/sparse-and-partial/listing/book && git ls-files -t | grep -c '^S'"
    expect: "7"
setup: |
  PATT_DIR=/home/learner/lab/sparse-and-partial/listing
  @include shared/patterns-start.sh
solution: |
  cd ~/lab/sparse-and-partial/listing/book
  printf "%s\n" "/docs/" "/tools/" | git sparse-checkout set --no-cone --stdin
  git sparse-checkout list
  ls
```

```task
id: patterns-exclude-one-file
title: Keep a directory but leave one file out
goal: |
  In the lab, work in `book`. Using raw patterns, arrange a working tree that holds the top-level Markdown files and the `yard` directory — except for `yard/gate.md`, which must not be on disk.

  Use exactly three patterns, in this order: the top-level Markdown files, the directory, then the exclusion.
hints:
  - 'These are gitignore patterns: `/*.md` matches Markdown files at the top level only.'
  - 'A leading exclamation mark takes a path back out again. Write that pattern in single quotes: the shell reads a bare exclamation mark as a history reference.'
  - 'Order matters: the last pattern that matches a path decides.'
checks:
  - name: The top-level file and the directory are there
    run: "ls /home/learner/lab/sparse-and-partial/excluding/book"
    expect: |
      README.md
      yard
  - name: But one file inside it is not
    run: "ls /home/learner/lab/sparse-and-partial/excluding/book/yard"
    expect: "open.md"
  - name: The three patterns are in order
    run: "cd /home/learner/lab/sparse-and-partial/excluding/book && git sparse-checkout list"
    expect: |
      /*.md
      /yard/
      !/yard/gate.md
  - name: Nine paths are skipped, gate.md among them
    run: "cd /home/learner/lab/sparse-and-partial/excluding/book && git ls-files -t | grep -c '^S'"
    expect: "9"
setup: |
  PATT_DIR=/home/learner/lab/sparse-and-partial/excluding
  @include shared/patterns-start.sh
solution: |
  cd ~/lab/sparse-and-partial/excluding/book
  printf '%s\n' '/*.md' '/yard/' '!/yard/gate.md' | git sparse-checkout set --no-cone --stdin
  git sparse-checkout list
  ls
  ls yard
```

## Check yourself

```quiz
id: patterns-add-refused
question: "`git add docs/handbook.md` prints that the path is outside the sparse-checkout definition and will not be updated in the index. What is the right response?"
options:
  - id: a
    text: "Disable the sparse checkout, stage the file, and turn it back on."
  - id: b
    text: "Stage it with `git add --sparse`, which says you mean to touch a path the rules exclude."
    correct: true
  - id: c
    text: "Delete the file; it should not be there."
  - id: d
    text: "Run `git sparse-checkout reapply` first, then stage it."
explanation: "The refusal is a guard, not a failure: it stops a tool from quietly recording changes to paths the rules say you are not working on. `--sparse` is the way to say it was deliberate. Reapply would not help — it leaves unmerged paths alone precisely so this content is not lost."
```

```quiz
id: patterns-merge-materialises
question: "A merge in a sparse checkout touches a file outside the cone. What happens to that file?"
options:
  - id: a
    text: "The merge refuses to start until the sparse rules are widened."
  - id: b
    text: "The merge skips the path and records the result in the index only."
  - id: c
    text: "A clean merge updates the index and leaves the file skipped; a conflicting one is written out to disk so it can be resolved."
    correct: true
  - id: d
    text: "The merge writes every path it touches to disk, conflicting or not."
explanation: "Only the conflict forces a file onto the disk, because a conflict needs a human and a human needs the file. The clean merge in the same operation stays staged and invisible — a change to a file that is not on disk."
```

```quiz
id: patterns-reapply-unmerged
question: "`git sparse-checkout reapply` runs while a conflict is unresolved. What does it do with the conflicted path?"
options:
  - id: a
    text: "Removes it, since the rules exclude it."
  - id: b
    text: "Leaves it in place, names it in a warning, and exits successfully."
    correct: true
  - id: c
    text: "Refuses to run at all until the conflict is resolved."
  - id: d
    text: "Resolves the conflict in favour of the index."
explanation: "The conflicted content is in no commit. Removing the file would destroy it, so reapply does everything else it can, says which path it skipped, and suggests running it again afterwards."
```

```quiz
id: patterns-cone-vs-raw
question: "What can raw patterns do that cone mode cannot?"
options:
  - id: a
    text: "Select more than one directory."
  - id: b
    text: "Select a directory nested inside another."
  - id: c
    text: "Exclude a single file from a directory that is otherwise kept."
    correct: true
  - id: d
    text: "Keep the files at the top level of the repository."
explanation: "Cone mode selects whole directories and always keeps the top-level files, which is what lets Git decide membership by walking directories. Raw patterns are gitignore patterns with negations, matched in order against every path — more expressive, and more expensive on every command that has to ask."
```
