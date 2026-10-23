---
id: hooks
title: Hooks
summary: "A hook is an executable Git runs at a fixed point in an operation. The ones whose names start with pre run before the thing happens and can refuse it by exiting non-zero; the ones that run afterwards cannot. This lesson installs a pre-commit, a commit-msg, a post-commit and a pre-push hook in a directory of its own through core.hooksPath, watches each of them refuse or allow real work, and then puts an update hook on the far side of a push, where --no-verify cannot reach it."
minutes: 50
objectives:
  - "Explain why the files in .git/hooks ending in .sample do not run, and what makes a hook run"
  - "Install hooks in a tracked directory with git config set core.hooksPath and run one by hand with git hook run"
  - "Write a pre-commit hook that refuses a commit by exiting non-zero, and read the refusal"
  - "Write a commit-msg hook that inspects the proposed message file Git passes it"
  - "Say why a post-commit hook cannot stop anything"
  - "Write a pre-push hook that reads the refs being pushed from standard input"
  - "Install an update hook in a bare repository and recognise the remote: prefix in a rejected push"
  - "Say what --no-verify skips and what it cannot skip, and what a clone does and does not get"
sources:
  - title: "githooks"
    url: https://git-scm.com/docs/githooks
  - title: "git-hook"
    url: https://git-scm.com/docs/git-hook
resources:
  - title: "git-config, core.hooksPath"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-corehooksPath
    kind: reference
    note: "The setting that moves the hook directory, including what setting it globally would mean."
---

## Scripts Git runs for you

At fixed points in its work — before making a commit, after making one, before sending a push, before accepting one — Git looks for an executable with a particular name and runs it. That is the whole mechanism. If the hook's name begins with `pre` and it exits non-zero, Git abandons the operation; if it runs after the fact, its exit status is ignored.

That is enough to build most of what people mean by "our rules": a check that nothing half-finished gets committed, a house style for commit messages, a refusal to push something that is not ready, and a shared repository that will not accept branches it does not want.

```console runnable
$ mkdir -p ~/lab/advanced-git/hooks

$ cd ~/lab/advanced-git/hooks

$ git init -q -b main yard

$ cd yard

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'The yard opens at five.\n' > yard.md

$ git add yard.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Start the yard book'

$ cd ..

$ git clone -q --bare yard shared.git

$ cd yard

$ git remote add origin ../shared.git

$ git log --oneline
f49d96f Start the yard book
```

A repository and a bare one beside it to push to, which is this lesson's stand-in for a server.

## The samples

```console runnable
$ ls .git/hooks
applypatch-msg.sample
commit-msg.sample
fsmonitor-watchman.sample
post-update.sample
pre-applypatch.sample
pre-commit.sample
pre-merge-commit.sample
pre-push.sample
pre-rebase.sample
pre-receive.sample
prepare-commit-msg.sample
push-to-checkout.sample
sendemail-validate.sample
update.sample

$ head -7 .git/hooks/pre-commit.sample
#!/bin/sh
#
# An example hook script to verify what is about to be committed.
# Called by "git commit" with no arguments.  The hook should
# exit with non-zero status after issuing an appropriate message if
# it wants to stop the commit.
#

$ git hook run pre-commit; echo "exit $?"
error: cannot find a hook named pre-commit
exit 1
```

Every new repository starts with a `.git/hooks` full of examples. None of them run: the `.sample` suffix means the name is not one Git looks for. Renaming `pre-commit.sample` to `pre-commit` and making it executable would be enough to enable it, and reading them is the quickest tour of what the arguments are.

The names in there are the catalogue. `pre-commit`, `prepare-commit-msg` and `commit-msg` run while a commit is being made, and `post-commit` after it. `pre-rebase`, `pre-merge-commit`, `post-checkout`, `post-merge` and `post-rewrite` cover the other operations that change what is checked out. `pre-push` runs on the pushing side, and `pre-receive`, `update`, `post-receive` and `post-update` on the receiving side. `applypatch-msg`, `pre-applypatch` and `sendemail-validate` belong to the email workflow.

`git hook run <name>` runs one by hand, which is how you test a hook without doing the thing it guards. Before anything is installed, it says so and exits 1.

