---
id: submodule-update-policies
title: "Submodule update policies"
summary: "`git submodule update` has four minds about what it is for: restore the pin, follow the dependency's branch, merge the pin into your work, or rebase your work onto it. Picking the wrong one loses commits or quietly un-pins a build. This lesson runs all four against dependencies that have moved on."
minutes: 95
objectives:
  - "Bring up a nested dependency with `git submodule update --init --recursive`"
  - "See the default mode restore the pin, however far the checkout has wandered"
  - "Follow the dependency's own branch with `--remote`, and read `submodule.<name>.branch`"
  - "Keep local submodule work with `--merge` and `--rebase`"
  - "Set a per-submodule policy with `submodule.<name>.update`"
  - "Skip a submodule entirely with `update = none`"
  - "Recognise the refusal on a dirty submodule, and when `--force` is the answer"
  - "Make every Git command recurse with `submodule.recurse`"
sources:
  - title: "git-submodule(1), update"
    url: https://git-scm.com/docs/git-submodule#Documentation/git-submodule.txt-update--init--remote-N--no-fetch--no-recommend-shallow-f--force--checkout--rebase--merge--referenceltrepositorygt--depthltdepthgt--recursive--jobsltngt--no-single-branch--filtersltfilter-specgt--ltpathgt82308203
  - title: "gitmodules(5), submodule.<name>.update"
    url: https://git-scm.com/docs/gitmodules#Documentation/gitmodules.txt-submoduleltnamegtupdate
  - title: "git-config(1), submodule.recurse"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-submodulerecurse
resources:
  - title: "gitsubmodules(7), forms of update"
    url: https://git-scm.com/docs/gitsubmodules#_forms_of_submodule_update
    kind: reference
    note: "The four update modes side by side, and which configuration each one reads."
  - title: "git-config(1), submodule.<name>.branch"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-submoduleltnamegtbranch
    kind: reference
    note: "What `--remote` follows, and what it falls back to when the branch is not named."
---

## The pin and the dependency's own life

A gitlink pins one commit. The dependency does not stop moving because of that, and sooner or later the two disagree: the project says `9a9474f`, the library's `main` says something newer.

`git submodule update` is the command that settles the disagreement, and it has four modes for doing it:

| Mode | What it checks out | What happens to local commits |
| --- | --- | --- |
| default (`--checkout`) | the pin, detached | left behind on their branch |
| `--remote` | the tip of the dependency's branch | left behind on their branch |
| `--merge` | the pin, merged into the current branch | merged in |
| `--rebase` | the pin, with local commits replayed on top | replayed |

The lab has two dependencies that have both moved on since the project pinned them, and one of those dependencies has a dependency of its own.

```console runnable
$ cd ~/lab/submodules-and-vendoring/policies

$ ls
benchkit.git
book
tinylib.git
yard.git
yardlib.git

$ git -C yardlib.git log --oneline
3a28305 yardlib: the side gate
28a9fe0 yardlib: gate times
9a9474f yardlib: opening times

$ git -C benchkit.git log --oneline
16b3c09 benchkit: oiling
d45e941 benchkit: vendor tinylib
4c0b183 benchkit: measuring

$ git -C book submodule status
 d45e941d78a3470d1e692d2ba354cb809a915f93 deps/benchkit (heads/main)
 9a9474f7df1411afe04d5dce31b79cc845e090b0 deps/yardlib (9a9474f)

$ git -C book config list --file .gitmodules
submodule.deps/yardlib.path=deps/yardlib
submodule.deps/yardlib.url=../yardlib.git
submodule.deps/yardlib.branch=main
submodule.deps/benchkit.path=deps/benchkit
submodule.deps/benchkit.url=../benchkit.git
```

`yardlib` is three commits long and the project pinned the first. `benchkit` is three commits long and the project pinned the second. And `.gitmodules` names a branch for one of them and not the other, which turns out to matter.

## Bringing up a nest

