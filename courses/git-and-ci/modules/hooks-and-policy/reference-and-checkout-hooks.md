---
id: reference-and-checkout-hooks
title: "Reference transactions and deployment checkouts"
summary: "Every reference Git moves goes through a transaction, and `reference-transaction` is called three times around it: once when the change is prepared, once when it is committed, once if it is abandoned. This lesson watches that hook fire on commits, branch creation, `HEAD` itself and batched `git update-ref --stdin` runs, uses it to refuse a whole namespace, and then turns to `push-to-checkout`, the hook that lets a push update the working tree of a repository somebody is standing in."
minutes: 80
objectives:
  - "Name the three states `reference-transaction` is called with, and what each means"
  - "Read the old name, new name and reference on the hook's standard input"
  - "Batch several reference changes into one transaction with `git update-ref --stdin`"
  - "Refuse a reference change from the hook, and say which state can do it"
  - "Explain why pushing to a checked-out branch is refused, and what `updateInstead` changes"
  - "Hand the working-tree update to a `push-to-checkout` hook, and refuse from it"
sources:
  - title: "githooks(5), reference-transaction"
    url: https://git-scm.com/docs/githooks#_reference_transaction
  - title: "githooks(5), push-to-checkout"
    url: https://git-scm.com/docs/githooks#_push_to_checkout
  - title: "git-update-ref(1)"
    url: https://git-scm.com/docs/git-update-ref
resources:
  - title: "git-config(1), receive.denyCurrentBranch"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-receivedenyCurrentBranch
    kind: reference
    note: "The four values this setting takes, and what each one does to a push aimed at a checked-out branch."
  - title: "git-read-tree(1)"
    url: https://git-scm.com/docs/git-read-tree
    kind: reference
    note: "The plumbing a `push-to-checkout` hook uses to move the index and working tree together."
---

## Every reference change is a transaction

Git does not write references one at a time and hope. A command that moves one reference, or fifty, opens a transaction, prepares every change in it, and then either commits the lot or abandons the lot. `reference-transaction` is called at each of those moments, with the state as its only argument and every reference in the transaction on standard input.

That makes it the most talkative hook Git has. Nothing moves a branch, a tag or `HEAD` without it being told.

```console runnable
$ cd ~/lab/hooks-and-policy/refs

$ ls
book
policy
site

$ ls policy
create-three.txt
delete-two.txt
deploy-tree
frozen
protect-release
trace-every-ref
trace-refs

$ cd book

$ git log --oneline --decorate --all
04e96c9 (HEAD -> main) yard: start the book
```

Two repositories: `book`, where the work happens, and `site`, an ordinary clone with a working tree, standing in for a machine that serves files straight out of a checkout.

## Install the tracer

```console runnable
$ cp ../policy/trace-refs .git/hooks/reference-transaction

$ ls .git/hooks | grep -v sample
reference-transaction
```

The script prints the state, the old name, the new name and the reference for every line it is handed. It filters out the names Git keeps for its own bookkeeping; a later block puts them back.

## The three states

```console runnable
$ echo "The compost goes out on Thursday." >> yard.md

$ git commit -q -a -m "yard: note the compost day"
reference-transaction prepared: 04e96c98618d96f6f2211f7943e7be5942384af2 54fa0743cf450f2cf887b6c76761e8f47046c589 refs/heads/main
reference-transaction committed: 04e96c98618d96f6f2211f7943e7be5942384af2 54fa0743cf450f2cf887b6c76761e8f47046c589 refs/heads/main
```

One commit, one transaction, two calls. `prepared` comes when the change has been written down and locked but is not yet in force; `committed` comes when it is. The old name is where `main` was and the new name is where it now is.

The third state is `aborted`, and it arrives instead of `committed` when the transaction is abandoned. Everything that follows is a variation on those three.

## Creating a branch moves two references

```console runnable
$ git switch -q -c side
reference-transaction prepared: 0000000000000000000000000000000000000000 54fa0743cf450f2cf887b6c76761e8f47046c589 refs/heads/side
reference-transaction committed: 0000000000000000000000000000000000000000 54fa0743cf450f2cf887b6c76761e8f47046c589 refs/heads/side
reference-transaction prepared: 0000000000000000000000000000000000000000 ref:refs/heads/side HEAD
reference-transaction committed: 0000000000000000000000000000000000000000 ref:refs/heads/side HEAD

$ git switch -q main
reference-transaction prepared: 0000000000000000000000000000000000000000 ref:refs/heads/main HEAD
reference-transaction committed: 0000000000000000000000000000000000000000 ref:refs/heads/main HEAD
```