## A hook of your own

Hooks in `.git/hooks` have a problem: `.git` is not part of the history, so nobody else ever sees them. `core.hooksPath` is the way round it. Point it at a tracked directory and the hooks become part of the project.

```console runnable
$ mkdir githooks

$ cat > githooks/pre-commit <<"SH"
#!/bin/sh
# Refuse a commit whose added lines still say TODO. The hooks themselves are left out of the
# search, because this file would otherwise match itself.
staged="git diff --cached -U0 -- . :(exclude)githooks"
if $staged | grep -q "^+.*TODO"; then
  echo "pre-commit: a staged line still says TODO" >&2
  exit 1
fi
echo "pre-commit: checked $(git diff --cached --name-only | wc -l) staged files"
SH

$ chmod +x githooks/pre-commit

$ git config set --local core.hooksPath githooks

$ git config get core.hooksPath
githooks

$ git add githooks/pre-commit

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -m 'Add a pre-commit hook'
pre-commit: checked 1 staged files

$ git hook run pre-commit; echo "exit $?"
pre-commit: checked 0 staged files
exit 0

$ git ls-files -s githooks
100755 77270b66ff0dcbad5fe38457fbcfaac4ebb4c303 0	githooks/pre-commit
```

Three steps: write the file, make it executable — Git will not run a file without the execute bit — and tell Git where to look. `git config get core.hooksPath` reads the setting back.

The hook itself is an ordinary shell script. It looks at the staged change with `git diff --cached`, and exits 1 if an added line still says TODO. Note what it excludes: the hooks directory itself, because a hook that greps for a word it contains would always match itself. It prints a line on the way out too, so you can see that it ran.

Committing it runs it — you can see the hook's own line appear during its own commit — and `git ls-files -s` shows it recorded as `100755`, the executable mode. That matters: anybody who clones this project gets a file that is already executable.

Afterwards, `git hook run pre-commit` runs it with nothing staged, which is a perfectly good way to try a hook while you are writing it.

## What a refusal looks like

```console runnable
$ printf 'TODO: work out the delivery window\n' >> yard.md

$ git add yard.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -m 'Note the delivery window'; echo "exit $?"
pre-commit: a staged line still says TODO
exit 1

$ git log --oneline -1
ebdeb31 Add a pre-commit hook

$ git status --short
M  yard.md
```

The hook printed its complaint and exited 1, so `git commit` stopped. Nothing was committed — `git log` is where it was — and nothing was lost either: the staged change is still staged, waiting for you to fix it. A refusing hook costs you nothing but the attempt.

## Going round it

```console runnable
$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit --no-verify -q -m 'Note the delivery window'

$ git log --oneline -1
f7d7cae Note the delivery window

$ git reset -q --hard HEAD~1

$ cat yard.md
The yard opens at five.

$ printf 'Deliveries leave at six.\n' >> yard.md

$ git add yard.md

$ GIT_AUTHOR_DATE='2026-09-22T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T08:00:00+00:00' git commit -q -m 'Note the delivery window'
pre-commit: checked 1 staged files

$ git log --oneline
066691f Note the delivery window
ebdeb31 Add a pre-commit hook
f49d96f Start the yard book
```

`git commit --no-verify` skips `pre-commit` and `commit-msg` entirely, and the commit is made.

That is deliberate, and it is the honest thing about client-side hooks: they are a convenience for the person typing, not a control over them. Anyone can pass `--no-verify`, point `core.hooksPath` somewhere empty, or simply not set it. Treat them as a way to catch your own mistakes early — and put anything that genuinely must hold on the far side of the push, where the person pushing does not get a vote.

Here the bypassed commit is thrown away with `git reset --hard`, the TODO line is replaced with a real one, and the commit goes through with the hook's approval.

## Checking the message

