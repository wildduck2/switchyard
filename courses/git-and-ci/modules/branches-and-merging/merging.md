---
id: merging
title: Merging
summary: "git merge has three outcomes and you choose which one by what you pass it: a fast-forward that only moves a pointer, a merge commit with two parents, or a squash that copies the work in as one ordinary commit and records no connection at all. Read each outcome in the commit's parents and in git log --graph, and know what --ff-only, --no-ff and --squash cost you later."
minutes: 45
objectives:
  - "Explain a fast-forward as moving a branch pointer, and recognize it in the Updating and Fast-forward lines"
  - "Refuse anything but a fast-forward with --ff-only, and read the error when the branches have diverged"
  - "Make a merge commit, and find its two parents with %p, git cat-file -p and HEAD^1 and HEAD^2"
  - "Force a merge commit for a fast-forwardable branch with --no-ff, and say why a project would want that"
  - "Copy a branch's work in as one commit with --squash, and name the two things that are lost"
  - "Read a merge in git log --graph, and follow the trunk alone with --first-parent"
  - "Set merge.ff so a merge can never fast-forward by accident"
sources:
  - title: "Pro Git, 3.2 Basic Branching and Merging"
    url: https://git-scm.com/book/en/v2/Git-Branching-Basic-Branching-and-Merging
  - title: "git-merge"
    url: https://git-scm.com/docs/git-merge
  - title: "git-log"
    url: https://git-scm.com/docs/git-log
  - title: "git-config"
    url: https://git-scm.com/docs/git-config
resources:
  - title: "git-merge-strategies"
    url: https://git-scm.com/docs/merge-strategies
    kind: reference
    note: "What the 'ort' strategy in the output line is, and the strategies you can ask for instead."
  - title: "git-rev-list"
    url: https://git-scm.com/docs/git-rev-list
    kind: reference
    note: "The counting commands used here: --count with a range, --merges and --no-merges."
---

## Two branches, one of them behind

A merge answers one question: *take the work on that branch and make it part of this one*. How Git answers depends entirely on whether this branch has moved since the other one started.

Build the simple case first — a branch two commits ahead of `main`, with nothing new on `main`.

```console runnable
$ mkdir -p ~/lab/branches-and-merging/merging

$ cd ~/lab/branches-and-merging/merging

$ git init -b main -q

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'The yard opens at five.\n' > yard.md

$ git add yard.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Start the yard book'

$ printf 'Deck oven: 40 minutes\nRack oven: 25 minutes\n' > oven.md

$ git add oven.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -m 'Add the oven list'

$ printf 'Deliveries leave at six.\n' >> yard.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -a -m 'Note the delivery window'

$ git switch -c oven-timer
Switched to a new branch 'oven-timer'

$ printf 'Timer runs from the wall socket.\n' > timer.md

$ git add timer.md

$ GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' git commit -q -m 'Describe the timer'

$ printf 'Timer: 90 seconds a side\n' >> oven.md

$ GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' git commit -q -a -m 'Time the deck oven'

$ git switch main
Switched to branch 'main'

$ git log --oneline --graph --all
* 53b034e Time the deck oven
* 97493f5 Describe the timer
* d2d6949 Note the delivery window
* 9a50de4 Add the oven list
* f49d96f Start the yard book

$ git rev-list --count main..oven-timer
2

$ git rev-list --count oven-timer..main
0
```

The graph is a straight line, and the two counts say why. `git rev-list --count main..oven-timer` is **2**: two commits are on the branch and not on `main`. `git rev-list --count oven-timer..main` is **0**: nothing is on `main` that the branch does not already have. A branch that is only ahead is the easy case, and Git has a special answer for it.

## Fast-forward: moving a pointer

```console runnable
$ git merge --ff-only oven-timer
Updating d2d6949..53b034e
Fast-forward
 oven.md  | 1 +
 timer.md | 1 +
 2 files changed, 2 insertions(+)
 create mode 100644 timer.md

$ git log --oneline --graph --all
* 53b034e Time the deck oven
* 97493f5 Describe the timer
* d2d6949 Note the delivery window
* 9a50de4 Add the oven list
* f49d96f Start the yard book

$ git rev-parse main oven-timer
53b034edd24c9756f71ab789738e343fcb3a8dbd
53b034edd24c9756f71ab789738e343fcb3a8dbd

$ git show -s --format='%h %p %s' HEAD
53b034e 97493f5 Time the deck oven

$ git merge --ff-only oven-timer
Already up to date.
```

