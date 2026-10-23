---
id: remote-loss-and-corrupt-metadata
title: Remote loss and damaged metadata
summary: "The last three lessons recovered work from inside one repository. This one starts where that fails: a branch deleted on the server, an index file that is no longer an index, and an object that is simply not on disk any more. Every clone is a backup of the objects, and that is what makes all three survivable."
minutes: 50
objectives:
  - "Read git ls-remote and git branch -vv to tell a missing remote branch from a stale remote-tracking ref"
  - "Restore a branch the server lost by pushing it back from a surviving clone"
  - "Recover a ref inside a bare repository from the dangling commit git fsck reports"
  - "Rebuild an unreadable index with git read-tree HEAD and say what that loses"
  - "Find a missing object with git fsck --full and write it back from another clone"
  - "Decide when a fresh clone is the right answer"
sources:
  - title: "git-ls-remote"
    url: https://git-scm.com/docs/git-ls-remote
  - title: "git-read-tree"
    url: https://git-scm.com/docs/git-read-tree
  - title: "git-fsck, the --full option"
    url: https://git-scm.com/docs/git-fsck#Documentation/git-fsck.txt---full
resources:
  - title: "git-hash-object"
    url: https://git-scm.com/docs/git-hash-object
    kind: reference
    note: "Writing an object back into a repository by hand, with the type and the content you supply."
  - title: "git-fetch, the --prune option"
    url: https://git-scm.com/docs/git-fetch#Documentation/git-fetch.txt---prune
    kind: reference
    note: "What makes remote-tracking refs disappear when a branch is deleted on the server."
---

## Three repositories, one set of objects

Everything so far has happened inside one repository. This lesson is about the three ways that repository can lose something it cannot find for itself: the server loses a ref, the index stops being readable, and an object goes missing from the object store.

The setup is a bare repository with two clones: `day`, which you work in, and `backup`, which was cloned and then left alone.

```console runnable
$ ls ..
backup
day
yard.git

$ git log --oneline --all
8eb4dae Start the gate notes
e709e20 Note the gate hour
aeb0449 Add the oven list
2f5f3fb Start the yard book

$ git ls-remote origin
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	HEAD
8eb4daeba4a072d0616967698935a0b56d2cbaf3	refs/heads/gate
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/heads/main

$ ls ../yard.git/logs
ls: cannot access '../yard.git/logs': No such file or directory
```

`git log --oneline --all` shows four commits: three on `main` and one on a `gate` branch. `git ls-remote origin` asks the server what refs it has, over the same connection a fetch would use, and prints `HEAD`, `refs/heads/gate` and `refs/heads/main`.

The last command is the reason this lesson exists. A bare repository has no `logs` directory, because `core.logAllRefUpdates` defaults to false when there is no working tree. Everything the last three lessons leaned on — the reflog, `ORIG_HEAD`, `gate@{1}` — is not there. If a ref is deleted on the server, the server remembers nothing about it.

## A branch that is gone from the server

```console runnable
$ git ls-remote origin
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	HEAD
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/heads/main

$ git branch -vv
  gate 8eb4dae [origin/gate] Start the gate notes
* main e709e20 [origin/main] Note the gate hour

$ git log --oneline -1 gate
8eb4dae Start the gate notes
```

`git ls-remote origin` now lists two refs, not three. Somebody deleted `gate` on the server.

`git branch -vv` in the clone still shows `gate` with `[origin/gate]` beside it, and `git log` on it works. Both of those are local: the branch is yours, and `origin/gate` is a remote-tracking ref, which is this clone's memory of what the server said the last time it was asked. Neither has been told anything yet.

## What a fetch tells you

```console runnable
$ git fetch --prune
From /home/learner/lab/undo-and-recovery/lost-ref/yard
 - [deleted]         (none)     -> origin/gate

$ git branch -vv
  gate 8eb4dae [origin/gate: gone] Start the gate notes
* main e709e20 [origin/main] Note the gate hour
```

`git fetch --prune` asks the server for its refs and deletes remote-tracking refs for branches the server no longer has. The line `- [deleted] (none) -> origin/gate` is that deletion.

`git branch -vv` now shows `[origin/gate: gone]`. That phrase is worth recognising: the local branch still exists and still has its commits, and `gone` is Git saying the upstream it was tracking is not on the server any more.

