---
id: editing-messages-and-authorship
title: Messages, authorship and trailers
summary: "Every commit records two people and two times, and an amend treats them differently: the author and the author date survive, the committer becomes whoever ran the command. Trailers are the structured part of a message, a last paragraph of key and value lines, and git interpret-trailers is the tool that reads and writes them — on a file, on a commit, or on every commit of a branch."
minutes: 50
objectives:
  - "Read the author and the committer of a commit separately, and find both in the raw commit object"
  - "Change a commit message with git commit --amend and say which fields survive it"
  - "Set the author of a commit with --author, and take it over with --reset-author"
  - "Add a trailer to a commit and read it back with the trailers placeholders of git log --format"
  - "Parse and edit trailers in a message file with git interpret-trailers, including --in-place and --where"
  - "Define a project's own trailer tokens and duplicate policy with the trailer configuration"
sources:
  - title: "git-commit, --amend and --reset-author"
    url: https://git-scm.com/docs/git-commit#Documentation/git-commit.txt---reset-author
  - title: "git-interpret-trailers"
    url: https://git-scm.com/docs/git-interpret-trailers
resources:
  - title: "git-log, the trailers placeholders"
    url: https://git-scm.com/docs/git-log#Documentation/git-log.txt-emtrailersoptionsem
    kind: reference
    note: "What key, valueonly, separator and the other trailers options do in a format string."
---

## Two people on every commit

A commit records two identities and two times. The author is whoever wrote the change; the committer is whoever put this particular commit object here. Most of the time they are the same person and nobody notices. They come apart whenever a commit is made on somebody else's behalf — a patch applied from an email, a cherry-pick, a rebase — because replaying somebody's work makes you the committer of it without making you its author.

Build a repository where all three combinations are present.

```console runnable
$ mkdir -p ~/lab/rewriting-history/messages

$ cd ~/lab/rewriting-history/messages

$ git init -q -b main

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'The yard opens at five.\n' > yard.md

$ git add yard.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Start the yard book'

$ printf 'Night loaves: 20\n' > night.md

$ git add night.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q --author='Night Baker <night@example.com>' -m 'Add the night list'

$ printf 'Deliveries leave at six.\n' >> yard.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -a --author='Yard Office <office@example.com>' -m 'Add the delvery note'

$ git log --oneline
02d9e87 Add the delvery note
e3957a7 Add the night list
f49d96f Start the yard book
```

Three commits: one plain, one authored by the night baker, and one made on the yard office laptop, where the identity was never configured properly and the subject was typed in a hurry.

## Reading both of them

```console runnable
$ git log --pretty=fuller -2
commit 02d9e87c7daee7b7749c3efaa76bc9649cc4b2b8
Author:     Yard Office <office@example.com>
AuthorDate: Tue Sep 22 07:00:00 2026 +0000
Commit:     Hillside Bakery <bakery@example.com>
CommitDate: Tue Sep 22 07:00:00 2026 +0000

    Add the delvery note

commit e3957a76375a371db54af456abac390429cf0d6a
Author:     Night Baker <night@example.com>
AuthorDate: Mon Sep 21 07:00:00 2026 +0000
Commit:     Hillside Bakery <bakery@example.com>
CommitDate: Mon Sep 21 07:00:00 2026 +0000

    Add the night list

$ git log --format='%h  %an <%ae>  %cn <%ce>' -3
02d9e87  Yard Office <office@example.com>  Hillside Bakery <bakery@example.com>
e3957a7  Night Baker <night@example.com>  Hillside Bakery <bakery@example.com>
f49d96f  Hillside Bakery <bakery@example.com>  Hillside Bakery <bakery@example.com>

$ git log --format='%h  author %ad  commit %cd' --date=short -3
02d9e87  author 2026-09-22  commit 2026-09-22
e3957a7  author 2026-09-21  commit 2026-09-21
f49d96f  author 2026-09-20  commit 2026-09-20

$ git cat-file commit HEAD | head -5
tree b62fefb7a38d4a4bed9b096bbf690afb6c964c3f
parent e3957a76375a371db54af456abac390429cf0d6a
author Yard Office <office@example.com> 1790060400 +0000
committer Hillside Bakery <bakery@example.com> 1790060400 +0000
```

`git log --pretty=fuller` is the quick way: four lines instead of two. In a format string the author is `%an`, `%ae`, `%ad` and the committer is `%cn`, `%ce`, `%cd` — the same letters with c for commit.

