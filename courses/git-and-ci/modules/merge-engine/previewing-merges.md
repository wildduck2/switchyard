---
id: previewing-merges
title: Previewing merges without checkout
summary: "git merge-tree --write-tree answers the question a merge asks without doing the merge. It takes two commits, works out the result in memory, writes the resulting tree into the object database and prints its hash. Nothing is checked out, nothing is staged, HEAD does not move, and the repository you ran it in does not even have to be on either branch. Conflicts come back as data: the stage entries, the conflicted paths, the messages, and a tree whose files carry the markers."
minutes: 50
objectives:
  - "Preview a merge with git merge-tree --write-tree and read the tree it prints"
  - "Inspect that tree with git cat-file and git ls-tree, including a file that came out conflicted"
  - "Prove the index, the working tree and HEAD were untouched by the preview"
  - "Tell the clean, conflicted, unmergeable and refused exit statuses apart"
  - "Reduce the output to a list of conflicted paths with --name-only and --no-messages"
  - "Preview several merges in one process with --stdin and read its inverted status flag"
  - "Turn a previewed tree into a real merge commit with git commit-tree and git merge --ff-only"
sources:
  - title: "git-merge-tree"
    url: https://git-scm.com/docs/git-merge-tree
  - title: "git-cat-file"
    url: https://git-scm.com/docs/git-cat-file
  - title: "git-commit-tree"
    url: https://git-scm.com/docs/git-commit-tree
resources:
  - title: "git-merge-tree, Exit status"
    url: https://git-scm.com/docs/git-merge-tree#_exit_status
    kind: reference
    note: "The three documented outcomes, and the warning that anything other than 0 or 1 leaves the output unspecified."
  - title: "gitrevisions"
    url: https://git-scm.com/docs/gitrevisions
    kind: reference
    note: "The tree-ish:path syntax used here to read a file out of a tree that is not checked out anywhere."
---

## Asking what a merge would do

Every merge so far has been done by doing it: run `git merge`, look at what happened, and `git merge --abort` if the answer was unwelcome. That works, but it needs a clean working tree, it moves `HEAD`, it leaves `MERGE_HEAD` and a conflicted index behind when it fails, and it can only answer one question at a time.

`git merge-tree --write-tree` answers the same question without any of that. It takes two commits, runs the same `ort` machinery over them in memory, writes the resulting tree into the object database, and prints the tree's hash. The working tree is never touched. Neither is the index, or `HEAD`, or any branch. A server does this to decide whether a pull request is mergeable, which is where [[hosted-project-workflows]] meets this command; you can do it to decide whether to start.

Here is the yard book with three branches off one root, and a fourth history that shares nothing with it at all.

```console runnable
$ mkdir -p ~/lab/merge-engine/preview

$ cd ~/lab/merge-engine/preview

$ git init -b main -q

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'The yard opens at five.\n' > yard.md

$ printf 'Monday: Day Baker\nTuesday: Day Baker\n' > rota.md

$ printf 'Sweep at four.\n' > sweep.md

$ git add yard.md rota.md sweep.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Start the yard book'

$ git switch -q -c night-rota

$ printf 'Wednesday: Night Baker\n' >> rota.md

$ printf 'Sweep at three.\n' > sweep.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -a -m 'Put the night shift on Wednesday'

$ git switch -q -c oven-list main

$ printf 'Deck oven: 40 minutes\nRack oven: 25 minutes\n' > oven.md

$ git add oven.md

$ GIT_AUTHOR_DATE='2026-09-21T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T08:00:00+00:00' git commit -q -m 'Add the oven list'

$ git switch -q --orphan recipes

$ rm -f yard.md rota.md sweep.md oven.md

$ printf 'Rye: 14 hours\n' > rye.md

$ git add rye.md

$ GIT_AUTHOR_DATE='2026-09-21T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T09:00:00+00:00' git commit -q -m 'Add the rye sheet'

$ git switch main
Switched to branch 'main'

$ printf 'Wednesday: Day Baker\n' >> rota.md

$ printf 'Sweep at four and at nine.\n' > sweep.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -a -m 'Put the day shift on Wednesday'

$ git log --oneline --graph --all
* ed8159f Put the day shift on Wednesday
| * 2ee24b3 Add the rye sheet
| * 5f170ba Add the oven list
|/  
| * 58000ca Put the night shift on Wednesday
|/  
* d2e26af Start the yard book

$ git log --all --format='%h [%p] %s'
ed8159f [d2e26af] Put the day shift on Wednesday
2ee24b3 [] Add the rye sheet
5f170ba [d2e26af] Add the oven list
58000ca [d2e26af] Put the night shift on Wednesday
d2e26af [] Start the yard book

$ git status --short
```

