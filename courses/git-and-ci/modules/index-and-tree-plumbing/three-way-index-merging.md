---
id: three-way-index-merging
title: "Three-way index merging"
summary: "A merge is three trees read into one index, a file-level merge for every path that both sides touched, and a commit with two parents. This lesson performs one that way, with `git read-tree -m`, `git merge-file` and `git merge-index git-merge-one-file`, in an index and a working tree of its own — so the repository it merges is never touched until the last command names the result."
minutes: 100
objectives:
  - "Find the three inputs of a merge: the merge base, ours and theirs"
  - "Read three trees into one index with `git read-tree -m` and read the stages it leaves"
  - "Explain which paths `read-tree -m` resolves by itself and which it cannot"
  - "Watch `git write-tree` refuse an index with unmerged entries"
  - "Merge one file three ways with `git merge-file`, and read its exit status"
  - "Label the conflict markers with `-L` and show the base with `--diff3`"
  - "Pick a side with `--ours`, `--theirs` or `--union`"
  - "Run `git merge-index -o git-merge-one-file -a` over an isolated index and working tree"
  - "Resolve what is left, write the tree, and make a two-parent commit from it"
  - "Recognise the `not uptodate` refusal and what it is protecting"
sources:
  - title: "git-read-tree(1)"
    url: https://git-scm.com/docs/git-read-tree
  - title: "git-merge-file(1)"
    url: https://git-scm.com/docs/git-merge-file
  - title: "git-merge-index(1)"
    url: https://git-scm.com/docs/git-merge-index
resources:
  - title: "git-merge-one-file(1)"
    url: https://git-scm.com/docs/git-merge-one-file
    kind: reference
    note: "The helper `merge-index` runs, and the seven arguments it is handed."
  - title: "Git Internals — Plumbing and Porcelain"
    url: https://git-scm.com/book/en/v2/Git-Internals-Plumbing-and-Porcelain
    kind: article
    note: "Where `git merge` stops being one command."
---

## Three inputs

Every three-way merge has three inputs: the common ancestor, our side and their side. Two branches here have diverged, and between them they cover every case the machinery has to deal with.

```console runnable
$ git log --oneline --all
4975a6f book: an earlier yard, a blue gate, cakes
fdbf804 night: a later mill, a red gate, new notes
c2f9823 book: the opening page

$ git ls-tree -r main
100644 blob 5b1b07f13e2bb7415e817f71692cb426264fee55	bakery/cakes.md
100644 blob 9fd6fc71c94960b11061a29974d92a53965021af	gate.md
100644 blob 6d8d08acd9e8ec699393bc4b574ab882681c8bd1	hours.md
100644 blob 724ae128765646bb6e018c8971c1c9565417bbb9	notes.md

$ git ls-tree -r night
100644 blob 69863b09b0e5e6fbad66c7eeacdcfd03967f740a	gate.md
100644 blob 50a4300bb715da50d4f1ba17252208df19f88bbd	hours.md
100644 blob 2148478df22906f69a64779d296068842ed431c3	notes.md
```

`notes.md` changed on their side only. `bakery/cakes.md` exists on our side only. `hours.md` changed on both sides, in different lines. `gate.md` changed on both sides, in the same line. The first two have obvious answers, the third has a mechanical answer, and the fourth has no answer at all.

```console runnable
$ B=$(git merge-base main night)

$ echo $B
c2f9823824cc034e1b06747820a3a291b11d4f86

$ git ls-tree -r $B
100644 blob 0b7b888e7f4f1a7c3ac8176b45e89c31b11b1fdb	gate.md
100644 blob 11b54b57c7e5e5a34d374465958e8809a71f9a55	hours.md
100644 blob 724ae128765646bb6e018c8971c1c9565417bbb9	notes.md
```

`git merge-base` is the third input, and it is computed, not stored: it is the best common ancestor of the two commits. Everything below compares against that tree.

## Three trees into one index

