---
id: team-workflows
title: Team workflows
summary: "Trunk-based, feature branches, release branches and fork-and-pull are four arrangements of the same handful of commands. This lesson runs all four against local bare repositories — a rejected push and a rebase, two topic branches merged with --no-ff, a fix cherry-picked onto a release branch, and a contributor's fork added as a second remote — so the differences are in the history, not in the vocabulary."
minutes: 55
objectives:
  - "Read a non-fast-forward push rejection and settle it with git pull --rebase"
  - "Describe trunk-based development and what it asks of each commit"
  - "Integrate several topic branches with git merge --no-ff and read the resulting graph"
  - "Keep a release branch alive by cherry-picking fixes from main, and record where each came from with -x"
  - "Explain why a cherry-picked commit has a different id and the same change"
  - "Add a contributor's repository as a second remote and fetch, review and merge from it"
  - "Choose between the four workflows from how a team ships rather than from fashion"
sources:
  - title: "Pro Git, Distributed Workflows"
    url: https://git-scm.com/book/en/v2/Distributed-Git-Distributed-Workflows
  - title: "git-cherry-pick, the -x option"
    url: https://git-scm.com/docs/git-cherry-pick#Documentation/git-cherry-pick.txt--x
  - title: "git-remote, adding a remote"
    url: https://git-scm.com/docs/git-remote#Documentation/git-remote.txt-emaddem
resources:
  - title: "git-pull, the --rebase option"
    url: https://git-scm.com/docs/git-pull#Documentation/git-pull.txt---rebasefalsetruemergesinteractive
    kind: reference
    note: "What a trunk-based team reaches for a dozen times a day, and the settings that make it the default."
  - title: "git-cherry"
    url: https://git-scm.com/docs/git-cherry
    kind: reference
    note: "Which commits of one branch have an equivalent change on another, which is the question release branches keep asking."
---

## Four arrangements of the same commands

Teams argue about workflows as if they were different tools. They are not. Every one of them is made of branches, merges, fetches and pushes, and the differences are in who is allowed to push where, and what the history is supposed to look like afterwards.

Four are worth knowing by their shapes.

Trunk-based development: everyone commits to `main`, several times a day, and branches live for hours. Feature branches: every change is a topic branch that is reviewed and merged. Release branches: `main` moves on while a branch per release takes only the fixes it needs. Fork and pull: contributors cannot push to the canonical repository at all, and the maintainer pulls from theirs.

This lesson runs all four.

## Trunk: everyone on main

```console runnable
$ git log --oneline -1
5ec9993 Note the cooling rack

$ git status -sb
## main...origin/main [ahead 1]

$ git push
To file:///home/learner/lab/remotes-and-collaboration/trunk/yard.git
 ! [rejected]        main -> main (fetch first)
error: failed to push some refs to 'file:///home/learner/lab/remotes-and-collaboration/trunk/yard.git'
hint: Updates were rejected because the remote contains work that you do not
hint: have locally. This is usually caused by another repository pushing to
hint: the same ref. If you want to integrate the remote changes, use
hint: 'git pull' before pushing again.
hint: See the 'Note about fast-forwards' in 'git push --help' for details.
```

The day baker has a commit on `main` and pushes it. The push is rejected — `! [rejected] main -> main (fetch first)` — because somebody else pushed first and the branch on the server is no longer an ancestor of the branch being pushed.

Git refuses this by default, and that refusal is the single most important safety property of a shared repository: a push can only ever move a branch forward. Anything else would drop the other person's commit.

On a trunk-based team this happens several times a day. It is not an error, it is the queue.

## Catching up without a merge commit

```console runnable
$ git pull --rebase
From file:///home/learner/lab/remotes-and-collaboration/trunk/yard
   e709e20..64792ae  main       -> origin/main
Successfully rebased and updated refs/heads/main.

$ git log --oneline --graph -4
* d09d149 Note the cooling rack
* 64792ae Add the delivery window
* e709e20 Note the gate hour
* aeb0449 Add the oven list

$ git push
To file:///home/learner/lab/remotes-and-collaboration/trunk/yard.git
   64792ae..d09d149  main -> main

$ git status -sb
## main...origin/main
```

`git pull --rebase` fetches and then replays your own commits on top of what the server has. The graph after it is a straight line: the delivery window commit, then the cooling rack commit, which is now a different commit than it was — a rebase makes new commits.

Then the push succeeds, because `main` on the server is an ancestor again.

This is the trunk-based habit, and most teams that work this way set `git config set pull.rebase true` so that a bare `git pull` does it. The reason is the history: with everyone pushing small commits to one branch all day, merging each catch-up would produce a merge commit for every one, and the graph would be unreadable without saying anything.

