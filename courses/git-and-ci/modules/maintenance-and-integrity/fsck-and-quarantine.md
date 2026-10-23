---
id: fsck-and-quarantine
title: "Integrity checks and quarantine"
summary: "`git fsck` answers three different questions depending on what is wrong: an object that is gone, an object that will not decompress, and an object that decompresses into something Git would never have written. This lesson produces one of each on disposable copies, reads the exit statuses, then watches a push get rejected by `receive.fsckObjects` before its objects ever leave the quarantine directory."
minutes: 90
objectives:
  - "Run `git fsck --full --strict` on a healthy repository and get silence"
  - "Delete a loose object and classify what `git fsck` says about it"
  - "Corrupt a loose object and distinguish the decompression error from the missing-object report"
  - "Write a commit that is well-formed as a file but malformed as a commit, and see `fsck` name the rule it breaks"
  - "Explain when `--connectivity-only` answers 0 and why that is not a clean bill of health"
  - "Read the exit statuses 1, 2 and 3 as the categories they are"
  - "Find the quarantine directory a push is unpacked into, from inside a `pre-receive` hook"
  - "Turn on `receive.fsckObjects` and watch a malformed object be refused before any ref moves"
  - "Show what a depot without that check ends up storing"
sources:
  - title: "git-fsck(1)"
    url: https://git-scm.com/docs/git-fsck
  - title: "git-receive-pack(1)"
    url: https://git-scm.com/docs/git-receive-pack
  - title: "githooks(5)"
    url: https://git-scm.com/docs/githooks
resources:
  - title: "fsck.<msg-id> configuration"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-fsckltmsg-idgt
    kind: reference
    note: "Each rule `fsck` names can be downgraded or promoted by configuration."
  - title: "git-hash-object(1)"
    url: https://git-scm.com/docs/git-hash-object
    kind: reference
    note: "`--literally` is how a deliberately malformed object gets written."
---

## Silence is the good answer

```console runnable
$ git fsck --full --strict; print "status $?"
status 0

$ git count-objects -v | head -2
count: 31
size: 124

$ find .git/refs -type f | wc -l
3
```

Thirty-one loose objects, three refs, and nothing to say. `--full` checks every object in the store rather than only those reachable from refs, and `--strict` tightens the rules that decide whether an object is well-formed — a few things that are warnings by default become errors. On a healthy repository both are silent and the status is 0.

The rest of this lesson breaks things, each on its own copy.

## An object that is gone

```console runnable
$ cp -r ../yard ../missing; cd ../missing

$ O=$(git rev-parse HEAD:ledger.md); print "$O"
66d592270c599196da104520d2f75ed3bd916631

$ rm -f .git/objects/$(echo "$O" | cut -c1-2)/$(echo "$O" | cut -c3-)

$ git fsck; print "status $?"
missing blob 66d592270c599196da104520d2f75ed3bd916631
status 2

$ git fsck --connectivity-only; print "status $?"
missing blob 66d592270c599196da104520d2f75ed3bd916631
status 2

$ git log --oneline | wc -l
10

$ git show HEAD:ledger.md; print "status $?"
fatal: bad object HEAD:ledger.md
status 128
```

One line: `missing blob`, with the name of the object that should have been there. The history is still fully browsable — `git log` prints all ten commits, because commits and trees are intact and the only casualty is one file's content. Ask for that content and the answer is a fatal error with status 128.

`--connectivity-only` gives the same answer here, because the question it asks is exactly the one that fails: can every object referenced by a reachable object be found? And the exit status is 2, which is the status `fsck` uses for missing objects.

## An object that will not decompress