```console runnable
$ git clone -q yard.git work

$ cd work

$ git submodule status
-d45e941d78a3470d1e692d2ba354cb809a915f93 deps/benchkit
-9a9474f7df1411afe04d5dce31b79cc845e090b0 deps/yardlib

$ git -c protocol.file.allow=always submodule update --init --recursive
Submodule 'deps/benchkit' (/home/learner/lab/submodules-and-vendoring/policies/benchkit.git) registered for path 'deps/benchkit'
Submodule 'deps/yardlib' (/home/learner/lab/submodules-and-vendoring/policies/yardlib.git) registered for path 'deps/yardlib'
Cloning into '/home/learner/lab/submodules-and-vendoring/policies/work/deps/benchkit'...
done.
Cloning into '/home/learner/lab/submodules-and-vendoring/policies/work/deps/yardlib'...
done.
Submodule path 'deps/benchkit': checked out 'd45e941d78a3470d1e692d2ba354cb809a915f93'
Submodule 'vendor/tinylib' (/home/learner/lab/submodules-and-vendoring/policies/tinylib.git) registered for path 'deps/benchkit/vendor/tinylib'
Cloning into '/home/learner/lab/submodules-and-vendoring/policies/work/deps/benchkit/vendor/tinylib'...
done.
Submodule path 'deps/benchkit/vendor/tinylib': checked out '2abb8b8ce26876e616c32c070321fa980449dbef'
Submodule path 'deps/yardlib': checked out '9a9474f7df1411afe04d5dce31b79cc845e090b0'
```

`--init` does the registering, `--recursive` goes into each submodule and does the same job there. The order in the output is worth following: `deps/benchkit` is cloned and checked out, and only then does Git discover that it has a submodule of its own and go round again for `deps/benchkit/vendor/tinylib`.

Without `--recursive` the nested one would be left as an empty directory, which is the usual explanation for a build that fails three levels down.

```console runnable
$ git submodule status --recursive
 d45e941d78a3470d1e692d2ba354cb809a915f93 deps/benchkit (d45e941)
 2abb8b8ce26876e616c32c070321fa980449dbef deps/benchkit/vendor/tinylib (heads/main)
 9a9474f7df1411afe04d5dce31b79cc845e090b0 deps/yardlib (9a9474f)

$ cat deps/benchkit/.gitmodules
[submodule "vendor/tinylib"]
	path = vendor/tinylib
	url = ../tinylib.git
```

`--recursive` on `status` descends the same way. The nested submodule has its own `.gitmodules` with its own relative URL, resolved against *its* remote — `benchkit`'s — not the superproject's.

## The default mode restores the pin

```console runnable
$ git -C deps/yardlib switch main
Previous HEAD position was 9a9474f yardlib: opening times
Switched to branch 'main'
Your branch is up to date with 'origin/main'.

$ git submodule status deps/yardlib
+3a28305de17a46fc1a44f04e20f849982fd2e8ba deps/yardlib (heads/main)

$ git -c protocol.file.allow=always submodule update
Submodule path 'deps/yardlib': checked out '9a9474f7df1411afe04d5dce31b79cc845e090b0'

$ git submodule status deps/yardlib
 9a9474f7df1411afe04d5dce31b79cc845e090b0 deps/yardlib (9a9474f)
```

Switching the submodule to its own `main` moves the checkout two commits ahead of the pin, and `git submodule status` marks it `+`.

Then `git submodule update` puts it back. That is the default mode in one sentence: *whatever the checkout is doing, make it the recorded commit, detached*. It is what a build server wants and what makes a submodule reproducible.

## Following the branch instead

```console runnable
$ git -c protocol.file.allow=always submodule update --remote
Submodule path 'deps/benchkit': checked out '16b3c09dc39fcfb2fca7616ea7c1fef0062f1d49'
Submodule path 'deps/yardlib': checked out '3a28305de17a46fc1a44f04e20f849982fd2e8ba'

$ git submodule status
+16b3c09dc39fcfb2fca7616ea7c1fef0062f1d49 deps/benchkit (heads/main)
+3a28305de17a46fc1a44f04e20f849982fd2e8ba deps/yardlib (heads/main)

$ git status --short
 M deps/benchkit
 M deps/yardlib

$ git diff --submodule=log
Submodule deps/benchkit d45e941..16b3c09:
  > benchkit: oiling
Submodule deps/yardlib 9a9474f..3a28305:
  > yardlib: the side gate
  > yardlib: gate times
```