Four lines, four outcomes to come. `oven-list` only adds a file, so merging it into `main` is clean. `night-rota` changed the same two files `main` changed, so merging it conflicts. `recipes` is an orphan: `git log --all --format='%h [%p] %s'` shows an empty parent list for both `d2e26af` and `2ee24b3`, so the repository has two roots and no commit is reachable from both. The graph draws the recipes line in the same column as `oven-list`, which is a limit of the drawing, not a relationship — read the parents, not the picture.

## A clean preview

```console runnable
$ git merge-tree --write-tree main oven-list
d594c941dfcb5e03af2aa9a7519ebea737f28d7d

$ git merge-tree --write-tree main oven-list > /dev/null; echo "exit $?"
exit 0

$ T=$(git merge-tree --write-tree main oven-list)

$ git cat-file -t $T
tree

$ git ls-tree $T
100644 blob f4df13f786e9d1e526fd783640c109f059adac43	oven.md
100644 blob 61c06254517030f606cafdb5afac11e9dd2e91aa	rota.md
100644 blob 5d38946c90ca4aa09c1a9da69e5c560b59cfacfd	sweep.md
100644 blob a73183460a2c58182234890e77c181ef946c474f	yard.md

$ git cat-file -p ${T}:rota.md
Monday: Day Baker
Tuesday: Day Baker
Wednesday: Day Baker

$ git diff --stat main $T
 oven.md | 2 ++
 1 file changed, 2 insertions(+)

$ git diff --stat oven-list $T
 rota.md  | 1 +
 sweep.md | 2 +-
 2 files changed, 2 insertions(+), 1 deletion(-)

$ git log --oneline -1
ed8159f Put the day shift on Wednesday

$ ls
rota.md
sweep.md
yard.md

$ git status --short
```

The whole answer is one line: `d594c94`, the hash of the tree a merge would produce, and an exit status of 0.

It is a real tree in the object database, so every tool that reads trees reads it. `git cat-file -t` confirms the type. `git ls-tree` lists the four files, with `oven.md` from the branch alongside `main`'s versions of the other three. `git cat-file -p ${T}:rota.md` reads one file straight out of it — the `tree-ish:path` syntax, pointed at a tree that is not checked out anywhere and never will be. The braces around `T` matter in zsh, which would otherwise read `:r` as a modifier on the variable.

`git diff --stat` works against it from either side, which is the useful part. Against `main` the merge adds `oven.md` and nothing else; against `oven-list` it brings the rota and sweep changes. That pair of diffs is the whole content of the merge, available before deciding to do it.

And then the point of the exercise: `git log --oneline -1` is still on `main`'s commit, `ls` does not show `oven.md`, and `git status --short` prints nothing. The repository is exactly as it was.

## A conflicted preview

