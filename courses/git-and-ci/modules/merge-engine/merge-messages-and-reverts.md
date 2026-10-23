---
id: merge-messages-and-reverts
title: Merge messages and reversions
summary: "Where a merge commit's message comes from, and how to put more in it: git fmt-merge-msg is the plumbing that writes it, --log adds a shortlog of what is arriving, and merge.log turns that on for good. Then the other half: undoing a merge with git revert -m 1, the trap that follows — Git still thinks the branch is merged, so re-merging does nothing — and reverting the revert to bring the work back."
minutes: 50
objectives:
  - "Explain where the default merge message comes from and generate one with git fmt-merge-msg"
  - "Add a shortlog of the incoming commits with --log, --log=<n> and the merge.log setting"
  - "Revert a merge with git revert -m 1 and read the message Git writes"
  - "Explain why git merge says Already up to date after a merge has been reverted"
  - "Bring reverted work back by reverting the revert, and check the result against the branch"
sources:
  - title: "git-fmt-merge-msg"
    url: https://git-scm.com/docs/git-fmt-merge-msg
  - title: "git-revert"
    url: https://git-scm.com/docs/git-revert
  - title: "How to revert a faulty merge"
    url: https://git-scm.com/docs/howto/revert-a-faulty-merge
resources:
  - title: "git-config, merge.log and merge.branchdesc"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-mergelog
    kind: reference
    note: "The settings that change what goes into a merge message without typing an option every time."
---

## Where a merge message comes from

`Merge branch 'oven-timer'` is not a string `git merge` hard-codes. It is generated, by a plumbing command of the kind [[git-internals]] is full of, from the same input the merge uses.

```console runnable
$ mkdir -p ~/lab/merge-engine/messages

$ cd ~/lab/merge-engine/messages

$ git init -b main -q

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'The yard opens at five.\n' > yard.md

$ git add yard.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Start the yard book'

$ git switch -q -c oven-timer

$ printf 'Timer runs from the wall socket.\n' > timer.md

$ git add timer.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -m 'Describe the timer'

$ printf 'Deck oven: 40 minutes\n' > oven.md

$ git add oven.md

$ GIT_AUTHOR_DATE='2026-09-21T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T08:00:00+00:00' git commit -q -m 'Add the oven list'

$ printf 'Timer: 90 seconds a side\n' >> oven.md

$ GIT_AUTHOR_DATE='2026-09-21T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T09:00:00+00:00' git commit -q -a -m 'Time the deck oven'

$ git switch main
Switched to branch 'main'

$ printf 'Deliveries leave at six.\n' >> yard.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -a -m 'Note the delivery window'

$ git log --oneline --graph --all
* f465321 Note the delivery window
| * d9fe346 Time the deck oven
| * 9cc4555 Add the oven list
| * e9a0036 Describe the timer
|/  
* f49d96f Start the yard book
```

Two lines of work on the branch and one on `main`, which is the ordinary shape of a merge.

```console runnable
$ git fetch . oven-timer
From .
 * branch            oven-timer -> FETCH_HEAD

$ cat .git/FETCH_HEAD
d9fe3469e3dce5348740dbde0f41072a7d943254		branch 'oven-timer' of .

$ git fmt-merge-msg < .git/FETCH_HEAD
Merge branch 'oven-timer'

$ git fmt-merge-msg --log < .git/FETCH_HEAD
Merge branch 'oven-timer'

* oven-timer:
  Time the deck oven
  Add the oven list
  Describe the timer

$ git fmt-merge-msg --log=2 < .git/FETCH_HEAD
Merge branch 'oven-timer'

* oven-timer: (3 commits)
  Time the deck oven
  Add the oven list
  ...

$ git config set --local merge.log true

$ git fmt-merge-msg -F .git/FETCH_HEAD
Merge branch 'oven-timer'

* oven-timer:
  Time the deck oven
  Add the oven list
  Describe the timer

$ git config unset merge.log
```

`git fetch . oven-timer` fetches from this repository into `.git/FETCH_HEAD`, which is a plain text file: one line per fetched ref, each with its hash, whether it is for merging, and a description. That file is the input.

`git fmt-merge-msg` reads it and prints the message. With no options it prints the one line everybody knows. With `--log` it adds a shortlog of the commits being merged, newest first, under a `* oven-timer:` heading — which is a far better record of what arrived than a hash. `--log=2` limits it, printing the count and an ellipsis for the rest. `merge.log` sets it permanently, and `-F <file>` reads the input from a file instead of standard input.