A plain `git fetch` would have left the stale `origin/gate` in place, and many people run with `fetch.prune` set to true so that pruning is automatic. Either way, nothing here has lost any commit. The clone is still a complete copy of the objects.

## Pushing it back

```console runnable
$ git push origin gate
To /home/learner/lab/undo-and-recovery/lost-ref/yard.git
 * [new branch]      gate -> gate

$ git ls-remote origin
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	HEAD
8eb4daeba4a072d0616967698935a0b56d2cbaf3	refs/heads/gate
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/heads/main

$ git branch -vv
  gate 8eb4dae [origin/gate] Start the gate notes
* main e709e20 [origin/main] Note the gate hour
```

`git push origin gate` sends the branch to the server, and the server reports `* [new branch]`, because from its side this is a branch being created. There is nothing special about the command: a branch the server lost and a branch the server never had look identical to it.

No objects had to travel. The server still has them — deleting a ref does not delete the commits it pointed at — so the push only wrote one file. `git ls-remote origin` lists three refs again and `git branch -vv` is back to `[origin/gate]`.

This is the first thing to try whenever a hosted branch disappears, and it works as long as one person still has the branch in a clone. Ask before anybody runs `git fetch --prune` and then deletes their local copy of the branch.

## Recovering a ref on the server itself

Sometimes nobody has it. The branch was pushed once by someone who has since deleted their clone, and the only copy is the one the server lost the name for. The commits are still in the bare repository.

```console runnable
$ git fsck
dangling commit 8eb4daeba4a072d0616967698935a0b56d2cbaf3

$ git log --oneline -1 8eb4dae
8eb4dae Start the gate notes

$ git branch gate 8eb4dae

$ git branch -v
  gate 8eb4dae Start the gate notes
* main e709e20 Note the gate hour
```

`git fsck` in a bare repository reports the commit as dangling, exactly as it does in a clone — unreachable objects are unreachable wherever they live. `git log --oneline -1` on the id confirms which branch it was, and `git branch gate 8eb4dae` gives the name back.

The catch is time. The bare repository has no reflog to protect it, so a garbage collection — scheduled, or triggered by a hosted service's own maintenance — removes the commit for good. On a hosting service you usually cannot run `git fsck` yourself; what you can do is ask their support for the commit, because the same recovery is available to them for a while.

## An index that is not an index

The second failure is a file inside `.git` becoming unreadable. The index is the usual victim: it is written on every `add`, `commit`, `checkout` and `status`, so a machine that loses power or runs out of disk is most likely to leave a damaged one behind.

```console runnable
$ git status
fatal: .git/index: index file smaller than expected

$ git ls-files
fatal: .git/index: index file smaller than expected

$ cat .git/index
this is not an index file

$ git log --oneline -1
e709e20 Note the gate hour
```

`git status` fails with `fatal: .git/index: index file smaller than expected`, and so does `git ls-files`, and so would `git add`, `git commit` and `git diff`. Nearly every command you would reach for is a command that reads the index.

`cat` shows what is actually in the file. `git log` still works, because history is objects and refs, not the index.

## Rebuilding it from HEAD

```console runnable
$ rm -f .git/index

$ git read-tree HEAD

$ git status --short
 M yard.md
?? night.md

$ git diff --stat
 yard.md | 1 +
 1 file changed, 1 insertion(+)
```

The index is the one file in `.git` you can always throw away. Delete it and `git read-tree HEAD` writes a new one from the commit, which is the state `git status` compares against.

What came back: the repository works again, and every file in the working directory is untouched. `git diff --stat` shows the line added to `yard.md` as an unstaged change, and `night.md` is there as an untracked file.

What was lost: only the staging. Before the damage, both of those were staged. The content was never in the index in the first place — `git add` had written the blobs into the object store — so the files and their edits survived; what the new index does not know is that you had chosen to include them in the next commit. Stage them again and you are where you were.

`git reset` does the same rebuild without the delete, and `git reset --mixed HEAD` is the same command spelled out. Reach for `git read-tree HEAD` when the index is so damaged that `git reset` cannot read it either.

## An object that is not there

The third failure is the serious one.

