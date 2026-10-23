---
id: requesting-and-integrating-pulls
title: "Requesting and integrating pulls"
summary: "A pull request, before it was a button, was a piece of mail: here is where my branch is, here is what is in it, please fetch it. git request-pull writes that mail. This lesson writes one for a branch published to a second repository, reads it as the maintainer, finds the one commit that had already been applied by hand with git cherry and git patch-id, has the contributor rebase it away, and merges the result from a tag."
minutes: 70
objectives:
  - "Write a pull request with git request-pull, and read the warning when the branch is not published"
  - "Read the message: the base commit, the location, the end commit, the description, the shortlog and the diffstat"
  - "Attach the whole diff with git request-pull -p"
  - "Fetch a contributor's branch as a maintainer and list what is new in it"
  - "Find commits already applied upstream with git cherry, and see why with git patch-id"
  - "Drop a duplicate by rebasing, and republish with --force-with-lease"
  - "Ask for a tag rather than a branch, and merge the tag with --no-ff"
sources:
  - title: "git-request-pull(1)"
    url: https://git-scm.com/docs/git-request-pull
  - title: "git-cherry(1)"
    url: https://git-scm.com/docs/git-cherry
  - title: "git-patch-id(1)"
    url: https://git-scm.com/docs/git-patch-id
resources:
  - title: "Pro Git, Distributed Workflows"
    url: https://git-scm.com/book/en/v2/Distributed-Git-Distributed-Workflows
    kind: book
    note: "Where the dictator-and-lieutenants arrangement this lesson is a small copy of is described."
  - title: "git-merge(1), merging a tag"
    url: https://git-scm.com/docs/git-merge
    kind: reference
    note: "Why merging a tag writes the tag message into the merge commit."
  - title: "Linux kernel, submitting patches"
    url: https://docs.kernel.org/process/submitting-patches.html
    kind: docs
    note: "A project that still works this way, and says what it expects in a pull request."
---

## Four repositories and a favour to ask

The last four lessons moved patches as mail. There is an older and shorter way to hand a series over, and it is the one the word "pull request" was coined for: put the branch somewhere the maintainer can reach, and send them a note saying where it is and what is in it. `git request-pull` writes the note.

That takes two repositories the contributor can write to — the project's, which they can only read, and a published one of their own — so this lab has four.

```console runnable
$ pwd
/home/learner/lab/email-and-patches/pulls/work

$ ls -1 ..
fork.git
maintainer
work
yard.git

$ git remote -v
origin	/home/learner/lab/email-and-patches/pulls/fork.git (fetch)
origin	/home/learner/lab/email-and-patches/pulls/fork.git (push)
yard	/home/learner/lab/email-and-patches/pulls/yard.git (fetch)
yard	/home/learner/lab/email-and-patches/pulls/yard.git (push)

$ git log --oneline --no-decorate --graph --all
* 4eb7d75 Open the yard earlier
* 85dd60f Add the cheese stall
* c8a8300 Add the stall list
* b1bdc8f Note the steam time
* 567c5fa Start the yard book

$ git -C ../maintainer log --oneline --no-decorate -3
173fa5b Write the two stalls down before I forget them
b1bdc8f Note the steam time
567c5fa Start the yard book
```

`yard.git` is the project. The maintainer pushes to it and everybody else clones from it. `fork.git` is the contributor's own published repository, a clone of `yard.git`, and the only place the contributor can push. `work` is the contributor's working clone, whose `origin` is `fork.git` and which also has `yard.git` as a remote called `yard`. `maintainer` is the maintainer's clone of the project.

`work` has three commits on a branch called `series`, none of them published yet. The maintainer, meanwhile, has not been idle: there is a commit on their `main` called `Write the two stalls down before I forget them`. Remember it. It is the whole second half of this lesson.

## The message you cannot send yet

