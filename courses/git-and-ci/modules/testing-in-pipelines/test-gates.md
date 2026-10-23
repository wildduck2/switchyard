---
id: test-gates
title: "Test gates"
summary: "A test gate is two things: evidence that a run happened, and a refusal to accept work without it. This lesson runs a pull request workflow against a local event fixture, records what it found under the name of the commit it tested, and installs a bare repository whose `pre-receive` hook refuses any update to main without a passing record for the exact commit arriving. Then it tries every way of getting around that — a tree edited after the commit, a failing run, a record copied under another name, an amended commit — and ends with five written rules for what counts as a record and a table that pins them."
minutes: 115
objectives:
  - "Run a `pull_request` workflow against an event fixture with `act --eventpath`, and say which sha the run really tested"
  - "Write a record naming the commit, the exit status, the workflow and the event, and say why the name is the commit"
  - "Refuse an update to main from a `pre-receive` hook when no passing record exists for the commit being pushed"
  - "Explain why a recorder must refuse a dirty tree, and what `--bind` tests that a checkout would not"
  - "Read the three refusals: no record, a failing record, and a record that names another commit"
  - "Say what the gate does not guard, and which other mechanisms cover it"
  - "State five rules for what counts as evidence and check a directory of records against them"
  - "Spot a record for a commit no ref keeps any more, and say why that is a note rather than a rejection"
sources:
  - title: "Events that trigger workflows: pull_request"
    url: https://docs.github.com/en/actions/using-workflows/events-that-trigger-workflows#pull_request
  - title: "githooks: pre-receive"
    url: https://git-scm.com/docs/githooks#pre-receive
  - title: "About protected branches: require status checks before merging"
    url: https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-protected-branches/about-protected-branches#require-status-checks-before-merging
resources:
  - title: "REST API: commit statuses"
    url: https://docs.github.com/en/rest/commits/statuses
    kind: docs
    note: "The hosted shape of the record this lesson writes by hand: a status attached to a sha, posted by whatever ran the tests."
  - title: "git push"
    url: https://git-scm.com/docs/git-push
    kind: docs
    note: "Where the lease in force-with-lease is defined, used here twice because a gate does not stop a rewrite."
  - title: "act usage"
    url: https://nektosact.com/usage/index.html
    kind: docs
    note: "The event path and bind options, and what the local runner substitutes for a checkout."
---

## What the run is told, and what it tests

```console runnable
$ yq ".on" .github/workflows/pr.yml
pull_request:
  branches: [main]

$ cat events/pr.json
{
  "action": "opened",
  "number": 7,
  "pull_request": {
    "number": 7,
    "head": {
      "sha": "1111111111111111111111111111111111111111",
      "ref": "topic"
    },
    "base": { "ref": "main" }
  }
}

$ git rev-parse HEAD
2774c47ac3916c6c24a884a241df2412042bf2b6

$ act pull_request --eventpath events/pr.json -W .github/workflows/pr.yml -P ubuntu-latest=ubuntu:24.04 --pull=false --bind 2>/dev/null | grep -E "^\[[^]]+\] +\| "
[pr/test]   | event name pull_request
[pr/test]   | github sha 2774c47ac3916c6c24a884a241df2412042bf2b6
[pr/test]   | event head sha 1111111111111111111111111111111111111111
[pr/test]   | they agree: false
[pr/test]   | suite: greeting.txt says hello
[pr/test]   | suite: all cases passed
```

The workflow is triggered by a pull request against main, and there is no pull request here — so the event comes from a file. `events/pr.json` is a fixture: an action, a number, a head and a base. Its head sha is a row of ones, which is not a commit in this repository or any other.

Run it and the job prints four things. The event name is `pull_request`, as the file says. The head sha is the row of ones, because the context is the file. `github.sha` is the real commit at the tip of the working repository, because the runner takes that from git rather than from the event. And the comparison between them is false.

That disagreement is the first thing to understand about a local gate. On the hosted service those two shas agree, because the event is generated from the push that created it. Here the event is a file somebody wrote, so anything in it is a claim and nothing in it is evidence. The sha that means something is `github.sha` — or, equivalently, `git rev-parse HEAD` — because that is the commit whose content the suite actually read: the last two lines show the suite reading `greeting.txt` from the tree and passing.

Which raises the question the rest of this lesson is about. A run that passed is a fact about one commit. How does the repository find out, and what should it do when it has not been told?

## The gate, and a push with nothing behind it

