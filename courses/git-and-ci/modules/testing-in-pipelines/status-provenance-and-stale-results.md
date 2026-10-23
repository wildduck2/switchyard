---
id: status-provenance-and-stale-results
title: "Status provenance and stale results"
summary: "A green pipeline is a claim about a particular commit, and the part nobody writes down is which commit. This lesson builds a record out of hashes — the commit, the pipeline's blob, the source and test trees, the artifact's checksum — attaches it to the commit with `git notes`, and puts a `pre-receive` hook in front of a bare repository that refuses every push it cannot tie to the commit in front of it: a record for the parent commit, a record made from a dirty tree, a required test with no result, a pipeline the server never approved. It ends with the one field no hash can check, and what that costs."
minutes: 125
objectives:
  - "Build a status record out of hashes — the commit, the pipeline blob, the source and test trees, the artifact checksum — plus the verdict lines the suite printed"
  - "Attach a record to a commit with `git notes` so that recording a result does not change the thing the result is about"
  - "Read an incoming note from a `pre-receive` hook, and explain why the pushed objects are readable before any ref moves"
  - "Refuse a push whose record names another commit, admits an uncommitted tree, or pins a source tree that is not the one being pushed"
  - "Keep the approval policy in the bare repository, where no push can edit it, and pin a pipeline by content rather than by path"
  - "Diagnose a stale result: a run that was honest about the commit it tested and says nothing about the one being pushed"
  - "Separate what a client `pre-push` hook can promise from what only a receive hook can enforce, including under `--no-verify`"
  - "Name the one field in the record that no hash can verify, and say what would have to sign it"
sources:
  - title: "git notes"
    url: https://git-scm.com/docs/git-notes
  - title: "githooks: pre-receive"
    url: https://git-scm.com/docs/githooks#pre-receive
  - title: "git push"
    url: https://git-scm.com/docs/git-push
  - title: "Using artifact attestations to establish provenance for builds"
    url: https://docs.github.com/en/actions/security-for-github-actions/using-artifact-attestations/using-artifact-attestations-to-establish-provenance-for-builds
resources:
  - title: "SLSA provenance specification"
    url: https://slsa.dev/spec/v1.0/provenance
    kind: docs
    note: "The same idea written down properly: what a build claims, about which source, from which builder."
  - title: "in-toto attestation framework"
    url: https://github.com/in-toto/attestation
    kind: docs
    note: "The envelope format real attestations travel in, and why the signature is part of it."
  - title: "Reproducible builds: archives"
    url: https://reproducible-builds.org/docs/archives/
    kind: docs
    note: "Why an artifact checksum is only worth recording if the archive is built with sorted names and fixed timestamps."
---

A green pipeline says three things at once. Something ran. It passed. And it was *this* code. The first two are written down in enormous detail — step names, timings, logs kept for ninety days. The third is usually not written down anywhere, and it is the one that goes wrong, because code moves and results do not move with it.

That failure has a shape worth naming. Nothing lies: the run was real, the suite genuinely passed, the log is genuinely from that run. Then two more commits land, and the green tick sits next to a branch whose contents nobody has ever tested. The result is not wrong, it is just about something else — about a tree that no longer exists on that branch. A stale result is more dangerous than a red one, because a red result stops the work and a stale green one does not.

So this lesson writes the third part down. A recording step turns a run into a short record of hashes — the commit, the blob of the pipeline that ran, the tree of the sources, the tree of the tests, the checksum of the artifact — and attaches it to the commit with `git notes`, which can hold a note about a commit without changing the commit. Then a `pre-receive` hook in a bare repository refuses any push whose record it cannot tie, hash by hash, to the commit being pushed. The last section is the honest one: there is exactly one kind of field in that record that no hash can check, and a hand-edited note gets through.

## Two repositories and a pipeline that records what it did

The lab holds a working repository and a bare one. The bare repository is the server for the rest of the lesson: nothing in it is ever checked out, and the only way anything gets in is a push that its hook agrees to.

```console runnable
$ ls ..
origin.git
work

$ find . -type f -not -path "./.git/*" | sort
./.github/workflows/ci.yml
./.gitignore
./src/cli.sh
./src/core.sh
./src/report.sh
./tests/t-cli.sh
./tests/t-core.sh
./tests/t-report.sh
./tools/build.sh
./tools/record.sh
./tools/suite.sh

$ cat .github/workflows/ci.yml
name: ci
on: [push]
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - name: nothing from the last run
        run: rm -rf dist ci-run.log
      - name: the suite
        run: |
          set -o pipefail
          sh tools/suite.sh | tee ci-run.log
  build:
    needs: test
    runs-on: ubuntu-latest
    steps:
      - name: the artifact
        run: sh tools/build.sh
  record:
    needs: [test, build]
    if: always()
    runs-on: self-hosted
    steps:
      - name: what this run proved, and about what
        run: |
          cd "$REPO"
          sh tools/record.sh ci-run.log

$ cat .git/hooks/pre-push
#!/bin/sh
# What this machine can check before a push: that the suite passes here, now.
# It says nothing about which commit was tested, and it is skipped by
# --no-verify, so it is a convenience and not a gate.
if sh tools/suite.sh > /dev/null 2>&1; then
	echo "pre-push: the suite passed here"
	exit 0
fi
echo "pre-push: the suite failed here, not pushing"
exit 1
```

Three sources, three tests that cover them, three tools. The pipeline has three jobs and they are worth reading closely, because every one of them exists for a reason that shows up later.

The `test` job starts by deleting `dist` and `ci-run.log`. That step is not tidiness; it is the whole lesson in one line. Everything a later job reads has to come from *this* run, and the cheapest way to guarantee that is to destroy last run's output before producing this one's. Without it, a run whose suite dies before the build still finds an artifact on disk, and the record claims a checksum for bytes that this run never built.

Then the suite runs through `tee` so its output lands in a file as well as in the log. `set -o pipefail` is there because without it the step's exit status is `tee`'s status, which is zero whatever the suite thought — a one-line way to turn a failing pipeline green, and one we come back to at the end.

The `build` job has `needs: test`, so a red suite means no artifact at all. The `record` job has `needs: [test, build]` and `if: always()`, which together mean: run last, and run even when something upstream failed. A recorder that only runs on success can never record a failure, and a record that only ever says `pass` is not evidence, it is decoration.

The record job also runs on `self-hosted`, which on this machine means the step runs directly on it rather than in a container. That is deliberate. The record has to end up in the repository that holds the commit — in its object store, under its refs — and the job that writes it therefore needs the real repository rather than a copy of the files. A machine job gets neither a copy nor the directory, so the step is handed the path in `REPO` and starts by changing into it. On a hosted service this job does not exist: the forge records the status itself, and the claim never passes through the hands of whoever is pushing.

Last in that listing is a client-side hook, `pre-push`, which runs the suite on this machine before a push leaves it. Read its comment and keep it in mind: it can say that the suite passes here, now, and it cannot say which commit anybody tested.

## What the record is allowed to say

