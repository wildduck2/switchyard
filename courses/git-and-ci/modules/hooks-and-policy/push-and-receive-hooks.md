---
id: push-and-receive-hooks
title: "Push and receive hooks"
summary: "One push runs five hooks: one on the machine sending and four on the machine receiving. This lesson sets up a bare repository as a server on the same machine, installs all five as tracers, and reads what each is handed — the four-field lines `pre-push` gets on standard input, the three-field lines `pre-receive` and `post-receive` get, the three arguments `update` gets once per ref — then refuses a single ref, refuses a whole push, refuses before anything leaves, and sends an option along with a push."
minutes: 85
objectives:
  - "Name the five hooks a push runs and which end of the connection each one runs on"
  - "Read the four fields `pre-push` receives and the three `pre-receive` receives"
  - "Refuse one ref with `update` and a whole push with `pre-receive`, and tell the two apart"
  - "Explain what `GIT_QUARANTINE_PATH` holds and when it is absent"
  - "Say what `--no-verify` can and cannot skip on a push"
  - "Send and read push options with `--push-option` and `receive.advertisePushOptions`"
sources:
  - title: "githooks(5), pre-push"
    url: https://git-scm.com/docs/githooks#_pre_push
  - title: "githooks(5), pre-receive, update, post-receive, post-update"
    url: https://git-scm.com/docs/githooks#pre-receive
  - title: "git-receive-pack(1)"
    url: https://git-scm.com/docs/git-receive-pack
resources:
  - title: "git-push(1), --push-option"
    url: https://git-scm.com/docs/git-push#Documentation/git-push.txt---push-optionltoptiongt
    kind: reference
    note: "How options are sent, and what the receiving end must advertise before they are accepted."
  - title: "git-config(1), receive.*"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-receivedenyCurrentBranch
    kind: reference
    note: "The server-side settings that reject pushes before any hook of yours is consulted."
---

## Five hooks, two machines

A push is the only Git operation where hooks run on two computers at once. One runs where the push starts, and can stop it before a single byte leaves. Four run where the push lands, and they are the only hooks in Git that a person pushing cannot skip, edit or disable, because they live on the other machine.

The lab has a bare repository standing in for a server. It is a directory on the same machine, which changes nothing about the hooks: `git push` runs `git receive-pack` at the far end whether the far end is across a network or across the disk.

```console runnable
$ cd ~/lab/hooks-and-policy/pushing

$ ls
book
policy
server.git

$ ls policy
closed-for-the-night
no-wip
show-push-options
stay-home
trace-post-receive
trace-post-update
trace-pre-push
trace-pre-receive
trace-update

$ cd book

$ git log --oneline --decorate --all
8db5e00 (wip) yard: half an idea
3ee257b (side) yard: list the stalls
04e96c9 (HEAD -> main) yard: start the book

$ git remote -v
origin	../server.git (fetch)
origin	../server.git (push)
```

Nine scripts, a bare `server.git` with no commits in it yet, and a `book` whose `origin` is that server.

## Install all five

Four go into the server's `hooks` folder and one into the client's.

```console runnable
$ for h in pre-receive update post-receive post-update; do cp ../policy/trace-$h ../server.git/hooks/$h; done

$ cp ../policy/trace-pre-push .git/hooks/pre-push

$ ls ../server.git/hooks | grep -v sample
post-receive
post-update
pre-receive
update
```

The server's hooks are not in `.git/hooks`, because a bare repository has no `.git`: the repository *is* the directory, so its hooks are in `server.git/hooks`.

## One push, from both sides

```console runnable
$ git push -u origin main
pre-push: remote origin at ../server.git
pre-push:   refs/heads/main 04e96c98618d96f6f2211f7943e7be5942384af2 -> refs/heads/main 0000000000000000000000000000000000000000
remote: pre-receive: one run for the whole push        
remote: pre-receive:   0000000000000000000000000000000000000000 04e96c98618d96f6f2211f7943e7be5942384af2 refs/heads/main        
remote: pre-receive: new objects are held in /home/learner/lab/hooks-and-policy/pushing/server.git/./objects/tmp_objdir-incoming-dQKB7r        
remote: update: refs/heads/main from 0000000000000000000000000000000000000000 to 04e96c98618d96f6f2211f7943e7be5942384af2        
remote: post-receive: the refs have moved        
remote: post-receive:   0000000000000000000000000000000000000000 04e96c98618d96f6f2211f7943e7be5942384af2 refs/heads/main        
remote: post-update: updated refs/heads/main        
To ../server.git
 * [new branch]      main -> main
branch 'main' set up to track 'origin/main'.
```

