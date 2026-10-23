---
id: remotes
title: Remotes
summary: "A remote is a name for another copy of the same repository. This lesson turns one person's repository into a shared one with git clone --bare, clones it twice over file://, and then uses those two clones to see exactly what git fetch, git pull --ff-only and git push -u each do — including the moment both sides have moved and a fast-forward is no longer possible."
minutes: 55
objectives:
  - "Create a shared copy of a repository with git clone --bare and say what it has instead of a working directory"
  - "Clone over a file:// URL and read what the clone configured: the remote, the remote-tracking refs and the upstream"
  - "Publish a commit with git push and explain why the other clone does not see it yet"
  - "Use git fetch and git log main..origin/main to inspect incoming work before integrating it"
  - "Fast-forward with git pull --ff-only and say how it differs from a plain git pull"
  - "Publish a new branch with git push -u and recognise what an upstream is for"
  - "Recognise a divergence from git status -sb and settle it with an explicit merge"
sources:
  - title: "Pro Git, Working with Remotes"
    url: https://git-scm.com/book/en/v2/Git-Basics-Working-with-Remotes
  - title: "git-remote"
    url: https://git-scm.com/docs/git-remote
  - title: "git-pull, the --ff-only option"
    url: https://git-scm.com/docs/git-pull#Documentation/git-pull.txt---ff-only
resources:
  - title: "git-push"
    url: https://git-scm.com/docs/git-push
    kind: reference
    note: "Every option this lesson uses, and the ones two later lessons add."
  - title: "git-clone, the --bare option"
    url: https://git-scm.com/docs/git-clone#Documentation/git-clone.txt---bare
    kind: reference
    note: "What a bare clone leaves out, and what it does with refs and the origin remote."
---

## One repository, so far

Everything up to here has happened in a single repository. A remote is a name for another copy of the same repository, and the commands in this lesson do only three things with it: ask it what it has, take what it has, and give it what you have.

The starting point is one person's work.

```console runnable
$ ls
yard

$ git log --oneline
e709e20 Note the gate hour
aeb0449 Add the oven list
2f5f3fb Start the yard book

$ git status -sb
## main

$ git remote -v
```

Three commits, a clean tree and `git remote -v` prints nothing at all. This repository has no remotes. Nothing is wrong with it, and nothing about the commits will change when it gets one.

## A copy with no working directory

The copy everyone shares should not have a working directory. Nobody edits files in it, and a checked-out branch in a repository other people push to causes its own problems, which the hosting lesson comes back to. A bare repository is a repository without a working directory, and it is what every hosting service keeps on its side.

```console runnable
$ git clone --bare yard yard.git
Cloning into bare repository 'yard.git'...
done.

$ ls yard.git
HEAD
config
description
hooks
info
objects
packed-refs
refs

$ git -C yard.git config --get core.bare
true

$ git -C yard.git branch -v
* main e709e20 Note the gate hour
```

`git clone --bare yard yard.git` makes one. The `.git` suffix on the directory name is a convention for bare repositories, not a requirement.

`ls yard.git` shows the contents of a `.git` directory, at the top level this time: `HEAD`, `config`, `objects`, `refs`. There is no `.git` subdirectory and no working copy of `yard.md`. The setting that says so is `core.bare`, which is `true`, and `git branch -v` shows the one branch with all its history.

## Two clones over file://

```console runnable
$ git clone file:///home/learner/lab/remotes-and-collaboration/shared/yard.git day
Cloning into 'day'...

$ git clone file:///home/learner/lab/remotes-and-collaboration/shared/yard.git night
Cloning into 'night'...

$ ls
day
night
yard
yard.git
```

Both clones use a `file://` URL rather than a plain path. The difference matters: given a path on the same filesystem, Git takes a shortcut and hardlinks the object files instead of transferring them. A `file://` URL turns that off and makes Git talk to the other repository the way it would over SSH or HTTP — the same negotiation, the same pack transfer, the same output. For a lab on one machine, that is what you want to see.