```console runnable
$ cat tools/record.sh
#!/bin/sh
# What the pipeline claims, and about which commit. Everything here is either
# a hash of something in the commit or a line the suite printed; the record
# itself goes into a note, so it does not change the commit it describes.
#
#   tools/record.sh ci-run.log
set -u
log=${1:-ci-run.log}

if ! git diff --quiet HEAD; then
	echo "record: the tree has changes that are not in the commit"
	echo "record: refusing to claim a commit that was not what was tested"
	exit 1
fi
if [ -n "$(git ls-files --others --exclude-standard src tests)" ]; then
	echo "record: there are files under src or tests that no commit holds"
	echo "record: refusing to claim a commit that was not what was tested"
	exit 1
fi
if [ ! -f "$log" ]; then
	echo "record: no run log at $log"
	echo "record: refusing to claim a run it has no evidence of"
	exit 1
fi

c=$(git rev-parse HEAD)
{
	printf 'commit %s\n' "$c"
	printf 'tree clean\n'
	printf 'workflow %s\n' "$(git rev-parse "HEAD:.github/workflows/ci.yml")"
	printf 'source %s\n' "$(git rev-parse HEAD:src)"
	printf 'suite %s\n' "$(git rev-parse HEAD:tests)"
	if [ -f dist/app.tar ]; then
		printf 'artifact dist/app.tar sha256 %s\n' "$(sha256sum dist/app.tar | cut -d' ' -f1)"
	else
		printf 'artifact dist/app.tar missing\n'
	fi
	sed -n 's/^ok \(.*\)$/test \1 pass/p
		s/^not ok \(.*\)$/test \1 fail/p' "$log"
} > .git/ci-record.txt

git notes --ref=ci add -f -F .git/ci-record.txt "$c"
printf 'record: attached to %s\n' "$(echo "$c" | cut -c1-12)"
cat .git/ci-record.txt
```

The first two checks are refusals, and they are the difference between a record and a guess.

`git diff --quiet HEAD` compares the working tree *and* the index against the commit, and exits 1 when they differ. If that fires, something on disk is not in `HEAD` — which means the tests just ran against a tree that no commit describes, and no commit hash can honestly stand for what was tested. The second check covers the hole the first one leaves: a brand new file that no commit has ever seen is not a change to anything, so `git diff` is silent about it, and `git ls-files --others --exclude-standard` is the question to ask instead. It is pointed at `src` and `tests` only, because `dist/` and `*.log` are build output, they are in `.gitignore`, and they are nobody's claim about the code.

The third check refuses to write a record when the run log is missing. A record with no verdict lines in it would be rejected by the server anyway, but refusing here names the real problem — no evidence — instead of shipping an empty claim and letting it fail somewhere less informative.

Then the fields. `git rev-parse HEAD` is the commit. `tree clean` is an assertion the two checks above have just earned. `git rev-parse HEAD:.github/workflows/ci.yml` is the blob id of the pipeline *as the commit holds it*, which is the number that says which pipeline ran rather than which file happens to be on disk now. `HEAD:src` and `HEAD:tests` are tree ids: one number each for the entire contents of a directory, so a single character changed anywhere under `src` changes the `source` line. The artifact line is a `sha256sum` of the built file, or the word `missing`, which is a real answer and the one the failing run gives.

The verdict lines come from `sed`, rewriting the suite's `ok` and `not ok` lines into `test <name> pass` and `test <name> fail`. That is why the suite's output shape was called part of the pipeline's interface: the recorder parses it, so changing it breaks the record rather than just the log.

Finally, `git notes --ref=ci add -f -F`. The record is *about* a commit, so it cannot go *in* the commit — putting it there would change the commit, and the record would describe something that no longer exists. A note is the way out: it lives on its own ref, `refs/notes/ci`, and points at the commit from outside. The `-f` means a second run replaces the first run's note rather than refusing, which is what you want when a run is repeated. Notes have their own complications when the commits under them get rewritten, and [[signing-and-releases]] is where those live.

## The gate, and the only two things it trusts

```console runnable
$ sed -n '1,43p' ../origin.git/hooks/pre-receive
#!/bin/sh
# The server's side of a claim. Every check here is either a comparison
# against the commit being pushed or a comparison against this repository's
# own policy; nothing here trusts a file the push brought with it.
set -u

notes=
tip=
branch=
while read -r old new ref; do
	case "$ref" in
		refs/notes/ci) notes=$new ;;
		refs/heads/*)
			tip=$new
			branch=${ref#refs/heads/}
			;;
	esac
done

[ -n "$tip" ] || exit 0

short() {
	echo "$1" | cut -c1-12
}
die() {
	echo "gate: $1"
	exit 1
}

[ -n "$notes" ] || die "no status record came with this push"

record=
for p in "$tip" "$(echo "$tip" | cut -c1-2)/$(echo "$tip" | cut -c3-)"; do
	if record=$(git cat-file -p "$notes:$p" 2>/dev/null); then
		break
	fi
	record=
done
[ -n "$record" ] || die "no status record for $(short "$tip") on $branch"

field() {
	printf '%s\n' "$record" | sed -n "s/^$1 //p" | head -n 1
}

$ sed -n '44,$p' ../origin.git/hooks/pre-receive

[ "$(field commit)" = "$tip" ] ||
	die "the record is for $(short "$(field commit)"), the push is $(short "$tip")"
[ "$(field tree)" = clean ] ||
	die "the record was made from a tree with uncommitted changes"

w=$(git rev-parse "$tip:.github/workflows/ci.yml" 2>/dev/null) ||
	die "this commit has no pipeline at .github/workflows/ci.yml"
[ "$(field workflow)" = "$w" ] ||
	die "the record's pipeline is not the pipeline in this commit"
grep -qx "workflow $w" ci-policy.txt ||
	die "the pipeline $(short "$w") is not on the approved list"

s=$(git rev-parse "$tip:src")
[ "$(field source)" = "$s" ] ||
	die "the record's source is not the source in this commit"

sed -n 's/^required //p' ci-policy.txt | while read -r t; do
	verdict=$(printf '%s\n' "$record" | sed -n "s/^test $t //p" | head -n 1)
	if [ -z "$verdict" ]; then
		echo "gate: required test $t has no result in the record"
		exit 1
	fi
	if [ "$verdict" != pass ]; then
		echo "gate: the record says $t $verdict"
		exit 1
	fi
done || exit 1

printf 'gate: accepted %s on %s\n' "$(short "$tip")" "$branch"
printf 'gate: pipeline %s, source %s, %s results\n' \
	"$(short "$w")" "$(short "$s")" "$(printf '%s\n' "$record" | grep -c '^test ')"
exit 0

$ cat ../origin.git/ci-policy.txt
# The pipelines this project accepts results from.
workflow dac83f525d004ae1e087bcab71533e58bdc710b4
# Every one of these has to have passed.
required t-core.sh
required t-report.sh
required t-cli.sh

$ git rev-parse HEAD:.github/workflows/ci.yml
dac83f525d004ae1e087bcab71533e58bdc710b4
```

A `pre-receive` hook gets the proposed ref updates on standard input, one line per ref: the old value, the new value, the ref name. This one keeps two of them — the branch being pushed and the update to `refs/notes/ci` — and ignores everything else. If no branch is being pushed it exits 0 immediately: a push of the notes ref on its own is not a claim about anything, and refusing it would make the record impossible to share at all.

The first refusal is the one that forces the record and the branch to travel together. The hook can only read a note that is part of *this* push or already in this repository, and the record for a brand new commit is by definition neither until it arrives. So the record has to be in the same push, which is why every successful push in this lesson names two refs.

Then it looks for the record. A notes ref holds a tree whose file names are commit ids, so the record for a commit is a blob at a path derived from that commit's hash — sometimes the flat name, sometimes split after two characters into a fanout directory, depending on how many notes the tree holds. The hook tries both spellings with `git cat-file -p` against the incoming notes object, and the reason this works at all is worth stating plainly: the objects a push brings in are written to a quarantine directory *before* any ref moves, and the hook's environment points at that quarantine with the repository's real object store as an alternate. So inside a `pre-receive` hook, the pushed commits and blobs are fully readable by hash — `git rev-parse`, `git cat-file` and `git log` all work on a tip that does not exist yet. [[hooks-and-policy]] is the module that goes through the hook contracts one at a time.

The second half is five comparisons and a loop, and each line stops a different lie.

