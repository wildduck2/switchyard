---
id: shared-history
title: Keeping shared history clean
summary: "Rewriting your own commits is tidying; rewriting commits other people have is a problem you hand to them. This lesson folds a fixup into a published topic branch, shows the reviewer exactly what changed with git range-diff, republishes with git push --force-with-lease, watches the lease refuse a push when somebody else got there first, and then repairs the reviewer's clone."
minutes: 55
objectives:
  - "State which commits are safe to rewrite and which are not"
  - "Fold a correction into its target with git rebase -i --autosquash on a branch that is already pushed"
  - "Compare a published series with a rewritten one using git range-diff"
  - "Read a non-fast-forward push rejection on a topic branch"
  - "Republish a rewritten branch with git push --force-with-lease and say what the lease checks"
  - "Recognise a stale info rejection and settle it without losing the other person's commit"
  - "Repair a clone whose local branch still holds the pre-rewrite commits"
sources:
  - title: "git-push, the --force-with-lease option"
    url: https://git-scm.com/docs/git-push#Documentation/git-push.txt---no-force-with-leaseltrefnamegtltexpectgt
  - title: "git-range-diff"
    url: https://git-scm.com/docs/git-range-diff
  - title: "Pro Git, The Perils of Rebasing"
    url: https://git-scm.com/book/en/v2/Git-Branching-Rebasing#_rebase_peril
resources:
  - title: "git-rebase, --autosquash"
    url: https://git-scm.com/docs/git-rebase#Documentation/git-rebase.txt---autosquash
    kind: reference
    note: "The folding half of this lesson, covered in full earlier in the course."
  - title: "git-push, the --force-if-includes option"
    url: https://git-scm.com/docs/git-push#Documentation/git-push.txt---no-force-if-includes
    kind: reference
    note: "The companion check that closes the gap a bare fetch opens in a lease."
---

## The one rule

Rewriting commits nobody else has is housekeeping. Rewriting commits somebody else has is a problem you are handing to them: their branch keeps the old commits, yours has new ones, and nothing in Git will tell them which is which.

So the rule is about people, not about branches. A topic branch that only you and a reviewer are looking at can be rewritten all day, as long as the reviewer knows to expect it. A branch other people build on, `main` most of all, cannot.

This lesson does the first case properly: tidy a published topic branch, show the reviewer what moved, and republish safely.

```console runnable
$ git log --oneline main..specials
84e44c4 fixup! Start the specials board
6745e50 Add the weekend to the board
f7d741c Start the specials board

$ git status -sb
## specials...origin/specials

$ cat specials.md
Monday: rye
Tuesday: sourdough
Wednesday: olive
Thursday: seeded
Friday: focaccia
Saturday: baguette
Sunday: closed
```

Three commits on the branch, the third a `fixup!` for the first, and the branch is pushed — `git status -sb` shows no divergence, so the server has all three.

## Folding before anyone merges it

```console runnable
$ GIT_SEQUENCE_EDITOR="grep -v '^#'" git rebase -i --autosquash main
pick f7d741c # Start the specials board
fixup 84e44c4 # fixup! Start the specials board
pick 6745e50 # Add the weekend to the board

Successfully rebased and updated refs/heads/specials.

$ git log --oneline main..specials
63451c2 Add the weekend to the board
8f83caa Start the specials board

$ git status -sb
## specials...origin/specials [ahead 2, behind 3]
```

`--autosquash` reads the `fixup!` label, moves that commit under its target and turns it into a `fixup`, which the todo list shows. The rebase produces two commits. This is covered in full earlier in the course; what is new here is that the branch being rewritten has already been pushed.

`git status -sb` says it plainly: `[ahead 2, behind 3]`. Your branch has two commits the server does not, and the server has three your branch does not. From Git's point of view these are two unrelated branches that happen to share a name.

## Showing the reviewer what moved

A reviewer who has already read the three commits should not have to read the whole thing again. `git range-diff` compares two series of commits and reports what changed between them.

```console runnable
$ git range-diff main..origin/specials main..specials
1:  f7d741c < -:  ------- Start the specials board
-:  ------- > 1:  8f83caa Start the specials board
2:  6745e50 ! 2:  63451c2 Add the weekend to the board
    @@ Commit message
         Add the weekend to the board
     
      ## specials.md ##
    -@@ specials.md: Tuesday: sourdoug
    +@@ specials.md: Tuesday: sourdough
      Wednesday: olive
      Thursday: seeded
      Friday: focaccia
3:  84e44c4 < -:  ------- fixup! Start the specials board
```

