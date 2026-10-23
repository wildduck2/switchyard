---
id: secret-removal-and-republication
title: "Secret removal and coordinated republication"
summary: "A lab credential was committed, then deleted at the tip, and is still in every clone. This lesson removes it from the whole history with `git filter-repo --replace-text` and `--replace-message`, runs the same job again as a declared sensitive-data removal, proves the result with `git rev-list`, `git grep` and an all-objects scan, force-pushes it to the local server, and then cleans the stale clone that still has the old history. Rotation comes first, and the lesson says why."
minutes: 115
objectives:
  - "Find every place a committed secret still exists: blobs, commit messages and unreachable objects"
  - "Write a `--replace-text` expressions file with literal, regex and replacement forms"
  - "Rewrite blob content and commit messages, and explain why `--replace-text` alone is not enough"
  - "Use `--sensitive-data-removal` and read the cleanup instructions and first-changed commits it reports"
  - "Verify a removal with `git grep` over every commit, the `-S` pickaxe, and a scan of every object in the store"
  - "Republish with a forced mirror push, and show that the server keeps the old objects until it prunes"
  - "Clean a stale clone, and say why fetching alone does not clean it"
  - "State the rotation and coordination requirements that surround the rewrite"
sources:
  - title: "git-filter-repo(1), Sensitive Data Removals"
    url: https://htmlpreview.github.io/?https://github.com/newren/git-filter-repo/blob/docs/html/git-filter-repo.html
  - title: "git-grep(1)"
    url: https://git-scm.com/docs/git-grep
  - title: "git-rev-list(1)"
    url: https://git-scm.com/docs/git-rev-list
  - title: "git-gc(1)"
    url: https://git-scm.com/docs/git-gc
resources:
  - title: "git-cat-file(1)"
    url: https://git-scm.com/docs/git-cat-file
    kind: reference
    note: "`--batch-all-objects` is the only walk that sees objects nothing points at, which is what a verification pass needs."
  - title: "git-push(1)"
    url: https://git-scm.com/docs/git-push
    kind: reference
    note: "What `--mirror` sends, and what `--force` overrides on the receiving end."
  - title: "gitcredentials(7)"
    url: https://git-scm.com/docs/gitcredentials
    kind: reference
    note: "Where credentials should have been, so that this lesson is not needed twice."
---

## What was committed, and where it still is

```console runnable
$ ls
srv.git
yard

$ git -C yard log --oneline --all
2fd5959 stop printing the key in the notes
1922343 read the key from the environment
35057c0 rotate to LABKEYID0001EXAMPLE everywhere
4173dd0 a setup note
26f8b20 wire up the service
8354d1e the service settings
b997019 a readme

$ git -C yard show main:config/service.env
SERVICE_URL=https://service.invalid/api
SERVICE_KEY=${SERVICE_KEY}

$ git -C yard grep -n LABKEYID0001EXAMPLE $(git -C yard rev-list --all) | head -8
192234368ed3b30df4893ef1910debeff8398350:docs/setup.md:3:export SERVICE_KEY=LABKEYID0001EXAMPLE
35057c0d574375cafac639b2b0b53ce16fb5308f:config/service.env:2:SERVICE_KEY=LABKEYID0001EXAMPLE
35057c0d574375cafac639b2b0b53ce16fb5308f:docs/setup.md:3:export SERVICE_KEY=LABKEYID0001EXAMPLE
4173dd0ca32146487261b044197d5480c9394457:config/service.env:2:SERVICE_KEY=LABKEYID0001EXAMPLE
4173dd0ca32146487261b044197d5480c9394457:docs/setup.md:3:export SERVICE_KEY=LABKEYID0001EXAMPLE
26f8b20bcdb60271a2f16bacdb9a55c0eb7e7f26:config/service.env:2:SERVICE_KEY=LABKEYID0001EXAMPLE

$ git -C yard log --all --oneline -S LABKEYID0001EXAMPLE
2fd5959 stop printing the key in the notes
1922343 read the key from the environment
4173dd0 a setup note
26f8b20 wire up the service

$ git -C yard log --all --format="%h %s" | grep LABKEYID
35057c0 rotate to LABKEYID0001EXAMPLE everywhere

$ git -C srv.git log --oneline main | head -3
2fd5959 stop printing the key in the notes
1922343 read the key from the environment
35057c0 rotate to LABKEYID0001EXAMPLE everywhere

$ git clone -q srv.git old; git -C old log --oneline -1
2fd5959 stop printing the key in the notes
```

Seven commits, and a credential — a lab key, `LABKEYID0001EXAMPLE` — that somebody pasted into a config file and a setup note. The tip is clean: `config/service.env` reads the key from the environment now, and `docs/setup.md` no longer prints it. Everybody involved believes this is dealt with.

It is not. `git grep` over every commit — the revisions come from `git rev-list --all`, so this searches the content of the whole history rather than the working tree — finds the key six times across two paths. `git log -S` finds the four commits where the number of occurrences changed: the two that introduced it and the two that took it out. And `git log --format` finds something `grep` over files would never see: a **commit message** that contains the key, because the commit that was supposed to announce a rotation quoted the thing it was rotating.

