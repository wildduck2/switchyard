---
id: enforced-policy-lab
title: "A Git-enforced policy"
summary: "Everything in this module has been one hook at a time. This lesson puts them together into a policy a team could actually run: one `pre-receive` hook on the server that refuses deletions, non-fast-forward pushes, badly written subjects and changes to a protected folder, and matching client hooks that catch the same mistakes earlier. Then it shows what `--no-verify` does and does not reach."
minutes: 100
objectives:
  - "List the commits a push is really adding, with `git rev-list`, for both an existing and a new branch"
  - "Refuse a push that is not a fast-forward using `git merge-base --is-ancestor`"
  - "Check each commit's subject and each commit's paths with `git log -1 --format=%s` and `git diff-tree`"
  - "Answer once for a whole push, and say what happens to the references that were fine"
  - "Install the same rules on the client as `commit-msg` and `pre-commit` hooks"
  - "Show that `--no-verify` skips the client hooks and reaches nothing on the server"
sources:
  - title: "githooks(5), pre-receive"
    url: https://git-scm.com/docs/githooks#pre-receive
  - title: "git-rev-list(1)"
    url: https://git-scm.com/docs/git-rev-list
  - title: "git-merge-base(1)"
    url: https://git-scm.com/docs/git-merge-base
resources:
  - title: "git-diff-tree(1)"
    url: https://git-scm.com/docs/git-diff-tree
    kind: reference
    note: "The plumbing that lists the paths one commit touched, without needing a working tree."
  - title: "git-config(1), receive.denyNonFastForwards"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-receivedenyNonFastForwards
    kind: reference
    note: "The setting that refuses rewinds without a hook, for when a rule is simple enough to be a setting."
---

## One hook, four rules

A policy is not a hook. A policy is a short list of things the team has agreed are never done, and a hook is where that list is enforced so that agreeing is not required.

This lab writes one down. Four rules, all on the server, all in a single `pre-receive` hook:

1. A branch is not deleted by pushing.
2. A branch only ever moves forward.
3. Every subject reads `area: what changed`, starts in lower case, and is at most fifty characters.
4. Nothing under `release/` changes on the way in.

`pre-receive` is the right place for all four. It runs once, before anything is written, and it sees every reference in the push. A non-zero exit refuses the whole push, which is what a policy usually wants: half a change landing is worse than none of it.

The lab has a bare repository, a clone of it, and the scripts.

```console runnable
$ cd ~/lab/hooks-and-policy/policylab

$ ls
book
policy
server.git

$ ls policy
keep-release
receive-policy
subject-rule

$ cd book

$ ls
release
yard.md

$ git log --oneline
dac357a yard: start the book

$ git remote -v
origin	../server.git (fetch)
origin	../server.git (push)
```

`release/notes.md` is already there, committed before the rule existed. The rule is about changes arriving, not about what is already in the history.

## Installing it

```console runnable
$ cp ../policy/receive-policy ../server.git/hooks/pre-receive

$ ls ../server.git/hooks | grep -v sample
pre-receive
```

## Reading the hook: the loop

```console runnable
$ sed -n "1,20p" ../policy/receive-policy
#!/bin/sh
# One pre-receive hook holding the whole policy. It is handed every reference the push wants to
# change, as the old name, the new name and the reference, one line each, and it answers once for
# the whole push: a non-zero exit refuses all of it.
zero=0000000000000000000000000000000000000000
status=0

while read -r old new ref; do
  # Branches only. Tags and anything else are somebody else's problem.
  case "$ref" in
    refs/heads/*) ;;
    *) continue ;;
  esac

  # Rule one: branches here are not deleted by pushing.
  if [ "$new" = "$zero" ]; then
    echo "policy: $ref would be deleted; branches are removed by hand on the server" >&2
    status=1
    continue
  fi
```

The three fields on each line are the ones every receive hook gets: what the reference points at now, what the push wants it to point at, and which reference it is. Forty zeros in the new name means a deletion, and that is rule one.

`continue` rather than `exit` matters. The loop must read every line of standard input, because the hook is answering for the whole push and not for one reference, and because a hook that walks away from its input mid-way leaves Git writing into a closed pipe. Setting a flag and carrying on is the shape to copy.