No commit was made. `Updating d2d6949..53b034e` and `Fast-forward` mean Git did the only thing it needed to do: it wrote the branch's hash into `main`'s file and updated the working tree. Afterwards `git rev-parse main oven-timer` prints the same hash twice — the two names are the same commit — and the graph is still a straight line.

`%p` in a format string prints the parent hashes, and `HEAD` has exactly one, so nothing in the history records that a merge happened at all. That is the point of a fast-forward and the reason some projects dislike it: the branch's commits are now `main`'s commits, and the fact that they were reviewed together as a unit is not written down anywhere.

`--ff-only` is the option that says *fast-forward or fail*. Running it when there is nothing to do prints `Already up to date.` and exits zero, which makes it safe in a script.

## When a fast-forward is impossible

Now let both branches move. `delivery-window` adds a line to `yard.md`; `main` adds a rota.

```console runnable
$ git switch -c delivery-window
Switched to a new branch 'delivery-window'

$ printf 'The late van leaves at eight.\n' >> yard.md

$ GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' git commit -q -a -m 'Add the late van'

$ git switch main
Switched to branch 'main'

$ printf 'Monday: two bakers\nTuesday: two bakers\n' > rota.md

$ git add rota.md

$ GIT_AUTHOR_DATE='2026-09-26T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-26T07:00:00+00:00' git commit -q -m 'Post the rota'

$ git log --oneline --graph --all
* 78f3541 Post the rota
| * 8b2edcc Add the late van
|/  
* 53b034e Time the deck oven
* 97493f5 Describe the timer
* d2d6949 Note the delivery window
* 9a50de4 Add the oven list
* f49d96f Start the yard book

$ git rev-list --count main..delivery-window
1

$ git rev-list --count delivery-window..main
1

$ git merge --ff-only delivery-window
hint: Diverging branches can't be fast-forwarded, you need to either:
hint:
hint: 	git merge --no-ff
hint:
hint: or:
hint:
hint: 	git rebase
hint:
hint: Disable this message with "git config set advice.diverging false"
fatal: Not possible to fast-forward, aborting.

$ git config set merge.ff only

$ git merge delivery-window
hint: Diverging branches can't be fast-forwarded, you need to either:
hint:
hint: 	git merge --no-ff
hint:
hint: or:
hint:
hint: 	git rebase
hint:
hint: Disable this message with "git config set advice.diverging false"
fatal: Not possible to fast-forward, aborting.

$ git config unset merge.ff
```

Both counts are **1** now, and that is the definition of **diverged**: each branch has a commit the other does not. `git log --graph` draws it as a fork — the `|/` line is where the two lines of work split.

`git merge --ff-only delivery-window` cannot do what it was told, so it does nothing. The hint names the two ways forward, `git merge --no-ff` and `git rebase`, and the last line is the failure: `fatal: Not possible to fast-forward, aborting.` Nothing was changed, no commit was made, and the working tree is as it was.

`merge.ff = only` makes that refusal the default for every merge in the repository, which is how you make an accidental merge commit impossible. The same command without the flag now fails the same way. It is a strong setting — every integration becomes a decision rather than a default — and `git config unset merge.ff` puts it back.

## A merge commit has two parents