```console runnable
$ cat ../origin.git/hooks/pre-receive
#!/bin/sh
# The gate. One record per commit, named after the commit, and it has to
# agree with itself. Nothing else is trusted: not the branch it arrives on,
# not the commit message, not who is pushing.
set -u
zero=0000000000000000000000000000000000000000
status=0
while read -r old new ref; do
	[ "$ref" = "refs/heads/main" ] || continue
	[ "$new" = "$zero" ] && continue
	rec=ci-records/$new
	if [ ! -f "$rec" ]; then
		echo "gate: no record of a run for $new"
		status=1
		continue
	fi
	said=$(sed -n 's/^sha //p' "$rec")
	code=$(sed -n 's/^status //p' "$rec")
	if [ "$said" != "$new" ]; then
		echo "gate: the record names $said, not $new"
		status=1
	elif [ "$code" != "0" ]; then
		echo "gate: the recorded run exited $code"
		status=1
	else
		echo "gate: a passing run is on record for $new"
	fi
done
exit $status

$ git push origin main > ../p1.log 2>&1; echo "push exit status $?"
push exit status 1

$ cat ../p1.log
remote: gate: no record of a run for 2774c47ac3916c6c24a884a241df2412042bf2b6        
To /home/learner/lab/testing-in-pipelines/gating/origin.git
 ! [remote rejected] main -> main (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/testing-in-pipelines/gating/origin.git'
```

The hook is thirty lines and most of it is bookkeeping. It reads the three-field lines `pre-receive` is handed on standard input — the old value, the new value and the ref — and it has an opinion about exactly one ref. For anything other than main it says nothing and moves on. For a deletion, where the new value is forty zeros, it says nothing either: there is no commit to have tested. For an update to main it looks for a file named after the new value, in `ci-records` inside the bare repository, and insists on three things: that the file exists, that the sha it names is the sha being pushed, and that the status it records is zero.

The mechanics of all five push hooks, what each one is handed and which end it runs on, are [[hooks-and-policy]]'s subject; this lesson only uses one of them. What is new here is what the hook is checking for.

The first push finds out. Nothing has been recorded, so the gate says so, naming the commit it wanted a record for; the push is rejected with the line git prints for exactly this case, `pre-receive hook declined`; and the push exits 1. Note where the message comes from — `remote:` is git relaying the hook's standard output across the connection, which is the only way a server-side hook can talk to the person pushing, and the reason hook messages are worth writing carefully.

## A record named after a commit

```console runnable
$ sh ../tools/record.sh
recorded status 0 for 2774c47ac3916c6c24a884a241df2412042bf2b6

$ cat "../origin.git/ci-records/$(git rev-parse HEAD)"
sha 2774c47ac3916c6c24a884a241df2412042bf2b6
status 0
workflow .github/workflows/pr.yml
event pull_request

$ git push origin main > ../p2.log 2>&1; echo "push exit status $?"
push exit status 0

$ cat ../p2.log
remote: gate: a passing run is on record for 2774c47ac3916c6c24a884a241df2412042bf2b6        
To /home/learner/lab/testing-in-pipelines/gating/origin.git
 * [new branch]      main -> main

$ git --git-dir=../origin.git rev-parse --short main; git rev-parse --short HEAD
2774c47
2774c47
```

`tools/record.sh` is the other half. It asks git for the commit at HEAD, runs the workflow against the event fixture, keeps the exit status, and writes four lines into a file named after that commit: the sha, the status, the workflow it ran and the event it ran as. The output says what it recorded and for which commit.

The name is the whole design. A record in a file called `main`, or `latest`, or named after a branch or a pull request number, is a record about a moving target; the moment anything is committed it describes a commit that no longer exists at the end of that branch. A record named after a sha describes one immutable snapshot of a repository, for ever, and the question the gate asks — is there a passing record for *this* commit — has one answer that cannot drift.

Push again and the same gate that refused is now satisfied: it says a passing run is on record, and the push goes through as a new branch on the server. The last command shows the result, which is the point of the whole arrangement: main on the server is the commit that was tested, and the only way for it to have become anything else was for somebody to record a run of it.

That is a local stand-in for required status checks, which on the hosted service are a branch protection rule rather than a hook: the service keeps statuses attached to a sha, posted by whatever ran the tests, and refuses a merge into a protected branch until the required ones are green. The shape is identical — evidence attached to a commit, a rule that reads it — and the difference worth keeping in mind is who may write the evidence. There, an app with a token. Here, anybody who can write to a directory. A gate is never stronger than the thing that writes its records, and if that sounds like a weakness, note that it is the same weakness the hosted service manages with permissions rather than one the hook invented.

## A claim the recorder refuses to make