`git switch -c` did two separate transactions. The first created `refs/heads/side`, with forty zeros as the old name because the reference did not exist. The second changed `HEAD`, and its new value is not an object name at all: it is `ref:refs/heads/side`. `HEAD` is a symbolic reference, and the hook is shown exactly what is written into it.

Switching back is one transaction on `HEAD` alone, because no branch was created or moved.

## One transaction, many references

`git update-ref --stdin` reads a list of instructions and applies them as a single transaction. That is the plumbing a server or a script uses when several references have to move together or not at all.

```console runnable
$ cat ../policy/create-three.txt
create refs/heads/one HEAD
create refs/heads/two HEAD
create refs/tags/marker HEAD

$ git update-ref --stdin < ../policy/create-three.txt
reference-transaction prepared: 0000000000000000000000000000000000000000 54fa0743cf450f2cf887b6c76761e8f47046c589 refs/heads/one
reference-transaction prepared: 0000000000000000000000000000000000000000 54fa0743cf450f2cf887b6c76761e8f47046c589 refs/heads/two
reference-transaction prepared: 0000000000000000000000000000000000000000 54fa0743cf450f2cf887b6c76761e8f47046c589 refs/tags/marker
reference-transaction committed: 0000000000000000000000000000000000000000 54fa0743cf450f2cf887b6c76761e8f47046c589 refs/heads/one
reference-transaction committed: 0000000000000000000000000000000000000000 54fa0743cf450f2cf887b6c76761e8f47046c589 refs/heads/two
reference-transaction committed: 0000000000000000000000000000000000000000 54fa0743cf450f2cf887b6c76761e8f47046c589 refs/tags/marker

$ git for-each-ref --format="%(refname)"
refs/heads/main
refs/heads/one
refs/heads/side
refs/heads/two
refs/tags/marker
```

Three `prepared` lines, then three `committed` lines. That grouping is the whole point: the hook sees all three before any of them is in force, so a rule about the combination — a tag that must accompany a branch, two branches that must move together — has everything it needs at `prepared` time.

## Deleting, and the transaction that is abandoned

```console runnable
$ cat ../policy/delete-two.txt
delete refs/heads/one
delete refs/heads/two

$ git update-ref --stdin < ../policy/delete-two.txt
reference-transaction aborted: 0000000000000000000000000000000000000000 0000000000000000000000000000000000000000 refs/heads/one
reference-transaction aborted: 0000000000000000000000000000000000000000 0000000000000000000000000000000000000000 refs/heads/two
reference-transaction prepared: 0000000000000000000000000000000000000000 0000000000000000000000000000000000000000 refs/heads/one
reference-transaction prepared: 0000000000000000000000000000000000000000 0000000000000000000000000000000000000000 refs/heads/two
reference-transaction committed: 0000000000000000000000000000000000000000 0000000000000000000000000000000000000000 refs/heads/one
reference-transaction committed: 0000000000000000000000000000000000000000 0000000000000000000000000000000000000000 refs/heads/two
```

Two deletions, and three states instead of two. The `aborted` pair at the top belongs to a different transaction: Git first opens one against the packed references file, finds it has nothing to do there, and abandons it before opening the one that does the work. That is what `aborted` looks like when nothing has gone wrong, and it is why a hook must not treat `aborted` as an error worth reporting.

## Refusing a change

A non-zero exit from the hook aborts the transaction, but only while it is `prepared`. By `committed` the decision has been made and the hook is being informed, not consulted.

```console runnable
$ cp ../policy/protect-release .git/hooks/reference-transaction

$ git branch release/autumn
protect-release prepared: refs/heads/release/autumn
protect-release: release branches are made by the release manager, not here
protect-release aborted: refs/heads/release/autumn
fatal: ref updates aborted by hook

$ git branch --list "release/*" | wc -l
0

$ git branch autumn
protect-release prepared: refs/heads/autumn
protect-release committed: refs/heads/autumn
```