```console runnable
$ git request-pull origin/main ../fork.git series
warn: No match for commit 4eb7d752f802cb81461b2a019e98c57e4f786bec found at ../fork.git
warn: Are you sure you pushed 'series' there?
The following changes since commit b1bdc8f61f8b25583d4c2d7f5dd0fa95d4e2fe86:

  Note the steam time (2026-09-19 07:00:00 +0000)

are available in the Git repository at:

  ../fork.git series

for you to fetch changes up to 4eb7d752f802cb81461b2a019e98c57e4f786bec:

  Open the yard earlier (2026-09-23 07:00:00 +0000)

----------------------------------------------------------------
(from the branch description for series local branch)

Lay out the market stalls

The cheese stall needs a corner, and the opening time moves with it.
----------------------------------------------------------------
Day Baker (2):
      Add the stall list
      Open the yard earlier

Night Baker (1):
      Add the cheese stall

 stalls.md | 3 +++
 yard.md   | 2 +-
 2 files changed, 4 insertions(+), 1 deletion(-)
 create mode 100644 stalls.md
```

`git request-pull` takes a start commit, a location, and optionally the end of the range. The start is what the maintainer already has — `origin/main` here — and everything after it is what is being offered.

Git wrote the message, but it put two warnings above it first. It went to `../fork.git` to look for the commit at the end of the range, did not find it, and said so. That check is the useful half of the command: the commonest mistake in this workflow is sending a perfectly good message pointing at a branch that was never pushed, and git looks before you send.

## Publishing the branch, then asking

```console runnable
$ git push origin series
To /home/learner/lab/email-and-patches/pulls/fork.git
 * [new branch]      series -> series

$ git request-pull origin/main ../fork.git series
The following changes since commit b1bdc8f61f8b25583d4c2d7f5dd0fa95d4e2fe86:

  Note the steam time (2026-09-19 07:00:00 +0000)

are available in the Git repository at:

  ../fork.git series

for you to fetch changes up to 4eb7d752f802cb81461b2a019e98c57e4f786bec:

  Open the yard earlier (2026-09-23 07:00:00 +0000)

----------------------------------------------------------------
(from the branch description for series local branch)

Lay out the market stalls

The cheese stall needs a corner, and the opening time moves with it.
----------------------------------------------------------------
Day Baker (2):
      Add the stall list
      Open the yard earlier

Night Baker (1):
      Add the cheese stall

 stalls.md | 3 +++
 yard.md   | 2 +-
 2 files changed, 4 insertions(+), 1 deletion(-)
 create mode 100644 stalls.md
```

No warnings this time, and the message is the whole of what you send. It has five parts:

The **base**: `The following changes since commit b1bdc8f...`, with the subject and date of that commit. This is the commit the maintainer must already have for the range to make sense.

The **location**: `are available in the Git repository at:` followed by the repository and the ref. In real use this is a URL that the maintainer can `git fetch` from — `https://...` or `git://...` — and the whole message is useless if it is not reachable. A path is fine here because both repositories are on this machine.

The **end**: `for you to fetch changes up to 4eb7d75...`, again with a subject and a date, so the maintainer can tell whether what they fetch is what you described.

The **description**: the block between the two rules of dashes. It comes from `branch.series.description`, the branch description the last two lessons used for cover letters, and git labels it so the maintainer knows where it came from. Without a branch description there is no block, and the message is thinner for it.

The **shortlog and diffstat**: who wrote what, and how much changed. Night Baker appears here as the author of one commit, which is how a maintainer sees that the branch is not all one person's work.

## With the patch attached

```console runnable
$ git request-pull -p origin/main ../fork.git series | sed -n "26,45p"

 stalls.md | 3 +++
 yard.md   | 2 +-
 2 files changed, 4 insertions(+), 1 deletion(-)
 create mode 100644 stalls.md

diff --git a/stalls.md b/stalls.md
new file mode 100644
index 0000000..680dcea
--- /dev/null
+++ b/stalls.md
@@ -0,0 +1,3 @@
+Stall 1: bread
+Stall 2: jam
+Stall 3: cheese
diff --git a/yard.md b/yard.md
index 06e5293..7d62536 100644
--- a/yard.md
+++ b/yard.md
@@ -1,3 +1,3 @@
```

`-p` appends the whole diff of the range to the message. Small series are easier to review in the mail than in a fetch; large ones are not, and the plain form is the normal one. Either way the diff is a courtesy — the authority is the branch at the location, not the text in the mail.

## The maintainer fetches

The maintainer does not apply anything from the message. They add the contributor's repository as a remote and fetch it, which is the whole point of sending a location rather than patches.