The last command is the useful one for understanding the rest of this lesson. A commit object is a short text file, and the author and the committer are two lines of it: a name, an address, a count of seconds and a timezone offset. There is nowhere else for any of this to live. Change any of it and you have a different text, so a different hash, so a different commit.

## Changing the message

```console runnable
$ git commit --amend -m 'Add the delivery note'
[main 628a821] Add the delivery note
 Author: Yard Office <office@example.com>
 Date: Tue Sep 22 07:00:00 2026 +0000
 1 file changed, 1 insertion(+)

$ git log -1 --format='%h  %s'
628a821  Add the delivery note

$ git log -1 --format='author %ad  commit %cd' --date=iso-strict
author 2026-09-22T07:00:00Z  commit 2026-10-20T01:51:24Z

$ git log --oneline
628a821 Add the delivery note
e3957a7 Add the night list
f49d96f Start the yard book
```

Four things to notice.

The hash changed, because the commit object changed. The old commit is still in the repository, unreferenced, for as long as it takes the reflog to expire.

The author and the author date survived. Amending a message is not a claim of authorship.

The committer date is now, because committing is what just happened.

And the summary line grew two lines of its own: an `Author:` line, because the author is not the committer, and a `Date:` line, because the author date is not today. Git prints those two only when they would otherwise be surprising.

`--amend` only ever touches the tip commit. A message further back is a rebase — either an interactive one where the command is changed to `reword`, or the autosquash route from earlier in this module.

## Changing who wrote it

```console runnable
$ git log -1 --format='%an <%ae>'
Yard Office <office@example.com>

$ git commit --amend --no-edit --author='Hillside Bakery <bakery@example.com>'
[main 6727c92] Add the delivery note
 Date: Tue Sep 22 07:00:00 2026 +0000
 1 file changed, 1 insertion(+)

$ git log -1 --format='%an <%ae>  author %ad' --date=short
Hillside Bakery <bakery@example.com>  author 2026-09-22

$ git commit --amend --no-edit --reset-author
[main 05ae38c] Add the delivery note
 1 file changed, 1 insertion(+)

$ git log -1 --format='%an <%ae>  author %ad  commit %cd' --date=short
Hillside Bakery <bakery@example.com>  author 2026-10-20  commit 2026-10-20
```

Two different jobs.

`--author=` names somebody else as the author and leaves the author date alone. It is for committing work that is not yours: the change came from the night baker, so the night baker is the author and you are the committer.

`--reset-author` is the opposite claim — this is mine, and the configured identity is correct. It sets the author to your `user.name` and `user.email`, and it also sets the author date to now, which is why both dates read today afterwards. The usual reason to reach for it is a commit made before `user.email` was configured properly.

Both of them, like everything else here, build a new commit.

## Trailers

The end of a commit message is often a block of lines like `Reviewed-by: somebody` or `Fixes: yard-13`. Those are trailers. Nothing in the commit object marks them as special — they are an ordinary part of the message, and the convention is that the last paragraph, if every line of it looks like a key and a value, is machine-readable.

Git has a tool for them, and `git commit` knows how to add one.

```console runnable
$ git commit --amend --no-edit --trailer 'Reviewed-by: Day Baker <day@example.com>'
[main a658971] Add the delivery note
 Date: Tue Oct 20 01:51:24 2026 +0000
 1 file changed, 1 insertion(+)

$ git show -s --format=%B HEAD
Add the delivery note

Reviewed-by: Day Baker <day@example.com>


$ git log -1 --format='%(trailers)'
Reviewed-by: Day Baker <day@example.com>


$ git log -1 --format='%(trailers:key=Reviewed-by,valueonly)'
Day Baker <day@example.com>


$ git commit --amend --no-edit --trailer 'Reviewed-by: Day Baker <day@example.com>'
[main a658971] Add the delivery note
 Date: Tue Oct 20 01:51:24 2026 +0000
 1 file changed, 1 insertion(+)

$ git show -s --format=%B HEAD
Add the delivery note

Reviewed-by: Day Baker <day@example.com>


$ git commit --amend --no-edit --trailer 'Reviewed-by: Night Baker <night@example.com>'
[main dbf537f] Add the delivery note
 Date: Tue Oct 20 01:51:24 2026 +0000
 1 file changed, 1 insertion(+)

$ git show -s --format=%B HEAD
Add the delivery note

Reviewed-by: Day Baker <day@example.com>
Reviewed-by: Night Baker <night@example.com>
```