The branch was never created. Git reports `fatal: ref updates aborted by hook` and exits 128, and the hook is then called once more with `aborted`, so a hook that was holding something open gets a chance to let go. A branch outside the protected namespace goes through untouched.

This is the closest Git has to a general rule about references on the client side. It sees far more than `pre-commit` or `pre-push` do — fetches, resets, rebases, tag creation, anything that writes a reference — which makes it powerful and makes it easy to write one that is unbearably slow. It runs on every transaction, so it must be quick.

## The names Git keeps for itself

Put the unfiltered script in and the picture is wider.

```console runnable
$ cp ../policy/trace-every-ref .git/hooks/reference-transaction

$ git reset --hard HEAD
reference-transaction prepared: 0000000000000000000000000000000000000000 54fa0743cf450f2cf887b6c76761e8f47046c589 ORIG_HEAD
reference-transaction committed: 0000000000000000000000000000000000000000 54fa0743cf450f2cf887b6c76761e8f47046c589 ORIG_HEAD
reference-transaction prepared: 54fa0743cf450f2cf887b6c76761e8f47046c589 54fa0743cf450f2cf887b6c76761e8f47046c589 refs/heads/main
reference-transaction committed: 54fa0743cf450f2cf887b6c76761e8f47046c589 54fa0743cf450f2cf887b6c76761e8f47046c589 refs/heads/main
HEAD is now at 54fa074 yard: note the compost day
reference-transaction aborted: 0000000000000000000000000000000000000000 0000000000000000000000000000000000000000 AUTO_MERGE
reference-transaction prepared: 0000000000000000000000000000000000000000 0000000000000000000000000000000000000000 AUTO_MERGE
reference-transaction committed: 0000000000000000000000000000000000000000 0000000000000000000000000000000000000000 AUTO_MERGE
reference-transaction aborted: 0000000000000000000000000000000000000000 0000000000000000000000000000000000000000 AUTO_MERGE
reference-transaction prepared: 0000000000000000000000000000000000000000 0000000000000000000000000000000000000000 AUTO_MERGE
reference-transaction committed: 0000000000000000000000000000000000000000 0000000000000000000000000000000000000000 AUTO_MERGE
```

`ORIG_HEAD` is written by `git reset` so that the previous position can be found again. `AUTO_MERGE` is the merge machinery's scratch reference, created and removed around operations that may need it even when no merge happens. Neither begins with `refs/`, and a hook that treats everything it is handed as a branch will be badly surprised by them. Filter on the reference name, as the first script did.

## Pushing into a working tree

The second hook in this lesson exists because of a refusal. By default, a repository will not let a push move the branch somebody has checked out.

```console runnable
$ rm .git/hooks/reference-transaction

$ git push site main
remote: error: refusing to update checked out branch: refs/heads/main        
remote: error: By default, updating the current branch in a non-bare repository        
remote: is denied, because it will make the index and work tree inconsistent        
remote: with what you pushed, and will require 'git reset --hard' to match        
remote: the work tree to HEAD.        
remote: 
remote: You can set the 'receive.denyCurrentBranch' configuration variable        
remote: to 'ignore' or 'warn' in the remote repository to allow pushing into        
remote: its current branch; however, this is not recommended unless you        
remote: arranged to update its work tree to match what you pushed in some        
remote: other way.        
remote: 
remote: To squelch this message and still keep the default behaviour, set        
remote: 'receive.denyCurrentBranch' configuration variable to 'refuse'.        
To ../site
 ! [remote rejected] main -> main (branch is currently checked out)
error: failed to push some refs to '../site'
```

The message explains itself: the branch would move while the index and the working tree stayed where they were, and the person standing in that repository would find their `git status` full of changes they did not make.

## `updateInstead`

Setting `receive.denyCurrentBranch` to `updateInstead` turns that refusal into an offer: Git will accept the push *and* move the working tree with it.

```console runnable
$ git -C ../site config set receive.denyCurrentBranch updateInstead

$ git push site main
To ../site
   04e96c9..54fa074  main -> main

$ cat ../site/yard.md
The yard opens at five.
The gate is locked at nine.
The compost goes out on Thursday.

$ echo "A local note nobody committed." >> ../site/yard.md

$ echo "The flour comes on Tuesday." >> yard.md

$ git commit -q -a -m "yard: note the flour delivery"

$ git push site main
To ../site
 ! [remote rejected] main -> main (Working directory has unstaged changes)
error: failed to push some refs to '../site'

$ git -C ../site restore yard.md
```