Two clones of the same bare repository is the whole model of distributed Git. `day` and `night` are two people's machines.

## What a clone set up for you

```console runnable
$ git remote -v
origin	file:///home/learner/lab/remotes-and-collaboration/shared/yard.git (fetch)
origin	file:///home/learner/lab/remotes-and-collaboration/shared/yard.git (push)

$ git branch -vv
* main e709e20 [origin/main] Note the gate hour

$ git branch -a
* main
  remotes/origin/HEAD -> origin/main
  remotes/origin/main

$ git log --oneline -1
e709e20 Note the gate hour
```

Three pieces of configuration came from the clone, and the rest of the lesson is about them.

`git remote -v` prints the remote. Its name is `origin`, which is just the default name for the place you cloned from, and it has a URL for fetching and one for pushing — the same URL here, but they can differ.

`git branch -vv` shows the local branch `main` with `[origin/main]` beside it. That is the upstream: the ref this branch compares itself against and the one `git push` and `git pull` use when you give them no arguments.

`git branch -a` adds the remote-tracking refs. `remotes/origin/main` is this clone's record of where `main` was on the server the last time it asked, and `remotes/origin/HEAD` records which branch the server's `HEAD` pointed at, which is how Git knew to check out `main`. Remote-tracking refs are local refs. They are not the server's refs, and nothing updates them except a fetch.

## Publishing a commit

The night baker makes a commit and pushes it.

```console runnable
$ printf 'Deliveries before seven.\n' > deliveries.md

$ git add deliveries.md

$ git commit -m "Add the delivery window"
[main f2eaa2b] Add the delivery window
 1 file changed, 1 insertion(+)
 create mode 100644 deliveries.md

$ git push
To file:///home/learner/lab/remotes-and-collaboration/shared/yard.git
   e709e20..f2eaa2b  main -> main
```

`git push` with no arguments pushes the current branch to its upstream. The line `e709e20..f2eaa2b main -> main` is the server reporting what it did: the ref `main` moved from one commit to the other, and the two dots mean this was a fast-forward, with the old commit still an ancestor of the new one.

A push that is not a fast-forward is refused by default. That is the subject of a later lesson; for now, a push either moves the branch forward or is rejected.

## The other clone knows nothing

```console runnable
$ git status -sb
## main...origin/main

$ git log --oneline -1
e709e20 Note the gate hour

$ git log --oneline -1 origin/main
e709e20 Note the gate hour
```

In the day clone, everything looks exactly as it did. `git status -sb` prints `## main...origin/main` with nothing after it, which means the branch and its upstream agree. `git log --oneline -1 origin/main` shows the old commit.

That is not a lie, it is a date. `origin/main` is what the server said last time, and nobody has asked since. Git never talks to a remote on its own: no command in this lesson contacts the server unless you ran `fetch`, `pull`, `push` or `ls-remote`.

## Asking for what is new

```console runnable
$ git fetch
From file:///home/learner/lab/remotes-and-collaboration/shared/yard
   e709e20..f2eaa2b  main       -> origin/main

$ git status -sb
## main...origin/main [behind 1]

$ git log --oneline main..origin/main
f2eaa2b Add the delivery window

$ git diff --stat main origin/main
 deliveries.md | 1 +
 1 file changed, 1 insertion(+)
```

`git fetch` downloads whatever the server has that you do not, and updates the remote-tracking refs. The line `e709e20..f2eaa2b main -> origin/main` is Git saying it moved `origin/main`, not `main`. Your branch and your working directory are untouched; a fetch cannot cost you anything.

Now `git status -sb` says `[behind 1]`, and the two-dot range `main..origin/main` lists exactly what is on the other side and not yours: the delivery window commit. `git diff --stat main origin/main` shows the file it changed. This is the habit worth building — fetch, look, then decide.

## Fast-forwarding