The record's `commit` field has to equal the tip being pushed. The `tree` field has to say `clean`. The `workflow` field has to equal the blob the commit itself holds at `.github/workflows/ci.yml` — not a path, a hash — and that blob has to appear in the server's approved list. The `source` field has to equal the commit's own `src` tree. Then, for every test the policy marks `required`, the record must contain a result, and that result must be `pass`.

The loop ends with `done || exit 1` for a reason that bites everybody once: the `while` is the right-hand side of a pipe, so it runs in a subshell, and an `exit 1` inside it ends the subshell rather than the hook. Taking the pipeline's status and exiting on it is what makes the refusal stick.

Two inputs feed every one of those checks, and both of them are out of the pusher's reach. The first is the commit being pushed, which cannot be edited without becoming a different commit. The second is `ci-policy.txt`, which sits in the bare repository beside the hooks. A hook's working directory is the repository it is running in, so the policy is read with a plain `cat` or `grep` and no path — and, more to the point, it is not part of any push. A required-test list kept inside the project would be a list the pusher could shorten in the same commit whose tests it describes.

## The run

```console runnable
$ act push -W .github/workflows/ci.yml -P ubuntu-latest=ubuntu:24.04 -P self-hosted=-self-hosted --pull=false --bind --rm --env REPO="$PWD" 2>&1 | grep -E "Run Main|\| |Success - Main|Failure - Main|Job "
[ci/test] ⭐ Run Main nothing from the last run
[ci/test]   ✅  Success - Main nothing from the last run [23.176083ms]
[ci/test] ⭐ Run Main the suite
[ci/test]   | ok t-cli.sh
[ci/test]   | ok t-core.sh
[ci/test]   | ok t-report.sh
[ci/test]   | suite: 3 tests, 0 failures
[ci/test]   ✅  Success - Main the suite [31.787917ms]
[ci/test] 🏁  Job succeeded
[ci/build] ⭐ Run Main the artifact
[ci/build]   | build: dist/app.tar 5447777ace0d650c
[ci/build]   ✅  Success - Main the artifact [21.869333ms]
[ci/build] 🏁  Job succeeded
[ci/record] ⭐ Run Main what this run proved, and about what
[ci/record]   | record: attached to 3c3ecc054d3e
[ci/record]   | commit 3c3ecc054d3e7733d7771068b3a90c78822ba630
[ci/record]   | tree clean
[ci/record]   | workflow dac83f525d004ae1e087bcab71533e58bdc710b4
[ci/record]   | source 90a6802a37873ff3e5828e06428d7df5e9b0de9e
[ci/record]   | suite c8506c25fdd21a7d17ae096807bf5918d45151a7
[ci/record]   | artifact dist/app.tar sha256 5447777ace0d650ccdedb32a441043975350dea89df3149c23388a6187943b92
[ci/record]   | test t-cli.sh pass
[ci/record]   | test t-core.sh pass
[ci/record]   | test t-report.sh pass
[ci/record]   ✅  Success - Main what this run proved, and about what [7.992375ms]
[ci/record] 🏁  Job succeeded
```

Three jobs in order, and the recorder's output read back line by line in the log. The run's suite reports three tests and no failures; the build prints the first sixteen characters of the artifact's checksum; the record job prints the record it attached, starting with the twelve-character prefix of the commit it is about.

The `test` lines are in alphabetical order because the suite globs `tests/t-*.sh`, and that ordering is why the record is stable: two runs of the same commit produce the same record, byte for byte, as long as the verdicts agree.

## Where the record actually lives

```console runnable
$ git notes --ref=ci list
4029c240320dddc507b06d56509593e55031df2e 3c3ecc054d3e7733d7771068b3a90c78822ba630

$ git ls-tree refs/notes/ci
100644 blob 4029c240320dddc507b06d56509593e55031df2e	3c3ecc054d3e7733d7771068b3a90c78822ba630

$ git log --oneline refs/notes/ci
d2586c2 Notes added by 'git notes add'

$ git notes --ref=ci show HEAD | grep -E "^(commit|tree|workflow|source|suite) "
commit 3c3ecc054d3e7733d7771068b3a90c78822ba630
tree clean
workflow dac83f525d004ae1e087bcab71533e58bdc710b4
source 90a6802a37873ff3e5828e06428d7df5e9b0de9e
suite c8506c25fdd21a7d17ae096807bf5918d45151a7

$ git rev-parse HEAD HEAD:src HEAD:tests
3c3ecc054d3e7733d7771068b3a90c78822ba630
90a6802a37873ff3e5828e06428d7df5e9b0de9e
c8506c25fdd21a7d17ae096807bf5918d45151a7
```

`git notes list` prints one line per note: the blob holding the note, then the object it annotates. `git ls-tree` on the notes ref shows the same thing as git stores it — a tree whose single entry is a file named after the commit. The notes ref is an ordinary ref with ordinary commits behind it, which is why `git log` works on it and why pushing it is an ordinary ref update rather than a special protocol; [[refs-and-storage]] covers what a ref is and is not.

The last two commands are the point of the whole arrangement. The record's `source` and `suite` lines are the same hashes that `git rev-parse HEAD:src` and `git rev-parse HEAD:tests` print right now, from the commit, with no record involved. Nothing in the record is a name, a branch, a timestamp or a build number. It is all content, so there is nothing in it that can drift out from under the thing it describes.

## The artifact, built twice

```console runnable
$ ls -l dist ci-run.log
-rw-rw-rw- 1 root root   67 Oct 21 14:06 ci-run.log

dist:
total 12
-rw-rw-rw- 1 root root 10240 Oct 21 14:06 app.tar

$ sh tools/build.sh
build: dist/app.tar 5447777ace0d650c

$ sh tools/build.sh
build: dist/app.tar 5447777ace0d650c

$ sha256sum dist/app.tar
5447777ace0d650ccdedb32a441043975350dea89df3149c23388a6187943b92  dist/app.tar

$ git notes --ref=ci show HEAD | grep "^artifact "
artifact dist/app.tar sha256 5447777ace0d650ccdedb32a441043975350dea89df3149c23388a6187943b92
```

The files the run left behind belong to `root`, because the container that wrote them ran as root over a bind mount of this directory — with a permissive mode, which is the only reason the next two commands work at all from here.

Those two commands build the artifact twice and get the same sixteen characters, and `sha256sum` then matches the record's `artifact` line to the last character. That is not luck. `tools/build.sh` passes `--sort=name` so entries go in a fixed order, `--mtime` so every timestamp is the same constant, and `--owner=0 --group=0 --numeric-owner` so no user or group name from this machine ends up inside the archive. Without those, the same source would produce a different archive every time, and a checksum of it would record nothing more useful than the clock. An artifact hash in a provenance record is only worth having if the build is reproducible, and [[delivery]] is where building once and verifying afterwards gets its own module.

## The push the server refused, and the one it took

```console runnable
$ git push origin main
pre-push: the suite passed here
remote: gate: no status record came with this push        
To /home/learner/lab/testing-in-pipelines/attesting/origin.git
 ! [remote rejected] main -> main (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/testing-in-pipelines/attesting/origin.git'

$ git push origin main refs/notes/ci
pre-push: the suite passed here
remote: gate: accepted 3c3ecc054d3e on main        
remote: gate: pipeline dac83f525d00, source 90a6802a3787, 3 results        
To /home/learner/lab/testing-in-pipelines/attesting/origin.git
 * [new branch]      main -> main
 * [new reference]   refs/notes/ci -> refs/notes/ci
```

The first line of each push comes from this machine: the client hook ran the suite and let the push go. Then the server speaks, and the first push is rejected because it carried a branch and no record.

The second push names both refs, and the gate prints what it accepted: the commit, the pipeline blob, the source tree and the number of results it checked. Note the shape of the two `remote:` lines — that is the hook's standard output, relayed back over the connection, which is the only channel a server-side refusal has to explain itself in. A message nobody can read is a message that gets worked around.