```console runnable
$ GIT_AUTHOR_DATE='2026-09-26T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-26T08:00:00+00:00' git merge --no-edit delivery-window
Merge made by the 'ort' strategy.
 yard.md | 1 +
 1 file changed, 1 insertion(+)

$ git log --oneline --graph
*   ec86514 Merge branch 'delivery-window'
|\  
| * 8b2edcc Add the late van
* | 78f3541 Post the rota
|/  
* 53b034e Time the deck oven
* 97493f5 Describe the timer
* d2d6949 Note the delivery window
* 9a50de4 Add the oven list
* f49d96f Start the yard book

$ git show -s --format='%h %p %s' HEAD
ec86514 78f3541 8b2edcc Merge branch 'delivery-window'

$ git cat-file -p HEAD
tree d0448cd89b61a8bcfb5f17f43cfca43b9f8ce504
parent 78f35414b75a49ec569f06babac134217b2b1b6e
parent 8b2edcc9ba1ea7f8fc29f6f12e7bd6c4166d6596
author Hillside Bakery <bakery@example.com> 1790409600 +0000
committer Hillside Bakery <bakery@example.com> 1790409600 +0000

Merge branch 'delivery-window'

$ git rev-parse HEAD^1 HEAD^2
78f35414b75a49ec569f06babac134217b2b1b6e
8b2edcc9ba1ea7f8fc29f6f12e7bd6c4166d6596

$ git log --oneline --first-parent
ec86514 Merge branch 'delivery-window'
78f3541 Post the rota
53b034e Time the deck oven
97493f5 Describe the timer
d2d6949 Note the delivery window
9a50de4 Add the oven list
f49d96f Start the yard book

$ git log --oneline --merges
ec86514 Merge branch 'delivery-window'

$ git merge delivery-window
Already up to date.

$ cat yard.md
The yard opens at five.
Deliveries leave at six.
The late van leaves at eight.
```

`Merge made by the 'ort' strategy.` is Git telling you which merge engine ran. **ort** is the default three-way merge: it finds the commit where the two branches split, compares each side against it, and combines the two sets of changes. The file both sides left alone comes through untouched; the file one side changed takes that change; a file both sides changed in the same place is a conflict, which is the next lesson.

The commit it made is the thing to look at. `%p` now prints **two** hashes, and `git cat-file -p HEAD` shows why — the raw object has two `parent` lines. `HEAD^1` is the first parent, the commit `main` was on, and `HEAD^2` is the second, the tip of the branch that was merged in. The order is not cosmetic: the first parent is the branch you were standing on when you merged.

That order is what makes `--first-parent` useful. `git log --oneline --first-parent` walks the trunk and steps over the merged-in commits entirely, so a long-lived `main` reads as a list of integrations instead of every commit anybody ever made. `--merges` is the complement, listing only the merge commits.

`git merge` a second time prints `Already up to date.`, because the branch's tip is now an ancestor of `main`. And `yard.md` holds both sides' lines: one from the branch, one that was already there.

One thing the transcript cannot show you. Run interactively, `git merge` opens your editor on the generated message so you can describe the integration; the commands here pass `--no-edit` to accept it as written, which is also what you want in a script. `-m 'your message'` supplies one instead.

## --no-ff: a merge commit on purpose

```console runnable
$ git switch -c price-list
Switched to a new branch 'price-list'

$ printf 'sourdough,3.20\nrye,2.80\n' > prices.csv

$ git add prices.csv

$ GIT_AUTHOR_DATE='2026-09-27T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-27T07:00:00+00:00' git commit -q -m 'Price the loaves'

$ git switch main
Switched to branch 'main'

$ git rev-list --count price-list..main
0

$ GIT_AUTHOR_DATE='2026-09-27T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-27T08:00:00+00:00' git merge --no-ff --no-edit price-list
Merge made by the 'ort' strategy.
 prices.csv | 2 ++
 1 file changed, 2 insertions(+)
 create mode 100644 prices.csv

$ git show -s --format='%h %p %s' HEAD
f596d28 ec86514 0e24c92 Merge branch 'price-list'

$ git log --oneline --graph -6
*   f596d28 Merge branch 'price-list'
|\  
| * 0e24c92 Price the loaves
|/  
*   ec86514 Merge branch 'delivery-window'
|\  
| * 8b2edcc Add the late van
* | 78f3541 Post the rota
|/  
* 53b034e Time the deck oven

$ git log --oneline --first-parent -4
f596d28 Merge branch 'price-list'
ec86514 Merge branch 'delivery-window'
78f3541 Post the rota
53b034e Time the deck oven
```

`price-list` is one commit ahead of `main` and `main` has nothing new — `git rev-list --count price-list..main` is 0 — so this merge *could* fast-forward. `--no-ff` forbids it and makes the merge commit anyway, with the same two parents as any other merge.

The reason to do that is the record. The merge commit is where the branch is named, where a pull request number can go, and where `--first-parent` will later show one entry instead of however many commits the branch happened to contain. Many projects configure it as the default for exactly that reason, and `git log --graph` shows the result: a trunk with a bubble for each integration.

