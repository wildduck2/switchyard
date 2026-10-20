---
id: merge-rebase-and-worktree-hooks
title: "Merge, rewrite and worktree hooks"
summary: "Away from the commit, Git calls another five hooks: one when the working tree changes, two around a merge, one before a rebase, and one after any command that replaced a commit with a different one. This lesson installs all five as tracers and then drives them with `git switch`, `git restore`, `git worktree add`, four kinds of merge, `git commit --amend` and two rebases, reading the arguments each one is handed and finding out which commands run no hook at all."
minutes: 85
objectives:
  - "Read `post-checkout`'s three arguments, and tell a branch change from a file restore"
  - "Say which merges run `pre-merge-commit` and which run `pre-commit` instead"
  - "Read `post-merge`'s squash flag, and name the merges that never reach it"
  - "Refuse a rebase from `pre-rebase`, and read its upstream and branch arguments"
  - "Read the old and new object names `post-rewrite` receives on standard input"
  - "Explain why a reworded commit is reported to `post-rewrite` twice"
sources:
  - title: "githooks(5), post-checkout"
    url: https://git-scm.com/docs/githooks#_post_checkout
  - title: "githooks(5), pre-merge-commit and post-merge"
    url: https://git-scm.com/docs/githooks#_pre_merge_commit
  - title: "githooks(5), pre-rebase and post-rewrite"
    url: https://git-scm.com/docs/githooks#_pre_rebase
resources:
  - title: "git-merge(1)"
    url: https://git-scm.com/docs/git-merge
    kind: reference
    note: "What `--squash`, `--no-commit`, `--no-ff` and `--no-verify` each change about the run."
  - title: "git-rebase(1)"
    url: https://git-scm.com/docs/git-rebase
    kind: reference
    note: "The two argument forms a rebase can be called with, and what the sequencer does with each instruction."
  - title: "git-worktree(1)"
    url: https://git-scm.com/docs/git-worktree
    kind: reference
    note: "How a second working tree is added and removed, and what it shares with the first."
---

## Five hooks away from the commit

The commit hooks of the previous lesson all fire on one command. The five in this lesson fire on the commands that move the working tree, join two histories, or replace a commit with a different one. They are the hooks that notice when the files under your editor have changed underneath it, and the hooks a script watches when it wants to know that the commit it saw yesterday has a new name today.

The lab has a repository with one commit on `main` and seven branches growing straight out of it, so there is something to merge, something to squash, something to clash with, and something to rebase.

```console runnable
$ cd ~/lab/hooks-and-policy/rewrites

$ ls
book
policy

$ ls policy
new-subject
pick-to-reword
strict-pre-rebase
trace-post-checkout
trace-post-merge
trace-post-rewrite
trace-pre-commit
trace-pre-merge-commit
trace-pre-rebase

$ cd book

$ git log --oneline --decorate --all
d85e7e0 (bins) yard: move the bins
5aaed9b (gates) yard: bolt the side gate
d9fc51d (topic) yard: count the trays
9b04c93 yard: weigh the flour
2a61646 (clash) yard: open the gate later
4ec5f85 (rota) yard: draft the night rota
58255a2 (other) yard: open the gate earlier
73bd643 (side) yard: list the stalls
1bfc6f2 (HEAD -> main) yard: start the book
```

Every branch starts from the same commit, which is why the whole list fits on nine lines and nothing is merged into anything yet.

## Install all six tracers at once

Six scripts go in: the five hooks this lesson is about, plus `pre-commit` from the previous lesson, which is here to be told apart from `pre-merge-commit`. Each `trace-<name>` goes in under `<name>`, so a loop installs the lot.

```console runnable
$ for h in post-checkout pre-merge-commit post-merge pre-rebase post-rewrite pre-commit; do cp ../policy/trace-$h .git/hooks/$h; done

$ ls .git/hooks | grep -v sample
post-checkout
post-merge
post-rewrite
pre-commit
pre-merge-commit
pre-rebase
```

The scripts are already executable, so copying them is the whole installation. Every one of them prints a line naming itself and whatever it was handed, and then exits zero, so nothing in this lesson is refused except where the lesson refuses it on purpose.

