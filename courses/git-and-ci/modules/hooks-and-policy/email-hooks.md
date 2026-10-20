---
id: email-hooks
title: "Email workflow hooks"
summary: "Patches that arrive by mail are applied by `git am`, which runs three hooks of its own and none of the commit hooks. Patches that leave by mail go through `git send-email`, which runs a fourth before anything is sent. This lesson installs all four, watches them fire, has one rewrite an incoming message and others refuse a patch on the way in and on the way out, and reads the envelope Git would have put on the wire."
minutes: 80
objectives:
  - "Name the three hooks `git am` runs, in order, and what each is given"
  - "Rewrite an incoming commit message from `applypatch-msg`"
  - "Refuse a patch from `applypatch-msg` and from `pre-applypatch`, and say what each leaves behind"
  - "Say why `git am` runs no `pre-commit` or `commit-msg` hook"
  - "Read `sendemail-validate`'s two arguments and its two environment variables"
  - "Turn validation off with `sendemail.validate`, and off per run with `--no-verify`"
sources:
  - title: "githooks(5), applypatch-msg"
    url: https://git-scm.com/docs/githooks#_applypatch_msg
  - title: "githooks(5), sendemail-validate"
    url: https://git-scm.com/docs/githooks#_sendemail_validate
  - title: "git-am(1)"
    url: https://git-scm.com/docs/git-am
resources:
  - title: "git-send-email(1)"
    url: https://git-scm.com/docs/git-send-email
    kind: reference
    note: "The options this lesson passes, and `sendemail.validate`, which decides whether the hook runs at all."
  - title: "git-format-patch(1)"
    url: https://git-scm.com/docs/git-format-patch
    kind: reference
    note: "Where the patch files in the lab came from, and what each header in them means."
---

## Three hooks in, one hook out

A patch that arrives as mail is applied by `git am`, which takes the message and the diff out of the mail and makes a commit from them. Three hooks run on the way: one with the message, one with the change staged, one when the commit exists. A patch that leaves as mail goes through `git send-email`, which runs a fourth hook over every patch in the series before it opens a connection to anything.

The lab has a repository with one commit and four patch files beside it. The branch the patches were made from has been deleted, so the only way that work can reach `main` is through the mailbox.

```console runnable
$ cd ~/lab/hooks-and-policy/mail

$ ls
book
patches
policy

$ ls patches
0001-yard-add-the-stall-list.patch
0002-yard-add-the-jam-stall.patch
0003-add-the-cheese-stall.patch
0004-oven-note-the-deck-oven.patch

$ head -4 patches/0001-yard-add-the-stall-list.patch
From 76af4b26bc0995d36d1e913bebf794c9382cc8ce Mon Sep 17 00:00:00 2001
From: Day Baker <day@yard.example>
Date: Mon, 21 Sep 2026 07:00:00 +0000
Subject: [PATCH 1/4] yard: add the stall list

$ cd book

$ git log --oneline --all
04e96c9 yard: start the book
```

The third patch is the odd one out: its subject names no part of the yard, which is what the refusing hooks later in the lesson are there to catch.

## Install the three, and two witnesses

Three hooks for `git am`, and the two commit hooks from the previous lessons as witnesses: they are here to prove that they are never called.

```console runnable
$ for h in applypatch-msg pre-applypatch post-applypatch pre-commit commit-msg; do cp ../policy/trace-$h .git/hooks/$h; done

$ ls .git/hooks | grep -v sample
applypatch-msg
commit-msg
post-applypatch
pre-applypatch
pre-commit
```

## A patch lands

```console runnable
$ git am ../patches/0001-yard-add-the-stall-list.patch
applypatch-msg: file .git/rebase-apply/final-commit
applypatch-msg: subject yard: add the stall list
Applying: yard: add the stall list
pre-applypatch: no arguments; the change is staged and the commit is next
post-applypatch: HEAD is now 847f22b

$ git log --oneline -2
847f22b yard: add the stall list
04e96c9 yard: start the book
```