`%(trailers)` prints the whole block and `%(trailers:key=...)` picks one key out of it; `valueonly` drops the key and leaves the value.

The second amend is the interesting one. The same trailer was added again, and the hash did not change — not a new commit with the same content, the same commit, because adding a trailer whose value is already the last one of its kind does nothing. A different value is appended instead. That default policy has a name, `addIfDifferentNeighbor`, and it can be changed.

## Reading trailers out of a message

```console runnable
$ git show -s --format=%B HEAD | git interpret-trailers --parse
Reviewed-by: Day Baker <day@example.com>
Reviewed-by: Night Baker <night@example.com>

$ printf 'Add the rack\n\nThis last line is prose, not a trailer.\n' | git interpret-trailers --parse

$ printf 'Add the rack\n\nThis last line is prose, not a trailer.\n' | git interpret-trailers --trailer 'Refs: yard-13'
Add the rack

This last line is prose, not a trailer.

Refs: yard-13
```

`--parse` prints only the trailers, one per line, unfolded. It is the way to ask a message a question rather than rewrite it.

The second message gets nothing, and that is the whole definition in one example: its last paragraph is a sentence, not a block of key and value lines, so it has no trailers. Adding one to a message like that starts a new paragraph rather than appending to the prose, which is exactly what a hook should do when it stamps a message that has none.

## Editing a message file in place

```console runnable
$ printf 'Add the oven list\n\nThe deck oven and the rack oven, with their timings.\n' > msg.txt

$ git interpret-trailers --in-place --trailer 'Acked-by: Night Baker <night@example.com>' msg.txt

$ cat msg.txt
Add the oven list

The deck oven and the rack oven, with their timings.

Acked-by: Night Baker <night@example.com>

$ git interpret-trailers --in-place --trailer 'Acked-by: Night Baker <night@example.com>' msg.txt

$ cat msg.txt
Add the oven list

The deck oven and the rack oven, with their timings.

Acked-by: Night Baker <night@example.com>

$ git interpret-trailers --in-place --where before --trailer 'Refs: yard-12' msg.txt

$ cat msg.txt
Add the oven list

The deck oven and the rack oven, with their timings.

Refs: yard-12
Acked-by: Night Baker <night@example.com>
```

`--in-place` rewrites the file instead of printing to standard output, which is what a hook holding a message file wants. Running it twice is safe, and that matters: a `commit-msg` hook runs again on every amend.

`--where before` puts the new trailer above the existing block rather than below it. There is also `after`, `start` and `end`, and a `trailer.where` setting for when every trailer should go in the same place.

## Configuring the trailers a project uses

```console runnable
$ git config set --local trailer.ack.key "Acked-by: "

$ git interpret-trailers --trailer 'ack: Yard Office' msg.txt
Add the oven list

The deck oven and the rack oven, with their timings.

Refs: yard-12
Acked-by: Night Baker <night@example.com>
Acked-by: Yard Office

$ git config set --local trailer.ack.ifexists doNothing

$ git interpret-trailers --trailer 'ack: Yard Office' msg.txt
Add the oven list

The deck oven and the rack oven, with their timings.

Refs: yard-12
Acked-by: Night Baker <night@example.com>

$ git config get --local trailer.ack.key
Acked-by: 
```

`trailer.<token>.key` defines a short name for a key, so a project can standardise on `Acked-by: ` without anyone having to spell it. The token is matched case-insensitively against what is typed before the separator.

`trailer.<token>.ifexists` sets what happens when the key is already present. Here `doNothing` means the second attempt added nothing at all. The others are `addIfDifferent`, `addIfDifferentNeighbor`, which is the default, `add`, which always appends, and `replace`. `trailer.ifexists` sets the policy for every key at once, and there is a matching `trailer.ifmissing`.

A `commit-msg` hook that normalises or rejects trailers is the natural place for all of this, and that is [[hooks-and-policy]].

## A trailer on every commit

A single trailer on the tip is easy. Putting one on every commit of a branch is the same amend, run once per commit, which is exactly what an exec in a rebase does.

