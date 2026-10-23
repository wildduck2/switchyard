---
id: branch-management
title: Branch management
summary: "Branches accumulate, and the question is always the same: which of these is finished? git branch --merged and --no-merged answer it against any commit, --contains and --points-at ask it from the commit's side, -v and -vv add the tip and the upstream, git show-branch draws every branch against a common ancestor, and --format turns the whole thing into a report. Then deleting the finished ones is safe, because -d refuses the rest."
minutes: 45
objectives:
  - "List branches with their tips and subjects using git branch -v and --format"
  - "Match and sort branch names with --list, --sort and git for-each-ref"
  - "Separate finished from unfinished work with git branch --merged and --no-merged against a named commit"
  - "Ask the question from the commit's side with git branch --contains, --no-contains and --points-at"
  - "Read upstream and ahead/behind information from git branch -v and -vv, and list remote-tracking branches with -r and -a"
  - "Read a git show-branch matrix and say which commits each branch has"
  - "Delete finished branches in bulk, and explain why git branch -d refuses the others"
sources:
  - title: "git-branch"
    url: https://git-scm.com/docs/git-branch
  - title: "Pro Git, 3.5 Branch Management"
    url: https://git-scm.com/book/en/v2/Git-Branching-Branch-Management
  - title: "git-show-branch"
    url: https://git-scm.com/docs/git-show-branch
resources:
  - title: "git-for-each-ref"
    url: https://git-scm.com/docs/git-for-each-ref
    kind: reference
    note: "The full set of format fields, including upstream, committerdate and contents:subject."
  - title: "git-rev-list"
    url: https://git-scm.com/docs/git-rev-list
    kind: reference
    note: "Counting commits between two refs, which is what the ahead and behind numbers are."
---

## Branches accumulate

A week of work leaves a repository with branches nobody can account for: some merged long ago, some half finished, some that were someone else's and are now in step with a remote, some that are a copy of another branch under a different name. Deleting the wrong one loses work; leaving them all makes the list useless. The commands in this lesson answer the question that decides it — which of these branches has nothing in it that is not somewhere else?

Build a repository in exactly that state, with a bare repository beside it so that two of the branches have an upstream.

```console runnable
$ mkdir -p ~/lab/branches-and-merging/audit

$ cd ~/lab/branches-and-merging/audit

$ git init -b main -q

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'The yard opens at five.\n' > yard.md

$ git add yard.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Start the yard book'

$ printf 'Monday: Day Baker\nTuesday: Day Baker\n' > rota.md

$ git add rota.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -m 'Post the rota'

$ git switch -c oven-timer
Switched to a new branch 'oven-timer'

$ printf 'Deck oven: 40 minutes\n' > oven.md

$ git add oven.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -m 'Add the oven list'

$ git switch main
Switched to branch 'main'

$ GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' git merge --no-ff --no-edit oven-timer
Merge made by the 'ort' strategy.
 oven.md | 1 +
 1 file changed, 1 insertion(+)
 create mode 100644 oven.md

$ git switch -c night-rota main~1
Switched to a new branch 'night-rota'

$ printf 'Wednesday: Night Baker\n' >> rota.md

$ GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' git commit -q -a -m 'Add a night Wednesday'

$ git switch -c sweep main
Switched to a new branch 'sweep'

$ printf 'Sweep at four.\n' > sweep.md

$ git add sweep.md

$ GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' git commit -q -m 'Add the sweep note'

$ printf 'Sweep the oven too.\n' >> sweep.md

$ GIT_AUTHOR_DATE='2026-09-26T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-26T07:00:00+00:00' git commit -q -a -m 'Sweep the oven as well'

$ git branch release/1.0 main

$ git switch main
Switched to branch 'main'

$ git log --oneline --graph --all --decorate
* de83a54 (sweep) Sweep the oven as well
* 90e7a8f Add the sweep note
*   6c7575e (HEAD -> main, release/1.0) Merge branch 'oven-timer'
|\  
| * 8c2ed63 (oven-timer) Add the oven list
|/  
| * ea1e51e (night-rota) Add a night Wednesday
|/  
* 6e1449d Post the rota
* f49d96f Start the yard book
```