## Reading the hook: which commits are new

```console runnable
$ sed -n "21,37p" ../policy/receive-policy

  if [ "$old" = "$zero" ]; then
    # A new branch. Everything on it that is not already somewhere else is new.
    range="$new --not --all"
  else
    # Rule two: an existing branch only moves forward.
    if ! git merge-base --is-ancestor "$old" "$new"; then
      echo "policy: $ref would not move forward" >&2
      echo "policy: $(git rev-parse --short "$old") is not an ancestor of $(git rev-parse --short "$new")" >&2
      status=1
      continue
    fi
    range="$old..$new"
  fi

  # Rules three and four are about each new commit, so list them.
  for commit in $(git rev-list $range); do
```

Asking what a push is adding is harder than it looks, and getting it wrong is the usual bug in a policy hook.

For a branch that already exists, `$old..$new` is exactly right: the commits reachable from the new tip and not from the old one.

For a branch that does not exist yet, `$old` is forty zeros and there is nothing to subtract from. Writing `$new` alone would list the entire history, so the first push of a new branch would be checked against every commit ever made, and would fail on the first one that predates the policy. `$new --not --all` is the fix: everything on the new branch that is not already reachable from some reference the server holds. Push a branch made of commits the server already has and the list is empty, which is correct — nothing is arriving.

Rule two sits in the middle of that. `git merge-base --is-ancestor A B` answers with its exit status alone: zero when `A` is an ancestor of `B`, one when it is not. If the old tip is not an ancestor of the new one, the push is a rewind or a rewrite, and the reference is refused before any commit is looked at.

## Reading the hook: the per-commit rules

```console runnable
$ sed -n "38,67p" ../policy/receive-policy
    short=$(git rev-parse --short "$commit")
    subject=$(git log -1 --format=%s "$commit")

    # Rule three: the subject reads "area: what changed", in lower case, and is not long.
    case "$subject" in
      [a-z]*": "[a-z]*) ;;
      *)
        echo "policy: $short has the subject: $subject" >&2
        echo "policy: subjects must read 'area: what changed', starting in lower case" >&2
        status=1
        ;;
    esac
    if [ "${#subject}" -gt 50 ]; then
      echo "policy: $short has a subject of ${#subject} characters; the limit is 50" >&2
      status=1
    fi

    # Rule four: nothing under release/ changes on the way in.
    if git diff-tree -r --no-commit-id --name-only "$commit" | grep -q '^release/'; then
      echo "policy: $short changes something under release/" >&2
      echo "policy: that folder is the release manager's, and is edited on the server" >&2
      status=1
    fi
  done
done

if [ "$status" -ne 0 ]; then
  echo "policy: nothing was written" >&2
fi
exit $status
```

`git log -1 --format=%s` gives one commit's subject and nothing else. `git diff-tree -r --no-commit-id --name-only` gives the paths one commit touched: `-r` to look inside folders, `--no-commit-id` to leave the commit's own name out of the list, `--name-only` because the content does not matter here.

Both of those read from the repository the hook is running in, which during `pre-receive` can see the objects the push has just brought even though no reference points at them yet. They are quarantined, not missing. The commits exist to be inspected; whether they stay depends on what this script says.

The last line is the one that makes it a policy rather than four separate complaints. Every rule sets `status=1` and keeps going, so one push reports everything wrong with it at once, and the exit at the end refuses the lot.

## A push that is fine

```console runnable
$ echo "The jam stall opens at six." >> yard.md

$ git commit -q -a -m "yard: note the jam stall"

$ git push origin main
To ../server.git
   dac357a..61bbc70  main -> main
```

Nothing printed from the hook, because nothing was wrong.

## Rule three: the subject

```console runnable
$ echo "The cheese stall opens at seven." >> yard.md

$ git commit -q -a -m "Added the cheese stall"

$ git push origin main
remote: policy: a4a6969 has the subject: Added the cheese stall        
remote: policy: subjects must read 'area: what changed', starting in lower case        
remote: policy: nothing was written        
To ../server.git
 ! [remote rejected] main -> main (pre-receive hook declined)
error: failed to push some refs to '../server.git'
```

