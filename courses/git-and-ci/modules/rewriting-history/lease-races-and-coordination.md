---
id: lease-races-and-coordination
title: Lease races and coordinated rewrites
summary: "Pushing a rewritten branch means replacing what is on the server, and the only question that matters is whether anybody else got there first. --force answers it by not asking. --force-with-lease answers it by comparing the server's ref with what you last saw — which is exactly as trustworthy as your last fetch, so this lesson also breaks it, fixes it with an explicit lease and with --force-if-includes, and then locks the branch from the server side."
minutes: 50
objectives:
  - "Reproduce a rewritten branch being rejected as a non-fast-forward and understand why"
  - "Push a rewrite with git push --force-with-lease and say what the lease compared"
  - "Watch a stale lease stop a push that would have destroyed somebody else's commit"
  - "Show that a plain fetch makes the default lease pass again, and defeat that with an explicit expected value"
  - "Use --force-if-includes to require that your branch actually contains what the server has"
  - "Refuse rewrites from the server side with receive.denyNonFastForwards"
sources:
  - title: "git-push, --force-with-lease and --force-if-includes"
    url: https://git-scm.com/docs/git-push#Documentation/git-push.txt---force-with-leaseltrefnamegtltexpectgt
  - title: "git-config, receive.denyNonFastForwards"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-receivedenyNonFastForwards
resources:
  - title: "git-push, the output format"
    url: https://git-scm.com/docs/git-push#_output
    kind: reference
    note: "What the flag characters and the reasons in brackets mean on each line of a push report."
---

## The one question a force push should ask

A rewritten branch cannot be pushed normally. The new tip is not a descendant of the old one, so the push is a non-fast-forward and the server refuses it — which is the right default, because accepting it would make commits unreachable.

Forcing it through is sometimes correct: a topic branch you rewrote on purpose has to be replaced on the server eventually. The danger is not the rewrite, it is the gap between looking at the branch and pushing over it. If somebody pushed in that gap, a force push throws their work away without a word.

Everything in this lesson is about closing that gap. Two clones of one repository is enough to see all of it.

```console runnable
$ mkdir -p ~/lab/rewriting-history/lease

$ cd ~/lab/rewriting-history/lease

$ git init -q --bare -b main yard.git

$ git clone -q yard.git day
warning: You appear to have cloned an empty repository.

$ cd day

$ git config set --local user.name "Day Baker"

$ git config set --local user.email day@example.com

$ printf 'The yard opens at five.\n' > yard.md

$ git add yard.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Start the yard book'

$ git push -q -u origin main

$ git switch -c topic
Switched to a new branch 'topic'

$ printf 'Deliveries leave at six.\n' >> yard.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -a -m 'Note the delivery window'

$ git push -u origin topic
To /home/learner/lab/rewriting-history/lease/yard.git
 * [new branch]      topic -> topic
branch 'topic' set up to track 'origin/topic'.

$ cd ..

$ git clone -q yard.git night

$ cd night

$ git config set --local user.name "Night Baker"

$ git config set --local user.email night@example.com

$ git switch topic
Switched to a new branch 'topic'
branch 'topic' set up to track 'origin/topic'.

$ git log --oneline
b6e714d Note the delivery window
2f5f3fb Start the yard book

$ cd ../day
```

A bare repository, a clone for each baker, and one commit on `topic` that both of them have.

## A rewrite, and the refusal

```console runnable
$ git commit -q --amend -m 'Note the delivery window and the gate code'

$ git log --oneline
3aeba54 Note the delivery window and the gate code
2f5f3fb Start the yard book

$ git log --oneline -1 origin/topic
b6e714d Note the delivery window

$ git push origin topic
To /home/learner/lab/rewriting-history/lease/yard.git
 ! [rejected]        topic -> topic (non-fast-forward)
error: failed to push some refs to '/home/learner/lab/rewriting-history/lease/yard.git'
hint: Updates were rejected because the tip of your current branch is behind
hint: its remote counterpart. If you want to integrate the remote changes,
hint: use 'git pull' before pushing again.
hint: See the 'Note about fast-forwards' in 'git push --help' for details.
```

The amend produced a new commit with a new hash, so `topic` here and `topic` on the server have diverged. The push is refused as a non-fast-forward, with a hint that assumes the usual cause, which is being out of date rather than having rewritten anything.

## The lease

```console runnable
$ git push --force-with-lease origin topic
To /home/learner/lab/rewriting-history/lease/yard.git
 + b6e714d...3aeba54 topic -> topic (forced update)

$ git log --oneline -1 origin/topic
3aeba54 Note the delivery window and the gate code

$ git status -sb
## topic...origin/topic
```