Read it from the top. `pre-push` ran first, on this machine, with the remote's name and URL as arguments and one line on standard input for the ref being pushed. That line has four fields: the local ref, the object it points at here, the remote ref, and the object it points at there. The remote object is forty zeros, because `main` does not exist on the server yet.

Everything prefixed `remote:` came back from the other end. `pre-receive` ran once for the whole push, with no arguments and one line per ref on standard input: old name, new name, ref. This time the *old* name is the zeros, read from the server's point of view — the ref is being created. `update` then ran once, with the ref and the two names as three arguments. `post-receive` ran once with the same input as `pre-receive`, and `post-update` ran last with the ref names as arguments.

The quarantine line is worth stopping on. During `pre-receive` and `update`, the objects that arrived are not in the repository yet: they sit in a temporary directory whose path is in `GIT_QUARANTINE_PATH`, and they are moved in only if the push is accepted. That is what makes a rejection clean — a refused push leaves no objects behind to be garbage-collected later.

## Two refs at once

```console runnable
$ echo "The compost goes out on Thursday." >> yard.md

$ git commit -q -a -m "yard: note the compost day"

$ git push origin main side
pre-push: remote origin at ../server.git
pre-push:   refs/heads/main e952af58be9bf38071381a98dfc821b763321a58 -> refs/heads/main 04e96c98618d96f6f2211f7943e7be5942384af2
pre-push:   refs/heads/side 3ee257bdf4965f049afc24963cb3fdfaff18fdcf -> refs/heads/side 0000000000000000000000000000000000000000
remote: pre-receive: one run for the whole push        
remote: pre-receive:   04e96c98618d96f6f2211f7943e7be5942384af2 e952af58be9bf38071381a98dfc821b763321a58 refs/heads/main        
remote: pre-receive:   0000000000000000000000000000000000000000 3ee257bdf4965f049afc24963cb3fdfaff18fdcf refs/heads/side        
remote: pre-receive: new objects are held in /home/learner/lab/hooks-and-policy/pushing/server.git/./objects/tmp_objdir-incoming-2yQ7KP        
remote: update: refs/heads/main from 04e96c98618d96f6f2211f7943e7be5942384af2 to e952af58be9bf38071381a98dfc821b763321a58        
remote: update: refs/heads/side from 0000000000000000000000000000000000000000 to 3ee257bdf4965f049afc24963cb3fdfaff18fdcf        
remote: post-receive: the refs have moved        
remote: post-receive:   04e96c98618d96f6f2211f7943e7be5942384af2 e952af58be9bf38071381a98dfc821b763321a58 refs/heads/main        
remote: post-receive:   0000000000000000000000000000000000000000 3ee257bdf4965f049afc24963cb3fdfaff18fdcf refs/heads/side        
remote: post-update: updated refs/heads/main refs/heads/side        
To ../server.git
   04e96c9..e952af5  main -> main
 * [new branch]      side -> side
```

One push, two refs, and the division of labour is now plain. `pre-push`, `pre-receive` and `post-receive` each ran once and got two lines. `update` ran twice, once per ref. `post-update` ran once and got both ref names as arguments.

That is the whole difference between `pre-receive` and `update`: one sees the push, the other sees a ref. A rule about the push as a whole — "either all of this lands or none of it does" — belongs in `pre-receive`. A rule about one branch belongs in `update`.

## Deleting a branch

```console runnable
$ git push origin --delete side
pre-push: remote origin at ../server.git
pre-push:   (delete) 0000000000000000000000000000000000000000 -> refs/heads/side 3ee257bdf4965f049afc24963cb3fdfaff18fdcf
remote: pre-receive: one run for the whole push        
remote: pre-receive:   3ee257bdf4965f049afc24963cb3fdfaff18fdcf 0000000000000000000000000000000000000000 refs/heads/side        
remote: pre-receive: new objects are held in no quarantine this time        
remote: update: refs/heads/side from 3ee257bdf4965f049afc24963cb3fdfaff18fdcf to 0000000000000000000000000000000000000000        
remote: post-receive: the refs have moved        
remote: post-receive:   3ee257bdf4965f049afc24963cb3fdfaff18fdcf 0000000000000000000000000000000000000000 refs/heads/side        
remote: post-update: updated refs/heads/side        
To ../server.git
 - [deleted]         side
```