`[remote rejected] main -> main (pre-receive hook declined)` is Git's half of it; the lines above are the hook's. Everything the hook wrote to standard error came back with `remote:` in front, which is the only channel a server has for talking to a person.

Nothing moved. The commit is still in the local repository, which is the right outcome — the work is not lost, it is just not published.

Rewording it is enough.

```console runnable
$ git commit -q --amend -m "yard: note the cheese stall"

$ git push origin main
To ../server.git
   61bbc70..f54fed0  main -> main
```

## Rule three again: the length

```console runnable
$ echo "The bread stall opens at eight." >> yard.md

$ git commit -q -a -m "yard: note that the bread stall opens at eight in the morning"

$ git push origin main
remote: policy: 65eb499 has a subject of 61 characters; the limit is 50        
remote: policy: nothing was written        
To ../server.git
 ! [remote rejected] main -> main (pre-receive hook declined)
error: failed to push some refs to '../server.git'

$ git reset -q --hard origin/main
```

Sixty-one characters. The check is `${#subject}`, which is how a POSIX shell asks how long a variable is, with no outside program involved. A hook that runs on every push is worth writing cheaply.

## Rule four: the protected folder

```console runnable
$ echo "Winter opening: the first of December." >> release/notes.md

$ git commit -q -a -m "release: note the winter opening"

$ git push origin main
remote: policy: 75dde6b changes something under release/        
remote: policy: that folder is the release manager's, and is edited on the server        
remote: policy: nothing was written        
To ../server.git
 ! [remote rejected] main -> main (pre-receive hook declined)
error: failed to push some refs to '../server.git'

$ git reset -q --hard origin/main
```

The commit touched `release/notes.md`, `git diff-tree` said so, and the push was refused. The reset afterwards throws the local commit away, because it was never going to be accepted in that shape.

## Rule two: moving backwards

Rewinding the branch and committing something else gives a tip that is not a descendant of what the server holds. `git push --force` tells Git's own protection to stand aside; it does not tell the hook anything.

```console runnable
$ git reset -q --hard HEAD~1

$ echo "The yard shuts at four on Sundays." >> yard.md

$ git commit -q -a -m "yard: take another turn"

$ git push --force origin main
remote: policy: refs/heads/main would not move forward        
remote: policy: f54fed0 is not an ancestor of d6877a6        
remote: policy: nothing was written        
To ../server.git
 ! [remote rejected] main -> main (pre-receive hook declined)
error: failed to push some refs to '../server.git'

$ git reset -q --hard origin/main
```

`f54fed0 is not an ancestor of d6877a6` is `git merge-base --is-ancestor` reporting through the hook. The force did get as far as the hook — `--force` is a conversation between the client and `receive-pack`, and the hook runs after that conversation has already been settled.

## Rule one: deletion

```console runnable
$ git push origin --delete main
remote: policy: refs/heads/main would be deleted; branches are removed by hand on the server        
remote: policy: nothing was written        
To ../server.git
 ! [remote rejected] main (pre-receive hook declined)
error: failed to push some refs to '../server.git'
```

A deletion is a push whose new name is forty zeros, so the hook sees it like any other reference and refuses it in the first branch of the loop.

## New branches

A new branch is accepted if everything arriving on it passes.

```console runnable
$ git switch -q -c side

$ echo "The side gate is bolted at nine." > gate.md

$ git add gate.md

$ git commit -q -m "yard: note the side gate"

$ git push origin side
To ../server.git
 * [new branch]      side -> side

$ git switch -q main

$ git push origin main:refs/heads/copy
To ../server.git
 * [new branch]      main -> copy
```

The second push is the interesting one. `copy` is a brand new reference, so `$old` is zeros and the range is `$new --not --all` — and because every commit on it is already reachable from `main`, that range is empty. No commits were checked, and the push was allowed. A reference pointing at history the server already trusts is not new work.

## The same rules on the client

Nothing above tells anybody they are wrong until they push, which can be a long time after the mistake. The same two rules fit on the client as a `commit-msg` hook and a `pre-commit` hook, where they fire immediately.