```console runnable
$ cd ../yard; cp -r ../yard ../corrupt; cd ../corrupt

$ P=$(git rev-parse HEAD:mill.md); F=.git/objects/$(echo "$P" | cut -c1-2)/$(echo "$P" | cut -c3-); print "$F"
.git/objects/28/e49a6ad1f12c5fa9c0568887c141a6c9643834

$ chmod u+w "$F"; printf "XXXX" | dd of="$F" bs=1 seek=12 conv=notrunc status=none

$ git fsck; print "status $?"
error: inflate: data stream error (invalid distance too far back)
error: unable to unpack header of .git/objects/28/e49a6ad1f12c5fa9c0568887c141a6c9643834
error: 28e49a6ad1f12c5fa9c0568887c141a6c9643834: object corrupt or missing: .git/objects/28/e49a6ad1f12c5fa9c0568887c141a6c9643834
missing blob 28e49a6ad1f12c5fa9c0568887c141a6c9643834
status 3

$ git fsck --connectivity-only; print "status $?"
status 0

$ git cat-file -p "$P"; print "status $?"
error: inflate: data stream error (invalid distance too far back)
error: unable to unpack 28e49a6ad1f12c5fa9c0568887c141a6c9643834 header
fatal: Not a valid object name 28e49a6ad1f12c5fa9c0568887c141a6c9643834
status 128
```

Four bytes overwritten in the middle of a loose object file, and the report changes shape. Three error lines come first: zlib cannot inflate the stream, so the header cannot be unpacked, so the object is reported as corrupt or missing — and then the familiar `missing blob` line, because from the connectivity check's point of view an unreadable object is an absent one. The status is 3.

Now the interesting one: `--connectivity-only` returns 0. It never decompressed anything. It walked the graph, found a file with the right name in the right place, and was satisfied. That is the trade `--connectivity-only` makes — it is fast because it does not read object contents, so it cannot see rot inside them. A clean connectivity check on a repository you suspect is damaged means nothing at all.

## An object Git would never have written

```console runnable
$ cd ../yard

$ T=$(git rev-parse HEAD^{tree}); H=$(git rev-parse HEAD)

$ BAD=$(printf "tree %s\nparent %s\ncommitter Day Baker <day@yard.example> 1756710000 +0000\n\nyard: a commit with no author\n" "$T" "$H" | git hash-object -w -t commit --stdin --literally); print "$BAD"
3acc16cf0446e0093c658cff97e914c41d616ad6

$ git cat-file -p "$BAD"
tree 444abcdfc827637cddc87924fa9cd7ffeb9fe44f
parent 1a63f0f211c0e3c34420592662b631441048a0f0
committer Day Baker <day@yard.example> 1756710000 +0000

yard: a commit with no author

$ git update-ref refs/heads/bad "$BAD"

$ git fsck; print "status $?"
error in commit 3acc16cf0446e0093c658cff97e914c41d616ad6: missingAuthor: invalid format - expected 'author' line
status 1

$ git fsck --connectivity-only; print "status $?"
status 0
```

This object decompresses perfectly and hashes to its own name. What it does not do is parse: a commit must have an `author` line, and this one has only a `committer`. `git hash-object --literally` is the deliberate way to make such a thing — it skips the format check that the normal path applies — and real ones arrive from importers, conversion scripts and other implementations of the format.

`git fsck` names the rule it broke, `missingAuthor`, and the status is 1. Every rule has an identifier like that, and each can be downgraded to a warning or ignored through `fsck.<rule>` configuration, which is how a repository imported with a known quirk stays checkable. And once again `--connectivity-only` says 0: the object exists, so the graph walk is happy.

Three kinds of damage, three statuses. 1 means an object's contents broke a rule; 2 means something reachable was missing; 3 is both at once, which is why the corrupt object produced it.

## Where a push lands before it is accepted

An incoming push is not written into the object store. `git receive-pack` makes a directory for it first, points the incoming objects at it, and only migrates them into the store if everything succeeds. The depot beside the yard has a hook that reports it.

```console runnable
$ cat ../depot.git/hooks/pre-receive
#!/bin/sh
# Runs once per push, before any ref moves, with the pushed objects still in
# the quarantine directory receive-pack made for this push.
echo "quarantine: $(basename "$GIT_QUARANTINE_PATH" | sed 's/-[A-Za-z0-9]*$/-XXXXXX/')"
echo "inside: $(basename "$(dirname "$GIT_QUARANTINE_PATH")")"
echo "files there: $(find "$GIT_QUARANTINE_PATH" -type f | wc -l)"
echo "the store sees: $(git count-objects -v | sed -n 's/^count: //p')"
```

The hook is a `pre-receive`, the one [[hooks-and-policy]] describes as running once per push before any ref moves.