```console runnable
$ printf 'goodbye\n' > greeting.txt

$ git status --short
 M greeting.txt

$ sh ../tools/record.sh; echo "recorder exit status $?"
refusing to record: 1 tracked change(s) are not in 2774c47ac3916c6c24a884a241df2412042bf2b6
 M greeting.txt
recorder exit status 2

$ ls ../origin.git/ci-records | wc -l
1
```

Here is the trap this lesson exists to close. Edit a tracked file without committing and `git status --short` reports one modification; HEAD has not moved. Run the recorder and it refuses: one tracked change is not in that commit, so it writes nothing, prints the offending file and exits 2. The records directory still holds one file, the one from before.

The refusal is not fussiness. The local runner has no `actions/checkout` — that action is fetched from GitHub, and nothing in this sandbox reaches GitHub — so a job that needs the repository gets `--bind`, which mounts the directory you are standing in as the workspace. A bound run therefore tests the working tree: every uncommitted edit, every file you forgot to add. A checkout on the hosted runner tests the commit the event names and nothing else. Those two are the same thing only while the tree is clean, and a record written from a dirty tree is a statement about a commit that was never tested, which is worse than no record at all because the gate will believe it.

Note what the recorder does not count. The lab ignores `*.log`, so the run logs it writes alongside the clone do not make the tree dirty, and neither would any other ignored file. That is deliberate and it is the honest line to draw: the claim a record makes is about the tracked tree, which is what the commit holds. Anything git has been told to ignore is outside the claim, and anything else — an untracked source file, a modification, a staged change — makes the claim false and stops the recorder.

## A failing run is still evidence

```console runnable
$ git commit -qam "break the greeting"; git rev-parse --short HEAD
16b3e7a

$ sh ../tools/record.sh
recorded status 1 for 16b3e7a9830c2c954960250c8833bfdc538f0f2a

$ cat "../origin.git/ci-records/$(git rev-parse HEAD)"
sha 16b3e7a9830c2c954960250c8833bfdc538f0f2a
status 1
workflow .github/workflows/pr.yml
event pull_request

$ grep -E "^\[[^]]+\] +(\| |❌)" "../run-$(git rev-parse HEAD).log" | tail -5
[pr/test]   | event head sha 1111111111111111111111111111111111111111
[pr/test]   | they agree: false
[pr/test]   | suite: greeting.txt says goodbye
[pr/test]   | suite: the greeting case failed
[pr/test]   ❌  Failure - Main run the suite [18.680875ms]

$ git push origin main > ../p3.log 2>&1; echo "push exit status $?"
push exit status 1

$ cat ../p3.log
remote: gate: the recorded run exited 1        
To /home/learner/lab/testing-in-pipelines/gating/origin.git
 ! [remote rejected] main -> main (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/testing-in-pipelines/gating/origin.git'
```

Commit the broken greeting and record it. The run fails, the suite says which case failed, the step is marked as a failure, and the recorder writes the record anyway — with a status of 1.

A recorder that only wrote records for passing runs would be a worse tool. The record is a statement about what happened, not a permission slip, and a failing record is the thing that lets a gate distinguish three situations that look alike from the outside: a commit nobody has tested, a commit whose tests were run and failed, and a commit whose tests passed. Only the third may be pushed, and the gate's two different refusals say which of the other two it is looking at — no record of a run, or a run that exited 1.

The push is refused with the second of those messages, and exits 1. Nothing moved on the server: main there is still the commit from the previous block.

## The fix, and the push that goes through

```console runnable
$ printf 'hello again\n' > greeting.txt; git commit -qam 'restore the greeting'; git rev-parse --short HEAD
31eadc2

$ sh ../tools/record.sh
recorded status 0 for 31eadc21b5dae0408f5e2cc4cccd1ce176456ce8

$ git push origin main > ../p4.log 2>&1; echo "push exit status $?"
push exit status 0

$ cat ../p4.log
remote: gate: a passing run is on record for 31eadc21b5dae0408f5e2cc4cccd1ce176456ce8        
To /home/learner/lab/testing-in-pipelines/gating/origin.git
   2774c47..31eadc2  main -> main
```

Restore the greeting, commit, record, push. The run passes, the record says zero, the gate is satisfied, and git prints the ordinary line for a fast-forward: the old sha, two dots, the new one, and the ref that moved.

Three commits have now been through this lab and the server has accepted two of them. That is the shape of a working gate — not a wall, a turnstile. The cost is one run per commit you intend to push, which is also the cost of the evidence; the saving is that nobody has to remember whether a commit was tested, because the question is answered by a file named after it.

## A record that belongs to another commit

