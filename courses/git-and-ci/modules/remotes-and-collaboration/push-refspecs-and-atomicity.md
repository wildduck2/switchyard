---
id: push-refspecs-and-atomicity
title: Push refspecs and atomicity
summary: "Pushing is the same refspec machinery as fetching with the ends swapped, and a server is allowed to say no. This lesson rehearses a push with --dry-run, sends a branch under a different name, watches a hook reject one ref while another lands, repeats it with --atomic so nothing lands, publishes tags with --follow-tags and --tags, pushes to a ref that is not a branch, and deletes remote branches in both spellings."
minutes: 55
objectives:
  - "Rehearse a push with --dry-run and prove nothing reached the server"
  - "Push a local branch to a remote branch of a different name with an explicit refspec"
  - "Read a push rejection produced by a server-side hook"
  - "Explain what a partial push leaves behind and prevent it with --atomic"
  - "Publish tags deliberately with --follow-tags and with --tags, and say how they differ"
  - "Push to a ref outside refs/heads"
  - "Delete a remote branch with --delete and with the empty-source refspec"
sources:
  - title: "git-push, the refspec and OPTIONS sections"
    url: https://git-scm.com/docs/git-push
  - title: "git-push, the --atomic option"
    url: https://git-scm.com/docs/git-push#Documentation/git-push.txt---atomic
  - title: "Pro Git, Tagging: sharing tags"
    url: https://git-scm.com/book/en/v2/Git-Basics-Tagging#_sharing_tags
resources:
  - title: "githooks, the update hook"
    url: https://git-scm.com/docs/githooks#update
    kind: reference
    note: "What the server runs per ref, and why a rejection names one ref at a time."
  - title: "git-config, the receive.denyDeleteCurrent setting"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-receivedenyDeleteCurrent
    kind: reference
    note: "The built-in refusal that fires before any hook when you delete the branch HEAD points at."
---

## Pushing is a refspec, read the other way round

A push uses the same `+<source>:<destination>` refspec as a fetch, with the ends swapped: the source is a ref in your repository, the destination is a ref on the server. Everything else follows from that — a branch can land under another name, a push can target a ref that is not a branch at all, and an empty source means delete.

The lab's server has an opinion, which is the second half of the lesson. It runs an `update` hook, and that hook refuses one class of branch.

```console runnable
$ git branch -vv
* main           e709e20 [origin/main] Note the gate hour
  specials       72607aa Start the specials board
  wip/experiment 412fb2e Try a longer prove

$ git tag
scratch
v1
v2

$ git ls-remote origin
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	HEAD
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/heads/main
edb3f1f82707a156392f5c639380d31693f35cfd	refs/tags/v1
aeb0449fb740e20ba15bd1254d4b85486a1bc5a5	refs/tags/v1^{}

$ cat ../yard.git/hooks/update
#!/bin/sh
# Called once per ref being updated, with the ref name, the old value and the new value.
# A non-zero exit rejects that one ref; the rest of the push still lands unless --atomic is used.
ref=$1
case "$ref" in
  refs/heads/wip/*)
    echo "branches under wip/ are not accepted on this server" >&2
    exit 1
    ;;
esac
exit 0
```

The clone has three local branches. Only `main` has an upstream, in brackets; `specials` and `wip/experiment` have never been pushed. There are three tags locally — `v1`, which came with the clone, plus `v2` and `scratch`, which were made here.

`git ls-remote origin` is the server's side of the story: `HEAD`, one branch, and the tag `v1` listed twice. The second line for a tag, the one ending in `^{}`, is the **peeled** value: the first line gives the id of the tag object itself, the peeled line gives the commit that tag object points at. A tag with two lines is annotated; one with a single line is lightweight. That distinction decides which tags `--follow-tags` will send later.

The hook is a short shell script the server runs once per ref being pushed, with the ref name, the old value and the new value as arguments. It rejects anything under `refs/heads/wip/`, and exits 0 for everything else. A non-zero exit rejects that one ref. Server-side policy of this kind is the subject of [[hooks-and-policy]]; here it is scenery, and the point is how `git push` reports being told no.

## Rehearsing

```console runnable
$ git push --dry-run origin specials
To file:///home/learner/lab/remotes-and-collaboration/pushing/yard.git
 * [new branch]      specials -> specials

$ git ls-remote --heads origin
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/heads/main
```