The reason not to is noise. On a two-person repository where every branch is one commit, `--no-ff` doubles the size of the history and tells you nothing you could not read anyway.

## --squash: the work without the connection

```console runnable
$ git switch -c rota-sheet
Switched to a new branch 'rota-sheet'

$ printf 'Wednesday: three bakers\n' >> rota.md

$ GIT_AUTHOR_DATE='2026-09-28T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-28T07:00:00+00:00' git commit -q -a -m 'Add Wednesday'

$ printf 'Thursday: three bakers\n' >> rota.md

$ GIT_AUTHOR_DATE='2026-09-29T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-29T07:00:00+00:00' git commit -q -a -m 'Add Thursday'

$ git switch main
Switched to branch 'main'

$ git merge --squash rota-sheet
Updating f596d28..408593a
Fast-forward
Squash commit -- not updating HEAD
 rota.md | 2 ++
 1 file changed, 2 insertions(+)

$ git status --short
M  rota.md

$ git log --oneline -1
f596d28 Merge branch 'price-list'

$ GIT_AUTHOR_DATE='2026-09-29T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-29T08:00:00+00:00' git commit -q -m 'Add the midweek rota'

$ git show -s --format='%h %p %s' HEAD
b7133e9 f596d28 Add the midweek rota

$ cat rota.md
Monday: two bakers
Tuesday: two bakers
Wednesday: three bakers
Thursday: three bakers

$ git log --oneline --graph -4
* b7133e9 Add the midweek rota
*   f596d28 Merge branch 'price-list'
|\  
| * 0e24c92 Price the loaves
|/  
*   ec86514 Merge branch 'delivery-window'
|\  

$ git log --oneline main..rota-sheet
408593a Add Thursday
2d7c20f Add Wednesday

$ git branch -d rota-sheet
error: the branch 'rota-sheet' is not fully merged
hint: If you are sure you want to delete it, run 'git branch -D rota-sheet'
hint: Disable this message with "git config set advice.forceDeleteBranch false"

$ git branch -D rota-sheet
Deleted branch rota-sheet (was 408593a).
```

`--squash` is the third outcome and the one that surprises people, so read the output closely.

`Squash commit -- not updating HEAD` says that no merge happened. Git combined the branch's changes and put them in the index and the working tree, and stopped: `git status --short` shows `M  rota.md` staged, and `git log -1` still shows the old tip. The commit is yours to make, which is why the message is yours to write.

What you get is an ordinary commit with **one** parent, holding the sum of the branch's two commits. `rota.md` has both new lines. The two things that are gone are the branch's individual commits — the history inside the work — and any record that the branch was integrated at all.

That second loss has a visible consequence. `git log main..rota-sheet` still lists two commits as *not in main*, because they genuinely are not: `main` has a different commit with the same content. So `git branch -d` refuses the branch as not fully merged, and `-D` is the only way to remove it. If you squash, delete the branch deliberately and accept that Git will never tell you it was merged.

## Reading the shape afterwards

```console runnable
$ git log --oneline --graph --all
* b7133e9 Add the midweek rota
*   f596d28 Merge branch 'price-list'
|\  
| * 0e24c92 Price the loaves
|/  
*   ec86514 Merge branch 'delivery-window'
|\  
| * 8b2edcc Add the late van
* | 78f3541 Post the rota
|/  
* 53b034e Time the deck oven
* 97493f5 Describe the timer
* d2d6949 Note the delivery window
* 9a50de4 Add the oven list
* f49d96f Start the yard book

$ git rev-list --count HEAD
11

$ git rev-list --count --merges HEAD
2

$ git rev-list --count --no-merges HEAD
9

$ git log --oneline --first-parent
b7133e9 Add the midweek rota
f596d28 Merge branch 'price-list'
ec86514 Merge branch 'delivery-window'
78f3541 Post the rota
53b034e Time the deck oven
97493f5 Describe the timer
d2d6949 Note the delivery window
9a50de4 Add the oven list
f49d96f Start the yard book

$ git branch -v
  delivery-window 8b2edcc Add the late van
* main            b7133e9 Add the midweek rota
  oven-timer      53b034e Time the deck oven
  price-list      0e24c92 Price the loaves
```