```console runnable
$ git commit -q --amend -m 'restore the greeting, reworded'; git rev-parse --short HEAD
049e8c0

$ cp "../origin.git/ci-records/$(git rev-parse HEAD@{1})" "../origin.git/ci-records/$(git rev-parse HEAD)"

$ git push --force-with-lease origin main > ../p5.log 2>&1; echo "push exit status $?"
push exit status 1

$ cat ../p5.log
remote: gate: the record names 31eadc21b5dae0408f5e2cc4cccd1ce176456ce8, not 049e8c03fb3d24ed9a25453041da3e6fa6fba8bc        
To /home/learner/lab/testing-in-pipelines/gating/origin.git
 ! [remote rejected] main -> main (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/testing-in-pipelines/gating/origin.git'

$ rm -f "../origin.git/ci-records/$(git rev-parse HEAD)"

$ sh ../tools/record.sh
recorded status 0 for 049e8c03fb3d24ed9a25453041da3e6fa6fba8bc

$ git push --force-with-lease origin main > ../p6.log 2>&1; echo "push exit status $?"
push exit status 0

$ cat ../p6.log
remote: gate: a passing run is on record for 049e8c03fb3d24ed9a25453041da3e6fa6fba8bc        
To /home/learner/lab/testing-in-pipelines/gating/origin.git
 + 31eadc2...049e8c0 main -> main (forced update)
```

Rewording the last commit with `--amend` makes a new commit with the same tree. The content is identical, the suite would pass just as it did, and there is a passing record sitting right there for what is now the previous commit. Copy that record under the new commit's name and push.

The gate declines, and its message is the one that matters most in this lesson: the record names the old commit, not the one being pushed. The copy was detected not because the hook is clever but because the record says what it is about, and a record that disagrees with its own file name is not evidence about anything.

Delete the copy, record the amended commit properly, and the same push goes through — this time with the line git prints for a forced update, since rewriting a branch the server already has is not a fast-forward. Note the lease on both of those force pushes. A test gate says nothing about whether a push rewrites history, which is a separate policy with separate mechanisms, in [[hosting-and-transports]]; `--force-with-lease` is the habit that keeps a rewrite from throwing away somebody else's work while you are busy satisfying a different rule.

## What the gate does not guard

```console runnable
$ git push origin main:refs/heads/side > ../p7.log 2>&1; echo "push exit status $?"
push exit status 0

$ cat ../p7.log
To /home/learner/lab/testing-in-pipelines/gating/origin.git
 * [new branch]      main -> side

$ grep -c "gate:" ../p7.log
0
```

Push the same commit to a side branch and it is accepted with nothing said: the gate named `refs/heads/main` and said nothing about any other ref, so searching the push output for its messages finds none.

That is a choice, and it is the usual one. Branches are where work in progress lives, and a gate that demanded a passing record for every ref would make it impossible to share a broken branch with somebody who is helping you fix it. What the gate protects is the branch other people build on. The corollary is that nothing stops a side branch from being merged into main locally and pushed — the merge commit is a new commit, so it needs its own record, and the gate asks for one.

Two more limits worth stating plainly. A record is a file, so whoever can write that directory can write a record; on the hosted service the equivalent permission is held by an app and the same reasoning applies. And the gate tests the sha, not the pull request, so the hosted rule that a status must be green *and* the branch up to date with main has no counterpart here — the sha that was tested is the sha that arrives, which is all a hook can see.

## Five rules for what counts as evidence

```console runnable
$ python3 ../tools/evidence.py ../fixtures/good; echo "exit status $?"
3 of 3 records are evidence
exit status 0

$ python3 ../tools/evidence.py ../fixtures/bad; echo "exit status $?"
rejects: bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb1: missing field status [missing]
rejects: bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb2: names bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb3, not itself [mismatch]
rejects: bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb3: status passed is not a number [nonnumeric]
rejects: bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb4: workflow scripts/pr.yml is not under .github/workflows [offpath]
rejects: not-a-sha: not a commit name [badname]
0 of 5 records are evidence
exit status 1

$ python3 ../tools/evidence.py ../origin.git/ci-records --repo ../origin.git; echo "exit status $?"
notes: 31eadc21b5dae0408f5e2cc4cccd1ce176456ce8: a commit no ref keeps any more
4 of 4 records are evidence
exit status 0
```

`tools/evidence.py` is the rules written down. A record must be named like a commit — forty lowercase hexadecimal characters; it must carry all four fields; the sha it names must be its own name; the status must be a number; and the workflow must be a path under `.github/workflows`. Each rule has a tag in brackets so that a failure is greppable rather than prose.