## The commit nobody tested

```console runnable
$ git switch -c late
Switched to a new branch 'late'

$ printf "# The directory a release goes in.\n" >> src/core.sh; git commit -qam "a comment in the shared part"; git log --oneline -1
96442b9 a comment in the shared part

$ act push -W .github/workflows/ci.yml -P ubuntu-latest=ubuntu:24.04 -P self-hosted=-self-hosted --pull=false --bind --rm --env REPO="$PWD" 2>&1 | grep -E "\| (record:|commit |test )|Job "
[ci/test] 🏁  Job succeeded
[ci/build] 🏁  Job succeeded
[ci/record]   | record: attached to 96442b924278
[ci/record]   | commit 96442b924278ee04dfca3592afd9a1ff088032dd
[ci/record]   | test t-cli.sh pass
[ci/record]   | test t-core.sh pass
[ci/record]   | test t-report.sh pass
[ci/record] 🏁  Job succeeded

$ printf "# The one command this project has.\n" >> src/cli.sh; git commit -qam "and a comment in the command"; git log --oneline -2
15cecb2 and a comment in the command
96442b9 a comment in the shared part

$ git notes --ref=ci list
4029c240320dddc507b06d56509593e55031df2e 3c3ecc054d3e7733d7771068b3a90c78822ba630
d7c6fb4826b1047fde35b5e841e0573c2026b5c0 96442b924278ee04dfca3592afd9a1ff088032dd

$ git rev-parse HEAD HEAD~1
15cecb26021e444ca0a025b82f5048ff08ad9f8b
96442b924278ee04dfca3592afd9a1ff088032dd

$ git push origin late refs/notes/ci
pre-push: the suite passed here
remote: gate: no status record for 15cecb26021e on late        
To /home/learner/lab/testing-in-pipelines/attesting/origin.git
 ! [remote rejected] refs/notes/ci -> refs/notes/ci (pre-receive hook declined)
 ! [remote rejected] late -> late (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/testing-in-pipelines/attesting/origin.git'
```

This is the stale result, in its natural habitat. A branch, a commit, a run that records that commit honestly. Then one more commit — the kind nobody thinks to re-run anything for, a comment in a file.

Now there are two notes in the list, and `git rev-parse HEAD HEAD~1` shows why only one of them matters: the record is for the parent, and the tip is something nobody has tested. The gate says exactly that, naming the twelve characters it looked for and the branch it looked on.

Nothing here was dishonest. The run happened, the suite passed, the record is accurate about the commit it names. The claim is simply not about the thing being pushed, and a gate that checked for *a* green run instead of a green run *for this commit* would have let it through.

## The records that were never written

```console runnable
$ printf "# an edit nobody committed\n" >> src/report.sh; sh tools/record.sh ci-run.log; echo "record exit status $?"
record: the tree has changes that are not in the commit
record: refusing to claim a commit that was not what was tested
record exit status 1

$ git checkout -- src/report.sh; touch src/extra.sh; sh tools/record.sh ci-run.log; echo "record exit status $?"
record: there are files under src or tests that no commit holds
record: refusing to claim a commit that was not what was tested
record exit status 1

$ rm -f src/extra.sh; git status --porcelain --untracked-files=all
```

Two refusals, from the two checks at the top of the recorder. The first fires on an edit to a tracked file: the tests just ran against a tree that is not in `HEAD`, so no commit hash can stand for it. The second fires on a new file under `src` that no commit holds — invisible to `git diff`, which is why it needs its own question.

Neither of these is a hypothetical. A recording step that runs on the machine where the work happens will meet both of them regularly, and the failure mode without the checks is the worst kind: a record that names a commit, is accepted by every hash comparison the server makes, and describes a tree that only ever existed in one person's working directory.

The last command shows the tree clean again, so the rest of the lesson starts from a known state.

## A run with no evidence

```console runnable
$ git switch -q main; git log --oneline -1
3c3ecc0 the project, its suite and the pipeline that records what it proved

$ sed "s|tee ci-run.log|tee ../ci-run.log; ls ..|" .github/workflows/ci.yml > .github/workflows/stray.yml; grep -n "ci-run.log" .github/workflows/stray.yml
8:        run: rm -rf dist ci-run.log
12:          sh tools/suite.sh | tee ../ci-run.log; ls ..
27:          sh tools/record.sh ci-run.log

$ act push -W .github/workflows/stray.yml -P ubuntu-latest=ubuntu:24.04 -P self-hosted=-self-hosted --pull=false --bind --rm --env REPO="$PWD" 2>&1 | grep -E "Run Main|\| |Failure - Main|Job "
[ci/test] ⭐ Run Main nothing from the last run
[ci/test] ⭐ Run Main the suite
[ci/test]   | ok t-cli.sh
[ci/test]   | ok t-core.sh
[ci/test]   | ok t-report.sh
[ci/test]   | suite: 3 tests, 0 failures
[ci/test]   | ci-run.log
[ci/test]   | work
[ci/test] 🏁  Job succeeded
[ci/build] ⭐ Run Main the artifact
[ci/build]   | build: dist/app.tar 5447777ace0d650c
[ci/build] 🏁  Job succeeded
[ci/record] ⭐ Run Main what this run proved, and about what
[ci/record]   | record: no run log at ci-run.log
[ci/record]   | record: refusing to claim a run it has no evidence of
[ci/record]   ❌  Failure - Main what this run proved, and about what [2.833375ms]
[ci/record] 🏁  Job failed
Error: Job 'record' failed

$ ls -l ../ci-run.log
ls: cannot access '../ci-run.log': No such file or directory

$ rm -f .github/workflows/stray.yml; ls ..
origin.git
work
```

This section exists because the first version of this pipeline wrote its log one directory up, and that is a mistake worth seeing rather than being warned about.

The copy of the pipeline differs in a single place: the suite's output goes to `../ci-run.log`, and the step then lists the parent directory. Inside the container, that listing shows the log it just wrote and a directory called `work` — and nothing else. On the machine, the same parent holds `origin.git` and `work`. They are two different directories with the same name: `--bind` mounts the project directory into the container, so everything *above* it is the container's own filesystem, which `--rm` throws away when the job ends.

So the log goes somewhere real, the job succeeds, the artifact gets built, and the recorder finds nothing. It refuses, with the name of the file it wanted. The failure is loud and in the right place, which is the whole return on that third check. [[ci-fundamentals]] has the lesson on what a local run cannot prove; this is the smaller, more common version of the same problem — a local run proving something about a filesystem that will not exist in a minute.

## A test that fails, and a hook that only asks nicely