The server has the same history, and `old` is a clone taken from it before any of this came up — it stands here for the copy a colleague already has on their laptop. Every one of those copies is a place the key lives.

Before any rewriting: **rotate the credential**. The manual says this in the plainest language it uses anywhere, and the reason is not procedural. A rewrite removes the key from the repository; it does not remove it from the laptops, the clones, the CI logs, the pull-request pages or the backup from last night. Only revoking the credential makes it useless, and once it is revoked the history rewrite is tidying rather than firefighting. [[configuration-and-credentials]] is where the credential should have been in the first place.

## The replacement rules

```console runnable
$ printf "literal:LABKEYID0001EXAMPLE==>LABKEY-REMOVED\nregex:LABKEYID[0-9]{4}[A-Z]+\n" > expressions.txt; cat expressions.txt
literal:LABKEYID0001EXAMPLE==>LABKEY-REMOVED
regex:LABKEYID[0-9]{4}[A-Z]+

$ MANWIDTH=78 git help filter-repo 2>/dev/null | col -bx | sed -n "/^       --replace-text <expressions_file>/,+6p"
       --replace-text <expressions_file>
           A file with expressions that, if found, will be replaced. By
           default, each expression is treated as literal text, but regex:
           and glob: prefixes are supported. You can end the line with ==>
           and some replacement text to choose a replacement choice other
           than the default of ***REMOVED***.
```

`--replace-text` reads a file of expressions. Each line is literal text by default, `regex:` and `glob:` prefixes change the matching, and `==>` on the end of a line chooses the replacement instead of the default `***REMOVED***`.

The file here has both forms: the exact key with an explicit replacement, and a regular expression that would catch any key in the same shape — the ones that were rotated last year, the ones in a branch nobody has looked at. A removal is cheap to widen and expensive to repeat, so write the pattern, not just the string you found.

Two cautions about the replacement text. It appears in the rewritten files, so choose something that cannot be mistaken for a working value and that greps cleanly — `LABKEY-REMOVED` does both. And the length changes, so any file with a checksum in it, or a test that asserts on an exact byte count, will need a second look after the rewrite.

## The rewrite, and the half that is easy to miss

```console runnable
$ git clone -q srv.git work; git -C work filter-repo --replace-text ../expressions.txt; print "status $?"
NOTICE: Removing 'origin' remote; see 'Why is my origin removed?'
        in the manual if you want to push back there.
        (was /home/learner/lab/migration-and-history-repair/leak/srv.git)
Parsed 7 commitsHEAD is now at 2d4b0b7 stop printing the key in the notes

New history written in 0.01 seconds; now repacking/cleaning...
Repacking your repo and cleaning out old unneeded objects
Completely finished after 0.03 seconds.
status 0

$ git -C work grep -n LABKEY $(git -C work rev-list --all) | head -6
82828ae69bf6bed23b793afda28af2d87e2e5add:docs/setup.md:3:export SERVICE_KEY=LABKEY-REMOVED
d5cc148d6a2ac265ebc7978749fe48ca30cb9b7e:config/service.env:2:SERVICE_KEY=LABKEY-REMOVED
d5cc148d6a2ac265ebc7978749fe48ca30cb9b7e:docs/setup.md:3:export SERVICE_KEY=LABKEY-REMOVED
eba1525a1521023f04ea04960959ca5099536d20:config/service.env:2:SERVICE_KEY=LABKEY-REMOVED
eba1525a1521023f04ea04960959ca5099536d20:docs/setup.md:3:export SERVICE_KEY=LABKEY-REMOVED
c756b24cbfce8041a955024c8bda2847c926dae1:config/service.env:2:SERVICE_KEY=LABKEY-REMOVED

$ git -C work log --all --format="%h %s"
2d4b0b7 stop printing the key in the notes
82828ae read the key from the environment
d5cc148 rotate to LABKEYID0001EXAMPLE everywhere
eba1525 a setup note
c756b24 wire up the service
8354d1e the service settings
b997019 a readme

$ cat work/.git/filter-repo/already_ran; print
This file exists to allow you to filter again without --force,
and to specify that metadata files should be updated instead
of rewritten

$ git -C work filter-repo --replace-message ../expressions.txt; print "status $?"
Parsed 7 commitsHEAD is now at 09cb0b9 stop printing the key in the notes

New history written in 0.00 seconds; now repacking/cleaning...
Repacking your repo and cleaning out old unneeded objects
Completely finished after 0.01 seconds.
status 0

$ git -C work log --all --format="%h %s"
09cb0b9 stop printing the key in the notes
5d7284e read the key from the environment
ec8ac1d rotate to LABKEY-REMOVED everywhere
eba1525 a setup note
c756b24 wire up the service
8354d1e the service settings
b997019 a readme
```

A fresh clone from the server, one option, and the blobs are clean: every version of `config/service.env` and `docs/setup.md` in the history now says `LABKEY-REMOVED`.

Then look at the subjects. `d5cc148 rotate to LABKEYID0001EXAMPLE everywhere` — still there, in full. `--replace-text` edits file content, and a commit message is not file content; it is part of the commit object. A verification pass that only greps files would have passed this repository as clean.