Three integrations, three shapes, one history. `git log --graph --all` shows a straight stretch where the first merge fast-forwarded, a bubble for the merge of `delivery-window`, another for the forced merge of `price-list`, and a plain commit on top where the squash landed.

The counts are the summary. **11** commits reachable from `HEAD`, **2** of them merges, **9** not. And `--first-parent` is the eight-entry version of the same history: the trunk, with each merge counted once and the squash as a single commit. Those two views — the full graph and the first-parent trunk — are what you reach for when somebody asks what happened on `main`.

```quiz
id: merging-ff-no-commit
question: git merge --ff-only oven-timer printed `Updating d2d6949..53b034e` and `Fast-forward`. How many commits were created?
options:
  - text: "None: Git wrote the branch's hash into main's ref file and updated the working tree"
    correct: true
  - "One, with two parents, like any merge"
  - "One, with one parent, because the branches had not diverged"
  - "Two: one for each commit on the branch"
explain: "A fast-forward is possible exactly when the current branch has no commits of its own, so moving its pointer forward is enough. Nothing records that a merge happened, which is both the appeal and the objection."
```

```quiz
id: merging-diverged-refusal
question: "`fatal: Not possible to fast-forward, aborting.` What does it tell you about the two branches?"
options:
  - text: "Each has at least one commit the other does not, so the current branch cannot simply be moved forward"
    correct: true
  - "The branches have a conflict in a file and the merge stopped halfway"
  - "The branch you named does not contain the current branch's tip, so it must be rebased first"
  - "merge.ff has been set to only, which forbids all merges"
explain: "Diverged means both pointers have moved since the split. Nothing was changed by the refusal; the ways forward are a merge commit, --no-ff, or a rebase. merge.ff=only produces the same message, but so does --ff-only on its own."
```

```quiz
id: merging-parents-order
question: On main you run git merge --no-edit oven-timer and it makes a merge commit. What is HEAD^2?
options:
  - text: "The tip of oven-timer, the branch that was merged in; HEAD^1 is the commit main was on"
    correct: true
  - "The commit where the two branches split"
  - "The tip of main before the merge; HEAD^1 is the merged-in branch"
  - "The second-newest commit on main, as in any history"
explain: "The first parent is the branch you were standing on, and the rest are the branches brought in. That order is what --first-parent follows, which is why it reads a trunk as a list of integrations."
```

```quiz
id: merging-squash-not-merged
question: After git merge --squash and a commit, why does git branch -d refuse the branch?
options:
  - text: "Because its commits are still not ancestors of main: the squash made a different commit with the same content"
    correct: true
  - "Because the squash left the merge unfinished until MERGE_HEAD is cleared"
  - "Because -d always refuses a branch that was merged with --squash as a safety measure"
  - "Because the squash commit has one parent, and -d requires two"
explain: "-d asks whether the branch's commits are contained in the current branch. A squash copies the changes, not the commits, so the answer is no and -D is the only way to delete it. Nothing records the integration."
```

```quiz
id: merging-first-parent
question: Which command reads main as a list of integrations rather than every commit that was ever merged into it?
options:
  - text: "git log --first-parent, which follows only the first parent of each merge and steps over the merged-in commits"
    correct: true
  - "git log --merges, which lists only the merge commits"
  - "git log --no-merges, which lists only the ordinary commits"
  - "git log --graph, which draws the lines but shows every commit"
explain: "The first parent of a merge is the branch you merged into, so following it alone walks the trunk. --merges and --no-merges filter the list rather than following a path, and --graph draws everything."
```