```console runnable
$ git switch -c bug
Switched to a new branch 'bug'

$ sed -i "s/%s entries/%s files/" src/report.sh; git commit -qam "report the count as files"; git log --oneline -1
aa977fe report the count as files

$ act push -W .github/workflows/ci.yml -P ubuntu-latest=ubuntu:24.04 -P self-hosted=-self-hosted --pull=false --bind --rm --env REPO="$PWD" 2>&1 | grep -E "Run Main|\| |Success - Main|Failure - Main|Job "
[ci/test] ⭐ Run Main nothing from the last run
[ci/test]   ✅  Success - Main nothing from the last run [21.827875ms]
[ci/test] ⭐ Run Main the suite
[ci/test]   | ok t-cli.sh
[ci/test]   | ok t-core.sh
[ci/test]   | not ok t-report.sh
[ci/test]   | suite: 3 tests, 1 failures
[ci/test]   ❌  Failure - Main the suite [24.625333ms]
[ci/test] 🏁  Job failed
[ci/record] ⭐ Run Main what this run proved, and about what
[ci/record]   | record: attached to aa977fec4db4
[ci/record]   | commit aa977fec4db40624100b431edb9976c5e488f2dc
[ci/record]   | tree clean
[ci/record]   | workflow dac83f525d004ae1e087bcab71533e58bdc710b4
[ci/record]   | source 1c49d78566af324b2d59c4b2d637cd04ebea1252
[ci/record]   | suite c8506c25fdd21a7d17ae096807bf5918d45151a7
[ci/record]   | artifact dist/app.tar missing
[ci/record]   | test t-cli.sh pass
[ci/record]   | test t-core.sh pass
[ci/record]   | test t-report.sh fail
[ci/record]   ✅  Success - Main what this run proved, and about what [6.607416ms]
[ci/record] 🏁  Job succeeded
Error: Job 'test' failed

$ git push origin bug refs/notes/ci
pre-push: the suite failed here, not pushing
error: failed to push some refs to '/home/learner/lab/testing-in-pipelines/attesting/origin.git'

$ git push --no-verify origin bug refs/notes/ci
remote: gate: the record says t-report.sh fail        
To /home/learner/lab/testing-in-pipelines/attesting/origin.git
 ! [remote rejected] refs/notes/ci -> refs/notes/ci (pre-receive hook declined)
 ! [remote rejected] bug -> bug (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/testing-in-pipelines/attesting/origin.git'
```

One word changed in `src/report.sh`, committed, and the run goes differently. The suite reports `not ok t-report.sh` and one failure, so the `test` job fails and `build` never runs. The record job still runs, because of `if: always()`, and this is where the two careful bits of the pipeline pay for themselves: the artifact line says `missing`, because the first step deleted last run's `dist` and nothing rebuilt it, and the verdict line says `fail`, because the recorder reads the suite's own output rather than the job's exit status.

Then two pushes. The first never reaches the network: the client hook runs the suite here, the suite fails here, and the push stops with the hook's own message. The second adds `--no-verify`, the client hook does not run, and the push goes out — where the server reads the record and refuses it by name, quoting the verdict back.

That pair is the whole relationship between the two hooks. A client hook is a convenience for the person pushing: it catches the obvious mistake before it costs a round trip, and it is one flag away from not existing. A receive hook is a rule, because it runs on a machine the pusher does not control. Any check that matters has to exist on the second machine, even when it also exists on the first.

## Three ways to claim the wrong commit

```console runnable
$ git switch -q main; git switch -c claim
Switched to a new branch 'claim'

$ printf "# usage: where | what\n" >> src/cli.sh; git commit -qam "a comment about the usage line"; git log --oneline -1
39ce8bd a comment about the usage line

$ git notes --ref=ci show main > ../claimed.txt; grep -E "^(commit|tree|source) " ../claimed.txt
commit 3c3ecc054d3e7733d7771068b3a90c78822ba630
tree clean
source 90a6802a37873ff3e5828e06428d7df5e9b0de9e

$ git notes --ref=ci add -f -F ../claimed.txt HEAD; git push origin claim refs/notes/ci
pre-push: the suite passed here
remote: gate: the record is for 3c3ecc054d3e, the push is 39ce8bd2be95        
To /home/learner/lab/testing-in-pipelines/attesting/origin.git
 ! [remote rejected] refs/notes/ci -> refs/notes/ci (pre-receive hook declined)
 ! [remote rejected] claim -> claim (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/testing-in-pipelines/attesting/origin.git'

$ sed -i "s/^commit .*/commit $(git rev-parse HEAD)/; s/^tree clean/tree dirty/" ../claimed.txt; git notes --ref=ci add -f -F ../claimed.txt HEAD; git push origin claim refs/notes/ci
Overwriting existing notes for object 39ce8bd2be953d46d4a16a459e0af12c862453e8
pre-push: the suite passed here
remote: gate: the record was made from a tree with uncommitted changes        
To /home/learner/lab/testing-in-pipelines/attesting/origin.git
 ! [remote rejected] refs/notes/ci -> refs/notes/ci (pre-receive hook declined)
 ! [remote rejected] claim -> claim (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/testing-in-pipelines/attesting/origin.git'

$ sed -i "s/^tree dirty/tree clean/" ../claimed.txt; git notes --ref=ci add -f -F ../claimed.txt HEAD; git push origin claim refs/notes/ci
Overwriting existing notes for object 39ce8bd2be953d46d4a16a459e0af12c862453e8
pre-push: the suite passed here
remote: gate: the record's source is not the source in this commit        
To /home/learner/lab/testing-in-pipelines/attesting/origin.git
 ! [remote rejected] refs/notes/ci -> refs/notes/ci (pre-receive hook declined)
 ! [remote rejected] claim -> claim (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/testing-in-pipelines/attesting/origin.git'
```

No pipeline runs in this section. A record is just text in a note, so here it is pasted onto a commit it has nothing to do with, and then edited to fit — which is precisely the attack each comparison in the gate was written against.

The first push copies the accepted record from `main` onto a new commit. The record still says which commit it is for, and that field does not match the tip, so the gate names both twelve-character prefixes and stops.

The second edits the `commit` line to the new tip — trivially done — and, for the sake of the experiment, also marks the tree as dirty. The identity check now passes and the next line catches it: a record that admits it was made from a tree with uncommitted changes is self-refuting, and the server does not have to work out what those changes were.

The third puts `tree clean` back, so the record now claims the right commit and a clean tree, and the gate falls through to the `source` comparison. The record was built from `main`, whose `src` tree hashes to one number; the commit being pushed has a comment added to `src/cli.sh` and hashes to another. Three one-line checks, three different lies, each caught by comparing the record against something the pusher could not forge without changing the commit itself.

## A test that is not there any more

```console runnable
$ git switch -q main; git switch -c short
Switched to a new branch 'short'

$ git rm -q tests/t-cli.sh; git commit -qm "drop the command test for now"; ls tests
t-core.sh
t-report.sh

$ act push -W .github/workflows/ci.yml -P ubuntu-latest=ubuntu:24.04 -P self-hosted=-self-hosted --pull=false --bind --rm --env REPO="$PWD" 2>&1 | grep -E "\| |Job "
[ci/test]   | ok t-core.sh
[ci/test]   | ok t-report.sh
[ci/test]   | suite: 2 tests, 0 failures
[ci/test] 🏁  Job succeeded
[ci/build]   | build: dist/app.tar 5447777ace0d650c
[ci/build] 🏁  Job succeeded
[ci/record]   | record: attached to 955b9d72e8d4
[ci/record]   | commit 955b9d72e8d477f0a084ce5a7263900d4704f9f2
[ci/record]   | tree clean
[ci/record]   | workflow dac83f525d004ae1e087bcab71533e58bdc710b4
[ci/record]   | source 90a6802a37873ff3e5828e06428d7df5e9b0de9e
[ci/record]   | suite 071c7dd06a4e1e23801bc52863981e7ed2a98377
[ci/record]   | artifact dist/app.tar sha256 5447777ace0d650ccdedb32a441043975350dea89df3149c23388a6187943b92
[ci/record]   | test t-core.sh pass
[ci/record]   | test t-report.sh pass
[ci/record] 🏁  Job succeeded

$ git rev-parse main:src HEAD:src
90a6802a37873ff3e5828e06428d7df5e9b0de9e
90a6802a37873ff3e5828e06428d7df5e9b0de9e

$ grep "^required " ../origin.git/ci-policy.txt
required t-core.sh
required t-report.sh
required t-cli.sh

$ git push origin short refs/notes/ci
pre-push: the suite passed here
remote: gate: required test t-cli.sh has no result in the record        
To /home/learner/lab/testing-in-pipelines/attesting/origin.git
 ! [remote rejected] refs/notes/ci -> refs/notes/ci (pre-receive hook declined)
 ! [remote rejected] short -> short (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/testing-in-pipelines/attesting/origin.git'
```