```console runnable
$ git rebase --exec "git commit --amend --no-edit --trailer 'Checked-by: Yard Office'" --root
Executing: git commit --amend --no-edit --trailer 'Checked-by: Yard Office'
[detached HEAD 0567513] Start the yard book
 Date: Sun Sep 20 07:00:00 2026 +0000
 1 file changed, 1 insertion(+)
 create mode 100644 yard.md
Executing: git commit --amend --no-edit --trailer 'Checked-by: Yard Office'
[detached HEAD e9a4755] Add the night list
 Author: Night Baker <night@example.com>
 Date: Mon Sep 21 07:00:00 2026 +0000
 1 file changed, 1 insertion(+)
 create mode 100644 night.md
Executing: git commit --amend --no-edit --trailer 'Checked-by: Yard Office'
[detached HEAD 76cd293] Add the delivery note
 Date: Tue Oct 20 01:51:24 2026 +0000
 1 file changed, 1 insertion(+)
Successfully rebased and updated refs/heads/main.

$ git log --format='%h  %an  %s'
76cd293  Hillside Bakery  Add the delivery note
e9a4755  Night Baker  Add the night list
0567513  Hillside Bakery  Start the yard book

$ git log --format='%h  %(trailers:key=Checked-by,valueonly)'
76cd293  Yard Office

e9a4755  Yard Office

0567513  Yard Office
```

Every commit was amended and every commit has the trailer. The night baker is still the author of the night list — the amend changed the message, not the authorship, and the rebase preserved the author of each commit it replayed.

Everything has a new hash and today's committer date, because every one of these commits was rebuilt. On a branch nobody else has that is free. On a branch somebody has pulled it is a force-push and a conversation.

## Where that leaves things

```console runnable
$ git log --pretty=fuller -1
commit 76cd293a6d4f71f8713f5e4c6a0122d36b3aa1ec
Author:     Hillside Bakery <bakery@example.com>
AuthorDate: Tue Oct 20 01:51:24 2026 +0000
Commit:     Hillside Bakery <bakery@example.com>
CommitDate: Tue Oct 20 01:51:24 2026 +0000

    Add the delivery note
    
    Reviewed-by: Day Baker <day@example.com>
    Reviewed-by: Night Baker <night@example.com>
    Checked-by: Yard Office

$ git show -s --format=%B HEAD
Add the delivery note

Reviewed-by: Day Baker <day@example.com>
Reviewed-by: Night Baker <night@example.com>
Checked-by: Yard Office


$ git status --short
?? msg.txt
```

One subject, two reviewers, one check, and a message a script can read.

## What to remember

A commit holds an author and a committer, each with a name, an address and a time. `git log --pretty=fuller` shows all four, `%an` and `%cn` and their relatives pick them out of a format string, and `git cat-file commit` shows the two lines they really are.

`git commit --amend` keeps the author and the author date, makes you the committer, and builds a new commit. `--author=` sets a different author without touching the author date; `--reset-author` sets the author to your configured identity and the author date to now.

Trailers are the last paragraph of a message when every line of it is a key and a value. `git commit --trailer` adds one, `%(trailers)` and `%(trailers:key=...,valueonly)` read them back, and `git interpret-trailers` parses or edits them, with `--in-place` for a file and `--where` for position.

`trailer.<token>.key` names a project's trailers and `trailer.<token>.ifexists` decides what a repeat does. Adding the same trailer twice is a no-op by default.

Turning trailers into a report, across many commits and many contributors, is [[inspecting-history]].

```quiz
id: msg-amend-fields
question: "You run git commit --amend -m with a new message on a commit somebody else authored. What does the new commit record?"
options:
  - text: "The original author and author date, with you as committer and the committer date set to now"
    correct: true
  - "You as both author and committer, with both dates set to now"
  - "The original author and committer, with only the message changed"
  - "The original author and author date, and the original committer date as well"
explain: "Amending is committing, so the committer is whoever ran the command and the committer date is now. Authorship is left alone unless --author or --reset-author says otherwise."
```

```quiz
id: msg-reset-author
question: "A commit of your own was made before user.email was configured, so it carries the wrong address. Which option fixes it?"
options:
  - text: "git commit --amend --reset-author, which sets the author to the configured identity and the author date to now"
    correct: true
  - "git commit --amend --author, which is the only option that can change an author"
  - "git commit --amend on its own, which always refreshes the author from the configuration"
  - "Nothing on git commit can change authorship; it has to be a filter"
explain: "--author= names somebody else and keeps the author date; --reset-author claims the commit for the configured identity and resets the author date with it."
```