## post-checkout: from, to, and whether it was a branch

`post-checkout` runs after Git has finished writing files into the working tree. It is given three arguments: the commit HEAD pointed at before, the commit it points at now, and a flag that is `1` when a whole branch was checked out and `0` when only some files were.

```console runnable
$ git switch side
Switched to branch 'side'
post-checkout: from 1bfc6f222c1af391c1ee5e7dcc4126f246c74c6c to 73bd6432a0f7add21a0ae417290cb753d7b93648, branch flag 1

$ git switch main
Switched to branch 'main'
post-checkout: from 73bd6432a0f7add21a0ae417290cb753d7b93648 to 1bfc6f222c1af391c1ee5e7dcc4126f246c74c6c, branch flag 1

$ git switch -c spare
Switched to a new branch 'spare'
post-checkout: from 1bfc6f222c1af391c1ee5e7dcc4126f246c74c6c to 1bfc6f222c1af391c1ee5e7dcc4126f246c74c6c, branch flag 1

$ git switch main
Switched to branch 'main'
post-checkout: from 1bfc6f222c1af391c1ee5e7dcc4126f246c74c6c to 1bfc6f222c1af391c1ee5e7dcc4126f246c74c6c, branch flag 1

$ git branch -d spare
Deleted branch spare (was 1bfc6f2).
```

Three things are worth reading twice. The first switch reports two different commits, because `side` and `main` are not in the same place. Creating a branch with `git switch -c` reports the *same* commit twice, because a new branch starts where you already are: nothing in the working tree changed, and the hook still ran. And the flag is `1` every time, because every one of those commands checked out a branch.

A hook that rebuilds something when the tree changes should compare `$1` with `$2` before doing any work. If they are equal, the files are the same files they were a moment ago.

## Single files, and the commands that run no hook

The same hook runs when you restore one path, with the flag set to `0` and both commits set to where HEAD already is.

```console runnable
$ echo "The ovens are lit at four." >> yard.md

$ git restore yard.md
post-checkout: from 1bfc6f222c1af391c1ee5e7dcc4126f246c74c6c to 1bfc6f222c1af391c1ee5e7dcc4126f246c74c6c, branch flag 0

$ echo "The ovens are lit at four." >> yard.md

$ git reset --hard HEAD
HEAD is now at 1bfc6f2 yard: start the book
```

`git restore` runs it; so does `git checkout -- <path>`, which is the older spelling of the same operation. `git reset --hard` does not run it at all, even though it rewrites every file in the tree. That is not a rule with a reason behind it so much as a fact to remember: the hook is attached to checkout, and reset is not a checkout.

## A new worktree starts from nothing

`git worktree add` checks out a branch into a second directory that shares the repository. That is a checkout, so the hook runs, and because there was no previous HEAD in that new tree, the first argument is the null object name: forty zeros.

```console runnable
$ git worktree add ../spare-tree -b spare
Preparing worktree (new branch 'spare')
HEAD is now at 1bfc6f2 yard: start the book
post-checkout: from 0000000000000000000000000000000000000000 to 1bfc6f222c1af391c1ee5e7dcc4126f246c74c6c, branch flag 1

$ git worktree list
/home/learner/lab/hooks-and-policy/rewrites/book       1bfc6f2 [main]
/home/learner/lab/hooks-and-policy/rewrites/spare-tree 1bfc6f2 [spare]

$ git worktree remove ../spare-tree

$ git branch -d spare
Deleted branch spare (was 1bfc6f2).
```

A hook that copies an ignored configuration file into every working tree can watch for those forty zeros and know it is looking at a tree that has never been set up before. Removing the worktree runs nothing; there is no `pre-worktree-remove`, and the files simply go.

## A fast-forward is not a checkout

A merge that only has to move the branch pointer forward does change the working tree, but it is not a checkout and does not report itself as one.

```console runnable
$ git merge side
Updating 1bfc6f2..73bd643
Fast-forward
 stalls.md | 2 ++
 1 file changed, 2 insertions(+)
 create mode 100644 stalls.md
post-merge: squash flag 0

$ git log --oneline -1
73bd643 yard: list the stalls
```