Five branches: `main` with a merge commit in it, `oven-timer` whose work is in that merge, `release/1.0` pointing at the same commit as main, `night-rota` with one commit that never arrived, and `sweep` with two.

## Listing, with detail

```console runnable
$ git branch
* main
  night-rota
  oven-timer
  release/1.0
  sweep

$ git branch -v
* main        6c7575e Merge branch 'oven-timer'
  night-rota  ea1e51e Add a night Wednesday
  oven-timer  8c2ed63 Add the oven list
  release/1.0 6c7575e Merge branch 'oven-timer'
  sweep       de83a54 Sweep the oven as well

$ git branch --list 'release/*'
  release/1.0

$ git branch --sort=-committerdate -v
  sweep       de83a54 Sweep the oven as well
  night-rota  ea1e51e Add a night Wednesday
* main        6c7575e Merge branch 'oven-timer'
  release/1.0 6c7575e Merge branch 'oven-timer'
  oven-timer  8c2ed63 Add the oven list

$ git branch --format='%(refname:short) %(objectname:short) %(contents:subject)'
main 6c7575e Merge branch 'oven-timer'
night-rota ea1e51e Add a night Wednesday
oven-timer 8c2ed63 Add the oven list
release/1.0 6c7575e Merge branch 'oven-timer'
sweep de83a54 Sweep the oven as well
```

`git branch` lists names and marks the current one. `-v` adds the tip's short hash and subject, which is usually what is wanted — a name alone does not say whether a branch is one commit behind or a hundred.

`--list` takes a glob, which is the reason for naming branches with slashes: `release/*` selects a family. The ordering is refname by default; `--sort=-committerdate` puts the branch somebody touched most recently at the top, and that is often the one being looked for. `--format` replaces the whole line with chosen fields, which is how these commands end up inside scripts.

## Merged, and not merged

The audit question has a precise form: is this branch's tip an ancestor of that commit? If it is, every commit on the branch is already reachable from that commit, and deleting the branch loses nothing.

```console runnable
$ git branch --merged
* main
  oven-timer
  release/1.0

$ git branch --no-merged
  night-rota
  sweep

$ git branch --merged main
* main
  oven-timer
  release/1.0

$ git branch --no-merged main
  night-rota
  sweep

$ git branch --merged main~1

$ git switch sweep
Switched to branch 'sweep'

$ git branch --merged
  main
  oven-timer
  release/1.0
* sweep

$ git branch --no-merged main
  night-rota
* sweep

$ git switch main
Switched to branch 'main'
```

`--merged` with no argument asks it against `HEAD`, so the answer depends on which branch is checked out — standing on `sweep` makes `main` merged and `sweep` itself the only name on the list, because `sweep` contains main's commits and nothing else contains `sweep`. Naming the commit, `--merged main`, is the form to use in anything that has to be repeatable.

The two lists are complements:

- `--merged main` names the branches whose work is already in main: `main` itself, `oven-timer` and `release/1.0`
- `--no-merged main` names the ones with commits main has not got: `night-rota` and `sweep`

`--merged main~1`, against the commit before the merge, shows how the answer moves with the commit: `oven-timer` is no longer merged there, because its commit arrived in the merge itself.

The current branch is always on its own `--merged` list, since a commit is an ancestor of itself. That is why the delete pipeline below filters it out.

## From the commit's side

The same relation read the other way round: given a commit, which branches have it?