```console runnable
$ git pull --ff-only
Updating e709e20..f2eaa2b
Fast-forward
 deliveries.md | 1 +
 1 file changed, 1 insertion(+)
 create mode 100644 deliveries.md

$ git log --oneline -1
f2eaa2b Add the delivery window

$ ls
deliveries.md
oven.md
yard.md

$ git status -sb
## main...origin/main
```

`git pull` is a fetch followed by an integration step. With `--ff-only` the integration is allowed to be one thing only: moving your branch forward to the commit the upstream is on, which is possible because your `main` is an ancestor of `origin/main`. `Fast-forward` in the output says so, and `deliveries.md` is now in the working directory.

Without `--ff-only`, a plain `git pull` in this situation does the same thing. The difference shows up when a fast-forward is not possible, and that is the point of the flag: it refuses rather than deciding for you. Set it as the default with `git config set pull.ff only`, or set `pull.rebase` if you want the other behaviour; the one thing worth avoiding is not knowing which you get.

## A branch of your own

```console runnable
$ git switch -c cooling
Switched to a new branch 'cooling'

$ printf 'Cooling rack: by the back door\n' > cooling.md

$ git add cooling.md

$ git commit -m "Note the cooling rack"
[cooling 87dce55] Note the cooling rack
 1 file changed, 1 insertion(+)
 create mode 100644 cooling.md

$ git push
fatal: The current branch cooling has no upstream branch.
To push the current branch and set the remote as upstream, use

    git push --set-upstream origin cooling

To have this happen automatically for branches without a tracking
upstream, see 'push.autoSetupRemote' in 'git help config'.
```

A new branch is local until you push it, and `git push` with no arguments fails here, because the branch has no upstream to push to. Git prints the command that fixes it.

This is a good failure. It means a branch never leaves your machine by accident.

## Setting the upstream

```console runnable
$ git push -u origin cooling
To file:///home/learner/lab/remotes-and-collaboration/shared/yard.git
 * [new branch]      cooling -> cooling
branch 'cooling' set up to track 'origin/cooling'.

$ git branch -vv
* cooling 87dce55 [origin/cooling] Note the cooling rack
  main    f2eaa2b [origin/main] Add the delivery window

$ git -C ../yard.git branch -v
  cooling 87dce55 Note the cooling rack
* main    f2eaa2b Add the delivery window
```

`git push -u origin cooling` pushes the branch and records the upstream in one step — `-u` is short for `--set-upstream`. The server reports `* [new branch]`, Git confirms `branch 'cooling' set up to track 'origin/cooling'`, and `git branch -vv` now shows the pairing. From here on, `git push` and `git pull` on `cooling` need no arguments.

In the bare repository, `git branch -v` lists both branches. The server has no opinion about which of them matters.

The configuration setting `push.autoSetupRemote` makes the first `git push` do the `-u` part by itself. It is a reasonable thing to turn on once you have seen what it is doing for you.

## When both sides have moved

```console runnable
$ printf 'Chalkboard: write the specials\n' > board.md

$ git add board.md

$ git commit -m "Add the chalkboard note"
[main 3a109a9] Add the chalkboard note
 1 file changed, 1 insertion(+)
 create mode 100644 board.md

$ git push
To file:///home/learner/lab/remotes-and-collaboration/shared/yard.git
   f2eaa2b..3a109a9  main -> main

$ git switch main
Switched to branch 'main'
Your branch is up to date with 'origin/main'.

$ printf 'Flour delivery: Tuesdays\n' > flour.md

$ git add flour.md

$ git commit -m "Note the flour delivery"
[main f463210] Note the flour delivery
 1 file changed, 1 insertion(+)
 create mode 100644 flour.md

$ git pull --ff-only
From file:///home/learner/lab/remotes-and-collaboration/shared/yard
   f2eaa2b..3a109a9  main       -> origin/main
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
```

The night baker pushes a commit to `main`. The day baker, who has not fetched since, makes a commit of their own on `main`. Now each side has one commit the other does not, and neither branch is an ancestor of the other.