A deletion is a push whose new name is the zeros. `pre-push` prints `(delete)` where the local ref would be, because there is no local ref any more. And there is no quarantine directory: nothing arrived, so there is nothing to hold.

## Refusing one ref

`update` can refuse, and when it does, only its own ref is refused.

```console runnable
$ cp ../policy/no-wip ../server.git/hooks/update

$ echo "The ovens are lit at four." >> yard.md

$ git commit -q -a -m "yard: note when the ovens are lit"

$ git push origin main wip
pre-push: remote origin at ../server.git
pre-push:   refs/heads/main 88121e57e9208aa350473a5b6b20bdedfe667ccc -> refs/heads/main e952af58be9bf38071381a98dfc821b763321a58
pre-push:   refs/heads/wip 8db5e00c5ad600513620a8da9e1ea4955a3f39cb -> refs/heads/wip 0000000000000000000000000000000000000000
remote: pre-receive: one run for the whole push        
remote: pre-receive:   e952af58be9bf38071381a98dfc821b763321a58 88121e57e9208aa350473a5b6b20bdedfe667ccc refs/heads/main        
remote: pre-receive:   0000000000000000000000000000000000000000 8db5e00c5ad600513620a8da9e1ea4955a3f39cb refs/heads/wip        
remote: pre-receive: new objects are held in /home/learner/lab/hooks-and-policy/pushing/server.git/./objects/tmp_objdir-incoming-66mNPb        
remote: no-wip: half-finished branches stay on your own machine        
remote: error: hook declined to update refs/heads/wip        
remote: post-receive: the refs have moved        
remote: post-receive:   e952af58be9bf38071381a98dfc821b763321a58 88121e57e9208aa350473a5b6b20bdedfe667ccc refs/heads/main        
remote: post-update: updated refs/heads/main        
To ../server.git
   e952af5..88121e5  main -> main
 ! [remote rejected] wip -> wip (hook declined)
error: failed to push some refs to '../server.git'

$ git ls-remote --heads origin | cut -f2
refs/heads/main
```

`main` went through and `wip` did not, from a single `git push`. Git turns the hook's non-zero exit into `error: hook declined to update refs/heads/wip`, the client prints `! [remote rejected]` for that ref alone, and `git push` ends non-zero even though half of it worked.

Notice `post-receive`: it was given one line, not two. The after-the-fact hooks only hear about refs that actually moved, which is what makes `post-receive` a safe place to put a notification.

## Refusing a whole push

`pre-receive` is the other kind of refusal.

```console runnable
$ cp ../policy/closed-for-the-night ../server.git/hooks/pre-receive

$ echo "The flour comes on Tuesday." >> yard.md

$ git commit -q -a -m "yard: note the flour delivery"

$ git push origin main
pre-push: remote origin at ../server.git
pre-push:   refs/heads/main 3e1fbde5137d8bbf0e73913c8a9280421c330eef -> refs/heads/main 88121e57e9208aa350473a5b6b20bdedfe667ccc
remote: closed-for-the-night: refs/heads/main was offered        
remote: closed-for-the-night: the yard takes no deliveries after nine        
To ../server.git
 ! [remote rejected] main -> main (pre-receive hook declined)
error: failed to push some refs to '../server.git'
```

Nothing after it ran — no `update`, no `post-receive`, no `post-update` — and nothing moved. One hook, one decision, the whole push. The client is told `pre-receive hook declined` rather than a per-ref message, because the refusal was never about a particular ref.

This is where a rule that spans refs belongs: a push that moves a tag and a branch together, a push that must not mix two areas of the tree, a server that is closed during a release.

## Refusing before anything leaves

`pre-push` is the client's own hook, and it runs before the connection is used.

```console runnable
$ cp ../policy/trace-pre-receive ../server.git/hooks/pre-receive

$ cp ../policy/trace-update ../server.git/hooks/update

$ cp ../policy/stay-home .git/hooks/pre-push

$ git push origin main
stay-home: this copy does not push anywhere
error: failed to push some refs to '../server.git'

$ git push --no-verify origin main
remote: pre-receive: one run for the whole push        
remote: pre-receive:   88121e57e9208aa350473a5b6b20bdedfe667ccc 3e1fbde5137d8bbf0e73913c8a9280421c330eef refs/heads/main        
remote: pre-receive: new objects are held in /home/learner/lab/hooks-and-policy/pushing/server.git/./objects/tmp_objdir-incoming-phaQdS        
remote: update: refs/heads/main from 88121e57e9208aa350473a5b6b20bdedfe667ccc to 3e1fbde5137d8bbf0e73913c8a9280421c330eef        
remote: post-receive: the refs have moved        
remote: post-receive:   88121e57e9208aa350473a5b6b20bdedfe667ccc 3e1fbde5137d8bbf0e73913c8a9280421c330eef refs/heads/main        
remote: post-update: updated refs/heads/main        
To ../server.git
   88121e5..3e1fbde  main -> main
```