```mistakes
- mistake: "Expecting every merge to produce a merge commit."
  fix: "A branch that is only ahead fast-forwards, and nothing records the merge. Pass --no-ff when the record matters, or set merge.ff=false for the repository."
- mistake: "Running git merge in a script without --no-edit."
  fix: "Interactively it opens an editor on the generated message and waits. Pass --no-edit to accept it, or -m to supply your own."
- mistake: "Reading `Already up to date.` as a failure."
  fix: "It means the branch's tip is already an ancestor of yours. The exit status is zero and there is nothing to do."
- mistake: "Treating `Not possible to fast-forward` as a conflict."
  fix: "No files were touched. It means the branches diverged and --ff-only was in force, from the flag or from merge.ff=only. Merge, or rebase first."
- mistake: "Assuming --squash makes the commit for you."
  fix: "It stages the combined change and stops, as `Squash commit -- not updating HEAD` says. You write the commit, and its message."
- mistake: "Squashing and then expecting git branch -d to work."
  fix: "The branch's commits are not ancestors of yours, so -d refuses. Decide to lose them and use -D, or merge for real when the individual commits matter."
- mistake: "Reading HEAD^2 as the second-newest commit."
  fix: "The carat selects a parent, not a position: HEAD^1 is the branch you were on and HEAD^2 is the one merged in. HEAD~2 is the second-newest."
- mistake: "Reviewing a long-lived branch with plain git log."
  fix: "Every merged-in commit is in that list. --first-parent shows the trunk, --merges shows the integrations alone."
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each task prepares its own copy of the yard book with the branch `oven-timer` on it, with the same fixed dates, so every hash in an expected listing is the one you will see. Pass `--no-edit` to any merge that makes a commit, so the editor does not open.

```task
id: merging-fast-forward
title: Fast-forward and prove nothing was committed
goal: |
  The button below creates `~/lab/branches-and-merging/forward/`: three commits on `main`, and `oven-timer` two commits ahead of it.

  On `main`, merge `oven-timer` with the option that **refuses to do anything but a fast-forward**. Then write `parents.txt` holding the parent hashes of the commit `main` now points at — the short form, as `%p` prints them.
setup: |
  MERGE_DIR=/home/learner/lab/branches-and-merging/forward
  @include shared/merge-start.sh
hints:
  - 'The option is --ff-only.'
  - "git show -s --format='%p' HEAD prints the parents of the current commit and nothing else."
  - 'A fast-forward makes no commit, so the tip is the branch tip you merged.'
checks:
  - name: main was moved to the branch tip
    run: cd /home/learner/lab/branches-and-merging/forward && git rev-parse main oven-timer
    expect: |
      53b034edd24c9756f71ab789738e343fcb3a8dbd
      53b034edd24c9756f71ab789738e343fcb3a8dbd
  - name: parents.txt holds the one parent of that commit
    run: cd /home/learner/lab/branches-and-merging/forward && cat parents.txt
    expect: |
      97493f5
  - name: No merge commit was made and the tree is clean
    run: cd /home/learner/lab/branches-and-merging/forward && ls -1 parents.txt && git rev-list --count --merges HEAD && git rev-list --count HEAD && git status --short --untracked-files=no
    expect: |
      parents.txt
      0
      5
solution: |
  cd /home/learner/lab/branches-and-merging/forward
  git merge --ff-only oven-timer
  git show -s --format='%p' HEAD
  git show -s --format='%p' HEAD > parents.txt
```

```task
id: merging-refuse-then-merge
title: Read the refusal, then merge for real
goal: |
  In `~/lab/branches-and-merging/diverged/` both branches have moved: `main` has a rota commit of its own and `oven-timer` has two commits.

  Do it in two steps:

  - try to merge `oven-timer` into `main` with `--ff-only`, and write the **last line** of what Git prints into `refused.txt`
  - then merge it properly, keeping the message Git generates

  Leave the tree clean.
setup: |
  MERGE_DIR=/home/learner/lab/branches-and-merging/diverged
  MERGE_SHAPE=diverged
  @include shared/merge-start.sh
hints:
  - 'The refusal is printed on stderr, so redirect it: a trailing 2>&1 puts it where a pipe can read it.'
  - 'tail -1 keeps the last line.'
  - 'git merge --no-edit <branch> accepts the generated message without opening an editor.'
checks:
  - name: refused.txt holds the refusal
    run: cd /home/learner/lab/branches-and-merging/diverged && cat refused.txt
    expect: |
      fatal: Not possible to fast-forward, aborting.
  - name: main now points at a merge of the two tips
    run: cd /home/learner/lab/branches-and-merging/diverged && git show -s --format='%s' HEAD && git rev-parse HEAD^1 HEAD^2
    expect: |
      Merge branch 'oven-timer'
      85453084234cf46efeb7500d344dfa1567073556
      53b034edd24c9756f71ab789738e343fcb3a8dbd
  - name: Both sides of the work are present and the tree is clean
    run: cd /home/learner/lab/branches-and-merging/diverged && ls -1 refused.txt && ls -1 rota.md timer.md && git rev-list --count HEAD && git status --short --untracked-files=no
    expect: |
      refused.txt
      rota.md
      timer.md
      7