```console runnable
$ cat > githooks/commit-msg <<"SH"
#!/bin/sh
# Git passes the path of the file holding the proposed message.
subject=$(head -1 "$1")
case "$subject" in
  [A-Z]*) ;;
  *)
    echo "commit-msg: the subject must start with a capital letter" >&2
    exit 1
    ;;
esac
if [ "${#subject}" -gt 50 ]; then
  echo "commit-msg: the subject is ${#subject} characters and the limit is 50" >&2
  exit 1
fi
SH

$ chmod +x githooks/commit-msg

$ git add githooks/commit-msg

$ GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' git commit -q -m 'Add a commit-msg hook'
pre-commit: checked 1 staged files

$ printf 'Rack oven: 25 minutes\n' > oven.md

$ git add oven.md

$ git commit -m 'add the oven list'; echo "exit $?"
pre-commit: checked 1 staged files
commit-msg: the subject must start with a capital letter
exit 1

$ git commit -m 'Add the oven list and note every single thing about it'; echo "exit $?"
pre-commit: checked 1 staged files
commit-msg: the subject is 54 characters and the limit is 50
exit 1

$ GIT_AUTHOR_DATE='2026-09-23T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T08:00:00+00:00' git commit -q -m 'Add the oven list'
pre-commit: checked 1 staged files

$ git log --oneline -1
e93e78e Add the oven list
```

`commit-msg` runs after the message has been written and before the commit is made, and Git passes it one argument: the path of the file holding the proposed message. The hook reads the first line and applies two rules — a capital letter to start, and no more than fifty characters.

Both rejections are the hook's own text, and in both cases nothing was committed. The third attempt satisfies both rules and goes in. Note the order in the output: `pre-commit` ran first, then `commit-msg`. They are separate hooks and both have to be happy.

A near relative worth knowing: `prepare-commit-msg` runs *before* the editor opens and can write the message rather than judge it, which is how templates and ticket numbers get filled in automatically.

## Hooks that run afterwards

```console runnable
$ cat > githooks/post-commit <<"SH"
#!/bin/sh
# Runs after the commit has been made. Its exit status is ignored.
git log --format="%h %s" -1 >> .git/commits.log
echo "post-commit: wrote the commit down"
exit 1
SH

$ chmod +x githooks/post-commit

$ git add githooks/post-commit

$ GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' git commit -m 'Add a post-commit hook'; echo "exit $?"
pre-commit: checked 1 staged files
post-commit: wrote the commit down
[main 5697c6e] Add a post-commit hook
 1 file changed, 5 insertions(+)
 create mode 100755 githooks/post-commit
exit 0

$ git log --oneline -1
5697c6e Add a post-commit hook

$ cat .git/commits.log
5697c6e Add a post-commit hook
```

`post-commit` runs once the commit exists. This one appends a line to a log file and then deliberately exits 1 — and the commit is still there, with `git commit` reporting success.

That is the rule for every hook that runs after the fact: the operation has already happened, so refusing it is not on the table and the exit status is ignored. `post-commit`, `post-merge`, `post-checkout` and `post-receive` are for reacting — notifying, logging, kicking off a build — not for deciding.

## Before a push

```console runnable
$ cat > githooks/pre-push <<"SH"
#!/bin/sh
# Git feeds one line per ref being pushed: local ref, local hash, remote ref, remote hash.
zero=0000000000000000000000000000000000000000
while read -r local_ref local_hash remote_ref remote_hash; do
  [ "$local_hash" = "$zero" ] && continue
  if [ "$remote_hash" = "$zero" ]; then
    range="$local_hash"
  else
    range="$remote_hash..$local_hash"
  fi
  if git log --format=%s "$range" | grep -q "^WIP"; then
    echo "pre-push: $local_ref still has a WIP commit on it" >&2
    exit 1
  fi
done
SH

$ chmod +x githooks/pre-push

$ git add githooks/pre-push

$ GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' git commit -q -m 'Add a pre-push hook'
pre-commit: checked 1 staged files
post-commit: wrote the commit down

$ printf 'Deck oven: 40 minutes\n' >> oven.md

$ GIT_AUTHOR_DATE='2026-09-26T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-26T07:00:00+00:00' git commit -q -a -m 'WIP the deck oven'
pre-commit: checked 1 staged files
post-commit: wrote the commit down

$ git push origin main; echo "exit $?"
pre-push: refs/heads/main still has a WIP commit on it
error: failed to push some refs to '../shared.git'
exit 1

$ GIT_AUTHOR_DATE='2026-09-26T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-26T08:00:00+00:00' git commit -q --amend -m 'Add the deck oven'
pre-commit: checked 0 staged files
post-commit: wrote the commit down

$ git push origin main; echo "exit $?"
To ../shared.git
   f49d96f..c3e1e26  main -> main
exit 0

$ git -C ../shared.git log --oneline
c3e1e26 Add the deck oven
d21b2e7 Add a pre-push hook
5697c6e Add a post-commit hook
e93e78e Add the oven list
b213430 Add a commit-msg hook
066691f Note the delivery window
ebdeb31 Add a pre-commit hook
f49d96f Start the yard book
```