```console runnable
$ GIT_INDEX_FILE=../m git read-tree -m $B main night

$ GIT_INDEX_FILE=../m git ls-files --stage
100644 5b1b07f13e2bb7415e817f71692cb426264fee55 0	bakery/cakes.md
100644 0b7b888e7f4f1a7c3ac8176b45e89c31b11b1fdb 1	gate.md
100644 9fd6fc71c94960b11061a29974d92a53965021af 2	gate.md
100644 69863b09b0e5e6fbad66c7eeacdcfd03967f740a 3	gate.md
100644 11b54b57c7e5e5a34d374465958e8809a71f9a55 1	hours.md
100644 6d8d08acd9e8ec699393bc4b574ab882681c8bd1 2	hours.md
100644 50a4300bb715da50d4f1ba17252208df19f88bbd 3	hours.md
100644 2148478df22906f69a64779d296068842ed431c3 0	notes.md

$ GIT_INDEX_FILE=../m git ls-files -u
100644 0b7b888e7f4f1a7c3ac8176b45e89c31b11b1fdb 1	gate.md
100644 9fd6fc71c94960b11061a29974d92a53965021af 2	gate.md
100644 69863b09b0e5e6fbad66c7eeacdcfd03967f740a 3	gate.md
100644 11b54b57c7e5e5a34d374465958e8809a71f9a55 1	hours.md
100644 6d8d08acd9e8ec699393bc4b574ab882681c8bd1 2	hours.md
100644 50a4300bb715da50d4f1ba17252208df19f88bbd 3	hours.md
```

`git read-tree -m` with three trees is the merge. It walked the three of them together and, for each path, did what it could:

- `notes.md`: unchanged on our side, changed on theirs, so their version wins and it goes in at **stage 0** — resolved.
- `bakery/cakes.md`: absent from the base and from theirs, present on ours, so ours goes in at stage 0.
- `hours.md` and `gate.md`: changed on both sides, so `read-tree` does not even look at the content. It writes all three versions, at **stages 1, 2 and 3** — base, ours, theirs — and leaves them for someone else.

That is the whole of `read-tree -m`'s cleverness, and it is deliberately shallow: it compares object names, never bytes. A path whose two sides have the same object name is not a conflict; anything else both sides touched is one. Rename detection, directory renames and the rest of what [[merge-engine]] does are built on top of this, not inside it.

`GIT_INDEX_FILE=../m` kept all of it out of the repository's own index. Nothing in the working tree has changed and `git status` would still be clean.

```console runnable
$ GIT_INDEX_FILE=../m git write-tree
gate.md: unmerged (0b7b888e7f4f1a7c3ac8176b45e89c31b11b1fdb)
gate.md: unmerged (9fd6fc71c94960b11061a29974d92a53965021af)
gate.md: unmerged (69863b09b0e5e6fbad66c7eeacdcfd03967f740a)
hours.md: unmerged (11b54b57c7e5e5a34d374465958e8809a71f9a55)
hours.md: unmerged (6d8d08acd9e8ec699393bc4b574ab882681c8bd1)
hours.md: unmerged (50a4300bb715da50d4f1ba17252208df19f88bbd)
fatal: git-write-tree: error building trees
```

And an index with unmerged entries cannot become a tree. `git write-tree` names each offending entry and refuses with exit status 128. That refusal is the invariant the whole design rests on: a commit cannot contain a conflict, because a tree has no room to store one.

## Merging one file

```console runnable
$ git cat-file -p ${B}:hours.md > ../base-hours

$ git cat-file -p main:hours.md > ../ours-hours

$ git cat-file -p night:hours.md > ../theirs-hours

$ git merge-file -p ../ours-hours ../base-hours ../theirs-hours
The yard opens at four.
The bakery opens at six.
The mill opens at eight.
```

`git merge-file` takes three *files* — ours, base, theirs, in that order — and merges them with the same algorithm `diff3` uses. Our change to the first line and their change to the third do not overlap, so both survive, and the exit status is 0.

Note the argument order: ours first, base in the middle. It reads oddly until you remember that the first file is the one `merge-file` would write into if you left off `-p`.

```console runnable
$ git cat-file -p ${B}:gate.md > ../base-gate

$ git cat-file -p main:gate.md > ../ours-gate

$ git cat-file -p night:gate.md > ../theirs-gate

$ git merge-file -p ../ours-gate ../base-gate ../theirs-gate
<<<<<<< ../ours-gate
The gate is painted blue.
=======
The gate is painted red.
>>>>>>> ../theirs-gate
```

Changes to the same line cannot both survive. `merge-file` writes conflict markers and exits with the **number of conflicts** — 1 here — which is its whole reporting mechanism. An exit status above 127 means something else went wrong.