```console runnable
$ cd ../maintainer

$ git remote add dayb ../fork.git

$ git fetch dayb
From ../fork
 * [new branch]      main       -> dayb/main
 * [new branch]      series     -> dayb/series

$ git log --oneline --no-decorate main..dayb/series
4eb7d75 Open the yard earlier
85dd60f Add the cheese stall
c8a8300 Add the stall list

$ git log --oneline --no-decorate dayb/series..main
173fa5b Write the two stalls down before I forget them
```

`git fetch` brings the branch in under `dayb/`, and now the two ranges can be read in both directions. `main..dayb/series` is what the contributor has that the maintainer does not: three commits. `dayb/series..main` is the other way round: one commit, the one the maintainer wrote while the series was being prepared.

Nothing has been merged. The remote-tracking branch is a copy of what is in `fork.git`, and `main` has not moved.

## Which of these have I already got?

Three commits to take, and one of them is going to cause trouble. Reading the subjects would not show it: the maintainer's commit is called `Write the two stalls down before I forget them` and the contributor's is called `Add the stall list`. They are the same change.

```console runnable
$ git cherry main dayb/series
- c8a83003c402cc6fdd93c68f137f55a564981931
+ 85dd60fd08c5ce4d13c0fffad16ca99dbab10cad
+ 4eb7d752f802cb81461b2a019e98c57e4f786bec

$ git cherry -v main dayb/series
- c8a83003c402cc6fdd93c68f137f55a564981931 Add the stall list
+ 85dd60fd08c5ce4d13c0fffad16ca99dbab10cad Add the cheese stall
+ 4eb7d752f802cb81461b2a019e98c57e4f786bec Open the yard earlier

$ git log --oneline --no-decorate --cherry-mark --left-right main...dayb/series
> 4eb7d75 Open the yard earlier
> 85dd60f Add the cheese stall
= c8a8300 Add the stall list
= 173fa5b Write the two stalls down before I forget them
```

`git cherry <upstream> <head>` goes through the commits in `<head>` that are not in `<upstream>` and marks each one. `+` means the change is not upstream. `-` means an equivalent change already is. `-v` adds the subject.

The first of the three is marked `-`. The maintainer wrote that change themselves, with a different message, on a different day, as a different commit object — and git found it anyway.

`git log --cherry-mark --left-right` says the same thing in log form, over the symmetric difference of the two branches. `<` marks commits only on the left side, `>` only on the right, and `=` marks a pair that are equivalent, so the duplicate shows up on both sides as `=`.

## What git cherry is comparing

```console runnable
$ git show c8a8300 | git patch-id --stable
c295f2034cff8b35d34c403e1fdedea790792aec c8a83003c402cc6fdd93c68f137f55a564981931

$ git show main | git patch-id --stable
c295f2034cff8b35d34c403e1fdedea790792aec 173fa5bc5431bc0d05a9f4ad8c97aa37ef8b99a7

$ git show main | git patch-id --verbatim
ece1e8d56ec739e7158ad44b6e773485aa9fe171 173fa5bc5431bc0d05a9f4ad8c97aa37ef8b99a7
```

`git patch-id` reads a diff on standard input and prints two names: the patch id, and — when the input came from `git show` or `git diff-tree`, which print the commit name first — the commit it came from. The id is a sum over the diff with line numbers ignored, so the same change in a different place in the file, or in a commit with a different message, author or date, gets the same id.

Both commits here have the id `c295f203...`, and that is exactly what `git cherry` compared. The same machinery is inside `git rebase`, which is why rebasing a branch onto a history that already has one of its changes quietly drops it, and inside `git log --cherry-mark`.

`--verbatim` gives a different answer because it does not strip whitespace before hashing. `--stable`, the one used above, ignores whitespace and ignores the order the file diffs appear in, so two patches that differ only in how the files were sorted come out the same. The plain command, with no option, is the historical algorithm kept for compatibility with ids stored years ago.

## Rebasing the duplicate away

The maintainer could merge this as it stands and let the merge resolve the two versions of `stalls.md`. It is tidier to ask the contributor to rebase.

