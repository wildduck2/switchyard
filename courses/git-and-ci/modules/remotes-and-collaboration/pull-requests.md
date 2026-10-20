---
id: pull-requests
title: Pull requests and code review
summary: "A pull request is a topic branch plus a conversation. This lesson runs the whole cycle against a bare repository with no hosting service in it: push the branch, read it the way a reviewer does with git diff main...topic, record the review in the repository itself, push an update, and merge with --no-ff."
minutes: 55
objectives:
  - "Push a topic branch and describe what a hosting service adds on top of that"
  - "List a proposal's commits with git log main..origin/topic and its changes with git diff main...origin/topic"
  - "Explain why the three-dot diff is the right one when main has moved, and what the two-dot diff shows instead"
  - "Find the merge base a three-dot diff is taken from"
  - "Record a review inside the repository on an orphan branch and read it with git show <ref>:<path>"
  - "Update a topic branch after review and re-read the proposal"
  - "Integrate a reviewed branch with git merge --no-ff and publish the result"
sources:
  - title: "git-diff, comparing branches"
    url: https://git-scm.com/docs/git-diff#Documentation/git-diff.txt-emgitdiffemltoptionsgtltcommitgtltcommitgt
  - title: "Pro Git, Contributing to a Project"
    url: https://git-scm.com/book/en/v2/Distributed-Git-Contributing-to-a-Project
  - title: "git-merge, the --no-ff option"
    url: https://git-scm.com/docs/git-merge#Documentation/git-merge.txt---no-ff
resources:
  - title: "git-merge-base"
    url: https://git-scm.com/docs/git-merge-base
    kind: reference
    note: "The commit a three-dot diff is measured from, and the options for finding it in harder cases."
  - title: "git-switch, the --orphan option"
    url: https://git-scm.com/docs/git-switch#Documentation/git-switch.txt---orphan
    kind: reference
    note: "Starting a branch with no history, which is what a branch of review notes wants to be."
---

## What a pull request is made of

Strip the web page away and a pull request is two things: a branch you pushed, and a conversation about it. Git provides the first. The second is the hosting service's, and so are the buttons, the status checks and the merge queue.

That split is worth seeing once with nothing but Git, because everything a reviewer actually looks at is a Git command, and those commands work the same whether the branch came from a colleague's clone or from a web page.

```console runnable
$ git log --oneline
e709e20 Note the gate hour
aeb0449 Add the oven list
2f5f3fb Start the yard book

$ git branch -vv
* main e709e20 [origin/main] Note the gate hour

$ ls
oven.md
yard.md
```

One clone, `main` up to date, three commits.

## Pushing the proposal

```console runnable
$ git switch -c specials
Switched to a new branch 'specials'

$ printf 'Monday: rye\nTuesday: sourdough\n' > specials.md

$ git add specials.md

$ git commit -m "Start the specials board"
[specials 5aa2ea7] Start the specials board
 1 file changed, 2 insertions(+)
 create mode 100644 specials.md

$ printf 'Monday: rye\nTuesday: sourdough\nWednesday: olive\n' > specials.md

$ git commit -a -m "Add Wednesday to the specials"
[specials adaa5bd] Add Wednesday to the specials
 1 file changed, 1 insertion(+)

$ git push -u origin specials
To file:///home/learner/lab/remotes-and-collaboration/proposal/yard.git
 * [new branch]      specials -> specials
branch 'specials' set up to track 'origin/specials'.
```

Two commits on a branch named for what it does, then `git push -u origin specials`. That is the whole of the Git side of opening a pull request. On a hosting service the next step is a form; here there is nothing else to do.

## Main does not stand still

```console runnable
$ git fetch
From file:///home/learner/lab/remotes-and-collaboration/proposal/yard
 * [new branch]      specials   -> origin/specials

$ git branch -a
* main
  remotes/origin/HEAD -> origin/main
  remotes/origin/main
  remotes/origin/specials

$ printf 'Deliveries before seven.\n' > deliveries.md

$ git add deliveries.md

$ git commit -m "Add the delivery window"
[main eb761eb] Add the delivery window
 1 file changed, 1 insertion(+)
 create mode 100644 deliveries.md

$ git push
To file:///home/learner/lab/remotes-and-collaboration/proposal/yard.git
   e709e20..eb761eb  main -> main
```

The reviewer fetches and sees the new branch as `origin/specials` — remote-tracking refs are created for every branch the server has, not only the one you are on.

Then they commit something of their own to `main` and push it. This is the ordinary case, not an awkward one: between opening a proposal and reviewing it, the branch it was cut from usually moves.