The markers are labelled with the file names it was given, which inside a script are temporary files with unhelpful names.

```console runnable
$ git merge-file -p -L ours -L base -L theirs ../ours-gate ../base-gate ../theirs-gate
<<<<<<< ours
The gate is painted blue.
=======
The gate is painted red.
>>>>>>> theirs

$ git merge-file -p --diff3 -L ours -L base -L theirs ../ours-gate ../base-gate ../theirs-gate
<<<<<<< ours
The gate is painted blue.
||||||| base
The gate is painted green.
=======
The gate is painted red.
>>>>>>> theirs
```

`-L` fixes that: three labels, in the same order as the three files. `--diff3` adds the base between them, so you can see not just what the two sides say but what they both changed *from* — which is usually the fastest way to work out which one is right.

```console runnable
$ git merge-file -p --ours ../ours-gate ../base-gate ../theirs-gate
The gate is painted blue.

$ git merge-file -p --theirs ../ours-gate ../base-gate ../theirs-gate
The gate is painted red.

$ git merge-file -p --union ../ours-gate ../base-gate ../theirs-gate
The gate is painted blue.
The gate is painted red.
```

And when a human is not available, `--ours`, `--theirs` and `--union` resolve every conflict hunk mechanically instead of marking it. These are what the `ours`, `theirs` and `union` merge drivers in `.gitattributes` are made of — [[attributes-and-portability]] is where you tell Git to use them for a path.

## Doing the whole thing in a sandbox

`git merge-index` runs a program once per unmerged path, handing it the three object names, the path and the three modes. `git-merge-one-file` is the program Git ships for that: it unpacks the three blobs, runs `git merge-file`, writes the result into the working tree and — when the merge came out clean — stages it.

Which means it needs a working tree. So give it one that is not yours:

```console runnable
$ mkdir ../work

$ cd ../work

$ export GIT_DIR=../book/.git

$ export GIT_WORK_TREE=.

$ export GIT_INDEX_FILE=../m

$ git checkout-index -a -f

$ ls
bakery
notes.md
```

Three environment variables and an empty directory. `GIT_DIR` says which repository, `GIT_WORK_TREE` says which directory the files go in, `GIT_INDEX_FILE` says which index to use — and none of them is the repository's own. `git checkout-index -a -f` populated the sandbox with everything the index could write, which is the two resolved paths only: unmerged entries have no single content, so they are skipped.

```console runnable
$ git merge-index -o git-merge-one-file -a
Auto-merging gate.md
ERROR: content conflict in gate.md
Auto-merging hours.md
fatal: merge program failed

$ ls
bakery
gate.md
hours.md
notes.md

$ cat hours.md
The yard opens at four.
The bakery opens at six.
The mill opens at eight.

$ cat gate.md
<<<<<<< .merge_file_cLqYbV
The gate is painted blue.
=======
The gate is painted red.
>>>>>>> .merge_file_THYQYY

$ git ls-files -u
100644 0b7b888e7f4f1a7c3ac8176b45e89c31b11b1fdb 1	gate.md
100644 9fd6fc71c94960b11061a29974d92a53965021af 2	gate.md
100644 69863b09b0e5e6fbad66c7eeacdcfd03967f740a 3	gate.md
```

`-a` means every unmerged path, and `-o` means carry on past a failure instead of stopping at the first. Both ran: `hours.md` merged cleanly and was written **and staged** — it is at stage 0 now and gone from `git ls-files -u` — while `gate.md` conflicted, was written with markers, and kept its three stages. `merge-index` then exits 128 with `fatal: merge program failed`, because at least one path failed.

That is the state `git merge` leaves you in after a conflict, assembled from parts.

```console runnable
$ git checkout-index --stage=2 -f gate.md

$ cat gate.md
The gate is painted blue.

$ git update-index --add gate.md

$ git ls-files -u

$ git write-tree
c513735fed466c07394f6aa3957b60a594ff4afc
```

Resolving is two commands per path: put the content you want in the file, then stage it. `git update-index --add` replaces the three stage entries with one at stage 0, `git ls-files -u` goes quiet, and now `git write-tree` has a tree to build.