`--remote` asks a different question: not *what did we pin?* but *what is the dependency's branch doing now?* It fetches, then checks out the tip.

Which branch is the tip of? For `deps/yardlib`, `.gitmodules` says `branch = main`. For `deps/benchkit` nothing says anything, and `--remote` falls back to the remote's default branch — which is why both moved here.

The superproject now reports both submodules as modified, because the checkouts no longer match the recorded commits. `git diff --submodule=log` is the readable form of that difference: a range and the commits inside it, rather than a hash swap.

**Nothing has been pinned yet.** `--remote` moves the checkout; committing in the superproject is what moves the pin. Forgetting that second step is how a repository ends up with a dependency that is newer on your machine than on anyone else's.

```console runnable
$ git -c protocol.file.allow=always submodule update
Submodule path 'deps/benchkit': checked out 'd45e941d78a3470d1e692d2ba354cb809a915f93'
Submodule path 'deps/yardlib': checked out '9a9474f7df1411afe04d5dce31b79cc845e090b0'

$ git status --short
```

And the default mode undoes the lot, because the pin never changed.

## Local work in a submodule

The interesting cases start when there is work in the submodule that nobody wants to lose.

```console runnable
$ git -C deps/yardlib switch -c sidework
Switched to a new branch 'sidework'

$ git -C deps/yardlib config set --local user.name "Day Baker"

$ git -C deps/yardlib config set --local user.email day@yard.example

$ echo "The day shift leaves at two." > deps/yardlib/dayshift.md

$ git -C deps/yardlib add dayshift.md

$ git -C deps/yardlib commit -q -m "yardlib: the day shift"

$ git -C deps/benchkit switch -c oiling
Switched to a new branch 'oiling'

$ git -C deps/benchkit config set --local user.name "Day Baker"

$ git -C deps/benchkit config set --local user.email day@yard.example

$ echo "Use the thin oil." > deps/benchkit/oil.md

$ git -C deps/benchkit add oil.md

$ git -C deps/benchkit commit -q -m "benchkit: which oil"

$ git submodule status
+57dc9b439d924e0fb92f43401e817ab687871e71 deps/benchkit (heads/oiling)
+7811be5b4e91c31edc5b9ec4cd955682d5dc9166 deps/yardlib (heads/sidework)
```

A branch and a commit in each dependency, made in the submodule's own repository with the submodule's own identity. The superproject sees both as `+`: ahead of the pin, on a branch.

```console runnable
$ git fetch origin nightwork
From /home/learner/lab/submodules-and-vendoring/policies/yard
 * branch            nightwork  -> FETCH_HEAD

$ git merge FETCH_HEAD
Updating 533921b..17973f2
Fast-forward
 deps/benchkit | 2 +-
 deps/yardlib  | 2 +-
 2 files changed, 2 insertions(+), 2 deletions(-)

$ git submodule status
+57dc9b439d924e0fb92f43401e817ab687871e71 deps/benchkit (heads/oiling)
+7811be5b4e91c31edc5b9ec4cd955682d5dc9166 deps/yardlib (heads/sidework)
```

Now the other baker's pin move arrives. The superproject fast-forwards — the only thing that branch changed is two gitlinks — and the recorded commits are suddenly different from what is checked out. `git submodule status` has not changed its report, but its meaning has flipped: the `+` now means *behind the pin in one place, ahead of it in another*.

A plain `git submodule update` here would check out the recorded commit, detached, and leave `sidework` and `oiling` behind. The commits would not be lost — they are on branches — but the checkout would stop being the thing being worked on, silently.

```console runnable
$ GIT_MERGE_AUTOEDIT=no git -c protocol.file.allow=always submodule update --merge deps/yardlib
Merge made by the 'ort' strategy.
 yardlib.md | 2 ++
 1 file changed, 2 insertions(+)
Submodule path 'deps/yardlib': merged in '3a28305de17a46fc1a44f04e20f849982fd2e8ba'

$ git -C deps/yardlib log --oneline --graph -4
*   ad5dfbb Merge commit '3a28305de17a46fc1a44f04e20f849982fd2e8ba' into sidework
|\  
| * 3a28305 yardlib: the side gate
| * 28a9fe0 yardlib: gate times
* | 7811be5 yardlib: the day shift
|/  

$ git -C deps/yardlib status --short --branch
## sidework
```

