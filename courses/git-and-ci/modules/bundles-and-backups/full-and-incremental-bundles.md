---
id: full-and-incremental-bundles
title: "Full and incremental bundles"
summary: "A bundle is a repository in a single file: a pack with a header listing what it contains and what it expects you to have already. This lesson makes a complete bundle and a revision-range one, reads both headers, watches a repository refuse an incremental whose prerequisite it lacks, compares what the selectors put in, and shows the one thing `git bundle verify` does not check."
minutes: 105
objectives:
  - "Create a complete bundle with `git bundle create --all` and read every line `git bundle verify` prints"
  - "Create a revision-range bundle and find its prerequisite commit"
  - "Read a bundle header and recognise the minus sign that marks a prerequisite"
  - "Watch `git bundle verify` refuse an incremental in a repository that lacks the prerequisite"
  - "Compare `--all`, `--branches`, `--tags`, a single ref and `HEAD` by what ends up in the file"
  - "Build a date-limited bundle and explain the prerequisite it acquires"
  - "Show that `git bundle verify` checks the header, not the pack"
  - "Recognise the refusals: an empty bundle, an unknown ref, a misplaced option and a file that is not a bundle"
  - "Write a version 3 bundle and find the capability line version 2 has no room for"
sources:
  - title: "git-bundle(1)"
    url: https://git-scm.com/docs/git-bundle
  - title: "git-bundle(1), verify"
    url: https://git-scm.com/docs/git-bundle#Documentation/git-bundle.txt-verify
  - title: "git-rev-list(1), --since"
    url: https://git-scm.com/docs/git-rev-list#Documentation/git-rev-list.txt---sinceltdategt
resources:
  - title: "gitformat-bundle(5)"
    url: https://git-scm.com/docs/gitformat-bundle
    kind: reference
    note: "The header grammar, including the prerequisite lines this lesson reads by hand."
  - title: "git-clone(1)"
    url: https://git-scm.com/docs/git-clone
    kind: reference
    note: "A bundle is a valid clone source, which is how this lesson proves a truncated one is broken."
---

## Two repositories, three days apart

```console runnable
$ ls
old
yard

$ git -C yard log --oneline --all
9bb9d29 yard: entry 6
7addc8f yard: entry 5
b7fc59c yard: entry 4
685ff0f yard: the rota
d903c96 yard: entry 3
c144726 yard: entry 2
ba1f4ae yard: entry 1

$ git -C yard for-each-ref --format="%(refname)  %(objectname:short)"
refs/heads/main  9bb9d29
refs/heads/topic  685ff0f
refs/tags/v1  650cfb0

$ git -C old log --oneline --all
d903c96 yard: entry 3
c144726 yard: entry 2
ba1f4ae yard: entry 1

$ git -C old count-objects -v | sed -n "1p;3p"
count: 0
in-pack: 10
```

`yard` is the repository as it stands: six entries on `main`, a `topic` branch that left after the third, and an annotated tag on the second. `old` is a copy somebody took home when `main` was only three entries long — three commits, ten objects, one pack, and no knowledge of anything since.

That gap is the whole subject. A bundle can carry everything, in which case anyone can use it, or it can carry only what happened since some point, in which case it is smaller and only some repositories can use it. The second kind is where the interesting failures live, and `old` is the repository that will produce them.

## Everything in one file

```console runnable
$ git -C yard bundle create ../all.bundle --all

$ git -C yard bundle verify ../all.bundle; print "status $?"
../all.bundle is okay
The bundle contains these 4 refs:
9bb9d2935ab5278f900b83e50fa41c5a11c4856f refs/heads/main
685ff0fc7c932020bc49f24b50db34c157370842 refs/heads/topic
650cfb0be741958955f7e9b3a696fb3e4149f1f2 refs/tags/v1
9bb9d2935ab5278f900b83e50fa41c5a11c4856f HEAD
The bundle records a complete history.
The bundle uses this hash algorithm: sha1
status 0

$ git bundle list-heads all.bundle
9bb9d2935ab5278f900b83e50fa41c5a11c4856f refs/heads/main
685ff0fc7c932020bc49f24b50db34c157370842 refs/heads/topic
650cfb0be741958955f7e9b3a696fb3e4149f1f2 refs/tags/v1
9bb9d2935ab5278f900b83e50fa41c5a11c4856f HEAD

$ ls -l all.bundle | awk "{ print \$5 }"
1885
```