What trunk-based development asks in return is that every commit on `main` works. There is no branch to hide an unfinished change on, so unfinished changes go behind feature flags, and the test suite is what keeps the branch releasable.

## Feature branches

```console runnable
$ git branch -a
* main
  oven-timing
  remotes/origin/HEAD -> origin/main
  remotes/origin/main
  remotes/origin/night-list
  remotes/origin/oven-timing

$ git log --oneline main..origin/oven-timing
8e250d1 Add the rack oven timing

$ git log --oneline main..origin/night-list
c4a5830 Start the night list
```

Here nobody commits to `main`. Two branches have been pushed, one commit each, and the integrator — which on a small team is whoever is around — looks at each with a commit range.

The local `oven-timing` branch in this clone is there because this is also the clone it was written in. A clone that only integrates would see the topic branches as remote-tracking refs and nothing else.

```console runnable
$ git merge --no-ff --no-edit origin/oven-timing
Merge made by the 'ort' strategy.
 oven.md | 1 +
 1 file changed, 1 insertion(+)

$ git merge --no-ff --no-edit origin/night-list
Merge made by the 'ort' strategy.
 night.md | 1 +
 1 file changed, 1 insertion(+)
 create mode 100644 night.md

$ git log --oneline --graph -7
*   f446f45 Merge remote-tracking branch 'origin/night-list'
|\  
| * c4a5830 Start the night list
* |   e641ec2 Merge remote-tracking branch 'origin/oven-timing'
|\ \  
| |/  
|/|   
| * 8e250d1 Add the rack oven timing
|/  
* e709e20 Note the gate hour
* aeb0449 Add the oven list
* 2f5f3fb Start the yard book

$ git push
To file:///home/learner/lab/remotes-and-collaboration/features/yard.git
   e709e20..f446f45  main -> main
```

Each branch is merged with `--no-ff`, so each gets a merge commit even though the first one could have fast-forwarded. `git log --graph` then shows what happened: two side branches, each joining at a merge, with the shared trunk underneath.

That graph is the point of this workflow. Every change on `main` arrived through a named branch and a merge, so the merge commit is a place to hang a review, a pull request number and a description of why the change was made.

The cost is that the graph is wider, and reading `git log` without `--graph` interleaves commits from branches that had nothing to do with each other. Teams that dislike this use `--first-parent` when reading history, which the inspecting module covers.

## Release branches

```console runnable
$ git log --oneline main
a03fc0f Correct the gate hour
b65a10b Add the delivery window
e709e20 Note the gate hour
aeb0449 Add the oven list
2f5f3fb Start the yard book

$ git log --oneline release/autumn
e709e20 Note the gate hour
aeb0449 Add the oven list
2f5f3fb Start the yard book

$ git branch -vv
* main           a03fc0f [origin/main] Correct the gate hour
  release/autumn e709e20 [origin/release/autumn] Note the gate hour
```

`main` has moved on with two commits: a delivery window, which is a new feature, and a correction to the gate hour, which is a fix. `release/autumn` was cut before both of them and has three commits.

The question a release branch exists to ask is: which of these does the release need? The feature does not go in. The fix does.

## Cherry-picking the fix

```console runnable
$ git switch release/autumn
Switched to branch 'release/autumn'
Your branch is up to date with 'origin/release/autumn'.

$ git cherry-pick -x a03fc0f
[release/autumn f9bc0e5] Correct the gate hour
 Date: Thu Sep 24 07:00:00 2026 +0000
 1 file changed, 1 insertion(+), 1 deletion(-)

$ git log --oneline -2
f9bc0e5 Correct the gate hour
e709e20 Note the gate hour

$ git show -s --format=%B HEAD
Correct the gate hour

(cherry picked from commit a03fc0f79414cf21858f59e1bd994a62167cc273)


$ ls
oven.md
yard.md
```

`git cherry-pick a03fc0f` applies that one commit's change to the current branch and commits it. `-x` adds a line to the message recording which commit it came from, which is what `git show -s --format=%B` prints: `(cherry picked from commit a03fc0f...)`.

Use `-x` on every pick between long-lived branches. Six months later it is the only thing that answers whether a fix made it into a release.

Note what is not on the release branch: `ls` shows `oven.md` and `yard.md` and no `deliveries.md`. The feature stayed on `main`.