The first push landed and the file on disk in `site` changed to match. The second was refused, because by then `site` had an uncommitted edit: `updateInstead` will only move a working tree it can move without losing anything. That safety is what makes the setting usable on a machine somebody actually works in.

## Doing the checkout yourself

`push-to-checkout` takes that job over. If the hook exists, Git calls it with the new commit and does none of the updating itself; whatever the hook leaves behind is what the repository has.

```console runnable
$ cp ../policy/deploy-tree ../site/.git/hooks/push-to-checkout

$ git push site main
deploy-tree: putting 1df9e3f42381496c9f614191927f5d5120618902 into the working tree
To ../site
   54fa074..1df9e3f  main -> main

$ cat ../site/yard.md
The yard opens at five.
The gate is locked at nine.
The compost goes out on Thursday.
The flour comes on Tuesday.
```

The hook refreshed the index and then used `git read-tree -u -m` to move the index and the working tree from the old commit to the new one in a single step. That is the plumbing version of a checkout, and it is what a deployment hook is for: a repository that serves a website out of its working tree can take a push and have the new files in place before the push command has returned.

A hook that wants the built-in behaviour as well can do its own work and then exit non-zero only on failure; what it must not do is exit zero without updating anything, because Git will believe it.

## Refusing a deployment

```console runnable
$ cp ../policy/frozen ../site/.git/hooks/push-to-checkout

$ echo "The bins go out on Friday." >> yard.md

$ git commit -q -a -m "yard: note the bin day"

$ git push site main
frozen: the site is not taking deployments today
To ../site
 ! [remote rejected] main -> main (push-to-checkout hook declined)
error: failed to push some refs to '../site'

$ git -C ../site log --oneline -1
1df9e3f yard: note the flour delivery
```

A non-zero exit refuses the push, and the branch does not move either: the `site` repository is still on the commit it had. That is the right pairing. A deployment that could not be carried out should not leave the branch claiming it was.

```console runnable
$ git log --oneline
614821c yard: note the bin day
1df9e3f yard: note the flour delivery
54fa074 yard: note the compost day
04e96c9 yard: start the book

$ git -C ../site log --oneline -1
1df9e3f yard: note the flour delivery

$ git -C ../site status --short --branch
## main...origin/main [ahead 2]
```

Four commits in `book`, three of them in `site`, and the fourth held at the door by a hook that said no.

```quiz
id: refs-states
question: "`reference-transaction` is called with `aborted`. What does that mean?"
options:
  - id: a
    text: "The hook itself failed earlier in the same transaction"
  - id: b
    text: "The transaction was abandoned and none of its changes took effect"
    correct: true
  - id: c
    text: "One of the references in it could not be written, but the others were"
  - id: d
    text: "Git is about to retry the transaction"
explanation: "`aborted` means the transaction was abandoned as a whole. It can follow a hook's own refusal, but Git also opens and abandons transactions in normal work — a deletion opens one against the packed references first — so a hook must not treat `aborted` as a sign that something went wrong."
```

```quiz
id: refs-head-value
question: "The hook reports a change to `HEAD` whose new value is `ref:refs/heads/side`. Why is it not an object name?"
options:
  - id: a
    text: "The branch has no commits yet"
  - id: b
    text: "`HEAD` is a symbolic reference, and that is what was written into it"
    correct: true
  - id: c
    text: "The hook is reading the line wrongly"
  - id: d
    text: "Object names are only shown for the `committed` state"
explanation: "`HEAD` usually holds the name of another reference rather than an object name, and the hook is shown the literal value being written. A checkout that only changes which branch is current produces exactly one transaction, on `HEAD`, with a `ref:` value."
```

```quiz
id: refs-batch
question: "`git update-ref --stdin` is given three `create` lines. How many transactions does the hook see?"
options:
  - id: a
    text: "Three, one per reference"
  - id: b
    text: "One, with all three references on standard input"
    correct: true
  - id: c
    text: "Six, a prepare and a commit for each"
  - id: d
    text: "One per reference namespace"
explanation: "`--stdin` applies the whole list as a single transaction: the hook is called once with `prepared` and once with `committed`, and each call is handed all three references. That is how a rule about a combination of references gets to see the combination."
```

