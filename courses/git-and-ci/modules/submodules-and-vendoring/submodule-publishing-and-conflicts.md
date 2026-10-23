---
id: submodule-publishing-and-conflicts
title: "Publishing submodule work and resolving gitlink conflicts"
summary: "A pin that points at a commit nobody else can fetch is the classic submodule failure: it works on your machine and on nobody else's. Git has a check for it and a mode that fixes it, and when two people move the same pin, a conflict shaped like nothing else in Git."
minutes: 95
objectives:
  - "Read a submodule change four ways with `git diff --submodule`"
  - "Catch an unpushed dependency commit with `git push --recurse-submodules=check`"
  - "Publish both repositories in the right order with `--recurse-submodules=on-demand`"
  - "Make the check permanent with `push.recurseSubmodules`"
  - "Recognise a rejected push caused by the dependency, not the project"
  - "Read a gitlink conflict: `UU`, the `U` status and the three staged commit ids"
  - "Resolve it in the submodule, then record the resolution with `git add`"
sources:
  - title: "git-push(1), --recurse-submodules"
    url: https://git-scm.com/docs/git-push#Documentation/git-push.txt---recurse-submodulescheckon-demandonlyno
  - title: "git-diff(1), --submodule"
    url: https://git-scm.com/docs/git-diff#Documentation/git-diff.txt---submoduleltformatgt
  - title: "gitsubmodules(7), merging"
    url: https://git-scm.com/docs/gitsubmodules
resources:
  - title: "git-config(1), push.recurseSubmodules"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-pushrecurseSubmodules
    kind: reference
    note: "Turning the check on for good, and the values it takes."
  - title: "git-ls-files(1), -u"
    url: https://git-scm.com/docs/git-ls-files#Documentation/git-ls-files.txt--u
    kind: reference
    note: "The unmerged stages, which is where a gitlink conflict keeps its three commit ids."
---

## The pin that nobody else can reach

The dangerous moment with submodules is not the day-to-day work. It is the push.

A commit in the superproject records a commit id from the dependency. If that commit only exists in the dependency checkout on your laptop, the superproject you just pushed is broken for everybody: they fetch the pin, go to clone the dependency at that commit, and it is not there.

The lab is two people, each with a clone of the project and of its one dependency, and two servers to push to.

```console runnable
$ cd ~/lab/submodules-and-vendoring/publishing

$ ls
book
desk
yard.git
yardlib.git

$ git -C book log --oneline
3a21bf4 deps: pin yardlib
148e2ec book: start the book

$ git -C book submodule status
 d52de1072fbf52c740083472339513de97d256e0 deps/yardlib (heads/main)

$ git -C book/deps/yardlib log --oneline
d52de10 yardlib: gate times
9a9474f yardlib: opening times

$ git -C book/deps/yardlib remote -v
origin	/home/learner/lab/submodules-and-vendoring/publishing/yardlib.git (fetch)
origin	/home/learner/lab/submodules-and-vendoring/publishing/yardlib.git (push)
```

Both clones have the dependency checked out on its own `main`, with an identity configured, so there is nothing in the way of committing in either place.

## A commit in the dependency

```console runnable
$ cd book

$ echo "The side gate opens at six." >> deps/yardlib/yardlib.md

$ git -C deps/yardlib commit -q -a -m "yardlib: the side gate"

$ git status
On branch main
Your branch is up to date with 'origin/main'.

Changes not staged for commit:
  (use "git add <file>..." to update what will be committed)
  (use "git restore <file>..." to discard changes in working directory)
	modified:   deps/yardlib (new commits)

no changes added to commit (use "git add" and/or "git commit -a")
```

The work happens in the submodule's own repository; the superproject notices only that the path is at a different commit. `(new commits)` beside the path is Git's way of saying *this is a submodule and it moved* rather than *this file changed*.