```console runnable
$ git push
To file:///home/learner/lab/remotes-and-collaboration/release/yard.git
   e709e20..f9bc0e5  release/autumn -> release/autumn

$ git log --oneline --graph --all -6
* f9bc0e5 Correct the gate hour
| * a03fc0f Correct the gate hour
| * b65a10b Add the delivery window
|/  
* e709e20 Note the gate hour
* aeb0449 Add the oven list
* 2f5f3fb Start the yard book

$ git switch main
Switched to branch 'main'
Your branch is up to date with 'origin/main'.
```

The graph shows the two branches with the same change on both, under two different ids. A commit's id covers its parent and its dates as well as its content, so the same change applied in two places is two commits. `git cherry` and `git log --cherry-mark` exist to match them up by patch, and `-x` exists so you do not have to.

The discipline a release branch needs is that fixes land on `main` first and are picked onto the release, never the other way round. A fix that is only on the release branch is a fix that comes back as a bug in the next release.

## Fork and pull

The fourth arrangement is the one open-source projects use, and it comes from a simple constraint: the maintainer cannot give push access to a stranger.

```console runnable
$ git remote -v
origin	file:///home/learner/lab/remotes-and-collaboration/fork/yard.git (fetch)
origin	file:///home/learner/lab/remotes-and-collaboration/fork/yard.git (push)

$ git remote add baker file:///home/learner/lab/remotes-and-collaboration/fork/fork.git

$ git fetch baker
From file:///home/learner/lab/remotes-and-collaboration/fork/fork
 * [new branch]      main        -> baker/main
 * [new branch]      oven-timing -> baker/oven-timing

$ git remote -v
baker	file:///home/learner/lab/remotes-and-collaboration/fork/fork.git (fetch)
baker	file:///home/learner/lab/remotes-and-collaboration/fork/fork.git (push)
origin	file:///home/learner/lab/remotes-and-collaboration/fork/yard.git (fetch)
origin	file:///home/learner/lab/remotes-and-collaboration/fork/yard.git (push)

$ git branch -a
* main
  remotes/baker/HEAD -> baker/main
  remotes/baker/main
  remotes/baker/oven-timing
  remotes/origin/HEAD -> origin/main
  remotes/origin/main
```

The contributor has their own repository — on a hosting service it would be a fork, and here it is a second bare repository — and they pushed their branch there. The maintainer adds it as a remote with `git remote add baker <url>` and fetches.

After the fetch there are two sets of remote-tracking refs, `origin/*` and `baker/*`, in one clone. That is all a remote is: a name, a URL, and a namespace for the refs fetched from it.

```console runnable
$ git log --oneline main..baker/oven-timing
e6b71a3 Add the rack oven timing

$ git diff --stat main...baker/oven-timing
 oven.md | 1 +
 1 file changed, 1 insertion(+)

$ git merge --no-ff --no-edit baker/oven-timing
Merge made by the 'ort' strategy.
 oven.md | 1 +
 1 file changed, 1 insertion(+)

$ git push
To file:///home/learner/lab/remotes-and-collaboration/fork/yard.git
   e709e20..9b5d025  main -> main

$ cat oven.md
Deck oven: 40 minutes
Rack oven: 25 minutes
```

From there it is the same review as any other: the commits with `main..baker/oven-timing`, the changes with the three-dot diff, then a merge and a push to `origin`. The contributor never pushed to the canonical repository and never had to be trusted with it.

`git pull baker oven-timing` does the fetch and the merge in one command, which is where the phrase pull request comes from — it is a request to run exactly that.

## Where that leaves things

```console runnable
$ git -C trunk/yard.git log --oneline main
d09d149 Note the cooling rack
64792ae Add the delivery window
e709e20 Note the gate hour
aeb0449 Add the oven list
2f5f3fb Start the yard book

$ git -C features/yard.git branch -v
* main        f446f45 Merge remote-tracking branch 'origin/night-list'
  night-list  c4a5830 Start the night list
  oven-timing 8e250d1 Add the rack oven timing

$ git -C release/yard.git branch -v
* main           a03fc0f Correct the gate hour
  release/autumn f9bc0e5 Correct the gate hour

$ git -C fork/yard.git log --oneline -1 main
9b5d025 Merge remote-tracking branch 'baker/oven-timing'
```

Four repositories, four histories. The trunk one is a straight line. The feature one has two merges. The release one has the same fix twice, once on each branch. The fork one has a merge of work that came from somewhere else entirely.

## What to remember

A push is rejected when it would not move the branch forward. That is the protection, not a problem to route around.

Trunk-based: everyone on `main`, `git pull --rebase` to catch up, every commit releasable. Sets `pull.rebase`.

Feature branches: a branch per change, `git merge --no-ff` to integrate, the merge commit as the record of the change.