`git pull --ff-only` fetches — the output shows `origin/main` moving — and then stops: `fatal: Not possible to fast-forward, aborting`. Nothing has been changed in the working directory, and the hint lists the two ways out.

## Settling it

```console runnable
$ git status -sb
## main...origin/main [ahead 1, behind 1]

$ git merge --no-edit origin/main
Merge made by the 'ort' strategy.
 board.md | 1 +
 1 file changed, 1 insertion(+)
 create mode 100644 board.md

$ git log --oneline --graph -4
*   ba60a07 Merge remote-tracking branch 'origin/main'
|\  
| * 3a109a9 Add the chalkboard note
* | f463210 Note the flour delivery
|/  
* f2eaa2b Add the delivery window

$ git push
To file:///home/learner/lab/remotes-and-collaboration/shared/yard.git
   3a109a9..ba60a07  main -> main

$ git status -sb
## main...origin/main
```

`git status -sb` names the situation exactly: `[ahead 1, behind 1]`.

`git merge origin/main` merges the fetched commit into your branch. It is an ordinary merge of two branches, and everything from the merging module applies to it, conflicts included. The result is a merge commit with two parents, which `git log --graph` draws, and the push that follows is a fast-forward from the server's point of view, because the server's commit is one of the two parents.

`git rebase origin/main` is the other answer: it replays your commit on top of theirs and leaves no merge commit. Which to prefer is a team decision, and the next lessons in this module are about making that decision explicitly rather than by accident.

## Where that leaves things

```console runnable
$ git -C yard.git branch -v
  cooling 87dce55 Note the cooling rack
* main    ba60a07 Merge remote-tracking branch 'origin/main'

$ git -C night status -sb
## main...origin/main

$ git -C yard log --oneline -1
e709e20 Note the gate hour
```

The bare repository has both branches and the merged `main`. The night clone is where it was: it has not fetched since its own push, so it has no idea any of this happened — and that is the normal state of a distributed system between fetches.

The original `yard` repository is still sitting on the first commit of all, with no remote and no idea the others exist. It was the source of the clone and nothing has pushed to it since.

## What to remember

A remote is a name and a URL for another copy of the repository. `git remote -v` lists them.

A bare repository has no working directory; `git clone --bare` makes one, and it is what a server keeps.

Cloning over `file://` makes Git use a real transport instead of hardlinking object files, which is what you want in a lab.

`origin/main` is a remote-tracking ref: your record of where the server's `main` was at your last fetch. Only a fetch updates it.

`git fetch` is always safe: it moves remote-tracking refs and touches nothing else. `git log main..origin/main` then shows exactly what came in.

`git pull` is a fetch plus an integration. `--ff-only` restricts that integration to a fast-forward and refuses anything else.

`git push` with no arguments pushes the current branch to its upstream, and a new branch has none until `git push -u origin <branch>` gives it one.

When both sides have moved, `git status -sb` says `[ahead 1, behind 1]`, and you choose: merge or rebase. Nothing is lost either way, and nothing is decided for you.

The branch-level mechanics of that choice are [[branches-and-merging]], and what the server is actually running when the URL is not a path on your own disk is [[hosting-and-transports]].

```quiz
id: remotes-tracking-ref
question: "Your colleague pushed to main an hour ago. You have run no Git commands since. What does git log --oneline -1 origin/main show?"
options:
  - text: "The commit the server had at your last fetch: remote-tracking refs change only when you fetch"
    correct: true
  - "Their new commit, since origin/main always reflects the server"
  - "Your own latest commit on main"
  - "An error, because origin/main is out of date"
explain: "Git does not contact a remote on its own. origin/main is a local ref holding what the server said last time you asked."
```