```console runnable
$ git merge-tree --write-tree main night-rota
e0375b53a6beed16c091ab021005401f45943fa9
100644 7b34ed3a40cf1f60259011e31e6cf7aabce4576c 1	rota.md
100644 61c06254517030f606cafdb5afac11e9dd2e91aa 2	rota.md
100644 6befbca9142d358e3fd7a2d3fdaaeff8259a7905 3	rota.md
100644 2f5a2dd69e9e535f460065e40cf9f684a07ea27d 1	sweep.md
100644 5d38946c90ca4aa09c1a9da69e5c560b59cfacfd 2	sweep.md
100644 95a94cea481e08691a41381fc12fd01cb6aed08d 3	sweep.md

Auto-merging rota.md
CONFLICT (content): Merge conflict in rota.md
Auto-merging sweep.md
CONFLICT (content): Merge conflict in sweep.md

$ git merge-tree --write-tree main night-rota > /dev/null 2>&1; echo "exit $?"
exit 1

$ C=$(git merge-tree --write-tree main night-rota | head -1)

$ git cat-file -p ${C}:rota.md
Monday: Day Baker
Tuesday: Day Baker
<<<<<<< main
Wednesday: Day Baker
=======
Wednesday: Night Baker
>>>>>>> night-rota

$ git cat-file -p ${C}:sweep.md
<<<<<<< main
Sweep at four and at nine.
=======
Sweep at three.
>>>>>>> night-rota

$ git status --short

$ git merge-tree --write-tree --name-only main night-rota
e0375b53a6beed16c091ab021005401f45943fa9
rota.md
sweep.md

Auto-merging rota.md
CONFLICT (content): Merge conflict in rota.md
Auto-merging sweep.md
CONFLICT (content): Merge conflict in sweep.md

$ git merge-tree --write-tree --no-messages main night-rota
e0375b53a6beed16c091ab021005401f45943fa9
100644 7b34ed3a40cf1f60259011e31e6cf7aabce4576c 1	rota.md
100644 61c06254517030f606cafdb5afac11e9dd2e91aa 2	rota.md
100644 6befbca9142d358e3fd7a2d3fdaaeff8259a7905 3	rota.md
100644 2f5a2dd69e9e535f460065e40cf9f684a07ea27d 1	sweep.md
100644 5d38946c90ca4aa09c1a9da69e5c560b59cfacfd 2	sweep.md
100644 95a94cea481e08691a41381fc12fd01cb6aed08d 3	sweep.md

$ git merge-tree --write-tree --name-only --no-messages main night-rota | tail -n +2
rota.md
sweep.md
```

A conflicted merge still produces a tree, and that tree is still the first line of the output. What follows it is the conflict, in two sections separated by a blank line.

The first section is the **conflicted file info**: one line per stage, in the same mode, hash, stage, path format `git ls-files -u` prints for a real conflicted index. Stage 1 is the merge base, 2 is our side, 3 is theirs. Two files conflicted, so there are six lines.

The second section is the **informational messages**, the same `Auto-merging` and `CONFLICT (content)` lines a real merge prints. The exit status is **1**.

Then `git cat-file -p ${C}:rota.md` shows what the written tree actually holds for a conflicted path: the file with conflict markers in it, labelled with the two branch names. That is worth dwelling on. The tree is not a half-tree with the conflicted files missing; it is a complete tree, and the conflicted files contain the markers. It is exactly the tree you would get by starting a real merge, letting it conflict, and committing the mess — which is why nobody commits it, and why a forge that previews your pull request shows you the file list and not the tree.

`git status --short` is still empty. A conflicted preview leaves no more behind than a clean one.

The last three commands are for scripts. `--name-only` replaces the stage lines with bare paths. `--no-messages` drops the message section. Together, with `tail -n +2` to skip the tree hash, they give exactly the list of conflicted paths and nothing else — three lines of shell that answer "would this merge conflict, and where".

## Four exit statuses

```console runnable
$ git merge-tree --write-tree main oven-list > /dev/null 2>&1; echo "exit $?"
exit 0

$ git merge-tree --write-tree main night-rota > /dev/null 2>&1; echo "exit $?"
exit 1

$ git merge-tree --write-tree main nosuchbranch; echo "exit $?"
merge-tree: nosuchbranch - not something we can merge
exit 1

$ git merge-tree --write-tree main recipes; echo "exit $?"
fatal: refusing to merge unrelated histories
exit 128

$ git merge-tree --write-tree --allow-unrelated-histories main recipes
ff3ebfaaaf2dda111d19ccc4167be18f6f9338de

$ git ls-tree --name-only $(git merge-tree --write-tree --allow-unrelated-histories main recipes)
rota.md
rye.md
sweep.md
yard.md
```

Clean is 0 and conflicted is 1, as expected. The other two are the ones to learn.

An argument that is not a commit — a typo, a branch that was deleted, a revision that does not resolve — prints `merge-tree: nosuchbranch - not something we can merge` and exits **1**, the same status as a conflict. A script that treats 1 as "conflicted" will report a typo as a conflict. If you care about the difference, look at whether the first line of standard output is a tree hash, or send standard error somewhere you will read it.

Two histories with no common commit are refused outright: `fatal: refusing to merge unrelated histories`, exit **128**. That is the same refusal `git merge` gives, and `--allow-unrelated-histories` lifts it the same way. The resulting tree holds the union of both roots: `rye.md` from `recipes` beside the three files from `main`.