solution: |
  cd /home/learner/lab/branches-and-merging/diverged
  git merge --ff-only oven-timer 2>&1 | tail -1
  git merge --ff-only oven-timer 2>&1 | tail -1 > refused.txt
  git merge --no-edit oven-timer
  git log --oneline --graph
```

```task
id: merging-no-ff
title: Force the record of an integration
goal: |
  `~/lab/branches-and-merging/record/` has `oven-timer` two commits ahead of `main`, so a merge would fast-forward.

  Merge it into `main` so that a merge commit is made anyway, with the message Git generates. Then write `trunk.txt` holding the subject line of every commit on `main`'s trunk — the first-parent path — newest first, one per line.
setup: |
  MERGE_DIR=/home/learner/lab/branches-and-merging/record
  @include shared/merge-start.sh
hints:
  - 'The option that forbids a fast-forward is --no-ff.'
  - "git log --first-parent --format='%s' follows only the first parent of each merge."
  - 'Remember --no-edit so the editor does not open.'
checks:
  - name: The merge commit has both tips as parents
    run: cd /home/learner/lab/branches-and-merging/record && git show -s --format='%s' HEAD && git rev-parse HEAD^1 HEAD^2
    expect: |
      Merge branch 'oven-timer'
      d2d69496d42fd01cb089efcdf87d2b3be21707c4
      53b034edd24c9756f71ab789738e343fcb3a8dbd
  - name: trunk.txt skips the merged-in commits
    run: cd /home/learner/lab/branches-and-merging/record && cat trunk.txt
    expect: |
      Merge branch 'oven-timer'
      Note the delivery window
      Add the oven list
      Start the yard book
  - name: The history has one merge in it and the tree is clean
    run: cd /home/learner/lab/branches-and-merging/record && ls -1 trunk.txt && git rev-list --count --merges HEAD && git rev-list --count HEAD && git status --short --untracked-files=no
    expect: |
      trunk.txt
      1
      6
solution: |
  cd /home/learner/lab/branches-and-merging/record
  git merge --no-ff --no-edit oven-timer
  git log --first-parent --format='%s'
  git log --first-parent --format='%s' > trunk.txt
```

```task
id: merging-squash
title: Squash a branch in and see what is missing
goal: |
  `~/lab/branches-and-merging/flatten/` has `oven-timer` two commits ahead of `main`.

  Bring the branch's work onto `main` as **one ordinary commit**, with the message `Add the timer notes`, using the merge option that stages the combined change without committing.

  Then record what the squash cost: write `unmerged.txt` holding the number of commits that are on `oven-timer` and not on `main` after you have committed.
setup: |
  MERGE_DIR=/home/learner/lab/branches-and-merging/flatten
  @include shared/merge-start.sh
hints:
  - 'git merge --squash <branch> stages the change and stops; you make the commit yourself.'
  - 'git rev-list --count main..oven-timer counts what is on the branch and not on main.'
  - 'The answer is not zero, which is the point of the task.'
checks:
  - name: main has one new commit with one parent
    run: cd /home/learner/lab/branches-and-merging/flatten && git show -s --format='%s' HEAD && git show -s --format='%p' HEAD && git rev-list --count HEAD
    expect: |
      Add the timer notes
      d2d6949
      4
  - name: The branch's work is in it
    run: cd /home/learner/lab/branches-and-merging/flatten && git show HEAD:timer.md && git show HEAD:oven.md
    expect: |
      Timer runs from the wall socket.
      Deck oven: 40 minutes
      Rack oven: 25 minutes
      Timer: 90 seconds a side
  - name: unmerged.txt records that the branch's commits are still not in main
    run: cd /home/learner/lab/branches-and-merging/flatten && cat unmerged.txt && git rev-list --count main..oven-timer && git status --short --untracked-files=no
    expect: |
      2
      2
solution: |
  cd /home/learner/lab/branches-and-merging/flatten
  git merge --squash oven-timer
  git status --short
  git commit -q -m 'Add the timer notes'
  git show -s --format='%h %p %s' HEAD
  git rev-list --count main..oven-timer > unmerged.txt
  cat unmerged.txt
```