Each line pairs a commit from the old series with one from the new. The first pair is `1: f7d741c < -: -------`, meaning the old commit has no counterpart — the pairing failed here because folding the fixup changed the commit's content enough that range-diff lists it as dropped and the new one as added.

The second pair is marked `!`, meaning both exist and differ, and underneath is a diff of the diffs: the context line of that commit's hunk changed from `Tuesday: sourdoug` to `Tuesday: sourdough`. The correction that used to be a separate commit is now part of the first one, so the second commit's context reflects it.

The third line shows the `fixup!` commit as gone.

Read that way, range-diff answers the reviewer's question — what is different about this version of the branch — without them rereading the code. A commit pair marked `=` is one they have already approved and can skip.

## The push is refused

```console runnable
$ git push
To file:///home/learner/lab/remotes-and-collaboration/rewrite/yard.git
 ! [rejected]        specials -> specials (non-fast-forward)
error: failed to push some refs to 'file:///home/learner/lab/remotes-and-collaboration/rewrite/yard.git'
hint: Updates were rejected because the tip of your current branch is behind
hint: its remote counterpart. If you want to integrate the remote changes,
hint: use 'git pull' before pushing again.
hint: See the 'Note about fast-forwards' in 'git push --help' for details.
```

`! [rejected] specials -> specials (non-fast-forward)`. The new tip is not a descendant of the old one, and Git will not move a branch sideways.

The hint suggests `git pull`, which here is wrong advice: pulling would merge the three old commits back into the two new ones and produce exactly the mess the rewrite was for. The hint cannot know you rewrote on purpose.

## Republishing with a lease

```console runnable
$ git push --force-with-lease
To file:///home/learner/lab/remotes-and-collaboration/rewrite/yard.git
 + 84e44c4...63451c2 specials -> specials (forced update)

$ git status -sb
## specials...origin/specials

$ git log --oneline -1 origin/specials
63451c2 Add the weekend to the board
```

`--force-with-lease` is the forced push with a condition. The lease is `origin/specials`: Git sends the update only if the server's branch is still at the commit your remote-tracking ref says it is. If somebody pushed in between, the server is not where you last saw it, and the push is refused.

The output marks it: `+ 84e44c4...6f8a73a specials -> specials (forced update)`. The `+` and the three dots are how a forced update is reported, as opposed to the two dots of a fast-forward.

Plain `--force` has no condition. It overwrites whatever is there, including a colleague's commit pushed two minutes ago, which is then only recoverable from their clone or from the server's reflog, if it has one. Use `--force-with-lease`, and configure your shell alias to use it too.

## When the lease is refused

```console runnable
$ git status -sb
## specials...origin/specials [ahead 2, behind 3]

$ git push --force-with-lease
To file:///home/learner/lab/remotes-and-collaboration/raced/yard.git
 ! [rejected]        specials -> specials (stale info)
error: failed to push some refs to 'file:///home/learner/lab/remotes-and-collaboration/raced/yard.git'
```

A second repository, same rewrite, except that this time somebody pushed a commit onto the topic branch while the rewrite was being prepared.

`! [rejected] specials -> specials (stale info)` is the lease doing its job. The word stale refers to your `origin/specials`: it no longer matches the server, so Git has no way to know you have seen what is there.

```console runnable
$ git fetch
From file:///home/learner/lab/remotes-and-collaboration/raced/yard
   84e44c4..1734fbb  specials   -> origin/specials

$ git log --oneline specials..origin/specials
1734fbb Note the bank holidays
84e44c4 fixup! Start the specials board
6745e50 Add the weekend to the board
f7d741c Start the specials board

$ git log --oneline main..specials
72d4ab3 Add the weekend to the board
d46f637 Start the specials board
```

Fetch and look. `git log --oneline specials..origin/specials` lists everything on the server's branch that is not on yours, which after a rewrite is the whole old series plus whatever is new — the top line, `Note the bank holidays`, is the part that matters.

```console runnable
$ git cherry-pick 1734fbb
[specials 3514988] Note the bank holidays
 Author: Night Baker <night@example.com>
 Date: Sun Sep 27 07:00:00 2026 +0000
 1 file changed, 1 insertion(+)

$ git log --oneline main..specials
3514988 Note the bank holidays
72d4ab3 Add the weekend to the board
d46f637 Start the specials board

$ git push --force-with-lease
To file:///home/learner/lab/remotes-and-collaboration/raced/yard.git
 + 1734fbb...3514988 specials -> specials (forced update)
```