`git bundle create <file> --all` writes a pack of every object reachable from every ref, with a header naming the refs. The arguments after the filename are given to `git rev-list`, which is why the command reads like a history query rather than a backup tool: whatever `rev-list` would walk is what you get.

`git bundle verify` prints more than its name suggests. It names the refs — four of them here, because `--all` includes `HEAD` alongside the two branches and the tag — then the two lines that matter for planning: the bundle records a complete history, and the hash algorithm is sha1. A complete history means no prerequisites, which means any repository, including an empty one, can take this file.

`git bundle list-heads` prints the ref list alone. It needs no repository and no prerequisites to be satisfied, which makes it the right command for *what is in this file* when you have only the file. Eighteen hundred-odd bytes for seven commits, three refs and the objects under them — a bundle is a pack with a text header, and it is as small as the pack.

## Only what happened since

```console runnable
$ git -C yard rev-list --count main~2..main
2

$ git -C yard bundle create ../inc.bundle main~2..main

$ git -C yard bundle verify ../inc.bundle; print "status $?"
../inc.bundle is okay
The bundle contains this ref:
9bb9d2935ab5278f900b83e50fa41c5a11c4856f refs/heads/main
The bundle requires this ref:
b7fc59c37f6d209a50d4435290d2b8b374628c19
The bundle uses this hash algorithm: sha1
status 0

$ git bundle list-heads inc.bundle
9bb9d2935ab5278f900b83e50fa41c5a11c4856f refs/heads/main

$ ls -l inc.bundle | awk "{ print \$5 }"
619
```

Two commits of history, and the file is a third of the size. The arguments are an ordinary revision range, so `main~2..main` means *the commits reachable from main that are not reachable from main~2* — exactly what `git rev-list` would list.

Verify says two new things. The bundle contains one ref, `main`, pointing at the tip. And the bundle *requires* one ref: the object name of `main~2`, with no name beside it. That is a **prerequisite** — a commit the bundle does not contain and expects the receiving repository to have. It is the price of the smaller file, and the line to read before you carry one anywhere.

## The header says so

```console runnable
$ sed -n "1,3p" inc.bundle
# v2 git bundle
-b7fc59c37f6d209a50d4435290d2b8b374628c19 yard: entry 4
9bb9d2935ab5278f900b83e50fa41c5a11c4856f refs/heads/main

$ git -C old bundle verify ../inc.bundle; print "status $?"
error: Repository lacks these prerequisite commits:
error: b7fc59c37f6d209a50d4435290d2b8b374628c19
status 1

$ git -C old bundle verify ../all.bundle | tail -2; print "status $?"
../all.bundle is okay
The bundle records a complete history.
The bundle uses this hash algorithm: sha1
status 0

$ git -C old cat-file -t b7fc59c37f6d209a50d4435290d2b8b374628c19; print "status $?"
fatal: git cat-file: could not get object info
status 128
```

The header is plain text, three lines of it here. The first names the format. The second starts with a minus sign, and that is the prerequisite: the object name, then the subject of the commit, so that a person reading the file can tell what is expected without a repository to hand. The third is the ref the bundle carries.

Then the refusal. Run the same verify inside `old` and it fails: the repository lacks these prerequisite commits, the missing object name is listed, and the status is 1. Nothing was unpacked and nothing was damaged — verify is the question you ask *before* trying. The full bundle verifies happily in the same repository, because a complete history needs nothing, and the last command confirms the diagnosis from the other side: `git cat-file` in `old` cannot find that object at all.

That is the rule for incremental bundles, and it is the same rule as a fetch: history must join up. [[hosting-and-transports]] made a complete bundle as a backup; this is what it takes to make a small one and still be sure it will land.

## By date