```console runnable
$ git rev-parse --short 'main^2'
8c2ed63

$ git branch --contains 'main^2'
* main
  oven-timer
  release/1.0
  sweep

$ git branch --no-contains 'main^2'
  night-rota

$ git branch --contains main~1
* main
  night-rota
  oven-timer
  release/1.0
  sweep

$ git branch --points-at main
* main
  release/1.0

$ git log --oneline --decorate 'main^2'
8c2ed63 (oven-timer) Add the oven list
6e1449d Post the rota
f49d96f Start the yard book
```

`main^2` is the second parent of the merge commit, which is the tip of the work that was merged. `--contains` lists the branches that can reach it — main, because of the merge, `oven-timer` because it is its tip, `release/1.0` because it points where main points, and `sweep` because it was branched off main afterwards. `--no-contains` names the rest: `night-rota` branched before the merge.

This is the question to ask about a fix: a bug was fixed in a commit, and the release branches that have it are the ones that will ship it.

`--points-at` is narrower still: not which branches can reach a commit, but which branch refs are exactly that commit. Two names for one commit is the usual reason to delete one of them.

## Upstreams, and how far ahead

A branch can have an **upstream**: another ref, usually a remote-tracking one, that it is measured against. Pushing with `-u` sets it.

```console runnable
$ git init --bare -b main ~/lab/branches-and-merging/audit.git
Initialized empty Git repository in /home/learner/lab/branches-and-merging/audit.git/

$ git remote add origin ~/lab/branches-and-merging/audit.git

$ git push -u origin main
To /home/learner/lab/branches-and-merging/audit.git
 * [new branch]      main -> main
branch 'main' set up to track 'origin/main'.

$ git push -u origin night-rota
To /home/learner/lab/branches-and-merging/audit.git
 * [new branch]      night-rota -> night-rota
branch 'night-rota' set up to track 'origin/night-rota'.

$ git branch -vv
* main        6c7575e [origin/main] Merge branch 'oven-timer'
  night-rota  ea1e51e [origin/night-rota] Add a night Wednesday
  oven-timer  8c2ed63 Add the oven list
  release/1.0 6c7575e Merge branch 'oven-timer'
  sweep       de83a54 Sweep the oven as well

$ git switch night-rota
Switched to branch 'night-rota'
Your branch is up to date with 'origin/night-rota'.

$ printf 'Thursday: Night Baker\n' >> rota.md

$ GIT_AUTHOR_DATE='2026-09-27T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-27T07:00:00+00:00' git commit -q -a -m 'Add a night Thursday'

$ git switch main
Switched to branch 'main'
Your branch is up to date with 'origin/main'.

$ git branch -v
* main        6c7575e Merge branch 'oven-timer'
  night-rota  5e16f06 [ahead 1] Add a night Thursday
  oven-timer  8c2ed63 Add the oven list
  release/1.0 6c7575e Merge branch 'oven-timer'
  sweep       de83a54 Sweep the oven as well

$ git branch -vv
* main        6c7575e [origin/main] Merge branch 'oven-timer'
  night-rota  5e16f06 [origin/night-rota: ahead 1] Add a night Thursday
  oven-timer  8c2ed63 Add the oven list
  release/1.0 6c7575e Merge branch 'oven-timer'
  sweep       de83a54 Sweep the oven as well

$ git branch -r
  origin/main
  origin/night-rota

$ git branch -a
* main
  night-rota
  oven-timer
  release/1.0
  sweep
  remotes/origin/main
  remotes/origin/night-rota

$ git for-each-ref --format='%(refname:short) %(objectname:short) %(upstream:short) %(upstream:track)' refs/heads
main 6c7575e origin/main 
night-rota 5e16f06 origin/night-rota [ahead 1]
oven-timer 8c2ed63  
release/1.0 6c7575e  
sweep de83a54  
```

The push output belongs to [[remotes-and-collaboration]]; the line that matters here is the last one, which says the upstream was set.

`git branch -v` shows the ahead and behind counts in brackets when a branch has an upstream — `[ahead 1]` after a commit that has not been pushed. `-vv` adds the name of the upstream itself, which is the one piece of information you cannot guess: a branch called `night-rota` may be tracking `origin/night-rota`, or something else entirely, or nothing.