`git push --dry-run origin specials` prints the push it would perform: the destination URL on the first line, then one line per ref. `* [new branch] specials -> specials` reads as: the destination does not exist yet, the source is the local branch `specials`, and it would be created under that name on the server.

`git ls-remote --heads origin` is the proof that nothing happened — the server still has only `main`. A dry run is worth the keystrokes on any push you have not run before, because the per-ref lines name exactly what will be created, updated, deleted or refused.

The short name for the destination comes from a guess. `git push origin specials` has no colon, so Git applies `push.default`, which is `simple` out of the box: push the current branch to a branch of the same name, and refuse if the names do not agree with the upstream. With an argument naming a branch, the same-name rule is what produces `specials -> specials`.

## Pushing for real, and under another name

```console runnable
$ git push origin specials
To file:///home/learner/lab/remotes-and-collaboration/pushing/yard.git
 * [new branch]      specials -> specials

$ git ls-remote --heads origin
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/heads/main
72607aa4cbafc1382c0f2c2400e6b0c4d4a4359d	refs/heads/specials

$ git branch -vv
* main           e709e20 [origin/main] Note the gate hour
  specials       72607aa Start the specials board
  wip/experiment 412fb2e Try a longer prove
```

The real push prints the same line as the dry run, and `git ls-remote --heads origin` now lists `refs/heads/specials` at the local branch's commit.

Look at `git branch -vv` afterwards: `specials` still has no upstream. A push without `-u` publishes the branch and configures nothing, which is exactly the behaviour taken apart in the upstream lesson earlier in this module. The branch is on the server; this clone simply has no default for it.

```console runnable
$ git push origin specials:refs/heads/evening
To file:///home/learner/lab/remotes-and-collaboration/pushing/yard.git
 * [new branch]      specials -> evening

$ git ls-remote --heads origin
72607aa4cbafc1382c0f2c2400e6b0c4d4a4359d	refs/heads/evening
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/heads/main
72607aa4cbafc1382c0f2c2400e6b0c4d4a4359d	refs/heads/specials
```

With a colon, the two halves are yours to choose. `git push origin specials:refs/heads/evening` sends the commit of the local branch `specials` to a server branch called `evening`, and the output line says `specials -> evening`. Spelling the destination in full, as `refs/heads/evening`, is the habit worth keeping: an abbreviated destination that does not exist yet has to be guessed at, while a full ref name cannot be misread.

This is how you publish work under the name a team expects without renaming anything locally, and how one local branch can feed several remote branches.

## Being told no

```console runnable
$ git push origin wip/experiment
remote: branches under wip/ are not accepted on this server        
remote: error: hook declined to update refs/heads/wip/experiment        
To file:///home/learner/lab/remotes-and-collaboration/pushing/yard.git
 ! [remote rejected] wip/experiment -> wip/experiment (hook declined)
error: failed to push some refs to 'file:///home/learner/lab/remotes-and-collaboration/pushing/yard.git'
```

Every line of this has something to say.

The two `remote:` lines are output from the server, relayed to you: first the hook's own message, then Git's note that the hook declined to update `refs/heads/wip/experiment`. The trailing spaces are padding the server adds so its lines overwrite the progress display cleanly.

Then the local report: `! [remote rejected] wip/experiment -> wip/experiment (hook declined)`. The exclamation mark and `[remote rejected]` say the server refused it, and the reason in brackets says which part of the server refused. Finally `error: failed to push some refs to …` and an exit status of 1, which is what a script would see.

Nothing is wrong with the clone, and nothing has been lost. A rejected push leaves both ends exactly as they were.

## What a partial push leaves behind

A single `git push` can carry several refspecs, and by default each ref is decided on its own.

```console runnable
$ git push origin specials:refs/heads/morning wip/experiment
remote: branches under wip/ are not accepted on this server        
remote: error: hook declined to update refs/heads/wip/experiment        
To file:///home/learner/lab/remotes-and-collaboration/pushing/yard.git
 * [new branch]      specials -> morning
 ! [remote rejected] wip/experiment -> wip/experiment (hook declined)
error: failed to push some refs to 'file:///home/learner/lab/remotes-and-collaboration/pushing/yard.git'

$ git ls-remote --heads origin
72607aa4cbafc1382c0f2c2400e6b0c4d4a4359d	refs/heads/evening
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/heads/main
72607aa4cbafc1382c0f2c2400e6b0c4d4a4359d	refs/heads/morning
72607aa4cbafc1382c0f2c2400e6b0c4d4a4359d	refs/heads/specials
```