`--force-with-lease` is a conditional force. The condition is: the branch on the server is still at the value my remote-tracking ref says it is. Here `origin/topic` said the original commit, the server agreed, and the push went through, reporting a forced update with both hashes.

That is the whole mechanism, and it is worth being precise about it, because `origin/topic` is not a live view of the server. It is a cached value, updated only when this clone last fetched. The lease is therefore a statement about your knowledge, not about the server.

## Somebody else was working

```console runnable
$ cd ../night

$ git fetch
From /home/learner/lab/rewriting-history/lease/yard
 + b6e714d...3aeba54 topic      -> origin/topic  (forced update)

$ git status -sb
## topic...origin/topic [ahead 1, behind 1]

$ git log --oneline -1
b6e714d Note the delivery window

$ git log --oneline -1 origin/topic
3aeba54 Note the delivery window and the gate code

$ git reset --hard origin/topic
HEAD is now at 3aeba54 Note the delivery window and the gate code

$ printf 'Night loaves: 20\n' > night.md

$ git add night.md

$ GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' git commit -q -m 'Add the night loaves list'

$ git push origin topic
To /home/learner/lab/rewriting-history/lease/yard.git
   3aeba54..13d50db  topic -> topic

$ cd ../day
```

The night baker's clone had the original commit, which has just been rewritten under them. Their fetch reports a forced update, their status says they have diverged, and since they had nothing of their own on the branch yet, a hard reset onto the new `origin/topic` puts them on the rewritten history. With work of their own they would have had to replay it, with a rebase onto the new tip.

Then they commit and push, and the shared branch moves on.

```console runnable
$ git log --oneline -1 origin/topic
3aeba54 Note the delivery window and the gate code

$ git commit -q --amend -m 'Note the delivery window and the gate number'

$ git push --force-with-lease origin topic
To /home/learner/lab/rewriting-history/lease/yard.git
 ! [rejected]        topic -> topic (stale info)
error: failed to push some refs to '/home/learner/lab/rewriting-history/lease/yard.git'
```

Back in the day baker's clone, nothing about that is known. The amend goes through locally and the push is rejected with `stale info`: the server's `topic` is no longer where `origin/topic` said it would be.

That rejection is the entire point of the lease. A plain `--force` would have deleted the night loaves commit from the branch, and nothing would have said so.

## The trap

```console runnable
$ seen=$(git rev-parse origin/topic)

$ git fetch
From /home/learner/lab/rewriting-history/lease/yard
   3aeba54..13d50db  topic      -> origin/topic

$ git log --oneline -1 origin/topic
13d50db Add the night loaves list

$ git push --dry-run --force-with-lease origin topic
To /home/learner/lab/rewriting-history/lease/yard.git
 + 13d50db...1c4bb9e topic -> topic (forced update)

$ git push --dry-run --force-with-lease=refs/heads/topic:$seen origin topic
To /home/learner/lab/rewriting-history/lease/yard.git
 ! [rejected]        topic -> topic (stale info)
error: failed to push some refs to '/home/learner/lab/rewriting-history/lease/yard.git'
```

A fetch updates `origin/topic`. The push that was correctly rejected a moment ago is now accepted, and nothing has changed about the situation: the day baker still has not looked at the night baker's commit, still does not have it in their branch, and the force push would still destroy it.

Any fetch does this — an explicit one, a `git pull`, a background fetch from an editor, a prompt that shows the ahead and behind counts. The default lease trusts a cache that other tools refresh behind you.

The fix is to say what you actually saw. `--force-with-lease=<ref>:<expected>` names the value the server must have, and a value captured before that fetch is rejected properly.

```console runnable
$ git push --force-with-lease --force-if-includes origin topic
To /home/learner/lab/rewriting-history/lease/yard.git
 ! [rejected]        topic -> topic (remote ref updated since checkout)
error: failed to push some refs to '/home/learner/lab/rewriting-history/lease/yard.git'
hint: Updates were rejected because the tip of the remote-tracking branch has
hint: been updated since the last checkout. If you want to integrate the
hint: remote changes, use 'git pull' before pushing again.
hint: See the 'Note about fast-forwards' in 'git push --help' for details.
```

`--force-if-includes` is the version that does not need you to remember a hash. It asks a different question: does my branch contain the commit the remote-tracking ref now points at? Here it does not, so the push is rejected, with a message that says what is actually wrong.