`-r` lists remote-tracking branches only, `-a` lists both kinds with `remotes/` in front of the remote ones. Neither is a branch you commit on; they are this repository's record of where the remote's branches were at the last fetch.

`%(upstream:track)` is the same bracketed state in a `for-each-ref` format, and empty for a branch with no upstream, which makes it the way to find local branches that were never pushed.

## The whole picture at once

`git show-branch` draws every branch against their common ancestor.

```console runnable
$ git show-branch
* [main] Merge branch 'oven-timer'
 ! [night-rota] Add a night Thursday
  ! [oven-timer] Add the oven list
   ! [release/1.0] Merge branch 'oven-timer'
    ! [sweep] Sweep the oven as well
-----
 +    [night-rota] Add a night Thursday
 +    [night-rota^] Add a night Wednesday
    + [sweep] Sweep the oven as well
    + [sweep^] Add the sweep note
-  -- [main] Merge branch 'oven-timer'
* +++ [oven-timer] Add the oven list
*++++ [night-rota~2] Post the rota

$ git show-branch main night-rota sweep
* [main] Merge branch 'oven-timer'
 ! [night-rota] Add a night Thursday
  ! [sweep] Sweep the oven as well
---
 +  [night-rota] Add a night Thursday
 +  [night-rota^] Add a night Wednesday
  + [sweep] Sweep the oven as well
  + [sweep^] Add the sweep note
- - [main] Merge branch 'oven-timer'
* + [main^2] Add the oven list
*++ [night-rota~2] Post the rota

$ git show-branch --all
* [main] Merge branch 'oven-timer'
 ! [night-rota] Add a night Thursday
  ! [oven-timer] Add the oven list
   ! [release/1.0] Merge branch 'oven-timer'
    ! [sweep] Sweep the oven as well
     ! [origin/main] Merge branch 'oven-timer'
      ! [origin/night-rota] Add a night Wednesday
-------
 +      [night-rota] Add a night Thursday
 +    + [origin/night-rota] Add a night Wednesday
    +   [sweep] Sweep the oven as well
    +   [sweep^] Add the sweep note
-  ---  [main] Merge branch 'oven-timer'
* ++++  [oven-timer] Add the oven list
*++++++ [origin/night-rota^] Post the rota
```

It prints a legend and then a matrix. Each line of the legend is one branch, in its own column: `!` for the others and `*` for the current one. Then one row per commit, newest first, with the commit's name and subject at the end and a mark in the column of every branch that has it. The marks are worth learning: `+` for an ordinary commit, `*` instead of `+` in the current branch's own column, and `-` in place of either when the commit is a merge — which is why main's merge row reads `-` where every other row of main's column reads `*`.

Read down a column to see what one branch has. Read along a row to see which branches share a commit. The last row is the first commit they all have, which is the merge base of the whole set: `*++++++ [origin/night-rota^] Post the rota` says every branch listed reaches `Post the rota`.

Naming branches limits the matrix to those columns, which is what makes the output readable; `--all` adds remote-tracking branches, and the difference between `night-rota` and `origin/night-rota` becomes a row with a single `+` in it.

## Deleting what is done

With `--merged` and `--format` the cleanup is one pipeline.

```console runnable
$ git branch --merged main
* main
  oven-timer
  release/1.0

$ git branch --merged main | grep -v '^[*+]' | grep -v 'main$'
  oven-timer
  release/1.0

$ git branch --merged main | grep -v '^[*+]' | grep -v 'main$' | xargs -r git branch -d
Deleted branch oven-timer (was 8c2ed63).
Deleted branch release/1.0 (was 6c7575e).

$ git branch -v
* main       6c7575e Merge branch 'oven-timer'
  night-rota 5e16f06 [ahead 1] Add a night Thursday
  sweep      de83a54 Sweep the oven as well

$ git branch -d sweep
error: the branch 'sweep' is not fully merged
hint: If you are sure you want to delete it, run 'git branch -D sweep'
hint: Disable this message with "git config set advice.forceDeleteBranch false"

$ git branch --no-merged main
  night-rota
  sweep
```