```console runnable
$ cp ../policy/subject-rule .git/hooks/commit-msg

$ cp ../policy/keep-release .git/hooks/pre-commit

$ ls .git/hooks | grep -v sample
commit-msg
pre-commit

$ echo "The pie stall opens at nine." >> yard.md

$ git commit -q -a -m "Added the pie stall"
subject-rule: subjects must read 'area: what changed', starting in lower case

$ git status --short
 M yard.md
```

The commit did not happen. `git status --short` still shows the change as unstaged work, and the message is waiting in `.git/COMMIT_EDITMSG` if it is wanted. This is the same rule as the server's, written twice on purpose: the client copy is a courtesy, and courtesies are allowed to be skipped.

## What `--no-verify` reaches

```console runnable
$ git commit -q -a --no-verify -m "Added the pie stall"

$ git log --oneline -1
4c2176f Added the pie stall

$ git push --no-verify origin main
remote: policy: 4c2176f has the subject: Added the pie stall        
remote: policy: subjects must read 'area: what changed', starting in lower case        
remote: policy: nothing was written        
To ../server.git
 ! [remote rejected] main -> main (pre-receive hook declined)
error: failed to push some refs to '../server.git'

$ git commit -q --amend -m "yard: note the pie stall"

$ git push origin main
To ../server.git
   f54fed0..84ee988  main -> main
```

`git commit --no-verify` skipped `pre-commit` and `commit-msg`, and the commit was made with the subject the client hook had just refused. `git push --no-verify` skipped `pre-push`. Neither of them reached the server, because there is nothing on the client that can: `--no-verify` is a flag to the local Git command, and the server runs its own Git.

So the badly written commit was made locally and then refused on the way out. Rewording it made it acceptable.

The path rule behaves the same way.

```console runnable
$ echo "Winter opening: the first of December." >> release/notes.md

$ git commit -q -a -m "release: note the winter opening"
keep-release: release/ is the release manager's folder

$ git commit -q -a --no-verify -m "release: note the winter opening"

$ git push --no-verify origin main
remote: policy: 445f3f9 changes something under release/        
remote: policy: that folder is the release manager's, and is edited on the server        
remote: policy: nothing was written        
To ../server.git
 ! [remote rejected] main -> main (pre-receive hook declined)
error: failed to push some refs to '../server.git'

$ git reset -q --hard origin/main
```

Two refusals for one mistake, one of them skippable and one of them not. That is the division of labour: the client hooks are there to tell people quickly, and the server hook is there to be true.

## Where everything ended up

```console runnable
$ git ls-remote origin | cut -f2
HEAD
refs/heads/copy
refs/heads/main
refs/heads/side

$ git log --oneline origin/main
84ee988 yard: note the pie stall
f54fed0 yard: note the cheese stall
61bbc70 yard: note the jam stall
dac357a yard: start the book

$ ls ../server.git/hooks | grep -v sample
pre-receive

$ ls .git/hooks | grep -v sample
commit-msg
pre-commit
```

Three branches on the server, four commits on `main`, every one of them with a subject the policy accepts and none of them touching `release/`. The hook refused six pushes to get there, and wrote nothing on any of them.

The same shape appears again on a hosted service, where the hooks are a web form rather than a script and the rules are called branch protection. What changes is who writes the script, not what it does. That is [[hosted-project-workflows]]. The settings that cover the simpler rules without a hook at all — refusing rewinds, refusing deletions — live with the rest of the server's configuration, in [[hosting-and-transports]].

## Practice