Used together, as above, the pair is the safe default for pushing a rewrite.

## Settling it properly

```console runnable
$ git pull --rebase
warning: skipped previously applied commit 1c4bb9e
hint: use --reapply-cherry-picks to include skipped commits
hint: Disable this message with "git config set advice.skippedCherryPicks false"
Successfully rebased and updated refs/heads/topic.

$ git log --oneline
13d50db Add the night loaves list
3aeba54 Note the delivery window and the gate code
2f5f3fb Start the yard book

$ git status -sb
## topic...origin/topic

$ printf 'Gate code: 4821\n' >> yard.md

$ GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' git commit -q -a -m 'Add the gate code'

$ git push origin topic
To /home/learner/lab/rewriting-history/lease/yard.git
   13d50db..ef521bc  topic -> topic
```

The real fix for a race is not a cleverer force. It is to take what the other person did into your branch first.

`git pull --rebase` replays the local commits onto the fetched tip, and reports that it skipped one: the amended commit's change is already on the server, inside the commit the night baker built on. Git recognises that by patch, not by hash, so the duplicate is dropped. What is left is a branch that contains both people's work, with nothing to force — the next push is an ordinary fast-forward.

## Refusing rewrites from the server

```console runnable
$ git -C ../yard.git config set receive.denyNonFastForwards true

$ git commit -q --amend -m 'Add the gate code and the bell'

$ git push --force origin topic
remote: error: denying non-fast-forward refs/heads/topic (you should pull first)        
To /home/learner/lab/rewriting-history/lease/yard.git
 ! [remote rejected] topic -> topic (non-fast-forward)
error: failed to push some refs to '/home/learner/lab/rewriting-history/lease/yard.git'

$ git -C ../yard.git log --oneline -1 topic
ef521bc Add the gate code

$ git reset --hard origin/topic
HEAD is now at ef521bc Add the gate code
```

A lease is a promise the pusher chooses to make. `receive.denyNonFastForwards` in the shared repository is a rule the server enforces on everybody, and the rejection is reported by the remote rather than decided locally.

It is the right setting for a branch that must never be rewritten. Hosted services call this a protected branch, and that is all it is underneath.

## Where that leaves things

```console runnable
$ git log --oneline
ef521bc Add the gate code
13d50db Add the night loaves list
3aeba54 Note the delivery window and the gate code
2f5f3fb Start the yard book

$ git -C ../yard.git log --oneline topic
ef521bc Add the gate code
13d50db Add the night loaves list
3aeba54 Note the delivery window and the gate code
2f5f3fb Start the yard book

$ git -C ../night log --oneline -1 topic
13d50db Add the night loaves list

$ git status -sb
## topic...origin/topic
```

One shared branch holding both bakers' work, and a repository that will not accept a rewrite of it.

## What to remember

A rewritten branch is a non-fast-forward, so the server refuses it until it is forced.

`git push --force-with-lease` forces only if the server's ref still matches your remote-tracking ref. A stale lease is reported as `stale info` and is the protection working.

The lease trusts a cache. Any fetch, including one your editor runs, refreshes it and makes the default lease pass. `--force-with-lease=refs/heads/<branch>:<sha>` pins the value you actually saw, and `--force-if-includes` requires that your branch really contains what the remote-tracking ref points at.

When somebody else has pushed, integrating is better than forcing: `git pull --rebase` replays your commits and drops any whose change is already upstream.

`receive.denyNonFastForwards` in the shared repository refuses rewrites for everybody, whatever they type.

Pushing, fetching and tracking branches in general are [[remotes-and-collaboration]]. Running the shared repository itself, and the rest of what its configuration can refuse, is [[hosting-and-transports]].

```quiz
id: lease-what-is-compared
question: "What does a plain git push --force-with-lease compare?"
options:
  - text: "The branch on the server against your remote-tracking ref for it, as it stands right now"
    correct: true
  - "The branch on the server against your local branch"
  - "The commits you are pushing against the commits on the server, by patch"
  - "The server's reflog against your reflog"
explain: "The expected value defaults to the remote-tracking ref, which is a cached value from your last fetch rather than a live reading of the server."
```

```quiz
id: lease-fetch-trap
question: "Your force-with-lease push is rejected as stale. You run git fetch, look at nothing, and push again with the same command. What happens?"
options:
  - text: "It succeeds, because the fetch updated the remote-tracking ref the lease compares against"
    correct: true
  - "It is rejected again, because your branch still does not contain the new commit"
  - "It is rejected until you merge or rebase"
  - "It succeeds and keeps the other commit, because the lease merges rather than replaces"
explain: "This is the trap. The lease asks whether the server matches your cache, and a fetch makes the cache match the server. Any background fetch does the same thing without you running it."
```

