---
id: jetbrains-and-sublime
title: "JetBrains IDEs and Sublime Text"
summary: "IntelliJ, PyCharm, WebStorm, PhpStorm, RubyMine and Sublime Merge give Git operations their own names — Shelve, Update Project, Annotate, Fixup — and the names are the only part that is theirs. This lesson runs each one as the command it is, against a local bare remote: `git stash` for the shelf and a patch file for the same job, `git fetch` plus `git rebase @{u}` for Update Project, `git push --force-with-lease` for the force-push checkbox, `git blame` and `git log -L` for Annotate and Show History for Selection, and `git commit --fixup` with `git rebase --autosquash` for the fixup button."
minutes: 100
objectives:
  - "Shelve work with `git stash push -u -m` and inspect it with `git stash show`"
  - "Do the same job with a patch file, and say when each form is better"
  - "Read a branch's position with `git status --short --branch` and the two log ranges around `@{u}`"
  - "Run Update Project as `git fetch` followed by `git rebase @{u}`"
  - "Replace a published commit safely with `git push --force-with-lease`"
  - "Annotate lines with `git blame` and follow one line's history with `git log -L`"
  - "Create and apply a fixup with `git commit --fixup` and `git rebase --autosquash`"
sources:
  - title: "git-stash(1)"
    url: https://git-scm.com/docs/git-stash
  - title: "git-push(1)"
    url: https://git-scm.com/docs/git-push
  - title: "git-rebase(1)"
    url: https://git-scm.com/docs/git-rebase
resources:
  - title: "git-blame(1)"
    url: https://git-scm.com/docs/git-blame
    kind: reference
    note: "Annotate, including the porcelain format an editor's gutter is built from."
  - title: "git-log(1) -L"
    url: https://git-scm.com/docs/git-log
    kind: reference
    note: "Show History for Selection: the commits that touched one range of one file."
---

## One clone, three states

```console runnable
$ ls
origin.git
seed
work

$ cd work; git remote -v
origin	/home/learner/lab/environments-and-editors/ide/origin.git (fetch)
origin	/home/learner/lab/environments-and-editors/ide/origin.git (push)

$ git log --oneline
3d8e0a1 a local note
1df8e18 the first import

$ git status --short --branch
## main...origin/main [ahead 1]
 M core.txt
?? wip.txt
```

Three directories: a bare repository standing in for the server, a second clone standing in for a teammate, and `work`, which is yours.

`work` is in the state an IDE's version-control panel usually finds: one commit ahead of the remote, one file modified, one file untracked, and — although the panel does not know it yet — one commit behind as well. Every operation in this lesson starts from here.

The names change between editors. JetBrains calls the panel Commit and the stash a Shelf; Sublime Merge calls them Changes and Stashes; Visual Studio calls a shelf a Stash too. What they run is the same half-dozen commands, and knowing which is which is what lets you fix things when the panel reports something unhelpful.

## The shelf

```console runnable
$ git stash push -u -m "the wip, shelved"
Saved working directory and index state On main: the wip, shelved

$ git stash list
stash@{0}: On main: the wip, shelved

$ git status --short --branch
## main...origin/main [ahead 1]

$ git stash show --stat
 core.txt | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)

$ git stash show -p
diff --git a/core.txt b/core.txt
index 85c3040..86ceddb 100644
--- a/core.txt
+++ b/core.txt
@@ -1,3 +1,3 @@
 alpha
-beta
+beta changed
 gamma

$ git stash show -u --stat
 core.txt | 2 +-
 wip.txt  | 1 +
 2 files changed, 2 insertions(+), 1 deletion(-)

$ git stash pop
On branch main
Your branch is ahead of 'origin/main' by 1 commit.
  (use "git push" to publish your local commits)

Changes not staged for commit:
  (use "git add <file>..." to update what will be committed)
  (use "git restore <file>..." to discard changes in working directory)
	modified:   core.txt

Untracked files:
  (use "git add <file>..." to include in what will be committed)
	wip.txt

no changes added to commit (use "git add" and/or "git commit -a")
Dropped refs/stash@{0} (1510240a77f3d64df61177f3c2d2d87a177fcc1d)

$ git status --short
 M core.txt
?? wip.txt
```