```console runnable
$ GIT_AUTHOR_DATE="2026-09-05T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-05T07:00:00+00:00" git commit-tree c513735fed466c07394f6aa3957b60a594ff4afc -p main -p night -m "book: the night merged in"
3e4a4082187f75c9ed9a14ccc59e7414d47ba360

$ git update-ref refs/heads/merged 3e4a4082187f75c9ed9a14ccc59e7414d47ba360

$ git cat-file -p merged
tree c513735fed466c07394f6aa3957b60a594ff4afc
parent 4975a6f29a22a7fe58accef4302ff20f8cdceda0
parent fdbf804e8e078f3a6f497716f1f21b4744b6f6f7
author Day Baker <day@yard.example> 1788591600 +0000
committer Day Baker <day@yard.example> 1788591600 +0000

book: the night merged in
```

Two parents, in order: ours first, theirs second. That is a merge commit, and there is nothing else to a merge commit: the object is a tree, some parents, two identities and a message, exactly as it was three lessons ago.

```console runnable
$ unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE

$ cd ../book

$ git status --short

$ git ls-files -u

$ cat hours.md
The yard opens at four.
The bakery opens at six.
The mill opens at seven.

$ git log --oneline --all
3e4a408 book: the night merged in
4975a6f book: an earlier yard, a blue gate, cakes
fdbf804 night: a later mill, a red gate, new notes
c2f9823 book: the opening page
```

And the repository's own index, working tree and branch are exactly as they were. The merge happened beside them and only the last command, `git update-ref`, wrote anything into the repository that anybody else can see. This is how a server merges a pull request without a checkout, and how a tool can offer you a preview of a merge you have not agreed to yet.

## What `read-tree -m` insists on

```console runnable
$ GIT_INDEX_FILE=../bad git read-tree -m main

$ GIT_INDEX_FILE=../bad git ls-files --stage
100644 5b1b07f13e2bb7415e817f71692cb426264fee55 0	bakery/cakes.md
100644 9fd6fc71c94960b11061a29974d92a53965021af 0	gate.md
100644 6d8d08acd9e8ec699393bc4b574ab882681c8bd1 0	hours.md
100644 724ae128765646bb6e018c8971c1c9565417bbb9 0	notes.md

$ GIT_INDEX_FILE=../bad git read-tree -m $B main night
error: Entry 'gate.md' not uptodate. Cannot merge.
```

A three-way `read-tree -m` refuses to run against an index whose entries are not up to date with respect to the working tree, with `error: Entry 'gate.md' not uptodate. Cannot merge.` and exit status 128. The index here was filled from a tree a moment ago and has no stat information at all, so every entry looks suspicious.

The protection is real: `read-tree -m` is allowed to overwrite working-tree files when it is used with `-u`, and it will not do that while there is any chance those files hold work nobody has saved. The way out is the one used above — give it an index that starts empty, in a directory of its own, where there is nothing to lose.

## Practice

```task
id: merge3-stage-the-three-trees
title: Read three trees into one index
goal: |
  Work in `~/lab/index-and-tree-plumbing/mergestages/book`, where `main` and `night` have diverged.

  Using an index of your own at `../m` — never the repository's — read the merge base, `main` and `night` into it, and then write three files beside the book:

  - `../unmerged.txt`: everything `git ls-files -u` reports from that index;
  - `../resolved.txt`: just the paths that came out at stage 0, one per line, in the order the index lists them;
  - `../refusal.txt`: the last line `git write-tree` prints when you point it at that index.
hints:
  - '`git merge-base main night` is the third tree.'
  - '`GIT_INDEX_FILE=../m git read-tree -m <base> main night` does the merge.'
  - 'Stage 0 is the third field of `git ls-files --stage`; `awk` can pick the rows and print the fourth.'
checks:
  - name: The two paths nobody could resolve
    run: "cd /home/learner/lab/index-and-tree-plumbing/mergestages && cat unmerged.txt"
    expect: |
      100644 0b7b888e7f4f1a7c3ac8176b45e89c31b11b1fdb 1	gate.md
      100644 9fd6fc71c94960b11061a29974d92a53965021af 2	gate.md
      100644 69863b09b0e5e6fbad66c7eeacdcfd03967f740a 3	gate.md
      100644 11b54b57c7e5e5a34d374465958e8809a71f9a55 1	hours.md
      100644 6d8d08acd9e8ec699393bc4b574ab882681c8bd1 2	hours.md
      100644 50a4300bb715da50d4f1ba17252208df19f88bbd 3	hours.md
  - name: The two it resolved by itself
    run: "cd /home/learner/lab/index-and-tree-plumbing/mergestages && cat resolved.txt"
    expect: |
      bakery/cakes.md
      notes.md
  - name: Why it cannot be a tree yet
    run: "cd /home/learner/lab/index-and-tree-plumbing/mergestages && cat refusal.txt"
    expect: "fatal: git-write-tree: error building trees"
  - name: And the repository's own index never saw any of it
    run: "cd /home/learner/lab/index-and-tree-plumbing/mergestages && test -s refusal.txt && cd book && git ls-files -u | wc -l && git status --short | wc -l"
    expect: |
      0
      0
setup: |
  MERGE3_DIR=/home/learner/lab/index-and-tree-plumbing/mergestages
  @include shared/merge3-start.sh
solution: |
  cd ~/lab/index-and-tree-plumbing/mergestages/book
  B=$(git merge-base main night)
  GIT_INDEX_FILE=../m git read-tree -m $B main night
  GIT_INDEX_FILE=../m git ls-files -u > ../unmerged.txt
  GIT_INDEX_FILE=../m git ls-files --stage | awk '$3 == 0 {print $4}' > ../resolved.txt
  GIT_INDEX_FILE=../m git write-tree 2>&1 | tail -1 > ../refusal.txt
  cat ../unmerged.txt ../resolved.txt ../refusal.txt
```