## Reading the proposal

```console runnable
$ git log --oneline origin/specials
adaa5bd Add Wednesday to the specials
5aa2ea7 Start the specials board
e709e20 Note the gate hour
aeb0449 Add the oven list
2f5f3fb Start the yard book

$ git log --oneline main..origin/specials
adaa5bd Add Wednesday to the specials
5aa2ea7 Start the specials board

$ git log --oneline origin/specials..main
eb761eb Add the delivery window
```

`git log --oneline origin/specials` lists the branch's whole history, which is mostly history it shares with `main`.

`git log --oneline main..origin/specials` is the useful one: the commits on the branch and not on `main`. Those two are the proposal.

The reverse range, `origin/specials..main`, shows what `main` has gained since: the delivery window commit. The branch does not have it, and nothing is wrong with that.

## The diff a review should show

```console runnable
$ git merge-base main origin/specials
e709e20dbeb50d520057bed8fe01bc6bf329bdbd

$ git diff --stat main origin/specials
 deliveries.md | 1 -
 specials.md   | 3 +++
 2 files changed, 3 insertions(+), 1 deletion(-)

$ git diff --stat main...origin/specials
 specials.md | 3 +++
 1 file changed, 3 insertions(+)
```

Here is the thing to take from this lesson. `git merge-base main origin/specials` is the commit the branch forked from.

`git diff --stat main origin/specials` compares the two tips. It claims the branch *deletes* `deliveries.md`, which is not something anybody on the branch did. The branch simply forked before that file existed, and a two-dot diff cannot tell the difference between work the branch undid and work the branch never saw.

`git diff --stat main...origin/specials` compares the merge base with the branch tip. Three dots in `git diff` means exactly that, and it answers the question a reviewer is asking: what does this branch change? One file, three lines added.

This is what a hosting service shows you on the Files changed tab, and it is why that tab stays sensible while the base branch moves underneath it.

```console runnable
$ git diff main...origin/specials
diff --git a/specials.md b/specials.md
new file mode 100644
index 0000000..4fdce8e
--- /dev/null
+++ b/specials.md
@@ -0,0 +1,3 @@
+Monday: rye
+Tuesday: sourdough
+Wednesday: olive
```

With the range right, the patch is small enough to read.

## Writing the review down

A review has to live somewhere. Without a hosting service, the repository itself is a reasonable place: a branch with no code on it, holding review notes as files.

```console runnable
$ git switch --orphan reviews
Switched to a new branch 'reviews'

$ ls

$ git status --short

$ mkdir reviews

$ printf 'Review of specials\n\n- Thursday is missing from the board.\n- Everything else reads well.\n' > reviews/specials.md

$ git add reviews/specials.md

$ git commit -m "Review the specials branch"
[reviews (root-commit) a262500] Review the specials branch
 1 file changed, 4 insertions(+)
 create mode 100644 reviews/specials.md

$ git push -u origin reviews
To file:///home/learner/lab/remotes-and-collaboration/proposal/yard.git
 * [new branch]      reviews -> reviews
branch 'reviews' set up to track 'origin/reviews'.

$ git switch main
Switched to branch 'main'
Your branch is up to date with 'origin/main'.
```

`git switch --orphan reviews` starts a branch with no parent and no files — the working directory is emptied, which `ls` and `git status --short` both confirm. The first commit on it is a root commit, as `(root-commit)` in the output says, so these notes share no history with the code and will never turn up in a merge of it.

Then it is pushed like any other branch. Review comments in a repository are an old practice and a limited one — they have no threading, no line anchors and no notifications — but they are versioned, they clone with the project, and nobody can lose them.

## The author responds

```console runnable
$ git fetch
From file:///home/learner/lab/remotes-and-collaboration/proposal/yard
   e709e20..eb761eb  main       -> origin/main
 * [new branch]      reviews    -> origin/reviews

$ git branch -a
  main
* specials
  remotes/origin/HEAD -> origin/main
  remotes/origin/main
  remotes/origin/reviews
  remotes/origin/specials

$ git show origin/reviews:reviews/specials.md
Review of specials

- Thursday is missing from the board.
- Everything else reads well.
```

The author fetches, sees `origin/reviews` appear, and reads the file with `git show origin/reviews:reviews/specials.md`. That syntax — a ref, a colon, a path — reads a file out of a commit without checking anything out, and it works on any ref, including a remote-tracking one.