Shelve, in JetBrains' wording, is `git stash push`. The two options that matter are `-m` for a message, because an unlabelled shelf is useless within a day, and `-u` to include untracked files, because the file you were experimenting with is usually untracked and a shelf without it is not a snapshot of anything.

After the push, short status is empty: both the modified file and the untracked one are gone from the working tree and held in the stash.

Now the trap. `git stash show` reports only the tracked part — one file, one line. The untracked file is in the stash entry but not in that summary unless you ask with `-u`, and then both appear. If you have ever restored a shelf and found a file missing, this is why: it was never missing, it was never shown.

`git stash pop` restores everything and drops the entry, printing a full status as it goes. [[undo-and-recovery]] covers the rest of the stash commands, including what to do when a pop conflicts.

## The same job with a patch

```console runnable
$ git diff > ../shelf.patch; cat ../shelf.patch
diff --git a/core.txt b/core.txt
index 85c3040..86ceddb 100644
--- a/core.txt
+++ b/core.txt
@@ -1,3 +1,3 @@
 alpha
-beta
+beta changed
 gamma

$ git restore core.txt; git status --short
?? wip.txt

$ git apply ../shelf.patch; git status --short
 M core.txt
?? wip.txt

$ rm -f ../shelf.patch
```

A shelf is only a saved diff, and you can make one with the tools you already have: `git diff` into a file, `git restore` to clean the tree, `git apply` to put it back.

The two forms are good at different things. A stash is a commit object inside your repository, safe from a stray `rm`, listed by `git stash list`, and able to carry untracked files. A patch file is an ordinary file you can read, edit, email, attach to a ticket or apply to a different clone, and that is exactly what JetBrains' shelf actually is on disk — a patch under the project's configuration directory, which is why a shelf can be shared and a stash cannot.

Use the stash when the work is yours and temporary. Use the patch when it has to travel.

## Update Project

```console runnable
$ git stash push -u -m "before the update"
Saved working directory and index state On main: before the update

$ git fetch
From /home/learner/lab/environments-and-editors/ide/origin
   1df8e18..f87aa87  main       -> origin/main

$ git status --short --branch
## main...origin/main [ahead 1, behind 1]

$ git log --oneline HEAD..@{u}
f87aa87 a fourth line upstream

$ git log --oneline @{u}..HEAD
3d8e0a1 a local note

$ git rebase @{u}
Successfully rebased and updated refs/heads/main.

$ git log --oneline --graph -3
* 23ab0cb a local note
* f87aa87 a fourth line upstream
* 1df8e18 the first import

$ git status --short --branch
## main...origin/main [ahead 1]
```

JetBrains' Update Project is two or three commands in a trench coat, and the dialog that asks whether to merge or rebase is choosing between them.

First the shelf, because neither a rebase nor a merge will run with a dirty working tree. The IDE does this silently and tells you afterwards; doing it yourself means you choose the message.

Then `git fetch`, which updates `origin/main` and touches nothing else. Short status now reports both numbers — ahead 1, behind 1 — and those two numbers are the whole status bar. The two log ranges spell them out: `HEAD..@{u}` is what is coming in, `@{u}..HEAD` is what is going out. `@{u}` is the upstream of the current branch, which is why neither command had to name a remote.

Then `git rebase @{u}`, which is Update Project with the rebase option: your local commit is replayed on top of the fetched one, and the branch is ahead 1 again with nothing behind. The merge option would have been `git merge @{u}`, and the difference is the one from [[remotes-and-collaboration]] — a rebase gives you a straight line and new commit ids, a merge gives you a merge commit and keeps the old ones.

## Push, and the force checkbox