`--merge` merges the recorded commit into the branch that is checked out. The branch stays checked out, the local commit stays in its history, and the result is an ordinary merge commit that can be pushed to the dependency.

That merge inside the submodule is an ordinary merge, so run from a terminal it stops to open an editor for the message. `GIT_MERGE_AUTOEDIT=no` in front of the command takes the default message instead, which is the one shown above; the variable reaches the inner merge because `submodule update` runs `git merge` for you.

```console runnable
$ git -c protocol.file.allow=always submodule update --rebase deps/benchkit
Successfully rebased and updated refs/heads/oiling.
Submodule path 'deps/benchkit': rebased into '16b3c09dc39fcfb2fca7616ea7c1fef0062f1d49'

$ git -C deps/benchkit log --oneline -3
f7d2d2e benchkit: which oil
16b3c09 benchkit: oiling
d45e941 benchkit: vendor tinylib

$ git -C deps/benchkit status --short --branch
## oiling
```

`--rebase` answers the same question the other way: replay the local commits on top of the recorded one. One linear history, no merge commit, and the branch still checked out. The trade-offs here are exactly the ones from [[merge-engine]] — a rebase rewrites the local commits, so a branch that has been pushed should be merged, not rebased.

## Writing the policy down

```console runnable
$ git config set submodule.deps/yardlib.update rebase

$ git config list --local | grep -F submodule.deps
submodule.deps/benchkit.active=true
submodule.deps/benchkit.url=/home/learner/lab/submodules-and-vendoring/policies/benchkit.git
submodule.deps/yardlib.active=true
submodule.deps/yardlib.url=/home/learner/lab/submodules-and-vendoring/policies/yardlib.git
submodule.deps/yardlib.update=rebase
```

`submodule.<name>.update` records which mode a plain `git submodule update` should use for that submodule, so nobody has to remember the flag. In `.git/config` it is local; the same key can be set in `.gitmodules` by whoever maintains the project, where it becomes a suggestion that travels — and Git will not take an arbitrary command from a tracked file, only the named modes.

```console runnable
$ git config set --file .gitmodules submodule.deps/benchkit.update none

$ git -c protocol.file.allow=always submodule update --init --force deps/benchkit
Skipping submodule 'deps/benchkit'

$ git checkout -- .gitmodules
```

`update = none` is the one every large project meets eventually: a dependency that is recorded in the tree but that most people never need checked out. `git submodule update` skips it by name, and `--force` does not argue.

## When the submodule is dirty

```console runnable
$ cd ..

$ git -c protocol.file.allow=always clone -q --recurse-submodules yard.git fresh

$ cd fresh

$ echo "A scribble nobody committed." >> deps/yardlib/yardlib.md

$ git -c protocol.file.allow=always submodule update --remote deps/yardlib
error: Your local changes to the following files would be overwritten by checkout:
	yardlib.md
Please commit your changes or stash them before you switch branches.
Aborting
fatal: Unable to checkout '3a28305de17a46fc1a44f04e20f849982fd2e8ba' in submodule path 'deps/yardlib'

$ git -c protocol.file.allow=always submodule update --remote --force deps/yardlib
Submodule path 'deps/yardlib': checked out '3a28305de17a46fc1a44f04e20f849982fd2e8ba'

$ git submodule status deps/yardlib
+3a28305de17a46fc1a44f04e20f849982fd2e8ba deps/yardlib (heads/main)
```

A submodule with uncommitted changes refuses to be moved, and says exactly which file is in the way. The `fatal:` line underneath it is the superproject reporting that the submodule's checkout did not happen.

`--force` throws the uncommitted work away and checks out anyway. It is the right answer on a build machine and almost never the right answer on a laptop.

## Making everything recurse

```console runnable
$ git -c protocol.file.allow=always submodule update
Submodule path 'deps/yardlib': checked out '9a9474f7df1411afe04d5dce31b79cc845e090b0'

$ git config set submodule.recurse true

$ git switch nightwork
Switched to a new branch 'nightwork'
branch 'nightwork' set up to track 'origin/nightwork'.

$ git submodule status
 16b3c09dc39fcfb2fca7616ea7c1fef0062f1d49 deps/benchkit (heads/main)
 3a28305de17a46fc1a44f04e20f849982fd2e8ba deps/yardlib (heads/main)
```