Here is the gap that a record of hashes, on its own, cannot see. The commit deletes `tests/t-cli.sh`. The suite finds two tests, both pass, and the run is green — genuinely green, with nothing dishonest anywhere in it. The record is accurate: two verdicts, because two tests ran.

And `git rev-parse main:src HEAD:src` prints the same hash twice. The source tree did not change at all, so a policy that pinned only the sources would have nothing to complain about. What notices is the server's list of required tests: the gate goes looking for a verdict for `t-cli.sh`, finds no line for it, and refuses. Absence is the hard thing to check, and the only way to check it is to keep the list of what must be present somewhere the push cannot touch.

## A pipeline that always says yes

```console runnable
$ git switch -q main; git switch -c quick
Switched to a new branch 'quick'

$ sed -i "s/| tee ci-run.log/| tee ci-run.log || true/" .github/workflows/ci.yml; git diff -U0 -- .github/workflows/ci.yml | tail -n 2
-          sh tools/suite.sh | tee ci-run.log
+          sh tools/suite.sh | tee ci-run.log || true

$ git commit -qam "let the suite step say what it likes"; git log --oneline -1
bb4ae8a let the suite step say what it likes

$ act push -W .github/workflows/ci.yml -P ubuntu-latest=ubuntu:24.04 -P self-hosted=-self-hosted --pull=false --bind --rm --env REPO="$PWD" 2>&1 | grep -E "\| (ok|not ok|suite:|record:|workflow )|Job "
[ci/test]   | ok t-cli.sh
[ci/test]   | ok t-core.sh
[ci/test]   | ok t-report.sh
[ci/test]   | suite: 3 tests, 0 failures
[ci/test] 🏁  Job succeeded
[ci/build] 🏁  Job succeeded
[ci/record]   | record: attached to bb4ae8aa3772
[ci/record]   | workflow 0bd53fd402713603d084693b3a5b63411acb50a1
[ci/record] 🏁  Job succeeded

$ git rev-parse HEAD:.github/workflows/ci.yml; grep "^workflow " ../origin.git/ci-policy.txt
0bd53fd402713603d084693b3a5b63411acb50a1
workflow dac83f525d004ae1e087bcab71533e58bdc710b4

$ git push origin quick refs/notes/ci
pre-push: the suite passed here
remote: gate: the pipeline 0bd53fd40271 is not on the approved list        
To /home/learner/lab/testing-in-pipelines/attesting/origin.git
 ! [remote rejected] refs/notes/ci -> refs/notes/ci (pre-receive hook declined)
 ! [remote rejected] quick -> quick (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/testing-in-pipelines/attesting/origin.git'
```

The edit is three characters long. `|| true` on the end of the suite step means the step exits 0 no matter what the suite printed, and the diff shows exactly that — a pipeline that cannot report a failure again.

On this commit the suite passes anyway, so the run is green and the record is three passes. The recorder is not fooled, though, and it is not trying to be: it writes down the blob of the pipeline that ran, and that blob is now a different number. The server compares it against the one line in its policy and refuses the push, naming the pipeline it does not recognise.

This is why the policy pins a hash and not a path. A path says where to look for the pipeline, which the push gets to decide. A hash says which pipeline, which the push cannot change without becoming a push the server rejects. Approving a new pipeline is then a deliberate act in the bare repository — somebody reads the diff and adds a line — rather than a side effect of committing a file.

## The one field no hash can check

```console runnable
$ git switch -q bug; git notes --ref=ci show HEAD | grep "^test "
test t-cli.sh pass
test t-core.sh pass
test t-report.sh fail

$ git notes --ref=ci show HEAD > ../forged.txt; sed -i "s/^test t-report.sh fail$/test t-report.sh pass/" ../forged.txt; git notes --ref=ci add -f -F ../forged.txt HEAD
Overwriting existing notes for object aa977fec4db40624100b431edb9976c5e488f2dc

$ git push --no-verify origin bug refs/notes/ci
remote: gate: accepted aa977fec4db4 on bug        
remote: gate: pipeline dac83f525d00, source 1c49d78566af, 3 results        
To /home/learner/lab/testing-in-pipelines/attesting/origin.git
   d2586c2..e07b1d4  refs/notes/ci -> refs/notes/ci
 * [new branch]      bug -> bug

$ git -C ../origin.git for-each-ref --format="%(refname) %(objectname:short)"
refs/heads/bug aa977fe
refs/heads/main 3c3ecc0
refs/notes/ci e07b1d4

$ git -C ../origin.git log --oneline -1 bug
aa977fe report the count as files

$ git -C ../origin.git notes --ref=ci show bug | grep "^test "
test t-cli.sh pass
test t-core.sh pass
test t-report.sh pass
```

Every field in the record except one is a hash of something inside the commit, and the gate re-derives all of them. The exceptions are the verdict lines. `test t-report.sh fail` is not a hash of anything; it is a sentence about something that happened, and the only evidence for it is that the recorder wrote it down.

So: take the real record of the failing commit, change one word, attach it with `-f`, push with `--no-verify`. The gate checks the commit — correct. The tree — clean. The pipeline — the approved blob. The source — the commit's own `src` tree. Every required test — three results, all `pass`. It accepts, prints the summary, and the bare repository now holds a branch whose tests fail and a record that says they passed.

That is not a flaw in the comparisons; it is the edge of what comparisons can do. Closing it takes something comparison cannot provide: the record has to be signed by whoever ran the pipeline, and the gate has to verify the signature against a key it already trusts — at which point editing a verdict breaks the signature instead of the gate's feelings. [[signing-and-releases]] is where that machinery lives, and it is the reason a hosted service does not send status through the pusher at all: the forge writes the status itself, so there is no step in between to edit.

Worth being precise about what the gate does buy, though, because it is more than it looks. It makes every accepted push name a commit, a pipeline and a source tree that are all consistent with each other. It makes a stale result impossible to pass off as a current one. It makes removing a required test a push-time refusal rather than a quiet loss of coverage. And it makes the remaining attack an explicit, deliberate forgery by somebody with push access — which is a different problem, with a different fix, and one you can see in the log afterwards.