This is how the merge builds its own message, and it is how a script builds one: generate the message, merge with `--no-commit`, commit with `-F`. The porcelain route is simply `git merge --log`.

```console runnable
$ GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' git merge --no-edit --log oven-timer
Merge made by the 'ort' strategy.
 oven.md  | 2 ++
 timer.md | 1 +
 2 files changed, 3 insertions(+)
 create mode 100644 oven.md
 create mode 100644 timer.md

$ git log -1 --format=%B
Merge branch 'oven-timer'

* oven-timer:
  Time the deck oven
  Add the oven list
  Describe the timer


$ git show -s --format="%h %p %s" HEAD
5d3d7fa f465321 d9fe346 Merge branch 'oven-timer'

$ ls
oven.md
timer.md
yard.md

$ git branch --merged main
* main
  oven-timer
```

The merge commit now carries the shortlog, `%p` shows the two parents, and the branch is merged — `git branch --merged main` lists it.

## Undoing a merge

Suppose that merge was wrong. The branch was not ready, and `main` needs to go back to how it was, without rewriting anything: the merge is already pushed and other people have it.

```console runnable
$ git revert HEAD
error: commit 5d3d7fa01bd401dc3ad79b71994e3ac11ed77d35 is a merge but no -m option was given.
fatal: revert failed

$ GIT_AUTHOR_DATE='2026-09-23T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T08:00:00+00:00' git revert -m 1 --no-edit HEAD
[main 5f88fd1] Revert "Merge branch 'oven-timer'"
 Date: Wed Sep 23 08:00:00 2026 +0000
 2 files changed, 3 deletions(-)
 delete mode 100644 oven.md
 delete mode 100644 timer.md

$ REV=$(git rev-parse HEAD); echo $REV
5f88fd141519334983999add352111be1ca85c65

$ git log -1 --format=%B
Revert "Merge branch 'oven-timer'"

This reverts commit 5d3d7fa01bd401dc3ad79b71994e3ac11ed77d35, reversing
changes made to f465321a543d3040d1b82c7b62528e4e8a486a02.


$ git show --stat HEAD
commit 5f88fd141519334983999add352111be1ca85c65
Author: Hillside Bakery <bakery@example.com>
Date:   Wed Sep 23 08:00:00 2026 +0000

    Revert "Merge branch 'oven-timer'"
    
    This reverts commit 5d3d7fa01bd401dc3ad79b71994e3ac11ed77d35, reversing
    changes made to f465321a543d3040d1b82c7b62528e4e8a486a02.

 oven.md  | 2 --
 timer.md | 1 -
 2 files changed, 3 deletions(-)

$ ls
yard.md

$ git status --short
```

`git revert HEAD` refuses: `commit 5d3d7fa… is a merge but no -m option was given.` A revert applies a change in reverse, and a merge commit has no single change — it has one diff per parent. `-m 1` says "treat the first parent as the mainline", which means "undo what the second parent brought in". `-m 2` would undo what the first brought in, which is almost never what you want.

The revert is an ordinary commit on `main` with the branch's files deleted, and Git writes the message for it: `Revert "Merge branch 'oven-timer'"`, then the sentence that matters — `This reverts commit 5d3d7fa…, reversing changes made to f465321…` — naming both the merge and the mainline parent it was reversed against.

`ls` shows only `yard.md`. The yard book is back to where it was, and the history records every step of how it got there.

## The trap

```console runnable
$ git merge --no-edit oven-timer
Already up to date.

$ ls
yard.md

$ git branch --merged main
* main
  oven-timer

$ git log --oneline --graph -4
* 5f88fd1 Revert "Merge branch 'oven-timer'"
*   5d3d7fa Merge branch 'oven-timer'
|\  
| * d9fe346 Time the deck oven
| * 9cc4555 Add the oven list
```

Merging the branch again does nothing: **`Already up to date.`**

This is the part that surprises people, and it follows from what a merge is. `git merge` looks at the graph, not at the content. The merge commit `5d3d7fa` is still in `main`'s history, so `oven-timer`'s tip is still an ancestor of `main`, so there is nothing to merge — `git branch --merged main` agrees. The revert deleted the *files*; it did not remove the *merge*.

The branch's work is therefore in a state no command will fix on its own: recorded as merged, and absent from the tree.