`submodule.recurse` turns on the `--recurse-submodules` option for every command that has one — `switch`, `checkout`, `pull`, `reset` and the rest. With it set, moving the superproject to a branch that pins different commits moves the submodules too, with no second command.

It does not cover `git clone`, which still needs the flag spelled out, and it does not cover `git submodule update` itself. For a project with several dependencies it is close to essential; [[monorepo-operations]] looks at where that stops scaling.

```console runnable
$ cd ..

$ ls
benchkit.git
book
fresh
tinylib.git
work
yard.git
yardlib.git

$ git -C work submodule status
+f7d2d2e5a1d47e7f466f675efb9c60c1494344c4 deps/benchkit (heads/oiling)
+ad5dfbb92ec928f35e3bfb3c36f498aff344fa1f deps/yardlib (heads/sidework)

$ git -C fresh log --oneline -1
17973f2 deps: move yardlib and benchkit to the new tips
```

Two clones of the same project: one with local work merged and rebased on top of a moved pin, one following the other baker's branch with everything recursing automatically.

## Practice

```task
id: update-bring-up-the-nest
title: Bring up the whole nest
goal: |
  In the lab, clone `yard.git` into a directory called `tree` beside it, without submodules, then bring up every dependency including the one nested inside `deps/benchkit`.

  Write the recursive submodule status into `../nest.txt`.
hints:
  - 'A plain `git clone yard.git tree` leaves the dependencies as empty directories.'
  - '`git -c protocol.file.allow=always submodule update --init --recursive` registers and clones all three.'
  - '`git submodule status --recursive > ../nest.txt` descends into the nested one too.'
setup: |
  SUBU_DIR=/home/learner/lab/submodules-and-vendoring/nesting
  @include shared/update-policies-start.sh
checks:
  - name: All three dependencies are reported
    run: "grep -c . /home/learner/lab/submodules-and-vendoring/nesting/nest.txt"
    expect: "3"
  - name: Every one of them sits at its recorded commit
    run: "grep -c '^ ' /home/learner/lab/submodules-and-vendoring/nesting/nest.txt"
    expect: "3"
  - name: The nested dependency is there by its full path
    run: "grep -o 'deps/benchkit/vendor/tinylib' /home/learner/lab/submodules-and-vendoring/nesting/nest.txt"
    expect: "deps/benchkit/vendor/tinylib"
  - name: And its files are really checked out
    run: "cat /home/learner/lab/submodules-and-vendoring/nesting/tree/deps/benchkit/vendor/tinylib/tinylib.md"
    expect: "A very small library."
solution: |
  cd ~/lab/submodules-and-vendoring/nesting
  git clone -q yard.git tree
  cd tree
  git -c protocol.file.allow=always submodule update --init --recursive
  git submodule status --recursive > ../nest.txt
  cat ../nest.txt
```

```task
id: update-follow-the-branch
title: Follow the branch, then go back
goal: |
  In the lab, clone `yard.git` into a directory called `track` beside it, with its submodules.

  Move both dependencies to the tips of the branches they follow, and write the resulting submodule status into `../moved.txt` and the readable difference against the pins into `../log.txt`.

  Then put both of them back where the project pinned them, and write the submodule status into `../back.txt`.
hints:
  - '`git -c protocol.file.allow=always clone -q --recurse-submodules yard.git track` is the clone.'
  - '`git submodule update --remote` follows `submodule.<name>.branch`, or the remote default branch when it is not set.'
  - '`git diff --submodule=log > ../log.txt` lists the commits between the pin and the checkout.'
  - 'The default mode of `git submodule update` restores the pin.'
checks:
  - name: Both dependencies moved off the pin
    run: "grep -c '^+' /home/learner/lab/submodules-and-vendoring/tracking/moved.txt"
    expect: "2"
  - name: The difference names the new commit
    run: "grep -c 'yardlib: the side gate' /home/learner/lab/submodules-and-vendoring/tracking/log.txt"
    expect: "1"
  - name: Afterwards both sit at the recorded commit again
    run: "grep -c '^ ' /home/learner/lab/submodules-and-vendoring/tracking/back.txt"
    expect: "2"
  - name: And the pin itself was the first commit of yardlib
    run: "grep -c '^ 9a9474f' /home/learner/lab/submodules-and-vendoring/tracking/back.txt"
    expect: "1"
setup: |
  SUBU_DIR=/home/learner/lab/submodules-and-vendoring/tracking
  @include shared/update-policies-start.sh
solution: |
  cd ~/lab/submodules-and-vendoring/tracking
  git -c protocol.file.allow=always clone -q --recurse-submodules yard.git track
  cd track
  git -c protocol.file.allow=always submodule update --remote
  git submodule status > ../moved.txt
  git diff --submodule=log > ../log.txt
  git -c protocol.file.allow=always submodule update
  git submodule status > ../back.txt
  cat ../moved.txt ../back.txt
```