Cherry-pick it onto the rewritten branch, and now the branch has their work and your tidy history. The lease passes this time, because the fetch updated `origin/specials` to what the server has.

That last sentence is also the warning. A fetch satisfies the lease whether or not you looked at what it brought, so `git fetch && git push --force-with-lease` in one breath is a plain `--force` with extra steps. The lease protects you only if the fetch is followed by you reading what arrived. `--force-if-includes` is the stricter companion: it also requires that the commits you are about to overwrite are reachable from your own branch's reflog, meaning you really did integrate them.

## The reviewer's clone

The author is finished. The reviewer is not: their clone still has the old commits.

```console runnable
$ git status -sb
## specials...origin/specials

$ git fetch
From file:///home/learner/lab/remotes-and-collaboration/rewrite/yard
 + 84e44c4...63451c2 specials   -> origin/specials  (forced update)

$ git status -sb
## specials...origin/specials [ahead 3, behind 2]

$ git log --oneline specials..origin/specials
63451c2 Add the weekend to the board
8f83caa Start the specials board

$ git log --oneline origin/specials..specials
84e44c4 fixup! Start the specials board
6745e50 Add the weekend to the board
f7d741c Start the specials board
```

Their first `git status -sb` says nothing is wrong, because they have not fetched. The fetch reports `+ 84e44c4...6f8a73a specials -> origin/specials (forced update)` — the plus sign again, this time on a remote-tracking ref, which is the sign that the upstream was rewritten.

Then `git status -sb` says `[ahead 3, behind 2]`, which reads alarmingly and is not: the three commits it thinks they are ahead by are the old versions of the same work.

```console runnable
$ git range-diff main..specials main..origin/specials
1:  f7d741c < -:  ------- Start the specials board
-:  ------- > 1:  8f83caa Start the specials board
2:  6745e50 ! 2:  63451c2 Add the weekend to the board
    @@ Commit message
         Add the weekend to the board
     
      ## specials.md ##
    -@@ specials.md: Tuesday: sourdoug
    +@@ specials.md: Tuesday: sourdough
      Wednesday: olive
      Thursday: seeded
      Friday: focaccia
3:  84e44c4 < -:  ------- fixup! Start the specials board

$ git reset --hard origin/specials
HEAD is now at 63451c2 Add the weekend to the board

$ git log --oneline main..specials
63451c2 Add the weekend to the board
8f83caa Start the specials board

$ git status -sb
## specials...origin/specials
```

The range-diff confirms it is the same series tidied, not somebody else's work. Then `git reset --hard origin/specials` throws the old commits away and puts the local branch exactly where the server is.

`git reset --hard` is right here only because the reviewer has nothing of their own on that branch. If they did, the move is `git rebase --onto origin/specials <old-upstream> specials`, or a cherry-pick of their own commits onto the new tip. And whichever they choose, the old commits are in their reflog for a fortnight if the judgement was wrong.

## Where that leaves things

```console runnable
$ git -C rewrite/yard.git log --oneline main..specials
63451c2 Add the weekend to the board
8f83caa Start the specials board

$ git -C raced/yard.git log --oneline main..specials
3514988 Note the bank holidays
72d4ab3 Add the weekend to the board
d46f637 Start the specials board

$ git -C raced/yard.git show specials:specials.md
Monday: rye
Tuesday: sourdough
Wednesday: olive
Thursday: seeded
Friday: focaccia
Saturday: baguette
Sunday: closed
Bank holidays: closed
```

Two branches on two servers, both tidy. In the second one the colleague's commit is still there, now on top of the rewritten series and with their name on it.

## What to remember

Rewrite commits nobody else has. On a topic branch with a reviewer, rewriting is fine if they know it happens; on `main`, it is not.

After a rewrite, `git status -sb` shows `[ahead N, behind M]` — two unrelated branches with the same name.

`git range-diff <old-range> <new-range>` compares two versions of a series and marks each pair `=`, `!`, `<` or `>`. It is what you give a reviewer instead of asking them to read it all again.

A rewritten branch is rejected as `non-fast-forward`. The hint to `git pull` is wrong in this situation.

`git push --force-with-lease` sends the update only if the server is still where your remote-tracking ref says. `git push --force` does not check anything.