The filters are the whole trick: `grep -v '^[*+]'` drops the current branch, which `git branch` marks with `*` and a branch checked out in another worktree with `+`, and `grep -v 'main$'` keeps the integration branch itself off the list. `xargs -r` runs `git branch -d` once with the remaining names, and does not run it at all when the list is empty.

What makes this safe is `-d`. It deletes only a branch whose tip is reachable from somewhere else, and refuses the rest with an error naming the branch and the `-D` that would force it. The `--no-merged main` list is exactly the set `-d` will refuse, which makes it the list to read before deleting anything.

## A report worth reading

```console runnable
$ git for-each-ref --sort=-committerdate --format='%(refname:short) %(committerdate:short) %(objectname:short) %(contents:subject)' refs/heads
night-rota 2026-09-27 5e16f06 Add a night Thursday
sweep 2026-09-26 de83a54 Sweep the oven as well
main 2026-09-23 6c7575e Merge branch 'oven-timer'

$ git for-each-ref --count=1 --sort=committerdate --format='%(refname:short) %(committerdate:relative)' refs/heads
main 4 weeks ago

$ git branch -v
* main       6c7575e Merge branch 'oven-timer'
  night-rota 5e16f06 [ahead 1] Add a night Thursday
  sweep      de83a54 Sweep the oven as well
```

`for-each-ref` over `refs/heads` with a chosen format and sort is the general form of every listing in this lesson: `--sort=-committerdate` for most recently touched first, `%(committerdate:relative)` for `3 days ago` instead of a date, `--count` to take the top few. A stale-branch report is this command and nothing else.

Two things to carry forward:

- the ahead and behind numbers are only as fresh as the last fetch, because they are measured against this repository's remote-tracking refs — keeping them current, and pruning the ones whose remote branch is gone, is in [[remotes-and-collaboration]]
- `git branch -d` protects against losing a reachable commit, not against losing a name; the recovery for a deleted branch is its reflog entry, in [[undo-and-recovery]]

```quiz
id: audit-merged-meaning
question: "git branch --merged main lists a branch. What does that mean about it?"
options:
  - text: "Its tip is an ancestor of main, so every commit on it is already reachable from main"
    correct: true
  - "Somebody ran git merge on it at some point, which Git recorded"
  - "It has the same tip commit as main"
  - "It has no commits of its own at all"
explain: "The test is ancestry, not history of commands: a branch that was rebased onto main, or that main was fast-forwarded past, is merged by this test. It is also why the answer changes when the commit named changes."
```

```quiz
id: audit-no-argument
question: "Why does git branch --merged with no argument give different answers on different branches?"
options:
  - text: "With no argument it tests ancestry against HEAD, so the answer depends on which branch is checked out"
    correct: true
  - "It tests against main by default, and only the current branch is excluded"
  - "It tests against the upstream of the current branch"
  - "It is the same list either way; only the order changes"
explain: "HEAD is the default. Standing on sweep, main is an ancestor of sweep and so counts as merged. Anything repeatable should name the commit: --merged main."
```

```quiz
id: audit-contains
question: "A fix is in commit 8c2ed63. Which command names the branches that will ship it?"
options:
  - text: "git branch --contains 8c2ed63"
    correct: true
  - "git branch --merged 8c2ed63"
  - "git branch --points-at 8c2ed63"
  - "git branch -vv"
explain: "--contains asks which branches can reach the commit. --merged asks the opposite question, which branches that commit can reach, and --points-at matches only branches whose tip is exactly that commit."
```