`pre-push` runs on your machine before anything is sent. Git gives it the remote's name and URL as arguments, and on standard input one line per ref being pushed: the local ref, the hash being pushed, the remote ref, and the hash the remote has now. A remote hash of all zeros means the branch is new over there, which is why the hook has a case for it.

This hook builds the range `<remote hash>..<local hash>` — exactly the commits that are about to travel — and refuses if any of their subjects starts with WIP. The refusal stops the push before the network is touched, and `git push` reports its own failure underneath the hook's message.

Amending the commit to a real message satisfies the hook, and the same push succeeds.

## On the other side

The hooks so far all run where the typing happens. The interesting ones run where the repository lives.

```console runnable
$ cat > ../shared.git/hooks/update <<"SH"
#!/bin/sh
# Git passes the ref being updated, the hash it has now and the hash being pushed.
case "$1" in
  refs/heads/main) ;;
  *)
    echo "update: this repository only takes main, not $1" >&2
    exit 1
    ;;
esac
SH

$ chmod +x ../shared.git/hooks/update

$ git switch -q -c counter-sign

$ printf 'Counter sign: open at seven.\n' > sign.md

$ git add sign.md

$ GIT_AUTHOR_DATE='2026-09-27T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-27T07:00:00+00:00' git commit -q -m 'Write the counter sign'
pre-commit: checked 1 staged files
post-commit: wrote the commit down

$ git push origin counter-sign; echo "exit $?"
remote: update: this repository only takes main, not refs/heads/counter-sign        
remote: error: hook declined to update refs/heads/counter-sign        
To ../shared.git
 ! [remote rejected] counter-sign -> counter-sign (hook declined)
error: failed to push some refs to '../shared.git'
exit 1

$ git push --no-verify origin counter-sign; echo "exit $?"
remote: update: this repository only takes main, not refs/heads/counter-sign        
remote: error: hook declined to update refs/heads/counter-sign        
To ../shared.git
 ! [remote rejected] counter-sign -> counter-sign (hook declined)
error: failed to push some refs to '../shared.git'
exit 1

$ git switch -q main
```

`update` runs in the receiving repository, once for each ref being pushed, with three arguments: the ref, the hash it has now, and the hash being pushed. Exiting non-zero rejects that ref — and only that ref, which is why `update` is the hook to use when some refs should be allowed and others not. Its sibling `pre-receive` runs once for the whole push with all the lines on standard input, so it can accept or reject everything together.

Look at how the output arrives: the hook's own lines come back prefixed with `remote:`, because they were produced on the other side and relayed to you. Then Git summarises with `! [remote rejected] counter-sign -> counter-sign (hook declined)` and fails.

Then the second attempt, with `--no-verify`. It makes no difference at all, and that is the point of this whole section: `--no-verify` is an instruction to *your* Git about *your* hooks. The receiving repository's hooks are not yours to skip.

## What a clone gets

```console runnable
$ cd ..

$ git clone -q yard yard-copy

$ git -C yard-copy config get core.hooksPath; echo "exit $?"
exit 1

$ ls yard-copy/githooks
commit-msg
post-commit
pre-commit
pre-push

$ ls yard-copy/.git/hooks | head -3
applypatch-msg.sample
commit-msg.sample
fsmonitor-watchman.sample

$ git -C yard-copy ls-files -s githooks
100755 be22e1ed777bae6eefa96d926417f8fd5e391017 0	githooks/commit-msg
100755 e93da8ac1dde58da84df81f4a2e8b38132b7dcbf 0	githooks/post-commit
100755 77270b66ff0dcbad5fe38457fbcfaac4ebb4c303 0	githooks/pre-commit
100755 25c04046829abf274be09b7c7df6484468840ab2 0	githooks/pre-push

$ cd yard
```