No `post-checkout`, and no `pre-merge-commit` either, because no commit was made. `post-merge` ran, and its single argument is `0`.

## pre-merge-commit, not pre-commit

When the two sides have both moved, the merge has to write a commit. That commit does not run `pre-commit`.

```console runnable
$ git merge --no-edit other
pre-merge-commit: no arguments; the tree is merged and the commit is next
Merge made by the 'ort' strategy.
 yard.md | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)
post-merge: squash flag 0

$ git log --oneline -1
4a295b6 Merge branch 'other'
```

`pre-merge-commit` is the hook for that commit, and the reason it exists is that most `pre-commit` hooks are written to check the changes a person typed. The content of a merge commit was computed by the merge machinery, so running a person's linter over it is usually wrong. Git draws the line for you by calling a different hook.

Note what `pre-merge-commit` is given: nothing. Like `pre-commit` it has no arguments, and like `pre-commit` a non-zero exit stops the commit. The message hooks still run after it, in the order the previous lesson established.

## The squash flag

`git merge --squash` takes the other branch's changes into the index and the working tree and makes no commit at all. The merge still finished, so `post-merge` runs, and this is where its one argument finally says something.

```console runnable
$ git merge --squash rota
Squash commit -- not updating HEAD
post-merge: squash flag 1
Automatic merge went well; stopped before committing as requested

$ git commit -m "yard: take in the night rota"
pre-commit: an ordinary commit is on its way
[main a37cbc9] yard: take in the night rota
 1 file changed, 2 insertions(+)
 create mode 100644 rota.md
```

The flag is `1`, and no commit exists yet. When the commit is then made by hand it is an ordinary commit, so it runs `pre-commit` and not `pre-merge-commit` — which makes sense, because the index it is committing was filled in by a merge but the commit itself has only one parent.

## A merge that stops never reaches either hook

A conflicted merge gets as far as writing conflict markers and then gives up.

```console runnable
$ git merge --no-edit clash
Auto-merging yard.md
CONFLICT (content): Merge conflict in yard.md
Automatic merge failed; fix conflicts and then commit the result.

$ git status --short
UU yard.md

$ git checkout --ours yard.md
Updated 1 path from the index
post-checkout: from a37cbc92a5a4549707b9440c997d4b53a6d881cf to a37cbc92a5a4549707b9440c997d4b53a6d881cf, branch flag 0

$ git add yard.md

$ git commit --no-edit
pre-commit: an ordinary commit is on its way
[main 410e3e0] Merge branch 'clash'
```

Neither `pre-merge-commit` nor `post-merge` ran. The commit that concludes the merge after the conflict is resolved runs `pre-commit`, not `pre-merge-commit`, even though it has two parents and Git supplies the merge message for it. If you are counting merges with a hook, `post-merge` will miss every merge a person had to finish by hand.

The `git checkout --ours` in the middle is a file-level checkout, which is why `post-checkout` appears there with the flag `0`.

## What `--no-commit` and `--no-verify` skip

Two options change which hooks a merge runs, and they do not change the same ones.

```console runnable
$ git merge --no-commit --no-ff gates
Automatic merge went well; stopped before committing as requested

$ git commit --no-edit
pre-commit: an ordinary commit is on its way
[main ab321f9] Merge branch 'gates'

$ git merge --no-verify --no-edit bins
Merge made by the 'ort' strategy.
 bins.md | 1 +
 1 file changed, 1 insertion(+)
 create mode 100644 bins.md
post-merge: squash flag 0
```

`--no-commit` stops before the commit, so `pre-merge-commit` never runs and neither does `post-merge`; the commit that follows is ordinary and runs `pre-commit`. `--no-verify` is the opposite shape: the merge runs to the end, so `post-merge` still fires, but `pre-merge-commit` and `commit-msg` are skipped on the way. As with `git commit`, `--no-verify` turns off the hooks that could refuse and leaves the ones that only report.

## post-rewrite, and the pairs on its input

`post-rewrite` runs after a command has replaced one or more commits with different ones. Its single argument is the name of the command that did it. Everything else arrives on standard input: one line per replaced commit, the old object name and the new one, separated by a space.