```quiz
id: remotes-fetch-safety
question: "What can git fetch change in your repository?"
options:
  - text: "Remote-tracking refs and the object store: not your branches, your index or your files"
    correct: true
  - "Your current branch, which it fast-forwards when it can"
  - "Your working directory, which it updates to match the server"
  - "Nothing at all until you also pull"
explain: "That is why fetching first and looking at main..origin/main is always safe, whatever state your working directory is in."
```

```quiz
id: remotes-ff-only
question: "You run git pull --ff-only and get fatal: Not possible to fast-forward, aborting. What happened?"
options:
  - text: "The fetch succeeded and both sides have commits the other does not, so your branch cannot simply move forward"
    correct: true
  - "The server refused the connection"
  - "Your working directory has uncommitted changes"
  - "The branch has no upstream configured"
explain: "The fetch part still ran, so origin/main is up to date. Settle it with a merge or a rebase, having seen that you are being asked to choose."
```

```quiz
id: remotes-push-u
question: "git push on a branch you just created fails with The current branch cooling has no upstream branch. Why is that the default?"
options:
  - text: "So that a local branch never reaches the server by accident; git push -u origin cooling publishes it and records the pairing"
    correct: true
  - "Because new branches must be created on the server first"
  - "Because the branch has no commits yet"
  - "Because origin is read-only until you set push.default"
explain: "The upstream is what argument-free push and pull use. Setting push.autoSetupRemote makes the first push do it for you."
```

```task
id: remotes-share-the-repository
title: Turn one repository into a shared one
goal: |
  `~/lab/remotes-and-collaboration/first-share/yard` is a repository on one person's machine, with three commits and no remotes.

  Make the shared copy beside it: a bare repository called `yard.git`, in `~/lab/remotes-and-collaboration/first-share`, cloned from `yard`.

  Then clone that shared copy back as `day`, in the same folder, over a `file://` URL rather than a plain path, so the clone uses a real transport.
hints:
  - 'git clone --bare <source> <target> makes a repository with no working directory.'
  - 'The file:// URL is the absolute path with file:// in front of it.'
  - 'Do not touch the original yard repository; it stays as it is.'
setup: |
  REMOTES_DIR=/home/learner/lab/remotes-and-collaboration/first-share
  REMOTES_SHAPE=solo
  @include shared/remotes-start.sh
checks:
  - name: yard.git is a bare copy with the history in it
    run: cd /home/learner/lab/remotes-and-collaboration/first-share/yard.git && git rev-parse --is-bare-repository && git log --oneline -1
    expect: |
      true
      e709e20 Note the gate hour
  - name: day is a clone of it over file://
    run: cd /home/learner/lab/remotes-and-collaboration/first-share/day && git remote -v && git log --oneline | wc -l
    expect: |
      origin	file:///home/learner/lab/remotes-and-collaboration/first-share/yard.git (fetch)
      origin	file:///home/learner/lab/remotes-and-collaboration/first-share/yard.git (push)
      3
solution: |
  cd /home/learner/lab/remotes-and-collaboration/first-share
  git clone --bare yard yard.git
  git -C yard.git config --get core.bare
  git clone file:///home/learner/lab/remotes-and-collaboration/first-share/yard.git day
  git -C day remote -v
```

```task
id: remotes-catch-up
title: Take what the other clone pushed
goal: |
  In `~/lab/remotes-and-collaboration/catching-up` the `night` clone has pushed a commit. The `day` clone has not been told anything about it yet and has no commits of its own.

  In `day`, look at what is waiting before you take it, then bring it in so that `main` simply moves forward. Do not create a merge commit.
hints:
  - 'git fetch updates origin/main and nothing else.'
  - 'git log --oneline main..origin/main lists what is on the other side and not yours.'
  - 'A pull that is only allowed to fast-forward says so on the command line.'
checks:
  - name: main is on the new commit and agrees with the upstream
    run: cd /home/learner/lab/remotes-and-collaboration/catching-up/day && git log --oneline -1 && git status -sb
    expect: |
      b65b8e9 Add the delivery window
      ## main...origin/main
  - name: It moved forward, with no merge commit
    run: cd /home/learner/lab/remotes-and-collaboration/catching-up/day && git log --oneline | wc -l && cat deliveries.md
    expect: |
      4
      Deliveries before seven.