```console runnable
$ git push
To /home/learner/lab/environments-and-editors/ide/origin.git
   f87aa87..23ab0cb  main -> main

$ git status --short --branch
## main...origin/main

$ git commit -q --amend -m "a local note, reworded"; git log --oneline -1
2c85364 a local note, reworded

$ git push 2>&1 | tail -5
error: failed to push some refs to '/home/learner/lab/environments-and-editors/ide/origin.git'
hint: Updates were rejected because the tip of your current branch is behind
hint: its remote counterpart. If you want to integrate the remote changes,
hint: use 'git pull' before pushing again.
hint: See the 'Note about fast-forwards' in 'git push --help' for details.

$ git push --force-with-lease --dry-run 2>&1 | tail -2
To /home/learner/lab/environments-and-editors/ide/origin.git
 + 23ab0cb...2c85364 main -> main (forced update)

$ git push --force-with-lease 2>&1 | tail -2
To /home/learner/lab/environments-and-editors/ide/origin.git
 + 23ab0cb...2c85364 main -> main (forced update)

$ git status --short --branch
## main...origin/main
```

The push dialog has a Force push option, and it is worth knowing exactly which command it runs, because there are two.

First an ordinary push, which fast-forwards the remote and leaves the branch level with it. Then an amend — rewording the commit — and a second push, which is refused. Read the refusal carefully: the tip of your branch is *behind* its remote counterpart, because the remote holds a commit your branch no longer contains. Git's hint suggests `git pull`, which here would be wrong advice; you did not fall behind, you replaced something.

`--force-with-lease` is the right answer, and the lease is the point. Plain `--force` says overwrite whatever is there. `--force-with-lease` says overwrite it only if it is still the commit I last saw, which is the difference between replacing your own history and silently deleting a teammate's. The `--dry-run` first is a cheap habit: it prints the same `forced update` line without doing anything.

[[rewriting-history]] is where the rewriting itself lives; this is the one option that makes publishing a rewrite safe.

## Annotate, and one line's history

```console runnable
$ git blame -L 1,4 core.txt
^1df8e18 (J Lerner 2026-09-10 09:00:00 +0000 1) alpha
^1df8e18 (J Lerner 2026-09-10 09:00:00 +0000 2) beta
^1df8e18 (J Lerner 2026-09-10 09:00:00 +0000 3) gamma
f87aa876 (J Lerner 2026-09-11 10:00:00 +0000 4) delta

$ git blame --line-porcelain -L 4,4 core.txt | head -5
f87aa8764df8cf0420a177e823cb9a8532a6a04a 4 4 1
author J Lerner
author-mail <jl@example.invalid>
author-time 1789120800
author-tz +0000

$ git log --oneline -L 4,4:core.txt | head -10
f87aa87 a fourth line upstream

diff --git a/core.txt b/core.txt
--- a/core.txt
+++ b/core.txt
@@ -4,0 +4,1 @@
+delta

$ git log --oneline -S "delta" -- core.txt
f87aa87 a fourth line upstream
```

Annotate — the column of names an editor can show in the gutter — is `git blame`. `-L` limits it to a range of lines, which is what the editor does when you annotate a selection rather than a file.

The caret before the first three commit ids means the line comes from a boundary commit, the oldest commit in the range being examined. Without a range limit that is the root commit.

`--line-porcelain` is the machine-readable form, one block of headers per line, and it is what an editor actually parses: the full object id, the author, the mail address, the timestamp and the zone, then the line itself. If you are writing a tool that puts names in a gutter, this is the input.

Show History for Selection is a different command: `git log -L <start>,<end>:<file>` walks the history of one range rather than one file, following it as the surrounding lines move. It prints a commit and the diff of that range in each one. And `git log -S` is the other search worth knowing — it finds the commits where the number of occurrences of a string changed, which is how you find where something was introduced rather than where it was last touched.

## The fixup button