Release branches: `main` moves on, the release branch takes only fixes, by `git cherry-pick -x` from `main`, never the other way round.

Fork and pull: contributors push to their own repository, the maintainer adds it with `git remote add` and fetches, reviews and merges. `git pull <remote> <branch>` is the one-command form.

A cherry-picked commit has a different id and the same change, because an id covers the parent and the dates too. `-x` records where it came from.

The rebases these workflows lean on are [[rewriting-history]], what the hosting services put on top of them is [[hosted-project-workflows]], and cutting the releases the third one serves is [[delivery]].

```quiz
id: team-rejected-push
question: "git push reports ! [rejected] main -> main (fetch first). What happened?"
options:
  - text: "Somebody pushed first, so your branch is no longer a fast-forward of the server's: Git refuses rather than drop their commit"
    correct: true
  - "You do not have permission to push to main"
  - "Your branch has no upstream"
  - "The server is out of date and needs to fetch from you"
explain: "Pull and republish. On a trunk-based team this is the normal rhythm, several times a day."
```

```quiz
id: team-pull-rebase
question: "Why do trunk-based teams set pull.rebase to true?"
options:
  - text: "So catching up replays their commits on top instead of adding a merge commit every time, which would bury the history in merges"
    correct: true
  - "Because rebasing is faster than merging"
  - "Because merges can lose commits"
  - "Because it is required for pushing to main"
explain: "With everyone on one branch all day, one merge commit per catch-up says nothing and costs readability. Rebasing keeps the line straight."
```

```quiz
id: team-cherry-pick-x
question: "A fix on main is cherry-picked onto release/autumn. What is true of the two commits?"
options:
  - text: "They make the same change and have different ids, because an id covers the parent and the dates as well as the content"
    correct: true
  - "They have the same id, since the change is identical"
  - "The release one is a merge of the main one"
  - "The main one is removed once the pick lands"
explain: "That is why -x is worth the habit: it writes the source commit's id into the message so the two can be matched up later."
```

```quiz
id: team-fork-remote
question: "A contributor cannot push to your repository. What does git remote add baker <their-url> followed by git fetch baker give you?"
options:
  - text: "Their branches as baker/* remote-tracking refs in your clone, to review and merge like any others"
    correct: true
  - "Write access to their repository"
  - "A copy of their repository in a subdirectory"
  - "Their branches as local branches of yours"
explain: "A remote is a name, a URL and a namespace for refs. git pull baker oven-timing is the fetch and the merge in one, which is what a pull request asks for."
```

```task
id: team-land-on-trunk
title: Land a commit on a trunk that moved
goal: |
  In `~/lab/remotes-and-collaboration/trunk-day/day` you have one commit on `main` that is not pushed, and somebody else has already pushed a commit of their own. A plain `git push` is rejected.

  Get your commit onto the shared `main` with the history staying a straight line: no merge commit anywhere, and your commit on top.
hints:
  - 'The rejection means the server has work you do not have.'
  - 'Rebasing replays your commits on top of theirs.'
  - 'git log --merges lists merge commits; there should be none.'
setup: |
  TEAM_DIR=/home/learner/lab/remotes-and-collaboration/trunk-day
  TEAM_SHAPE=trunk
  @include shared/team-start.sh
checks:
  - name: Your clone is in step with the server
    run: cd /home/learner/lab/remotes-and-collaboration/trunk-day/day && git log --oneline | wc -l && git status -sb
    expect: |
      5
      ## main...origin/main
  - name: The server has your commit on top, with no merges
    run: cd /home/learner/lab/remotes-and-collaboration/trunk-day/yard.git && git log --format=%s -1 main && git log --merges --oneline main | wc -l
    expect: |
      Note the cooling rack
      0
solution: |
  cd /home/learner/lab/remotes-and-collaboration/trunk-day/day
  git status -sb
  git pull --rebase
  git log --oneline --graph -4
  git push
```