```console runnable
$ echo "The ovens are lit at four." >> yard.md

$ git commit -a -m "yard: note the oven"
pre-commit: an ordinary commit is on its way
[main 932c743] yard: note the oven
 1 file changed, 1 insertion(+)

$ git commit --amend -m "yard: note when the ovens are lit"
pre-commit: an ordinary commit is on its way
post-rewrite: command amend
post-rewrite:   932c7430e44bb34bee3a7c409bdaec2d66d829d0 c8843c9e632797155f405e51ff37a9dca722b0c5
[main c8843c9] yard: note when the ovens are lit
 Date: Tue Oct 20 11:37:15 2026 +0000
 1 file changed, 1 insertion(+)
```

The argument is `amend`, and the single line of input is the commit as it was and the commit as it is. A hook that keeps a note of review state, or of which commit a ticket refers to, reads those pairs and moves its notes across.

Reading standard input is not optional in the way it looks. A hook that exits without reading leaves Git writing into a pipe nobody is draining, so a careful `post-rewrite` reads to end of file even when it has nothing to do with what it finds.

## `pre-rebase` can say no

`pre-rebase` runs before a rebase starts, and a non-zero exit stops it. It is handed the upstream the branch is being replayed onto, and, when a branch was named on the command line, the name of that branch.

```console runnable
$ cp ../policy/strict-pre-rebase .git/hooks/pre-rebase

$ git rebase main topic
pre-rebase: upstream main, branch topic
pre-rebase: that branch is already published; rebase it somewhere else
error: The pre-rebase hook refused to rebase.

$ git branch --show-current
main
```

Two arguments this time, because the rebase named `topic` explicitly. The refusal costs nothing: the error comes back, the exit status is 1, and the branch you were standing on is still the branch you are standing on. This is the hook for a rule like "nobody rebases the release branch", and it is the only hook in this lesson that can prevent anything.

## A rebase, hook by hook

With the tracing hook back in place, the same rebase runs from the branch itself.

```console runnable
$ cp ../policy/trace-pre-rebase .git/hooks/pre-rebase

$ git switch topic
Switched to branch 'topic'
post-checkout: from c8843c9e632797155f405e51ff37a9dca722b0c5 to d9fc51d08d54e0df220492fa99bfeea5f86f46cf, branch flag 1

$ git rebase main
pre-rebase: upstream main, branch the current one
post-checkout: from d9fc51d08d54e0df220492fa99bfeea5f86f46cf to c8843c9e632797155f405e51ff37a9dca722b0c5, branch flag 1
post-rewrite: command rebase
post-rewrite:   9b04c9341f0b16a953b46e3507ff1ee11f811a59 aa992da10f13ce23dd4c940abe08a9599227aefa
post-rewrite:   d9fc51d08d54e0df220492fa99bfeea5f86f46cf 1d3aa3aabc0437a84d1bc02f4b1834eb0503f921
Successfully rebased and updated refs/heads/topic.

$ git log --oneline -3
1d3aa3a yard: count the trays
aa992da yard: weigh the flour
c8843c9 yard: note when the ovens are lit
```

Four things happened, in order. `pre-rebase` was called with one argument, because no branch was named and `topic` is simply where we stand. `post-checkout` reported the move onto the commit the replay starts from — a branch-level checkout, flag `1`. Then the commits were replayed, with no `pre-commit` for any of them: a rebase is Git's work, not yours, and the commit hooks stay out of it. Finally `post-rewrite` arrived with the command `rebase` and one line per commit that moved, old name and new name.

## A reword counts twice

`git rebase -i` can do more than move commits, and one of the things it does is reword a message, which it carries out by committing the old content and then amending it. The hooks report exactly that.