The clone has the `githooks` directory, with its files still executable, because that directory is tracked content like any other. Its `.git/hooks` holds nothing but the usual samples, because `.git` is not part of what gets cloned.

What it does *not* have is `core.hooksPath`. That setting lives in `.git/config`, which is per-clone, so the hooks are present and switched off. Somebody has to run `git config set --local core.hooksPath githooks` in every clone — usually as a line in a setup script, or a one-off in the project's instructions.

Annoying, and also the reason cloning a repository from a stranger does not run their code: if hooks arrived switched on, every clone would be an invitation to execute whatever the author put in them.

```console runnable
$ git log --oneline
c3e1e26 Add the deck oven
d21b2e7 Add a pre-push hook
5697c6e Add a post-commit hook
e93e78e Add the oven list
b213430 Add a commit-msg hook
066691f Note the delivery window
ebdeb31 Add a pre-commit hook
f49d96f Start the yard book

$ ls githooks
commit-msg
post-commit
pre-commit
pre-push

$ git config get core.hooksPath
githooks

$ git branch -v
  counter-sign 04d13de Write the counter sign
* main         c3e1e26 Add the deck oven

$ git -C ../shared.git log --oneline -1
c3e1e26 Add the deck oven

$ git status --short
```

Eight commits, four hooks in the project, one branch that the shared repository would not take, and a clean tree.

## What to remember

A hook is an executable Git runs by name. `.git/hooks` holds samples that do not run because of their suffix; `core.hooksPath` points Git at a directory you can track, which is how hooks get shared. The execute bit is required, Git records it as mode `100755`, and `git hook run <name>` runs one by hand.

`pre-commit` and `commit-msg` can refuse a commit by exiting non-zero; `commit-msg` is handed the path of the message file. `post-commit` and the other hooks that run afterwards have their exit status ignored. `pre-push` is given the refs being pushed on standard input and can stop a push before it starts.

`--no-verify` skips the client-side hooks for one command, and does nothing at all to the receiving repository's `pre-receive`, `update` and `post-receive`. Rules that have to hold for everybody belong there, or in the build that runs after the push — which is [[ci-fundamentals]]. The policy side of this, including what a shared repository can sensibly enforce and what it cannot, is [[hooks-and-policy]]; the configuration levels that decide where `core.hooksPath` is read from are in [[configuration-and-credentials]].

```quiz
id: hooks-exit-status
question: "A pre-commit hook exits with status 1. What happens?"
options:
  - text: "The commit is abandoned; the staged changes stay staged"
    correct: true
  - "The commit is made and a warning is printed"
  - "The commit is made and the staged changes are reset"
  - "Git retries the hook once, then commits"
explain: "Any hook that runs before the operation can refuse it by exiting non-zero. Nothing is lost: what you staged is still staged."
```

```quiz
id: hooks-sample
question: "Why does .git/hooks/pre-commit.sample not run before your commits?"
options:
  - text: "Git only runs a file whose name is exactly the hook's name; the .sample suffix makes it a file Git never looks for"
    correct: true
  - "Samples are disabled by a setting that has to be turned off"
  - "It runs, but its output is hidden"
  - "It is not executable, and the suffix is only a label"
explain: "Git looks for a file called pre-commit. Renaming the sample and keeping the execute bit is all it takes to enable it."
```

```quiz
id: hooks-no-verify
question: "Which of these does git push --no-verify skip?"
options:
  - text: "Your own pre-push hook, and nothing on the receiving side"
    correct: true
  - "Every hook involved in the push, on both sides"
  - "Nothing; --no-verify only applies to git commit"
  - "The receiving side's update hook, but not pre-receive"
explain: "--no-verify is an instruction to your Git about your hooks. The receiving repository runs pre-receive, update and post-receive regardless, which is why enforceable policy lives there."
```