```quiz
id: refs-deny
question: "Why does Git refuse, by default, a push that would move a branch checked out in the receiving repository?"
options:
  - id: a
    text: "The objects cannot be written while a working tree exists"
  - id: b
    text: "The branch would move while the index and working tree stayed behind"
    correct: true
  - id: c
    text: "Only bare repositories can receive pushes"
  - id: d
    text: "The receiving repository has no `pre-receive` hook"
explanation: "The push would succeed and leave the person in that repository with a working tree that no longer matches `HEAD`, and a `git status` full of changes they did not make. `receive.denyCurrentBranch=updateInstead` lets the push through and moves the working tree with it, as long as nothing would be lost."
```

```quiz
id: refs-ptc
question: "A `push-to-checkout` hook exits zero without touching the working tree. What happens?"
options:
  - id: a
    text: "Git updates the working tree itself, as it would without the hook"
  - id: b
    text: "The branch moves and the working tree is left stale"
    correct: true
  - id: c
    text: "The push is refused because nothing changed"
  - id: d
    text: "Git calls the hook again"
explanation: "When the hook exists, Git hands it the whole job and takes a zero exit as the work being done. The branch moves, the files do not, and the repository is left in exactly the state the default refusal was protecting it from. A hook that cannot do the update must exit non-zero."
```

## Practice

```task
id: refs-watch-a-commit
title: Watch one commit's transaction
goal: |
  In the lab's `book`, install the `trace-refs` script from the `policy` folder as the hook that sees every reference change, then add the line `The compost goes out on Thursday.` to `yard.md` and commit it with the message `yard: note the compost day`.

  Capture everything the commit printed, on both streams, into `../tx.txt`.
hints:
  - 'The hook is installed as `.git/hooks/reference-transaction`; the script is executable already.'
  - 'Commit quietly so the only lines in the file come from the hook: `git commit -q -a -m "yard: note the compost day" > ../tx.txt 2>&1`.'
  - 'One commit moves one branch, so expect two lines.'
setup: |
  RTHOOKS_DIR=/home/learner/lab/hooks-and-policy/transacting
  @include shared/refs-hooks-start.sh
checks:
  - name: Both states were reported, in order
    run: "grep -oE '^reference-transaction [a-z]+' /home/learner/lab/hooks-and-policy/transacting/tx.txt"
    expect: |
      reference-transaction prepared
      reference-transaction committed
  - name: And both were about the branch
    run: "grep -c 'refs/heads/main$' /home/learner/lab/hooks-and-policy/transacting/tx.txt"
    expect: "2"
  - name: The commit was made
    run: "cd /home/learner/lab/hooks-and-policy/transacting/book && git log -1 --format=%s"
    expect: "yard: note the compost day"
solution: |
  cd ~/lab/hooks-and-policy/transacting/book
  cp ../policy/trace-refs .git/hooks/reference-transaction
  printf '%s\n' 'The compost goes out on Thursday.' >> yard.md
  git commit -q -a -m 'yard: note the compost day' > ../tx.txt 2>&1
  cat ../tx.txt
```

```task
id: refs-one-transaction-many-refs
title: Move three references at once
goal: |
  In the lab's `book`, install the `trace-refs` script as the reference-transaction hook, then apply the instruction list in `../policy/create-three.txt` with `git update-ref --stdin`.

  Capture what the hook printed into `../batch.txt`, and afterwards write every reference in the repository, one per line, into `../refs.txt`.
hints:
  - 'The instruction file is read on standard input: `git update-ref --stdin < ../policy/create-three.txt`.'
  - 'Send both streams to the file: `> ../batch.txt 2>&1`.'
  - '`git for-each-ref --format="%(refname)" > ../refs.txt` lists them all afterwards.'
setup: |
  RTHOOKS_DIR=/home/learner/lab/hooks-and-policy/batching
  @include shared/refs-hooks-start.sh
checks:
  - name: All three were prepared together
    run: "grep -c '^reference-transaction prepared' /home/learner/lab/hooks-and-policy/batching/batch.txt"
    expect: "3"
  - name: And all three were committed together
    run: "grep -c '^reference-transaction committed' /home/learner/lab/hooks-and-policy/batching/batch.txt"
    expect: "3"
  - name: The references are there
    run: "cat /home/learner/lab/hooks-and-policy/batching/refs.txt"
    expect: |
      refs/heads/main
      refs/heads/one
      refs/heads/two
      refs/tags/marker
solution: |
  cd ~/lab/hooks-and-policy/batching/book
  cp ../policy/trace-refs .git/hooks/reference-transaction
  git update-ref --stdin < ../policy/create-three.txt > ../batch.txt 2>&1
  git for-each-ref --format='%(refname)' > ../refs.txt
  cat ../batch.txt ../refs.txt
```