```console runnable
$ GIT_SEQUENCE_EDITOR=~/lab/hooks-and-policy/rewrites/policy/pick-to-reword GIT_EDITOR=~/lab/hooks-and-policy/rewrites/policy/new-subject git rebase -i HEAD~2
pre-rebase: upstream HEAD~2, branch the current one
post-checkout: from 1d3aa3aabc0437a84d1bc02f4b1834eb0503f921 to aa992da10f13ce23dd4c940abe08a9599227aefa, branch flag 1
pre-commit: an ordinary commit is on its way
post-rewrite: command amend
post-rewrite:   1d3aa3aabc0437a84d1bc02f4b1834eb0503f921 e467a51719c1bda8efb03b0ca928ac58da630bca
[detached HEAD e467a51] yard: count the trays in the rack
 Date: Sat Sep 26 07:00:00 2026 +0000
 1 file changed, 1 insertion(+)
 create mode 100644 trays.md
post-rewrite: command rebase
post-rewrite:   1d3aa3aabc0437a84d1bc02f4b1834eb0503f921 e467a51719c1bda8efb03b0ca928ac58da630bca
Successfully rebased and updated refs/heads/topic.

$ git log --oneline -2
e467a51 yard: count the trays in the rack
aa992da yard: weigh the flour
```

The interactive rebase used two stand-in editors from the `policy` folder, one to turn the second `pick` into a `reword` and one to write the new subject, so that nothing had to be typed into a real editor. What matters is the output: `pre-commit` ran, because the reword's amend is an ordinary commit; `post-rewrite` ran once with `amend` for that one commit; and `post-rewrite` ran again at the end with `rebase` and the full list.

A hook that counts rewrites will therefore count a reworded commit twice. The fix is to key on the pairs rather than on the number of calls: the same old name maps to the same new name both times, so a hook that records a mapping converges instead of double-counting.

## Where that leaves the repository

```console runnable
$ git switch main
Switched to branch 'main'
post-checkout: from e467a51719c1bda8efb03b0ca928ac58da630bca to c8843c9e632797155f405e51ff37a9dca722b0c5, branch flag 1

$ ls .git/hooks | grep -v sample | wc -l
6

$ git status --short --branch
## main
```

Six hooks installed, `main` back where it started, and nothing uncommitted. Everything in this lesson reported; only `pre-rebase` ever refused. The hooks that run on the other side of a push, where refusing is the whole point, are two lessons away.

```quiz
id: mrw-flag
question: "`post-checkout` runs with its third argument set to `0`. What happened?"
options:
  - id: a
    text: "A branch was checked out and the working tree did not change"
  - id: b
    text: "Some files were checked out, not a branch"
    correct: true
  - id: c
    text: "The checkout failed and Git is reporting the failure"
  - id: d
    text: "The repository has no commits yet"
explanation: "The third argument is a branch flag: `1` when a whole branch was checked out, `0` when individual paths were, as with `git restore <path>` or `git checkout -- <path>`. Whether the tree changed is answered by comparing the first two arguments, not by this one."
```

```quiz
id: mrw-which-commit-hook
question: "A merge of two diverged branches succeeds and writes a merge commit. Which hook runs before that commit?"
options:
  - id: a
    text: "`pre-commit`, as for any other commit"
  - id: b
    text: "`pre-merge-commit`"
    correct: true
  - id: c
    text: "Both, in that order"
  - id: d
    text: "Neither; merge commits are not hooked"
explanation: "Git calls `pre-merge-commit` instead of `pre-commit`, because the content of a merge commit was computed by the merge machinery rather than typed by a person. A conflicted merge finished by hand is different: that concluding commit runs `pre-commit`."
```

```quiz
id: mrw-squash-flag
question: "`post-merge` is called with `1`. What does that say?"
options:
  - id: a
    text: "One commit was created by the merge"
  - id: b
    text: "The merge had one conflict"
  - id: c
    text: "It was a squash merge, so no commit was made"
    correct: true
  - id: d
    text: "The merge was a fast-forward"
explanation: "The only argument `post-merge` gets is a squash flag: `1` after `git merge --squash`, which leaves the changes staged and makes no commit, and `0` for every other successful merge, fast-forwards included."
```