The order is `applypatch-msg`, then Git's own `Applying:` line, then `pre-applypatch`, then `post-applypatch`. Read what each one got.

`applypatch-msg` is handed one argument, a file called `.git/rebase-apply/final-commit`. That is the message as it came out of the mail, before anything has been applied: the hook runs first, so it can judge the message without the working tree having moved. `pre-applypatch` gets nothing, and runs when the change is in the index and the commit has not yet been made. `post-applypatch` gets nothing either, and runs when the commit is already there.

And `pre-commit` and `commit-msg` did not run at all. They are installed, they are executable, and `git am` ignored them — it has its own three, and they are the ones a mail-driven project writes its rules into.

## The message hook can edit, not only judge

`applypatch-msg` is handed a file, and nothing stops it writing to that file. A hook that stamps every incoming patch with a trailer is three lines long.

```console runnable
$ cp ../policy/add-arrival-trailer .git/hooks/applypatch-msg

$ git am ../patches/0002-yard-add-the-jam-stall.patch
Applying: yard: add the jam stall
pre-applypatch: no arguments; the change is staged and the commit is next
post-applypatch: HEAD is now 5870fa2

$ git log -1 --format=%B
yard: add the jam stall

Arrived-by: mail
```

The hook printed nothing this time, so the only new line in the output is Git's own; the evidence is in the message, which now carries a trailer nobody typed. This is how a project records that a commit came in by mail rather than through a branch, and the record is machine-readable afterwards because it is a trailer.

## Refusing on the way in

Change the hook to one that judges instead, and the patch whose subject names no part of the yard gets as far as the message and no further.

```console runnable
$ cp ../policy/subject-rule .git/hooks/applypatch-msg

$ git am ../patches/0003-add-the-cheese-stall.patch
subject-rule: the subject must begin with yard:, oven: or gate:

$ git status --short --branch
## main

$ git am --show-current-patch=raw | head -4
From 32d1ae5ed740296e768fb88b04636b819b9ed756 Mon Sep 17 00:00:00 2001
From: Day Baker <day@yard.example>
Date: Wed, 23 Sep 2026 07:00:00 +0000
Subject: [PATCH 3/4] add the cheese stall

$ git am --abort
```

Nothing was applied: `git status` is clean, because `applypatch-msg` runs before the diff is touched. The `am` is still in progress, though, which is why `git am --show-current-patch` can still print the mail that was refused, and why `git am --abort` is needed to put the repository back.

That is worth remembering. A hook that refuses does not leave the repository as it found it; it leaves an interrupted `am` that the person running it has to end.

## Refusing after the patch is applied

`pre-applypatch` runs one step later, and that step makes all the difference.

```console runnable
$ cp ../policy/trace-applypatch-msg .git/hooks/applypatch-msg

$ cp ../policy/no-stalls .git/hooks/pre-applypatch

$ git am ../patches/0003-add-the-cheese-stall.patch
applypatch-msg: file .git/rebase-apply/final-commit
applypatch-msg: subject add the cheese stall
Applying: add the cheese stall
no-stalls: stalls.md is edited in person, not by mail

$ git status --short
M  stalls.md

$ git am --abort
```

The message hook passed, the patch was applied, and only then did `pre-applypatch` say no. `git status` shows `stalls.md` already staged. This hook is the one to use for a rule about the *content* of a change — a test suite, a lint run, a path that is not accepted by mail — because the files are there to look at. The price is that a refusal here leaves a modified index, and `git am --abort` is doing more work than it was a moment ago.

## The last hook cannot refuse anything

```console runnable
$ cp ../policy/trace-pre-applypatch .git/hooks/pre-applypatch

$ cp ../policy/angry-post-applypatch .git/hooks/post-applypatch

$ git am ../patches/0003-add-the-cheese-stall.patch
applypatch-msg: file .git/rebase-apply/final-commit
applypatch-msg: subject add the cheese stall
Applying: add the cheese stall
pre-applypatch: no arguments; the change is staged and the commit is next
angry-post-applypatch: I object, for the record

$ git log --oneline -1
d85c222 add the cheese stall
```