The fix is `--replace-message`, which takes a file in the same format. Running it is a second rewrite of the same repository, and filter-repo allows it without `--force`: the `already_ran` file explains itself when you read it, and says that a second run updates the metadata files rather than rewriting them. After the second run every message is clean too, and the tip is `09cb0b9`.

Two passes work. One pass is better, and the next block does it that way.

## Doing it as a sensitive-data removal

```console runnable
$ git clone -q srv.git right; git -C right filter-repo --replace-text ../expressions.txt --replace-message ../expressions.txt --sensitive-data-removal; print "status $?"
NOTICE: Fetching all refs from origin to make sure we rewrite
        all history that may reference the sensitive data, via
      git fetch -q --prune --update-head-ok --refmap "" origin +refs/*:refs/*
Parsed 7 commitsHEAD is now at 09cb0b9 stop printing the key in the notes

New history written in 0.01 seconds; now repacking/cleaning...
You rewrote 5 (of 7) commits.

NOTE: First Changed Commit(s) is/are:
  26f8b20bcdb60271a2f16bacdb9a55c0eb7e7f26
NOTE: LFS object orphaning not checked (LFS not in use)

Repacking your repo and cleaning out old unneeded objects
Completely finished after 0.02 seconds.

NEXT STEPS FOR YOUR SENSITIVE DATA REMOVAL:
  * If you are doing your rewrite in multiple steps, ignore these next steps
    until you have completed all your invocations of git-filter-repo.
  * See the "Sensitive Data Removal" subsection of the "DISCUSSION" section
    of the manual for more details about any of the steps below.
  * Inspect this repository and verify that the sensitive data is indeed
    completely removed from all commits.
  * Force push the rewritten history to the server:
      git push --force --mirror origin
  * Contact the server admins for additional steps they need to take; the
    First Changed Commit(s) may come in handy here.
  * Have other colleagues with a clone either discard their clone and reclone
    OR follow the detailed steps in the manual to repeatedly rebase and
    purge the sensitive data from their copy.  Again, the First Changed
    Commit(s) may come in handy.
  * See the "Prevent repeats and avoid future sensitive data spills" section
    of the manual.

status 0

$ cat right/.git/filter-repo/first-changed-commits
26f8b20bcdb60271a2f16bacdb9a55c0eb7e7f26 c756b24cbfce8041a955024c8bda2847c926dae1

$ git -C right rev-parse main; git -C work rev-parse main
09cb0b9001c174855018427ad4dd830ca7e78feb
09cb0b9001c174855018427ad4dd830ca7e78feb

$ ls right/.git/filter-repo
already_ran
changed-refs
commit-map
first-changed-commits
ref-map
sensitive_data_removal
suboptimal-issues
```

`--sensitive-data-removal` — `--sdr` for short — is not a different filter. It is a declaration that changes what filter-repo does around the filtering, and this run gives all three options at once: replace in content, replace in messages, and treat the whole thing as a secret removal.

The first thing it does is fetch every ref from the origin, with the exact command printed, because a secret can be sitting in a ref that an ordinary clone never brings down — a stale pull-request ref, a branch nobody has touched. Then it reports **how much** it rewrote, five commits of seven, and the first changed commit, `26f8b20`, which is also written to `first-changed-commits` with its replacement beside it. That pair is what the server administrator needs in order to find and expire the old objects, and what colleagues need in order to know how much of their work predates the rewrite.

And then it prints the procedure: verify the data is gone, force-push with `--mirror`, contact the server admins, have everyone else re-clone or rebase, and read the section on preventing repeats. That printed list is the record the incident wants — paste it into the ticket.

Note what it did **not** do: it kept the `origin` remote, where the earlier run removed it. That is consistent. An ordinary rewrite ends in a repository you probably should not push; a declared sensitive-data removal ends in a repository you certainly must push, as the instructions say.

Both routes arrived at the same commit. `work`, rewritten in two passes, and `right`, rewritten in one, are both at `09cb0b9` — the content and the messages are identical, so the objects are identical. The order of the passes did not matter; what mattered was that both kinds of replacement happened before anybody published.

## Proving it is gone

```console runnable
$ git -C right grep -n LABKEYID0001EXAMPLE $(git -C right rev-list --all); print "status $?"
status 1

$ git -C right log --all --oneline -S LABKEYID0001EXAMPLE | wc -l
0

$ git -C right cat-file --batch-all-objects --batch --buffer | grep -a LABKEYID0001EXAMPLE | wc -l
0

$ git -C right rev-list --count --all
7

$ git -C right log --all --format="%h %s"
09cb0b9 stop printing the key in the notes
5d7284e read the key from the environment
ec8ac1d rotate to LABKEY-REMOVED everywhere
eba1525 a setup note
c756b24 wire up the service
8354d1e the service settings
b997019 a readme

$ git -C right show main~4:config/service.env
SERVICE_URL=https://service.invalid/api
SERVICE_KEY=LABKEY-REMOVED

$ git -C right show main:docs/setup.md
# setup

set SERVICE_KEY in the environment before running the yard.
```

Three checks, in increasing order of thoroughness, and a repository is not clean until all three are.