```console runnable
$ git log --oneline -1
e709e20 Note the gate hour

$ git status --short

$ git fsck --full
missing blob a933bd8988a22dd64b2fa2b7ad81e76ae86aba6a

$ git ls-tree main
100644 blob a933bd8988a22dd64b2fa2b7ad81e76ae86aba6a	oven.md
100644 blob 341920d72e9e1ea3d81eab8956ace8100e201cb9	yard.md

$ git cat-file -p main:oven.md
fatal: Not a valid object name main:oven.md
```

Nothing looks wrong. `git log` prints the latest commit and `git status --short` has nothing to say, because status compares the index against the working directory and the index holds ids, not content.

`git fsck --full` is what finds it: `missing blob a933bd8`. `--full` checks every object in the repository, packs included, rather than only the loose ones.

`git ls-tree main` turns the id into a name. The missing blob is `oven.md` as of the latest commit, which is why `git cat-file -p main:oven.md` fails — Git has the tree that names the blob, and no blob.

## Writing the object back

```console runnable
$ git -C ../backup cat-file -t a933bd8988a22dd64b2fa2b7ad81e76ae86aba6a
blob

$ git -C ../backup cat-file blob a933bd8988a22dd64b2fa2b7ad81e76ae86aba6a | git hash-object -w -t blob --stdin
a933bd8988a22dd64b2fa2b7ad81e76ae86aba6a

$ git fsck --full

$ git cat-file -p main:oven.md
Deck oven: 40 minutes
```

Every clone has the same objects under the same ids, so the backup clone can supply this one. `git cat-file -t` in the backup confirms it has it and that it is a blob, and `git cat-file blob <id>` prints the object's raw content — not the pretty-printed version `-p` would give for a tree or a commit.

`git hash-object -w -t blob --stdin` writes what it reads into this repository's object store and prints the id of what it wrote. That id comes back the same: `a933bd8`. An object's id is a hash of its type and content, so if the id matches, the object is byte-for-byte the one that was lost. The print-out is the verification.

`git fsck --full` is then silent, and `git cat-file -p main:oven.md` prints the oven list.

The same two commands restore a tree or a commit; only the type changes. If many objects are missing, do not do them one at a time.

## When a fresh clone is the answer

```console runnable
$ git clone yard.git fresh
Cloning into 'fresh'...
done.

$ git -C fresh log --oneline -1
e709e20 Note the gate hour

$ git -C fresh fsck --full

$ ls fresh
oven.md
yard.md
```

For many missing objects, a repository whose packs are damaged, or anything you cannot explain, stop repairing and start again. Cloning takes seconds and gives you a repository Git has just verified for itself.

The thing to be careful about is what a clone does not bring: commits you never pushed, local branches, stashes, and anything in `.git` that is yours alone, such as hooks and local configuration. Copy the damaged repository to one side before you delete it, and recover what was local-only from that copy — the previous lessons' techniques all work in it, as long as its objects are intact.

## Where that leaves things

```console runnable
$ git -C lost-ref/day ls-remote origin
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	HEAD
8eb4daeba4a072d0616967698935a0b56d2cbaf3	refs/heads/gate
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/heads/main

$ git -C bad-index/day status --short
 M yard.md
?? night.md

$ git -C missing-object/day fsck --full

$ git -C missing-object/day cat-file -p main:oven.md
Deck oven: 40 minutes
```

The server has its branch back, the clone with the damaged index works again and the clone with the missing object passes `git fsck --full`.

## What to remember

A bare repository keeps no reflogs by default, so a ref deleted on the server leaves no trace there. The clones are the backup.

`git ls-remote origin` is what the server actually has. `git branch -vv` is what your clone remembers, and `[origin/gate: gone]` after a `git fetch --prune` means the upstream is gone, not your commits.

`git push origin <branch>` restores a branch the server lost, from any clone that still has it.

Inside a bare repository, `git fsck` reports the deleted branch's commit as dangling, and `git branch <name> <id>` gives it a name — until a garbage collection takes it.

A damaged index is the cheapest failure in Git: delete `.git/index` and run `git read-tree HEAD`. You lose what was staged, and nothing else.

`git fsck --full` finds missing and broken objects, and `git ls-tree` turns the id it prints into a path.

`git cat-file <type> <id>` in a good clone piped into `git hash-object -w -t <type> --stdin` in the damaged one restores a single object, and the matching id is the proof. For more than a handful, clone again instead.

That is the end of recovery. Working with other people's copies of these objects day to day is [[remotes-and-collaboration]], making a backup that is one file is [[bundles-and-backups]], and the commands that decide when the server collects anything belong to [[maintenance-and-integrity]].