```console runnable
$ git diff --submodule=log
Submodule deps/yardlib d52de10..a3ef9fc:
  > yardlib: the side gate

$ git diff --submodule=diff
Submodule deps/yardlib d52de10..a3ef9fc:
diff --git a/deps/yardlib/yardlib.md b/deps/yardlib/yardlib.md
index bdaf86c..9e1c14b 100644
--- a/deps/yardlib/yardlib.md
+++ b/deps/yardlib/yardlib.md
@@ -1,2 +1,3 @@
 Opening times for the yard.
 The gate is locked at nine.
+The side gate opens at six.

$ git diff --submodule=short
diff --git a/deps/yardlib b/deps/yardlib
index d52de10..a3ef9fc 160000
--- a/deps/yardlib
+++ b/deps/yardlib
@@ -1 +1 @@
-Subproject commit d52de1072fbf52c740083472339513de97d256e0
+Subproject commit a3ef9fcb61202704ba307049910e90c67b9a1bd4
```

The same difference, three ways:

- `--submodule=log` lists the commits between the two ids. This is the default, and the one to read.
- `--submodule=diff` goes further and shows the dependency's actual content change, which is useful for a one-line fix and overwhelming for anything else.
- `--submodule=short` shows the raw truth: a tree entry whose value went from one commit id to another. It is what the gitlink really is.

```console runnable
$ git commit -q -a -m "deps: move yardlib to the side gate"

$ git log --oneline -1
3606a7a deps: move yardlib to the side gate
```

Committing in the superproject is what turns a moved checkout into a pin. Now the superproject says `3e7d060` and the dependency's server has never heard of it.

## The check

```console runnable
$ git push --recurse-submodules=check origin main
The following submodule paths contain changes that can
not be found on any remote:
  deps/yardlib

Please try

	git push --recurse-submodules=on-demand

or cd to the path and use

	git push

to push them to a remote.

fatal: Aborting.
fatal: the remote end hung up unexpectedly
```

`--recurse-submodules=check` is the whole lesson in one flag: before pushing, look at every submodule commit this push would record, and refuse if any of them cannot be found on a remote. The message names the path, suggests the fix, and exits without sending anything.

The final `fatal: the remote end hung up unexpectedly` is not a second problem. It is Git's push machinery noticing that the transfer it had started was aborted.

```console runnable
$ git push --recurse-submodules=on-demand origin main
Pushing submodule 'deps/yardlib'
To /home/learner/lab/submodules-and-vendoring/publishing/yardlib.git
   d52de10..a3ef9fc  main -> main
To /home/learner/lab/submodules-and-vendoring/publishing/yard.git
   3a21bf4..3606a7a  main -> main

$ git -C ../yardlib.git log --oneline
a3ef9fc yardlib: the side gate
d52de10 yardlib: gate times
9a9474f yardlib: opening times
```

`on-demand` does it in the right order: the dependency first, then the project. If the dependency push fails, the superproject push does not happen — which is exactly the ordering a release needs.

The other two values are `only`, which pushes the submodules and leaves the superproject alone, and `no`, which is the old behaviour of pushing the superproject and hoping.

```console runnable
$ git config set push.recurseSubmodules check

$ git config get push.recurseSubmodules
check
```

`push.recurseSubmodules` makes it the default for this clone. `check` is the right value for most people: it costs nothing, it never pushes anything you did not ask it to, and it catches the mistake before it reaches a server. [[configuration-and-credentials]] covers setting it once for every repository.

## Two people, one pin

```console runnable
$ cd ../desk

$ git log --oneline -1
3a21bf4 deps: pin yardlib

$ echo "The bins go out on Friday." > deps/yardlib/binday.md

$ git -C deps/yardlib add binday.md

$ git -C deps/yardlib commit -q -m "yardlib: bin day"

$ git commit -q -a -m "deps: move yardlib to bin day"

$ git submodule status
 5d7137df6e370cecd40e9b31c3c36b09e621d24b deps/yardlib (heads/main)
```