```console runnable
$ printf "notes for the team\na local note\na line that needs a follow-up\n" > notes.md; git add notes.md; git commit -q -m "a note about the follow-up"; git log --oneline -3
7eb48a0 a note about the follow-up
2c85364 a local note, reworded
f87aa87 a fourth line upstream

$ printf "notes for the team\na local note\na line that needs a follow-up, corrected\n" > notes.md; git add notes.md

$ git commit -q --fixup HEAD; git log --oneline -3
942daad fixup! a note about the follow-up
7eb48a0 a note about the follow-up
2c85364 a local note, reworded

$ GIT_SEQUENCE_EDITOR=: git rebase -i --autosquash HEAD~2
Successfully rebased and updated refs/heads/main.

$ git log --oneline -3
84b231f a note about the follow-up
2c85364 a local note, reworded
f87aa87 a fourth line upstream

$ git show --stat --oneline HEAD | head -4
84b231f a note about the follow-up
 notes.md | 1 +
 1 file changed, 1 insertion(+)
```

Sublime Merge has a Fixup option on a commit; JetBrains has Fixup Commit in the log's context menu. Both write a commit whose message is `fixup!` followed by the subject of the commit it belongs to.

That is all `git commit --fixup <commit>` does — the staged change becomes a commit with a marker in its title. Nothing is rewritten yet; the log shows two commits, and the marked one is deliberately ugly so that you notice it before publishing.

The rewrite is `git rebase --autosquash`, which reads those markers, moves each fixup directly after the commit it names, and changes its action from pick to fixup so that its message disappears into the one above. `GIT_SEQUENCE_EDITOR=:` here runs the rebase without stopping to show you the todo list, which is what the editor's button does; leaving it out lets you review the plan first.

The result is one commit again, carrying both changes, with the fixup's message gone — `git show --stat` confirms the single line the pair of commits amounted to.

## Unshelve

```console runnable
$ git stash list
stash@{0}: On main: before the update

$ git stash pop
Auto-merging core.txt
On branch main
Your branch is ahead of 'origin/main' by 1 commit.
  (use "git push" to publish your local commits)

Changes not staged for commit:
  (use "git add <file>..." to update what will be committed)
  (use "git restore <file>..." to discard changes in working directory)
	modified:   core.txt

Untracked files:
  (use "git add <file>..." to include in what will be committed)
	wip.txt

no changes added to commit (use "git add" and/or "git commit -a")
Dropped refs/stash@{0} (d495dedabd40c907e31ac23906f1ae423e091f00)

$ git status --short --branch
## main...origin/main [ahead 1]
 M core.txt
?? wip.txt

$ cat core.txt
alpha
beta changed
gamma
delta
```

The shelf is still there from the update, two rewrites ago, and popping it works anyway: Git merges the saved diff into the current file rather than replacing it, so the change to line two lands on top of a file that has since gained a fourth line. `Auto-merging core.txt` is the stash doing a three-way merge, and it can conflict like any other.

That is the last of the panel. Shelve, update, push, annotate, fixup, unshelve — six buttons, nine commands, no magic.

## What the manual says