`git grep` over `$(git rev-list --all)` searches the content of every commit reachable from every ref. It prints nothing and exits 1 — in `grep`'s dialect, "no match", which is the answer you want. The pickaxe, `git log -S`, counts zero commits where the number of occurrences of the string changed, which catches a string that was added and removed inside the range rather than at a tip.

The third is the one that matters most and gets used least. `git cat-file --batch-all-objects --batch` walks **every object in the store**, not just the ones something points at: the rewritten history, the leftovers, anything a half-finished operation left behind. Zero matches there is the statement you can actually make to a security team. Note that it is a content scan of everything, including commit objects, so it covers messages as well.

The history itself is intact: seven commits, the same seven subjects, and the early version of `config/service.env` still shows the shape of what was there with the value replaced. A secret removal is supposed to leave the history readable; it is not a deletion of the past, it is a redaction.

## Republishing

```console runnable
$ git -C right remote -v; git -C work remote -v; print "work remotes: $(git -C work remote | wc -l)"
origin	/home/learner/lab/migration-and-history-repair/leak/srv.git (fetch)
origin	/home/learner/lab/migration-and-history-repair/leak/srv.git (push)
work remotes: 0

$ git -C right push origin main 2>&1 | sed -n "1,3p"; print "status ${pipestatus[1]}"
To /home/learner/lab/migration-and-history-repair/leak/srv.git
 ! [rejected]        main -> main (fetch first)
error: failed to push some refs to '/home/learner/lab/migration-and-history-repair/leak/srv.git'
status 1

$ git -C right push --force --mirror origin 2>&1 | tail -3; print "status ${pipestatus[1]}"
To /home/learner/lab/migration-and-history-repair/leak/srv.git
 + 2fd5959...09cb0b9 main -> main (forced update)
status 0

$ git -C srv.git log --oneline main | head -3
09cb0b9 stop printing the key in the notes
5d7284e read the key from the environment
ec8ac1d rotate to LABKEY-REMOVED everywhere

$ git -C srv.git cat-file --batch-all-objects --batch --buffer | grep -a LABKEYID0001EXAMPLE | wc -l
3

$ git -C srv.git reflog expire --expire=now --all; git -C srv.git gc -q --prune=now; print "status $?"
status 0

$ git -C srv.git cat-file --batch-all-objects --batch --buffer | grep -a LABKEYID0001EXAMPLE | wc -l
0

$ git -C srv.git rev-list --count --all
7
```

`right` still has `origin`, because of `--sdr`. `work` has none, because an ordinary rewrite removes it.

The first push is rejected: the remote contains work that is not in this history, which is exactly true and is the protection working as designed. Nothing about a rewrite is a fast-forward.

The forced mirror push is what the instructions asked for. `--mirror` sends every ref rather than the one you named, which is the point in a secret removal: a branch you forgot is a branch that still has the key. The server moves from `2fd5959` to `09cb0b9` as a forced update.

Now the part people miss. Scan every object on the server and the key is still there, three times. The old commits are unreachable — nothing points at them any more — but unreachable is not gone, and until the server expires its reflogs and prunes, anyone who knows an old object id can fetch it. Two commands later the scan is clean and the server has exactly the seven commits of the new history.

On a hosting service you cannot run those two commands. That is what the instruction "contact the server admins" is for: the old objects stay until the host prunes them, forks may hold their own copies, and pull-request refs often keep commits alive that no branch references. Ask, in writing, and keep the first-changed commit id in the message. [[maintenance-and-integrity]] covers what pruning actually removes.

## The clone that still has it

```console runnable
$ git -C old log --oneline -1 main; git -C old cat-file --batch-all-objects --batch --buffer | grep -a LABKEYID0001EXAMPLE | wc -l
2fd5959 stop printing the key in the notes
3

$ git -C old fetch -q --prune origin; git -C old log --oneline -1 origin/main
09cb0b9 stop printing the key in the notes

$ git -C old cat-file --batch-all-objects --batch --buffer | grep -a LABKEYID0001EXAMPLE | wc -l
3

$ git -C old reset -q --hard origin/main; git -C old reflog expire --expire=now --all; git -C old gc -q --prune=now; print "status $?"
status 0

$ git -C old cat-file --batch-all-objects --batch --buffer | grep -a LABKEYID0001EXAMPLE | wc -l
0

$ git -C old log --oneline -1 main
09cb0b9 stop printing the key in the notes
```

`old` was cloned before the rewrite. It has the key three times, and it does not care that the server has been rewritten.

Fetching with `--prune` brings the new history down and updates `origin/main` — and the scan still finds the key three times, because fetching adds objects, it does not remove them. The old commits are still referenced by the local `main`, by `ORIG_HEAD`, and by the reflog.

The cleanup is the same three ideas as on the server, in the right order: move the local branch onto the fetched history, expire every reflog, and garbage-collect with `--prune=now`. Then the scan is clean and `main` is the published commit.

That is the long way, and it works. The short way is to delete the directory and clone again, which is what the printed instructions suggest first and what most people should do. The long way matters when the clone has local work worth keeping — and that case needs care, because a rebase of that work onto the new history can carry the secret back in with it.