The other baker starts from the old pin, makes a different commit in the dependency, and moves the pin to that.

```console runnable
$ git push --recurse-submodules=on-demand origin main
Pushing submodule 'deps/yardlib'
To /home/learner/lab/submodules-and-vendoring/publishing/yardlib.git
 ! [rejected]        main -> main (fetch first)
error: failed to push some refs to '/home/learner/lab/submodules-and-vendoring/publishing/yardlib.git'
hint: Updates were rejected because the remote contains work that you do not
hint: have locally. This is usually caused by another repository pushing to
hint: the same ref. If you want to integrate the remote changes, use
hint: 'git pull' before pushing again.
hint: See the 'Note about fast-forwards' in 'git push --help' for details.
Unable to push submodule 'deps/yardlib'
fatal: failed to push all needed submodules
fatal: the remote end hung up unexpectedly
```

The rejection is from the *dependency's* server, not the project's: `main` there has moved on, so a plain push of the dependency is not a fast-forward. `on-demand` stops there, and `fatal: failed to push all needed submodules` says the superproject was never attempted. The ordering saved a broken pin from reaching the server.

```console runnable
$ git fetch origin
From /home/learner/lab/submodules-and-vendoring/publishing/yard
   3a21bf4..3606a7a  main       -> origin/main
Fetching submodule deps/yardlib
From /home/learner/lab/submodules-and-vendoring/publishing/yardlib
   d52de10..a3ef9fc  main       -> origin/main

$ git merge origin/main
hint: Recursive merging with submodules currently only supports trivial cases.
hint: Please manually handle the merging of each conflicted submodule.
hint: This can be accomplished with the following steps:
hint:  - go to submodule (deps/yardlib), and either merge commit a3ef9fc
hint:    or update to an existing commit which has merged those changes
hint:  - come back to superproject and run:
hint:
hint:       git add deps/yardlib
hint:
hint:    to record the above merge or update
hint:  - resolve any other conflicts in the superproject
hint:  - commit the resulting index in the superproject
hint:
hint: Disable this message with "git config set advice.submoduleMergeConflict false"
Failed to merge submodule deps/yardlib
CONFLICT (submodule): Merge conflict in deps/yardlib
Automatic merge failed; fix conflicts and then commit the result.
```

`git fetch` recursed into the submodule by itself — fetching a superproject fetches the dependencies it learns about — so both repositories now have both sides.

Then the merge, and a kind of conflict that only submodules produce. Git can merge two gitlinks when one is an ancestor of the other; here neither is, and it will not guess. The hint says exactly what to do, in order.

```console runnable
$ git status --short
UU deps/yardlib

$ git ls-files -u deps/yardlib
160000 d52de1072fbf52c740083472339513de97d256e0 1	deps/yardlib
160000 5d7137df6e370cecd40e9b31c3c36b09e621d24b 2	deps/yardlib
160000 a3ef9fcb61202704ba307049910e90c67b9a1bd4 3	deps/yardlib

$ git submodule status
U0000000000000000000000000000000000000000 deps/yardlib
```

Three ways of looking at the same stuck state:

- `UU deps/yardlib` — unmerged on both sides, the same marker a conflicted file gets.
- `git ls-files -u` — the three stages, and this is the interesting one: stage 1 is the pin they both started from, stage 2 is this side's pin, stage 3 is the other side's. All three are mode `160000`, so the conflict is literally *which commit id goes in the tree*.
- `git submodule status` — a `U` and a row of zeros, because there is no single recorded commit to report.

## Resolving it

```console runnable
$ git -C deps/yardlib merge --no-edit origin/main
Merge made by the 'ort' strategy.
 yardlib.md | 1 +
 1 file changed, 1 insertion(+)

$ git -C deps/yardlib log --oneline --graph -5
*   0783295 Merge remote-tracking branch 'origin/main'
|\  
| * a3ef9fc yardlib: the side gate
* | 5d7137d yardlib: bin day
|/  
* d52de10 yardlib: gate times
* 9a9474f yardlib: opening times

$ git add deps/yardlib

$ git status --short
M  deps/yardlib
```