```console runnable
$ MANWIDTH=78 git help stash 2>/dev/null | col -bx | sed -n "/^           Save your local modifications to a new stash entry/,+3p"
           Save your local modifications to a new stash entry and roll them
           back to HEAD (in the working tree and in the index). The <message>
           part is optional and gives the description along with the stashed
           state.

$ MANWIDTH=78 git help push 2>/dev/null | col -bx | sed -n "/^       --force-with-lease, --no-force-with-lease,$/,+6p"
       --force-with-lease, --no-force-with-lease,
       --force-with-lease=<refname>, --force-with-lease=<refname>:<expect>
           Usually, git push refuses to update a remote ref that is not an
           ancestor of the local ref used to overwrite it.

           This option overrides this restriction if the current value of the
           remote ref is the expected value.  git push fails otherwise.

$ MANWIDTH=78 git help push 2>/dev/null | col -bx | sed -n "/^           This option allows you to say that you expect the history you are$/,+5p"
           This option allows you to say that you expect the history you are
           updating is what you rebased and want to replace. If the remote
           ref still points at the commit you specified, you can be sure that
           no other people did anything to the ref. It is like taking a
           "lease" on the ref without explicitly locking it, and the remote
           ref is updated only if the "lease" is still valid.

$ MANWIDTH=78 git help blame 2>/dev/null | col -bx | sed -n "/^       -L <start>,<end>, -L :<funcname>$/,+3p"
       -L <start>,<end>, -L :<funcname>
           Annotate only the line range given by <start>,<end>, or by the
           function name regex <funcname>. May be specified multiple times.
           Overlapping ranges are allowed.

$ MANWIDTH=78 git help rebase 2>/dev/null | col -bx | sed -n "/^       --autosquash, --no-autosquash$/,+7p"
       --autosquash, --no-autosquash
           Automatically squash commits with specially formatted messages
           into previous commits being rebased. If a commit message starts
           with "squash! ", "fixup! " or "amend! ", the remainder of the
           title is taken as a commit specifier, which matches a previous
           commit if it matches the title or the hash of that commit. If no
           commit matches fully, matches of the specifier with the start of
           commit titles are considered.
```

Five passages.

`git-stash(1)` on `push`: save your local modifications to a new stash entry and roll them back to HEAD, in the working tree and in the index. Note that both are rolled back — a stash takes the staged state too, and restores it as unstaged unless you ask otherwise.

`git-push(1)` on `--force-with-lease`, first the rule — Git normally refuses to update a remote ref that is not an ancestor of the local one, and this option overrides that restriction only if the current value of the remote ref is the expected value — and then the reasoning, which is the clearest paragraph in the manual on why plain `--force` is dangerous: if somebody else built on top of your original history while you were rebasing, blindly pushing with `--force` will lose their work.

`git-blame(1)` on `-L`: annotate only the given line range, or the range matched by a function-name regex, and the option may be given more than once with overlapping ranges allowed.

And `git-rebase(1)` on `--autosquash`: a commit message starting with `squash!`, `fixup!` or `amend!` has the rest of its title taken as a commit specifier, matched against the title or the hash of an earlier commit, and the matched commits are moved into place with their actions changed.

The next lesson leaves the graphical editors behind for the shell itself: Git in Bash, where the prompt and the completion are scripts you can read.

```task
id: jbs-shelve-the-work
title: Shelve the work, and look inside the shelf
goal: |
  `~/lab/environments-and-editors/shelf` holds `work`, a clone with one modified file and one untracked file.

  Shelve both of them with a message of `the wip, shelved`, then record what the shelf holds. Write four files in the lab directory, not in the clone:

  - `label.txt`: the one line `git stash list` prints;
  - `clean.txt`: how many lines short status prints once the work is shelved;
  - `summary.txt`: the last line of the shelf's summary as it is shown by default;
  - `withuntracked.txt`: the last line of the same summary when untracked files are included.
hints:
  - 'The shelf needs two options: one for the message and one to take untracked files as well.'
  - 'Counting lines of output is a job for `wc -l`, and an empty working tree prints none.'
  - '`git stash show` takes the same `--stat` you would give a diff.'
  - 'By default the summary leaves the untracked half out; the same option that stored it shows it.'
checks:
  - name: A shelf worth finding again
    run: "cd /home/learner/lab/environments-and-editors/shelf && cat label.txt"
    expect: "stash@{0}: On main: the wip, shelved"
  - name: Nothing left in the way
    run: "cd /home/learner/lab/environments-and-editors/shelf && cat clean.txt"
    expect: "0"
  - name: What the summary admits to
    run: "cd /home/learner/lab/environments-and-editors/shelf && cat summary.txt"
    expect: "1 file changed, 1 insertion(+), 1 deletion(-)"
  - name: And what it was hiding
    run: "cd /home/learner/lab/environments-and-editors/shelf && cat withuntracked.txt"
    expect: "2 files changed, 2 insertions(+), 1 deletion(-)"
setup: |
  IDE_DIR=/home/learner/lab/environments-and-editors/shelf
  @include shared/ide-start.sh
solution: |
  H=/home/learner/lab/environments-and-editors/shelf
  cd $H/work
  git stash push -u -m "the wip, shelved"
  git stash list > $H/label.txt
  git status --short | wc -l > $H/clean.txt
  git stash show --stat | tail -1 > $H/summary.txt
  git stash show -u --stat | tail -1 > $H/withuntracked.txt
```