```quiz
id: mrw-rewrite-input
question: "What does a `post-rewrite` hook find on its standard input?"
options:
  - id: a
    text: "The commit message of each new commit"
  - id: b
    text: "One line per replaced commit, holding the old object name and the new one"
    correct: true
  - id: c
    text: "Nothing; everything is in the arguments"
  - id: d
    text: "The name of the command that did the rewriting"
explanation: "The command's name is the hook's single argument, `amend` or `rebase`. The pairs come on standard input, one line each, old name then new name, and a hook should read them to end of file even when it does nothing with them."
```

```quiz
id: mrw-no-verify
question: "A merge is run with `--no-verify`. Which of these still runs?"
options:
  - id: a
    text: "`post-merge`"
    correct: true
  - id: b
    text: "`pre-merge-commit`"
  - id: c
    text: "`commit-msg`"
  - id: d
    text: "None of them"
explanation: "`--no-verify` skips the hooks that could refuse — `pre-merge-commit` and `commit-msg` — and leaves the reporting hook alone. `post-merge` runs after a successful merge whatever options were given."
```

## Practice

```task
id: mrw-watch-a-merge
title: Tell the two commit hooks apart
goal: |
  In the lab's `book`, install the tracing `pre-merge-commit`, `pre-commit` and `post-merge` hooks from the `policy` folder.

  Merge the `side` branch into `main` first, which fast-forwards and is not the interesting one. Then merge `other` with `git merge --no-edit other`, which has to write a commit, and capture everything the hooks print during that second merge into `../merge.txt`.
hints:
  - 'Each `trace-<name>` script is installed as `.git/hooks/<name>`; they are executable already.'
  - 'Hooks write to standard error, so redirect it: `git merge --no-edit other 2> ../merge.txt`.'
  - 'Only the second merge is captured; the first is there to move `main` so the second cannot fast-forward.'
setup: |
  RHOOKS_DIR=/home/learner/lab/hooks-and-policy/merging
  @include shared/rewrite-hooks-start.sh
checks:
  - name: Two hooks ran, and pre-commit was not one of them
    run: "grep -oE '^[a-z-]+:' /home/learner/lab/hooks-and-policy/merging/merge.txt | tr -d ':'"
    expect: |
      pre-merge-commit
      post-merge
  - name: The squash flag was zero
    run: "grep post-merge /home/learner/lab/hooks-and-policy/merging/merge.txt"
    expect: "post-merge: squash flag 0"
  - name: And the commit it guarded has two parents
    run: "cd /home/learner/lab/hooks-and-policy/merging/book && git log -1 --format=%p | wc -w"
    expect: "2"
solution: |
  cd ~/lab/hooks-and-policy/merging/book
  cp ../policy/trace-pre-merge-commit .git/hooks/pre-merge-commit
  cp ../policy/trace-pre-commit .git/hooks/pre-commit
  cp ../policy/trace-post-merge .git/hooks/post-merge
  git merge side
  git merge --no-edit other 2> ../merge.txt
  cat ../merge.txt
```

```task
id: mrw-count-the-rewrites
title: Record what a rebase renamed
goal: |
  In the lab's `book`, install the tracing `post-rewrite` hook from the `policy` folder, switch to the `topic` branch and rebase it onto `side`.

  Write the hook's output to `../rewrites.txt`, so that the old and new name of every commit the rebase moved is recorded.
hints:
  - 'The script to install is `policy/trace-post-rewrite`, under the name `post-rewrite`.'
  - '`side` and `topic` both grew out of the first commit, so replaying one onto the other has real work to do.'
  - 'Redirect standard error of the whole rebase: `git rebase side 2> ../rewrites.txt`.'
setup: |
  RHOOKS_DIR=/home/learner/lab/hooks-and-policy/moving
  @include shared/rewrite-hooks-start.sh
checks:
  - name: The command was reported as a rebase
    run: "grep -o 'post-rewrite: command rebase' /home/learner/lab/hooks-and-policy/moving/rewrites.txt"
    expect: "post-rewrite: command rebase"
  - name: Both commits were reported, old name and new
    run: "grep -cE '^post-rewrite:   [0-9a-f]{40} [0-9a-f]{40}$' /home/learner/lab/hooks-and-policy/moving/rewrites.txt"
    expect: "2"
  - name: And every pair really did change the name
    run: "awk '/^post-rewrite:   / { if ($2 == $3) same++ } END { print same + 0 }' /home/learner/lab/hooks-and-policy/moving/rewrites.txt"
    expect: "0"
solution: |
  cd ~/lab/hooks-and-policy/moving/book
  cp ../policy/trace-post-rewrite .git/hooks/post-rewrite
  git switch topic
  git rebase side 2> ../rewrites.txt
  cat ../rewrites.txt
```