The resolution happens in the dependency, not in the superproject. Merging the other side inside the submodule produces a commit that contains both lines of work — and now there is a single commit id that is a descendant of both pins, which is a thing the superproject can record.

`git add deps/yardlib` stages that id, and the conflict is over. The merge in the submodule is an ordinary merge, with all the ordinary options from [[merge-engine]]; nothing about being a submodule changes it.

```console runnable
$ git commit --no-edit -q

$ git log --oneline --graph -4
*   8a7c8fe Merge remote-tracking branch 'origin/main'
|\  
| * 3606a7a deps: move yardlib to the side gate
* | cb78ad8 deps: move yardlib to bin day
|/  
* 3a21bf4 deps: pin yardlib

$ git push --recurse-submodules=on-demand origin main
Pushing submodule 'deps/yardlib'
To /home/learner/lab/submodules-and-vendoring/publishing/yardlib.git
   a3ef9fc..0783295  main -> main
To /home/learner/lab/submodules-and-vendoring/publishing/yard.git
   3606a7a..8a7c8fe  main -> main
```

Two merge commits, one in each repository, and `on-demand` publishes them in the order that keeps the pin reachable.

Note the order the dependency's push takes: the merge commit in the dependency is pushed first, and only then the superproject commit that points at it. At no moment is there a commit on the project's server whose pin is missing from the dependency's.

```console runnable
$ cd ../book

$ git pull --recurse-submodules
From /home/learner/lab/submodules-and-vendoring/publishing/yard
   3606a7a..8a7c8fe  main       -> origin/main
Fetching submodule deps/yardlib
From /home/learner/lab/submodules-and-vendoring/publishing/yardlib
   a3ef9fc..0783295  main       -> origin/main
Updating 3606a7a..8a7c8fe
Fast-forward
 deps/yardlib | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)
Submodule path 'deps/yardlib': checked out '0783295413de1cca3cc24db92a96bd5ea280774a'

$ git submodule status
 0783295413de1cca3cc24db92a96bd5ea280774a deps/yardlib (remotes/origin/HEAD)

$ cat deps/yardlib/yardlib.md
Opening times for the yard.
The gate is locked at nine.
The side gate opens at six.

$ ls deps/yardlib
binday.md
yardlib.md
```

On the other side, `git pull --recurse-submodules` fetches both and checks out the newly pinned commit. The dependency is now reported as `remotes/origin/HEAD` rather than `heads/main`, because the checkout is detached at a commit that the local `main` has not caught up with — the pull moved the checkout, not the submodule's branch.

```console runnable
$ cd ..

$ git -C yard.git log --oneline
8a7c8fe Merge remote-tracking branch 'origin/main'
cb78ad8 deps: move yardlib to bin day
3606a7a deps: move yardlib to the side gate
3a21bf4 deps: pin yardlib
148e2ec book: start the book

$ git -C yardlib.git log --oneline --graph
*   0783295 Merge remote-tracking branch 'origin/main'
|\  
| * a3ef9fc yardlib: the side gate
* | 5d7137d yardlib: bin day
|/  
* d52de10 yardlib: gate times
* 9a9474f yardlib: opening times
```

Both servers hold the whole story, and every pin on the project's server points at a commit that exists on the dependency's.

## Practice