The good fixtures pass three of three, and the exit status is zero. Note the second of them: a record of a run that exited 1 is valid evidence. The checker judges whether a record is a record, not whether the news is good — those are different questions and the gate asks them in that order.

The bad fixtures fail one rule each and the output names them in the order the rules are applied: a missing field, a sha that belongs to another record, a status that is a word, a workflow outside the workflows directory, and a file whose name is not a commit at all. Five of five rejected, exit status 1.

Run the same checker over the live records directory with the bare repository named as well and it can ask two more questions, because now there is a repository to ask: does this commit exist, and does any ref still keep it? Four records, all four valid, and one note — the commit that was amended away is still named by a perfectly good record that no ref leads to any more. It is a note and not a rejection on purpose. Nothing about that record is false; it is simply about a commit the history has moved past, and a directory full of them is housekeeping rather than a fault.

## Pinning the rules

```console runnable
$ cat ../tools/cases.txt
fixtures/good 3 3
fixtures/bad 0 5

$ sh ../tools/contract.sh; echo "suite exit status $?"
2 of 2 as the table says
suite exit status 0

$ sed -i 's/^status 0/status zero/' ../fixtures/good/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa1

$ sh ../tools/contract.sh; echo "suite exit status $?"
disagrees: fixtures/good wanted 3 of 3 got 2 of 3
1 of 2 as the table says
suite exit status 1

$ sed -i 's/^status zero/status 0/' ../fixtures/good/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa1

$ sh ../tools/contract.sh
2 of 2 as the table says

$ git status --porcelain | wc -l
0
```

The table is this course's habit by now: each line names a directory of records and how many of them should be evidence out of how many files. Two lines, and the suite agrees with both.

Then the edit that proves the suite is doing something. Changing one good record's status from a number to a word is a one-character class of mistake, the kind a hand-written record acquires, and the gate itself would not notice it — the hook compares the status against zero, and a status of `zero` is not zero, so that record would silently stop satisfying the gate with no explanation. The suite names it: the good directory wanted three of three and produced two, one of two cases agreed, exit status 1. Undo the edit and the agreement comes back, and a last check confirms the tree is exactly as committed, because every run in this lesson was bound to it.