```task
id: lab-refuse-a-subject
title: Refuse a badly written subject
goal: |
  In the lab's `book`, install the `receive-policy` script from the `policy` folder as the hook that runs before the bare `server.git` writes anything.

  Then add the line `The cheese stall opens at seven.` to `yard.md`, commit it with the message `Added the cheese stall`, and push it.

  Capture everything the push printed, on both streams, into `../push.txt`, and afterwards write the subject of the commit the server holds on `main` into `../remote.txt`.
hints:
  - 'The hook goes in the bare repository, under the name `pre-receive`.'
  - 'Push with `git push origin main > ../push.txt 2>&1`.'
  - 'The server''s own idea of `main` is behind the local one now; `git log -1 --format=%s origin/main > ../remote.txt` reads what was last fetched from it, which has not moved.'
setup: |
  PLAB_DIR=/home/learner/lab/hooks-and-policy/enforcing
  @include shared/policy-lab-start.sh
checks:
  - name: The hook named the subject it did not like
    run: "grep -o 'has the subject: Added the cheese stall' /home/learner/lab/hooks-and-policy/enforcing/push.txt"
    expect: "has the subject: Added the cheese stall"
  - name: And said nothing was written
    run: "grep -o 'policy: nothing was written' /home/learner/lab/hooks-and-policy/enforcing/push.txt"
    expect: "policy: nothing was written"
  - name: Git refused the whole push
    run: "grep -o 'pre-receive hook declined' /home/learner/lab/hooks-and-policy/enforcing/push.txt"
    expect: "pre-receive hook declined"
  - name: The server still holds the starting commit
    run: "cat /home/learner/lab/hooks-and-policy/enforcing/remote.txt"
    expect: "yard: start the book"
  - name: The commit is still here locally
    run: "cd /home/learner/lab/hooks-and-policy/enforcing/book && git log -1 --format=%s"
    expect: "Added the cheese stall"
solution: |
  cd ~/lab/hooks-and-policy/enforcing/book
  cp ../policy/receive-policy ../server.git/hooks/pre-receive
  printf '%s\n' 'The cheese stall opens at seven.' >> yard.md
  git commit -q -a -m 'Added the cheese stall'
  git push origin main > ../push.txt 2>&1
  git log -1 --format=%s origin/main > ../remote.txt
  cat ../push.txt ../remote.txt
```

```task
id: lab-guard-a-folder
title: Keep a folder out of reach
goal: |
  In the lab's `book`, install the `receive-policy` script as the bare repository's `pre-receive` hook, then add the line `Winter opening: the first of December.` to `release/notes.md`, commit it with the message `release: note the winter opening`, and push it.

  Capture everything the push printed, on both streams, into `../push.txt`, and write the paths that commit touched into `../paths.txt`.
hints:
  - 'The subject obeys the message rule, so only one rule can possibly refuse this push.'
  - '`git push origin main > ../push.txt 2>&1` catches both streams.'
  - '`git diff-tree -r --no-commit-id --name-only HEAD > ../paths.txt` is the same command the hook runs.'
setup: |
  PLAB_DIR=/home/learner/lab/hooks-and-policy/pathing
  @include shared/policy-lab-start.sh
checks:
  - name: The hook named the folder
    run: "grep -o 'changes something under release/' /home/learner/lab/hooks-and-policy/pathing/push.txt"
    expect: "changes something under release/"
  - name: The push was refused
    run: "grep -o 'pre-receive hook declined' /home/learner/lab/hooks-and-policy/pathing/push.txt"
    expect: "pre-receive hook declined"
  - name: The subject rule had nothing to say
    run: "grep -c 'starting in lower case' /home/learner/lab/hooks-and-policy/pathing/push.txt"
    expect: "0"
  - name: That is the path the commit touched
    run: "cat /home/learner/lab/hooks-and-policy/pathing/paths.txt"
    expect: "release/notes.md"
solution: |
  cd ~/lab/hooks-and-policy/pathing/book
  cp ../policy/receive-policy ../server.git/hooks/pre-receive
  printf '%s\n' 'Winter opening: the first of December.' >> release/notes.md
  git commit -q -a -m 'release: note the winter opening'
  git push origin main > ../push.txt 2>&1
  git diff-tree -r --no-commit-id --name-only HEAD > ../paths.txt
  cat ../push.txt ../paths.txt
```