```quiz
id: lease-if-includes
question: "What does --force-if-includes add?"
options:
  - text: "It requires that the commit your remote-tracking ref points at is actually reachable from the branch you are pushing"
    correct: true
  - "It includes the other side's commits in the push automatically"
  - "It turns the force push into a merge when the branches have diverged"
  - "It checks the lease against the server twice, before and after"
explain: "It is the question the default lease should have been asking: not did I once see this value, but have I taken it into my work."
```

```quiz
id: lease-deny-server
question: "What does receive.denyNonFastForwards in the shared bare repository do?"
options:
  - text: "Refuses any push that would move a branch to something that is not a descendant of its current tip, whatever options the pusher used"
    correct: true
  - "Refuses pushes from anybody without a lease"
  - "Makes every push a fast-forward by merging on the server"
  - "Only warns; the push still goes through"
explain: "The rejection comes back prefixed with remote, because the decision was made where the repository lives. That is what a protected branch is on a hosted service."
```

```task
id: lease-push-the-rewrite
title: Push a rewrite safely
goal: |
  `~/lab/rewriting-history/push/` holds a shared bare repository, `yard.git`, and two clones of it: `day` and `night`.

  In the `day` clone the delivery commit has been amended, so `topic` there has diverged from the one on the server. Nobody else has pushed.

  Get the rewritten branch onto the server, in a way that would have refused to run if somebody else had moved `topic` in the meantime.
hints:
  - 'A plain push is refused because the new tip is not a descendant of the old one.'
  - 'git push --force-with-lease pushes only while the server still matches what your clone last saw.'
  - 'git -C ../yard.git log --oneline topic reads the shared repository directly.'
setup: |
  LEASE_DIR=/home/learner/lab/rewriting-history/push
  LEASE_SHAPE=rewritten
  @include shared/lease-start.sh
checks:
  - name: The shared branch carries the rewrite
    run: cd /home/learner/lab/rewriting-history/push/day && git -C ../yard.git log --format=%s topic && git -C ../yard.git rev-list --count topic
    expect: |
      Note the delivery window and the gate code
      Start the yard book
      2
  - name: The clone agrees with the server, and the night clone is as it was
    run: cd /home/learner/lab/rewriting-history/push/day && git log --format=%s -1 origin/topic && git status -sb && git -C ../night log --format=%s -1 topic
    expect: |
      Note the delivery window and the gate code
      ## topic...origin/topic
      Note the delivery window
  - name: Nothing was added or lost
    run: cd /home/learner/lab/rewriting-history/push/day && git -C ../yard.git log --format=%s -1 topic && git log --format=%s && cat yard.md
    expect: |
      Note the delivery window and the gate code
      Note the delivery window and the gate code
      Start the yard book
      The yard opens at five.
      Deliveries leave at six.
solution: |
  cd /home/learner/lab/rewriting-history/push/day
  git log --oneline
  git log --oneline -1 origin/topic
  git push --force-with-lease origin topic
  git -C ../yard.git log --oneline topic
```

```task
id: lease-stop-the-clobber
title: Find out what the force would have destroyed
goal: |
  `~/lab/rewriting-history/race/` holds the same three repositories, and a race has happened: the `day` clone has a rewritten `topic` it has not pushed, and the `night` clone has pushed a commit of its own in the meantime.

  Try to push the rewrite with a lease, find out which commit it would have destroyed, and write that commit's subject on its own into `risk.txt` in the `day` clone.

  Do not change the shared branch, and do not change either clone's commits.
hints:
  - 'The push is rejected with two words in brackets that say why.'
  - 'A fetch brings what the server has into origin/topic without touching your own branch.'
  - 'git log --oneline origin/topic after that fetch shows what is on the server.'
setup: |
  LEASE_DIR=/home/learner/lab/rewriting-history/race
  LEASE_SHAPE=raced
  @include shared/lease-start.sh
checks:
  - name: The report names the commit at risk
    run: cd /home/learner/lab/rewriting-history/race/day && cat risk.txt
    expect: |
      Add the night loaves list
  - name: The shared branch was left alone
    run: cd /home/learner/lab/rewriting-history/race/day && wc -l < risk.txt && git -C ../yard.git log --format=%s topic && git -C ../yard.git rev-list --count topic
    expect: |
      1
      Add the night loaves list
      Note the delivery window
      Start the yard book
      3
  - name: The day clone still has its rewrite, unpushed
    run: cd /home/learner/lab/rewriting-history/race/day && git log --format=%s && wc -l < risk.txt
    expect: |
      Note the delivery window and the gate code
      Start the yard book
      1
solution: |
  cd /home/learner/lab/rewriting-history/race/day
  git push --force-with-lease origin topic
  git fetch
  git log --oneline origin/topic
  printf 'Add the night loaves list\n' > risk.txt
```