The server said nothing, because the server was never asked: no `remote:` lines at all. And then `--no-verify` skipped it, and the push went through with every server hook running exactly as before.

That is the thing to take away about client hooks on a push. `pre-push` is a convenience for the person pushing — catch a mistake before it becomes a conversation — and it is one option away from not running. The four hooks on the other machine are the ones that decide what the repository will hold.

## Sending an option with the push

A push can carry short strings for the server's hooks to read, but only if the server says it will listen.

```console runnable
$ rm .git/hooks/pre-push

$ cp ../policy/show-push-options ../server.git/hooks/pre-receive

$ echo "The bins go out on Friday." >> yard.md

$ git commit -q -a -m "yard: note the bin day"

$ git push --push-option=ticket-42 origin main
fatal: the receiving end does not support push options
fatal: the remote end hung up unexpectedly

$ git -C ../server.git config set receive.advertisePushOptions true

$ git push --push-option=ticket-42 origin main
remote: show-push-options: refs/heads/main was offered        
remote: show-push-options: 1 option(s), the first is ticket-42        
remote: update: refs/heads/main from 3e1fbde5137d8bbf0e73913c8a9280421c330eef to 6c8af8613a26742588c92a216fd8d7f50d4ec7de        
remote: post-receive: the refs have moved        
remote: post-receive:   3e1fbde5137d8bbf0e73913c8a9280421c330eef 6c8af8613a26742588c92a216fd8d7f50d4ec7de refs/heads/main        
remote: post-update: updated refs/heads/main        
To ../server.git
   3e1fbde..6c8af86  main -> main
```

The first attempt failed before any hook ran: by default a server does not advertise that it takes push options, and Git refuses to send what the far end has not offered to receive. With `receive.advertisePushOptions` set, the same push goes through and the hook finds `GIT_PUSH_OPTION_COUNT` and one `GIT_PUSH_OPTION_<n>` for each option given.

This is the supported way to pass a ticket number, a reason for an override, or a deployment target to a server-side rule, and it is far better than encoding such things in branch names or commit messages.

## Where that leaves the server

```console runnable
$ git ls-remote --heads origin | cut -f2
refs/heads/main

$ git -C ../server.git log --oneline -1
6c8af86 yard: note the bin day

$ ls ../server.git/hooks | grep -v sample
post-receive
post-update
pre-receive
update
```

One branch on the server, six commits of history, and four hooks that saw every one of them arrive.

```quiz
id: push-which-end
question: "Which of the five hooks in this lesson runs on the machine doing the pushing?"
options:
  - id: a
    text: "`pre-receive`"
  - id: b
    text: "`pre-push`"
    correct: true
  - id: c
    text: "`update`"
  - id: d
    text: "`post-update`"
explanation: "`pre-push` is the only client-side hook of the five, and it is the only one `--no-verify` can skip. `pre-receive`, `update`, `post-receive` and `post-update` all run where the push lands, in the receiving repository's own hooks folder."
```

```quiz
id: push-per-ref
question: "A push updates two branches. How many times does `update` run?"
options:
  - id: a
    text: "Once, with both refs on standard input"
  - id: b
    text: "Twice, once per ref"
    correct: true
  - id: c
    text: "Once, with both refs as arguments"
  - id: d
    text: "It depends on whether the refs are new"
explanation: "`update` is the per-ref hook: one run for each ref, with the ref name, the old object name and the new one as its three arguments. `pre-receive` and `post-receive` run once each for the whole push and read their refs from standard input."
```

```quiz
id: push-quarantine
question: "What is in the directory named by `GIT_QUARANTINE_PATH` while `pre-receive` runs?"
options:
  - id: a
    text: "A backup of the refs as they were before the push"
  - id: b
    text: "The objects that arrived with this push, not yet part of the repository"
    correct: true
  - id: c
    text: "The hook's own temporary files"
  - id: d
    text: "The pack files the server is about to send back"
explanation: "Incoming objects are written to a temporary object directory and migrated into the repository only if the push is accepted, so a refused push leaves nothing behind. A push that only deletes a ref brings no objects, and the variable is not set at all."
```