```console runnable
$ git switch specials
Already on 'specials'
Your branch is up to date with 'origin/specials'.

$ printf 'Monday: rye\nTuesday: sourdough\nWednesday: olive\nThursday: seeded\n' > specials.md

$ git commit -a -m "Add Thursday to the specials"
[specials 736f9ff] Add Thursday to the specials
 1 file changed, 1 insertion(+)

$ git push
To file:///home/learner/lab/remotes-and-collaboration/proposal/yard.git
   adaa5bd..736f9ff  specials -> specials
```

The requested change is an ordinary commit on the topic branch, pushed with a plain `git push`, because the branch already has an upstream. The push is a fast-forward: `adaa5bd..736f9ff`.

Adding a commit is the simplest way to answer a review and the easiest to re-read, because the reviewer can look at just the new commit. Rewriting the branch instead — amending, squashing, force-pushing — is the subject of a later lesson in this module, along with what it costs the reviewer.

## Re-reading after the update

```console runnable
$ git fetch
From file:///home/learner/lab/remotes-and-collaboration/proposal/yard
   adaa5bd..736f9ff  specials   -> origin/specials

$ git log --oneline main..origin/specials
736f9ff Add Thursday to the specials
adaa5bd Add Wednesday to the specials
5aa2ea7 Start the specials board

$ git diff --stat main...origin/specials
 specials.md | 4 ++++
 1 file changed, 4 insertions(+)

$ git diff main...origin/specials -- specials.md | tail -6
+++ b/specials.md
@@ -0,0 +1,4 @@
+Monday: rye
+Tuesday: sourdough
+Wednesday: olive
+Thursday: seeded
```

The fetch moves `origin/specials` forward, the commit range now lists three commits, and the three-dot diff shows four lines added instead of three. Nothing about how you read the proposal changed; the proposal did.

## Merging it

```console runnable
$ git switch main
Already on 'main'
Your branch is up to date with 'origin/main'.

$ git merge --no-ff --no-edit origin/specials
Merge made by the 'ort' strategy.
 specials.md | 4 ++++
 1 file changed, 4 insertions(+)
 create mode 100644 specials.md

$ git log --oneline --graph -5
*   e2ec886 Merge remote-tracking branch 'origin/specials'
|\  
| * 736f9ff Add Thursday to the specials
| * adaa5bd Add Wednesday to the specials
| * 5aa2ea7 Start the specials board
* | eb761eb Add the delivery window
|/  

$ git push
To file:///home/learner/lab/remotes-and-collaboration/proposal/yard.git
   eb761eb..e2ec886  main -> main
```

`git merge --no-ff origin/specials` is the integration. `--no-ff` forces a merge commit even where a fast-forward would have been possible, which keeps the proposal visible as a group of commits with a merge that names it — this is what a hosting service's Create a merge commit button does.

A fast-forward would have been impossible here anyway, since `main` has the delivery window commit. `--no-ff` matters on the days when the base has not moved, and asking for it every time is what makes the history consistent.

The push that follows moves `main` on the server.

## Where that leaves things

```console runnable
$ git -C yard.git branch -v
* main     e2ec886 Merge remote-tracking branch 'origin/specials'
  reviews  a262500 Review the specials branch
  specials 736f9ff Add Thursday to the specials

$ git -C day status -sb
## specials...origin/specials

$ git -C night log --oneline -1
e2ec886 Merge remote-tracking branch 'origin/specials'
```

The server has the merged `main`, the `reviews` branch and `specials`, which is now merged and could be deleted. Deleting a branch on the server has its own command and its own lesson later in this module.

The author's clone is still on `specials` and still agrees with its upstream. Nobody told it the branch was merged, which is exactly the kind of thing a hosting service is for.

## What to remember

A pull request is a pushed topic branch plus a conversation. Git gives you the branch; the rest is the hosting service.

`git log main..origin/topic` lists the commits being proposed.

`git diff main...origin/topic` is the review diff: it compares the merge base with the branch tip, so work that landed on `main` after the fork does not appear as something the branch undid.

`git diff main origin/topic`, with two dots, compares the tips and will mislead you whenever `main` has moved.

`git merge-base main origin/topic` names the commit the three-dot form measures from.

`git show <ref>:<path>` reads a file out of any commit or remote-tracking ref without checking it out.

`git switch --orphan <name>` starts a branch with no history and an empty working directory, which suits notes that should not mix with code.

`git merge --no-ff` keeps the proposal visible as a merge even when a fast-forward was possible.