The thing nobody should do is push from a stale clone. A force push from `old` before this cleanup would have restored the entire old history to the server, key included, and the person doing it would have had no idea. That is why the manual says to tell everybody to stop working while the cleanup happens, and why the announcement matters as much as the commands.

## What the manual says

```console runnable
$ MANWIDTH=78 git help filter-repo 2>/dev/null | col -bx | sed -n "/^       --replace-message <expressions_file>/,+4p"
       --replace-message <expressions_file>
           A file with expressions that, if found in commit or tag messages,
           will be replaced. This file uses the same syntax as
           --replace-text.


$ MANWIDTH=78 git help filter-repo 2>/dev/null | col -bx | sed -n "/^       Note that if the sensitive data under consideration/,+12p"
       Note that if the sensitive data under consideration is a
       token/password/credential/secret (as is often the case), then it is
       important that you revoke and rotate that credential first. Once the
       credential is revoked or rotated, it can no longer be used for access.
       Revoking/rotating may resolve your problem without resorting to the
       heavy-handed action of rewriting and purging history.

       For sensitive data removal history rewrites, there are three
       high-level steps:

       o   Rewrite the repository locally, using git-filter-repo

       o   Make sure other copies are cleaned up, including:

$ MANWIDTH=78 git help filter-repo 2>/dev/null | col -bx | sed -n "/^       For sensitive data removal history rewrites, there are three/,+15p"
       For sensitive data removal history rewrites, there are three
       high-level steps:

       o   Rewrite the repository locally, using git-filter-repo

       o   Make sure other copies are cleaned up, including:

           o   the server you cloned from

           o   other clones that exist, such as ones your colleagues made

       o   Prevent repeats and avoid future sensitive data spills

       Each will be discussed in greater detail below.

       One important thing to note, though, is that others working on the

$ MANWIDTH=78 git help filter-repo 2>/dev/null | col -bx | sed -n "/^       One important thing to note, though, is that others working/,+5p"
       One important thing to note, though, is that others working on the
       same repository should be instructed to stop while you do the cleanup;
       if they continue development during your cleanup, you'll likely be
       forced to either discard their changes or start over on your cleanup.

       Rewrite the repository locally, using git-filter-repo

$ MANWIDTH=78 git help gc 2>/dev/null | col -bx | sed -n "/^       --prune=<date>/,+6p"
       --prune=<date>
           Prune loose objects older than date (default is 2 weeks ago,
           overridable by the config variable gc.pruneExpire). --prune=now
           prunes loose objects regardless of their age and increases the
           risk of corruption if another process is writing to the repository
           concurrently; see "NOTES" below. --prune is on by default.
```

`--replace-message` is one sentence: the same syntax as `--replace-text`, applied to commit and tag messages. Two options, one file.

Then the paragraph this whole lesson is organised around. If the sensitive data is a token, a password, a credential or a secret, revoke and rotate it **first** — and the sentence after it is the one worth repeating to whoever is panicking: rotating may resolve the problem without the heavy-handed action of rewriting and purging history. A rewrite is not containment. It stops the next person from reading the key out of the repository; it does nothing about the copies that already exist.

The three high-level steps are the shape of the work: rewrite locally, make sure other copies are cleaned up — the server you cloned from, and the clones your colleagues made — and prevent repeats. That third step is a different kind of work from the first two, and it is the one that actually pays: a pre-commit check that rejects the shape of your credentials, as [[hooks-and-policy]] sets up, and a settings file that is read from the environment rather than committed.

Then the warning about coordination: others working on the same repository should be told to stop while you do the cleanup, or you will be choosing between discarding their work and starting over.

And `git gc --prune=now`, the command that finally removes the old objects: it prunes loose objects regardless of age, and the manual notes the risk — it is unsafe if another process is writing at the same time, which is one more reason the cleanup happens while everybody has stopped.

The procedure, in the order it has to happen: rotate the credential; tell everyone to stop pushing; rewrite in a fresh clone with both replacement filters and `--sdr`; verify with all three scans; force-push with `--mirror`; send the first-changed commit to the server administrators and ask them to expire and prune; tell everybody to re-clone; and add the check that would have caught it. Only the middle of that list is a Git problem.

The next lesson is the opposite of this one: `git replace`, which changes what a history looks like without rewriting anything at all — an overlay you can take off again.