One command, two refs, two different outcomes: `morning` was created, `wip/experiment` was refused, and the command exited 1. The server is now in a state nobody asked for — half of a change that was meant to arrive together.

For two unrelated branches that hardly matters. For a release that is a branch plus a tag, or for a pair of branches that only make sense together, it matters a great deal, and the failure is easy to miss because the push did report an error.

```console runnable
$ git push --atomic origin specials:refs/heads/afternoon wip/experiment
remote: branches under wip/ are not accepted on this server        
remote: error: hook declined to update refs/heads/wip/experiment        
To file:///home/learner/lab/remotes-and-collaboration/pushing/yard.git
 ! [remote rejected] specials -> afternoon (atomic push failure)
 ! [remote rejected] wip/experiment -> wip/experiment (hook declined)
error: failed to push some refs to 'file:///home/learner/lab/remotes-and-collaboration/pushing/yard.git'

$ git ls-remote --heads origin
72607aa4cbafc1382c0f2c2400e6b0c4d4a4359d	refs/heads/evening
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/heads/main
72607aa4cbafc1382c0f2c2400e6b0c4d4a4359d	refs/heads/morning
72607aa4cbafc1382c0f2c2400e6b0c4d4a4359d	refs/heads/specials
```

`--atomic` asks the server to treat the whole push as one transaction. The hook still declines `wip/experiment`, but now the other ref is refused too, with a reason of its own: `! [remote rejected] specials -> afternoon (atomic push failure)`. `git ls-remote --heads origin` confirms that `afternoon` was never created.

Two things are worth knowing about it. The transaction happens on the server, so the server has to support it — every modern Git does, over every transport, but an old or unusual host may not, in which case the push simply behaves as it would without the flag. And `--atomic` is about all-or-nothing, not about correctness: it would have made this push leave nothing behind, but it would not have made the refused branch acceptable.

## Publishing tags

Tags are not covered by the branch refspec, which is why a push that sends commits does not send the tags on them.

```console runnable
$ git tag
scratch
v1
v2

$ git ls-remote --tags origin
edb3f1f82707a156392f5c639380d31693f35cfd	refs/tags/v1
aeb0449fb740e20ba15bd1254d4b85486a1bc5a5	refs/tags/v1^{}

$ git push --follow-tags origin main
To file:///home/learner/lab/remotes-and-collaboration/pushing/yard.git
 * [new tag]         v2 -> v2

$ git ls-remote --tags origin
edb3f1f82707a156392f5c639380d31693f35cfd	refs/tags/v1
aeb0449fb740e20ba15bd1254d4b85486a1bc5a5	refs/tags/v1^{}
d80713ec392d118047e032264f61aa5b90c8496c	refs/tags/v2
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/tags/v2^{}

$ git push --tags origin
To file:///home/learner/lab/remotes-and-collaboration/pushing/yard.git
 * [new tag]         scratch -> scratch

$ git ls-remote --tags origin
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/tags/scratch
edb3f1f82707a156392f5c639380d31693f35cfd	refs/tags/v1
aeb0449fb740e20ba15bd1254d4b85486a1bc5a5	refs/tags/v1^{}
d80713ec392d118047e032264f61aa5b90c8496c	refs/tags/v2
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/tags/v2^{}
```

Locally there are three tags; the server has only `v1`. `git push --follow-tags origin main` sends `v2` and nothing else, reporting `* [new tag] v2 -> v2`.

Two filters are at work. `--follow-tags` sends **annotated** tags only, and only those reachable from the commits being pushed. `v2` is annotated and sits on the tip of `main`, so it goes. `scratch` is lightweight — one line in `ls-remote`, no tag object — so `--follow-tags` leaves it alone no matter where it points.

`git push --tags origin` has no such judgement: it pushes every tag in the repository, and here that means `scratch` as well. The server ends up with all four lines for its two annotated tags and one line for the lightweight one.

Prefer `--follow-tags` in day-to-day work, and `push.followTags = true` if you want it always. Prefer naming the tag explicitly, as in a push of `v2` by name, when publishing a release, because then exactly one thing is published and the output says so. What a signed tag adds to this, and why releases are usually annotated, is [[signing-and-releases]].

## Pushing somewhere that is not a branch