```quiz
id: push-refusal-scope
question: "A `pre-receive` hook exits non-zero on a push of three branches. What happens?"
options:
  - id: a
    text: "The first branch is rejected and the other two land"
  - id: b
    text: "All three are rejected and `update` never runs"
    correct: true
  - id: c
    text: "All three land and the error is only advisory"
  - id: d
    text: "`update` runs anyway and decides each ref itself"
explanation: "`pre-receive` is consulted once for the whole push, before any ref moves. A non-zero exit ends the push there: no `update`, no `post-receive`, no `post-update`, and nothing written. Per-ref decisions belong in `update` instead."
```

```quiz
id: push-options
question: "Why does `git push --push-option=ticket-42` fail with `the receiving end does not support push options`?"
options:
  - id: a
    text: "The option name is not one Git knows"
  - id: b
    text: "The receiving repository has not set `receive.advertisePushOptions`"
    correct: true
  - id: c
    text: "Push options only work over SSH"
  - id: d
    text: "A `pre-receive` hook must exist before options can be sent"
explanation: "A server advertises whether it accepts push options, and Git will not send what has not been advertised. Setting `receive.advertisePushOptions` to true on the receiving repository turns the advertisement on, after which the hooks see `GIT_PUSH_OPTION_COUNT` and one variable per option."
```

## Practice

```task
id: push-watch-both-ends
title: Watch one push from both ends
goal: |
  In the lab, install the four tracing receive hooks from the `policy` folder into `server.git/hooks`, and the tracing `pre-push` into `book`'s own hooks.

  Then push `main` to `origin` from `book`, capturing everything the push printed, on both streams, into `../push.txt`.
hints:
  - 'A bare repository has no `.git`, so the server''s hooks live in `../server.git/hooks/<name>`.'
  - 'The four to install on the server are `pre-receive`, `update`, `post-receive` and `post-update`.'
  - 'Both streams into one file: `git push -u origin main > ../push.txt 2>&1`.'
setup: |
  PHOOKS_DIR=/home/learner/lab/hooks-and-policy/delivering
  @include shared/push-hooks-start.sh
checks:
  - name: The four server hooks ran, in order
    run: "grep -oE '^remote: [a-z-]+:' /home/learner/lab/hooks-and-policy/delivering/push.txt | uniq | sed -e 's/^remote: //' -e 's/:$//'"
    expect: |
      pre-receive
      update
      post-receive
      post-update
  - name: And the client hook knew where it was pushing
    run: "grep '^pre-push: remote' /home/learner/lab/hooks-and-policy/delivering/push.txt"
    expect: "pre-push: remote origin at ../server.git"
  - name: The branch is on the server
    run: "cd /home/learner/lab/hooks-and-policy/delivering/book && git ls-remote --heads origin | cut -f2"
    expect: "refs/heads/main"
solution: |
  cd ~/lab/hooks-and-policy/delivering/book
  cp ../policy/trace-pre-receive ../server.git/hooks/pre-receive
  cp ../policy/trace-update ../server.git/hooks/update
  cp ../policy/trace-post-receive ../server.git/hooks/post-receive
  cp ../policy/trace-post-update ../server.git/hooks/post-update
  cp ../policy/trace-pre-push .git/hooks/pre-push
  git push -u origin main > ../push.txt 2>&1
  cat ../push.txt
```