```console runnable
$ printf "fresh\n" >> ledger.md; git commit -qam "yard: a fresh entry"

$ git push ../depot.git main; print "status $?"
remote: quarantine: tmp_objdir-incoming-XXXXXX
remote: inside: objects
remote: files there: 3
remote: the store sees: 3
To ../depot.git
   1a63f0f..56637b1  main -> main
status 0

$ git -C ../depot.git count-objects -v | head -2
count: 34
size: 136
```

`GIT_QUARANTINE_PATH` points at `objects/tmp_objdir-incoming-` plus a random suffix, inside the depot's own `objects` directory. The three objects of the new commit are there as files, and the last line is the one worth staring at: the hook's `git count-objects` reports three loose objects in the store, not thirty-four. During the hook, the quarantine *is* the object directory, and the depot's real store is attached as an alternate. If the push is refused, the directory is removed and nothing was ever added.

The push then succeeds, the objects migrate, and the depot has thirty-four.

## Refusing a malformed object

```console runnable
$ git -C ../depot.git config set receive.fsckObjects true

$ git push ../depot.git bad; print "status $?"
remote: error: object 3acc16cf0446e0093c658cff97e914c41d616ad6: missingAuthor: invalid format - expected 'author' line
remote: fatal: fsck error in packed object
error: remote unpack failed: unpack-objects abnormal exit
To ../depot.git
 ! [remote rejected] bad -> bad (unpacker error)
error: failed to push some refs to '../depot.git'
status 1

$ git -C ../depot.git count-objects -v | head -2
count: 34
size: 136

$ git -C ../depot.git show-ref | sed "s/^[0-9a-f]* //"
refs/heads/main
refs/heads/oven
refs/heads/yard-keep

$ git -C ../depot.git cat-file -t "$BAD"; print "status $?"
fatal: git cat-file: could not get object info
status 128

$ ls ../depot.git/objects | grep tmp_objdir | wc -l
0
```

`receive.fsckObjects` runs the same checks on every object arriving in a push, and the malformed commit is caught: the same `missingAuthor` message, this time prefixed with `remote:`, then a fatal error in the unpacker and a rejected ref.

Three things to notice. The hook never ran — the check happens while the objects are being unpacked into the quarantine, before any hook is given a chance. The depot still has thirty-four objects and its three original refs, so the rejection cost it nothing. And there is no leftover `tmp_objdir` directory: the quarantine was removed with everything in it.

## What a depot without the check keeps

```console runnable
$ git -C ../depot.git config set receive.fsckObjects false

$ git push ../depot.git bad; print "status $?"
remote: quarantine: tmp_objdir-incoming-XXXXXX
remote: inside: objects
remote: files there: 1
remote: the store sees: 1
To ../depot.git
 * [new branch]      bad -> bad
status 0

$ git -C ../depot.git cat-file -t "$BAD"
commit

$ git -C ../depot.git fsck; print "status $?"
error in commit 3acc16cf0446e0093c658cff97e914c41d616ad6: missingAuthor: invalid format - expected 'author' line
status 1
```

Turn the check off and the same push is accepted. The hook runs, one object goes through the quarantine, the branch is created, and the depot now stores a commit that it will report as broken for the rest of its life — `git fsck` in the depot says so, with status 1.

That is the argument for the setting. It costs a full object check on every push, which on a busy depot is real CPU, and it buys the guarantee that nothing in the store has ever failed a check. Hosting providers turn it on; the default is off because the cost falls on whoever receives, and because a repository that already contains an old quirk would suddenly be unable to accept pushes.

## Practice