The hook exited 7, said so, and the commit stands. `git am` reports success. `post-applypatch` is for telling somebody — a notification, a log line, a build trigger — and not for guarding anything, exactly as `post-commit` is not.

## What `--no-verify` skips

```console runnable
$ cp ../policy/trace-post-applypatch .git/hooks/post-applypatch

$ cp ../policy/subject-rule .git/hooks/applypatch-msg

$ git am --no-verify ../patches/0004-oven-note-the-deck-oven.patch
Applying: oven: note the deck oven
post-applypatch: HEAD is now 68256e5

$ git log --oneline -1
68256e5 oven: note the deck oven
```

The `applypatch-msg` in place is the refusing one, and the patch went in anyway: `--no-verify` skips `applypatch-msg` and `pre-applypatch`, the two that can refuse. `post-applypatch` ran, because it could not have refused anything in the first place. The shape is the same as `git commit --no-verify` and `git merge --no-verify`: the option turns off the gates and leaves the reporters.

## On the way out: `sendemail-validate`

`git send-email` runs one hook, once per patch, before it sends anything at all. Everything here uses `--dry-run`, so Git goes through the whole run and connects to nothing.

```console runnable
$ cp ../policy/trace-sendemail-validate .git/hooks/sendemail-validate

$ git send-email --dry-run --from day@yard.example --to yard@example.com --suppress-cc=all --quiet ../patches/0001-yard-add-the-stall-list.patch ../patches/0002-yard-add-the-jam-stall.patch
sendemail-validate: patch 1 of 2
sendemail-validate: subject [PATCH 1/4] yard: add the stall list
sendemail-validate: patch 2 of 2
sendemail-validate: subject [PATCH 2/4] yard: add the jam stall
Dry-Sent [PATCH 1/4] yard: add the stall list
Dry-Sent [PATCH 2/4] yard: add the jam stall
```

Two environment variables tell the hook where it is in the series: `GIT_SENDEMAIL_FILE_COUNTER` and `GIT_SENDEMAIL_FILE_TOTAL`. Both validations ran before either `Dry-Sent` line, which is the important part of the design: Git checks the whole series first, and only then starts sending.

## The second argument is the envelope

The hook gets two arguments. The first is the patch file. The second is a temporary file holding the headers Git is about to put on the message.

```console runnable
$ cp ../policy/show-header .git/hooks/sendemail-validate

$ git send-email --dry-run --from day@yard.example --to yard@example.com --suppress-cc=all --quiet ../patches/0001-yard-add-the-stall-list.patch
show-header: the envelope for patch 1 would be
    | From: day@yard.example
    | To: yard@example.com
    | Subject: [PATCH 1/4] yard: add the stall list
    | Date: Tue, 20 Oct 2026 11:46:26 +0000
    | Message-ID: <20261020114626.1760185-1-day@yard.example>
    | X-Mailer: git-send-email 2.53.0
    | MIME-Version: 1.0
    | Content-Transfer-Encoding: 8bit
Dry-Sent [PATCH 1/4] yard: add the stall list
```

Those are the real headers for this run: the addresses as resolved, the subject as it will appear, the message identifier, and the mailer. A hook that checks a project's addressing rules — that patches always go to the list, that a subject carries the right prefix — reads that file rather than guessing from the patch.

## A refusal stops the whole series

```console runnable
$ cp ../policy/subject-rule-validate .git/hooks/sendemail-validate

$ git send-email --dry-run --from day@yard.example --to yard@example.com --suppress-cc=all --quiet ../patches/0001-yard-add-the-stall-list.patch ../patches/0002-yard-add-the-jam-stall.patch ../patches/0003-add-the-cheese-stall.patch
subject-rule-validate: patch 3 names no part of the yard
fatal: ../patches/0003-add-the-cheese-stall.patch: rejected by sendemail-validate hook
fatal: command 'git hook run --ignore-missing sendemail-validate -- <patch> <header>' died with exit code 1
warning: no patches were sent
```