```console runnable
$ git push origin specials:refs/review/7
To file:///home/learner/lab/remotes-and-collaboration/pushing/yard.git
 * [new reference]   specials -> refs/review/7

$ git ls-remote origin 'refs/review/*'
72607aa4cbafc1382c0f2c2400e6b0c4d4a4359d	refs/review/7
```

`git push origin specials:refs/review/7` writes a ref the server has no branch for, and the output names it differently: `* [new reference] specials -> refs/review/7`, because the destination is not under `refs/heads/`.

No clone will fetch it by accident — the default fetch refspec covers branches only, which is the point of the review namespace, and the fetch side of this arrangement was the previous lesson. This is the mechanism behind every hosted review system: your push creates a proposal ref, and the server's own rules decide what may be written there.

## Deleting what is on the server

The other clone, in `pushing-extra`, has a server carrying two branches that are finished with.

```console runnable
$ git ls-remote --heads origin
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/heads/board
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/heads/main
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/heads/old-sale

$ git branch -r
  origin/HEAD -> origin/main
  origin/board
  origin/main
  origin/old-sale

$ git push origin --delete old-sale
To file:///home/learner/lab/remotes-and-collaboration/pushing-extra/yard.git
 - [deleted]         old-sale

$ git push origin :board
To file:///home/learner/lab/remotes-and-collaboration/pushing-extra/yard.git
 - [deleted]         board

$ git ls-remote --heads origin
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/heads/main

$ git branch -r
  origin/HEAD -> origin/main
  origin/main

$ git fetch --prune
```

Both spellings delete. `git push origin --delete old-sale` says it in words; `git push origin :board` says it as a refspec with an empty source — nothing on the left, so nothing is sent, and the destination is removed. The output line is `- [deleted]` followed by the name, and `git ls-remote --heads origin` is down to `main`.

Then the detail people get wrong. `git branch -r` before the deletions listed `origin/board` and `origin/old-sale`; afterwards both are gone without any pruning, and the `git fetch --prune` prints nothing because there is nothing left to prune. A push that deletes a branch updates this clone's remote-tracking ref at the same time. Every **other** clone still has the old refs and will need the prune from the previous lesson — the clone that did the deleting is the one clone that does not.

```console runnable
$ git push origin --delete main
remote: error: By default, deleting the current branch is denied, because the next        
remote: 'git clone' won't result in any file checked out, causing confusion.        
remote: 
remote: You can set 'receive.denyDeleteCurrent' configuration variable to        
remote: 'warn' or 'ignore' in the remote repository to allow deleting the        
remote: current branch, with or without a warning message.        
remote: 
remote: To squelch this message, you can set it to 'refuse'.        
remote: error: refusing to delete the current branch: refs/heads/main        
To file:///home/learner/lab/remotes-and-collaboration/pushing-extra/yard.git
 ! [remote rejected] main (deletion of the current branch prohibited)
error: failed to push some refs to 'file:///home/learner/lab/remotes-and-collaboration/pushing-extra/yard.git'

$ git push origin --delete nope
error: unable to delete 'nope': remote ref does not exist
error: failed to push some refs to 'file:///home/learner/lab/remotes-and-collaboration/pushing-extra/yard.git'
```

Two refusals close the subject. Deleting `main` is refused before any hook runs, by the server's own `receive.denyDeleteCurrent` rule: deleting the branch `HEAD` points at would leave a clone with nothing checked out. The server explains itself at length, names the setting that would allow it, and the local report is `! [remote rejected] main (deletion of the current branch prohibited)`.

Deleting a branch that is not there fails locally, before anything is sent: `error: unable to delete 'nope': remote ref does not exist`. Both exit 1.

## Where this leaves the server

```console runnable
$ git ls-remote origin
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	HEAD
72607aa4cbafc1382c0f2c2400e6b0c4d4a4359d	refs/heads/evening
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/heads/main
72607aa4cbafc1382c0f2c2400e6b0c4d4a4359d	refs/heads/morning
72607aa4cbafc1382c0f2c2400e6b0c4d4a4359d	refs/heads/specials
72607aa4cbafc1382c0f2c2400e6b0c4d4a4359d	refs/review/7
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/tags/scratch
edb3f1f82707a156392f5c639380d31693f35cfd	refs/tags/v1
aeb0449fb740e20ba15bd1254d4b85486a1bc5a5	refs/tags/v1^{}
d80713ec392d118047e032264f61aa5b90c8496c	refs/tags/v2
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/tags/v2^{}

$ git branch -vv
* main           e709e20 [origin/main] Note the gate hour
  specials       72607aa Start the specials board
  wip/experiment 412fb2e Try a longer prove
```