The hosting services that add review threads, checks and buttons on top of all this are [[hosted-project-workflows]], the older way of proposing a change is [[email-and-patches]], and the commands for reading a diff closely are [[inspecting-history]].

```quiz
id: pr-three-dot
question: "A branch forked from main before a colleague added deliveries.md. What does git diff --stat main origin/topic show for that file?"
options:
  - text: "A deletion, because the two-dot form compares the tips and the branch's tip has no such file"
    correct: true
  - "Nothing, because the branch never touched it"
  - "An addition, because main has it"
  - "A conflict marker"
explain: "Use three dots. git diff main...origin/topic compares the merge base with the branch tip and shows only what the branch did."
```

```quiz
id: pr-ranges
question: "Which command lists the commits a pull request is proposing?"
options:
  - text: "git log main..origin/topic"
    correct: true
  - "git log origin/topic..main"
  - "git log main...origin/topic --oneline"
  - "git log origin/topic"
explain: "Two dots in a revision range mean reachable from the right and not the left. The reverse range shows what main gained since the fork, and the plain log shows the shared history too."
```

```quiz
id: pr-show-path
question: "You want to read reviews/specials.md from a branch you have fetched but do not want to check out. What reads it?"
options:
  - text: "git show origin/reviews:reviews/specials.md"
    correct: true
  - "git cat origin/reviews reviews/specials.md"
  - "git checkout origin/reviews -- reviews/specials.md, which is the only way"
  - "You have to check the branch out first"
explain: "A ref, a colon and a path names a file inside a commit. The checkout form works too, but it writes the file into your working directory."
```

```quiz
id: pr-no-ff
question: "Why ask for git merge --no-ff when integrating a reviewed branch?"
options:
  - text: "So the proposal stays visible as a group of commits under one merge, even on days when a fast-forward was possible"
    correct: true
  - "Because a fast-forward would lose the branch's commits"
  - "Because --no-ff is required whenever the base has moved"
  - "Because it runs the review checks again"
explain: "A fast-forward keeps every commit, but it leaves no record that they arrived together. When the base has moved, a merge commit is made whether you ask or not."
```

```task
id: review-propose-the-branch
title: Open the proposal
goal: |
  In `~/lab/remotes-and-collaboration/proposing/day`, start a branch called `specials` from `main` and commit a new file `specials.md` with exactly these two lines:

  `Monday: rye` and `Tuesday: sourdough`

  Use the commit message `Start the specials board`. Then publish the branch so the shared repository has it and the local branch tracks `origin/specials`. Leave `main` alone.
hints:
  - 'git switch -c specials makes the branch and moves to it.'
  - 'A new branch has no upstream until a push gives it one.'
  - 'Nothing should be committed on main.'
setup: |
  REVIEW_DIR=/home/learner/lab/remotes-and-collaboration/proposing
  REVIEW_SHAPE=base
  @include shared/review-start.sh
checks:
  - name: The branch is published and tracked, with the file on the server
    run: "cd /home/learner/lab/remotes-and-collaboration/proposing/day && git rev-parse --abbrev-ref specials@{upstream} && git -C ../yard.git show specials:specials.md"
    expect: |
      origin/specials
      Monday: rye
      Tuesday: sourdough
  - name: It is one commit, and main did not move
    run: cd /home/learner/lab/remotes-and-collaboration/proposing/yard.git && git log --format=%s -1 main && git log --oneline main..specials | wc -l
    expect: |
      Note the gate hour
      1
solution: |
  cd /home/learner/lab/remotes-and-collaboration/proposing/day
  git switch -c specials
  printf 'Monday: rye\nTuesday: sourdough\n' > specials.md
  git add specials.md
  git commit -m 'Start the specials board'
  git push -u origin specials
  git branch -vv
```

```task
id: review-say-what-it-adds
title: Take the review diff, not the tip diff
goal: |
  In `~/lab/remotes-and-collaboration/proposed-work` a `specials` branch has been pushed, and `main` has moved on since the branch forked.

  Working in the `night` clone, write two files into `~/lab/remotes-and-collaboration/proposed-work`:

  `added.txt`, holding the names of the files the branch changes relative to where it forked from `main`, one per line — the list a pull request would show — and `base.txt`, holding the full id of the commit that comparison is measured from.

  Take both from Git rather than typing them out.
hints:
  - 'A diff between two tips is not the same as a diff from the fork point.'
  - 'git diff --name-only takes the same revision arguments as git diff.'
  - 'git merge-base prints the fork point as a full id.'
setup: |
  REVIEW_DIR=/home/learner/lab/remotes-and-collaboration/proposed-work
  REVIEW_SHAPE=proposed
  @include shared/review-start.sh
checks:
  - name: added.txt lists only what the branch changes
    run: cd /home/learner/lab/remotes-and-collaboration/proposed-work && cat added.txt
    expect: |
      specials.md
  - name: base.txt holds the fork point
    run: cd /home/learner/lab/remotes-and-collaboration/proposed-work && cat base.txt
    expect: |
      e709e20dbeb50d520057bed8fe01bc6bf329bdbd
solution: |
  cd /home/learner/lab/remotes-and-collaboration/proposed-work/night
  git diff --stat main origin/specials
  git diff --stat main...origin/specials
  git diff --name-only main...origin/specials > ../added.txt
  git merge-base main origin/specials > ../base.txt
  cat ../added.txt ../base.txt
```