The third patch failed the rule, and the warning on the last line is the one to notice: *no patches were sent*. Not "two were sent and the third was not". Because validation runs over the series before sending begins, one bad patch keeps the entire series off the wire, which is almost always what a person wants when they are mailing a series that has to apply in order.

The exit status is non-zero, so a script that mails patches will notice too.

## Turning validation off

```console runnable
$ git -c sendemail.validate=false send-email --dry-run --from day@yard.example --to yard@example.com --suppress-cc=all --quiet ../patches/0003-add-the-cheese-stall.patch
Dry-Sent [PATCH 3/4] add the cheese stall
```

`sendemail.validate` is the configuration switch, and setting it to `false` for one run skips the hook entirely. The same patch that was refused a moment ago goes out without a word. As with every client-side hook, this is a convenience for the person who owns the repository and not a defence against anybody: the rules that have to hold are the ones enforced where the patches land.

## Where that leaves the repository

```console runnable
$ git log --oneline
68256e5 oven: note the deck oven
d85c222 add the cheese stall
5870fa2 yard: add the jam stall
847f22b yard: add the stall list
04e96c9 yard: start the book

$ git status --short --branch
## main

$ ls .git/hooks | grep -v sample
applypatch-msg
commit-msg
post-applypatch
pre-applypatch
pre-commit
sendemail-validate
```

Three of the four patches are in, by three different routes, and the fourth was refused on the way out. Six hooks are installed, of which `git am` ever called three.

```quiz
id: mail-order
question: "In what order does `git am` call its hooks?"
options:
  - id: a
    text: "`pre-applypatch`, `applypatch-msg`, `post-applypatch`"
  - id: b
    text: "`applypatch-msg`, `pre-applypatch`, `post-applypatch`"
    correct: true
  - id: c
    text: "`pre-commit`, `commit-msg`, `post-commit`"
  - id: d
    text: "`applypatch-msg`, `post-applypatch`, `pre-applypatch`"
explanation: "`applypatch-msg` comes first, with the message as it arrived and nothing applied yet. `pre-applypatch` runs with the change staged and no commit made. `post-applypatch` runs once the commit exists. The commit hooks are not involved at all."
```

```quiz
id: mail-refuse-state
question: "A `pre-applypatch` hook exits non-zero. What state is the repository left in?"
options:
  - id: a
    text: "Clean; nothing was applied"
  - id: b
    text: "The patch is staged in the index and no commit was made"
    correct: true
  - id: c
    text: "The commit was made and then undone"
  - id: d
    text: "The patch is applied to the working tree but not the index"
explanation: "`pre-applypatch` runs after the patch has been applied and staged, so a refusal there leaves the change in the index with the `am` still in progress. `git am --abort` puts it back. A refusal from `applypatch-msg`, which runs earlier, leaves a clean tree instead."
```

```quiz
id: mail-noverify
question: "`git am --no-verify` is used. Which of the three hooks still runs?"
options:
  - id: a
    text: "`applypatch-msg`"
  - id: b
    text: "`pre-applypatch`"
  - id: c
    text: "`post-applypatch`"
    correct: true
  - id: d
    text: "All three; `--no-verify` only affects `git commit`"
explanation: "`--no-verify` skips the hooks that can refuse, which are `applypatch-msg` and `pre-applypatch`. `post-applypatch` runs after the commit exists and could not have refused anything, so it is left alone."
```

```quiz
id: mail-validate-args
question: "What is the second argument given to a `sendemail-validate` hook?"
options:
  - id: a
    text: "The number of the patch in the series"
  - id: b
    text: "A file holding the headers Git is about to send"
    correct: true
  - id: c
    text: "The address the patch is going to"
  - id: d
    text: "Nothing; the hook takes one argument"
explanation: "The first argument is the patch file and the second is a temporary file with the resolved headers, including From, To, Subject and the message identifier. The position in the series arrives as `GIT_SENDEMAIL_FILE_COUNTER` and `GIT_SENDEMAIL_FILE_TOTAL` instead."
```