The pipeline side of this course ends here: something ran, it passed, and now there is a way to prove which code it was about. [[delivery]] picks the thread up from the other end, with the artifact that record pinned: how it gets built once, versioned, promoted, verified by somebody who did not build it, and rolled back when the verification comes too late.
```task
id: prov-the-record-and-what-it-pins
title: What the record pins
goal: |
  `~/lab/testing-in-pipelines/attesting` holds the lab: a working repository in `work`, a bare `origin.git` beside it, and a three-job pipeline whose last job writes a status record into a note.

  Run the pipeline once and then read the record back out of the note rather than out of the log. Write three files in the lab directory:

  - `recorded.txt`: the record's `workflow` line, exactly as the note holds it;
  - `verdicts.txt`: how many `test` lines the record has;
  - `onnote.txt`: the object the note is attached to, and nothing else on the line.

  The run needs `-P ubuntu-latest=ubuntu:24.04 -P self-hosted=-self-hosted --pull=false --bind --rm`, and the recording job needs the path of the repository in `REPO`.
hints:
  - 'A machine job starts in an empty directory of the runner''s own, so the step is given the repository path rather than finding it.'
  - '`git notes --ref=ci show` takes any revision and prints the note attached to it.'
  - '`git notes --ref=ci list` prints the note object first and the object it annotates second.'
  - 'Counting matching lines is `grep -c`, which is a different question from printing them.'
checks:
  - name: The record pins the pipeline the commit holds
    run: 'cd /home/learner/lab/testing-in-pipelines/attesting/work && grep -c "^workflow $(git rev-parse HEAD:.github/workflows/ci.yml)$" ../recorded.txt'
    expect: "1"
  - name: One verdict for each test
    run: 'cd /home/learner/lab/testing-in-pipelines/attesting && cat verdicts.txt'
    expect: "3"
  - name: The note is attached to the commit that ran
    run: 'cd /home/learner/lab/testing-in-pipelines/attesting/work && [ "$(cat ../onnote.txt)" = "$(git rev-parse HEAD)" ] && echo on-the-commit || echo somewhere-else'
    expect: "on-the-commit"
  - name: And the record names the source tree in that commit
    run: 'cd /home/learner/lab/testing-in-pipelines/attesting/work && git notes --ref=ci show HEAD | grep -c "^source $(git rev-parse HEAD:src)$"'
    expect: "1"
setup: |
  PROV_DIR=/home/learner/lab/testing-in-pipelines/attesting
  @include shared/provenance-start.sh
solution: |
  D=/home/learner/lab/testing-in-pipelines/attesting
  cd $D/work
  act push -W .github/workflows/ci.yml -P ubuntu-latest=ubuntu:24.04 -P self-hosted=-self-hosted --pull=false --bind --rm --env REPO="$PWD" > $D/run.log 2>&1
  git notes --ref=ci show HEAD | grep "^workflow " > $D/recorded.txt
  git notes --ref=ci show HEAD | grep -c "^test " > $D/verdicts.txt
  git notes --ref=ci list | cut -d" " -f2 > $D/onnote.txt
```
```task
id: prov-the-push-that-carried-nothing
title: The push that carried no record
goal: |
  `~/lab/testing-in-pipelines/claiming` holds the same lab, and the bare `origin.git` beside `work` has a `pre-receive` hook and a policy file of its own.

  Run the pipeline, then try to push `main` on its own, and then push it again with the record. Keep both answers from the server:

  - `refused.txt`: everything the first push printed, server messages included;
  - `accepted.txt`: everything the second one printed.

  The second push has to name both refs in the same command, because a record that arrives after the branch arrives too late to be read.
hints:
  - 'A push prints the remote''s messages on standard error, so both streams have to go into the file.'
  - 'The record lives on `refs/notes/ci`, and a push can name more than one ref.'
  - 'The hook reads what this push is bringing, not what the pusher did earlier.'
  - 'Nothing needs to be edited in `origin.git`; the point is to read what it says.'
checks:
  - name: The branch on its own was refused
    run: 'cd /home/learner/lab/testing-in-pipelines/claiming && grep -c "gate: no status record came with this push" refused.txt'
    expect: "1"
  - name: The branch and the record together were accepted
    run: 'cd /home/learner/lab/testing-in-pipelines/claiming && grep -c "gate: accepted " accepted.txt'
    expect: "1"
  - name: The server now holds that commit
    run: 'cd /home/learner/lab/testing-in-pipelines/claiming/work && [ "$(git -C ../origin.git rev-parse main)" = "$(git rev-parse HEAD)" ] && echo arrived || echo not-there'
    expect: "arrived"
  - name: And the record came with it
    run: 'cd /home/learner/lab/testing-in-pipelines/claiming/work && git -C ../origin.git notes --ref=ci show main | grep -c "^test "'
    expect: "3"
setup: |
  PROV_DIR=/home/learner/lab/testing-in-pipelines/claiming
  @include shared/provenance-start.sh
solution: |
  D=/home/learner/lab/testing-in-pipelines/claiming
  cd $D/work
  act push -W .github/workflows/ci.yml -P ubuntu-latest=ubuntu:24.04 -P self-hosted=-self-hosted --pull=false --bind --rm --env REPO="$PWD" > $D/run.log 2>&1
  git push origin main > $D/refused.txt 2>&1
  git push origin main refs/notes/ci > $D/accepted.txt 2>&1
```
```task
id: prov-the-commit-nobody-tested
title: The commit the run never saw
goal: |
  `~/lab/testing-in-pipelines/staling` holds the same lab again.

  Make a branch called `late`, commit a change to `src/core.sh`, and run the pipeline so that commit gets a record. Then commit something else — anything — and try to push the branch with the record. Keep two files in the lab directory:

  - `rejected.txt`: everything that push printed;
  - `records.txt`: the commit the one note is attached to, on a line of its own.

  Leave the branch where it is afterwards; the state is part of the answer.
hints:
  - 'The record is written by the run, so the second commit has to come after it.'
  - 'The server names the commit it went looking for, in twelve characters.'
  - 'The suite has nothing to do with this refusal: it still passes on the tip.'
  - '`git notes --ref=ci list` prints the annotated object as its second field.'
checks:
  - name: The gate named the commit being pushed
    run: 'cd /home/learner/lab/testing-in-pipelines/staling/work && grep -c "gate: no status record for $(git rev-parse HEAD | cut -c1-12) on late" ../rejected.txt'
    expect: "1"
  - name: The record it found is for the parent
    run: 'cd /home/learner/lab/testing-in-pipelines/staling/work && [ "$(cat ../records.txt)" = "$(git rev-parse HEAD~1)" ] && echo the-parent || echo elsewhere'
    expect: "the-parent"
  - name: Nothing of the branch reached the server
    run: 'cd /home/learner/lab/testing-in-pipelines/staling/work && [ "$(git branch --show-current)" = late ] && git -C ../origin.git for-each-ref --format="%(refname)" refs/heads | grep -c late'
    expect: "0"
  - name: And the tests pass on the tip all the same
    run: 'cd /home/learner/lab/testing-in-pipelines/staling/work && [ "$(git rev-list --count HEAD)" = 3 ] && sh tools/suite.sh | tail -n 1'
    expect: "suite: 3 tests, 0 failures"
setup: |
  PROV_DIR=/home/learner/lab/testing-in-pipelines/staling
  @include shared/provenance-start.sh
solution: |
  D=/home/learner/lab/testing-in-pipelines/staling
  cd $D/work
  git switch -c late
  printf "# The directory a release goes in.\n" >> src/core.sh
  git commit -qam "a comment in the shared part"
  act push -W .github/workflows/ci.yml -P ubuntu-latest=ubuntu:24.04 -P self-hosted=-self-hosted --pull=false --bind --rm --env REPO="$PWD" > $D/run.log 2>&1
  printf "# The one command this project has.\n" >> src/cli.sh
  git commit -qam "and a comment in the command"
  git push origin late refs/notes/ci > $D/rejected.txt 2>&1
  git notes --ref=ci list | cut -d" " -f2 > $D/records.txt
```
```task
id: prov-the-required-test-that-vanished
title: The required test that vanished
goal: |
  `~/lab/testing-in-pipelines/demanding` holds the same lab, and `origin.git/ci-policy.txt` lists the tests this project insists on.

  On a branch called `short`, delete `tests/t-cli.sh`, commit, and run the pipeline — it will be green, because the test that is gone cannot fail. Then try to push the branch with its record, and keep everything that push printed in `rejected.txt` in the lab directory.

  Do not change anything under `src`, and do not touch the policy file: the point is which of the two notices.
hints:
  - '`git rm` removes the file and stages the removal in one step.'
  - 'A suite that globs its tests finds fewer of them; it does not fail.'
  - 'The record only ever mentions tests that ran.'
  - 'The policy is in the bare repository, which is exactly why a push cannot shorten it.'
checks:
  - name: The gate wanted a result for the test that is gone
    run: 'cd /home/learner/lab/testing-in-pipelines/demanding && grep -c "gate: required test t-cli.sh has no result in the record" rejected.txt'
    expect: "1"
  - name: The record has one verdict for each test that ran
    run: 'cd /home/learner/lab/testing-in-pipelines/demanding/work && git notes --ref=ci show HEAD | grep -c "^test "'
    expect: "2"
  - name: The tests changed and the sources did not
    run: 'cd /home/learner/lab/testing-in-pipelines/demanding/work && [ "$(git rev-parse HEAD:tests)" != "$(git rev-parse main:tests)" ] && [ "$(git rev-parse HEAD:src)" = "$(git rev-parse main:src)" ] && echo only-the-tests-changed || echo no'
    expect: "only-the-tests-changed"
  - name: And nothing reached the server
    run: 'cd /home/learner/lab/testing-in-pipelines/demanding/work && [ "$(git branch --show-current)" = short ] && git -C ../origin.git for-each-ref --format="%(refname)" refs/heads | grep -c short'
    expect: "0"
setup: |
  PROV_DIR=/home/learner/lab/testing-in-pipelines/demanding
  @include shared/provenance-start.sh
solution: |
  D=/home/learner/lab/testing-in-pipelines/demanding
  cd $D/work
  git switch -c short
  git rm -q tests/t-cli.sh
  git commit -qm "drop the command test for now"
  act push -W .github/workflows/ci.yml -P ubuntu-latest=ubuntu:24.04 -P self-hosted=-self-hosted --pull=false --bind --rm --env REPO="$PWD" > $D/run.log 2>&1
  git push origin short refs/notes/ci > $D/rejected.txt 2>&1 || true
```
```quiz
id: prov-why-a-note
question: "The recorder writes its record into `refs/notes/ci` instead of adding a `ci-record.txt` to the commit it describes. What goes wrong with the second arrangement?"
options:
  - id: a
    text: "A record of a commit cannot be inside that commit: adding the file changes the tree, which changes the commit, so the record would name a commit that does not exist and the hashes it pinned would be the previous one's"
    correct: true
  - id: b
    text: "Nothing goes wrong, but notes compress better, so a repository with a record per commit stays smaller than one with a file per commit"
  - id: c
    text: "A committed file cannot be read by a `pre-receive` hook, because the hook runs before the objects of the push are available, whereas a note is sent ahead of the branch"
  - id: d
    text: "The pipeline runs on a detached checkout, so it has no branch to commit the record onto, and a note is the only thing that can be written without one"
explanation: |
  This is the ordinary chicken-and-egg of self-description, and it has a sharp edge here because every field in the record is a hash. Commit, run the suite, write the result into the tree, commit again — and the second commit's hash is not the one the record names, its `source` tree may well be the same but its `commit` line is now wrong, and the commit that was actually tested is the parent. A note sidesteps all of it: `refs/notes/ci` holds a tree of blobs named after commit ids, so the record points at the commit from outside and the commit stays exactly the thing that was tested. Answer **b** invents a size argument for a decision about correctness. Answer **c** is backwards — the hook can read everything the push brought, committed files included, because the objects land in a quarantine the hook can see. Answer **d** describes a hosted checkout, and in any case a record on a detached HEAD would still change the commit it describes.
```
```quiz
id: prov-what-the-hook-can-read
question: "The `pre-receive` hook runs `git rev-parse` and `git cat-file` against the tip being pushed and against the incoming note, and both work — before any ref has moved. Why?"
options:
  - id: a
    text: "The objects of a push are written into a quarantine directory first, and the hook's environment points at that directory with the repository's real object store as an alternate, so every pushed object is readable by hash while the ref updates are still proposals"
    correct: true
  - id: b
    text: "Git applies the ref updates first and rolls them back if the hook refuses, so during the hook the branch really does point at the new commit"
  - id: c
    text: "The hook reads the objects out of the pack file on its standard input, which is why it has to consume standard input before running any `git` command"
  - id: d
    text: "`pre-receive` runs on the client with the server's repository mounted, so the objects it reads are still the local ones"
explanation: |
  Quarantine is the whole reason a server-side check can be useful. The receiving side unpacks what the push sent into a temporary object directory, sets the environment so that `git` commands see that directory plus the repository's own objects, and only migrates the objects in if the hooks agree and the refs update. From inside the hook that is indistinguishable from the objects being present: `git rev-parse <tip>:src`, `git cat-file -p <notes>:<commit>` and `git log -1 <tip>` all answer normally. Answer **b** would make a refusal a rollback, which is not how receive works — nothing is visible to anyone else until the hook has had its say. Answer **c** confuses the ref lines on standard input, which the hook does read, with the objects, which arrive separately. Answer **d** has the two machines the wrong way round, and the distinction matters: the hook is valuable precisely because it runs where the pusher is not.
```
```quiz
id: prov-the-pipeline-that-always-passes
question: "A commit adds `|| true` to the end of the step that runs the suite. The run is green, the record is honest, and the server refuses the push. Which check caught it, and what would have missed it?"
options:
  - id: a
    text: "The record pinned the blob of the pipeline that ran, and the server's policy names the one blob it approves, so a changed pipeline is a changed hash; a policy that named the path `.github/workflows/ci.yml` instead would have matched the edited file happily"
    correct: true
  - id: b
    text: "The verdict lines caught it: a step that cannot fail produces no `ok` lines, so the record had no results for the required tests"
  - id: c
    text: "The source tree hash caught it, because the workflow file lives in the repository and so changing it changes the tree the record pins"
  - id: d
    text: "Nothing caught it on this push; the refusal came from the client hook, which ran the real suite and noticed the step had been neutered"
explanation: |
  Pinning the pipeline by content is what makes the rest of the record mean anything: a record is only as trustworthy as the thing that wrote it, so the server has to know which pipeline that was. The recorder cooperates without being asked to police anything — it writes down `git rev-parse HEAD:.github/workflows/ci.yml`, which is the blob as the commit holds it — and the edited file hashes to a different number than the one line in `ci-policy.txt`. Approving the new pipeline is then a deliberate edit in the bare repository, by somebody who read the diff. Answer **b** misreads the trick: the suite still ran and still printed its `ok` lines; the `|| true` only hides a failure, and on this commit there was none to hide. Answer **c** is a plausible-sounding mistake — the `source` line pins `HEAD:src`, which does not contain the workflow file at all. Answer **d** credits the client hook with a check it cannot make, and `--no-verify` would remove it anyway.
```
```quiz
id: prov-the-field-no-hash-checks
question: "Taking a real record whose verdict says `fail`, changing that one word to `pass`, and pushing with `--no-verify` is accepted by the gate. What does that say about the design?"
options:
  - id: a
    text: "Every other field is a hash the server re-derives from the commit, but a verdict is a claim about an event, so comparison cannot check it; closing the hole needs the record signed by whoever ran it and the signature verified against a key the server already trusts"
    correct: true
  - id: b
    text: "The gate has a bug: comparing the record's verdicts against the suite's output in the run log would catch the edit without any signing"
  - id: c
    text: "It says notes are the wrong carrier, because anyone can rewrite a note; a record pushed as a file in the commit could not be edited after the fact"
  - id: d
    text: "It says the required-test list is in the wrong place: if the list lived in the project next to the tests, the gate could have recomputed the verdicts itself"
explanation: |
  There are two kinds of field in that record and they have completely different strength. A hash of something in the commit is self-checking: the server recomputes it and a forgery has to change the commit, which makes it a different commit. A verdict is testimony — the only evidence that `t-report.sh` failed is that the recorder said so — and no amount of comparing can turn testimony into proof. What can is a signature over the record from the identity that ran the pipeline, which is why real provenance formats are signed envelopes rather than text files, and why a hosted service writes the status itself instead of accepting one from the pusher. Answer **b** proposes comparing against a log the pusher also controls, which moves the forgery rather than stopping it. Answer **c** would give the editor the same freedom one commit earlier, and costs the record its subject into the bargain. Answer **d** asks the server to re-run the tests, which is a different design — a reasonable one — and not something a comparison of records can do.
```