```task
id: update-keep-your-branch
title: Take the new pin without losing your branch
goal: |
  In the lab, clone `yard.git` into a directory called `keep` beside it, with its submodules.

  In `deps/yardlib`, make a branch called `sidework`, give the submodule the identity Day Baker and day@yard.example, add a file `dayshift.md` holding the line `The day shift leaves at two.` and commit it.

  Then bring in the other baker's pin move from the branch `nightwork` on `origin`, and update the submodule in the mode that keeps `sidework` checked out and merges the newly pinned commit into it.
hints:
  - '`git -C deps/yardlib switch -c sidework`, then `git -C deps/yardlib config set --local user.name "Day Baker"` and the same for the email.'
  - '`git fetch origin nightwork` then `git merge FETCH_HEAD` moves the superproject onto the new pins.'
  - '`GIT_MERGE_AUTOEDIT=no git -c protocol.file.allow=always submodule update --merge deps/yardlib` is the mode that keeps the branch, with the variable so the inner merge takes its default message instead of opening an editor.'
setup: |
  SUBU_DIR=/home/learner/lab/submodules-and-vendoring/merging
  @include shared/update-policies-start.sh
checks:
  - name: The submodule is still on its own branch
    run: "cd /home/learner/lab/submodules-and-vendoring/merging/keep/deps/yardlib && git status --short --branch"
    expect: "## sidework"
  - name: The branch now holds both histories
    run: "cd /home/learner/lab/submodules-and-vendoring/merging/keep/deps/yardlib && git log --oneline | wc -l"
    expect: "5"
  - name: The local file survived
    run: "cat /home/learner/lab/submodules-and-vendoring/merging/keep/deps/yardlib/dayshift.md"
    expect: "The day shift leaves at two."
  - name: And the newly pinned commit arrived with it
    run: "grep -c 'side gate' /home/learner/lab/submodules-and-vendoring/merging/keep/deps/yardlib/yardlib.md"
    expect: "1"
solution: |
  cd ~/lab/submodules-and-vendoring/merging
  git -c protocol.file.allow=always clone -q --recurse-submodules yard.git keep
  cd keep
  git -C deps/yardlib switch -c sidework
  git -C deps/yardlib config set --local user.name "Day Baker"
  git -C deps/yardlib config set --local user.email day@yard.example
  echo "The day shift leaves at two." > deps/yardlib/dayshift.md
  git -C deps/yardlib add dayshift.md
  git -C deps/yardlib commit -q -m "yardlib: the day shift"
  git fetch origin nightwork
  git merge FETCH_HEAD
  GIT_MERGE_AUTOEDIT=no git -c protocol.file.allow=always submodule update --merge deps/yardlib
  git -C deps/yardlib log --oneline --graph -4
```