```task
id: team-integrate-two-branches
title: Integrate two topic branches
goal: |
  In `~/lab/remotes-and-collaboration/two-features` two topic branches have been pushed: `oven-timing` and `night-list`. Nothing has been committed to `main`.

  Working in the `day` clone, integrate both into `main` so that each arrives through its own merge commit, even where a fast-forward would have been possible, then publish `main`.

  Merge `oven-timing` first.
hints:
  - 'git log --oneline main..origin/<branch> shows what each one proposes.'
  - 'A merge that is allowed to fast-forward leaves no record that the commits arrived together.'
  - 'Merge the remote-tracking refs; there is no need to create local branches.'
setup: |
  TEAM_DIR=/home/learner/lab/remotes-and-collaboration/two-features
  TEAM_SHAPE=features
  @include shared/team-start.sh
checks:
  - name: main has both branches in, through two merges
    run: cd /home/learner/lab/remotes-and-collaboration/two-features/day && git log --oneline main | wc -l && git log --merges --oneline main | wc -l
    expect: |
      7
      2
  - name: The server has both changes
    run: cd /home/learner/lab/remotes-and-collaboration/two-features/yard.git && git show main:night.md && git show main:oven.md
    expect: |
      Night loaves: 20
      Deck oven: 40 minutes
      Rack oven: 25 minutes
solution: |
  cd /home/learner/lab/remotes-and-collaboration/two-features/day
  git log --oneline main..origin/oven-timing
  git log --oneline main..origin/night-list
  git merge --no-ff --no-edit origin/oven-timing
  git merge --no-ff --no-edit origin/night-list
  git log --oneline --graph -7
  git push
```

```task
id: team-pick-the-fix-onto-release
title: Take the fix, leave the feature
goal: |
  In `~/lab/remotes-and-collaboration/autumn` the branch `release/autumn` was cut before two commits landed on `main`: `Add the delivery window`, which is a new feature, and `Correct the gate hour`, which is a fix.

  Working in the `day` clone, put the fix on the release branch and nothing else, recording in the message which commit it came from. Then publish the release branch.

  `main` must not change, and the release branch must not gain `deliveries.md`.
hints:
  - 'git log --oneline main shows both commits and their ids.'
  - 'git cherry-pick takes one commit; one of its options writes down where it came from.'
  - 'Check with ls that the feature did not come along.'
setup: |
  TEAM_DIR=/home/learner/lab/remotes-and-collaboration/autumn
  TEAM_SHAPE=release
  @include shared/team-start.sh
checks:
  - name: The release branch has the fix and four commits
    run: cd /home/learner/lab/remotes-and-collaboration/autumn/yard.git && git show release/autumn:yard.md && git log --oneline release/autumn | wc -l
    expect: |
      The yard opens at five.
      The gate is locked at nine thirty.
      4
  - name: It records where the pick came from, and the feature stayed behind
    run: cd /home/learner/lab/remotes-and-collaboration/autumn/yard.git && git ls-tree --name-only release/autumn && git log -1 --format=%b release/autumn
    expect: |
      oven.md
      yard.md
      (cherry picked from commit a03fc0f79414cf21858f59e1bd994a62167cc273)
solution: |
  cd /home/learner/lab/remotes-and-collaboration/autumn/day
  git log --oneline main
  git switch release/autumn
  git cherry-pick -x a03fc0f
  git show -s --format=%B HEAD
  ls
  git push
```

```task
id: team-pull-from-the-fork
title: Take a change from a contributor's fork
goal: |
  In `~/lab/remotes-and-collaboration/contribution` a contributor has pushed an `oven-timing` branch to their own repository, `fork.git`. They cannot push to the canonical repository, `yard.git`.

  Working in the `maintainer` clone, add their repository as a second remote called `baker`, using the `file://` URL for `~/lab/remotes-and-collaboration/contribution/fork.git`, fetch from it, and merge their branch into `main` with a merge commit. Then publish `main` to `origin`.
hints:
  - 'git remote add <name> <url> takes any URL, including a second file:// one.'
  - 'After fetching, their branches are baker/* remote-tracking refs.'
  - 'Review with git log main..baker/oven-timing before merging.'
setup: |
  TEAM_DIR=/home/learner/lab/remotes-and-collaboration/contribution
  TEAM_SHAPE=fork
  @include shared/team-start.sh
checks:
  - name: The fork is a remote and its branch has been fetched
    run: cd /home/learner/lab/remotes-and-collaboration/contribution/maintainer && git remote get-url baker && git log --oneline -1 baker/oven-timing
    expect: |
      file:///home/learner/lab/remotes-and-collaboration/contribution/fork.git
      e6b71a3 Add the rack oven timing
  - name: The canonical repository has the change, through a merge
    run: cd /home/learner/lab/remotes-and-collaboration/contribution/yard.git && git show main:oven.md && git log --merges --oneline main | wc -l
    expect: |
      Deck oven: 40 minutes
      Rack oven: 25 minutes
      1
solution: |
  cd /home/learner/lab/remotes-and-collaboration/contribution/maintainer
  git remote add baker file:///home/learner/lab/remotes-and-collaboration/contribution/fork.git
  git fetch baker
  git branch -a
  git log --oneline main..baker/oven-timing
  git merge --no-ff --no-edit baker/oven-timing
  git push
```