```quiz
id: audit-vv
question: "What does git branch -vv add that git branch -v does not?"
options:
  - text: "The name of each branch's upstream, beside the ahead and behind counts"
    correct: true
  - "The ahead and behind counts, which -v leaves out"
  - "The remote-tracking branches, as -r does"
  - "The committer date of each tip"
explain: "-v already prints [ahead 1] for a branch with an upstream. -vv prints which upstream it is, which is the part no naming convention can guarantee."
```

```task
id: audit-merged-and-unmerged
title: Split the finished branches from the unfinished
goal: |
  The button below creates `~/lab/branches-and-merging/split/`: five branches in different states, with a bare repository beside it as the remote.

  Without deleting anything, write two files in the repository, both listing **plain branch names only**, one per line, in the order Git lists them:

  - `merged.txt` — the branches whose work is already in `main`
  - `unmerged.txt` — the branches with commits `main` has not got

  Name `main` explicitly in both commands, rather than relying on which branch is checked out.
setup: |
  AUDIT_DIR=/home/learner/lab/branches-and-merging/split
  @include shared/audit-start.sh
hints:
  - 'git branch --merged main and git branch --no-merged main are the two lists.'
  - "--format='%(refname:short)' prints the name on its own, with no marker or padding."
checks:
  - name: merged.txt names the branches already in main
    run: cd /home/learner/lab/branches-and-merging/split && cat merged.txt
    expect: |
      main
      oven-timer
      release/1.0
  - name: unmerged.txt names the branches with work of their own
    run: cd /home/learner/lab/branches-and-merging/split && cat unmerged.txt
    expect: |
      night-rota
      sweep
  - name: Nothing was deleted and main is still checked out
    run: cd /home/learner/lab/branches-and-merging/split && ls -1 merged.txt unmerged.txt && git branch --format='%(refname:short)' && git branch --show-current
    expect: |
      merged.txt
      unmerged.txt
      main
      night-rota
      oven-timer
      release/1.0
      sweep
      main
solution: |
  cd /home/learner/lab/branches-and-merging/split
  git branch -v
  git branch --merged main --format='%(refname:short)' > merged.txt
  git branch --no-merged main --format='%(refname:short)' > unmerged.txt
  cat merged.txt
  cat unmerged.txt
```

```task
id: audit-which-branches-ship-it
title: Find the branches that carry a commit
goal: |
  In `~/lab/branches-and-merging/ship/`, the commit that added `oven.md` is the second parent of main's merge commit.

  Write `ship.txt` with the short hash of that commit on the first line, then the plain names of the branches that can reach it, one per line.

  Then write `missing.txt` with the plain names of the branches that cannot.
setup: |
  AUDIT_DIR=/home/learner/lab/branches-and-merging/ship
  @include shared/audit-start.sh
hints:
  - "main^2 is the second parent of the merge commit; git rev-parse --short prints its hash."
  - 'git branch --contains <commit> lists the branches that can reach it, and --no-contains the rest.'
checks:
  - name: ship.txt holds the hash and the branches that carry the commit
    run: cd /home/learner/lab/branches-and-merging/ship && cat ship.txt
    expect: |
      8c2ed63
      main
      oven-timer
      release/1.0
      sweep
  - name: missing.txt names the branch that branched off earlier
    run: cd /home/learner/lab/branches-and-merging/ship && cat missing.txt
    expect: |
      night-rota
  - name: The commit named is the one that added oven.md
    run: cd /home/learner/lab/branches-and-merging/ship && ls -1 missing.txt ship.txt && git show --stat --format='%s' 'main^2'
    expect: |
      missing.txt
      ship.txt
      Add the oven list

       oven.md | 1 +
       1 file changed, 1 insertion(+)
solution: |
  cd /home/learner/lab/branches-and-merging/ship
  git rev-parse --short 'main^2' > ship.txt
  git branch --contains 'main^2' --format='%(refname:short)' >> ship.txt
  git branch --no-contains 'main^2' --format='%(refname:short)' > missing.txt
  cat ship.txt
  cat missing.txt
```