```task
id: srp-remove-it-everywhere
title: Remove the key from content and from messages
goal: |
  `~/lab/migration-and-history-repair/purge` holds `yard`, a project in which the lab credential `LABKEYID0001EXAMPLE` was committed, and `srv.git`, the server it was published to.

  Write an expressions file called `expressions.txt` in the lab directory that replaces that key with `LABKEY-REMOVED`, clone `srv.git` into `work`, and rewrite the clone so that the key is gone from file content **and** from commit messages.

  Then write three files in the lab directory:

  - `tip.txt`: the full object id of `main` afterwards;
  - `subject.txt`: the subject of the commit that used to carry the key in its message;
  - `objects.txt`: how many objects in the whole object store still contain the key.

  Leave `work` in place for the last check.
hints:
  - 'An expressions line is literal text by default, and `==>` at the end of the line chooses the replacement.'
  - '`--replace-text` rewrites file content and `--replace-message` rewrites commit and tag messages; both read the same format, so one file can serve both.'
  - 'filter-repo wants a fresh clone, and a path given to it is read from the repository it runs in, so a file in the lab directory needs a path that climbs out.'
  - 'Scan every object, reachable or not, with `git cat-file --batch-all-objects --batch --buffer`, and count the matching lines with `grep -a` and `wc -l` rather than asking `grep` for a count.'
checks:
  - name: Nothing in the store carries the key any more
    run: "cd /home/learner/lab/migration-and-history-repair/purge && cat objects.txt"
    expect: "0"
  - name: The message was redacted rather than deleted
    run: "cd /home/learner/lab/migration-and-history-repair/purge && cat subject.txt"
    expect: "rotate to LABKEY-REMOVED everywhere"
  - name: And the rewrite landed on the expected commit
    run: "cd /home/learner/lab/migration-and-history-repair/purge && cat tip.txt"
    expect: "09cb0b9001c174855018427ad4dd830ca7e78feb"
  - name: The history is still all seven commits
    run: "cd /home/learner/lab/migration-and-history-repair/purge/work && git rev-list --count --all"
    expect: "7"
setup: |
  LEAK_DIR=/home/learner/lab/migration-and-history-repair/purge
  @include shared/leak-start.sh
solution: |
  cd ~/lab/migration-and-history-repair/purge
  printf 'literal:LABKEYID0001EXAMPLE==>LABKEY-REMOVED\n' > expressions.txt
  git clone -q srv.git work
  git -C work filter-repo --replace-text ../expressions.txt --replace-message ../expressions.txt
  git -C work rev-parse main > tip.txt
  git -C work log --all --format='%s' | grep rotate > subject.txt
  git -C work cat-file --batch-all-objects --batch --buffer | grep -a LABKEYID0001EXAMPLE | wc -l > objects.txt
```

```task
id: srp-the-check-that-catches-it
title: Rewrite only the content, then catch what is left
goal: |
  `~/lab/migration-and-history-repair/prove` holds the same project and server. This time do the rewrite badly on purpose, so that you can see which verification step catches it.

  Write `expressions.txt` replacing the key with `LABKEY-REMOVED`, clone `srv.git` into `half`, and rewrite that clone with the content filter **only**. Then run three verifications over `half` and write what each one says:

  - `grep.txt`: the exit status of a `git grep` for the key across every commit;
  - `pickaxe.txt`: the number of commits `git log -S` reports for the key;
  - `objects.txt`: the number of objects in the whole store that still contain it.

  Finally write `where.txt`: the subject of the commit that still carries it.
hints:
  - 'A search over the whole history is `git grep <pattern> $(git rev-list --all)`; record `$?` on the line straight after it.'
  - 'An exit status of 1 from `grep` means it found nothing, which is the answer you want from that check.'
  - 'The pickaxe is `git log --all -S <string>`; count its lines rather than reading them.'
  - 'Commit messages are part of the commit objects, so the all-objects scan sees them even though `git grep` does not.'
checks:
  - name: The content search finds nothing
    run: "cd /home/learner/lab/migration-and-history-repair/prove && cat grep.txt"
    expect: "1"
  - name: And neither does the pickaxe
    run: "cd /home/learner/lab/migration-and-history-repair/prove && cat pickaxe.txt"
    expect: "0"
  - name: But one object still carries it
    run: "cd /home/learner/lab/migration-and-history-repair/prove && cat objects.txt"
    expect: "1"
  - name: And it is the commit that announced the rotation
    run: "cd /home/learner/lab/migration-and-history-repair/prove && cat where.txt"
    expect: "rotate to LABKEYID0001EXAMPLE everywhere"
setup: |
  LEAK_DIR=/home/learner/lab/migration-and-history-repair/prove
  @include shared/leak-start.sh
solution: |
  cd ~/lab/migration-and-history-repair/prove
  printf 'literal:LABKEYID0001EXAMPLE==>LABKEY-REMOVED\n' > expressions.txt
  git clone -q srv.git half
  git -C half filter-repo --replace-text ../expressions.txt
  git -C half grep -n LABKEYID0001EXAMPLE $(git -C half rev-list --all) > /dev/null
  printf '%s\n' "$?" > grep.txt
  git -C half log --all --oneline -S LABKEYID0001EXAMPLE | wc -l > pickaxe.txt
  git -C half cat-file --batch-all-objects --batch --buffer | grep -a LABKEYID0001EXAMPLE | wc -l > objects.txt
  git -C half log --all --format='%s' | grep LABKEYID > where.txt
```