```task
id: fsck-a-missing-object
title: Classify a missing object
goal: |
  Work in `~/lab/maintenance-and-integrity/missing/yard`.

  Delete the loose object holding the current content of `ledger.md`, then classify the damage. Write four files in the directory above the yard:

  - `../kind.txt`: the first two words of what `git fsck` prints;
  - `../status.txt`: the exit status of `git fsck`;
  - `../log.txt`: the number of commits `git log --oneline` prints afterwards;
  - `../show.txt`: the exit status of `git show HEAD:ledger.md`.
hints:
  - '`git rev-parse HEAD:ledger.md` names the object; its file is `.git/objects/` plus the first two characters, a slash, and the rest.'
  - 'Redirect `git fsck` output when you want only its status.'
  - 'The history still browses; only the one file is unreadable.'
checks:
  - name: A missing blob
    run: "cd /home/learner/lab/maintenance-and-integrity/missing && cat kind.txt"
    expect: "missing blob"
  - name: Status two
    run: "cd /home/learner/lab/maintenance-and-integrity/missing && cat status.txt"
    expect: "2"
  - name: The history still reads
    run: "cd /home/learner/lab/maintenance-and-integrity/missing && cat log.txt"
    expect: "10"
  - name: The file does not
    run: "cd /home/learner/lab/maintenance-and-integrity/missing && cat show.txt"
    expect: "128"
setup: |
  FSCK_DIR=/home/learner/lab/maintenance-and-integrity/missing
  @include shared/fsck-start.sh
solution: |
  cd ~/lab/maintenance-and-integrity/missing/yard
  O=$(git rev-parse HEAD:ledger.md)
  rm -f .git/objects/$(echo "$O" | cut -c1-2)/$(echo "$O" | cut -c3-)
  git fsck 2>&1 | awk '{print $1, $2}' > ../kind.txt
  git fsck > /dev/null 2>&1
  echo $? > ../status.txt
  git log --oneline | wc -l > ../log.txt
  git show HEAD:ledger.md > /dev/null 2>&1
  echo $? > ../show.txt
  cat ../kind.txt ../status.txt ../log.txt ../show.txt
```

```task
id: fsck-a-corrupt-object
title: Classify a corrupt object
goal: |
  Work in `~/lab/maintenance-and-integrity/corrupt/yard`.

  Overwrite four bytes at offset 12 of the loose object holding the current content of `mill.md`, then classify the damage. Write four files in the directory above the yard:

  - `../lines.txt`: the number of lines `git fsck` prints;
  - `../status.txt`: the exit status of `git fsck`;
  - `../conn.txt`: the exit status of `git fsck --connectivity-only`;
  - `../cat.txt`: the exit status of `git cat-file -p` on that object.
hints:
  - 'Loose object files are read-only; `chmod u+w` first.'
  - '`printf "XXXX" | dd of=<file> bs=1 seek=12 conv=notrunc status=none` overwrites in place.'
  - 'One of the two checks reads the object and one does not.'
checks:
  - name: Four lines of report
    run: "cd /home/learner/lab/maintenance-and-integrity/corrupt && cat lines.txt"
    expect: "4"
  - name: Status three
    run: "cd /home/learner/lab/maintenance-and-integrity/corrupt && cat status.txt"
    expect: "3"
  - name: The fast check is satisfied
    run: "cd /home/learner/lab/maintenance-and-integrity/corrupt && cat conn.txt"
    expect: "0"
  - name: Reading it is not possible
    run: "cd /home/learner/lab/maintenance-and-integrity/corrupt && cat cat.txt"
    expect: "128"
setup: |
  FSCK_DIR=/home/learner/lab/maintenance-and-integrity/corrupt
  @include shared/fsck-start.sh
solution: |
  cd ~/lab/maintenance-and-integrity/corrupt/yard
  P=$(git rev-parse HEAD:mill.md)
  F=.git/objects/$(echo "$P" | cut -c1-2)/$(echo "$P" | cut -c3-)
  chmod u+w "$F"
  printf 'XXXX' | dd of="$F" bs=1 seek=12 conv=notrunc status=none
  git fsck 2>&1 | wc -l > ../lines.txt
  git fsck > /dev/null 2>&1
  echo $? > ../status.txt
  git fsck --connectivity-only > /dev/null 2>&1
  echo $? > ../conn.txt
  git cat-file -p "$P" > /dev/null 2>&1
  echo $? > ../cat.txt
  cat ../lines.txt ../status.txt ../conn.txt ../cat.txt
```