```task
id: audit-tracking-report
title: Report which branches have an upstream
goal: |
  In `~/lab/branches-and-merging/track/`, add the line `Thursday: Night Baker` to the end of `rota.md` on `night-rota` and commit it with the message `Add a night Thursday`. Do not push it.

  Then go back to `main` and write `track.txt` with one line for each local branch that has an upstream, and nothing for the branches that do not. Each line must be the branch name, the upstream name and the ahead-or-behind state Git prints in brackets, separated by single spaces.
setup: |
  AUDIT_DIR=/home/learner/lab/branches-and-merging/track
  @include shared/audit-start.sh
hints:
  - "git for-each-ref --format='%(refname:short) %(upstream:short) %(upstream:track)' refs/heads prints all five."
  - 'The branches with no upstream have an empty upstream field, so grep for the remote name.'
  - 'git branch -vv shows the same information in a different shape.'
checks:
  - name: track.txt reports the two branches with an upstream
    run: cd /home/learner/lab/branches-and-merging/track && cat track.txt
    expect: |
      main origin/main
      night-rota origin/night-rota [ahead 1]
  - name: The commit is on night-rota and was not pushed
    run: cd /home/learner/lab/branches-and-merging/track && ls -1 track.txt && git log --format='%s' -1 night-rota && git rev-list --count origin/night-rota..night-rota && git rev-parse --short origin/night-rota
    expect: |
      track.txt
      Add a night Thursday
      1
      ea1e51e
  - name: main is checked out with a clean tree
    run: cd /home/learner/lab/branches-and-merging/track && ls -1 track.txt && git branch --show-current && git status --short --untracked-files=no
    expect: |
      track.txt
      main
solution: |
  cd /home/learner/lab/branches-and-merging/track
  git switch night-rota
  printf 'Thursday: Night Baker\n' >> rota.md
  git commit -q -a -m 'Add a night Thursday'
  git switch main
  git branch -vv
  git for-each-ref --format='%(refname:short) %(upstream:short) %(upstream:track)' refs/heads | grep origin > track.txt
  cat track.txt
```

```task
id: audit-clean-up
title: Delete the finished branches, and nothing else
goal: |
  In `~/lab/branches-and-merging/tidy/`, delete every branch whose work is already in `main`, leaving `main` itself and the two unfinished branches alone. Use the form of delete that refuses to throw work away.

  Then write `left.txt` with the plain names of the branches that remain, one per line.
setup: |
  AUDIT_DIR=/home/learner/lab/branches-and-merging/tidy
  @include shared/audit-start.sh
hints:
  - "git branch --merged main --format='%(refname:short)' lists the candidates, main among them."
  - 'grep -v and xargs -r turn that list into one git branch -d, or name the two branches yourself.'
  - 'git branch -d refuses an unmerged branch, which is what makes the bulk form safe.'
checks:
  - name: Only main and the unfinished branches are left
    run: cd /home/learner/lab/branches-and-merging/tidy && git branch --format='%(refname:short)'
    expect: |
      main
      night-rota
      sweep
  - name: left.txt lists what remains
    run: cd /home/learner/lab/branches-and-merging/tidy && cat left.txt
    expect: |
      main
      night-rota
      sweep
  - name: The deleted branches are gone and the kept ones still have their commits
    run: cd /home/learner/lab/branches-and-merging/tidy && ls -1 left.txt && git rev-parse --short night-rota && git rev-parse --short sweep && git branch --list oven-timer 'release/1.0' | wc -l
    expect: |
      left.txt
      ea1e51e
      de83a54
      0
solution: |
  cd /home/learner/lab/branches-and-merging/tidy
  git branch --merged main --format='%(refname:short)'
  git branch --merged main --format='%(refname:short)' | grep -v '^main$' | xargs -r git branch -d
  git branch -v
  git branch --format='%(refname:short)' > left.txt
  cat left.txt
```