`stale info` means the lease failed: fetch, read what arrived, deal with it, then push again. A fetch alone satisfies the lease, which is why `--force-if-includes` exists.

On the receiving end, a forced update is reported with a `+` and three dots, and `git reset --hard origin/<branch>` realigns a clone that has nothing of its own on that branch.

The rebases that produce the rewrite are [[rewriting-history]], getting the old commits back when the judgement was wrong is [[undo-and-recovery]], and the pull-request machinery that reviewers actually read is [[hosted-project-workflows]].

```quiz
id: shared-what-to-rewrite
question: "Which of these is safe to rewrite?"
options:
  - text: "A topic branch that only you and a reviewer are looking at, if the reviewer knows to expect it"
    correct: true
  - "main, as long as you push with --force-with-lease"
  - "Any branch, since the reflog can undo it"
  - "Only branches that have never been pushed, with no exceptions"
explain: "The rule is about who has the commits, not about whether they were pushed. Rewriting a branch other people build on hands them a problem Git cannot tell them about."
```

```quiz
id: shared-range-diff
question: "What does git range-diff main..origin/topic main..topic tell a reviewer?"
options:
  - text: "Which commits of the series changed between the published version and the rewritten one, and how"
    correct: true
  - "Whether the branch can be fast-forwarded"
  - "The combined diff of both ranges against main"
  - "Which commits are missing from main"
explain: "Pairs marked = are unchanged and can be skipped; ! shows a diff of the diffs; < and > mark commits dropped and added."
```

```quiz
id: shared-lease
question: "git push --force-with-lease is rejected with stale info. What does that mean?"
options:
  - text: "The server's branch is not where your remote-tracking ref says, so somebody pushed since your last fetch"
    correct: true
  - "Your branch is behind and needs rebasing"
  - "The remote does not support leases"
  - "Your credentials have expired"
explain: "Fetch, look at what arrived with git log <branch>..origin/<branch>, deal with it, then push again."
```

```quiz
id: shared-fetch-defeats-lease
question: "Why is git fetch && git push --force-with-lease, run as one habit, barely better than --force?"
options:
  - text: "The fetch updates the lease ref, so the condition is satisfied without anybody having looked at what arrived"
    correct: true
  - "Because fetch deletes the remote-tracking ref"
  - "Because the lease only applies to the first push after a clone"
  - "It is not: the lease still checks the server's history"
explain: "--force-if-includes adds the missing check: the overwritten commits must be reachable from your own reflog, which only happens if you actually integrated them."
```

```task
id: shared-fold-before-publishing
title: Fold the correction in
goal: |
  In `~/lab/remotes-and-collaboration/tidy/day` the `specials` branch has three commits, the last of which is a `fixup!` for the first, and all three are pushed.

  Fold the correction into its target with an interactive rebase that is given no todo list to edit by hand, leaving two commits on the branch.

  Do not push anything yet.
hints:
  - 'The option that reads fixup! labels and writes the todo list is --autosquash.'
  - 'GIT_SEQUENCE_EDITOR=true is an editor that changes nothing and exits.'
  - 'git status -sb afterwards should show the branch ahead and behind at once.'
setup: |
  HISTORY_DIR=/home/learner/lab/remotes-and-collaboration/tidy
  HISTORY_SHAPE=messy
  @include shared/history-start.sh
checks:
  - name: Two commits, and nothing pushed
    run: cd /home/learner/lab/remotes-and-collaboration/tidy/day && git log --format=%s main..specials && git status -sb
    expect: |
      Add the weekend to the board
      Start the specials board
      ## specials...origin/specials [ahead 2, behind 3]
  - name: The correction is part of the first commit now
    run: cd /home/learner/lab/remotes-and-collaboration/tidy/day && git show specials~1:specials.md | sed -n 2p && git log --oneline main..specials | wc -l
    expect: |
      Tuesday: sourdough
      2
solution: |
  cd /home/learner/lab/remotes-and-collaboration/tidy/day
  git log --oneline main..specials
  GIT_SEQUENCE_EDITOR=true git rebase -i --autosquash main
  git log --oneline main..specials
  git status -sb
```