```quiz
id: mail-validate-refuse
question: "A three-patch series is sent, and `sendemail-validate` refuses the third. What happens to the first two?"
options:
  - id: a
    text: "They are sent; only the third is held back"
  - id: b
    text: "They are sent and then recalled"
  - id: c
    text: "Nothing is sent at all"
    correct: true
  - id: d
    text: "They are sent if `--dry-run` was given"
explanation: "Validation runs over every patch in the series before any of them is sent, so one refusal stops the lot and Git reports `no patches were sent`. For a series that only applies in order, that is the useful behaviour."
```

## Practice

```task
id: mail-watch-a-patch-land
title: Watch a patch arrive
goal: |
  In the lab's `book`, install the three tracing `git am` hooks from the `policy` folder, then apply the first patch in `../patches` with `git am`.

  Capture everything the hooks print into `../arrival.txt`.
hints:
  - 'Each `trace-<name>` script is installed as `.git/hooks/<name>`; they are executable already.'
  - 'The hooks the three are named after are `applypatch-msg`, `pre-applypatch` and `post-applypatch`.'
  - 'Hooks write to standard error: `git am ../patches/0001-yard-add-the-stall-list.patch 2> ../arrival.txt`.'
setup: |
  MHOOKS_DIR=/home/learner/lab/hooks-and-policy/arriving
  @include shared/mail-hooks-start.sh
checks:
  - name: All three ran, in order
    run: "grep -oE '^[a-z-]+:' /home/learner/lab/hooks-and-policy/arriving/arrival.txt | uniq | tr -d ':'"
    expect: |
      applypatch-msg
      pre-applypatch
      post-applypatch
  - name: And the message hook was handed the mail
    run: "grep 'file' /home/learner/lab/hooks-and-policy/arriving/arrival.txt"
    expect: "applypatch-msg: file .git/rebase-apply/final-commit"
  - name: The patch became a commit
    run: "cd /home/learner/lab/hooks-and-policy/arriving/book && git log --oneline | wc -l"
    expect: "2"
solution: |
  cd ~/lab/hooks-and-policy/arriving/book
  cp ../policy/trace-applypatch-msg .git/hooks/applypatch-msg
  cp ../policy/trace-pre-applypatch .git/hooks/pre-applypatch
  cp ../policy/trace-post-applypatch .git/hooks/post-applypatch
  git am ../patches/0001-yard-add-the-stall-list.patch 2> ../arrival.txt
  cat ../arrival.txt
```

```task
id: mail-stamp-the-arrival
title: Stamp every patch that arrives
goal: |
  In the lab's `book`, install the `add-arrival-trailer` script from the `policy` folder as the hook that sees an incoming message, then apply the first patch in `../patches`.

  Write the full message of the commit that resulted into `../message.txt`.
hints:
  - 'The hook that is handed the incoming message, as its first argument, is `applypatch-msg`.'
  - 'Nothing else needs installing; the script already calls `git interpret-trailers`.'
  - '`git log -1 --format=%B` prints a commit message in full.'
setup: |
  MHOOKS_DIR=/home/learner/lab/hooks-and-policy/stamping
  @include shared/mail-hooks-start.sh
checks:
  - name: The message carries the trailer
    run: "cat /home/learner/lab/hooks-and-policy/stamping/message.txt"
    expect: |
      yard: add the stall list

      Arrived-by: mail
  - name: And Git reads it back as a trailer
    run: "cd /home/learner/lab/hooks-and-policy/stamping/book && git log -1 --format='%(trailers:only,unfold)'"
    expect: "Arrived-by: mail"
  - name: Installed under the name git am looks for
    run: "cd /home/learner/lab/hooks-and-policy/stamping/book && cmp -s .git/hooks/applypatch-msg ../policy/add-arrival-trailer && echo matches"
    expect: "matches"
solution: |
  cd ~/lab/hooks-and-policy/stamping/book
  cp ../policy/add-arrival-trailer .git/hooks/applypatch-msg
  git am ../patches/0001-yard-add-the-stall-list.patch
  git log -1 --format=%B > ../message.txt
  cat ../message.txt
```