```task
id: jbs-update-project
title: Run Update Project by hand
goal: |
  `~/lab/environments-and-editors/sync` holds the same lab. The clone is one commit ahead and, once it looks, one commit behind.

  Shelve the dirty work, bring the branch up to date by replaying your commit on top of the remote's, and record each step. Write four files in the lab directory:

  - `both.txt`: the branch line of short status after fetching, before anything else;
  - `incoming.txt`: the subject of the commit that is coming in;
  - `outgoing.txt`: the subject of the commit that is going out;
  - `after.txt`: the branch line of short status once your commit sits on top of theirs.
hints:
  - 'Neither a rebase nor a merge will start with a dirty working tree, so shelve first.'
  - 'Fetching changes what the remote-tracking branch points at and nothing else.'
  - '`@{u}` is the upstream of the current branch, so the two ranges need no remote name.'
  - 'Replaying your commits on top of theirs is a rebase, not a merge.'
checks:
  - name: Ahead and behind at once
    run: "cd /home/learner/lab/environments-and-editors/sync && cat both.txt"
    expect: "## main...origin/main [ahead 1, behind 1]"
  - name: Theirs
    run: "cd /home/learner/lab/environments-and-editors/sync && cat incoming.txt"
    expect: "a fourth line upstream"
  - name: Yours
    run: "cd /home/learner/lab/environments-and-editors/sync && cat outgoing.txt"
    expect: "a local note"
  - name: Ahead only
    run: "cd /home/learner/lab/environments-and-editors/sync && cat after.txt"
    expect: "## main...origin/main [ahead 1]"
setup: |
  IDE_DIR=/home/learner/lab/environments-and-editors/sync
  @include shared/ide-start.sh
solution: |
  N=/home/learner/lab/environments-and-editors/sync
  cd $N/work
  git stash push -u -m "before the update"
  git fetch
  git status --short --branch | head -1 > $N/both.txt
  git log --format="%s" HEAD..@{u} > $N/incoming.txt
  git log --format="%s" @{u}..HEAD > $N/outgoing.txt
  git rebase @{u}
  git status --short --branch | head -1 > $N/after.txt
```

```task
id: jbs-force-with-lease
title: Republish a commit you rewrote
goal: |
  `~/lab/environments-and-editors/lease` holds the same lab.

  Shelve the dirty work, update the branch, push it, then reword the commit and publish the rewrite without using plain `--force`. Write four files in the lab directory:

  - `pushed.txt`: the branch line of short status right after the first push;
  - `rejected.txt`: the line of the refused push that carries the bracketed `[rejected]` marker, with runs of spaces collapsed to one and no leading space;
  - `forced.txt`: the refspec part of the dry run's output, from `main` onwards;
  - `level.txt`: the branch line of short status once the rewrite is published.
hints:
  - 'The branch is behind before it is level, so update it before the first push.'
  - 'A rejected push writes to standard error; redirect it before you filter, and match the bracketed marker so the hint lines do not come too.'
  - 'The safe force has a name that mentions a lease, and it takes a `--dry-run`.'
  - '`sed` can delete everything before the first occurrence of `main ->`.'
checks:
  - name: Level with the remote
    run: "cd /home/learner/lab/environments-and-editors/lease && cat pushed.txt"
    expect: "## main...origin/main"
  - name: Not a fast-forward
    run: "cd /home/learner/lab/environments-and-editors/lease && cat rejected.txt"
    expect: "! [rejected] main -> main (non-fast-forward)"
  - name: What the lease would do
    run: "cd /home/learner/lab/environments-and-editors/lease && cat forced.txt"
    expect: "main -> main (forced update)"
  - name: Level again, with the new commit
    run: "cd /home/learner/lab/environments-and-editors/lease && cat level.txt"
    expect: "## main...origin/main"
setup: |
  IDE_DIR=/home/learner/lab/environments-and-editors/lease
  @include shared/ide-start.sh
solution: |
  L=/home/learner/lab/environments-and-editors/lease
  cd $L/work
  git stash push -u -m "before the push"
  git fetch
  git rebase @{u}
  git push
  git status --short --branch | head -1 > $L/pushed.txt
  git commit -q --amend -m "a local note, reworded"
  git push 2>&1 | grep -F "[rejected]" | sed "s/  */ /g; s/^ //" > $L/rejected.txt
  git push --force-with-lease --dry-run 2>&1 | grep "forced update" | sed "s/.*main ->/main ->/" > $L/forced.txt
  git push --force-with-lease
  git status --short --branch | head -1 > $L/level.txt
```