```task
id: srp-republish-and-prune
title: Republish it, then finish the job on the server
goal: |
  `~/lab/migration-and-history-repair/send` holds the same project and server.

  Clone `srv.git` into `work`, rewrite the clone with both replacement filters and the option that declares this a sensitive-data removal, and republish it to the server the way the tool's own instructions say to. Then clean the server so that the old objects are really gone.

  Write four files in the lab directory:

  - `first.txt`: the object id of the first changed commit, as filter-repo recorded it, and nothing else;
  - `before.txt`: how many objects on the server still contain the key immediately after the push;
  - `after.txt`: how many contain it once the server has expired its reflogs and collected its garbage;
  - `commits.txt`: the number of commits the server has at the end.

  Use `expressions.txt` in the lab directory for both filters, replacing the key with `LABKEY-REMOVED`.
hints:
  - 'The declaration is `--sensitive-data-removal`, and it keeps the `origin` remote so that you can push back.'
  - 'filter-repo writes `first-changed-commits` under `.git/filter-repo`; the old id is the first field on its line.'
  - 'The push the instructions print is a forced mirror push, which sends every ref rather than the one you name.'
  - 'A server finishes the job the same way a clone does: expire every reflog, then collect garbage with the option that ignores the age of loose objects.'
checks:
  - name: The first changed commit was recorded
    run: "cd /home/learner/lab/migration-and-history-repair/send && cat first.txt"
    expect: "26f8b20bcdb60271a2f16bacdb9a55c0eb7e7f26"
  - name: The push alone left the old objects behind
    run: "cd /home/learner/lab/migration-and-history-repair/send && cat before.txt"
    expect: "3"
  - name: Expiring and collecting removed them
    run: "cd /home/learner/lab/migration-and-history-repair/send && cat after.txt commits.txt | xargs"
    expect: "0 7"
  - name: And the server is on the rewritten history
    run: "cd /home/learner/lab/migration-and-history-repair/send/srv.git && git rev-parse main"
    expect: "09cb0b9001c174855018427ad4dd830ca7e78feb"
setup: |
  LEAK_DIR=/home/learner/lab/migration-and-history-repair/send
  @include shared/leak-start.sh
solution: |
  cd ~/lab/migration-and-history-repair/send
  printf 'literal:LABKEYID0001EXAMPLE==>LABKEY-REMOVED\n' > expressions.txt
  git clone -q srv.git work
  git -C work filter-repo --replace-text ../expressions.txt --replace-message ../expressions.txt --sensitive-data-removal
  awk '{print $1}' work/.git/filter-repo/first-changed-commits > first.txt
  git -C work push -q --force --mirror origin
  git -C srv.git cat-file --batch-all-objects --batch --buffer | grep -a LABKEYID0001EXAMPLE | wc -l > before.txt
  git -C srv.git reflog expire --expire=now --all
  git -C srv.git gc -q --prune=now
  git -C srv.git cat-file --batch-all-objects --batch --buffer | grep -a LABKEYID0001EXAMPLE | wc -l > after.txt
  git -C srv.git rev-list --count --all > commits.txt
```

```task
id: srp-clean-the-other-clone
title: Clean the clone somebody else already had
goal: |
  `~/lab/migration-and-history-repair/others` holds the same project and server.

  First make the problem: clone `srv.git` into `old`, the copy a colleague took before any of this came up. Then clone `srv.git` into `work`, rewrite it with both replacement filters, and force-push the result to the server with a mirror push.

  Now clean `old` **without deleting it**, and write three files in the lab directory as you go:

  - `fetched.txt`: how many objects in `old` contain the key after fetching the rewritten history with `--prune`;
  - `cleaned.txt`: how many contain it after the cleanup;
  - `tip.txt`: the full object id of `main` in `old` at the end.

  Leave `old` in place for the last check.
hints:
  - 'Fetching adds objects and never removes them, so expect the first count to tell you that fetching alone is not a cleanup.'
  - 'The local branch, `ORIG_HEAD` and the reflog all still reference the old commits; move the branch first with a hard reset onto the fetched history.'
  - 'Then expire every reflog and collect garbage with the option that ignores the age of loose objects.'
  - 'A rewritten clone keeps no remote, so push from it by naming the server path, or add the remote back first.'
checks:
  - name: Fetching the new history did not remove the old objects
    run: "cd /home/learner/lab/migration-and-history-repair/others && cat fetched.txt"
    expect: "3"
  - name: The cleanup did
    run: "cd /home/learner/lab/migration-and-history-repair/others && cat cleaned.txt"
    expect: "0"
  - name: And the old clone is on the published commit
    run: "cd /home/learner/lab/migration-and-history-repair/others && cat tip.txt"
    expect: "09cb0b9001c174855018427ad4dd830ca7e78feb"
  - name: With its branch and its tracking ref agreeing
    run: "cd /home/learner/lab/migration-and-history-repair/others/old && git rev-parse main origin/main | sort -u | wc -l"
    expect: "1"
setup: |
  LEAK_DIR=/home/learner/lab/migration-and-history-repair/others
  @include shared/leak-start.sh
solution: |
  cd ~/lab/migration-and-history-repair/others
  git clone -q srv.git old
  printf 'literal:LABKEYID0001EXAMPLE==>LABKEY-REMOVED\n' > expressions.txt
  git clone -q srv.git work
  git -C work filter-repo --replace-text ../expressions.txt --replace-message ../expressions.txt
  git -C work push -q --force --mirror "$PWD/srv.git"
  git -C old fetch -q --prune origin
  git -C old cat-file --batch-all-objects --batch --buffer | grep -a LABKEYID0001EXAMPLE | wc -l > fetched.txt
  git -C old reset -q --hard origin/main
  git -C old reflog expire --expire=now --all
  git -C old gc -q --prune=now
  git -C old cat-file --batch-all-objects --batch --buffer | grep -a LABKEYID0001EXAMPLE | wc -l > cleaned.txt
  git -C old rev-parse main > tip.txt
```