## Strategy options, a chosen base, and many at once

```console runnable
$ git merge-tree --write-tree -X ours main night-rota; echo "exit $?"
b1a4e763a002e4af049f7950e7f07af72a7003ad
exit 0

$ X=$(git merge-tree --write-tree -X ours main night-rota)

$ git cat-file -p ${X}:rota.md
Monday: Day Baker
Tuesday: Day Baker
Wednesday: Day Baker

$ git merge-base main night-rota
d2e26af543029ce604017fdd27e9b316a85ed329

$ git merge-tree --write-tree --merge-base=main main night-rota
9a1d8074168ab2aae4b2a7f0e983c686f889dece

$ git rev-parse night-rota^{tree}
9a1d8074168ab2aae4b2a7f0e983c686f889dece

$ printf "%s %s\n%s %s\n" main oven-list main night-rota | git merge-tree --stdin | tr "\0" "\n" | head -12
1
d594c941dfcb5e03af2aa9a7519ebea737f28d7d

0
e0375b53a6beed16c091ab021005401f45943fa9
100644 7b34ed3a40cf1f60259011e31e6cf7aabce4576c 1	rota.md
100644 61c06254517030f606cafdb5afac11e9dd2e91aa 2	rota.md
100644 6befbca9142d358e3fd7a2d3fdaaeff8259a7905 3	rota.md
100644 2f5a2dd69e9e535f460065e40cf9f684a07ea27d 1	sweep.md
100644 5d38946c90ca4aa09c1a9da69e5c560b59cfacfd 2	sweep.md
100644 95a94cea481e08691a41381fc12fd01cb6aed08d 3	sweep.md
```

Everything the last two lessons covered still applies. `-X ours` resolves the conflicting hunks in our favour, so the preview that exited 1 a moment ago exits 0 and its `rota.md` holds `main`'s line. If a strategy option would make the merge clean, the preview says so before you run it for real.

`--merge-base=` overrides the base the merge is computed from. Forcing it to `main` says "pretend `main` is where the branch started", which means `main` contributed nothing and the answer is simply `night-rota`'s own tree — and `git rev-parse night-rota^{tree}` prints the same hash to prove it. The real base, `d2e26af`, is what the command uses when you say nothing.

`--stdin` reads pairs of commits, one merge per line, and answers them all in one process. The output is NUL separated, so `tr "\0" "\n"` makes it readable, and each answer starts with a status flag: **1 for a clean merge, 0 for a conflicted one**. That is the opposite way round from the exit status, and it is the single most common mistake when reading this output — exit statuses are 0 for success, this flag is 1 for success.

## The old three-argument form

```console runnable
$ git merge-tree $(git merge-base main night-rota) main night-rota
changed in both
  base   100644 7b34ed3a40cf1f60259011e31e6cf7aabce4576c rota.md
  our    100644 61c06254517030f606cafdb5afac11e9dd2e91aa rota.md
  their  100644 6befbca9142d358e3fd7a2d3fdaaeff8259a7905 rota.md
@@ -1,3 +1,7 @@
 Monday: Day Baker
 Tuesday: Day Baker
+<<<<<<< .our
 Wednesday: Day Baker
+=======
+Wednesday: Night Baker
+>>>>>>> .their
changed in both
  base   100644 2f5a2dd69e9e535f460065e40cf9f684a07ea27d sweep.md
  our    100644 5d38946c90ca4aa09c1a9da69e5c560b59cfacfd sweep.md
  their  100644 95a94cea481e08691a41381fc12fd01cb6aed08d sweep.md
@@ -1 +1,5 @@
+<<<<<<< .our
 Sweep at four and at nine.
+=======
+Sweep at three.
+>>>>>>> .their
```

`git merge-tree` without `--write-tree` is the original command from 2008, and it is a different program wearing the same name. It takes three arguments — base, ours, theirs — writes nothing, and prints a diff-like report of what each path would do: `changed in both`, `added in remote`, `merged`, with hunks that carry `.our` and `.their` markers.

It is deprecated, it does not do rename detection, and it cannot be asked for a tree. You will meet it in old scripts and old answers on the internet; the sign is three arguments instead of two and no `--write-tree`. Everything you want is in the new mode.

## Recording the preview as a real merge

A tree on its own is not history. If the preview is what you wanted, `git commit-tree` turns it into a commit, and that commit can simply become the branch.