```task
id: publish-push-both
title: Publish the dependency and the pin
goal: |
  In the lab, work in `book`. Add the line `The side gate opens at six.` to `deps/yardlib/yardlib.md`, commit it in the dependency with the message `yardlib: the side gate`, and commit the moved pin in the project with the message `deps: move yardlib to the side gate`.

  Then publish both, in one command, in an order that never leaves an unreachable pin on the server.
hints:
  - 'The dependency commit is made inside it: `git -C deps/yardlib commit -q -a -m "yardlib: the side gate"`.'
  - '`git commit -a` in the superproject stages the moved gitlink like any other tracked change.'
  - '`git push --recurse-submodules=on-demand origin main` pushes the dependency first and the project second.'
setup: |
  SUBP_DIR=/home/learner/lab/submodules-and-vendoring/shipping
  @include shared/publish-start.sh
checks:
  - name: The dependency's server has the new commit
    run: "git -C /home/learner/lab/submodules-and-vendoring/shipping/yardlib.git log --oneline -1 --format=%s"
    expect: "yardlib: the side gate"
  - name: The project's server has the moved pin
    run: "git -C /home/learner/lab/submodules-and-vendoring/shipping/yard.git log --oneline -1 --format=%s"
    expect: "deps: move yardlib to the side gate"
  - name: The pin on the server names the commit the dependency's server holds
    run: "cd /home/learner/lab/submodules-and-vendoring/shipping && git -C yardlib.git log -1 --format=%s \"$(git -C yard.git ls-tree main deps/yardlib | awk '{print $3}')\""
    expect: "yardlib: the side gate"
  - name: Both commits were made, and nothing is left uncommitted
    run: "cd /home/learner/lab/submodules-and-vendoring/shipping/book && git log --oneline | wc -l && git status --short | wc -l"
    expect: |
      3
      0
solution: |
  cd ~/lab/submodules-and-vendoring/shipping/book
  echo "The side gate opens at six." >> deps/yardlib/yardlib.md
  git -C deps/yardlib commit -q -a -m "yardlib: the side gate"
  git commit -q -a -m "deps: move yardlib to the side gate"
  git push --recurse-submodules=on-demand origin main
```

```task
id: publish-refuse-the-dangling-pin
title: Catch the unreachable pin
goal: |
  In the lab, work in `book`. Add the line `The side gate opens at six.` to `deps/yardlib/yardlib.md`, commit it in the dependency, and commit the moved pin in the project — but do not publish the dependency.

  Push the project in the mode that refuses when a recorded dependency commit cannot be found on any remote, writing everything the push says into `../refused.txt`.
hints:
  - '`git push --recurse-submodules=check origin main > ../refused.txt 2>&1` writes both streams into the file.'
  - 'The refusal names the submodule path it could not find a remote copy of.'
  - 'Check afterwards that neither server moved.'
setup: |
  SUBP_DIR=/home/learner/lab/submodules-and-vendoring/gatekeeping
  @include shared/publish-start.sh
checks:
  - name: The refusal names the path
    run: "grep -c 'deps/yardlib' /home/learner/lab/submodules-and-vendoring/gatekeeping/refused.txt"
    expect: "1"
  - name: And suggests the mode that would work
    run: "grep -o 'git push --recurse-submodules=on-demand' /home/learner/lab/submodules-and-vendoring/gatekeeping/refused.txt"
    expect: "git push --recurse-submodules=on-demand"
  - name: The pin moved locally and the project's server did not
    run: "cd /home/learner/lab/submodules-and-vendoring/gatekeeping && git -C book log --oneline | wc -l && git -C yard.git log --oneline | wc -l"
    expect: |
      3
      2
  - name: And the dependency commit exists only in the clone
    run: "cd /home/learner/lab/submodules-and-vendoring/gatekeeping && git -C book/deps/yardlib log --oneline | wc -l && git -C yardlib.git log --oneline | wc -l"
    expect: |
      3
      2
solution: |
  cd ~/lab/submodules-and-vendoring/gatekeeping/book
  echo "The side gate opens at six." >> deps/yardlib/yardlib.md
  git -C deps/yardlib commit -q -a -m "yardlib: the side gate"
  git commit -q -a -m "deps: move yardlib to the side gate"
  git push --recurse-submodules=check origin main > ../refused.txt 2>&1
  cat ../refused.txt
```