```console runnable
$ git switch -q oven-timer

$ printf 'Rack oven: 25 minutes\n' > rack.md

$ git add rack.md

$ GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' git commit -q -m 'Time the rack oven'

$ git switch main
Switched to branch 'main'

$ GIT_AUTHOR_DATE='2026-09-24T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T08:00:00+00:00' git merge --no-edit oven-timer
Merge made by the 'ort' strategy.
 rack.md | 1 +
 1 file changed, 1 insertion(+)
 create mode 100644 rack.md

$ ls
rack.md
yard.md

$ git log --oneline --graph -6
*   ff83f1f Merge branch 'oven-timer'
|\  
| * 9861366 Time the rack oven
* | 5f88fd1 Revert "Merge branch 'oven-timer'"
* | 5d3d7fa Merge branch 'oven-timer'
|\| 
| * d9fe346 Time the deck oven
| * 9cc4555 Add the oven list
```

It gets worse when work continues. A new commit on the branch merges cleanly — `rack.md` arrives — because the merge base is now the old merge, so only the new commit is new. The files from the first merge are still missing, and nothing in the output hints at that. You have an integrated branch and a tree that is quietly wrong.

## Reverting the revert

```console runnable
$ git log --oneline --grep="^Revert"
5f88fd1 Revert "Merge branch 'oven-timer'"

$ GIT_AUTHOR_DATE='2026-09-24T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T09:00:00+00:00' git revert --no-edit $REV
[main aca423a] Reapply "Merge branch 'oven-timer'"
 Date: Thu Sep 24 09:00:00 2026 +0000
 2 files changed, 3 insertions(+)
 create mode 100644 oven.md
 create mode 100644 timer.md

$ git log -1 --format=%B
Reapply "Merge branch 'oven-timer'"

This reverts commit 5f88fd141519334983999add352111be1ca85c65.


$ ls
oven.md
rack.md
timer.md
yard.md

$ cat oven.md
Deck oven: 40 minutes
Timer: 90 seconds a side

$ git status --short

$ git log --oneline --graph -4
* aca423a Reapply "Merge branch 'oven-timer'"
*   ff83f1f Merge branch 'oven-timer'
|\  
| * 9861366 Time the rack oven
* | 5f88fd1 Revert "Merge branch 'oven-timer'"

$ git diff oven-timer main --stat
 yard.md | 1 +
 1 file changed, 1 insertion(+)
```

The fix is to undo the undo. `git revert` on the revert commit re-applies everything it removed, and since Git 2.41 the message says so: `Reapply "Merge branch 'oven-timer'"` rather than a double negative.

`oven.md` and `timer.md` are back with their contents, `rack.md` from the later merge is still there, and `git diff oven-timer main --stat` shows only `yard.md` — `main`'s own commit — which is exactly what a fully merged branch should look like.

Reverting the revert is the right move when the branch was fine and the revert was the mistake, and it is the one undo in [[undo-and-recovery]] that is safe on a branch other people have already pulled. If the branch was genuinely broken and was later **fixed**, the reapply would bring back the broken state along with everything else; the usual advice then is to start a fresh branch from the fixed work rather than resurrect the old merge. Either way, the thing to avoid is doing nothing and assuming the next merge will sort it out, because it will not.

## What to remember

A merge message is generated by `git fmt-merge-msg` from `FETCH_HEAD`; `--log` adds a shortlog of the incoming commits, `--log=<n>` caps it, and `merge.log` turns it on for every merge. Reverting a merge needs `-m 1` to say which parent is the mainline, and the commit it makes says which merge it reversed and against which parent. After that revert the branch still counts as merged — `git merge` says `Already up to date.` and later commits merge on top of a tree that is missing the earlier work — so bringing it back means reverting the revert, which Git labels `Reapply`. Check the result with `git diff <branch> main` before you call it integrated.

```quiz
id: revert-m-one
question: "Why does git revert refuse to revert a merge commit without -m?"
options:
  - text: "A merge has more than one parent, so Git cannot tell which diff to reverse"
    correct: true
  - "Reverting a merge is forbidden unless the merge is the current HEAD"
  - "The merge has no diff of its own, so there is nothing to reverse"
  - "-m supplies the message, which merges do not have"
explain: "A revert applies a change backwards, and a merge's change depends on which parent you measure it against. -m 1 names the first parent as the mainline, so the second parent's contribution is what gets undone."
```