```console runnable
$ git -C yard bundle create ../week.bundle --since=2026-09-04T12:00:00+00:00 main; print "status $?"
status 0

$ git -C yard bundle verify ../week.bundle | sed -n "3,5p"
../week.bundle is okay
The bundle requires this ref:
b7fc59c37f6d209a50d4435290d2b8b374628c19
The bundle uses this hash algorithm: sha1

$ git -C yard bundle create ../weekall.bundle --since=2026-09-04T12:00:00+00:00 --all; print "status $?"
warning: ref 'refs/heads/topic' is excluded by the rev-list options
status 0

$ git bundle list-heads weekall.bundle
9bb9d2935ab5278f900b83e50fa41c5a11c4856f refs/heads/main
9bb9d2935ab5278f900b83e50fa41c5a11c4856f HEAD
```

`--since` is a `rev-list` option like any other, and it produces a prerequisite of its own: the newest commit *before* the cutoff becomes the boundary, and the bundle requires it. A dated bundle is an incremental bundle with the boundary chosen by the calendar instead of by a revision.

The second command shows the warning worth knowing about. With `--all`, every ref is a starting point, but `topic` has nothing after the cutoff, so there is no commit to carry for it — Git says the ref is excluded by the rev-list options and leaves it out. The bundle then holds `main` and `HEAD` and no `topic`, which is a quiet way to lose a branch from a backup. If a bundle is your backup, read what `list-heads` says is in it rather than what you meant to put in it.

## What the selectors take

```console runnable
$ git -C yard bundle create ../tags.bundle --tags; git bundle list-heads tags.bundle
650cfb0be741958955f7e9b3a696fb3e4149f1f2 refs/tags/v1

$ git -C yard bundle create ../branches.bundle --branches; git bundle list-heads branches.bundle
9bb9d2935ab5278f900b83e50fa41c5a11c4856f refs/heads/main
685ff0fc7c932020bc49f24b50db34c157370842 refs/heads/topic

$ git -C yard bundle create ../one.bundle main; git bundle list-heads one.bundle
9bb9d2935ab5278f900b83e50fa41c5a11c4856f refs/heads/main

$ git -C yard bundle create ../head.bundle HEAD; git bundle list-heads head.bundle
9bb9d2935ab5278f900b83e50fa41c5a11c4856f HEAD
```

Four ways to choose, and the differences bite. `--tags` takes the tags and nothing else — one ref here. `--branches` takes the branches and nothing else: `main` and `topic`, no tag and no `HEAD`. A plain `main` takes that one ref. `HEAD` takes a bundle whose only ref is `HEAD`, which is what `git clone` reads to decide what to check out, and the reason `--all` includes it.

So `--all` is `--branches` plus `--tags` plus `HEAD`, and anything narrower is a decision you are making about what the other end will be able to do. A bundle of `--branches` alone clones, but with no tags; a bundle of `--tags` alone has no branch to check out.

## Options go before the filename

```console runnable
$ git -C yard bundle create --version=3 ../v3.bundle --all; print "status $?"
status 0

$ sed -n "1,4p" v3.bundle
# v3 git bundle
@object-format=sha1
9bb9d2935ab5278f900b83e50fa41c5a11c4856f refs/heads/main
685ff0fc7c932020bc49f24b50db34c157370842 refs/heads/topic

$ git -C yard bundle verify ../v3.bundle | tail -2
../v3.bundle is okay
The bundle records a complete history.
The bundle uses this hash algorithm: sha1

$ git -C yard bundle create ../late.bundle --all --version=3; print "status $?"
error: unrecognized argument: --version=3
status 1

$ git -C yard bundle create -q ../quiet.bundle --all; print "status $?"
status 0

$ git -C yard bundle create --progress ../prog.bundle --all 2>&1 | sed -n "1,4p"
Enumerating objects: 22, done.
Counting objects: 100% (22/22), done.
Delta compression using up to 4 threads
Compressing objects: 100% (14/14), done.
```

Three creation options, and one rule that explains the first error. `--version=3` writes a version 3 header: a capability line, `@object-format=sha1`, between the format line and the refs. Version 2 has no room for capabilities, which is why version 3 exists — a repository hashing with sha256 can only be bundled this way — and here it costs twenty bytes. Verify reports the same complete history and the same algorithm either way.

Then the same option at the end of the line is rejected as an unrecognised argument. That is the rule: everything after the filename is handed to `git rev-list`, so an option that belongs to `git bundle` must come before the file it is making. The error comes from the revision parser, not from `git bundle`, which is why it reads the way it does.