```task
id: publish-collide-on-the-pin
title: Collide on the pin
goal: |
  In the lab, make both bakers move the same pin to different commits.

  In `book`, add the line `The side gate opens at six.` to `deps/yardlib/yardlib.md`, commit it in the dependency, commit the moved pin, and publish both.

  In `desk`, add a file `deps/yardlib/binday.md` holding the line `The bins go out on Friday.`, commit it in the dependency, and commit the moved pin. Then fetch the project's server and merge `origin/main`, writing everything the merge says into `../conflict.txt`.
hints:
  - 'Publish from `book` with `git push --recurse-submodules=on-demand origin main`.'
  - 'A plain `git fetch origin` in `desk` brings down the other side of both repositories.'
  - '`git merge origin/main > ../conflict.txt 2>&1` records the conflict without stopping you reading it afterwards.'
setup: |
  SUBP_DIR=/home/learner/lab/submodules-and-vendoring/colliding
  @include shared/publish-start.sh
checks:
  - name: The merge reported a submodule conflict
    run: "grep -o 'CONFLICT (submodule): Merge conflict in deps/yardlib' /home/learner/lab/submodules-and-vendoring/colliding/conflict.txt"
    expect: "CONFLICT (submodule): Merge conflict in deps/yardlib"
  - name: The path is unmerged on both sides
    run: "cd /home/learner/lab/submodules-and-vendoring/colliding/desk && git status --short"
    expect: "UU deps/yardlib"
  - name: Three commit ids are staged for it
    run: "cd /home/learner/lab/submodules-and-vendoring/colliding/desk && git ls-files -u deps/yardlib | wc -l"
    expect: "3"
  - name: And every one of them is a gitlink
    run: "cd /home/learner/lab/submodules-and-vendoring/colliding/desk && git ls-files -u deps/yardlib | grep -c '^160000'"
    expect: "3"
solution: |
  cd ~/lab/submodules-and-vendoring/colliding/book
  echo "The side gate opens at six." >> deps/yardlib/yardlib.md
  git -C deps/yardlib commit -q -a -m "yardlib: the side gate"
  git commit -q -a -m "deps: move yardlib to the side gate"
  git push --recurse-submodules=on-demand origin main
  cd ../desk
  echo "The bins go out on Friday." > deps/yardlib/binday.md
  git -C deps/yardlib add binday.md
  git -C deps/yardlib commit -q -m "yardlib: bin day"
  git commit -q -a -m "deps: move yardlib to bin day"
  git fetch origin
  git merge origin/main > ../conflict.txt 2>&1
  cat ../conflict.txt
```