```quiz
id: revert-already-up-to-date
question: "You reverted a merge of feature into main. Now git merge feature says Already up to date. Why?"
options:
  - text: "The merge commit is still in main's history, so feature's tip is still an ancestor of main"
    correct: true
  - "The revert recorded feature as merged in .git/MERGE_HEAD"
  - "Git caches the result of the last merge of that branch"
  - "The revert moved main's branch pointer to feature's tip"
explain: "Merging is decided from the graph. Reverting changed the content on main and added a commit; it did not remove the merge, so nothing about the ancestry changed."
```

```quiz
id: revert-log-option
question: "What does git merge --log add to the merge commit's message?"
options:
  - text: "A shortlog of the commits being merged, newest first"
    correct: true
  - "The full diff of the branch being merged"
  - "A line naming the merge strategy that was used"
  - "The reflog entries for both branches"
explain: "It is the same thing git fmt-merge-msg --log prints: a `* branch:` heading with one line per incoming commit subject. merge.log makes it the default."
```

```quiz
id: revert-reapply
question: "After reverting a merge and then reverting that revert, what is the state of the branch's work in main?"
options:
  - text: "Present again, and the branch is still recorded as merged"
    correct: true
  - "Present, but the branch must be merged a second time to be recorded"
  - "Absent: two reverts cancel to the state before the merge"
  - "Present only for files that were not changed since the first merge"
explain: "The second revert re-applies the content the first one removed. The ancestry never changed through any of it, so the branch stayed merged the whole time."
```

```task
id: revert-log-every-merge
title: Put the incoming commits in the message
goal: |
  The button below creates `~/lab/merge-engine/logged/`, where `oven-timer` has three commits that `main` has not seen.

  Set this repository — and only this repository — so that **every** merge message carries a shortlog of the commits being merged, then merge `oven-timer` without passing any extra options to `git merge`.

  The merge commit's message must end up as the one-line subject followed by the three branch commits, newest first.
setup: |
  REVERT_DIR=/home/learner/lab/merge-engine/logged
  @include shared/revert-start.sh
hints:
  - 'The setting has the same name as the option that does it once.'
  - 'git config set --local merge.log true keeps it to this repository.'
  - 'git merge --no-edit accepts the message Git generates without opening an editor.'
checks:
  - name: merge.log is set for this repository
    run: cd /home/learner/lab/merge-engine/logged && git config get merge.log
    expect: |
      true
  - name: The branch is merged and its files arrived
    run: cd /home/learner/lab/merge-engine/logged && git rev-list --count --merges HEAD && ls -1 && git status --short --untracked-files=no
    expect: |
      1
      oven.md
      timer.md
      yard.md
  - name: The message carries the shortlog
    run: cd /home/learner/lab/merge-engine/logged && git rev-list --count --merges HEAD && git log -1 --format=%B
    expect: |
      1
      Merge branch 'oven-timer'

      * oven-timer:
        Time the deck oven
        Add the oven list
        Describe the timer
solution: |
  cd /home/learner/lab/merge-engine/logged
  git config set --local merge.log true
  git merge --no-edit oven-timer
  git log -1 --format=%B
```

```task
id: revert-generate-the-message
title: Write the message with plumbing
goal: |
  In `~/lab/merge-engine/byhand/`, do the same job the long way round, the way a script would.

  Fetch `oven-timer` from this repository itself so that `.git/FETCH_HEAD` describes it, generate the merge message with the shortlog into `msg.txt`, then make the merge without committing and commit it with that file as the message.

  The result must be one merge commit whose message is exactly what `msg.txt` holds.
setup: |
  REVERT_DIR=/home/learner/lab/merge-engine/byhand
  @include shared/revert-start.sh
hints:
  - 'git fetch . oven-timer writes the ref into .git/FETCH_HEAD.'
  - 'git fmt-merge-msg --log < .git/FETCH_HEAD prints the message; redirect it into msg.txt.'
  - 'git merge --no-commit --no-ff oven-timer leaves the merge staged for git commit -F msg.txt.'
checks:
  - name: msg.txt holds the generated message
    run: cd /home/learner/lab/merge-engine/byhand && cat msg.txt
    expect: |
      Merge branch 'oven-timer'

      * oven-timer:
        Time the deck oven
        Add the oven list
        Describe the timer
  - name: One merge commit, with both parents
    run: cd /home/learner/lab/merge-engine/byhand && ls -1 msg.txt && git rev-list --count --merges HEAD && git show -s --format=%p HEAD | wc -w && git status --short --untracked-files=no
    expect: |
      msg.txt
      1
      2
  - name: The commit message is the generated one
    run: cd /home/learner/lab/merge-engine/byhand && ls -1 msg.txt && git log -1 --format=%B
    expect: |
      msg.txt
      Merge branch 'oven-timer'

      * oven-timer:
        Time the deck oven
        Add the oven list
        Describe the timer
solution: |
  cd /home/learner/lab/merge-engine/byhand
  git fetch . oven-timer
  git fmt-merge-msg --log < .git/FETCH_HEAD > msg.txt
  cat msg.txt
  git merge --no-commit --no-ff oven-timer
  git commit -F msg.txt
  git log -1 --format=%B
```