```console runnable
$ T=$(git merge-tree --write-tree main oven-list); echo $T
d594c941dfcb5e03af2aa9a7519ebea737f28d7d

$ N=$(GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' git commit-tree $T -p main -p oven-list -m 'Merge branch oven-list'); echo $N
83012f5e4ec266e42953b994652eeef1de35fd40

$ git log --oneline -1 $N
83012f5 Merge branch oven-list

$ git show -s --format="%h %p %s" $N
83012f5 ed8159f 5f170ba Merge branch oven-list

$ git log --oneline -1
ed8159f Put the day shift on Wednesday

$ git merge --ff-only $N
Updating ed8159f..83012f5
Fast-forward
 oven.md | 2 ++
 1 file changed, 2 insertions(+)
 create mode 100644 oven.md

$ git log --oneline --graph -3
*   83012f5 Merge branch oven-list
|\  
| * 5f170ba Add the oven list
* | ed8159f Put the day shift on Wednesday
|/  

$ ls
oven.md
rota.md
sweep.md
yard.md

$ git status --short

$ git rev-list --count --merges HEAD
1
```

`git commit-tree $T -p main -p oven-list -m '…'` writes a commit object with the previewed tree and the two parents a merge would have had. It is plumbing, of the kind [[git-internals]] goes into properly: no checkout, no index, no branch moved. `git show -s --format='%h %p %s'` on it shows the two parents in the right order.

At that moment the commit exists and nothing points at it. `main` is still on `ed8159f`. Because `main` is one of its parents, `git merge --ff-only $N` moves the branch forward onto it, fast-forward, updating the working tree as it goes — `oven.md` appears, `git status --short` is clean, and `git rev-list --count --merges HEAD` is 1. The result is indistinguishable from having run `git merge oven-list` in the first place.

That is the whole shape of the technique: decide in memory, commit only what you decided. It is how a server merges your pull request without a working tree, and it is available to you for the same reasons.

## What to remember

`git merge-tree --write-tree <ours> <theirs>` prints the tree a merge would produce and changes nothing: not the index, not the working tree, not `HEAD`. The first line is always the tree, clean or not; a conflicted run adds the stage entries and the merge messages, exits 1, and leaves the conflict markers inside the blobs of the tree it wrote. Read the tree with `git ls-tree`, `git cat-file -p <tree>:<path>` and `git diff <ref> <tree>`. Statuses: 0 clean, 1 conflicted **and** 1 for an argument that is not a commit, 128 for unrelated histories unless `--allow-unrelated-histories`. For scripts, `--name-only --no-messages` plus `tail -n +2` is the list of conflicted paths, and `--stdin` batches merges with a status flag that is 1 for clean — the other way round from the exit status. And `git commit-tree` plus `git merge --ff-only` turns an approved preview into real history without ever checking the branch out.

```quiz
id: preview-what-changes
question: "You run git merge-tree --write-tree main feature in a clean repository on main. What does the command change?"
options:
  - text: "Nothing, apart from adding new objects to the object database"
    correct: true
  - "It stages the merged files, leaving them for you to commit"
  - "It checks out the merged result so you can look at it"
  - "It creates a merge commit but leaves the branch where it is"
explain: "The tree it writes is a new object, which is why it can print a hash for it, but no ref moves, nothing is staged and no file in the working tree is touched. That is the whole point of the command."
```

```quiz
id: preview-exit-one
question: "A script runs git merge-tree --write-tree with two branch names and gets exit status 1. What has it learned?"
options:
  - text: "Either the merge conflicts or one argument was not a commit — standard output tells it which"
    correct: true
  - "The merge conflicts, since 1 is reserved for conflicts"
  - "One of the arguments was not a commit, since conflicts exit 2"
  - "Nothing: 1 means the command itself failed to run"
explain: "A conflict exits 1 and so does `not something we can merge`. The difference shows in the output: a conflicted run still prints a tree hash as its first line, and an unmergeable argument prints only the error on standard error."
```

```quiz
id: preview-stdin-flag
question: "In --stdin batch mode, each answer begins with a status flag. What does a leading 1 mean?"
options:
  - text: "The merge was clean"
    correct: true
  - "The merge conflicted"
  - "One file conflicted"
  - "The merge base could not be found"
explain: "The flag is 1 for a clean merge and 0 for a conflicted one, the opposite way round from the exit status of a single run. Reading it as an exit status inverts every answer in the batch."
```