```console runnable
$ cd ../work

$ git fetch yard
From /home/learner/lab/email-and-patches/pulls/yard
 * [new branch]      main       -> yard/main

$ git log --oneline --no-decorate series..yard/main
173fa5b Write the two stalls down before I forget them

$ git rebase --committer-date-is-author-date yard/main
warning: skipped previously applied commit c8a8300
hint: use --reapply-cherry-picks to include skipped commits
hint: Disable this message with "git config set advice.skippedCherryPicks false"
Successfully rebased and updated refs/heads/series.

$ git log --format='%h %ad %cd %s' --date=short yard/main..series
df42d48 2026-09-23 2026-09-23 Open the yard earlier
9986e03 2026-09-22 2026-09-22 Add the cheese stall

$ git push --force-with-lease origin series
To /home/learner/lab/email-and-patches/pulls/fork.git
 + 4eb7d75...df42d48 series -> series (forced update)
```

`git fetch yard` brings the project's `main` in — the contributor's `origin` is their own fork, so this is the only way they see what the maintainer has done. One commit is new.

`git rebase yard/main` replays the series onto it, and the warning is the point: the first commit's patch id matched something already in the new base, so git left it out. Two commits came through instead of three. `--reapply-cherry-picks` is the flag for the rare case where you want the duplicate anyway.

`--committer-date-is-author-date` keeps each replayed commit's committer date equal to its author date instead of setting it to now. It is not required — the rebase works without it — but it makes the result the same every time it is run, which is why it is here.

The push needs `--force-with-lease` because the branch no longer points at a descendant of what was published. The lease is the safe half of the force: it checks that `fork.git` still holds the commit the last fetch saw, so a force that would throw away somebody else's push fails instead. Plain `--force` does not check. [[remotes-and-collaboration]] has the rest of that story.

## Asking again, with a tag

A second request for the same branch is confusing if it is sent as a branch again: the maintainer has a `dayb/series` already, and nothing in the name says which version of it the message means. A tag names one commit and does not move.

```console runnable
$ git tag -a stalls-v2 -m "The market stalls, second round"

$ git push origin stalls-v2
To /home/learner/lab/email-and-patches/pulls/fork.git
 * [new tag]         stalls-v2 -> stalls-v2

$ git request-pull yard/main ../fork.git stalls-v2
The following changes since commit 173fa5bc5431bc0d05a9f4ad8c97aa37ef8b99a7:

  Write the two stalls down before I forget them (2026-09-20 07:00:00 +0000)

are available in the Git repository at:

  ../fork.git tags/stalls-v2

for you to fetch changes up to df42d48491452baaa3314f27abd5c023e00675ef:

  Open the yard earlier (2026-09-23 07:00:00 +0000)

----------------------------------------------------------------
The market stalls, second round

----------------------------------------------------------------
Day Baker (1):
      Open the yard earlier

Night Baker (1):
      Add the cheese stall

 stalls.md | 1 +
 yard.md   | 2 +-
 2 files changed, 2 insertions(+), 1 deletion(-)
```

`git tag -a` makes an annotated tag — a real object with a message — and pushing it publishes it. `git request-pull` takes the tag as the end of the range, prints the location as `tags/stalls-v2`, and uses the tag's message in place of the branch description.

The message is also shorter than the first one, because the duplicate is gone: two commits, two files, two insertions and one deletion.

## Taking it

```console runnable
$ cd ../maintainer

$ git fetch dayb
From ../fork
 + 4eb7d75...df42d48 series     -> dayb/series  (forced update)
 * [new tag]         stalls-v2  -> stalls-v2

$ git cherry -v main dayb/series
+ 9986e030aa0a0e1ca352f54f301fb5b8ffa25e97 Add the cheese stall
+ df42d48491452baaa3314f27abd5c023e00675ef Open the yard earlier

$ git merge --no-ff --no-edit stalls-v2
Merge made by the 'ort' strategy.
 stalls.md | 1 +
 yard.md   | 2 +-
 2 files changed, 2 insertions(+), 1 deletion(-)

$ git log --oneline --no-decorate --graph -6
*   6f666a5 Merge tag 'stalls-v2'
|\  
| * df42d48 Open the yard earlier
| * 9986e03 Add the cheese stall
|/  
* 173fa5b Write the two stalls down before I forget them
* b1bdc8f Note the steam time
* 567c5fa Start the yard book

$ git show --no-patch --format="%s%n%n%b" HEAD
Merge tag 'stalls-v2'

The market stalls, second round
```