The server now has the branches that were pushed — `evening`, `morning` and `specials` — plus `main`, a review ref, and all the tags. The clone is unchanged: three local branches, one upstream, nothing merged, nothing rewritten.

That asymmetry is the summary of the lesson. A push changes the other end, not this one; what it changes is decided by refspecs you can spell out in full; whether it is allowed is decided by the server; and whether a multi-ref push is all-or-nothing is decided by one flag.

```quiz
id: push-refspec-direction
question: "In git push origin specials:refs/heads/evening, which is which?"
options:
  - text: "specials is the local source, refs/heads/evening is the destination on the server"
    correct: true
  - "specials is the remote source, refs/heads/evening is the local destination"
  - "Both name the same branch, written twice for clarity"
  - "specials is the remote-tracking ref and refs/heads/evening the branch it follows"
explain: "A push refspec is source:destination with the source in your repository, which is the fetch refspec read the other way round."
```

```quiz
id: push-atomic
question: "A push of two branches is refused for one of them. Without --atomic, what is on the server?"
options:
  - text: "The branch that was accepted, and not the one that was refused"
    correct: true
  - "Neither, because the push exited non-zero"
  - "Both, with the refused one marked"
  - "Neither, unless the server runs an update hook"
explain: "Each ref is decided on its own by default, so a push can half-succeed and still report an error. --atomic makes the server apply all the refs or none."
```

```quiz
id: push-follow-tags
question: "What does --follow-tags push?"
options:
  - text: "Annotated tags that are reachable from the commits being pushed"
    correct: true
  - "Every tag in the repository"
  - "Every tag that the server does not have yet"
  - "Lightweight tags only, since annotated ones carry their own object"
explain: "--tags pushes all of them. --follow-tags is the narrower one: annotated only, and only those reachable from what is being pushed."
```

```quiz
id: push-delete-spelling
question: "Which of these deletes the branch board on the server?"
options:
  - text: "git push origin :board"
    correct: true
  - "git push origin board:"
  - "git push --prune origin board"
  - "git branch -d origin/board"
explain: "An empty source means nothing is sent and the destination is removed. git push origin --delete board is the same thing spelled out."
```

```task
id: push-publish-under-another-name
title: Publish a branch under the name the team expects
goal: |
  In `~/lab/remotes-and-collaboration/under-another-name/day` the local branch `specials` has never been pushed, and the server expects that work to appear as a branch called `board`.

  Publish it as `board` in one push, with the destination spelled out in full. Do not rename the local branch, and do not create any other branch on the server.
hints:
  - 'The refspec is source:destination, and the destination may be written as refs/heads/board.'
  - 'git push --dry-run first will tell you what the push would do.'
  - 'Nothing needs to be renamed or checked out locally.'
setup: |
  PUSH_DIR=/home/learner/lab/remotes-and-collaboration/under-another-name
  PUSH_SHAPE=plain
  @include shared/push-start.sh
checks:
  - name: The server has board and nothing else new
    run: cd /home/learner/lab/remotes-and-collaboration/under-another-name/day && git ls-remote --heads origin | cut -f2
    expect: |
      refs/heads/board
      refs/heads/main
  - name: It holds the work from specials
    run: cd /home/learner/lab/remotes-and-collaboration/under-another-name/day && git ls-remote origin refs/heads/board | cut -f1 && git rev-parse specials
    expect: |
      72607aa4cbafc1382c0f2c2400e6b0c4d4a4359d
      72607aa4cbafc1382c0f2c2400e6b0c4d4a4359d
solution: |
  cd /home/learner/lab/remotes-and-collaboration/under-another-name/day
  git push --dry-run origin specials:refs/heads/board
  git push origin specials:refs/heads/board
  git ls-remote --heads origin
```