```quiz
id: preview-conflicted-tree
question: "A conflicted preview printed a tree hash. What is in that tree at a conflicted path?"
options:
  - text: "A complete file with conflict markers in it"
    correct: true
  - "Nothing — conflicted paths are left out of the tree"
  - "The merge base's version of the file"
  - "Three entries, one per stage, in the same tree"
explain: "The written tree is a normal tree with one entry per path, and the conflicted entries hold the marked-up file. The per-stage versions are in the conflicted file info the command printed, not in the tree."
```

```task
id: preview-without-a-checkout
title: Preview a merge and prove it changed nothing
goal: |
  The button below creates `~/lab/merge-engine/clean/`, with `main` checked out and a branch `oven-list` that only adds a file.

  Work out what merging `oven-list` into `main` would produce, and save the resulting tree's hash — just the hash, on its own line — in `tree.txt`.

  Do not merge, do not check anything out, and do not stage anything. When you are done, `main` must still be on the commit it is on now and the working tree must be unchanged.
setup: |
  PREVIEW_DIR=/home/learner/lab/merge-engine/clean
  @include shared/preview-start.sh
hints:
  - 'git merge-tree --write-tree takes two commits and prints one line.'
  - 'Redirect that line straight into the file.'
  - 'git cat-file -t tells you whether what you saved is really a tree.'
checks:
  - name: tree.txt holds a tree with all four files
    run: cd /home/learner/lab/merge-engine/clean && ls -1 tree.txt && git cat-file -t "$(cat tree.txt)" && git ls-tree --name-only "$(cat tree.txt)"
    expect: |
      tree.txt
      tree
      oven.md
      rota.md
      sweep.md
      yard.md
  - name: It is the tree that merge would produce
    run: cd /home/learner/lab/merge-engine/clean && ls -1 tree.txt && test "$(cat tree.txt)" = "$(git merge-tree --write-tree main oven-list)" && echo same
    expect: |
      tree.txt
      same
  - name: Nothing was merged, staged or checked out
    run: cd /home/learner/lab/merge-engine/clean && ls -1 tree.txt && git log --oneline -1 --format=%s && git rev-list --count --merges HEAD && git status --short --untracked-files=no && git ls-files
    expect: |
      tree.txt
      Put the day shift on Wednesday
      0
      rota.md
      sweep.md
      yard.md
solution: |
  cd /home/learner/lab/merge-engine/clean
  git merge-tree --write-tree main oven-list > tree.txt
  cat tree.txt
  git ls-tree --name-only $(cat tree.txt)
  git status --short
```

```task
id: preview-name-the-conflicts
title: List the paths a merge would conflict in
goal: |
  In `~/lab/merge-engine/conflicts/`, merging `night-rota` into `main` would conflict.

  Write the names of the conflicting paths into `conflicts.txt`, one per line, and nothing else — no tree hash, no `Auto-merging` lines, no blank line.

  Again: no merge, no checkout, nothing staged.
hints:
  - 'Two options cut the output down: one replaces the stage lines with names, the other drops the messages.'
  - 'The tree hash is still the first line; tail -n +2 starts from the second.'
  - 'Count the lines in the file afterwards to be sure nothing else came along.'
setup: |
  PREVIEW_DIR=/home/learner/lab/merge-engine/conflicts
  @include shared/preview-start.sh
checks:
  - name: conflicts.txt names both paths
    run: cd /home/learner/lab/merge-engine/conflicts && ls -1 conflicts.txt && cat conflicts.txt
    expect: |
      conflicts.txt
      rota.md
      sweep.md
  - name: The file holds two lines and nothing else
    run: cd /home/learner/lab/merge-engine/conflicts && ls -1 conflicts.txt && wc -l < conflicts.txt
    expect: |
      conflicts.txt
      2
  - name: The repository is untouched
    run: cd /home/learner/lab/merge-engine/conflicts && ls -1 conflicts.txt && git rev-list --count --merges HEAD && git log --oneline -1 --format=%s && git status --short --untracked-files=no
    expect: |
      conflicts.txt
      0
      Put the day shift on Wednesday
solution: |
  cd /home/learner/lab/merge-engine/conflicts
  git merge-tree --write-tree --name-only --no-messages main night-rota | tail -n +2 > conflicts.txt
  cat conflicts.txt
  wc -l < conflicts.txt
```