```quiz
id: msg-what-is-a-trailer
question: "git interpret-trailers --parse on a message prints nothing at all. What does that tell you?"
options:
  - text: "The last paragraph of the message is not a block of key and value lines, so the message has no trailers"
    correct: true
  - "The message is empty"
  - "The trailers are there but no trailer configuration has been set"
  - "The message has trailers but they are not in a format Git recognises as keys"
explain: "A trailer is only a trailer by position and shape: the last paragraph, every line of it a key, a separator and a value. A closing sentence of prose means there are no trailers to parse."
```

```quiz
id: msg-trailer-twice
question: "A commit already ends with Reviewed-by and an address. You amend it adding exactly the same trailer again. What happens by default?"
options:
  - text: "Nothing is added and the commit is unchanged, because the same value is already the last trailer of that key"
    correct: true
  - "The trailer is added a second time"
  - "The command fails and says the trailer is already present"
  - "The existing trailer is replaced by the new one, producing a new hash"
explain: "The default policy is addIfDifferentNeighbor. trailer.<token>.ifexists changes it to doNothing, addIfDifferent, add or replace."
```

```task
id: msg-fix-the-subject
title: Fix the subject without claiming the commit
goal: |
  `~/lab/rewriting-history/subject/` holds the yard repository. The last commit was typed in a hurry and its subject reads `Add the delvery note`.

  Correct it to `Add the delivery note`. It is still the yard office's commit, so leave the author and the author date exactly as they are.
hints:
  - 'git commit --amend -m <message> replaces the message of the tip commit.'
  - 'An amend leaves authorship alone; it only makes you the committer.'
  - 'git log -1 --pretty=fuller shows both identities and both dates.'
setup: |
  MSG_DIR=/home/learner/lab/rewriting-history/subject
  @include shared/msg-start.sh
checks:
  - name: The subject is right and the author was not touched
    run: cd /home/learner/lab/rewriting-history/subject && git log -1 --format=%s && git log -1 --format='%an <%ae>' && git log -1 --format=%ad --date=short
    expect: |
      Add the delivery note
      Yard Office <office@example.com>
      2026-09-22
  - name: The author date survived the amend
    run: cd /home/learner/lab/rewriting-history/subject && git log -1 --format=%s && test "$(git log -1 --format=%at)" != "$(git log -1 --format=%ct)" && echo kept
    expect: |
      Add the delivery note
      kept
  - name: Nothing else moved
    run: cd /home/learner/lab/rewriting-history/subject && git log --format=%s && git rev-list --count HEAD && git status --short
    expect: |
      Add the delivery note
      Add the night list
      Start the yard book
      3
solution: |
  cd /home/learner/lab/rewriting-history/subject
  git log -1 --pretty=fuller
  git commit --amend -m 'Add the delivery note'
  git log -1 --pretty=fuller
```

```task
id: msg-claim-the-commit
title: Claim a commit that is yours
goal: |
  `~/lab/rewriting-history/claim/` holds the same repository. The last commit was made on the yard office laptop, where nobody had configured an identity, so it is attributed to `Yard Office <office@example.com>`. It is really the bakery's work.

  Make the bakery the author of it, with the author date set to the moment you take it over. Leave the message as it is, typo and all.
hints:
  - 'The repository already has user.name and user.email set locally; the amend should use them.'
  - 'One option on git commit --amend does both the identity and the date.'
  - 'git log -1 --format=%at and %ct print the two times as plain numbers, which is an easy way to compare them.'
setup: |
  MSG_DIR=/home/learner/lab/rewriting-history/claim
  @include shared/msg-start.sh
checks:
  - name: The bakery is the author now, and the message is untouched
    run: cd /home/learner/lab/rewriting-history/claim && git log -1 --format='%an <%ae>' && git log -1 --format=%s
    expect: |
      Hillside Bakery <bakery@example.com>
      Add the delvery note
  - name: The author date was taken over with it
    run: cd /home/learner/lab/rewriting-history/claim && test "$(git log -1 --format=%ad --date=short)" != 2026-09-22 && echo moved && test "$(git log -1 --format=%at)" = "$(git log -1 --format=%ct)" && echo same && git rev-list --count HEAD
    expect: |
      moved
      same
      3
  - name: The other commits kept their authors
    run: cd /home/learner/lab/rewriting-history/claim && git log --format=%an && git status --short
    expect: |
      Hillside Bakery
      Night Baker
      Hillside Bakery
solution: |
  cd /home/learner/lab/rewriting-history/claim
  git log -1 --pretty=fuller
  git commit --amend --no-edit --reset-author
  git log -1 --pretty=fuller
```