```task
id: refs-protect-a-namespace
title: Keep a namespace out of this repository
goal: |
  In the lab's `book`, install the `protect-release` script from the `policy` folder as the reference-transaction hook, then try to create a branch called `release/autumn`.

  Capture everything that attempt printed, on both streams, into `../refused.txt`, and afterwards record how many branches under `release/` exist in `../count.txt`.
hints:
  - 'The hook is installed as `.git/hooks/reference-transaction`.'
  - '`git branch release/autumn > ../refused.txt 2>&1` catches both the hook and Git''s own message.'
  - '`git branch --list "release/*" | wc -l > ../count.txt` counts what survived.'
setup: |
  RTHOOKS_DIR=/home/learner/lab/hooks-and-policy/protecting
  @include shared/refs-hooks-start.sh
checks:
  - name: The hook said why
    run: "grep -o 'release branches are made by the release manager, not here' /home/learner/lab/hooks-and-policy/protecting/refused.txt"
    expect: "release branches are made by the release manager, not here"
  - name: And Git abandoned the transaction
    run: "grep -o 'ref updates aborted by hook' /home/learner/lab/hooks-and-policy/protecting/refused.txt"
    expect: "ref updates aborted by hook"
  - name: No release branch was created
    run: "cat /home/learner/lab/hooks-and-policy/protecting/count.txt"
    expect: "0"
solution: |
  cd ~/lab/hooks-and-policy/protecting/book
  cp ../policy/protect-release .git/hooks/reference-transaction
  git branch release/autumn > ../refused.txt 2>&1
  git branch --list 'release/*' | wc -l > ../count.txt
  cat ../refused.txt ../count.txt
```

```task
id: refs-deploy-by-push
title: Deploy a commit by pushing it
goal: |
  In the lab, set `site` so that a push to its current branch updates its working tree, and install the `deploy-tree` script from the `policy` folder as the hook that does that updating.

  Then, in `book`, add the line `The flour comes on Tuesday.` to `yard.md`, commit it with the message `yard: note the flour delivery`, and push `main` to the `site` remote, capturing everything the push printed into `../deploy.txt`.
hints:
  - 'The setting belongs on the receiving side: `git -C ../site config set receive.denyCurrentBranch updateInstead`.'
  - '`site` is an ordinary repository, so its hooks are in `../site/.git/hooks/push-to-checkout`.'
  - 'The remote is already there, named `site`: `git push site main > ../deploy.txt 2>&1`.'
setup: |
  RTHOOKS_DIR=/home/learner/lab/hooks-and-policy/deploying
  @include shared/refs-hooks-start.sh
checks:
  - name: The hook did the checkout
    run: "grep -o 'into the working tree' /home/learner/lab/hooks-and-policy/deploying/deploy.txt"
    expect: "into the working tree"
  - name: The file on disk in site has the new line
    run: "tail -1 /home/learner/lab/hooks-and-policy/deploying/site/yard.md"
    expect: "The flour comes on Tuesday."
  - name: And site is on the new commit
    run: "cd /home/learner/lab/hooks-and-policy/deploying/site && git log -1 --format=%s"
    expect: "yard: note the flour delivery"
solution: |
  cd ~/lab/hooks-and-policy/deploying/book
  git -C ../site config set receive.denyCurrentBranch updateInstead
  cp ../policy/deploy-tree ../site/.git/hooks/push-to-checkout
  printf '%s\n' 'The flour comes on Tuesday.' >> yard.md
  git commit -q -a -m 'yard: note the flour delivery'
  git push site main > ../deploy.txt 2>&1
  cat ../deploy.txt
```

What a reference is, where it is stored and how a transaction reaches the disk is [[refs-and-storage]]; the settings a receiving repository applies before any hook of yours runs are [[hosting-and-transports]].