```task
id: publish-settle-the-pin
title: Settle the pin
goal: |
  In the lab, make the same collision as before — `book` publishes a dependency commit and a moved pin, `desk` makes its own and merges `origin/main` into it — and then resolve it.

  Merge the other side inside the dependency, record the resolved pin in the project, commit the merge, and publish both from `desk`.
hints:
  - 'Resolve in the submodule first: `git -C deps/yardlib merge --no-edit origin/main`.'
  - '`git add deps/yardlib` records the merged commit id as the resolution.'
  - '`git commit --no-edit` takes the merge message Git prepared; then publish with `--recurse-submodules=on-demand`.'
setup: |
  SUBP_DIR=/home/learner/lab/submodules-and-vendoring/settling
  @include shared/publish-start.sh
checks:
  - name: The project's history holds both pin moves and the merge
    run: "cd /home/learner/lab/submodules-and-vendoring/settling/desk && git log --oneline | wc -l"
    expect: "5"
  - name: The dependency's history holds both commits and its own merge
    run: "cd /home/learner/lab/submodules-and-vendoring/settling/desk/deps/yardlib && git log --oneline | wc -l"
    expect: "5"
  - name: Both sides' work is in the checkout
    run: "cd /home/learner/lab/submodules-and-vendoring/settling/desk && ls deps/yardlib"
    expect: |
      binday.md
      yardlib.md
  - name: And both servers have the result
    run: "cd /home/learner/lab/submodules-and-vendoring/settling && git -C yard.git log --oneline | wc -l; git -C yardlib.git log --oneline | wc -l"
    expect: |
      5
      5
solution: |
  cd ~/lab/submodules-and-vendoring/settling/book
  echo "The side gate opens at six." >> deps/yardlib/yardlib.md
  git -C deps/yardlib commit -q -a -m "yardlib: the side gate"
  git commit -q -a -m "deps: move yardlib to the side gate"
  git push --recurse-submodules=on-demand origin main
  cd ../desk
  echo "The bins go out on Friday." > deps/yardlib/binday.md
  git -C deps/yardlib add binday.md
  git -C deps/yardlib commit -q -m "yardlib: bin day"
  git commit -q -a -m "deps: move yardlib to bin day"
  git fetch origin
  git merge origin/main
  git -C deps/yardlib merge --no-edit origin/main
  git add deps/yardlib
  git commit --no-edit -q
  git push --recurse-submodules=on-demand origin main
  git log --oneline --graph -4
```

## Check yourself

```quiz
id: publish-check-mode
question: "What does `git push --recurse-submodules=check` do?"
options:
  - id: a
    text: "Pushes the submodules, then checks the superproject."
  - id: b
    text: "Refuses the push if any submodule commit it would record cannot be found on a remote, and sends nothing."
    correct: true
  - id: c
    text: "Checks that the submodules are clean before pushing."
  - id: d
    text: "Verifies the submodule signatures."
explanation: "It is a pre-flight test for the one failure submodules make easy: publishing a pin that points at a commit only you have. Nothing is sent when it refuses, and the message names the path and suggests `on-demand`."
```

```quiz
id: publish-on-demand-order
question: "In `--recurse-submodules=on-demand`, which repository is pushed first, and why does it matter?"
options:
  - id: a
    text: "The superproject, so the pin is recorded before the dependency moves."
  - id: b
    text: "The submodule, so the recorded commit is already fetchable by the time the pin arrives."
    correct: true
  - id: c
    text: "They are pushed at the same time, in one transaction."
  - id: d
    text: "Whichever has fewer commits to send."
explanation: "Dependency first, project second. If the dependency's push fails, the superproject's push does not happen, so there is never a moment when the server holds a pin pointing at a commit nobody can fetch."
```

```quiz
id: publish-three-stages
question: "`git ls-files -u deps/yardlib` prints three lines, all mode `160000`. What are they?"
options:
  - id: a
    text: "Three files inside the submodule that conflict."
  - id: b
    text: "The common ancestor's pin, this side's pin and the other side's pin."
    correct: true
  - id: c
    text: "Three remotes the submodule could be fetched from."
  - id: d
    text: "The submodule's last three commits."
explanation: "Stages 1, 2 and 3 are base, ours and theirs, exactly as for a conflicted file — except that the content of each stage is a commit id. The conflict is about which id belongs in the tree, and Git will not pick unless one is an ancestor of the other."
```

```quiz
id: publish-resolve-where
question: "Where is a gitlink conflict resolved?"
options:
  - id: a
    text: "In the superproject, by editing the conflict markers in the file."
  - id: b
    text: "In the submodule: get its checkout to a commit that suits both sides, then `git add` the path in the superproject."
    correct: true
  - id: c
    text: "With `git checkout --theirs deps/yardlib`, which is the only supported resolution."
  - id: d
    text: "By deleting the submodule and adding it again."
explanation: "There are no conflict markers — a gitlink has no text. You decide which commit the path should hold, usually by merging the two sides inside the submodule, and `git add <path>` stages whatever the submodule's HEAD is now. The superproject merge then commits normally."
```