```task
id: jbs-fixup-and-autosquash
title: Press the fixup button by hand
goal: |
  `~/lab/environments-and-editors/squash` holds the same lab.

  Shelve the dirty work, commit a note, then correct it with a fixup and fold the pair together without opening a todo list. Write four files in the lab directory:

  - `marked.txt`: the subject of the commit the fixup produced, before anything is folded;
  - `squashed.txt`: the subject of the newest commit afterwards;
  - `total.txt`: how many commits the branch has in the end;
  - `content.txt`: the third line of `notes.md` afterwards.

  The note starts as `a line that needs a follow-up` on its own third line of `notes.md`, and ends as `a line that needs a follow-up, corrected`.
hints:
  - 'A rebase will not start with a dirty working tree either.'
  - '`git commit --fixup <commit>` writes the marker into the subject for you.'
  - 'An empty sequence editor lets a rebase run without stopping; `GIT_SEQUENCE_EDITOR=:` is the usual spelling.'
  - 'The option that reads those markers is `--autosquash`, and the pair lives in the last two commits.'
checks:
  - name: The marker Git wrote
    run: "cd /home/learner/lab/environments-and-editors/squash && cat marked.txt"
    expect: "fixup! a note about the follow-up"
  - name: And the subject that survived
    run: "cd /home/learner/lab/environments-and-editors/squash && cat squashed.txt"
    expect: "a note about the follow-up"
  - name: Two commits became one
    run: "cd /home/learner/lab/environments-and-editors/squash && cat total.txt"
    expect: "3"
  - name: With the corrected text
    run: "cd /home/learner/lab/environments-and-editors/squash && cat content.txt"
    expect: "a line that needs a follow-up, corrected"
setup: |
  IDE_DIR=/home/learner/lab/environments-and-editors/squash
  @include shared/ide-start.sh
solution: |
  Q=/home/learner/lab/environments-and-editors/squash
  cd $Q/work
  git stash push -u -m "before the fixup"
  printf 'notes for the team\na local note\na line that needs a follow-up\n' > notes.md
  git add notes.md
  git commit -q -m "a note about the follow-up"
  printf 'notes for the team\na local note\na line that needs a follow-up, corrected\n' > notes.md
  git add notes.md
  git commit -q --fixup HEAD
  git log -1 --format="%s" > $Q/marked.txt
  GIT_SEQUENCE_EDITOR=: git rebase -i --autosquash HEAD~2
  git log -1 --format="%s" > $Q/squashed.txt
  git log --oneline | wc -l > $Q/total.txt
  sed -n "3p" notes.md > $Q/content.txt
```