```task
id: revert-undo-the-merge
title: Take a merge back out
goal: |
  `~/lab/merge-engine/undo/` already has `oven-timer` merged into `main`.

  The branch was not ready. Take its work back out of `main` without rewriting any history: after you are done, `oven.md` and `timer.md` must be gone from the working tree, the merge commit must still be in the log, and the new commit must be the one Git writes for this, with its default message.

  Then record, in `still-merged.txt`, the output of asking Git which branches are merged into `main`.
setup: |
  REVERT_DIR=/home/learner/lab/merge-engine/undo
  REVERT_SHAPE=merged
  @include shared/revert-start.sh
hints:
  - 'A merge needs -m to say which parent is the mainline; the first parent is the branch you were on.'
  - '--no-edit accepts the message Git writes for the revert.'
  - 'git branch --merged main is the command whose output goes in the file.'
checks:
  - name: The files are gone and the merge is still in the log
    run: cd /home/learner/lab/merge-engine/undo && ls -1 still-merged.txt && git rev-list --count --merges HEAD && ls -1 yard.md && git log --oneline --format=%s -2
    expect: |
      still-merged.txt
      1
      yard.md
      Revert "Merge branch 'oven-timer'"
      Merge branch 'oven-timer'
  - name: Nothing of the branch is left in the tree
    run: cd /home/learner/lab/merge-engine/undo && ls -1 still-merged.txt && git ls-files && git status --short --untracked-files=no
    expect: |
      still-merged.txt
      yard.md
  - name: Git still counts the branch as merged
    run: cd /home/learner/lab/merge-engine/undo && cat still-merged.txt
    expect: |
      * main
        oven-timer
solution: |
  cd /home/learner/lab/merge-engine/undo
  git revert -m 1 --no-edit HEAD
  ls
  git branch --merged main > still-merged.txt
  cat still-merged.txt
```

```task
id: revert-bring-the-work-back
title: Bring reverted work back
goal: |
  In `~/lab/merge-engine/again/`, `oven-timer` was merged into `main` and the merge was then reverted, so the branch's files are gone while the merge is still in the history.

  The revert was the mistake. Before fixing it, show why merging again is not the answer: run the merge and save everything it prints into `tried.txt`.

  Then bring the work back without rewriting history and without touching the branch, so that `oven.md` and `timer.md` are in the working tree again.
setup: |
  REVERT_DIR=/home/learner/lab/merge-engine/again
  REVERT_SHAPE=reverted
  @include shared/revert-start.sh
hints:
  - 'git log --oneline --grep=Revert finds the commit that took the work out.'
  - 'A revert is an ordinary commit, so it can be reverted like any other — no -m needed.'
  - 'Save both streams: git merge --no-edit oven-timer > tried.txt 2>&1'
checks:
  - name: Merging again did nothing, and it is on the record
    run: cd /home/learner/lab/merge-engine/again && cat tried.txt
    expect: |
      Already up to date.
  - name: The files are back
    run: cd /home/learner/lab/merge-engine/again && ls -1 tried.txt && cat oven.md && cat timer.md
    expect: |
      tried.txt
      Deck oven: 40 minutes
      Timer: 90 seconds a side
      Timer runs from the wall socket.
  - name: It was done with a commit, not a rewrite
    run: cd /home/learner/lab/merge-engine/again && git rev-list --count HEAD && git log --oneline --format=%s -3 && git status --short --untracked-files=no
    expect: |
      8
      Reapply "Merge branch 'oven-timer'"
      Revert "Merge branch 'oven-timer'"
      Merge branch 'oven-timer'
solution: |
  cd /home/learner/lab/merge-engine/again
  git merge --no-edit oven-timer > tried.txt 2>&1
  cat tried.txt
  git log --oneline --grep=Revert
  git revert --no-edit HEAD
  ls
```