```quiz
id: remote-ls-remote
question: "A colleague says the gate branch has disappeared from the server. git branch -vv in your clone still shows gate with [origin/gate]. What does that tell you?"
options:
  - text: "Nothing about the server: origin/gate is your clone's memory of the last fetch, so ask the server with git ls-remote"
    correct: true
  - "That the branch is still on the server and your colleague is wrong"
  - "That your clone has already restored it"
  - "That the branch was deleted and Git updated the tracking ref automatically"
explain: "Remote-tracking refs change only when you fetch. git ls-remote is a question to the server, asked over the network."
```

```quiz
id: remote-push-back
question: "The server has lost a branch and you still have it locally. What does git push origin <branch> have to send?"
options:
  - text: "One ref: the server still has the objects, because deleting a ref does not delete commits"
    correct: true
  - "Every object in the branch, since the server lost them with the ref"
  - "Nothing; the push is refused as already up to date"
  - "The whole repository, as a fresh push"
explain: "The push negotiates and finds the server already has everything reachable, so it writes the ref and reports a new branch."
```

```quiz
id: remote-index-rebuild
question: "git status fails with fatal: .git/index: index file smaller than expected. What do you lose by deleting the file and running git read-tree HEAD?"
options:
  - text: "Only the staging: which changes you had added. Working-directory files and committed history are untouched"
    correct: true
  - "Uncommitted edits in the working directory"
  - "The last commit, which has to be made again"
  - "Nothing at all; the index is rebuilt exactly as it was"
explain: "The index records which content goes in the next commit. Its content is in the object store and your files are on disk, so a rebuild costs you the choices, not the work."
```

```quiz
id: remote-missing-object
question: "git fsck --full reports missing blob a933bd8 and another clone has it. What makes git hash-object -w -t blob --stdin a safe repair?"
options:
  - text: "The id it prints is a hash of the type and content, so a matching id proves the object is exactly the one that was lost"
    correct: true
  - "It asks the server to confirm the object before writing"
  - "It is safe only for blobs; trees and commits cannot be restored this way"
  - "It writes the object and repairs any tree that referenced it"
explain: "Object ids are content addresses. Pipe git cat-file <type> <id> from a good clone into it and compare the id it prints with the one fsck named."
```

```task
id: remote-push-the-branch-back
title: Give the server its branch back
goal: |
  In `~/lab/undo-and-recovery/lost-ref` the bare repository `yard.git` has lost the `gate` branch. The clone `day` beside it still has the branch and all of its commits.

  Put `gate` back on the server, pointing at the same commit it had, without changing `main` and without rewriting anything.
hints:
  - 'git ls-remote origin is how you see what the server has.'
  - 'The clone still has the branch; pushing a branch the server does not have creates it.'
  - 'The objects are already on the server, so nothing has to be uploaded.'
setup: |
  REMOTE_DIR=/home/learner/lab/undo-and-recovery/lost-ref
  REMOTE_SHAPE=deleted
  @include shared/remote-start.sh
checks:
  - name: The server lists gate again
    run: cd /home/learner/lab/undo-and-recovery/lost-ref/day && git ls-remote origin
    expect: |
      e709e20dbeb50d520057bed8fe01bc6bf329bdbd	HEAD
      8eb4daeba4a072d0616967698935a0b56d2cbaf3	refs/heads/gate
      e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/heads/main
  - name: Both branches are at the right commits on the server
    run: cd /home/learner/lab/undo-and-recovery/lost-ref/yard.git && git log --oneline -1 gate && git log --oneline -1 main
    expect: |
      8eb4dae Start the gate notes
      e709e20 Note the gate hour
solution: |
  cd /home/learner/lab/undo-and-recovery/lost-ref/day
  git ls-remote origin
  git branch -vv
  git push origin gate
  git ls-remote origin
```