`-q` silences the writing. `--progress` does the opposite, and what it prints is the pack being built — enumerating, counting, compressing — the same phases a push reports from the far end, because it is the same pack-writing code. [[packs-and-performance]] is where those phases are taken apart; here they are a reminder of what a bundle is.

## What each file costs

```console runnable
$ for f in all.bundle v3.bundle branches.bundle head.bundle tags.bundle week.bundle inc.bundle; do printf "%6d  %s\n" "$(wc -c < $f)" "$f"; done
  1885  all.bundle
  1905  v3.bundle
  1656  branches.bundle
  1370  head.bundle
   662  tags.bundle
   619  week.bundle
   619  inc.bundle

$ git -C yard count-objects -v | sed -n "1p"
count: 22
```

Seven files from one repository of twenty-two objects. The complete bundle is the biggest at 1885 bytes and the version 3 one is twenty bytes larger for its capability line. `--branches` saves the tag and `HEAD` and little else. The `HEAD`-only bundle is smaller again, since it carries one line of history and none of `topic`. The tag-only bundle is small because an annotated tag drags in the commit it points at and that commit's trees and blobs, and no more. The incremental and the dated bundle are the same 619 bytes, because they are the same two commits reached two different ways.

A bundle is a pack with a header, so these numbers are the pack's numbers. Where a bundle saves you something it is because fewer objects went in, not because the format is clever.

## What verify does not check

```console runnable
$ head -c 900 all.bundle > half.bundle; ls -l half.bundle | awk "{ print \$5 }"
900

$ git -C yard bundle verify ../half.bundle | tail -3; print "status $?"
../half.bundle is okay
9bb9d2935ab5278f900b83e50fa41c5a11c4856f HEAD
The bundle records a complete history.
The bundle uses this hash algorithm: sha1
status 0

$ git clone -q half.bundle fromhalf; print "status $?"
fatal: early EOF
error: index-pack died
fatal: remote transport reported error
status 128

$ git clone -q all.bundle fromall; print "status $?"
status 0

$ git -C fromall log --oneline -1
9bb9d29 yard: entry 6

$ git -C fromall count-objects -v | sed -n "3p"
in-pack: 22
```

Cut the bundle in half and verify still says it is okay. That is not a bug, it is the contract: `git bundle verify` reads the header and checks the prerequisites against the current repository. The pack is not read, so a file that was truncated mid-transfer, or an incomplete download, passes.

The proof is the next command. Cloning from the truncated file fails with an early end-of-file, `index-pack` dies, and the transport reports the error — the same trio a cut-off fetch produces, because a bundle is read over the same machinery. The whole file clones without a word and arrives at entry 6.

So verify answers *will this bundle apply here*, and only a read of the pack answers *is this bundle intact*. For a backup you care about, record the size and a checksum beside it, and test a restore. [[maintenance-and-integrity]] is the module for that habit; here the lesson is narrower — the word okay from verify is about prerequisites, not about bytes.

## Three refusals

```console runnable
$ git -C yard bundle create ../empty.bundle main..main; print "status $?"
fatal: Refusing to create empty bundle.
status 128

$ git -C yard bundle create ../nope.bundle refs/heads/nope; print "status $?"
fatal: ambiguous argument 'refs/heads/nope': unknown revision or path not in the working tree.
Use '--' to separate paths from revisions, like this:
'git <command> [<revision>...] -- [<file>...]'
status 128

$ printf "not a bundle\n" > bogus.bundle

$ git -C yard bundle verify ../bogus.bundle; print "status $?"
error: '../bogus.bundle' does not look like a v2 or v3 bundle file
status 1

$ git bundle list-heads bogus.bundle; print "status $?"
error: 'bogus.bundle' does not look like a v2 or v3 bundle file
status 1

$ ls *.bundle | wc -l
13
```

A bundle with nothing in it is refused outright: `main..main` is an empty range, and rather than write a file that cannot be used, Git stops with status 128. A ref that does not exist is refused by `rev-list` before the bundle is started, with the ambiguous-argument message you get from any revision parser.