```quiz
id: srp-rotate-before-rewriting
question: "A credential has been committed and pushed. The manual's first instruction is to revoke and rotate it before rewriting anything. Why is that the first step rather than the last?"
options:
  - id: a
    text: "A rewrite only removes the credential from this repository; every clone, backup, log and cached page still has it, and revoking is the only action that makes the value useless"
    correct: true
  - id: b
    text: "filter-repo refuses to rewrite a repository while the credential it is removing is still valid"
  - id: c
    text: "Rotating changes the length of the string, which is what lets the replacement filter find every occurrence"
  - id: d
    text: "The rewrite cannot be force-pushed until the server has been told the old credential is dead"
explanation: |
  The manual puts it plainly: if the sensitive data is a token, password, credential or secret, it is important to revoke and rotate it first, because once it is revoked it can no longer be used for access — and rotating may resolve the problem without the heavy-handed action of rewriting and purging history. A rewrite is tidying, not containment. By the time you notice, the value has been in everybody's clone, in the CI logs and probably in a backup, and no amount of filtering reaches those. Rotate first; then decide at leisure whether the history rewrite is worth what it costs everyone.
```

```quiz
id: srp-content-is-not-everything
question: "After `git filter-repo --replace-text`, `git grep` over every commit finds nothing and the pickaxe reports zero commits — but a scan of every object still finds the key once. Where is it?"
options:
  - id: a
    text: "In a commit message: `--replace-text` rewrites file content, and a message is part of the commit object, which neither `git grep` nor the pickaxe looks at"
    correct: true
  - id: b
    text: "In an unreachable blob left over from before the rewrite, which the next garbage collection will remove"
  - id: c
    text: "In the reflog, which records the old branch tip's content alongside its id"
  - id: d
    text: "In `.git/filter-repo/commit-map`, which keeps a copy of everything that was replaced"
explanation: |
  `git grep` searches trees, so it only ever sees file content; the pickaxe counts commits where the number of occurrences of a string in the *diff* changed, so it is equally blind to messages. The key was in the subject of the commit that announced the rotation, and `--replace-message` — same file, same syntax — is what removes it. This is why the verification pass ends with `git cat-file --batch-all-objects --batch`: it reads every object in the store, commits and tags included, and is the only one of the three checks that would have caught this.
```

```quiz
id: srp-the-server-after-the-push
question: "You force-pushed the rewritten history with `--mirror`, the server's `main` is the new commit, and a scan of the server's objects still finds the key three times. What is the state, and what finishes the job?"
options:
  - id: a
    text: "The old objects are unreachable but not deleted, and anyone who knows an id can still fetch them; the server has to expire its reflogs and run a garbage collection that prunes regardless of age"
    correct: true
  - id: b
    text: "The push did not take; repeat it with `--force --mirror` until the scan comes back empty"
  - id: c
    text: "The three matches are in the server's reflog text rather than in objects, and will age out on their own in thirty days"
  - id: d
    text: "The scan is reporting the new objects, which still contain the replacement text and match the same pattern"
explanation: |
  Pushing moves refs. It does not delete anything, and an object that nothing points at is still an object that `git cat-file` will hand over by id. Two commits with the key in a blob and one with it in a message stay in the store until `git reflog expire --expire=now --all` releases the last references to them and `git gc --prune=now` removes them regardless of age. On a hosting service you cannot run either command, which is exactly why filter-repo's printed instructions say to contact the server admins and give them the first changed commit — and why forks and pull-request refs on such a service need asking about too.
```

```quiz
id: srp-fetching-is-not-cleaning
question: "A colleague has a clone made before the rewrite. They run `git fetch --prune`, see `origin/main` move to the new commit, and report that they are clean. Are they?"
options:
  - id: a
    text: "No: fetching adds objects and removes none, and their local `main`, `ORIG_HEAD` and reflog still reference the old commits; they need a hard reset onto the fetched history, a reflog expiry and a pruning collection — or a fresh clone"
    correct: true
  - id: b
    text: "Yes: `--prune` deletes any object the server no longer has, which is what the option is for"
  - id: c
    text: "Yes, as soon as they also run `git pull`, which replaces the local history with the remote one"
  - id: d
    text: "No, and nothing can be done locally; the directory has to be deleted, because a clone cannot drop objects it already has"
explanation: |
  `--prune` removes remote-tracking refs for branches the server has deleted. It does not touch objects, and the old history is still anchored by the local branch, by `ORIG_HEAD` and by every reflog entry. The cleanup is the same three moves as on the server — `git reset --hard origin/main`, `git reflog expire --expire=now --all`, `git gc --prune=now` — and the simpler advice, which filter-repo's instructions give first, is to discard the clone and clone again. Either way it has to be done deliberately, and before anyone pushes from that clone: a force push from a stale copy puts the whole old history, key included, straight back on the server.
```