```task
id: fsck-a-malformed-commit
title: Write a commit that will not pass
goal: |
  Work in `~/lab/maintenance-and-integrity/strict/yard`.

  Write a commit object with the current tree, the current commit as its parent, a `committer` line reading `Day Baker <day@yard.example> 1756710000 +0000`, no `author` line and the message `yard: a commit with no author`. Point `refs/heads/bad` at it, then classify it. Write four files in the directory above the yard:

  - `../rule.txt`: the rule name `git fsck` reports, without the colon;
  - `../status.txt`: the exit status of `git fsck`;
  - `../conn.txt`: the exit status of `git fsck --connectivity-only`;
  - `../type.txt`: what `git cat-file -t` reports for the object.
hints:
  - '`git hash-object -w -t commit --stdin --literally` writes an object the normal checks would refuse.'
  - 'Build the object with `printf`, one line per header, then a blank line, then the message.'
  - 'The message has the form `error in commit <name>: <rule>: <explanation>`.'
checks:
  - name: The rule it breaks
    run: "cd /home/learner/lab/maintenance-and-integrity/strict && cat rule.txt"
    expect: "missingAuthor"
  - name: Status one
    run: "cd /home/learner/lab/maintenance-and-integrity/strict && cat status.txt"
    expect: "1"
  - name: Connectivity is fine
    run: "cd /home/learner/lab/maintenance-and-integrity/strict && cat conn.txt"
    expect: "0"
  - name: And the object reads back
    run: "cd /home/learner/lab/maintenance-and-integrity/strict && cat type.txt"
    expect: "commit"
setup: |
  FSCK_DIR=/home/learner/lab/maintenance-and-integrity/strict
  @include shared/fsck-start.sh
solution: |
  cd ~/lab/maintenance-and-integrity/strict/yard
  T=$(git rev-parse HEAD^{tree})
  H=$(git rev-parse HEAD)
  BAD=$(printf 'tree %s\nparent %s\ncommitter Day Baker <day@yard.example> 1756710000 +0000\n\nyard: a commit with no author\n' "$T" "$H" | git hash-object -w -t commit --stdin --literally)
  git update-ref refs/heads/bad "$BAD"
  git fsck 2>&1 | sed -n 's/.*: \([A-Za-z]*\): invalid format.*/\1/p' > ../rule.txt
  git fsck > /dev/null 2>&1
  echo $? > ../status.txt
  git fsck --connectivity-only > /dev/null 2>&1
  echo $? > ../conn.txt
  git cat-file -t "$BAD" > ../type.txt
  cat ../rule.txt ../status.txt ../conn.txt ../type.txt
```

```task
id: fsck-quarantine-refuses
title: Refuse the push
goal: |
  Work in `~/lab/maintenance-and-integrity/depot/yard`, with the bare depot at `../depot.git`.

  Build the same malformed commit as the previous task on `refs/heads/bad`, turn on `receive.fsckObjects` in the depot, and push the branch. Write four files in the directory above the yard:

  - `../push.txt`: the exit status of the push;
  - `../refs.txt`: the ref names the depot has afterwards, as `git show-ref` prints them with the object names removed;
  - `../count.txt`: the depot's `count:` line from `git count-objects -v` afterwards;
  - `../type.txt`: the exit status of `git cat-file -t` on the malformed commit, run in the depot.
hints:
  - '`git -C ../depot.git config set receive.fsckObjects true`.'
  - 'The push fails; record its status before anything else runs.'
  - 'A rejected push leaves the depot exactly as it was.'
checks:
  - name: The push fails
    run: "cd /home/learner/lab/maintenance-and-integrity/depot && cat push.txt"
    expect: "1"
  - name: No new branch
    run: "cd /home/learner/lab/maintenance-and-integrity/depot && cat refs.txt"
    expect: |
      refs/heads/main
      refs/heads/oven
      refs/heads/yard-keep
  - name: No new objects
    run: "cd /home/learner/lab/maintenance-and-integrity/depot && cat count.txt"
    expect: "count: 31"
  - name: The object never arrived
    run: "cd /home/learner/lab/maintenance-and-integrity/depot && cat type.txt"
    expect: "128"
setup: |
  FSCK_DIR=/home/learner/lab/maintenance-and-integrity/depot
  @include shared/fsck-start.sh
solution: |
  cd ~/lab/maintenance-and-integrity/depot/yard
  T=$(git rev-parse HEAD^{tree})
  H=$(git rev-parse HEAD)
  BAD=$(printf 'tree %s\nparent %s\ncommitter Day Baker <day@yard.example> 1756710000 +0000\n\nyard: a commit with no author\n' "$T" "$H" | git hash-object -w -t commit --stdin --literally)
  git update-ref refs/heads/bad "$BAD"
  git -C ../depot.git config set receive.fsckObjects true
  git push ../depot.git bad > /dev/null 2>&1
  echo $? > ../push.txt
  git -C ../depot.git show-ref | sed 's/^[0-9a-f]* //' > ../refs.txt
  git -C ../depot.git count-objects -v | grep '^count:' > ../count.txt
  git -C ../depot.git cat-file -t "$BAD" > /dev/null 2>&1
  echo $? > ../type.txt
  cat ../push.txt ../refs.txt ../count.txt ../type.txt
```