```quiz
id: hooks-clone
question: "A project keeps its hooks in a tracked githooks/ directory and sets core.hooksPath. What does a fresh clone get?"
options:
  - text: "The hook files, still executable, but not the setting — core.hooksPath has to be set in each clone"
    correct: true
  - "Both the files and the setting, because .gitconfig is cloned with the project"
  - "Neither; hooks are never cloned"
  - "The setting, but the files have to be fetched separately"
explain: "Tracked files are cloned, including their execute bit. .git/config is per-clone, so the hooks arrive switched off — which is also why a clone cannot run a stranger's code at you."
```

```task
id: hooks-stop-a-bad-commit
title: Refuse a half-finished commit
goal: |
  `~/lab/advanced-git/stop/yard` is an ordinary repository with no hooks.

  Write a `pre-commit` hook in a tracked directory called `githooks`, make Git use it, and commit it with the message `Add a pre-commit hook`. The hook must look at the staged change, and when a line being added still says `TODO` it must print exactly

  `pre-commit: a staged line still says TODO`

  on standard error and refuse the commit. Leave its own directory out of what it searches, or it will match itself.

  Then prove it works: add the line `TODO: work out the delivery window` to the end of `yard.md`, stage it, try to commit it with the message `Note the delivery window`, and save what the hook said into `rejected.txt` in the repository. Leave that attempt exactly where it ends up — staged, and not committed.
setup: |
  HOOKS_DIR=/home/learner/lab/advanced-git/stop
  @include shared/hooks-start.sh
hints:
  - 'git config set --local core.hooksPath githooks tells Git to look in githooks instead of .git/hooks.'
  - 'chmod +x the hook: Git will not run a file without the execute bit.'
  - 'git diff --cached -U0 shows the staged change; a pathspec of . with :(exclude)githooks leaves the hooks out of it.'
  - 'The hook writes to standard error, so the attempt is saved with 2> rejected.txt.'
checks:
  - name: The hook is installed, executable and in use
    run: cd /home/learner/lab/advanced-git/stop/yard && git config get core.hooksPath && git ls-files -s githooks/pre-commit | awk '{print $1}'
    expect: |
      githooks
      100755
  - name: It refused the commit in its own words
    run: cd /home/learner/lab/advanced-git/stop/yard && cat rejected.txt
    expect: |
      pre-commit: a staged line still says TODO
  - name: The hook is committed and the refused change is still staged
    run: cd /home/learner/lab/advanced-git/stop/yard && git log --format=%s && git status --short -- yard.md
    expect: |
      Add a pre-commit hook
      Start the yard book
      M  yard.md
solution: |
  cd /home/learner/lab/advanced-git/stop/yard
  mkdir githooks
  cat > githooks/pre-commit <<"SH"
  #!/bin/sh
  staged="git diff --cached -U0 -- . :(exclude)githooks"
  if $staged | grep -q "^+.*TODO"; then
    echo "pre-commit: a staged line still says TODO" >&2
    exit 1
  fi
  SH
  chmod +x githooks/pre-commit
  git config set --local core.hooksPath githooks
  git add githooks/pre-commit
  git commit -q -m 'Add a pre-commit hook'
  printf 'TODO: work out the delivery window\n' >> yard.md
  git add yard.md
  git commit -m 'Note the delivery window' 2> rejected.txt
  cat rejected.txt
  git log --oneline
```