```task
id: merge3-merge-one-file
title: Merge one file four ways
goal: |
  Work in `~/lab/index-and-tree-plumbing/mergeone/book`.

  Extract the three versions of each file you need from the merge base, `main` and `night`, and then, beside the book, write:

  - `../merged-hours.txt`: the three-way merge of `hours.md`;
  - `../conflict.txt`: the three-way merge of `gate.md`, with the markers labelled `ours`, `base` and `theirs`;
  - `../status.txt`: two lines, the exit status `git merge-file` gave for each of those two merges, in that order;
  - `../union.txt`: the merge of `gate.md` again, taking both sides instead of marking the conflict.
hints:
  - '`git cat-file -p main:gate.md` writes one side to standard output.'
  - 'The argument order is ours, base, theirs; `-p` prints instead of writing into the first file.'
  - 'Three `-L` options label the three sides, in the same order.'
checks:
  - name: The clean merge took both changes
    run: "cd /home/learner/lab/index-and-tree-plumbing/mergeone && cat merged-hours.txt"
    expect: |
      The yard opens at four.
      The bakery opens at six.
      The mill opens at eight.
  - name: The conflict is labelled
    run: "cd /home/learner/lab/index-and-tree-plumbing/mergeone && cat conflict.txt"
    expect: |
      <<<<<<< ours
      The gate is painted blue.
      =======
      The gate is painted red.
      >>>>>>> theirs
  - name: Nought conflicts, then one
    run: "cd /home/learner/lab/index-and-tree-plumbing/mergeone && cat status.txt"
    expect: |
      0
      1
  - name: And the union keeps both lines
    run: "cd /home/learner/lab/index-and-tree-plumbing/mergeone && test -s status.txt && cat union.txt"
    expect: |
      The gate is painted blue.
      The gate is painted red.
setup: |
  MERGE3_DIR=/home/learner/lab/index-and-tree-plumbing/mergeone
  @include shared/merge3-start.sh
solution: |
  cd ~/lab/index-and-tree-plumbing/mergeone/book
  B=$(git merge-base main night)
  git cat-file -p ${B}:hours.md > ../base-hours
  git cat-file -p main:hours.md > ../ours-hours
  git cat-file -p night:hours.md > ../theirs-hours
  git merge-file -p ../ours-hours ../base-hours ../theirs-hours > ../merged-hours.txt
  echo $? > ../status.txt
  git cat-file -p ${B}:gate.md > ../base-gate
  git cat-file -p main:gate.md > ../ours-gate
  git cat-file -p night:gate.md > ../theirs-gate
  git merge-file -p -L ours -L base -L theirs ../ours-gate ../base-gate ../theirs-gate > ../conflict.txt
  echo $? >> ../status.txt
  git merge-file -p --union ../ours-gate ../base-gate ../theirs-gate > ../union.txt
  cat ../status.txt
```