```quiz
id: jbs-shelf-hides-untracked
question: "You shelve with `git stash push -u -m \"wip\"`, then run `git stash show --stat` and see one file. You were sure there were two. What happened?"
options:
  - id: a
    text: "The untracked file is in the stash entry, but `git stash show` leaves untracked files out of its summary unless `-u` is given"
    correct: true
  - id: b
    text: "`-u` stores untracked files only if they are inside a tracked directory, and this one was not"
  - id: c
    text: "The untracked file was stored but immediately dropped, because a stash can hold only tracked content"
  - id: d
    text: "`--stat` always shows one line per stash entry rather than one per file"
explanation: |
  Storing and showing are two different options that happen to share a letter. `git stash push -u` stores the untracked files — short status afterwards is empty, which is the proof — but `git stash show` summarises only the tracked part of the entry until you ask for the rest with `-u` as well. Most of the "my stash lost a file" stories end here: the file was in the entry the whole time, and `git stash pop` would have brought it back. When in doubt, `git stash show -u --stat` is the honest summary.
```

```quiz
id: jbs-update-project-parts
question: "An IDE's Update Project, with the rebase option chosen, runs which sequence against a dirty working tree?"
options:
  - id: a
    text: "Stash the changes, `git fetch`, `git rebase @{u}`, then restore the stash"
    correct: true
  - id: b
    text: "`git pull --rebase` alone, which handles the dirty tree itself"
  - id: c
    text: "`git fetch` then `git reset --hard @{u}`, since a rebase cannot run on a dirty tree"
  - id: d
    text: "`git stash`, `git merge @{u}`, then `git rebase` to straighten the result"
explanation: |
  Neither a rebase nor a merge will start while the working tree has changes, so the shelf is not an extra feature — it is a prerequisite the IDE handles quietly. After it, `git fetch` moves the remote-tracking branch and nothing else, and `git rebase @{u}` replays your commits on top of what arrived. Choosing Merge in the same dialog substitutes `git merge @{u}`. Doing it by hand costs two extra commands and gives you a shelf with a message you wrote, which matters when the restore conflicts and you have to work out what the shelf was.
```

```quiz
id: jbs-behind-after-amend
question: "After amending a commit you had already pushed, `git push` is refused with the message that the tip of your branch is behind its remote counterpart. Is that accurate?"
options:
  - id: a
    text: "Technically yes — the remote holds a commit your branch no longer contains — but Git's hint to run `git pull` is wrong here, because you replaced that commit rather than fell behind"
    correct: true
  - id: b
    text: "No; the message is a bug, and the push was refused because the commit ids differ"
  - id: c
    text: "Yes, and `git pull` is the right fix, since it will fast-forward over your amended commit"
  - id: d
    text: "No; the branch is ahead, and the refusal is about the remote's branch protection"
explanation: |
  An amend creates a new commit and abandons the old one, so the remote's tip is no longer an ancestor of yours. Git's fast-forward rule describes that correctly and its canned hint — pull first — is advice for the common case, not for this one. Following it would merge the commit you were trying to replace back into your history. The right answer is `git push --force-with-lease`, which replaces the remote ref only if it still points where you last saw it, so you overwrite your own rewrite and never somebody else's new work.
```

```quiz
id: jbs-what-fixup-does
question: "`git commit --fixup HEAD` has just run. What has changed in the repository?"
options:
  - id: a
    text: "One new commit exists, whose subject is `fixup!` followed by the subject of the commit it names; nothing has been rewritten yet"
    correct: true
  - id: b
    text: "The previous commit has been amended to include the staged change"
  - id: c
    text: "A note has been attached to the previous commit, to be applied at the next rebase"
  - id: d
    text: "The staged change has been written to the rebase todo list without creating a commit"
explanation: |
  `--fixup` is only a message convention with a command to write it. You get an ordinary commit with a marked subject, and the branch is one commit longer — deliberately visible, so that nobody publishes it by accident. The rewriting happens later, when `git rebase --autosquash` reads the marker, moves the commit directly after the one its subject names, and changes its action from pick to fixup so that the marked message vanishes. `squash!` is the variant that keeps both messages, and `amend!` the one that replaces the original message.
```