```task
id: hooks-check-the-message
title: Hold the commit message to a shape
goal: |
  `~/lab/advanced-git/message/yard` already has a `pre-commit` hook in `githooks` and `core.hooksPath` set.

  Add a `commit-msg` hook beside it that reads the first line of the proposed message — Git passes the path of the file holding it as the first argument — and refuses any subject that does not start with a capital letter, printing exactly

  `commit-msg: the subject must start with a capital letter`

  on standard error. Commit the hook with the message `Add a commit-msg hook`.

  Then prove it: create `oven.md` holding the single line `Rack oven: 25 minutes`, stage it, try to commit with the message `add the oven list`, and save what the hooks said into `rejected.txt` — the `pre-commit` hook writes to the same place, so its line lands in there too. Finally commit the same change properly with the message `Add the oven list`.
setup: |
  HOOKS_DIR=/home/learner/lab/advanced-git/message
  HOOKS_SHAPE=armed
  @include shared/hooks-start.sh
hints:
  - 'The hook is githooks/commit-msg, and it needs the execute bit like any other.'
  - 'head -1 "$1" is the proposed subject; a case statement with the pattern [A-Z]* tests the first letter.'
  - 'Exit 1 to refuse; falling off the end of the script exits 0 and lets the commit through.'
checks:
  - name: The hook is in place and executable
    run: "cd /home/learner/lab/advanced-git/message/yard && git ls-files -s githooks/commit-msg | awk '{print $1}' && grep commit-msg: rejected.txt"
    expect: |
      100755
      commit-msg: the subject must start with a capital letter
  - name: The rejected message was not committed and the good one was
    run: cd /home/learner/lab/advanced-git/message/yard && git log --format=%s
    expect: |
      Add the oven list
      Add a commit-msg hook
      Add a pre-commit hook
      Start the yard book
  - name: The oven list is committed and nothing is left staged
    run: cd /home/learner/lab/advanced-git/message/yard && cat oven.md && git status --short -- oven.md githooks
    expect: |
      Rack oven: 25 minutes
solution: |
  cd /home/learner/lab/advanced-git/message/yard
  cat > githooks/commit-msg <<"SH"
  #!/bin/sh
  subject=$(head -1 "$1")
  case "$subject" in
    [A-Z]*) ;;
    *)
      echo "commit-msg: the subject must start with a capital letter" >&2
      exit 1
      ;;
  esac
  SH
  chmod +x githooks/commit-msg
  git add githooks/commit-msg
  git commit -q -m 'Add a commit-msg hook'
  printf 'Rack oven: 25 minutes\n' > oven.md
  git add oven.md
  git commit -m 'add the oven list' 2> rejected.txt
  cat rejected.txt
  git commit -q -m 'Add the oven list'
  git log --oneline
```

```task
id: hooks-guard-the-push
title: Keep a WIP commit at home
goal: |
  `~/lab/advanced-git/push/yard` has its `pre-commit` hook in use and `main` already pushed to `../shared.git`.

  Add a `pre-push` hook to `githooks` that refuses to push when any of the commits about to travel has a subject starting with `WIP`, printing exactly

  `pre-push: a WIP commit is on its way out`

  on standard error. Git hands the hook one line per ref on standard input, as the local ref, the local hash, the remote ref and the remote hash. Commit the hook with the message `Add a pre-push hook`.

  Then prove it: append the line `Deck oven: 40 minutes` to `yard.md`, commit it with the subject `WIP the deck oven`, try `git push origin main`, and save everything the push printed into `rejected.txt`. Finally give that commit the subject `Add the deck oven` instead, and push it for real.
setup: |
  HOOKS_DIR=/home/learner/lab/advanced-git/push
  HOOKS_SHAPE=armed
  @include shared/hooks-start.sh
hints:
  - 'Read the lines with: while read -r local_ref local_hash remote_ref remote_hash; do ... done'
  - 'The commits about to travel are the range remote_hash..local_hash; git log --format=%s on it gives their subjects.'
  - 'git commit --amend -m <subject> rewrites the subject of the commit you just made.'
  - 'Save both streams of the push with: git push origin main > rejected.txt 2>&1'
checks:
  - name: The hook is in place and it refused the push
    run: cd /home/learner/lab/advanced-git/push/yard && git ls-files -s githooks/pre-push | awk '{print $1}' && grep 'WIP commit' rejected.txt
    expect: |
      100755
      pre-push: a WIP commit is on its way out
  - name: The renamed commit was pushed
    run: cd /home/learner/lab/advanced-git/push/yard && git -C ../shared.git log --format=%s
    expect: |
      Add the deck oven
      Add a pre-push hook
      Add a pre-commit hook
      Start the yard book
  - name: No WIP commit was left behind here either
    run: cd /home/learner/lab/advanced-git/push/yard && git log --format=%s -1 && cat yard.md && git status --short -- yard.md
    expect: |
      Add the deck oven
      The yard opens at five.
      Deck oven: 40 minutes
solution: |
  cd /home/learner/lab/advanced-git/push/yard
  cat > githooks/pre-push <<"SH"
  #!/bin/sh
  zero=0000000000000000000000000000000000000000
  while read -r local_ref local_hash remote_ref remote_hash; do
    [ "$local_hash" = "$zero" ] && continue
    if [ "$remote_hash" = "$zero" ]; then
      range="$local_hash"
    else
      range="$remote_hash..$local_hash"
    fi
    if git log --format=%s "$range" | grep -q "^WIP"; then
      echo "pre-push: a WIP commit is on its way out" >&2
      exit 1
    fi
  done
  SH
  chmod +x githooks/pre-push
  git add githooks/pre-push
  git commit -q -m 'Add a pre-push hook'
  printf 'Deck oven: 40 minutes\n' >> yard.md
  git commit -q -a -m 'WIP the deck oven'
  git push origin main > rejected.txt 2>&1
  cat rejected.txt
  git commit -q --amend -m 'Add the deck oven'
  git push -q origin main
  git -C ../shared.git log --oneline
```