The maintainer fetches again. The forced update is reported as `+ 4eb7d75...df42d48 series -> dayb/series (forced update)`, with the `+` instead of the usual `..` marking a ref that did not move forwards. The tag comes along with it.

`git cherry` is clean now: both commits are marked `+`.

`git merge --no-ff stalls-v2` merges the tag. `--no-ff` makes a merge commit even though a fast-forward was possible, which is what keeps the series visible as a series in the history; without it the two commits would simply extend `main` and the fact that they arrived together would be lost. Merging a tag rather than a branch writes the tag's message into the merge commit, so the reason for the series is recorded where `git log` will find it years later.

## Where things ended up

```console runnable
$ git push origin main
To /home/learner/lab/email-and-patches/pulls/yard.git
   173fa5b..6f666a5  main -> main

$ git log --oneline --no-decorate -1 origin/main
6f666a5 Merge tag 'stalls-v2'

$ git -C ../fork.git tag --list
stalls-v2

$ git status --short
```

The merge is pushed to the project repository, so the next person to clone `yard.git` gets it. The tag is still only in `fork.git`: the maintainer fetched it but did not push it, which is normal — the contributor's round numbers are their bookkeeping, not the project's.

What travelled, in the end, was a few hundred bytes of text saying where to look. The commits went over an ordinary fetch, keeping their authors, their dates and their object names, which is the advantage this workflow has over mail: nothing is re-created at the other end, so nothing can be re-created differently.

```quiz
id: pull-warn-not-pushed
question: "`git request-pull` prints `warn: Are you sure you pushed 'series' there?` and then prints the message anyway. What does the warning mean?"
options:
  - text: "Git looked in the named repository for the end commit and could not find it"
    correct: true
  - "The branch has no upstream configured"
  - "The named repository does not exist"
  - "The maintainer's repository is behind"
explain: "request-pull checks the location before you send, which is the one check that catches a message pointing at an unpublished branch."
```

```quiz
id: pull-cherry-marks
question: "`git cherry -v main dayb/series` marks a commit with `-`. What does that mean?"
options:
  - text: "An equivalent change is already in main, under a different commit"
    correct: true
  - "The commit was reverted in main"
  - "The commit is in main and dayb/series both, as the same object"
  - "The commit could not be read"
explain: "`-` means the patch id matched something upstream. The commit object is different; the change is the same."
```

```quiz
id: pull-patch-id-inputs
question: "Two commits have different messages, authors, dates and parents, and make the same change to the same file. What do their patch ids look like?"
options:
  - text: "The same, because the id is computed from the diff alone"
    correct: true
  - "Different, because the parents differ"
  - "Different, because the authors differ"
  - "The same only if the line numbers also match"
explain: "The id is a sum over the file diffs with line numbers ignored. Nothing from the commit header goes into it."
```

```quiz
id: pull-rebase-skip
question: "A rebase prints `warning: skipped previously applied commit`. What is in the rebased branch?"
options:
  - text: "Every commit except that one, which git left out because its patch id was already in the new base"
    correct: true
  - "Every commit, with that one marked empty"
  - "Nothing; the rebase stopped there"
  - "Only the commits after the skipped one"
explain: "Rebase uses the same patch-id comparison as `git cherry`. `--reapply-cherry-picks` keeps the duplicate if you want it."
```

```quiz
id: pull-merge-tag
question: "Why does a maintainer merge an annotated tag with `--no-ff` rather than fast-forwarding?"
options:
  - text: "The merge commit records the tag's message and keeps the series visible as one piece of work"
    correct: true
  - "Because a tag cannot be fast-forwarded"
  - "Because fast-forwarding would move the tag"
  - "Because the contributor's commits would otherwise be rewritten"
explain: "A fast-forward would leave the commits in the history with nothing saying they arrived together, and nowhere for the tag message to go."
```