```task
id: remote-name-the-dangling-branch
title: Recover a branch from inside the bare repository
goal: |
  In `~/lab/undo-and-recovery/server-side` the `gate` branch has been deleted from `yard.git`, and for this task the clones do not exist as far as you are concerned: work only inside the bare repository.

  The commit is still in there. Find it and give the branch its name back, at the same commit, so that `git fsck` has nothing left to report.
hints:
  - 'A bare repository keeps no reflogs, but git fsck still reports what nothing points at.'
  - 'git log --oneline -1 <id> tells you which branch the dangling commit was.'
  - 'git branch takes a starting point as its second argument.'
setup: |
  REMOTE_DIR=/home/learner/lab/undo-and-recovery/server-side
  REMOTE_SHAPE=deleted
  @include shared/remote-start.sh
checks:
  - name: gate is a branch again, at its old commit
    run: cd /home/learner/lab/undo-and-recovery/server-side/yard.git && git rev-parse gate && git branch -v
    expect: |
      8eb4daeba4a072d0616967698935a0b56d2cbaf3
        gate 8eb4dae Start the gate notes
      * main e709e20 Note the gate hour
  - name: Nothing is dangling and the history is whole
    run: cd /home/learner/lab/undo-and-recovery/server-side/yard.git && git fsck && git log --oneline gate | wc -l
    expect: |
      4
solution: |
  cd /home/learner/lab/undo-and-recovery/server-side/yard.git
  git fsck
  git log --oneline -1 8eb4dae
  git branch gate 8eb4dae
  git branch -v
  git fsck
```

```task
id: remote-rebuild-the-index
title: Rebuild an unreadable index
goal: |
  In `~/lab/undo-and-recovery/bad-index/day` the index file has been overwritten with text that is not an index, so `git status`, `git add` and `git diff` all fail.

  Rebuild it from `HEAD`. The working directory must come through untouched: the edit to `yard.md` stays as an unstaged change and `night.md` stays as an untracked file.
hints:
  - 'git log still works, because history is objects and refs.'
  - 'The index is the one file in .git you can delete.'
  - 'git read-tree HEAD writes a new index from the commit.'
setup: |
  REMOTE_DIR=/home/learner/lab/undo-and-recovery/bad-index
  REMOTE_SHAPE=index
  @include shared/remote-start.sh
checks:
  - name: Git works again and the working directory is intact
    run: cd /home/learner/lab/undo-and-recovery/bad-index/day && git log --oneline -1 && git status --short
    expect: |
      e709e20 Note the gate hour
       M yard.md
      ?? night.md
  - name: The edit is there as an unstaged change
    run: cd /home/learner/lab/undo-and-recovery/bad-index/day && cat night.md && git diff --stat
    expect: |
      Night loaves: 20
       yard.md | 1 +
       1 file changed, 1 insertion(+)
solution: |
  cd /home/learner/lab/undo-and-recovery/bad-index/day
  git log --oneline -1
  rm -f .git/index
  git read-tree HEAD
  git status --short
```

```task
id: remote-restore-the-missing-object
title: Write a missing object back from a clone
goal: |
  In `~/lab/undo-and-recovery/missing-object/day` one object has gone from the object store, and the repository looks healthy until you ask for a file out of a commit.

  Find out what is missing, get it from the `backup` clone beside it, and write it back into `day`, so that `git fsck --full` reports nothing and `git cat-file -p main:oven.md` prints the oven list.

  Do not clone again and do not touch the working directory.
hints:
  - 'git fsck --full names the object; git ls-tree main says which path it is.'
  - 'git cat-file <type> <id> prints an object raw, which is what you want to pipe.'
  - 'git hash-object -w -t blob --stdin writes what it reads and prints the id it wrote.'
setup: |
  REMOTE_DIR=/home/learner/lab/undo-and-recovery/missing-object
  REMOTE_SHAPE=damaged
  @include shared/remote-start.sh
checks:
  - name: The file comes out of the commit again
    run: cd /home/learner/lab/undo-and-recovery/missing-object/day && git cat-file -p main:oven.md
    expect: |
      Deck oven: 40 minutes
  - name: The repository is whole, with its history unchanged
    run: cd /home/learner/lab/undo-and-recovery/missing-object/day && git log --oneline | wc -l && git fsck --full | wc -l
    expect: |
      3
      0
solution: |
  cd /home/learner/lab/undo-and-recovery/missing-object/day
  git fsck --full
  git ls-tree main
  git -C ../backup cat-file -t a933bd8988a22dd64b2fa2b7ad81e76ae86aba6a
  git -C ../backup cat-file blob a933bd8988a22dd64b2fa2b7ad81e76ae86aba6a | git hash-object -w -t blob --stdin
  git fsck --full
  git cat-file -p main:oven.md
```