A gate built this way has three parts and all three are worth having. A run whose result is a fact about one commit. A record named after that commit, written only when the claim is true. And a refusal that quotes the rule it is applying, so that the person pushing learns what to do rather than that something went wrong. [[delivery]] takes the same three parts and points them at publishing instead of merging, where the question is not whether to accept a commit but whether to let one out, and [[ci-fundamentals]] is where the general argument for gating on evidence rather than intention is made.
```task
id: gates-record-and-push
title: Earn one push
goal: |
  `~/lab/testing-in-pipelines/recording` holds the lab: a bare repository `origin.git` with the gate installed and an empty `ci-records`, a clone `work` whose remote is that repository, and the tools in `tools`.

  Nothing has been recorded yet, so main cannot be pushed. Record a run for the commit at the tip of `work` and then push main.

  Write four files in the lab directory:

  - `code.txt`: the status the record holds for that commit;
  - `push.txt`: the exit status of the push;
  - `named.txt`: `yes` if the gate's message named the commit you pushed, `no` otherwise;
  - `server.txt`: `yes` if main in the bare repository is now that commit, `no` otherwise.
hints:
  - 'The recorder takes no arguments: it reads the commit from the clone it lives beside.'
  - 'A record is a four-line file named after the commit, in ci-records inside the bare repository.'
  - 'The gate speaks through the push output, with each of its lines relayed by git.'
  - 'A bare repository is read with the option that names a git directory, since there is no working tree to stand in.'
checks:
  - name: The run that was recorded passed
    run: 'cd /home/learner/lab/testing-in-pipelines/recording && cat code.txt'
    expect: "0"
  - name: So the push was accepted
    run: 'cd /home/learner/lab/testing-in-pipelines/recording && cat push.txt'
    expect: "0"
  - name: And the gate named the commit it had evidence for
    run: 'cd /home/learner/lab/testing-in-pipelines/recording && cat named.txt'
    expect: "yes"
  - name: Main on the server is the commit that was tested
    run: 'cd /home/learner/lab/testing-in-pipelines/recording && cat server.txt'
    expect: "yes"
setup: |
  GATE_DIR=/home/learner/lab/testing-in-pipelines/recording
  @include shared/gate-start.sh
solution: |
  D=/home/learner/lab/testing-in-pipelines/recording
  cd $D/work
  S=$(git rev-parse HEAD)
  sh ../tools/record.sh > ../rec.log 2>&1
  sed -n 's/^status //p' "../origin.git/ci-records/$S" > $D/code.txt
  git push origin main > ../push.log 2>&1
  echo $? > $D/push.txt
  if grep -q "gate: a passing run is on record for $S" ../push.log; then echo yes > $D/named.txt; else echo no > $D/named.txt; fi
  if [ "$(git --git-dir=../origin.git rev-parse main)" = "$S" ]; then echo yes > $D/server.txt; else echo no > $D/server.txt; fi
```
```task
id: gates-refuse-a-dirty-tree
title: Make a claim the recorder will not make
goal: |
  `~/lab/testing-in-pipelines/claiming` holds the same lab.

  Change the greeting in `work/greeting.txt` to `hello there` — a change the suite still passes — and, without committing it, try to record a run. Read what the recorder says and count what it wrote.

  Then commit that change, create a file called `notes.log` beside it in the clone, and record a run properly.

  Write four files in the lab directory:

  - `tried.txt`: the exit status of the attempt on the uncommitted change;
  - `said.txt`: the number of changes the recorder said were not in the commit;
  - `records.txt`: how many records existed after that attempt;
  - `after.txt`: the status in the record written once the change was committed.
hints:
  - 'The recorder prints its reason before anything else, and the number it names is in that line.'
  - 'A refusal writes nothing, so the count afterwards is a count of files in ci-records.'
  - 'The lab ignores one pattern of file name on purpose; a file matching it does not make the tree dirty.'
  - 'The record for the new commit is named after the new commit, not the one you started from.'
checks:
  - name: The recorder refused rather than failed
    run: 'cd /home/learner/lab/testing-in-pipelines/claiming && cat tried.txt'
    expect: "2"
  - name: Naming how much of the tree was not in the commit
    run: 'cd /home/learner/lab/testing-in-pipelines/claiming && cat said.txt'
    expect: "1"
  - name: And writing nothing at all
    run: 'cd /home/learner/lab/testing-in-pipelines/claiming && cat records.txt'
    expect: "0"
  - name: Once committed, the same tree records a passing run
    run: 'cd /home/learner/lab/testing-in-pipelines/claiming && cat after.txt'
    expect: "0"
setup: |
  GATE_DIR=/home/learner/lab/testing-in-pipelines/claiming
  @include shared/gate-start.sh
solution: |
  D=/home/learner/lab/testing-in-pipelines/claiming
  cd $D/work
  printf 'hello there\n' > greeting.txt
  sh ../tools/record.sh > ../try.log 2>&1
  echo $? > $D/tried.txt
  sed -n 's/^refusing to record: \([0-9][0-9]*\) .*/\1/p' ../try.log > $D/said.txt
  ls ../origin.git/ci-records | wc -l > $D/records.txt
  git commit -qam "a longer greeting"
  : > notes.log
  sh ../tools/record.sh > ../rec.log 2>&1
  sed -n 's/^status //p' "../origin.git/ci-records/$(git rev-parse HEAD)" > $D/after.txt
```
```task
id: gates-catch-a-copied-record
title: Try to reuse a record, then do it properly
goal: |
  `~/lab/testing-in-pipelines/copying` holds the same lab.

  Record a run for the commit in `work` and push main, so that the server has something to compare against. Then reword that commit with `git commit --amend`, leaving the tree exactly as it is, and copy the record you already have under the new commit's name. Push again, with a lease, and read the refusal.

  Then delete the copy, record the amended commit properly, and push again.

  Write four files in the lab directory:

  - `declined.txt`: the exit status of the push that used the copied record;
  - `kept.txt`: `yes` if main on the server was still the first commit after that refusal, `no` otherwise;
  - `reason.txt`: `yes` if the gate's refusal named the first commit as the sha the record claims, `no` otherwise;
  - `moved.txt`: `yes` if main on the server is the amended commit once a proper record exists, `no` otherwise.
hints:
  - 'Amending with only a new message leaves the tree alone and still produces a different commit.'
  - 'The record for the first commit is a file named after it; a copy is a second file with the same contents.'
  - 'Rewriting a branch the server already has needs the force that takes a lease.'
  - 'The gate reads the sha inside the record and compares it with the one arriving, and says both in its message.'
checks:
  - name: A copied record does not satisfy the gate
    run: 'cd /home/learner/lab/testing-in-pipelines/copying && cat declined.txt'
    expect: "1"
  - name: Nothing moved on the server
    run: 'cd /home/learner/lab/testing-in-pipelines/copying && cat kept.txt'
    expect: "yes"
  - name: The refusal named the commit the record was really about
    run: 'cd /home/learner/lab/testing-in-pipelines/copying && cat reason.txt'
    expect: "yes"
  - name: A record of its own earns the amended commit its push
    run: 'cd /home/learner/lab/testing-in-pipelines/copying && cat moved.txt'
    expect: "yes"
setup: |
  GATE_DIR=/home/learner/lab/testing-in-pipelines/copying
  @include shared/gate-start.sh
solution: |
  D=/home/learner/lab/testing-in-pipelines/copying
  cd $D/work
  sh ../tools/record.sh > ../rec1.log 2>&1
  FIRST=$(git rev-parse HEAD)
  git push origin main > ../push1.log 2>&1
  git commit -q --amend -m "the gating lab, reworded"
  SECOND=$(git rev-parse HEAD)
  cp "../origin.git/ci-records/$FIRST" "../origin.git/ci-records/$SECOND"
  git push --force-with-lease origin main > ../push2.log 2>&1
  echo $? > $D/declined.txt
  if [ "$(git --git-dir=../origin.git rev-parse main)" = "$FIRST" ]; then echo yes > $D/kept.txt; else echo no > $D/kept.txt; fi
  if grep -q "gate: the record names $FIRST, not $SECOND" ../push2.log; then echo yes > $D/reason.txt; else echo no > $D/reason.txt; fi
  rm -f "../origin.git/ci-records/$SECOND"
  sh ../tools/record.sh > ../rec2.log 2>&1
  git push --force-with-lease origin main > ../push3.log 2>&1
  if [ "$(git --git-dir=../origin.git rev-parse main)" = "$SECOND" ]; then echo yes > $D/moved.txt; else echo no > $D/moved.txt; fi
```
```task
id: gates-pin-the-record-rules
title: Add a rule case of your own
goal: |
  `~/lab/testing-in-pipelines/pinning` holds the same lab, with `tools/evidence.py`, the table in `tools/cases.txt` and the fixture directories under `fixtures`.

  Make a directory `fixtures/mine` holding exactly one record which breaks one rule and no others: it must be named like a commit, carry all four fields and a numeric status under a workflows path, and name a different commit from the one it is called after.

  Run the checker over your directory, then add a line for it to the table and run the suite.

  Write four files in the lab directory:

  - `tag.txt`: the tag the checker printed in brackets for your record, without the brackets;
  - `mine.txt`: the checker's counting line for your directory;
  - `suite.txt`: the suite's summary line with your case in the table;
  - `code.txt`: the suite's exit status.
hints:
  - 'A commit name here is forty lowercase hexadecimal characters, and two different ones are easy to write by hand.'
  - 'Each rejection ends with a tag in brackets naming the rule that was broken.'
  - 'A table line is a directory, how many of its records are evidence, and how many files it holds.'
  - 'The summary line is the last line the suite prints.'
checks:
  - name: The record broke exactly the rule about naming itself
    run: 'cd /home/learner/lab/testing-in-pipelines/pinning && cat tag.txt'
    expect: "mismatch"
  - name: So none of its one record is evidence
    run: 'cd /home/learner/lab/testing-in-pipelines/pinning && cat mine.txt'
    expect: "0 of 1 records are evidence"
  - name: And the table accounts for all three directories
    run: 'cd /home/learner/lab/testing-in-pipelines/pinning && cat suite.txt'
    expect: "3 of 3 as the table says"
  - name: With nothing left disagreeing
    run: 'cd /home/learner/lab/testing-in-pipelines/pinning && cat code.txt'
    expect: "0"
setup: |
  GATE_DIR=/home/learner/lab/testing-in-pipelines/pinning
  @include shared/gate-start.sh
solution: |
  D=/home/learner/lab/testing-in-pipelines/pinning
  cd $D
  mkdir -p fixtures/mine
  NAME=cccccccccccccccccccccccccccccccccccccccc
  OTHER=dddddddddddddddddddddddddddddddddddddddd
  printf 'sha %s\nstatus 0\nworkflow .github/workflows/pr.yml\nevent pull_request\n' $OTHER > fixtures/mine/$NAME
  python3 tools/evidence.py fixtures/mine > mine.log 2>&1
  sed -n 's/.*\[\([a-z]*\)\]$/\1/p' mine.log > tag.txt
  grep 'records are evidence' mine.log > mine.txt
  echo "fixtures/mine 0 1" >> tools/cases.txt
  sh tools/contract.sh > suite.log 2>&1
  echo $? > code.txt
  tail -1 suite.log > suite.txt
```
```quiz
id: gates-why-the-name-is-the-commit
question: "A team keeps one record per branch — `ci-records/main` — holding the status of the last run on that branch. What breaks?"
options:
  - id: a
    text: "The record describes whichever commit was tested last, so a newer commit inherits a verdict nothing proved about it"
    correct: true
  - id: b
    text: "Nothing breaks, as long as every commit is recorded before the next one is made"
  - id: c
    text: "The gate cannot read it, because a hook is only given shas and never branch names"
  - id: d
    text: "It works for pushes but not for merges, which have two parents and therefore two records"
explanation: |
  A branch name is a moving target and a commit is not. The moment anything is committed, a record filed under a branch is about a commit that is no longer at the end of it, and a gate reading that record will accept untested work on the strength of a run of something else. Naming the record after the sha removes the possibility: the sha is computed from the content, so a record under that name can only ever be about that content, and the question — is there a passing record for the commit arriving — has one answer that cannot drift. Answer **b** is the usual defence of the branch-shaped record, and it fails the first time two commits are made before a run, or a commit is amended, or two people push. Answer **c** gets the mechanics backwards: the hook is given the ref name as well as both shas, so it could read such a file; the trouble is what the file means, not whether it can be found.
```
```quiz
id: gates-the-dirty-tree
question: "The recorder refuses to write anything when `git status --porcelain` reports a tracked change. Why is that refusal necessary here in a way it would not be on a hosted runner?"
options:
  - id: a
    text: "A locally bound run tests the working tree, so with an edit in place the run is about content no commit holds"
    correct: true
  - id: b
    text: "Because the runner cannot compute a sha while the tree is dirty, so the record would have no name"
  - id: c
    text: "Because an uncommitted change makes the run fail, and a failing record would block the push"
  - id: d
    text: "It is not necessary; the refusal is a convenience so that the right commit gets recorded first"
explanation: |
  There is no checkout action in this sandbox, so a job that needs the repository is given the working directory with `--bind`. That makes the run a test of the tree in front of you, including every edit you have not committed. A hosted runner checks out the commit the event names, so the question cannot arise there. Locally the two coincide only while the tree is clean, and a record written from a dirty tree says that a commit passed when what passed was something else — the worst kind of wrong answer, because the gate will believe it and the evidence looks perfect. Note which changes count: ignored files are outside the claim on purpose, which is why the lab's run logs do not block the recorder, while an untracked source file does. Answer **c** inverts the risk: the dangerous case is the dirty tree that *passes*, since a failure would simply be recorded and refused.
```
```quiz
id: gates-failing-records
question: "Should a recorder write a record for a run that failed?"
options:
  - id: a
    text: "Yes: the record states what happened, and a failing record is what distinguishes a tested commit from an untested one"
    correct: true
  - id: b
    text: "No: a record is permission to push, so recording a failure only creates something that must be deleted"
  - id: c
    text: "No: the gate compares the status against zero, so a non-zero record is indistinguishable from no record"
  - id: d
    text: "Only if the failure was in the runner rather than in the suite, which is why the status is kept at all"
explanation: |
  Three situations look identical from the outside — nobody has tested this commit, somebody tested it and it failed, somebody tested it and it passed — and a gate that cannot tell the first two apart cannot say anything useful to the person pushing. With failing records kept, the two refusals read differently: no record of a run for this commit, or a recorded run that exited with a status. The first means run the tests; the second means fix the code. Answer **c** is the mistake worth naming, because the hook does compare against zero and both cases end in a refusal — but the messages differ, and the message is the part a person acts on. A record is a statement about what happened, and only the gate turns a statement into a decision.
```
```quiz
id: gates-what-a-gate-cannot-do
question: "The gate accepts main only with a passing record. Which of these does it also stop?"
options:
  - id: a
    text: "None of them: a push to another branch, a rewritten main, and a hand-written record all get through"
    correct: true
  - id: b
    text: "A rewritten main, because a forced update is not a fast-forward and the hook rejects it"
  - id: c
    text: "A hand-written record, because the recorder is the only thing that may write to the records directory"
  - id: d
    text: "A push to another branch, because the gate's rules apply to every ref the push updates"
explanation: |
  Each of the three is a different kind of limit and all three are worth knowing. The gate names one ref, so a push to any other branch passes without a word said, which is deliberate: work in progress has to be shareable, and what needs protecting is the branch other people build on. The gate says nothing about history being rewritten — the lesson force-pushes an amended main past it, with a lease, and the only thing the gate asks is whether that new commit has a record; refusing non-fast-forwards is a separate policy with its own mechanism. And a record is a file, so anybody who can write that directory can write one by hand. That last limit is not an oversight in the hook but a statement about where trust lives: on the hosted service the same evidence is a status posted with a token, and the protection comes from who holds the token rather than from the rule that reads it.
```