And a file that is not a bundle is rejected by both readers with the same complaint — it does not look like a v2 or v3 bundle file — and a status of 1 rather than 128, because this is a bad input rather than a bad invocation. Note which readers those are: `verify` needed a repository and `list-heads` did not, and both got the same answer, because the complaint comes from reading the first line of the file. The count at the end is what the lesson actually produced — thirteen files, twelve of them bundles that `list-heads` will describe without a repository in sight.

## Practice

```task
id: fib-bundle-everything
title: Put the whole repository in one file
goal: |
  `~/lab/bundles-and-backups/full` holds `yard`, with six entries on `main`, a `topic` branch and an annotated tag.

  Make a bundle of everything in the lab directory and then describe it from the file alone. Write four files in the lab directory:

  - `refs.txt`: how many refs the bundle lists;
  - `head.txt`: the ref name that is neither a branch nor a tag;
  - `history.txt`: the line of `git bundle verify` that says nothing else is needed;
  - `tag.txt`: the full name of the tag ref inside the bundle.
hints:
  - '`git -C yard bundle create ../all.bundle --all` writes the file one level up, in the lab directory.'
  - '`git bundle list-heads` reads the ref list without needing a repository, and `wc -l` counts it.'
  - 'The verify line you want has the word complete in it; `grep` for it rather than copying it by hand.'
checks:
  - name: Four refs, counting HEAD
    run: "cd /home/learner/lab/bundles-and-backups/full && cat refs.txt"
    expect: "4"
  - name: One of them is HEAD
    run: "cd /home/learner/lab/bundles-and-backups/full && cat head.txt"
    expect: "HEAD"
  - name: Nothing else is needed
    run: "cd /home/learner/lab/bundles-and-backups/full && cat history.txt"
    expect: "The bundle records a complete history."
  - name: And the tag travelled with it
    run: "cd /home/learner/lab/bundles-and-backups/full && cat tag.txt"
    expect: "refs/tags/v1"
setup: |
  BUNDLE_DIR=/home/learner/lab/bundles-and-backups/full
  @include shared/bundle-start.sh
solution: |
  cd ~/lab/bundles-and-backups/full
  git -C yard bundle create ../all.bundle --all
  git bundle list-heads all.bundle | wc -l > refs.txt
  git bundle list-heads all.bundle | awk '{ print $2 }' | grep -v "refs/" > head.txt
  git -C yard bundle verify ../all.bundle | grep "complete history" > history.txt
  git bundle list-heads all.bundle | awk '{ print $2 }' | grep "refs/tags/" > tag.txt
  cat refs.txt head.txt history.txt tag.txt
```

```task
id: fib-range-and-prerequisite
title: Bundle two days and name what it needs
goal: |
  `~/lab/bundles-and-backups/range` holds the same `yard`.

  Bundle only the last two commits of `main` and then read the prerequisite out of the file twice over — once from `git bundle verify` and once from the header itself. Write four files in the lab directory:

  - `commits.txt`: how many commits are in the range you bundled;
  - `refs.txt`: how many refs the bundle lists;
  - `prereq.txt`: the object name the bundle requires, on its own with nothing after it;
  - `subject.txt`: the commit subject that the header prints beside it.
hints:
  - 'The range is `main~2..main`, and `git rev-list --count` counts it before you bundle it.'
  - "The verify line beneath the one about requiring a ref is the object name; `awk '{ print $1 }'` strips the trailing space."
  - 'The header is plain text: `sed -n "2p"` is the prerequisite line, and its first field starts with a minus sign.'
checks:
  - name: Two commits went in
    run: "cd /home/learner/lab/bundles-and-backups/range && cat commits.txt"
    expect: "2"
  - name: And one ref came out
    run: "cd /home/learner/lab/bundles-and-backups/range && cat refs.txt"
    expect: "1"
  - name: The prerequisite is named
    run: "cd /home/learner/lab/bundles-and-backups/range && cat prereq.txt"
    expect: "b7fc59c37f6d209a50d4435290d2b8b374628c19"
  - name: With the subject beside it in the header
    run: "cd /home/learner/lab/bundles-and-backups/range && cat subject.txt"
    expect: "yard: entry 4"
setup: |
  BUNDLE_DIR=/home/learner/lab/bundles-and-backups/range
  @include shared/bundle-start.sh
solution: |
  cd ~/lab/bundles-and-backups/range
  git -C yard rev-list --count main~2..main > commits.txt
  git -C yard bundle create ../inc.bundle main~2..main
  git bundle list-heads inc.bundle | wc -l > refs.txt
  git -C yard bundle verify ../inc.bundle | grep -A1 "requires this ref" | tail -1 | awk '{ print $1 }' > prereq.txt
  sed -n "2p" inc.bundle | cut -d" " -f2- > subject.txt
  cat commits.txt refs.txt prereq.txt subject.txt
```