```task
id: lab-only-forward
title: Refuse a rewind
goal: |
  In the lab's `book`, install the `receive-policy` script as the bare repository's `pre-receive` hook, and push one good commit first: add the line `The jam stall opens at six.` to `yard.md` and commit it with the message `yard: note the jam stall`.

  Record what the server holds for `main` into `../before.txt`. Then move the branch back one commit, add the line `The yard shuts at four on Sundays.` to `yard.md`, commit it with the message `yard: take another turn`, and force-push it.

  Capture everything that force-push printed, on both streams, into `../push.txt`, and record what the server holds for `main` afterwards into `../after.txt`.
hints:
  - '`git ls-remote origin refs/heads/main | cut -f1 > ../before.txt` asks the server directly.'
  - '`git reset --hard HEAD~1` moves the branch back.'
  - '`git push --force origin main > ../push.txt 2>&1` catches the refusal.'
setup: |
  PLAB_DIR=/home/learner/lab/hooks-and-policy/forwarding
  @include shared/policy-lab-start.sh
checks:
  - name: The hook said the branch would not move forward
    run: "grep -o 'would not move forward' /home/learner/lab/hooks-and-policy/forwarding/push.txt"
    expect: "would not move forward"
  - name: And named the ancestry it checked
    run: "grep -o 'is not an ancestor of' /home/learner/lab/hooks-and-policy/forwarding/push.txt"
    expect: "is not an ancestor of"
  - name: The force reached the hook and stopped there
    run: "grep -o 'pre-receive hook declined' /home/learner/lab/hooks-and-policy/forwarding/push.txt"
    expect: "pre-receive hook declined"
  - name: The server's branch did not move
    run: "cd /home/learner/lab/hooks-and-policy/forwarding && cmp -s before.txt after.txt && echo unchanged"
    expect: "unchanged"
  - name: And it is still the good commit
    run: "cd /home/learner/lab/hooks-and-policy/forwarding/book && git log -1 --format=%s origin/main"
    expect: "yard: note the jam stall"
solution: |
  cd ~/lab/hooks-and-policy/forwarding/book
  cp ../policy/receive-policy ../server.git/hooks/pre-receive
  printf '%s\n' 'The jam stall opens at six.' >> yard.md
  git commit -q -a -m 'yard: note the jam stall'
  git push -q origin main
  git ls-remote origin refs/heads/main | cut -f1 > ../before.txt
  git reset -q --hard HEAD~1
  printf '%s\n' 'The yard shuts at four on Sundays.' >> yard.md
  git commit -q -a -m 'yard: take another turn'
  git push --force origin main > ../push.txt 2>&1
  git ls-remote origin refs/heads/main | cut -f1 > ../after.txt
  cat ../before.txt ../push.txt ../after.txt
```

```task
id: lab-bypass-is-local
title: Show how far a bypass gets
goal: |
  In the lab's `book`, install the `receive-policy` script as the bare repository's `pre-receive` hook and the `subject-rule` script as the local hook that checks a message.

  Add the line `The pie stall opens at nine.` to `yard.md` and try to commit it with the message `Added the pie stall`, capturing both streams into `../refused.txt`. Then make the same commit again with the client hooks turned off, and push it with them turned off too, capturing that push into `../push.txt`.

  Afterwards, ask the server what it holds for `main` and write that into `../remote.txt`.
hints:
  - 'The client hook is `.git/hooks/commit-msg`; the server hook is `../server.git/hooks/pre-receive`.'
  - '`git commit -q -a -m "Added the pie stall" > ../refused.txt 2>&1` catches the client refusal.'
  - '`--no-verify` goes on both commands: `git commit -q -a --no-verify -m "Added the pie stall"` and `git push --no-verify origin main > ../push.txt 2>&1`.'
  - '`git ls-remote origin refs/heads/main | cut -f1 > ../remote.txt` asks the server itself rather than trusting what was last fetched.'
setup: |
  PLAB_DIR=/home/learner/lab/hooks-and-policy/bypassing
  @include shared/policy-lab-start.sh
checks:
  - name: The client hook refused first
    run: "grep -o 'subject-rule: subjects must read' /home/learner/lab/hooks-and-policy/bypassing/refused.txt"
    expect: "subject-rule: subjects must read"
  - name: The bypass made the commit anyway
    run: "cd /home/learner/lab/hooks-and-policy/bypassing/book && git log -1 --format=%s"
    expect: "Added the pie stall"
  - name: The server refused the same subject
    run: "grep -o 'has the subject: Added the pie stall' /home/learner/lab/hooks-and-policy/bypassing/push.txt"
    expect: "has the subject: Added the pie stall"
  - name: And nothing was written
    run: "grep -o 'policy: nothing was written' /home/learner/lab/hooks-and-policy/bypassing/push.txt"
    expect: "policy: nothing was written"
  - name: The server is still on the starting commit
    run: "cat /home/learner/lab/hooks-and-policy/bypassing/remote.txt"
    expect: "dac357aeb52183ca5df86df71c50014a4518bcbe"
solution: |
  cd ~/lab/hooks-and-policy/bypassing/book
  cp ../policy/receive-policy ../server.git/hooks/pre-receive
  cp ../policy/subject-rule .git/hooks/commit-msg
  printf '%s\n' 'The pie stall opens at nine.' >> yard.md
  git commit -q -a -m 'Added the pie stall' > ../refused.txt 2>&1
  git commit -q -a --no-verify -m 'Added the pie stall'
  git push --no-verify origin main > ../push.txt 2>&1
  git ls-remote origin refs/heads/main | cut -f1 > ../remote.txt
  cat ../refused.txt ../push.txt ../remote.txt
```