```task
id: mrw-stop-a-rebase
title: Refuse a rebase and prove nothing moved
goal: |
  In the lab's `book`, install the `strict-pre-rebase` script from the `policy` folder as the `pre-rebase` hook, then try to rebase the `topic` branch onto `side` by naming it on the command line, without leaving `main`.

  Write the hook's complaint and Git's own error to `../refused.txt`, and afterwards record where `topic` points in `../tip.txt`.
hints:
  - 'Naming the branch on the command line is `git rebase side topic`, which is what gives the hook its second argument.'
  - 'The hook writes to standard error, and so does Git: `git rebase side topic 2> ../refused.txt`.'
  - '`git rev-parse topic > ../tip.txt` records the tip; the rebase was refused, so it should still be the commit the fixture made.'
setup: |
  RHOOKS_DIR=/home/learner/lab/hooks-and-policy/blocking
  @include shared/rewrite-hooks-start.sh
checks:
  - name: The hook saw both arguments
    run: "grep 'upstream' /home/learner/lab/hooks-and-policy/blocking/refused.txt"
    expect: "pre-rebase: upstream side, branch topic"
  - name: And Git reported the refusal
    run: "grep 'refused' /home/learner/lab/hooks-and-policy/blocking/refused.txt"
    expect: "error: The pre-rebase hook refused to rebase."
  - name: topic is exactly where the fixture left it
    run: "cat /home/learner/lab/hooks-and-policy/blocking/tip.txt"
    expect: "d9fc51d08d54e0df220492fa99bfeea5f86f46cf"
solution: |
  cd ~/lab/hooks-and-policy/blocking/book
  cp ../policy/strict-pre-rebase .git/hooks/pre-rebase
  git rebase side topic 2> ../refused.txt
  git rev-parse topic > ../tip.txt
  cat ../refused.txt
```

```task
id: mrw-see-the-new-worktree
title: Catch a worktree being born
goal: |
  In the lab's `book`, install the tracing `post-checkout` hook from the `policy` folder, then add a second working tree at `../spare-tree` on a new branch called `spare`.

  Write the hook's output to `../born.txt`, where the null object name it reports can be read.
hints:
  - 'The script to install is `policy/trace-post-checkout`, under the name `post-checkout`.'
  - '`git worktree add ../spare-tree -b spare` makes the branch and the directory in one go.'
  - 'Redirect standard error: `git worktree add ../spare-tree -b spare 2> ../born.txt`.'
setup: |
  RHOOKS_DIR=/home/learner/lab/hooks-and-policy/linking
  @include shared/rewrite-hooks-start.sh
checks:
  - name: The hook reported a branch-level checkout out of nothing
    run: "grep -cE 'from 0{40} to [0-9a-f]{40}, branch flag 1' /home/learner/lab/hooks-and-policy/linking/born.txt"
    expect: "1"
  - name: And it was the first commit that landed there
    run: "grep -oE '[0-9a-f]{40}' /home/learner/lab/hooks-and-policy/linking/born.txt | tail -1"
    expect: "1bfc6f222c1af391c1ee5e7dcc4126f246c74c6c"
  - name: The second working tree is there
    run: "cd /home/learner/lab/hooks-and-policy/linking/book && git worktree list | wc -l"
    expect: "2"
solution: |
  cd ~/lab/hooks-and-policy/linking/book
  cp ../policy/trace-post-checkout .git/hooks/post-checkout
  git worktree add ../spare-tree -b spare 2> ../born.txt
  cat ../born.txt
```

The commit hooks these five sit beside are the previous lesson's; the rebases they watch are explained in [[rewriting-history]], and what the merge machinery was doing between `pre-merge-commit` and the commit it guards is [[merge-engine]].