```task
id: preview-the-exit-statuses
title: Record the three answers
goal: |
  `~/lab/merge-engine/statuses/` has the three cases in one repository: `oven-list` merges cleanly into `main`, `night-rota` conflicts with it, and `recipes` shares no history with it at all.

  Preview all three merges and write `statuses.txt` with one line each, in that order, each line a label and the exit status separated by a space:

  ```
  clean <status>
  conflict <status>
  unrelated <status>
  ```

  Keep the previews quiet — no output from the merge previews themselves should reach the terminal or the file.
setup: |
  PREVIEW_DIR=/home/learner/lab/merge-engine/statuses
  @include shared/preview-start.sh
hints:
  - 'Send both standard output and standard error of each preview to /dev/null.'
  - '$? holds the status of the command that just finished, so read it on the very next command.'
  - 'The third one is refused rather than attempted, and that shows in its status.'
checks:
  - name: statuses.txt has the three answers
    run: cd /home/learner/lab/merge-engine/statuses && ls -1 statuses.txt && cat statuses.txt
    expect: |
      statuses.txt
      clean 0
      conflict 1
      unrelated 128
  - name: Each status is the one the command really gives
    run: cd /home/learner/lab/merge-engine/statuses && ls -1 statuses.txt && { git merge-tree --write-tree main night-rota > /dev/null 2>&1; echo "conflict $?"; }
    expect: |
      statuses.txt
      conflict 1
  - name: No merge was made
    run: cd /home/learner/lab/merge-engine/statuses && ls -1 statuses.txt && git rev-list --count --merges HEAD && git status --short --untracked-files=no && git log --oneline -1 --format=%s
    expect: |
      statuses.txt
      0
      Put the day shift on Wednesday
solution: |
  cd /home/learner/lab/merge-engine/statuses
  git merge-tree --write-tree main oven-list > /dev/null 2>&1
  echo "clean $?" > statuses.txt
  git merge-tree --write-tree main night-rota > /dev/null 2>&1
  echo "conflict $?" >> statuses.txt
  git merge-tree --write-tree main recipes > /dev/null 2>&1
  echo "unrelated $?" >> statuses.txt
  cat statuses.txt
```

```task
id: preview-record-the-merge
title: Turn a preview into history
goal: |
  In `~/lab/merge-engine/promote/`, the clean merge of `oven-list` into `main` is the one you want. Make it real without ever running `git merge oven-list`.

  Preview the merge, build a commit from the tree it wrote with `main` and `oven-list` as its parents and the message `Merge branch oven-list`, then move `main` onto that commit so that the working tree has `oven.md` in it.

  Finish with `main` pointing at a merge commit with two parents and a clean tree.
setup: |
  PREVIEW_DIR=/home/learner/lab/merge-engine/promote
  @include shared/preview-start.sh
hints:
  - 'git commit-tree takes a tree, a -p for each parent and a -m, and prints the new commit.'
  - 'The new commit has main as a parent, so main can reach it by fast-forward.'
  - 'git merge --ff-only accepts a raw commit hash, not only a branch name.'
checks:
  - name: main is a merge commit with the right message
    run: cd /home/learner/lab/merge-engine/promote && git rev-list --count --merges HEAD && git show -s --format=%s HEAD
    expect: |
      1
      Merge branch oven-list
  - name: It has two parents and brought the file across
    run: cd /home/learner/lab/merge-engine/promote && git rev-list --count --merges HEAD && git show -s --format=%p HEAD | wc -w && ls -1 oven.md
    expect: |
      1
      2
      oven.md
  - name: The tree is clean and holds all four files
    run: cd /home/learner/lab/merge-engine/promote && git rev-list --count --merges HEAD && git status --short --untracked-files=no && git ls-files
    expect: |
      1
      oven.md
      rota.md
      sweep.md
      yard.md
solution: |
  cd /home/learner/lab/merge-engine/promote
  T=$(git merge-tree --write-tree main oven-list)
  N=$(git commit-tree $T -p main -p oven-list -m 'Merge branch oven-list')
  git merge --ff-only $N
  git log --oneline --graph -3
  git status --short
```