```task
id: hooks-guard-the-shared-copy
title: Put the rule where it cannot be skipped
goal: |
  `~/lab/advanced-git/server/` holds a repository at `yard/` and an empty bare one at `shared.git/` that nothing has been pushed to yet.

  Install an `update` hook in `shared.git` so that it accepts `refs/heads/main` and refuses every other ref, printing

  `update: this repository only takes main, not <the ref>`

  on standard error, with the ref it was given in place of `<the ref>`.

  Then prove it. In `yard`, make a branch `counter-sign`, add `sign.md` holding the single line `Counter sign: open at seven.` and commit it with the message `Write the counter sign`. Push that branch, and save everything the push printed into `rejected.txt` in `yard`. Then switch back to `main` and push it, which must be accepted.
setup: |
  HOOKS_DIR=/home/learner/lab/advanced-git/server
  @include shared/hooks-start.sh
hints:
  - "A bare repository's hooks live in shared.git/hooks, with no .git in the path."
  - 'The update hook is given three arguments: the ref, the hash it has now, and the hash being pushed.'
  - 'A case statement on "$1" with the pattern refs/heads/main is enough to tell them apart.'
  - 'Save both streams of the push with: git push origin counter-sign > rejected.txt 2>&1'
checks:
  - name: The branch was turned away by the far side
    run: cd /home/learner/lab/advanced-git/server/yard && cat rejected.txt
    expect: |
      remote: update: this repository only takes main, not refs/heads/counter-sign
      remote: error: hook declined to update refs/heads/counter-sign
      To ../shared.git
       ! [remote rejected] counter-sign -> counter-sign (hook declined)
      error: failed to push some refs to '../shared.git'
  - name: The hook is in the bare repository and executable
    run: cd /home/learner/lab/advanced-git/server/shared.git/hooks && ls -1 update && test -x update && echo executable
    expect: |
      update
      executable
  - name: Only main made it across
    run: cd /home/learner/lab/advanced-git/server/yard && ls -1 rejected.txt && git -C ../shared.git for-each-ref --format='%(refname)' && git -C ../shared.git log --format=%s
    expect: |
      rejected.txt
      refs/heads/main
      Start the yard book
solution: |
  cd /home/learner/lab/advanced-git/server
  cat > shared.git/hooks/update <<"SH"
  #!/bin/sh
  case "$1" in
    refs/heads/main) ;;
    *)
      echo "update: this repository only takes main, not $1" >&2
      exit 1
      ;;
  esac
  SH
  chmod +x shared.git/hooks/update
  cd yard
  git switch -q -c counter-sign
  printf 'Counter sign: open at seven.\n' > sign.md
  git add sign.md
  git commit -q -m 'Write the counter sign'
  git push origin counter-sign > rejected.txt 2>&1
  cat rejected.txt
  git switch -q main
  git push -q origin main
  git -C ../shared.git for-each-ref --format='%(refname)'
```