## Check yourself

```quiz
id: fsck-connectivity-blind-spot
question: "`git fsck --connectivity-only` exits 0 on a repository where a plain `git fsck` exits 3. What does that tell you?"
options:
  - id: a
    text: "An object is present but unreadable — the fast check never decompresses anything, so it cannot see damage inside a file"
    correct: true
  - id: b
    text: "The damage was repaired between the two runs"
  - id: c
    text: "The unreadable object is unreachable, so only the full check looks at it"
  - id: d
    text: "`--connectivity-only` always exits 0; it reports problems without failing"
explanation: |
  `--connectivity-only` walks the graph and checks that every referenced object exists. It is fast precisely because it does not read object contents, so a file that has the right name but will not inflate passes it. Use it to answer *is anything missing*, and a plain `git fsck` to answer *is anything rotten*.
```

```quiz
id: fsck-statuses
question: "What does `git fsck` exiting 3 mean, given that one repository exited 1 and another 2?"
options:
  - id: a
    text: "Both categories at once: an object whose contents broke a rule, and something reachable that was missing"
    correct: true
  - id: b
    text: "Three objects were damaged"
  - id: c
    text: "The check could not complete and gave up"
  - id: d
    text: "A pack is damaged rather than a loose object"
explanation: |
  The statuses are a bit field in practice: 1 for object errors, 2 for missing objects, and 3 when a run hits both. The corrupt object in this lesson produces both, because the decompression failure is an object error and the connectivity walk then reports the same object as missing.
```

```quiz
id: fsck-quarantine-location
question: "A `pre-receive` hook runs `git count-objects -v` and reports three loose objects in a depot that holds thirty-four. Why?"
options:
  - id: a
    text: "During the hook the object directory is the push's quarantine, with the real store attached as an alternate"
    correct: true
  - id: b
    text: "The hook runs before the depot's packs are opened, so only loose objects are counted"
  - id: c
    text: "`git count-objects` in a bare repository counts only objects newer than the last gc"
  - id: d
    text: "The depot's thirty-four objects are packed, and the three are what the push added"
explanation: |
  `git receive-pack` creates `objects/tmp_objdir-incoming-<random>` and points `GIT_OBJECT_DIRECTORY` at it for the duration of the push, with the depot's real object directory as an alternate so existing objects can still be read. A command run inside the hook therefore counts the quarantine's contents. Only when every check and hook has passed are the objects migrated into the store.
```

```quiz
id: fsck-receive-order
question: "With `receive.fsckObjects` on, a malformed object is pushed and the `pre-receive` hook produces no output at all. Is the hook broken?"
options:
  - id: a
    text: "No — the check runs while the objects are being unpacked, before any hook is called, so the push is refused first"
    correct: true
  - id: b
    text: "Yes: a rejected push still runs `pre-receive`, so silence means the hook failed to execute"
  - id: c
    text: "No — hooks are skipped whenever `receive.fsckObjects` is set"
  - id: d
    text: "Yes: the hook must exit non-zero to produce output on a rejection"
explanation: |
  Unpacking into the quarantine comes first, and that is where the object check happens. A failure there aborts the push with an unpacker error before `pre-receive` is run, which is also why the quarantine directory is removed with its contents and the depot is left byte for byte as it was. Hooks only see pushes whose objects are already known to be well-formed.
```