```task
id: pull-publish-and-ask
title: Publish the branch and write the request
goal: |
  In the lab's `work`, publish `series` to the contributor's own repository, then write the pull request for it — starting from what the maintainer already has as `origin/main`, pointing at `../fork.git` — into `../request.txt`.

  The message must come out without any warnings in it.
hints:
  - 'The contributor can only push to their own repository, which is `origin` here.'
  - '`git request-pull <start> <location> [<end>]`.'
  - 'The warnings go to standard error; if any appear, the branch was not published first.'
setup: |
  PULL_DIR=/home/learner/lab/email-and-patches/pull-ask
  @include shared/pull-start.sh
checks:
  - name: The branch is published
    run: "git -C /home/learner/lab/email-and-patches/pull-ask/fork.git log --oneline --no-decorate series"
    expect: |
      4eb7d75 Open the yard earlier
      85dd60f Add the cheese stall
      c8a8300 Add the stall list
      b1bdc8f Note the steam time
      567c5fa Start the yard book
  - name: The message names the base, the place and the end
    run: "grep -c 'The following changes since commit b1bdc8f61f8b25583d4c2d7f5dd0fa95d4e2fe86:' /home/learner/lab/email-and-patches/pull-ask/request.txt && grep -c '^  ../fork.git series$' /home/learner/lab/email-and-patches/pull-ask/request.txt && grep -c 'for you to fetch changes up to 4eb7d752f802cb81461b2a019e98c57e4f786bec:' /home/learner/lab/email-and-patches/pull-ask/request.txt"
    expect: |
      1
      1
      1
  - name: Both authors are in the shortlog, and no warning got in
    run: "grep -c -E '^(Day Baker \\(2\\)|Night Baker \\(1\\)):$' /home/learner/lab/email-and-patches/pull-ask/request.txt && grep -c '^warn:' /home/learner/lab/email-and-patches/pull-ask/request.txt"
    expect: |
      2
      0
solution: |
  cd ~/lab/email-and-patches/pull-ask/work
  git push origin series
  git request-pull origin/main ../fork.git series > ../request.txt
  cat ../request.txt
```

```task
id: pull-find-the-duplicate
title: Find the change that is already in
goal: |
  Take the maintainer's side. In the lab's `maintainer`, add the contributor's repository `../fork.git` as a remote called `dayb` and fetch it. The branch has to be published first.

  Then write two files in the lab folder: `cherry.txt`, the output of `git cherry -v` comparing `main` with `dayb/series`, and `ids.txt`, the patch ids of the duplicate pair — the marked commit from the series, then the maintainer's own last commit — one per line, each with its commit name beside it, computed the way that ignores whitespace and file order.
hints:
  - 'The contributor pushes to their own repository, not the project one.'
  - '`git cherry` takes the upstream first and the branch second.'
  - '`git show <commit>` piped into `git patch-id` prints the patch id and the commit it came from.'
setup: |
  PULL_DIR=/home/learner/lab/email-and-patches/pull-dup
  @include shared/pull-start.sh
checks:
  - name: The remote is there and fetched
    run: "git -C /home/learner/lab/email-and-patches/pull-dup/maintainer log --oneline --no-decorate dayb/series"
    expect: |
      4eb7d75 Open the yard earlier
      85dd60f Add the cheese stall
      c8a8300 Add the stall list
      b1bdc8f Note the steam time
      567c5fa Start the yard book
  - name: One of the three is already upstream
    run: "cat /home/learner/lab/email-and-patches/pull-dup/cherry.txt"
    expect: |
      - c8a83003c402cc6fdd93c68f137f55a564981931 Add the stall list
      + 85dd60fd08c5ce4d13c0fffad16ca99dbab10cad Add the cheese stall
      + 4eb7d752f802cb81461b2a019e98c57e4f786bec Open the yard earlier
  - name: The two commits share one patch id
    run: "cat /home/learner/lab/email-and-patches/pull-dup/ids.txt"
    expect: |
      c295f2034cff8b35d34c403e1fdedea790792aec c8a83003c402cc6fdd93c68f137f55a564981931
      c295f2034cff8b35d34c403e1fdedea790792aec 173fa5bc5431bc0d05a9f4ad8c97aa37ef8b99a7
solution: |
  cd ~/lab/email-and-patches/pull-dup/work
  git push origin series
  cd ../maintainer
  git remote add dayb ../fork.git
  git fetch dayb
  git cherry -v main dayb/series > ../cherry.txt
  git show c8a8300 | git patch-id --stable > ../ids.txt
  git show main | git patch-id --stable >> ../ids.txt
  cat ../cherry.txt ../ids.txt
```