```task
id: merge3-run-the-driver
title: Run the merge driver over a sandbox
goal: |
  Work in `~/lab/index-and-tree-plumbing/mergedrive/book`.

  Build the merged index at `../m`, make an empty directory `../work`, and run the whole merge there with `GIT_DIR`, `GIT_WORK_TREE` and `GIT_INDEX_FILE` — never touching the book's own index or working tree. Use `git merge-index` with `git-merge-one-file`, over every unmerged path, carrying on past failures.

  Leave behind, beside the book:

  - `../driver.txt`: the last line `git merge-index` printed;
  - `../left.txt`: what `git ls-files -u` says about that index afterwards.
hints:
  - '`git checkout-index -a -f` fills the sandbox first; unmerged paths will not appear.'
  - '`-a` is every path and `-o` is "do not stop at the first failure".'
  - 'The message you want is on standard error: `2>&1 | tail -1`.'
checks:
  - name: The mechanical merge happened
    run: "cd /home/learner/lab/index-and-tree-plumbing/mergedrive && cat work/hours.md"
    expect: |
      The yard opens at four.
      The bakery opens at six.
      The mill opens at eight.
  - name: And the driver reported a failure
    run: "cd /home/learner/lab/index-and-tree-plumbing/mergedrive && cat driver.txt"
    expect: "fatal: merge program failed"
  - name: Only the gate is still unmerged
    run: "cd /home/learner/lab/index-and-tree-plumbing/mergedrive && cat left.txt"
    expect: |
      100644 0b7b888e7f4f1a7c3ac8176b45e89c31b11b1fdb 1	gate.md
      100644 9fd6fc71c94960b11061a29974d92a53965021af 2	gate.md
      100644 69863b09b0e5e6fbad66c7eeacdcfd03967f740a 3	gate.md
  - name: With markers in the sandbox and nothing in the book
    run: "cd /home/learner/lab/index-and-tree-plumbing/mergedrive && test -s left.txt && grep -c '<<<<<<<' work/gate.md && cd book && git status --short | wc -l"
    expect: |
      1
      0
setup: |
  MERGE3_DIR=/home/learner/lab/index-and-tree-plumbing/mergedrive
  @include shared/merge3-start.sh
solution: |
  cd ~/lab/index-and-tree-plumbing/mergedrive/book
  B=$(git merge-base main night)
  GIT_INDEX_FILE=../m git read-tree -m $B main night
  mkdir ../work
  cd ../work
  export GIT_DIR=../book/.git
  export GIT_WORK_TREE=.
  export GIT_INDEX_FILE=../m
  git checkout-index -a -f
  git merge-index -o git-merge-one-file -a 2>&1 | tail -1 > ../driver.txt
  git ls-files -u > ../left.txt
  unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
  cat ../driver.txt
```

```task
id: merge3-make-the-commit
title: Finish the merge by hand
goal: |
  Work in `~/lab/index-and-tree-plumbing/mergecommit/book`.

  Carry the whole merge through in a sandbox as before, then finish it: resolve `gate.md` to **our** side, stage it, write the tree, and build a commit from that tree with `main` as its first parent and `night` as its second, message `book: the night merged in`, both dates `2026-09-05T07:00:00+00:00`. Point a branch called `merged` at it.

  When you are done, `main` must still be where it was and the book's working tree must still be clean.
hints:
  - '`git checkout-index --stage=2 -f gate.md` writes our side; `git update-index --add gate.md` stages it.'
  - '`git write-tree` once `git ls-files -u` is quiet.'
  - '`git commit-tree <tree> -p main -p night -m ...`, then `git update-ref refs/heads/merged <commit>`.'
checks:
  - name: The merge commit
    run: "cd /home/learner/lab/index-and-tree-plumbing/mergecommit/book && git rev-parse merged"
    expect: "3e4a4082187f75c9ed9a14ccc59e7414d47ba360"
  - name: Its two parents, in order
    run: "cd /home/learner/lab/index-and-tree-plumbing/mergecommit/book && git rev-parse merged^1 merged^2"
    expect: |
      4975a6f29a22a7fe58accef4302ff20f8cdceda0
      fdbf804e8e078f3a6f497716f1f21b4744b6f6f7
  - name: The tree the merge produced
    run: "cd /home/learner/lab/index-and-tree-plumbing/mergecommit/book && git rev-parse merged^{tree}"
    expect: "c513735fed466c07394f6aa3957b60a594ff4afc"
  - name: And the book is where it was
    run: "cd /home/learner/lab/index-and-tree-plumbing/mergecommit/book && git rev-parse --verify --quiet merged > /dev/null && git rev-parse main && git status --short | wc -l"
    expect: |
      4975a6f29a22a7fe58accef4302ff20f8cdceda0
      0
setup: |
  MERGE3_DIR=/home/learner/lab/index-and-tree-plumbing/mergecommit
  @include shared/merge3-start.sh
solution: |
  cd ~/lab/index-and-tree-plumbing/mergecommit/book
  B=$(git merge-base main night)
  GIT_INDEX_FILE=../m git read-tree -m $B main night
  mkdir ../work
  cd ../work
  export GIT_DIR=../book/.git
  export GIT_WORK_TREE=.
  export GIT_INDEX_FILE=../m
  git checkout-index -a -f
  git merge-index -o git-merge-one-file -a
  git checkout-index --stage=2 -f gate.md
  git update-index --add gate.md
  git write-tree
  GIT_AUTHOR_DATE="2026-09-05T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-05T07:00:00+00:00" git commit-tree c513735fed466c07394f6aa3957b60a594ff4afc -p main -p night -m "book: the night merged in"
  git update-ref refs/heads/merged 3e4a4082187f75c9ed9a14ccc59e7414d47ba360
  unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
  cd ../book
  git log --oneline merged
```