setup: |
  REMOTES_DIR=/home/learner/lab/remotes-and-collaboration/catching-up
  REMOTES_SHAPE=behind
  @include shared/remotes-start.sh
solution: |
  cd /home/learner/lab/remotes-and-collaboration/catching-up/day
  git fetch
  git status -sb
  git log --oneline main..origin/main
  git pull --ff-only
  git log --oneline -1
```

```task
id: remotes-publish-a-branch
title: Publish a branch and set its upstream
goal: |
  In `~/lab/remotes-and-collaboration/publishing/day`, start a branch called `cooling` from `main` and commit a new file `cooling.md` holding the single line `Cooling rack: by the back door`, with the message `Note the cooling rack`.

  Publish the branch to the shared repository and set its upstream in the same step, so that `git push` with no arguments would work on it afterwards. Leave `main` alone.
hints:
  - 'git switch -c makes the branch and moves to it.'
  - 'A new branch has no upstream, so a bare git push refuses and tells you what to type.'
  - 'git rev-parse --abbrev-ref cooling@{upstream} is how you check the pairing.'
setup: |
  REMOTES_DIR=/home/learner/lab/remotes-and-collaboration/publishing
  REMOTES_SHAPE=shared
  @include shared/remotes-start.sh
checks:
  - name: The branch tracks origin/cooling and the file is on the server
    run: "cd /home/learner/lab/remotes-and-collaboration/publishing/day && git rev-parse --abbrev-ref cooling@{upstream} && git -C ../yard.git show cooling:cooling.md"
    expect: |
      origin/cooling
      Cooling rack: by the back door
  - name: The server has the commit, and main is untouched
    run: cd /home/learner/lab/remotes-and-collaboration/publishing/yard.git && git log --format=%s -1 cooling && git log --format=%s -1 main
    expect: |
      Note the cooling rack
      Note the gate hour
solution: |
  cd /home/learner/lab/remotes-and-collaboration/publishing/day
  git switch -c cooling
  printf 'Cooling rack: by the back door\n' > cooling.md
  git add cooling.md
  git commit -m 'Note the cooling rack'
  git push -u origin cooling
  git branch -vv
```

```task
id: remotes-settle-the-divergence
title: Settle a divergence with a merge
goal: |
  In `~/lab/remotes-and-collaboration/both-moved` the shared repository has a commit the `day` clone has not seen, and `day` has a commit of its own that has not been pushed. A fast-forward is not possible in either direction.

  In `day`, bring the two together with a merge — not a rebase — and publish the result, so that the shared repository's `main` holds both commits and `day` reports that it agrees with its upstream.
hints:
  - 'git status -sb tells you how far ahead and behind you are.'
  - 'git merge origin/main merges what the fetch brought in.'
  - 'A merge adds a commit, so the history gets one longer than the two sides put together.'
setup: |
  REMOTES_DIR=/home/learner/lab/remotes-and-collaboration/both-moved
  REMOTES_SHAPE=diverged
  @include shared/remotes-start.sh
checks:
  - name: day has both commits and a merge, and agrees with the upstream
    run: cd /home/learner/lab/remotes-and-collaboration/both-moved/day && git log --oneline | wc -l && git status -sb
    expect: |
      6
      ## main...origin/main
  - name: The shared repository has the merged history
    run: cd /home/learner/lab/remotes-and-collaboration/both-moved/yard.git && git show main:deliveries.md && git show main:cooling.md && git log --oneline main | wc -l
    expect: |
      Deliveries before seven.
      Cooling rack: by the back door
      6
solution: |
  cd /home/learner/lab/remotes-and-collaboration/both-moved/day
  git fetch
  git status -sb
  git merge --no-edit origin/main
  git log --oneline --graph -4
  git push
  git status -sb
```