```task
id: push-refuse-one-ref
title: Keep one branch off the server
goal: |
  In the lab, install the `no-wip` script from the `policy` folder as the server's per-ref hook, then push `main` and `wip` together in one `git push`.

  Capture everything the push printed, on both streams, into `../rejected.txt`, and afterwards write the branches the server actually holds into `../refs.txt`.
hints:
  - 'The per-ref hook is `update`, and on a bare server it goes in `../server.git/hooks/update`.'
  - 'One push, two refs: `git push origin main wip > ../rejected.txt 2>&1`.'
  - '`git ls-remote --heads origin | cut -f2 > ../refs.txt` lists what is there afterwards.'
setup: |
  PHOOKS_DIR=/home/learner/lab/hooks-and-policy/perref
  @include shared/push-hooks-start.sh
checks:
  - name: The hook said why
    run: "grep -o 'half-finished branches stay on your own machine' /home/learner/lab/hooks-and-policy/perref/rejected.txt"
    expect: "half-finished branches stay on your own machine"
  - name: And Git declined that one ref
    run: "grep -o 'hook declined to update refs/heads/wip' /home/learner/lab/hooks-and-policy/perref/rejected.txt"
    expect: "hook declined to update refs/heads/wip"
  - name: main landed and wip did not
    run: "cat /home/learner/lab/hooks-and-policy/perref/refs.txt"
    expect: "refs/heads/main"
solution: |
  cd ~/lab/hooks-and-policy/perref/book
  cp ../policy/no-wip ../server.git/hooks/update
  git push origin main wip > ../rejected.txt 2>&1
  git ls-remote --heads origin | cut -f2 > ../refs.txt
  cat ../rejected.txt ../refs.txt
```

```task
id: push-close-the-server
title: Close the server to everything
goal: |
  In the lab, install the `closed-for-the-night` script from the `policy` folder as the hook that sees the whole push, then push `main`.

  Capture everything the push printed, on both streams, into `../closed.txt`, and afterwards record how many branches the server holds in `../count.txt`.
hints:
  - 'The hook that runs once for the whole push, before any ref moves, is `pre-receive`.'
  - 'It goes in `../server.git/hooks/pre-receive`, because the server is a bare repository.'
  - '`git ls-remote --heads origin | wc -l > ../count.txt` counts what is there afterwards.'
setup: |
  PHOOKS_DIR=/home/learner/lab/hooks-and-policy/gatekeeping
  @include shared/push-hooks-start.sh
checks:
  - name: The hook said why
    run: "grep -o 'the yard takes no deliveries after nine' /home/learner/lab/hooks-and-policy/gatekeeping/closed.txt"
    expect: "the yard takes no deliveries after nine"
  - name: And Git declined the push as a whole
    run: "grep -o 'pre-receive hook declined' /home/learner/lab/hooks-and-policy/gatekeeping/closed.txt"
    expect: "pre-receive hook declined"
  - name: Nothing reached the server
    run: "cat /home/learner/lab/hooks-and-policy/gatekeeping/count.txt"
    expect: "0"
solution: |
  cd ~/lab/hooks-and-policy/gatekeeping/book
  cp ../policy/closed-for-the-night ../server.git/hooks/pre-receive
  git push origin main > ../closed.txt 2>&1
  git ls-remote --heads origin | wc -l > ../count.txt
  cat ../closed.txt ../count.txt
```

```task
id: push-send-an-option
title: Send a ticket number with the push
goal: |
  In the lab, install the `show-push-options` script from the `policy` folder as the server's whole-push hook, and set the server so that it advertises push options.

  Then push `main` with the push option `ticket-42`, capturing everything the push printed, on both streams, into `../options.txt`.
hints:
  - 'The hook goes in `../server.git/hooks/pre-receive`.'
  - 'The setting lives on the receiving side: `git -C ../server.git config set receive.advertisePushOptions true`.'
  - 'The push is `git push --push-option=ticket-42 origin main > ../options.txt 2>&1`, and it will fail if the setting is not in place first.'
setup: |
  PHOOKS_DIR=/home/learner/lab/hooks-and-policy/holding
  @include shared/push-hooks-start.sh
checks:
  - name: The hook read the option
    run: "grep -o '1 option(s), the first is ticket-42' /home/learner/lab/hooks-and-policy/holding/options.txt"
    expect: "1 option(s), the first is ticket-42"
  - name: The server advertises them
    run: "git -C /home/learner/lab/hooks-and-policy/holding/server.git config get receive.advertisePushOptions"
    expect: "true"
  - name: And the push landed
    run: "cd /home/learner/lab/hooks-and-policy/holding/book && git ls-remote --heads origin | cut -f2"
    expect: "refs/heads/main"
solution: |
  cd ~/lab/hooks-and-policy/holding/book
  cp ../policy/show-push-options ../server.git/hooks/pre-receive
  git -C ../server.git config set receive.advertisePushOptions true
  git push --push-option=ticket-42 origin main > ../options.txt 2>&1
  cat ../options.txt
```

The first look at `pre-push` and a server-side `update` is in [[advanced-git]]; the settings a server applies before any hook of yours is reached, and the ways of serving a repository over a real connection, are [[hosting-and-transports]].