```task
id: update-write-the-policy
title: Write the policy down
goal: |
  In the lab, clone `yard.git` into a directory called `rules` beside it, without submodules.

  Record locally that `deps/yardlib` should be updated by rebasing, and record in `.gitmodules` that `deps/benchkit` should not be updated at all.

  Then run an initialising update over both, writing everything it says into `../skip.txt`.
hints:
  - '`git config set submodule.deps/yardlib.update rebase` writes the local policy.'
  - '`git config set --file .gitmodules submodule.deps/benchkit.update none` writes the travelling one.'
  - '`git -c protocol.file.allow=always submodule update --init > ../skip.txt 2>&1` runs over both and reports what it skipped.'
setup: |
  SUBU_DIR=/home/learner/lab/submodules-and-vendoring/policy
  @include shared/update-policies-start.sh
checks:
  - name: The skipped submodule was named
    run: "grep -o \"Skipping submodule 'deps/benchkit'\" /home/learner/lab/submodules-and-vendoring/policy/skip.txt"
    expect: "Skipping submodule 'deps/benchkit'"
  - name: The local policy is recorded
    run: "cd /home/learner/lab/submodules-and-vendoring/policy/rules && git config get submodule.deps/yardlib.update"
    expect: "rebase"
  - name: The travelling policy is in the tracked file
    run: "cd /home/learner/lab/submodules-and-vendoring/policy/rules && git config get --file .gitmodules submodule.deps/benchkit.update"
    expect: "none"
  - name: And the other submodule was still brought up at its pin
    run: "cd /home/learner/lab/submodules-and-vendoring/policy/rules && git submodule status deps/yardlib | grep -c '^ 9a9474f'"
    expect: "1"
solution: |
  cd ~/lab/submodules-and-vendoring/policy
  git clone -q yard.git rules
  cd rules
  git config set submodule.deps/yardlib.update rebase
  git config set --file .gitmodules submodule.deps/benchkit.update none
  git -c protocol.file.allow=always submodule update --init > ../skip.txt 2>&1
  cat ../skip.txt
  git submodule status
```

## Check yourself

```quiz
id: update-default-mode
question: "A submodule is checked out on its own `main`, two commits ahead of the pin. What does a plain `git submodule update` do?"
options:
  - id: a
    text: "Nothing; the submodule is newer, so it is left alone."
  - id: b
    text: "Checks out the recorded commit, detached, leaving `main` where it was."
    correct: true
  - id: c
    text: "Fast-forwards the pin to `main`."
  - id: d
    text: "Refuses, because the checkout differs from the pin."
explanation: "The default mode exists to make a checkout match the recorded commit, whatever the checkout was doing. It detaches HEAD at the pin; the branch is untouched and still points where it did. Nothing about the superproject's recorded commit changes either."
```

```quiz
id: update-remote-pins
question: "After `git submodule update --remote`, what has changed in the superproject?"
options:
  - id: a
    text: "The gitlinks now record the new tips."
  - id: b
    text: "Nothing is recorded; the checkouts moved and the superproject reports them as modified until someone commits."
    correct: true
  - id: c
    text: "`.gitmodules` is rewritten with the new commit ids."
  - id: d
    text: "The submodules are fetched but not checked out."
explanation: "`--remote` is a checkout operation. It moves working state, and the superproject shows the paths as modified exactly as it would for an edited file. Committing in the superproject is what turns a moved checkout into a new pin."
```

```quiz
id: update-merge-vs-rebase
question: "You have a commit on branch `sidework` in a submodule, and the superproject's pin has moved forward. Which mode replays your commit on top of the newly pinned one, with no merge commit?"
options:
  - id: a
    text: "`git submodule update --merge`"
  - id: b
    text: "`git submodule update --rebase`"
    correct: true
  - id: c
    text: "`git submodule update --remote`"
  - id: d
    text: "`git submodule update --force`"
explanation: "`--rebase` replays the branch's own commits onto the recorded commit and leaves the branch checked out. `--merge` reaches the same checkout state by merging instead, which keeps the original commits and adds a merge commit. `--remote` ignores the pin entirely, and `--force` is about overwriting a dirty checkout."
```

```quiz
id: update-none
question: "`.gitmodules` carries `update = none` for a submodule. What does `git submodule update --init --force` do with it?"
options:
  - id: a
    text: "Initialises and checks it out, because `--force` overrides the setting."
  - id: b
    text: "Prints `Skipping submodule` and leaves it alone."
    correct: true
  - id: c
    text: "Fails with an error about an unknown update mode."
  - id: d
    text: "Removes the submodule from the working tree."
explanation: "`none` means this submodule is not one `git submodule update` handles, and `--force` is about discarding local changes during a checkout, not about overriding the mode. It is how large projects keep dependencies recorded in the tree without making everyone check them out."
```