```task
id: review-record-the-review
title: Record the review in the repository
goal: |
  In `~/lab/remotes-and-collaboration/recording/night`, write the review down where the author can fetch it.

  Start a branch called `reviews` with no history and no files from `main`, and commit one file, `reviews/specials.md`, holding exactly these three lines:

  `Review of specials`, then `- Thursday is missing from the board.`, then `- Everything else reads well.`

  Use the commit message `Review the specials branch`, and push the branch with its upstream set. Nothing else may be on that branch.
hints:
  - 'git switch --orphan starts a branch with no parent and empties the working directory.'
  - 'The first commit on it is a root commit.'
  - 'git ls-tree -r --name-only <branch> lists everything a branch holds.'
setup: |
  REVIEW_DIR=/home/learner/lab/remotes-and-collaboration/recording
  REVIEW_SHAPE=proposed
  @include shared/review-start.sh
checks:
  - name: The branch is published, tracked, and holds the review
    run: "cd /home/learner/lab/remotes-and-collaboration/recording/night && git rev-parse --abbrev-ref reviews@{upstream} && git -C ../yard.git show reviews:reviews/specials.md"
    expect: |
      origin/reviews
      Review of specials
      - Thursday is missing from the board.
      - Everything else reads well.
  - name: It carries nothing else and starts from nothing
    run: cd /home/learner/lab/remotes-and-collaboration/recording/yard.git && git ls-tree -r --name-only reviews && git log --oneline reviews | wc -l
    expect: |
      reviews/specials.md
      1
solution: |
  cd /home/learner/lab/remotes-and-collaboration/recording/night
  git switch --orphan reviews
  mkdir reviews
  printf 'Review of specials\n- Thursday is missing from the board.\n- Everything else reads well.\n' > reviews/specials.md
  git add reviews/specials.md
  git commit -m 'Review the specials branch'
  git push -u origin reviews
  git switch main
```

```task
id: review-update-after-review
title: Answer the review and push the update
goal: |
  In `~/lab/remotes-and-collaboration/after-review` the reviewer has pushed a `reviews` branch holding their notes on the `specials` branch.

  In the `day` clone, read the review, make the change it asks for as a new commit on `specials` — one more line at the end of `specials.md`, reading `Thursday: seeded` — with the message `Add Thursday to the specials`, and push it.

  Do not rewrite the two commits that are already there, and do not touch `main`.
hints:
  - 'git show origin/reviews:reviews/specials.md reads the notes without checking anything out.'
  - 'You may need to fetch before that ref exists in your clone.'
  - 'A plain git push is enough once the branch has an upstream.'
setup: |
  REVIEW_DIR=/home/learner/lab/remotes-and-collaboration/after-review
  REVIEW_SHAPE=reviewed
  @include shared/review-start.sh
checks:
  - name: The server has the four-line board
    run: cd /home/learner/lab/remotes-and-collaboration/after-review/yard.git && git show specials:specials.md
    expect: |
      Monday: rye
      Tuesday: sourdough
      Wednesday: olive
      Thursday: seeded
  - name: It is a new commit on top, and it is pushed
    run: cd /home/learner/lab/remotes-and-collaboration/after-review/day && git log --format=%s -1 specials && git log --oneline main..specials | wc -l && git rev-parse specials origin/specials | uniq | wc -l
    expect: |
      Add Thursday to the specials
      3
      1
solution: |
  cd /home/learner/lab/remotes-and-collaboration/after-review/day
  git fetch
  git show origin/reviews:reviews/specials.md
  git switch specials
  printf 'Monday: rye\nTuesday: sourdough\nWednesday: olive\nThursday: seeded\n' > specials.md
  git commit -a -m 'Add Thursday to the specials'
  git push
```