```task
id: fib-refuse-the-incremental
title: Offer an incremental to a repository that cannot take it
goal: |
  `~/lab/bundles-and-backups/refuse` holds `yard` and `old`, the copy that stopped three entries back.

  Make a complete bundle and a `main~2..main` bundle, then verify each of them inside `old` and record what happens. Write four files in the lab directory:

  - `error.txt`: the first line of the refusal, without the object name;
  - `status.txt`: the exit status of that verify;
  - `missing.txt`: the object name `old` is missing, on its own;
  - `full.txt`: the exit status of verifying the complete bundle in the same repository.
hints:
  - 'Both bundles go in the lab directory: `git -C yard bundle create ../all.bundle --all` and the same with a range.'
  - 'The refusal goes to standard error, so redirect with `2>&1` before reading it.'
  - "The second error line carries the object name; `awk '{ print $2 }'` lifts it out."
checks:
  - name: The refusal says what is missing
    run: "cd /home/learner/lab/bundles-and-backups/refuse && cat error.txt"
    expect: "error: Repository lacks these prerequisite commits:"
  - name: And the status is one
    run: "cd /home/learner/lab/bundles-and-backups/refuse && cat status.txt"
    expect: "1"
  - name: The object name is the range's boundary
    run: "cd /home/learner/lab/bundles-and-backups/refuse && cat missing.txt"
    expect: "b7fc59c37f6d209a50d4435290d2b8b374628c19"
  - name: The complete bundle is welcome
    run: "cd /home/learner/lab/bundles-and-backups/refuse && cat full.txt"
    expect: "0"
setup: |
  BUNDLE_DIR=/home/learner/lab/bundles-and-backups/refuse
  @include shared/bundle-start.sh
solution: |
  cd ~/lab/bundles-and-backups/refuse
  git -C yard bundle create ../all.bundle --all
  git -C yard bundle create ../inc.bundle main~2..main
  git -C old bundle verify ../inc.bundle > out.txt 2>&1
  st=$?
  printf '%s\n' "$st" > status.txt
  grep "lacks these" out.txt > error.txt
  grep -v "lacks these" out.txt | awk '{ print $2 }' > missing.txt
  git -C old bundle verify ../all.bundle > /dev/null 2>&1
  st=$?
  printf '%s\n' "$st" > full.txt
  cat error.txt status.txt missing.txt full.txt
```

```task
id: fib-verify-is-not-integrity
title: Prove that verify never reads the pack
goal: |
  `~/lab/bundles-and-backups/audit` holds `yard`.

  Make a complete bundle, cut it down to its first 900 bytes as an interrupted download would, then ask verify about the truncated file and try to clone from it. Write four files in the lab directory:

  - `verified.txt`: the exit status of `git bundle verify` on the truncated file;
  - `okay.txt`: how many lines of that verify contain the word okay;
  - `cloned.txt`: the exit status of cloning from the truncated file;
  - `fatal.txt`: the first line the failed clone printed.
hints:
  - '`head -c 900 all.bundle > half.bundle` makes the short copy.'
  - 'Capture each exit status into a variable on the next line, before running anything else.'
  - 'The clone prints three lines to standard error; `head -1` is the one you want.'
checks:
  - name: Verify is happy
    run: "cd /home/learner/lab/bundles-and-backups/audit && cat verified.txt"
    expect: "0"
  - name: And says so in as many words
    run: "cd /home/learner/lab/bundles-and-backups/audit && cat okay.txt"
    expect: "1"
  - name: The clone is not
    run: "cd /home/learner/lab/bundles-and-backups/audit && cat cloned.txt"
    expect: "128"
  - name: It ran out of file
    run: "cd /home/learner/lab/bundles-and-backups/audit && cat fatal.txt"
    expect: "fatal: early EOF"
setup: |
  BUNDLE_DIR=/home/learner/lab/bundles-and-backups/audit
  @include shared/bundle-start.sh
solution: |
  cd ~/lab/bundles-and-backups/audit
  git -C yard bundle create ../all.bundle --all
  head -c 900 all.bundle > half.bundle
  git -C yard bundle verify ../half.bundle > ver.txt 2>&1
  st=$?
  printf '%s\n' "$st" > verified.txt
  grep -c "is okay" ver.txt > okay.txt
  rm -rf fromhalf
  git clone -q half.bundle fromhalf > clone.txt 2>&1
  st=$?
  printf '%s\n' "$st" > cloned.txt
  head -1 clone.txt > fatal.txt
  cat verified.txt okay.txt cloned.txt fatal.txt
```