```task
id: pull-drop-the-duplicate
title: Rebase the duplicate away
goal: |
  In the lab's `work`, bring in the project's `main` from the `yard` remote and replay `series` on top of it, so that the commit the maintainer already wrote is left out and the two that remain keep their original committer dates. Then republish the branch to `origin`, safely — a push that would throw away somebody else's work must fail rather than succeed.
hints:
  - 'The project repository is the remote called `yard`, not `origin`.'
  - 'One rebase option keeps the committer date equal to the author date.'
  - 'The safe force is the one that checks what the remote still holds.'
setup: |
  PULL_DIR=/home/learner/lab/email-and-patches/pull-drop
  @include shared/pull-start.sh
checks:
  - name: Two commits, with their dates kept
    run: "git -C /home/learner/lab/email-and-patches/pull-drop/work log --format='%h %ad %cd %s' --date=short yard/main..series"
    expect: |
      df42d48 2026-09-23 2026-09-23 Open the yard earlier
      9986e03 2026-09-22 2026-09-22 Add the cheese stall
  - name: The duplicate is gone and the base is the project's main
    run: "git -C /home/learner/lab/email-and-patches/pull-drop/work log --oneline --no-decorate series | wc -l && git -C /home/learner/lab/email-and-patches/pull-drop/work rev-parse series~2 yard/main"
    expect: |
      5
      173fa5bc5431bc0d05a9f4ad8c97aa37ef8b99a7
      173fa5bc5431bc0d05a9f4ad8c97aa37ef8b99a7
  - name: The published branch was updated
    run: "git -C /home/learner/lab/email-and-patches/pull-drop/fork.git log --oneline --no-decorate -1 series"
    expect: |
      df42d48 Open the yard earlier
solution: |
  cd ~/lab/email-and-patches/pull-drop/work
  git push origin series
  git fetch yard
  git rebase --committer-date-is-author-date yard/main
  git push --force-with-lease origin series
  git log --oneline --no-decorate -3
```

```task
id: pull-take-the-series
title: Take the series as a tag
goal: |
  Finish the round. In the lab's `work`, after rebasing the series onto the project's `main` as in the previous task, tag the tip with an annotated tag called `round-2` whose message is `The market stalls, second round`, and publish both the branch and the tag.

  Then, in `maintainer`, fetch the contributor's repository as a remote called `dayb` and merge the tag so that a merge commit is recorded even though a fast-forward was possible. Push the result to the project repository.
hints:
  - 'An annotated tag needs -a and a message; pushing a tag is a push like any other.'
  - 'Merging a tag puts the tag message in the merge commit, but only if a merge commit is made.'
  - 'The maintainer pushes to `origin`, which in their clone is the project repository.'
setup: |
  PULL_DIR=/home/learner/lab/email-and-patches/pull-take
  @include shared/pull-start.sh
checks:
  - name: The tag is published and annotated
    run: "git -C /home/learner/lab/email-and-patches/pull-take/fork.git cat-file -t round-2 && git -C /home/learner/lab/email-and-patches/pull-take/fork.git tag -l --format='%(contents:subject)' round-2"
    expect: |
      tag
      The market stalls, second round
  - name: The project's main is a merge of the tag
    run: "git -C /home/learner/lab/email-and-patches/pull-take/yard.git log -1 --format='%s' main && git -C /home/learner/lab/email-and-patches/pull-take/yard.git log -1 --format='%b' main | head -1 && git -C /home/learner/lab/email-and-patches/pull-take/yard.git rev-list --parents -1 main | wc -w"
    expect: |
      Merge tag 'round-2'
      The market stalls, second round
      3
  - name: Nothing of the series is left outside it
    run: "git -C /home/learner/lab/email-and-patches/pull-take/maintainer log --oneline --no-decorate -1 dayb/series && git -C /home/learner/lab/email-and-patches/pull-take/maintainer cherry main dayb/series | wc -l"
    expect: |
      df42d48 Open the yard earlier
      0
solution: |
  cd ~/lab/email-and-patches/pull-take/work
  git push origin series
  git fetch yard
  git rebase --committer-date-is-author-date yard/main
  git tag -a round-2 -m 'The market stalls, second round'
  git push --force-with-lease origin series
  git push origin round-2
  cd ../maintainer
  git remote add dayb ../fork.git
  git fetch dayb
  git merge --no-ff --no-edit round-2
  git push origin main
  git log --oneline --no-decorate --graph -4
```