```quiz
id: lab-which-range
question: "A `pre-receive` hook is handed forty zeros as the old name for `refs/heads/side`. Which range lists the commits that are really arriving?"
options:
  - id: a
    text: "`$new`, because everything on a new branch is new"
  - id: b
    text: "`$new --not --all`, because some of it may already be on the server"
    correct: true
  - id: c
    text: "`$old..$new`, which Git turns into the right thing for a new branch"
  - id: d
    text: "`HEAD..$new`, because `HEAD` is where the server is"
explanation: "`$new` alone lists the whole history, so the first push of a branch would be judged against commits that predate the policy. `$old..$new` cannot work when `$old` is zeros. `--not --all` subtracts everything the server can already reach, which is exactly the set that is not arriving."
```

```quiz
id: lab-whole-push
question: "A push carries two branches. One breaks a rule in the `pre-receive` hook and the other does not. What is written?"
options:
  - id: a
    text: "The branch that passed; the other is refused on its own"
  - id: b
    text: "Neither: a non-zero exit from `pre-receive` refuses the whole push"
    correct: true
  - id: c
    text: "Both, because `pre-receive` can only warn"
  - id: d
    text: "Neither, and the objects are deleted from the client too"
explanation: "`pre-receive` answers once for everything. Refusing per reference is what the `update` hook is for, which runs separately for each one. Nothing is deleted from the client: the commits stay where they were made."
```

```quiz
id: lab-force-and-hooks
question: "`git push --force` is used against a server whose `pre-receive` hook calls `git merge-base --is-ancestor`. What happens?"
options:
  - id: a
    text: "The force wins: `--force` tells the server to skip its hooks"
  - id: b
    text: "The hook never runs, because Git refuses the rewind first"
  - id: c
    text: "The hook runs and can refuse the rewind"
    correct: true
  - id: d
    text: "The push is converted into a fast-forward merge"
explanation: "`--force` settles an argument between the client and `receive-pack` about whether a non-fast-forward may be attempted at all. The hook runs afterwards, sees the old and new names, and is free to say no."
```

```quiz
id: lab-no-verify-reach
question: "Which hooks does `git push --no-verify` skip?"
options:
  - id: a
    text: "`pre-push` on the client only"
    correct: true
  - id: b
    text: "Every hook on both ends"
  - id: c
    text: "The server's `pre-receive` and `update`"
  - id: d
    text: "None: `--no-verify` only applies to `git commit`"
explanation: "`--no-verify` is a flag to the local command, and the only hook `git push` runs locally is `pre-push`. The server runs its own Git, which was never told anything about the flag."
```

```quiz
id: lab-client-copy
question: "Why write the subject rule twice, once as the server's `pre-receive` and once as the client's `commit-msg`?"
options:
  - id: a
    text: "Because `pre-receive` cannot read a commit's subject"
  - id: b
    text: "So that a mistake is caught when it is made, while the server stays the thing that is actually true"
    correct: true
  - id: c
    text: "Because the server hook only runs for the first commit in a push"
  - id: d
    text: "To make `--no-verify` work"
explanation: "The client copy is a courtesy: it turns a refused push minutes later into a refused commit now. It is skippable, and that is fine, because nothing depends on it. The server copy cannot be skipped and is where the policy actually lives."
```