```quiz
id: fib-prerequisite-meaning
question: "A bundle header contains the line `-b7fc59c… yard: entry 4`. What does it mean?"
options:
  - id: a
    text: "It is a prerequisite: the bundle does not contain that commit and expects the receiving repository to have it already, and the subject is printed so a person can tell what is expected"
    correct: true
  - id: b
    text: "That commit was removed from the bundle because it was corrupt"
  - id: c
    text: "The bundle deletes that commit from the receiving repository when applied"
  - id: d
    text: "It is the oldest commit the bundle carries"
explanation: |
  Lines in the header that start with a minus sign are the prerequisites — the boundary of the range the bundle was made from. `git bundle verify` reports them as the refs the bundle requires, and a repository missing any of them refuses the bundle with a status of 1. A complete bundle, made with `--all` and no range, has no such lines.
```

```quiz
id: fib-verify-scope
question: "`git bundle verify` says a file is okay. What has it actually checked?"
options:
  - id: a
    text: "The header: that the file looks like a bundle, and that every prerequisite is present in the repository you ran it in — the pack is never read, so a truncated bundle still passes"
    correct: true
  - id: b
    text: "Every object in the pack, against its checksum"
  - id: c
    text: "That the bundle can be cloned, by doing a dry-run clone into a temporary directory"
  - id: d
    text: "Nothing beyond the file being readable"
explanation: |
  Verify answers one question — will this bundle apply here — and it needs a repository to answer it, which is why `list-heads` exists for when you only have the file. Integrity is a separate question: cut a bundle short and verify still says okay, while a clone from the same file dies with an early end-of-file. Record a size and a checksum beside a backup, and test a restore.
```

```quiz
id: fib-selectors
question: "You bundle a repository with `--branches` instead of `--all`. What is missing from the file?"
options:
  - id: a
    text: "The tags and `HEAD` — so a clone from it has the branches but no tags, and nothing recorded about which branch to check out"
    correct: true
  - id: b
    text: "Nothing: `--branches` and `--all` are synonyms"
  - id: c
    text: "The commit objects, which `--branches` replaces with prerequisites"
  - id: d
    text: "The reflogs, which `--all` includes"
explanation: |
  `--all` is `--branches` plus `--tags` plus `HEAD`, and the selectors are passed straight to `git rev-list`. Narrowing them is a decision about what the other end will be able to do, so check the result with `git bundle list-heads` rather than trusting the flag you meant to type.
```

```quiz
id: fib-dated-bundle
question: "`git bundle create week.bundle --since=2026-09-04T12:00:00+00:00 --all` warns that a branch is excluded by the rev-list options. What happened, and why does it matter?"
options:
  - id: a
    text: "That branch has no commits after the cutoff, so there was nothing to carry for it and the ref was left out — a backup made this way is missing a branch unless you check `list-heads`"
    correct: true
  - id: b
    text: "The branch was deleted from the repository by the bundle command"
  - id: c
    text: "The branch is older than the bundle format supports"
  - id: d
    text: "The warning is cosmetic: the ref is in the bundle but its commits are prerequisites"
explanation: |
  A date is just another `rev-list` restriction. Refs whose history falls entirely outside it have nothing to contribute and are dropped with a warning, and the bundle acquires a prerequisite at the boundary of each ref that survives. Read what went in with `git bundle list-heads` instead of assuming `--all` meant all.
```