```task
id: push-all-or-nothing
title: Make the refused push leave nothing behind
goal: |
  In `~/lab/remotes-and-collaboration/all-or-nothing/day` the server refuses branches under `wip/`, and both `specials` and `wip/experiment` are waiting to be published.

  Try to publish both in a single push, in the form that leaves the server untouched when one ref is refused. Then publish the acceptable one on its own, as a branch called `evening`.
hints:
  - 'A push takes more than one refspec, separated by spaces.'
  - 'The flag that makes the whole push one transaction is --atomic.'
  - 'The second push is an ordinary explicit refspec.'
setup: |
  PUSH_DIR=/home/learner/lab/remotes-and-collaboration/all-or-nothing
  PUSH_SHAPE=plain
  @include shared/push-start.sh
checks:
  - name: Only the accepted branch is on the server
    run: cd /home/learner/lab/remotes-and-collaboration/all-or-nothing/day && git ls-remote --heads origin | cut -f2
    expect: |
      refs/heads/evening
      refs/heads/main
  - name: The refused branch never landed under any name
    run: cd /home/learner/lab/remotes-and-collaboration/all-or-nothing/day && git ls-remote origin refs/heads/evening | cut -f1 && git ls-remote origin 'refs/heads/wip/*' | wc -l
    expect: |
      72607aa4cbafc1382c0f2c2400e6b0c4d4a4359d
      0
solution: |
  cd /home/learner/lab/remotes-and-collaboration/all-or-nothing/day
  git push --atomic origin specials:refs/heads/evening wip/experiment
  git ls-remote --heads origin
  git push origin specials:refs/heads/evening
  git ls-remote --heads origin
```

```task
id: push-publish-the-annotated-tag
title: Publish the release tag and not the scratch one
goal: |
  In `~/lab/remotes-and-collaboration/tagging/day` there are three tags: `v1` is already on the server, `v2` is annotated and marks the tip of `main`, and `scratch` is a lightweight tag that must stay local.

  Publish `v2` to the server without publishing `scratch`.
hints:
  - 'One option sends annotated tags reachable from what is being pushed; another sends every tag.'
  - 'Naming the tag on the command line also works, and publishes exactly one thing.'
  - 'An annotated tag shows two lines in git ls-remote: the tag object and its peeled commit.'
setup: |
  PUSH_DIR=/home/learner/lab/remotes-and-collaboration/tagging
  PUSH_SHAPE=plain
  @include shared/push-start.sh
checks:
  - name: v2 is on the server and scratch is not
    run: cd /home/learner/lab/remotes-and-collaboration/tagging/day && git ls-remote --tags origin | cut -f2
    expect: |
      refs/tags/v1
      refs/tags/v1^{}
      refs/tags/v2
      refs/tags/v2^{}
  - name: The tag object itself was sent, not just a commit
    run: cd /home/learner/lab/remotes-and-collaboration/tagging/day && git ls-remote origin refs/tags/v2 | head -1 | cut -f1 && git cat-file -t v2
    expect: |
      d80713ec392d118047e032264f61aa5b90c8496c
      tag
solution: |
  cd /home/learner/lab/remotes-and-collaboration/tagging/day
  git ls-remote --tags origin
  git push --follow-tags origin main
  git ls-remote --tags origin
```

```task
id: push-delete-the-finished-branch
title: Delete a finished branch on the server
goal: |
  In `~/lab/remotes-and-collaboration/finished/day` the server carries two extra branches, `board` and `old-sale`. The sale is over.

  Delete `old-sale` on the server, leaving `board` and `main` alone, and make sure this clone no longer lists a remote-tracking branch for it.
hints:
  - 'Deleting is a push with an empty source, or the --delete option.'
  - 'Do not delete the local remote-tracking ref by hand first; the push updates it.'
  - 'git ls-remote --heads origin is the server side; git branch -r is this clone.'
setup: |
  PUSH_DIR=/home/learner/lab/remotes-and-collaboration/finished
  PUSH_SHAPE=extra
  @include shared/push-start.sh
checks:
  - name: The branch is gone from the server
    run: cd /home/learner/lab/remotes-and-collaboration/finished/day && git ls-remote --heads origin | cut -f2
    expect: |
      refs/heads/board
      refs/heads/main
  - name: And gone from this clone's remote-tracking refs
    run: cd /home/learner/lab/remotes-and-collaboration/finished/day && git for-each-ref --format='%(refname)' refs/remotes/origin
    expect: |
      refs/remotes/origin/HEAD
      refs/remotes/origin/board
      refs/remotes/origin/main
solution: |
  cd /home/learner/lab/remotes-and-collaboration/finished/day
  git ls-remote --heads origin
  git push origin --delete old-sale
  git ls-remote --heads origin
  git branch -r
```