```task
id: shared-publish-the-rewrite
title: Republish the tidied branch
goal: |
  In `~/lab/remotes-and-collaboration/publish-rewrite/day` the `specials` branch has already been folded down to two commits locally, and the server still has the three it was given.

  Publish the rewritten branch, using the form of forced push that refuses if somebody else has pushed since your last fetch. Afterwards the clone and the server must agree.
hints:
  - 'A plain push is rejected as non-fast-forward, and the hint to pull is the wrong advice here.'
  - 'The lease is your remote-tracking ref: the push goes through only if the server is still there.'
  - 'Never reach for the option that checks nothing at all.'
setup: |
  HISTORY_DIR=/home/learner/lab/remotes-and-collaboration/publish-rewrite
  HISTORY_SHAPE=rewritten
  @include shared/history-start.sh
checks:
  - name: The server has the two-commit series
    run: cd /home/learner/lab/remotes-and-collaboration/publish-rewrite/yard.git && git log --oneline main..specials | wc -l && git log --format=%s -1 specials
    expect: |
      2
      Add the weekend to the board
  - name: The clone and the server agree
    run: cd /home/learner/lab/remotes-and-collaboration/publish-rewrite/day && git status -sb && git rev-parse specials origin/specials | uniq | wc -l
    expect: |
      ## specials...origin/specials
      1
solution: |
  cd /home/learner/lab/remotes-and-collaboration/publish-rewrite/day
  git status -sb
  git range-diff main..origin/specials main..specials
  git push --force-with-lease
  git status -sb
```

```task
id: shared-handle-the-stale-lease
title: Settle a refused lease
goal: |
  In `~/lab/remotes-and-collaboration/raced-push/day` the `specials` branch has been folded down to two commits locally — and while that was happening, a colleague pushed a commit of their own onto the branch. A lease-protected push is refused.

  Find out what arrived, bring their commit onto your rewritten branch so that nothing of theirs is lost, and publish. The branch must end up with three commits and no `fixup!` commit in it.
hints:
  - 'stale info means your remote-tracking ref is out of date; fetching is the first step, reading what arrived is the second.'
  - 'git log --oneline specials..origin/specials lists what the server has that you do not.'
  - 'One commit is one cherry-pick.'
setup: |
  HISTORY_DIR=/home/learner/lab/remotes-and-collaboration/raced-push
  HISTORY_SHAPE=raced
  @include shared/history-start.sh
checks:
  - name: The published branch has all three, in order
    run: cd /home/learner/lab/remotes-and-collaboration/raced-push/yard.git && git log --format=%s main..specials
    expect: |
      Note the bank holidays
      Add the weekend to the board
      Start the specials board
  - name: Their line survived and the fixup commit is gone
    run: cd /home/learner/lab/remotes-and-collaboration/raced-push/yard.git && git log --oneline main..specials | wc -l && git show specials:specials.md | sed -n 8p
    expect: |
      3
      Bank holidays: closed
solution: |
  cd /home/learner/lab/remotes-and-collaboration/raced-push/day
  git push --force-with-lease
  git fetch
  git log --oneline specials..origin/specials
  git cherry-pick 1734fbb
  git log --oneline main..specials
  git push --force-with-lease
```

```task
id: shared-realign-the-reviewer
title: Repair a clone after an upstream rewrite
goal: |
  In `~/lab/remotes-and-collaboration/reviewer/night` you are the reviewer. Your local `specials` branch holds the three commits you were given, the author has since folded them down to two and force-pushed, and you have not fetched.

  Bring your clone up to date and make your local `specials` exactly what the server has, keeping none of the old commits on it. You have no work of your own on that branch.
hints:
  - 'The fetch will report the update with a + and three dots, which is the sign of a rewritten upstream.'
  - 'git status -sb will then claim you are ahead by three; those three are the old versions.'
  - 'git range-diff is worth running before you throw anything away.'
setup: |
  HISTORY_DIR=/home/learner/lab/remotes-and-collaboration/reviewer
  HISTORY_SHAPE=forced
  @include shared/history-start.sh
checks:
  - name: The local branch is the two-commit series
    run: cd /home/learner/lab/remotes-and-collaboration/reviewer/night && git log --oneline main..specials | wc -l && git status -sb
    expect: |
      2
      ## specials...origin/specials
  - name: It is exactly what the server has
    run: cd /home/learner/lab/remotes-and-collaboration/reviewer/night && git log --format=%s main..specials && git rev-parse specials origin/specials | uniq | wc -l
    expect: |
      Add the weekend to the board
      Start the specials board
      1
solution: |
  cd /home/learner/lab/remotes-and-collaboration/reviewer/night
  git fetch
  git status -sb
  git range-diff main..specials main..origin/specials
  git reset --hard origin/specials
  git log --oneline main..specials
```