## Check yourself

```quiz
id: merge3-what-read-tree-compares
question: "Why does `git read-tree -m` leave `hours.md` at three stages even though the two sides changed different lines?"
options:
  - id: a
    text: "It compares object names, never content — two different object names on the two sides is all it looks at"
    correct: true
  - id: b
    text: "Because the file has more than one line"
  - id: c
    text: "Because neither side matches the base exactly"
  - id: d
    text: "Because `-m` always writes three stages for every path"
explanation: |
  Reading the blobs would make the tree-level merge as expensive as the file-level one, so `read-tree -m` stops at "both sides moved this path". Deciding whether two sets of line changes can live together is `git merge-file`'s job, one path at a time, and only for the paths that got three stages.
```

```quiz
id: merge3-write-tree-refuses
question: "`git write-tree` on an index with unmerged entries fails. Why can it not just pick a side?"
options:
  - id: a
    text: "A tree stores one object name per path, so there is nowhere to record that a path has three candidate versions"
    correct: true
  - id: b
    text: "It could, but the designers thought it too dangerous"
  - id: c
    text: "The stages are stored in a separate file that `write-tree` cannot read"
  - id: d
    text: "It can, with `--missing-ok`"
explanation: |
  Stages exist only in the index; the tree format has no representation for them. That is why conflict resolution always ends in a stage-zero entry, and why a repository can never contain a commit with a conflict in it — the conflict lives in your index until you settle it.
```

```quiz
id: merge3-merge-file-status
question: "`git merge-file -p a b c` exits with 2. What does that mean?"
options:
  - id: a
    text: "The merge produced two conflict regions; the output is still a complete file, with markers"
    correct: true
  - id: b
    text: "Two of the three files could not be read"
  - id: c
    text: "The second file was malformed"
  - id: d
    text: "Nothing useful — any non-zero status means it failed"
explanation: |
  `merge-file` reports the number of conflicts as its exit status, so 0 means it merged cleanly and anything up to 127 is a count. A status above 127 is a real error. A script that wants the merged text regardless, markers and all, simply takes the output and looks at the number to decide what to do next.
```

```quiz
id: merge3-isolated
question: "What makes the merge in this lesson leave the repository's own working tree and index alone?"
options:
  - id: a
    text: "`GIT_DIR`, `GIT_WORK_TREE` and `GIT_INDEX_FILE` point the same repository at a different directory and a different index"
    correct: true
  - id: b
    text: "`git merge-index` always works on a copy"
  - id: c
    text: "The `-o` option keeps the merge out of the working tree"
  - id: d
    text: "Nothing — the working tree was modified and then restored"
explanation: |
  Those three variables are the whole trick, and every command in the sandbox inherits them from the environment. The repository supplies the objects; the index and the files live somewhere disposable. Only `git update-ref` at the very end writes something into the repository that another process could see.
```