```task
id: lease-settle-the-race
title: Settle the race without losing anything
goal: |
  `~/lab/rewriting-history/settle/` holds the same race.

  Get both pieces of work onto the shared branch: the day baker's rewritten message on the delivery commit, and the night baker's loaves commit on top of it. The shared `topic` should end up with three commits and no sign of the old message.

  The night loaves commit will have to be replayed onto the rewritten history, so the push will still be a forced one — make it a leased force, from a clone that is up to date.
hints:
  - 'Fetch first, so that origin/topic is the version the server really has.'
  - 'git cherry-pick origin/topic replays the one commit you are missing on top of your rewritten branch.'
  - 'Then push with --force-with-lease; the lease now matches, because you fetched and took the commit.'
setup: |
  LEASE_DIR=/home/learner/lab/rewriting-history/settle
  LEASE_SHAPE=raced
  @include shared/lease-start.sh
checks:
  - name: The shared branch has both pieces of work
    run: cd /home/learner/lab/rewriting-history/settle/day && git -C ../yard.git log --format=%s topic && git -C ../yard.git rev-list --count topic
    expect: |
      Add the night loaves list
      Note the delivery window and the gate code
      Start the yard book
      3
  - name: The old message is gone from the shared branch
    run: cd /home/learner/lab/rewriting-history/settle/day && git -C ../yard.git log --format=%s topic | grep -c 'and the gate code'
    expect: |
      1
  - name: The day clone is in sync and has both files
    run: cd /home/learner/lab/rewriting-history/settle/day && git status -sb && ls && cat yard.md
    expect: |
      ## topic...origin/topic
      night.md
      yard.md
      The yard opens at five.
      Deliveries leave at six.
solution: |
  cd /home/learner/lab/rewriting-history/settle/day
  git fetch
  git log --oneline origin/topic
  git cherry-pick origin/topic
  git log --oneline
  git push --force-with-lease origin topic
  git -C ../yard.git log --oneline topic
```

```task
id: lease-lock-the-branch
title: Lock the branch from the server side
goal: |
  `~/lab/rewriting-history/lock/` holds the three repositories, all in sync.

  The yard has decided that `topic` in the shared repository must never be rewritten by anybody, whatever they type. Configure `yard.git` so that it refuses every non-fast-forward update.

  Then prove it from the `day` clone: amend the delivery commit so its subject reads `Note the delivery window and the gate code`, and try to force-push it. The push must fail and the shared branch must still hold the original commit.
hints:
  - 'The setting is receive.denyNonFastForwards, and it belongs in the bare repository.'
  - 'git -C ../yard.git config set <name> <value> sets it without leaving the clone.'
  - 'The rejection comes back with remote in front of it, because the server decided it.'
setup: |
  LEASE_DIR=/home/learner/lab/rewriting-history/lock
  LEASE_SHAPE=plain
  @include shared/lease-start.sh
checks:
  - name: The shared repository refuses rewrites
    run: cd /home/learner/lab/rewriting-history/lock/day && git -C ../yard.git config get receive.denyNonFastForwards && git -C ../yard.git log --format=%s topic
    expect: |
      true
      Note the delivery window
      Start the yard book
  - name: The force push did not get through
    run: cd /home/learner/lab/rewriting-history/lock/day && git log --format=%s -1 && git log --format=%s -1 origin/topic && git -C ../yard.git rev-list --count topic
    expect: |
      Note the delivery window and the gate code
      Note the delivery window
      2
  - name: The night clone never saw a rewrite
    run: cd /home/learner/lab/rewriting-history/lock/night && git log --format=%s -1 topic && git -C ../yard.git config get --local receive.denyNonFastForwards
    expect: |
      Note the delivery window
      true
solution: |
  cd /home/learner/lab/rewriting-history/lock/day
  git -C ../yard.git config set receive.denyNonFastForwards true
  git commit -q --amend -m 'Note the delivery window and the gate code'
  git push --force origin topic
  git -C ../yard.git log --oneline topic
```