```task
id: msg-file-the-trailers
title: Give the yard its own trailer
goal: |
  `~/lab/rewriting-history/trailers/` holds the repository and a draft message in `note.txt`.

  The yard signs work off with `Acked-by:` lines and nobody wants to type that. Teach this repository that `ack` is a short name for the `Acked-by: ` key, then use it to add `Acked-by: Night Baker <night@example.com>` to `note.txt`, editing the file in place rather than printing it.

  The draft also needs `Refs: yard-12`, and that one should sit above the `Acked-by:` line.
hints:
  - 'The setting is trailer.<token>.key, and its value includes the colon and the space.'
  - 'git interpret-trailers --in-place <file> edits the file; without it the result goes to the terminal.'
  - '--where before puts the new trailer above the trailers that are already there.'
setup: |
  mkdir -p /home/learner/lab/rewriting-history/trailers
  if [ ! -f /home/learner/lab/rewriting-history/trailers/note.txt ]; then
    printf 'Add the oven list\n\nThe deck oven and the rack oven, with their timings.\n' \
      > /home/learner/lab/rewriting-history/trailers/note.txt
  fi
  MSG_DIR=/home/learner/lab/rewriting-history/trailers
  @include shared/msg-start.sh
checks:
  - name: The draft carries both trailers, in that order
    run: cd /home/learner/lab/rewriting-history/trailers && cat note.txt
    expect: |
      Add the oven list

      The deck oven and the rack oven, with their timings.

      Refs: yard-12
      Acked-by: Night Baker <night@example.com>
  - name: The short token is configured and works
    run: "cd /home/learner/lab/rewriting-history/trailers && git config get --local trailer.ack.key && git interpret-trailers --trailer 'ack: Yard Office' note.txt | tail -2"
    expect: |
      Acked-by:
      Acked-by: Night Baker <night@example.com>
      Acked-by: Yard Office
  - name: Only the trailers were added, and nothing was committed
    run: cd /home/learner/lab/rewriting-history/trailers && git interpret-trailers --parse note.txt && git log --format=%s
    expect: |
      Refs: yard-12
      Acked-by: Night Baker <night@example.com>
      Add the delvery note
      Add the night list
      Start the yard book
solution: |
  cd /home/learner/lab/rewriting-history/trailers
  cat note.txt
  git config set --local trailer.ack.key "Acked-by: "
  git interpret-trailers --in-place --trailer 'ack: Night Baker <night@example.com>' note.txt
  git interpret-trailers --in-place --where before --trailer 'Refs: yard-12' note.txt
  cat note.txt
```

```task
id: msg-stamp-every-commit
title: Stamp every commit of the branch
goal: |
  `~/lab/rewriting-history/stamp/` holds the repository with the yard's review trailers already on the first two commits.

  The office now wants `Checked-by: Yard Office` on every commit of `main`, including the first one. Add it to all three, without disturbing the `Reviewed-by:` trailers that are already there and without changing any subject or any author.
hints:
  - 'git commit --amend --trailer adds a trailer to one commit; a rebase --exec runs a command after every commit it replays.'
  - 'Reaching the very first commit means rebasing from the root.'
  - 'An amend inside an exec needs --no-edit so that no editor opens.'
setup: |
  MSG_DIR=/home/learner/lab/rewriting-history/stamp
  MSG_SHAPE=reviewed
  @include shared/msg-start.sh
checks:
  - name: All three commits carry the check
    run: "cd /home/learner/lab/rewriting-history/stamp && git rev-list --count HEAD && git log --format=%B | grep -c '^Checked-by: Yard Office$'"
    expect: |
      3
      3
  - name: The review trailers survived and the authors did too
    run: cd /home/learner/lab/rewriting-history/stamp && git log --format=%an && git log --format=%B | grep -cE '^(Checked-by|Reviewed-by)'
    expect: |
      Yard Office
      Night Baker
      Hillside Bakery
      5
  - name: The subjects are untouched and the tip is stamped
    run: cd /home/learner/lab/rewriting-history/stamp && git log --format=%s && git log -1 --format='%(trailers:key=Checked-by,valueonly)'
    expect: |
      Add the delvery note
      Add the night list
      Start the yard book
      Yard Office
solution: |
  cd /home/learner/lab/rewriting-history/stamp
  git log --format='%h  %s'
  git rebase --exec "git commit --amend --no-edit --trailer 'Checked-by: Yard Office'" --root
  git log --format=%B
```