```task
id: mail-refuse-a-subject
title: Turn a patch away at the door
goal: |
  In the lab's `book`, install the `subject-rule` script from the `policy` folder as the hook that sees an incoming message, then try to apply the third patch in `../patches`, whose subject names no part of the yard.

  Write the hook's complaint to `../refused.txt` and the exit status of `git am` to `../status.txt`, end the interrupted `am`, and record where `HEAD` points in `../tip.txt`.
hints:
  - 'The script goes in as `.git/hooks/applypatch-msg`.'
  - 'The hook writes to standard error: `git am ../patches/0003-add-the-cheese-stall.patch 2> ../refused.txt`.'
  - 'Right after that command, `echo $? > ../status.txt` records how it ended; then `git am --abort`.'
setup: |
  MHOOKS_DIR=/home/learner/lab/hooks-and-policy/screening
  @include shared/mail-hooks-start.sh
checks:
  - name: The hook said why
    run: "cat /home/learner/lab/hooks-and-policy/screening/refused.txt"
    expect: "subject-rule: the subject must begin with yard:, oven: or gate:"
  - name: And git am failed
    run: "cat /home/learner/lab/hooks-and-policy/screening/status.txt"
    expect: "1"
  - name: HEAD never moved
    run: "cat /home/learner/lab/hooks-and-policy/screening/tip.txt"
    expect: "04e96c98618d96f6f2211f7943e7be5942384af2"
solution: |
  cd ~/lab/hooks-and-policy/screening/book
  cp ../policy/subject-rule .git/hooks/applypatch-msg
  git am ../patches/0003-add-the-cheese-stall.patch 2> ../refused.txt
  echo $? > ../status.txt
  git am --abort
  git rev-parse HEAD > ../tip.txt
  cat ../refused.txt ../status.txt ../tip.txt
```

```task
id: mail-check-on-the-way-out
title: Validate a series before it is sent
goal: |
  In the lab's `book`, install the `trace-sendemail-validate` script from the `policy` folder as the hook `git send-email` runs, then dry-run a send of the first two patches in `../patches` to `yard@example.com` from `day@yard.example`.

  Capture everything the command printed, on both streams, into `../outgoing.txt`.
hints:
  - 'The hook is installed as `.git/hooks/sendemail-validate`.'
  - 'A send that goes nowhere is `git send-email --dry-run --from day@yard.example --to yard@example.com --suppress-cc=all --quiet` followed by the two patch files.'
  - 'Both streams into one file is `> ../outgoing.txt 2>&1` at the end of the command.'
setup: |
  MHOOKS_DIR=/home/learner/lab/hooks-and-policy/outgoing
  @include shared/mail-hooks-start.sh
checks:
  - name: The hook ran once per patch
    run: "grep -c '^sendemail-validate: patch' /home/learner/lab/hooks-and-policy/outgoing/outgoing.txt"
    expect: "2"
  - name: And knew where it was in the series
    run: "grep 'patch 2 of' /home/learner/lab/hooks-and-policy/outgoing/outgoing.txt"
    expect: "sendemail-validate: patch 2 of 2"
  - name: Both patches got as far as the dry run
    run: "grep -c '^Dry-Sent' /home/learner/lab/hooks-and-policy/outgoing/outgoing.txt"
    expect: "2"
solution: |
  cd ~/lab/hooks-and-policy/outgoing/book
  cp ../policy/trace-sendemail-validate .git/hooks/sendemail-validate
  git send-email --dry-run --from day@yard.example --to yard@example.com --suppress-cc=all --quiet ../patches/0001-yard-add-the-stall-list.patch ../patches/0002-yard-add-the-jam-stall.patch > ../outgoing.txt 2>&1
  cat ../outgoing.txt
```

The patches themselves, where they come from and how a series is put together, are [[email-and-patches]]; the same rules enforced on a hosting service instead of a mailbox are [[hosted-project-workflows]].
