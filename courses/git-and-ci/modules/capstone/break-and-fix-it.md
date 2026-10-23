---
id: break-and-fix-it
title: "Break it and fix it"
summary: "Three things are wrong at the same time: `main` is red, the commit that made it red is a merge of two changes that were each green on their own, and production is serving an image no release claims. This lesson reads the failing run instead of guessing at it, finds the bad merge with `git bisect run`, takes a `git revert` of that merge back through the review gate the project insists on, points production at the digest the release note records, and then ships the repair as `v0.1.1`."
minutes: 120
objectives:
  - "Read a failing `act` run down to the script the step actually ran"
  - "Select one job with `-j` and see the plan `--verbose` prints"
  - "Find a bad commit with `git bisect run` and a command that exits 0 or 1"
  - "Recognise a semantic conflict: two changes that pass alone and fail together"
  - "Revert a merge with `git revert -m 1`, and say what came back out"
  - "Get a repair through a gate that refuses plain commits on `main`"
  - "Repair a deployment from the release note rather than from the registry"
  - "Release the repair, and prove both environments serve what a release claims"
sources:
  - title: "git-bisect"
    url: https://git-scm.com/docs/git-bisect
  - title: "git-revert"
    url: https://git-scm.com/docs/git-revert
  - title: "git-branch"
    url: https://git-scm.com/docs/git-branch
  - title: "act: usage"
    url: https://nektosact.com/usage/index.html
resources:
  - title: "Pro Git: debugging with Git"
    url: https://git-scm.com/book/en/v2/Git-Tools-Debugging-with-Git
    kind: book
    note: "Blame and bisect, in the order you reach for them. The chapter behind the search in this lesson."
  - title: "Semantic conflict"
    url: https://martinfowler.com/bliki/SemanticConflict.html
    kind: article
    note: "The name for what the bad merge in this lesson is: no textual conflict, two changes that cannot both be right. Three paragraphs, and worth them."
  - title: "git-rerere"
    url: https://git-scm.com/docs/git-rerere
    kind: reference
    note: "Not used here, but the next thing you will want when a conflict resolution has to be repeated. Read it after this lesson, while the merge is fresh."
---

The project ships. It has a signed release, a release note that says which image that release published, two environments pointing at digests, a pipeline that runs on every push and a `pre-receive` hook that will not let `main` move except by a reviewed merge with green evidence.

And it is broken in three places at once.

That is the normal case. Nothing in this lesson is a trick: every one of the three failures was produced by somebody doing something reasonable. Two contributors each wrote a change that passed on its own. Somebody rebuilt a release to get a fresh image and pointed an environment at it by hand. The pipeline was never run on `main` after the second merge, so nobody found out.

Repairing it is four separate pieces of work, and they go in this order: find out what is failing and why, find out which commit made it fail, get the repair in through the same gate every other change goes through, and then make the deployment say something true again. The tools are the ones you already have — `act` from [[github-actions]], `git bisect` from [[debugging-and-automation]], `git revert` from [[undo-and-recovery]], and the hook from [[hooks-and-policy]] — but this is the first time they are pointed at a project you did not break on purpose.

## What the lab starts with

`~/lab/capstone/fixing` is the project at the end of the previous lesson, plus two more merges.

```console runnable
$ git log --oneline --graph -7
*   aa2acb2 merge: demand a page of one line
|\  
| * 6960d61 test: refuse an empty page
| * 8ca7b50 test: demand a page of one line
* |   d5a3182 merge: show the build on the page
|\ \  
| |/  
|/|   
| * 7a78dce feat: name the server on the build line
| * c999fdc feat: show the build on the page
|/  
*   3cebaad merge: a health endpoint the deployment can probe
|\  

$ cat VERSION; git status --short --branch
0.1.0
## main...origin/main

$ git tag; sh tools/released.sh v0.1.0
v0.1.0
released: v0.1.0 is 3cebaad88f16, 127.0.0.1:5001/yard/app at sha256:b478d25a313aea8504aa475791fffcabdfcd99f9d9a29965833714b5ffd9770b
```

Read the graph from the bottom. The commit at the bottom is the merge the release was cut from: `v0.1.0` names it, and the release note says which image was published from it. Above it, two contributions went in. The first added a second line to the page. The second added assertions to the test.

`main` and `origin/main` agree, so nothing here is a local mess waiting to be pushed — whatever is wrong is wrong at the origin too. `VERSION` still says 0.1.0, which is a fact worth keeping: the last two merges changed the project without changing what it would call itself if it were released again.

```console runnable
$ sh tools/deployed.sh staging
deployed: staging serves sha256:b478d25a313aea8504aa475791fffcabdfcd99f9d9a29965833714b5ffd9770b, which is v0.1.0 from 3cebaad88f16

$ sh tools/deployed.sh production
deployed: production serves sha256:646dc4359dcbf8130f7ced328d93c1210013b39484f24f95e4deb79566a1b1e2, and no release recorded here claims it
```

`tools/deployed.sh` reads the digest an environment's tag points at and looks for a release note that claims it. Staging is fine: it serves the digest the release note for `v0.1.0` records, and the script can name the release and the commit. Production is not. The digest it serves is one no release in this repository claims, and the script exits 1 to say so.

That is the whole of what you know about production: not that it is wrong, only that nothing in the project's own records accounts for it. An image that no release claims might be identical in every byte that matters, or it might be anything at all. There is no way to tell from here, which is the point.

## The run nobody made

`main` has moved twice since the last pipeline run. Make the event and run the workflow.

```console runnable
$ sh tools/event.sh
event: events/push-aa2acb2e8ec0.json says aa2acb2e8ec0 on main

$ act push -W .github/workflows/ci.yml --eventpath events/push.json -P self-hosted=-self-hosted --env REPO=$PWD 2>&1 | grep -E "pipeline:|status:|test:|Job succeeded|Job failed|Error:"
[ci/lint]   | pipeline: testing aa2acb2e8ec0 on main
[ci/lint]   | status: lint on aa2acb2e8ec0 is success
[ci/lint] 🏁  Job succeeded
[ci/test]   | pipeline: testing aa2acb2e8ec0 on main
[ci/test]   | status: test on aa2acb2e8ec0 is failure
[ci/test]   | test: the page is one line, and this one is 2
[ci/test] 🏁  Job failed
Error: Job 'test' failed
```

`tools/event.sh` writes the push event for `HEAD` and the current branch into `events/`, the way [[github-actions]] showed: `act` needs a payload to tell the workflow which commit the run is about, and the project's own `tools/event-sha.sh` reads it back out inside the job.

The run gets through `lint` and stops in `test`. The lines to read are the project's own, not act's: the pipeline printed which commit it is testing, `tools/status.sh` recorded a conclusion of failure for the test check, and the test itself printed the reason — the page is one line, and this one is two. Then act prints that the job failed, and `Error: Job 'test' failed` with a non-zero exit status for the run as a whole.

`build` and `scan` never ran at all. Each job in this workflow names the one before it with `needs:`, so a failure in `test` means the jobs after it are not attempted — which is why the statuses that got recorded are only two.

```console runnable
$ sh tools/statuses.sh HEAD
aa2acb2e8ec0
  lint  success lint: 24 scripts parse, 4 proposals are valid JSON, the base image is pinned, VERSION is 0.1.0
  test  failure test: the page is one line, and this one is 2

$ cat logs/test-$(git rev-parse --short=12 HEAD).log
test: the page is one line, and this one is 2

$ sh tools/require.sh HEAD
require: test on aa2acb2e8ec0 concluded failure
```

`tools/statuses.sh` lists every check recorded against one commit: `lint` succeeded with its summary line, `test` failed with the test's own message. The log the job kept is in `logs/`, named after the twelve-character commit id, and it holds exactly the one line the test printed. And `tools/require.sh` — the gate the hook calls through `tools/evidence.sh` — refuses, naming the check and the conclusion it found rather than the absence of one.

This is the state the project is in: `main` is red, and the origin would refuse to release it.

## Reading the run instead of guessing at it

The failure line names a symptom. Before going after the commit that caused it, get the whole run into view: which jobs act planned, and what it actually executed.

```console runnable
$ act push -W .github/workflows/ci.yml --eventpath events/push.json -P self-hosted=-self-hosted --env REPO=$PWD -j test --verbose > logs/verbose.log 2>&1

$ grep -E "Preparing plan|Planning job|Stages Runs" logs/verbose.log
time="2026-10-21T19:04:36Z" level=debug msg="Preparing plan with a job: test"
time="2026-10-21T19:04:36Z" level=debug msg="Planning job: test"
time="2026-10-21T19:04:36Z" level=debug msg="Stages Runs: [lint]"
time="2026-10-21T19:04:36Z" level=debug msg="Stages Runs: [test]"

$ grep -c "DEBUG" logs/verbose.log
60
```

Two flags do that. `-j test` selects one job by name, and `--verbose` turns on act's debug logging. The output is long enough to be worth a file rather than a terminal, so it goes to `logs/verbose.log`, and act still exits 1 because the job it ran still failed.

The plan lines are the first thing to read. Act prepared a plan with one job, planned `test`, and then produced two stages: one that runs `lint` and one that runs `test`. Selecting a job with `-j` does not mean running only that job — act brings in what the job needs, in dependency order, which is why the red run earlier printed `lint` first too.

The last command counts the lines act tagged as debug, and that is what the rest of the file is: act's own bookkeeping — which workflow it read, which event it filtered on, what the job's fields evaluated to, which environment variables it set for the step. None of it is interesting until something does not behave, and all of it is there when something does.

```console runnable
$ grep -n "Wrote command" logs/verbose.log
63:[ci/lint] [DEBUG] Wrote command 
88:[ci/lint] [DEBUG] Wrote command 
152:[ci/test] [DEBUG] Wrote command 
177:[ci/test] [DEBUG] Wrote command 

$ sed -n "/if sh tools\/test.sh/,+4p" logs/verbose.log
if sh tools/test.sh "$(cat VERSION)" "$s" > "logs/test-$s.log" 2>&1; then c=success; else c=failure; fi
sh tools/status.sh "$SHA" test "$c" "$(tail -n 1 "logs/test-$s.log")"
cat "logs/test-$s.log"
[ "$c" = success ]
```

This is the part worth remembering. A `run:` block in a workflow is not interpreted by act line by line: act writes the whole block to a file and runs that file. The debug log says so four times for this run — twice per job, once per step — and the second of the `test` job's two is the step that failed.

Read the script back and the failure stops being act's. The step makes `logs/`, shortens the commit id, runs `tools/test.sh` with the version and that id while redirecting both streams into a log file, records a conclusion with `tools/status.sh`, prints the log, and ends with a test of the conclusion variable. That last line is the step's exit status, and therefore the job's. Nothing about the failure belongs to the runner: the project's own test said no, and the step faithfully reported it.

## Which commit broke it

The test fails on `main`. It passed on the commit `v0.1.0` names, because that is what the release was built and tested from. Somewhere in between is a commit where it changed, and `git bisect` finds it by halving the range.

```console runnable
$ git bisect start main v0.1.0
Bisecting: 2 revisions left to test after this (roughly 2 steps)
[d5a3182cfd130c8e9895feb4fca84c95d465cf23] merge: show the build on the page

$ git bisect run sh -c 'sh tools/test.sh $(cat VERSION) $(git rev-parse --short=12 HEAD)'
running 'sh' '-c' 'sh tools/test.sh $(cat VERSION) $(git rev-parse --short=12 HEAD)'
test: the page renders to [app 0.1.0 d5a3182cfd13 build d5a3182cfd13 on nginx ] and the health page says ok
Bisecting: 0 revisions left to test after this (roughly 1 step)
[6960d610d91830409b074e5e233a83499257d933] test: refuse an empty page
running 'sh' '-c' 'sh tools/test.sh $(cat VERSION) $(git rev-parse --short=12 HEAD)'
test: the page renders to [app 0.1.0 6960d610d918 ] and the health page says ok
aa2acb2e8ec0e2a88710f5e972f521f9aaacc56f is the first bad commit
commit aa2acb2e8ec0e2a88710f5e972f521f9aaacc56f
Merge: d5a3182 6960d61
Author: Day Baker <day@yard.example>
Date:   Wed Oct 21 19:04:36 2026 +0000

    merge: demand a page of one line

 proposals/day-page-shape.json | 8 ++++++++
 tools/test.sh                 | 8 ++++++++
 2 files changed, 16 insertions(+)
 create mode 100644 proposals/day-page-shape.json
bisect found first bad commit
```

`git bisect start main v0.1.0` gives git a bad commit and a good one, in that order, and git checks out something in the middle — here the first merge, with two revisions left to test.

`git bisect run` then does the rest. It takes a command, runs it at every commit it checks out, and reads the exit status: zero means good, non-zero means bad. The command here is the project's own test, with the arguments the pipeline gives it — the version from the tree and the short id of whatever commit bisect has checked out. Writing it as `sh -c` with the substitutions inside single quotes matters: they have to be evaluated at each commit, not once when you type the line.

Two verdicts come back, both good: the first merge renders the two-line page and passes, and the tip of the second contribution renders the one-line page and passes. With both of those good and `main` bad, only one commit is left, and git names it: the first bad commit is the second merge.

```console runnable
$ git bisect log
# bad: [aa2acb2e8ec0e2a88710f5e972f521f9aaacc56f] merge: demand a page of one line
# good: [3cebaad88f1692491d975c6c1434a3f3fd8b1c49] merge: a health endpoint the deployment can probe
git bisect start 'main' 'v0.1.0'
# good: [d5a3182cfd130c8e9895feb4fca84c95d465cf23] merge: show the build on the page
git bisect good d5a3182cfd130c8e9895feb4fca84c95d465cf23
# good: [6960d610d91830409b074e5e233a83499257d933] test: refuse an empty page
git bisect good 6960d610d91830409b074e5e233a83499257d933
# first bad commit: [aa2acb2e8ec0e2a88710f5e972f521f9aaacc56f] merge: demand a page of one line

$ git bisect reset
Previous HEAD position was 6960d61 test: refuse an empty page
Switched to branch 'main'
Your branch is up to date with 'origin/main'.
```

`git bisect log` prints the search as a script. The two comment lines at the top are the endpoints you gave it, then the verdicts in the order they were reached, then the conclusion. That log can be fed back to `git bisect replay`, which is how a bisect gets shared with somebody else or re-run after you realise you tested the wrong thing.

`git bisect reset` ends the search and puts you back on the branch you started from. Leave a bisect running and your clone sits on a detached HEAD in the middle of history, which is a confusing place to start work.

```console runnable
$ bad=$(git rev-parse main); git show -s --format="%h %s%nparents: %p" $bad
aa2acb2 merge: demand a page of one line
parents: d5a3182 6960d61

$ git log --format="%h %s" -1 $bad^1; git log --format="%h %s" -1 $bad^2
d5a3182 merge: show the build on the page
6960d61 test: refuse an empty page
```

The first bad commit has two parents, which tells you everything about the shape of this failure. A merge commit introduces no changes of its own — git builds its tree from the two sides — so there is no patch to read and no author to ask. Both parents are good. Their combination is not.

```console runnable
$ git show $bad^1:src/index.html.in
app @VERSION@ @REVISION@
build @REVISION@ on nginx

$ git show $bad^2:src/index.html.in
app @VERSION@ @REVISION@

$ git diff $bad^1 $bad -- tools/test.sh
diff --git a/tools/test.sh b/tools/test.sh
index 95d2736..8818671 100755
--- a/tools/test.sh
+++ b/tools/test.sh
@@ -14,8 +14,16 @@ if ! grep -q "^app $v $r\$" "$t/index.html"; then
 	printf 'test: the page does not say the version and revision it was built from: %s\n' "$(tr '\n' ' ' < "$t/index.html")"
 	exit 1
 fi
+if [ "$(wc -l < "$t/index.html")" -ne 1 ]; then
+	printf 'test: the page is one line, and this one is %s\n' "$(wc -l < "$t/index.html")"
+	exit 1
+fi
 if [ "$(cat src/health.html)" != ok ]; then
 	printf 'test: the health page must be exactly ok, and it says [%s]\n' "$(cat src/health.html)"
 	exit 1
 fi
+if [ ! -s "$t/index.html" ]; then
+	printf 'test: the page is empty\n'
+	exit 1
+fi
 printf 'test: the page renders to [%s] and the health page says ok\n' "$(tr '\n' ' ' < "$t/index.html")"
```

There it is. The first parent's page is two lines: the application line and a build line naming the server. The second parent's page is one line, because that contribution was cut from the release rather than from `main` and never saw the first change. And the test that came in with it asserts that the rendered page is exactly one line.

Neither side is wrong on its own, and git had nothing to complain about: the two changes touch different files, so the merge was clean. This is a semantic conflict — the merge is textually fine and behaviourally broken — and it is the reason the merge, not either contribution, is the first bad commit. The `ort` strategy from [[merge-engine]] resolves text. Nothing resolves meaning.

Note what the diff of the merge against its first parent shows: the merge brought in both of the second contribution's assertions, the one-line rule and the empty-page rule. Only the first of them is a problem.

## The repair, and the gate it has to go through

Two changes cannot both be right, so one of them has to go. The project's call here is to keep the page and take the test back out: the page change was reviewed and merged first, the shape assertion was written against a page that no longer existed, and whoever wants that assertion can propose it again against the page as it is. Reverting the merge is how you say that in git.

```console runnable
$ git revert --no-edit -m 1 $bad
[main 9f7c17d] Revert "merge: demand a page of one line"
 Date: Wed Oct 21 19:04:36 2026 +0000
 2 files changed, 16 deletions(-)
 delete mode 100644 proposals/day-page-shape.json

$ git diff --stat HEAD^ HEAD
 proposals/day-page-shape.json | 8 --------
 tools/test.sh                 | 8 --------
 2 files changed, 16 deletions(-)

$ sh tools/test.sh $(cat VERSION) $(git rev-parse --short=12 HEAD)
test: the page renders to [app 0.1.0 9f7c17d99e4d build 9f7c17d99e4d on nginx ] and the health page says ok
```

`git revert -m 1` reverts a merge, and the `-m 1` is required: a merge has two parents, so git has to be told which side to treat as the mainline. Parent 1 is the branch the merge was made on, so `-m 1` means undo everything the merge brought in from the other side. `--no-edit` takes the message git generates — the subject is the word Revert and the merge's own subject in quotes — instead of opening an editor, which is what you want in any script and most of the time by hand.

What came back out is the whole of the second contribution's merge: its assertions in `tools/test.sh` and the proposal file it carried. That is correct and worth understanding. A revert of a merge is not a revert of one file's worth of damage; it is the inverse of everything that merge introduced. The project's own test passes again at that commit.

The commit is on `main`. The origin will not take it.

```console runnable
$ git push origin main
remote: policy: main advances by merging a contribution, and 9f7c17d99e4d is not a merge        
To /home/learner/lab/capstone/fixing/origin.git
 ! [remote rejected] main -> main (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/capstone/fixing/origin.git'
```

The hook from [[hooks-and-policy]] does not care that this commit is a repair. `main` advances by merging a contribution, and the commit offered here is not a merge, so the push is declined before anything is written. This is the rule doing its job: a project where urgent changes bypass review is a project with no review.

So the repair goes the long way, like everything else.

```console runnable
$ sh tools/propose.sh page-shape-revert "Revert the merge that made main red"
wrote proposals/day-page-shape-revert.json on contrib/day/page-shape-revert

$ git add proposals; git commit -q -m "propose: revert the merge that made main red"

$ printf "0.1.1\n" > VERSION; git commit -q -a -m "release: 0.1.1 is the repaired version"

$ git branch -f main origin/main; git log --oneline -4; git status --short --branch
branch 'main' set up to track 'origin/main'.
af5ce47 release: 0.1.1 is the repaired version
4df1d44 propose: revert the merge that made main red
9f7c17d Revert "merge: demand a page of one line"
aa2acb2 merge: demand a page of one line
## contrib/day/page-shape-revert
```

Four moves. `tools/propose.sh` makes the contribution branch and writes the proposal JSON the hook insists on — and because it creates the branch at the current commit, the revert is already on it. The proposal is committed. `VERSION` goes to 0.1.1, because a release has already shipped from 0.1.0 and the repaired tree is not that release.

Then `git branch -f main origin/main`. Read it carefully: it moves the `main` ref back to where the origin has it, without touching the working tree, because `HEAD` is on the contribution branch. The revert commit is not lost — the branch holds it. This is the shortest way out of the common accident of committing on `main` by mistake: make a branch where you are, then put `main` back.

The log shows the three commits of the contribution on top of the merge that is being reverted, and the status line says the branch, with no pending changes.

```console runnable
$ sh tools/event.sh
event: events/push-af5ce475021a.json says af5ce475021a on contrib/day/page-shape-revert

$ act push -W .github/workflows/ci.yml --eventpath events/push.json -P self-hosted=-self-hosted --env REPO=$PWD 2>&1 | grep -E "pipeline:|status:|Job succeeded|Job failed"
[ci/lint]   | pipeline: testing af5ce475021a on contrib/day/page-shape-revert
[ci/lint]   | status: lint on af5ce475021a is success
[ci/lint] 🏁  Job succeeded
[ci/test]   | pipeline: testing af5ce475021a on contrib/day/page-shape-revert
[ci/test]   | status: test on af5ce475021a is success
[ci/test] 🏁  Job succeeded
[ci/build]   | pipeline: testing af5ce475021a on contrib/day/page-shape-revert
[ci/build]   | status: build on af5ce475021a is success
[ci/build] 🏁  Job succeeded
[ci/scan ]   | pipeline: testing af5ce475021a on contrib/day/page-shape-revert
[ci/scan ]   | status: scan on af5ce475021a is success
[ci/scan ] 🏁  Job succeeded

$ sh tools/require.sh HEAD
require: af5ce475021a is green on lint, test, build and scan [build: app:af5ce475021a is sha256:7ae00222b5f9b932b78545b5c9b9a3b85d38f7cf31f2345b2599b2a74ff8dd87]
```

The pipeline on the contribution branch goes green through all four jobs, and `tools/require.sh` says so in one line, with the image the build job produced. The repair is testable, which the thing being repaired was not.

```console runnable
$ sh tools/publish.sh HEAD
publish: af5ce475021a now carries 4 conclusions as a note on refs/notes/pipeline

$ git push origin HEAD
remote: policy: refs/heads/contrib/day/page-shape-revert accepted as p-day-page-shape-revert        
remote: origin: contrib/day/page-shape-revert is offered; the maintainer sees it with tools/proposals.sh        
To /home/learner/lab/capstone/fixing/origin.git
 * [new branch]      HEAD -> contrib/day/page-shape-revert

$ git push origin refs/notes/pipeline
remote: policy: refs/notes/pipeline accepted        
remote: origin: notes/pipeline is now f811cfd55ba6        
To /home/learner/lab/capstone/fixing/origin.git
   cce9da9..f811cfd  refs/notes/pipeline -> refs/notes/pipeline
```

Evidence is published as a note on `refs/notes/pipeline` against this exact commit, the branch is offered, and the note is pushed. The origin's hook accepts the branch by its proposal id and says what the maintainer should do next.

```console runnable
$ cd ../ash; git fetch -q origin; git fetch -q origin "+refs/notes/*:refs/notes/*"

$ git log --oneline origin/main..origin/contrib/day/page-shape-revert
af5ce47 release: 0.1.1 is the repaired version
4df1d44 propose: revert the merge that made main red
9f7c17d Revert "merge: demand a page of one line"

$ sh tools/evidence.sh origin/contrib/day/page-shape-revert
evidence: af5ce475021a is green on lint, test, build and scan [build: app:af5ce475021a is sha256:7ae00222b5f9b932b78545b5c9b9a3b85d38f7cf31f2345b2599b2a74ff8dd87]

$ sh tools/review.sh origin/contrib/day/page-shape-revert approved
review: ash@yard.example approved af5ce475021a

$ git push origin refs/notes/reviews
remote: policy: refs/notes/reviews accepted        
remote: origin: notes/reviews is now f9ae69fc202f        
To /home/learner/lab/capstone/fixing/origin.git
   2a02783..f9ae69f  refs/notes/reviews -> refs/notes/reviews
```

The review is somebody else's job: the origin requires an approval from a person who is not the author, so this happens in the contributor's clone. Two fetches, because this clone pulls notes by an explicit refspec — the branches come in with the default fetch and the notes do not. Then the range to read, the evidence for the tip, the approval, and the note pushed.

Reading `origin/main..origin/contrib/day/page-shape-revert` is the whole review here: three commits, one of which is a revert of a merge whose number you can check against the bisect. `tools/evidence.sh` is the same reader the hook uses, so an approval given after it says green is an approval of a commit the origin will accept.

```console runnable
$ cd ../day; git switch main
Switched to branch 'main'
Your branch is up to date with 'origin/main'.

$ git merge --no-ff -m "merge: revert the page-shape merge and call it 0.1.1" origin/contrib/day/page-shape-revert
Merge made by the 'ort' strategy.
 VERSION                              | 2 +-
 proposals/day-page-shape-revert.json | 8 ++++++++
 proposals/day-page-shape.json        | 8 --------
 tools/test.sh                        | 8 --------
 4 files changed, 9 insertions(+), 17 deletions(-)
 create mode 100644 proposals/day-page-shape-revert.json
 delete mode 100644 proposals/day-page-shape.json

$ git push origin main
remote: origin: main is now a7d8c5da1f14        
To /home/learner/lab/capstone/fixing/origin.git
   aa2acb2..a7d8c5d  main -> main
```

The merge is the maintainer's, on `main`, with `--no-ff` so that there is a merge commit for the hook to inspect and for the history to remember. The diff of the merge names what it changed: `VERSION`, the new proposal, the reverted proposal, and `tools/test.sh`. And the push is accepted — the tip is a merge, its second parent is an accepted contribution with green evidence, and somebody other than the author approved it.

```console runnable
$ sh tools/event.sh
event: events/push-a7d8c5da1f14.json says a7d8c5da1f14 on main

$ act push -W .github/workflows/ci.yml --eventpath events/push.json -P self-hosted=-self-hosted --env REPO=$PWD 2>&1 | grep -E "pipeline:|status:|Job succeeded|Job failed"
[ci/lint]   | pipeline: testing a7d8c5da1f14 on main
[ci/lint]   | status: lint on a7d8c5da1f14 is success
[ci/lint] 🏁  Job succeeded
[ci/test]   | pipeline: testing a7d8c5da1f14 on main
[ci/test]   | status: test on a7d8c5da1f14 is success
[ci/test] 🏁  Job succeeded
[ci/build]   | pipeline: testing a7d8c5da1f14 on main
[ci/build]   | status: build on a7d8c5da1f14 is success
[ci/build] 🏁  Job succeeded
[ci/scan ]   | pipeline: testing a7d8c5da1f14 on main
[ci/scan ]   | status: scan on a7d8c5da1f14 is success
[ci/scan ] 🏁  Job succeeded

$ sh tools/require.sh HEAD
require: a7d8c5da1f14 is green on lint, test, build and scan [build: app:a7d8c5da1f14 is sha256:dde216662c3f4b7bdceb8ae70a5f3b33890ae2e47b0063a16b574b0b192982b4]

$ sh tools/publish.sh HEAD; git push origin refs/notes/pipeline
publish: a7d8c5da1f14 now carries 4 conclusions as a note on refs/notes/pipeline
remote: policy: refs/notes/pipeline accepted        
remote: origin: notes/pipeline is now 4ec4ff1ead8a        
To /home/learner/lab/capstone/fixing/origin.git
   f811cfd..4ec4ff1  refs/notes/pipeline -> refs/notes/pipeline
```

One more run, on `main` itself. This is the lesson the previous one paid for: the merge is a commit no pipeline has ever seen, and evidence belongs to a commit id, not to a change. Without this run the project would be back where this lesson started — a green contribution, a merge nobody tested — and the release in a moment would be refused for want of evidence.

## The deployment

`main` is repaired. Production is still serving something no release claims.

```console runnable
$ sh tools/deployed.sh production
deployed: production serves sha256:646dc4359dcbf8130f7ced328d93c1210013b39484f24f95e4deb79566a1b1e2, and no release recorded here claims it

$ crane digest 127.0.0.1:5001/yard/app:0.1.0
sha256:646dc4359dcbf8130f7ced328d93c1210013b39484f24f95e4deb79566a1b1e2

$ sh tools/released.sh v0.1.0 digest
sha256:b478d25a313aea8504aa475791fffcabdfcd99f9d9a29965833714b5ffd9770b
```

Three digests, and the shape of the problem is in them. Production's tag points at one digest. The registry's `0.1.0` tag points at the same one. The release note for `v0.1.0` records a different one.

So somebody rebuilt the released commit, pushed the result over the version's name, and pointed production at it. Everything about that is possible and nothing about it is recorded: a registry tag is a mutable pointer, and `crane tag` moves one without copying any bytes. The release note is the only thing in this project that was written once and never moved, which makes it the only thing worth believing.

```console runnable
$ sh tools/promote.sh production v0.1.0
promote: production now serves sha256:b478d25a313aea8504aa475791fffcabdfcd99f9d9a29965833714b5ffd9770b, which is v0.1.0

$ sh tools/deployed.sh production
deployed: production serves sha256:b478d25a313aea8504aa475791fffcabdfcd99f9d9a29965833714b5ffd9770b, which is v0.1.0 from 3cebaad88f16
```

`tools/promote.sh` reads the digest out of the release note and points the environment at `yard/app@<digest>`. It does not look at the registry's `0.1.0` tag at all, which is exactly why it is the right tool here: the repair is to make production serve what the release says it published, and only the note knows what that is. Afterwards `tools/deployed.sh` can name the release and the commit again, and exits 0.

```console runnable
$ crane tag 127.0.0.1:5001/yard/app@$(sh tools/released.sh v0.1.0 digest) 0.1.0
2026/10/21 19:04:39 127.0.0.1:5001/yard/app:0.1.0: digest: sha256:b478d25a313aea8504aa475791fffcabdfcd99f9d9a29965833714b5ffd9770b size: 856

$ crane digest 127.0.0.1:5001/yard/app:0.1.0
sha256:b478d25a313aea8504aa475791fffcabdfcd99f9d9a29965833714b5ffd9770b

$ docker run --rm --pull always 127.0.0.1:5001/yard/app:production cat /usr/share/nginx/html/index.html
production: Pulling from yard/app
Digest: sha256:b478d25a313aea8504aa475791fffcabdfcd99f9d9a29965833714b5ffd9770b
Status: Downloaded newer image for 127.0.0.1:5001/yard/app:production
app 0.1.0 3cebaad88f16
```

Two more things. The registry's `0.1.0` name is put back on the released digest with `crane tag`, so that a human reading the registry sees what the project released rather than what somebody rebuilt — `crane digest` confirms it. And then the image is run.

`--pull always` is not decoration. A tag you have pulled before is a tag your node already has, and a node will happily use its local copy of a name whose meaning has changed under it. The flag makes docker resolve the name against the registry again, and the pull line prints the digest it resolved to, which is the digest the release note records. The page it prints is the released page: one line, the released version, the released commit.

## Shipping the repair

The repair is in `main` with its own green run. Release it.

```console runnable
$ export GNUPGHOME=~/lab/capstone/fixing/keyring; git tag -s v0.1.1 -m "release v0.1.1: the page shape test main could not keep"

$ git push origin v0.1.1
remote: policy: v0.1.1 accepted, signed by day@yard.example        
remote: origin: v0.1.1 is released, at a7d8c5da1f14        
To /home/learner/lab/capstone/fixing/origin.git
 * [new tag]         v0.1.1 -> v0.1.1
```

`GNUPGHOME` names the lab's keyring, the way [[signing-and-releases]] and the previous lesson set up — the signing key lives in the lab, not in your account. `git tag -s` makes the signed annotated tag, and the push is accepted in one line.

That one line is five rules passing at once: the object is an annotated tag, its signature verifies against a key the origin itself holds, that key's fingerprint is on the origin's authorized list, the commit it names is on `main` and carries green evidence, and the tree it names says the version in the tag's name. The last of those is why `VERSION` was bumped on the repair branch and not afterwards.

```console runnable
$ sh tools/release-event.sh v0.1.1
release-event: events/tag-v0.1.1.json says v0.1.1 is the tag e81354f97064 on a7d8c5da1f14

$ act push -W .github/workflows/release.yml --eventpath events/tag.json -P self-hosted=-self-hosted --env REPO=$PWD 2>&1 | grep -E "Run |releasable:|publish-image:|release-note:|promote:|Job succeeded|Job failed"
[release/check] ⭐ Run Set up job
[release/check] ⭐ Run Main the tag this run is about
[release/check] ⭐ Run Main releasable
[release/check]   | releasable: v0.1.1 is a7d8c5da1f14, on main, green, and the tree it names says 0.1.1
[release/check] ⭐ Run Complete job
[release/check] 🏁  Job succeeded
[release/publish] ⭐ Run Set up job
[release/publish] ⭐ Run Main the tag this run is about
[release/publish] ⭐ Run Main publish
[release/publish]   | publish-image: v0.1.1 is 127.0.0.1:5001/yard/app:0.1.1 at sha256:f25ca2109d7971cbb9e82d543bb21341d99d1b8bca47eaae11979cc4016cf1d4
[release/publish] ⭐ Run Complete job
[release/publish] 🏁  Job succeeded
[release/record ] ⭐ Run Set up job
[release/record ] ⭐ Run Main the tag this run is about
[release/record ] ⭐ Run Main record
[release/record ]   | release-note: a7d8c5da1f14 now carries v0.1.1 as a note on refs/notes/releases
[release/record ] ⭐ Run Main stage
[release/record ]   | promote: staging now serves sha256:f25ca2109d7971cbb9e82d543bb21341d99d1b8bca47eaae11979cc4016cf1d4, which is v0.1.1
[release/record ] ⭐ Run Complete job
[release/record ] 🏁  Job succeeded

$ sh tools/released.sh v0.1.1
released: v0.1.1 is a7d8c5da1f14, 127.0.0.1:5001/yard/app at sha256:f25ca2109d7971cbb9e82d543bb21341d99d1b8bca47eaae11979cc4016cf1d4

$ git push origin refs/notes/releases
remote: policy: refs/notes/releases accepted        
remote: origin: notes/releases is now 23b16b9eff49        
To /home/learner/lab/capstone/fixing/origin.git
   f76e555..23b16b9  refs/notes/releases -> refs/notes/releases
```

The release workflow runs on the tag event, selected with `-W` because act does not apply a workflow's own tag filter. Three jobs: `check` confirms the tag is releasable, `publish` builds and pushes the image and prints the digest it published, and `record` writes the release note on `refs/notes/releases` and promotes staging to that digest.

```console runnable
$ sh tools/promote.sh production v0.1.1
promote: production now serves sha256:f25ca2109d7971cbb9e82d543bb21341d99d1b8bca47eaae11979cc4016cf1d4, which is v0.1.1

$ sh tools/deployed.sh production
deployed: production serves sha256:f25ca2109d7971cbb9e82d543bb21341d99d1b8bca47eaae11979cc4016cf1d4, which is v0.1.1 from a7d8c5da1f14

$ docker run --rm --pull always 127.0.0.1:5001/yard/app:production cat /usr/share/nginx/html/index.html
production: Pulling from yard/app
Digest: sha256:f25ca2109d7971cbb9e82d543bb21341d99d1b8bca47eaae11979cc4016cf1d4
Status: Downloaded newer image for 127.0.0.1:5001/yard/app:production
app 0.1.1 a7d8c5da1f14
build a7d8c5da1f14 on nginx
```

Production is a person's decision, so it is promoted by hand, by digest, from the note the release run just wrote. `tools/deployed.sh` names the release and the commit, and the image run with `--pull always` prints the repaired page: the two lines the first contribution added, at version 0.1.1, built from the merge that repaired `main`.

```console runnable
$ git log --oneline --graph -4
*   a7d8c5d merge: revert the page-shape merge and call it 0.1.1
|\  
| * af5ce47 release: 0.1.1 is the repaired version
| * 4df1d44 propose: revert the merge that made main red
| * 9f7c17d Revert "merge: demand a page of one line"
|/  

$ sh tools/released.sh v0.1.0; sh tools/released.sh v0.1.1
released: v0.1.0 is 3cebaad88f16, 127.0.0.1:5001/yard/app at sha256:b478d25a313aea8504aa475791fffcabdfcd99f9d9a29965833714b5ffd9770b
released: v0.1.1 is a7d8c5da1f14, 127.0.0.1:5001/yard/app at sha256:f25ca2109d7971cbb9e82d543bb21341d99d1b8bca47eaae11979cc4016cf1d4

$ sh tools/deployed.sh staging; sh tools/deployed.sh production
deployed: staging serves sha256:f25ca2109d7971cbb9e82d543bb21341d99d1b8bca47eaae11979cc4016cf1d4, which is v0.1.1 from a7d8c5da1f14
deployed: production serves sha256:f25ca2109d7971cbb9e82d543bb21341d99d1b8bca47eaae11979cc4016cf1d4, which is v0.1.1 from a7d8c5da1f14

$ git tag; git notes --ref=releases list | wc -l
v0.1.0
v0.1.1
2
```

That is the end state, and every line of it is checkable by somebody who was not here. The history says how the repair got in: a merge of a reviewed contribution that reverted a merge. Two releases are recorded, each with its own digest. Both environments serve the digest of the release they name. And the tags are the two releases, with two notes on the releases ref — one per release, written once.

## What this lesson settled

- A failing run is readable all the way down. `-j` selects a job, `--verbose` prints the plan and the scripts act wrote, and the step's own script tells you whose failure it is.
- `needs:` means a red job stops the ones after it, so the absence of a status is not a mystery either.
- `git bisect run` automates the search with an exit status: zero good, non-zero bad. Keep the substitutions inside the command's single quotes so they are evaluated at each commit.
- A bad merge with two good parents is a semantic conflict. Nothing in git resolves meaning, and the merge is the first bad commit because it is the first tree in which both changes exist.
- `git revert -m 1` reverts a merge against its first parent, and takes back everything the merge brought in, not just the part that hurt.
- A repair is a change like any other. A policed `main` refuses a plain commit, so the revert travels as a contribution with its own run and its own review.
- `git branch -f main origin/main` puts a branch back where the origin has it without touching your work, which is the way out of committing on `main` by accident.
- A deployment is repaired from the release note, not from the registry's tags: the note was written once, and a registry tag is a pointer anybody can move.
- `docker run --pull always` is how you ask what a name means now rather than what it meant when you last pulled it.

## Your turn

```task
id: fix-find-the-break
title: Find the break and the commit that made it
goal: |
  `~/lab/capstone/finding` holds the project exactly as this lesson found it: `v0.1.0` released and recorded, two more merges on `main`, and no pipeline run since the second of them.

  Find out what is failing and which commit made it fail. Run the pipeline on `main` as it stands. Then run the failing job on its own with act's debug logging and keep that output in `logs/verbose.log` inside the maintainer's clone. Then find the first bad commit with `git bisect run`, using the project's own test as the command, and write that commit's full forty-character id to `bad.txt` in the lab directory.

  End the search when it is over, and change nothing else — no revert, no push, no promotion.
hints:
  - 'The run needs an event first. `tools/event.sh`, then act with `-W .github/workflows/ci.yml`.'
  - 'A job is selected with `-j <name>`, and `--verbose` is act''s debug logging. Redirect both streams into the file.'
  - '`git bisect start <bad> <good>` takes the bad commit first. `main` is bad and the commit `v0.1.0` names is good.'
  - 'The command bisect runs has to be evaluated at each commit, so keep the substitutions inside single quotes: `git bisect run sh -c ''sh tools/test.sh $(cat VERSION) $(git rev-parse --short=12 HEAD)'''
  - '`git bisect reset` puts you back on the branch you started from.'
checks:
  - name: The pipeline ran on the tip of main and recorded a failing test
    run: 'cd /home/learner/lab/capstone/finding/day && sh tools/statuses.sh main | grep -c "test  failure"'
    expect: "1"
  - name: Lint passed in the same run
    run: 'cd /home/learner/lab/capstone/finding/day && sh tools/statuses.sh main | grep -c "lint  success"'
    expect: "1"
  - name: Only two checks were recorded, because the jobs after test never ran
    run: 'cd /home/learner/lab/capstone/finding/day && ls status/$(git rev-parse main) | wc -l'
    expect: "2"
  - name: The job kept the test output as a log
    run: 'cd /home/learner/lab/capstone/finding/day && cat logs/test-$(git rev-parse --short=12 main).log'
    expect: "test: the page is one line, and this one is 2"
  - name: The gate refuses the tip of main
    run: 'cd /home/learner/lab/capstone/finding/day && test -s ../bad.txt && if sh tools/require.sh main > /dev/null 2>&1; then echo green; else echo refused; fi'
    expect: "refused"
  - name: A verbose run of the failing job was kept
    run: 'cd /home/learner/lab/capstone/finding/day && grep -c "Planning job: test" logs/verbose.log'
    expect: "1"
  - name: And it holds act debug logging
    run: 'cd /home/learner/lab/capstone/finding/day && test "$(grep -c "level=debug" logs/verbose.log)" -gt 10 && echo many'
    expect: "many"
  - name: The saved id is a commit in this repository
    run: 'cd /home/learner/lab/capstone/finding/day && git cat-file -t $(cat ../bad.txt)'
    expect: "commit"
  - name: It is the merge at the tip of main
    run: 'cd /home/learner/lab/capstone/finding/day && test "$(cat ../bad.txt)" = "$(git rev-parse main)" && echo same'
    expect: "same"
  - name: And that commit has two parents
    run: 'cd /home/learner/lab/capstone/finding/day && git rev-list --parents -1 $(cat ../bad.txt) | wc -w'
    expect: "3"
  - name: Main was left where the origin has it
    run: 'cd /home/learner/lab/capstone/finding/day && test -s ../bad.txt && test "$(git rev-parse main)" = "$(git -C ../origin.git rev-parse refs/heads/main)" && echo same'
    expect: "same"
setup: |
  FIX_DIR=/home/learner/lab/capstone/finding
  @include shared/fix-start.sh
solution: |
  D=/home/learner/lab/capstone/finding
  cd $D/day
  sh tools/event.sh
  act push -W .github/workflows/ci.yml --eventpath events/push.json -P self-hosted=-self-hosted --env REPO=$PWD
  act push -W .github/workflows/ci.yml --eventpath events/push.json -P self-hosted=-self-hosted --env REPO=$PWD -j test --verbose > logs/verbose.log 2>&1
  git bisect start main v0.1.0
  git bisect run sh -c 'sh tools/test.sh $(cat VERSION) $(git rev-parse --short=12 HEAD)' > $D/bisect.txt 2>&1
  grep "is the first bad commit" $D/bisect.txt | cut -d" " -f1 > $D/bad.txt
  git bisect reset
  cat $D/bad.txt
```

```task
id: fix-through-the-gate
title: Take the repair through the gate
goal: |
  `~/lab/capstone/repairing` holds the same project, and the merge at the tip of `main` is the one the search found.

  Repair it. Revert that merge, and offer the revert to the origin on `main` first so that you have the refusal in writing — save both streams of that push to `refused.txt` in the lab directory. Then take the repair the way every other change goes: a contribution branch made with `tools/propose.sh`, the proposal committed, `VERSION` moved to 0.1.1 because 0.1.0 has already shipped, a green pipeline run with its evidence published and pushed, an approval from the contributor's clone, a `--no-ff` merge into `main`, and a push the origin accepts.

  Then run the pipeline on `main` itself and publish that evidence too. Leave the maintainer's clone on `main` with nothing uncommitted, and release nothing.
hints:
  - 'A merge is reverted against a side. `git revert --no-edit -m 1 <merge>` undoes everything the merge brought in from the other parent.'
  - '`tools/propose.sh` creates the branch where you are standing, so make the revert commit first and the branch after it.'
  - '`git branch -f main origin/main` puts `main` back while your work stays on the branch you are on.'
  - 'The review has to come from somebody who is not the author, so it happens in `ash`. That clone fetches notes by an explicit refspec: `git fetch origin "+refs/notes/*:refs/notes/*"`.'
  - 'The merge is a commit no pipeline has seen. Run it, publish it, push the note.'
checks:
  - name: The origin's main is a merge of the revert contribution
    run: 'cd /home/learner/lab/capstone/repairing/origin.git && test "$(git rev-parse refs/heads/main^2)" = "$(git rev-parse refs/heads/contrib/day/page-shape-revert)" && echo same'
    expect: "same"
  - name: The maintainer's clone agrees with the origin, at the repaired version
    run: 'cd /home/learner/lab/capstone/repairing/day && test "$(git rev-parse main)" = "$(git -C ../origin.git rev-parse refs/heads/main)" && git show main:VERSION'
    expect: "0.1.1"
  - name: A revert is in main's history
    run: 'cd /home/learner/lab/capstone/repairing/day && git log main --format=%s | grep -c "^Revert"'
    expect: "1"
  - name: The one line assertion is gone from the test
    run: 'cd /home/learner/lab/capstone/repairing/day && git show main:tools/test.sh | grep -c "wc -l"'
    expect: "0"
  - name: The page the first contribution added is still there
    run: 'cd /home/learner/lab/capstone/repairing/day && test "$(git show main:VERSION)" = 0.1.1 && git show main:src/index.html.in | wc -l'
    expect: "2"
  - name: The project's test passes on the tree the clone is standing in
    run: 'cd /home/learner/lab/capstone/repairing/day && test "$(git rev-parse HEAD)" = "$(git rev-parse main)" && sh tools/test.sh "$(cat VERSION)" "$(git rev-parse --short=12 HEAD)" | grep -c "renders to"'
    expect: "1"
  - name: The merge carries a green pipeline run of its own
    run: 'cd /home/learner/lab/capstone/repairing/day && sh tools/evidence.sh main | grep -c "is green on lint, test, build and scan"'
    expect: "1"
  - name: So does the contribution it merged
    run: 'cd /home/learner/lab/capstone/repairing/day && test "$(git show main:VERSION)" = 0.1.1 && sh tools/evidence.sh main^2 | grep -c "is green on lint, test, build and scan"'
    expect: "1"
  - name: Somebody other than the author approved that contribution
    run: 'cd /home/learner/lab/capstone/repairing/origin.git && test "$(git show refs/heads/main:VERSION)" = 0.1.1 && git notes --ref=reviews show refs/heads/main^2 | grep -c ash@yard.example'
    expect: "1"
  - name: The origin recorded integrating it
    run: 'cd /home/learner/lab/capstone/repairing/origin.git && test "$(git show refs/heads/main:VERSION)" = 0.1.1 && grep -c "integrated $(git rev-parse --short=12 refs/heads/main^2) approved by ash@yard.example" policy.log'
    expect: "1"
  - name: The branch the origin took carries the revert
    run: 'cd /home/learner/lab/capstone/repairing/origin.git && git log refs/heads/contrib/day/page-shape-revert --format=%s | grep -c "^Revert"'
    expect: "1"
  - name: The refusal of the plain commit was collected
    run: 'grep -c "main advances by merging a contribution" /home/learner/lab/capstone/repairing/refused.txt'
    expect: "1"
  - name: Nothing was released
    run: 'cd /home/learner/lab/capstone/repairing/day && test "$(git show main:VERSION)" = 0.1.1 && git tag | wc -l'
    expect: "1"
  - name: And the clone has nothing uncommitted
    run: 'cd /home/learner/lab/capstone/repairing/day && test "$(git show main:VERSION)" = 0.1.1 && git status --short | wc -l'
    expect: "0"
setup: |
  FIX_DIR=/home/learner/lab/capstone/repairing
  @include shared/fix-start.sh
solution: |
  D=/home/learner/lab/capstone/repairing
  cd $D/day
  bad=$(git rev-parse main)
  git revert --no-edit -m 1 $bad
  git push origin main > $D/refused.txt 2>&1
  sh tools/propose.sh page-shape-revert "Revert the merge that made main red"
  git add proposals
  git commit -q -m "propose: revert the merge that made main red"
  printf '0.1.1\n' > VERSION
  git commit -q -a -m "release: 0.1.1 is the repaired version"
  git branch -f main origin/main
  sh tools/event.sh
  act push -W .github/workflows/ci.yml --eventpath events/push.json -P self-hosted=-self-hosted --env REPO=$PWD
  sh tools/publish.sh HEAD
  git push origin HEAD
  git push origin refs/notes/pipeline
  cd $D/ash
  git fetch -q origin
  git fetch -q origin "+refs/notes/*:refs/notes/*"
  sh tools/review.sh origin/contrib/day/page-shape-revert approved
  git push origin refs/notes/reviews
  cd $D/day
  git switch main
  git merge --no-ff -m "merge: revert the page-shape merge and call it 0.1.1" origin/contrib/day/page-shape-revert
  git push origin main
  sh tools/event.sh
  act push -W .github/workflows/ci.yml --eventpath events/push.json -P self-hosted=-self-hosted --env REPO=$PWD
  sh tools/publish.sh HEAD
  git push origin refs/notes/pipeline
```

```task
id: fix-the-deployment
title: Repair the deployment from the release note
goal: |
  `~/lab/capstone/deploying` holds the same project, and production is serving an image no release claims.

  Make production serve what the project says it released as `v0.1.0`, taking the digest from the release note rather than from the registry. Put the registry's `0.1.0` name back on that digest too, so that a person reading the registry sees what was released. Then run the production image and save the page it serves to `page.txt` in the lab directory — the page itself, nothing else.

  Leave staging alone, move no branch, and release nothing new.
hints:
  - '`tools/released.sh v0.1.0 digest` prints the digest the release note recorded, and `tools/promote.sh` takes a release name.'
  - '`crane tag <repository>@<digest> <name>` points a name at a digest without copying any bytes.'
  - 'A tag you have pulled before is a tag your node already has. `docker run --rm --pull always ...` asks the registry what the name means now.'
  - 'The pull lines go to the error stream, so a plain redirect leaves only the page in the file.'
checks:
  - name: Production serves the digest the release note records
    run: 'cd /home/learner/lab/capstone/deploying/day && d=$(sh tools/released.sh v0.1.0 digest) && test -n "$d" && test "$(crane digest 127.0.0.1:5001/yard/app:production)" = "$d" && echo same'
    expect: "same"
  - name: And the project can name the release production is serving
    run: 'cd /home/learner/lab/capstone/deploying/day && sh tools/deployed.sh production | grep -c "which is v0.1.0"'
    expect: "1"
  - name: The reader exits clean on production
    run: 'cd /home/learner/lab/capstone/deploying/day && if sh tools/deployed.sh production > /dev/null 2>&1; then echo ok; else echo no; fi'
    expect: "ok"
  - name: The registry's version name is back on the released digest
    run: 'cd /home/learner/lab/capstone/deploying/day && d=$(sh tools/released.sh v0.1.0 digest) && test -n "$d" && test "$(crane digest 127.0.0.1:5001/yard/app:0.1.0)" = "$d" && echo same'
    expect: "same"
  - name: The saved page is the released page
    run: 'head -1 /home/learner/lab/capstone/deploying/page.txt | grep -c "^app 0.1.0 "'
    expect: "1"
  - name: And it is one line, the way the release built it
    run: 'wc -l < /home/learner/lab/capstone/deploying/page.txt'
    expect: "1"
  - name: The page names the commit the release was cut from
    run: 'cd /home/learner/lab/capstone/deploying/day && grep -c "$(git rev-parse --short=12 v0.1.0^{commit})" ../page.txt'
    expect: "1"
  - name: Staging was left where the release run put it
    run: 'cd /home/learner/lab/capstone/deploying/day && d=$(sh tools/released.sh v0.1.0 digest) && test "$(crane digest 127.0.0.1:5001/yard/app:production)" = "$d" && test "$(crane digest 127.0.0.1:5001/yard/app:staging)" = "$d" && echo same'
    expect: "same"
  - name: Main was not moved
    run: 'cd /home/learner/lab/capstone/deploying/day && test -s ../page.txt && test "$(git rev-parse main)" = "$(git -C ../origin.git rev-parse refs/heads/main)" && echo same'
    expect: "same"
  - name: No second release was recorded
    run: 'cd /home/learner/lab/capstone/deploying/day && test -s ../page.txt && git notes --ref=releases list | wc -l'
    expect: "1"
  - name: And no second tag was made
    run: 'cd /home/learner/lab/capstone/deploying/day && test -s ../page.txt && git tag | wc -l'
    expect: "1"
  - name: The clone has nothing uncommitted
    run: 'cd /home/learner/lab/capstone/deploying/day && test -s ../page.txt && git status --short | wc -l'
    expect: "0"
setup: |
  FIX_DIR=/home/learner/lab/capstone/deploying
  @include shared/fix-start.sh
solution: |
  D=/home/learner/lab/capstone/deploying
  cd $D/day
  sh tools/promote.sh production v0.1.0
  crane tag 127.0.0.1:5001/yard/app@$(sh tools/released.sh v0.1.0 digest) 0.1.0
  sh tools/deployed.sh production
  docker run --rm --pull always 127.0.0.1:5001/yard/app:production cat /usr/share/nginx/html/index.html > $D/page.txt
  cat $D/page.txt
```

```task
id: fix-ship-the-repair
title: Ship the repair
goal: |
  `~/lab/capstone/shipping` holds the project with the repair already in: `main` is a merge of a reviewed revert, it is green on its own run, `VERSION` says 0.1.1, and nothing has been released from it.

  Ship it. Cut `v0.1.1` as a signed annotated tag the origin will keep, push it, run the release workflow on the tag event, and push the note the run wrote. Then promote production to that release by digest, and save the page the production image serves to `page.txt` in the lab directory.

  Move no branch, and leave `v0.1.0` and its note exactly as they are.
hints:
  - 'The signing key is in the lab. `export GNUPGHOME=<lab>/keyring` before anything that signs.'
  - 'act does not apply a workflow''s own tag filter, so name the workflow with `-W .github/workflows/release.yml` and give it the tag event from `tools/release-event.sh`.'
  - 'The release run writes the note locally. A notes ref is pushed by name.'
  - 'Production is promoted by a person, by digest, with `tools/promote.sh`.'
checks:
  - name: The origin holds a release tag object for the repair
    run: 'cd /home/learner/lab/capstone/shipping/origin.git && git for-each-ref refs/tags/v0.1.1 --format="%(objecttype)"'
    expect: "tag"
  - name: It names the merge at the tip of main
    run: 'cd /home/learner/lab/capstone/shipping/origin.git && test "$(git rev-parse refs/tags/v0.1.1^{commit})" = "$(git rev-parse refs/heads/main)" && echo same'
    expect: "same"
  - name: Its signature verifies against a key the project authorizes
    run: 'cd /home/learner/lab/capstone/shipping/origin.git && GNUPGHOME=$PWD/release-keys git verify-tag --raw refs/tags/v0.1.1 2>&1 | grep VALIDSIG | cut -d" " -f3 | grep -cxf release-keys/authorized'
    expect: "1"
  - name: The tagger is the maintainer
    run: 'cd /home/learner/lab/capstone/shipping/origin.git && git for-each-ref refs/tags/v0.1.1 --format="%(taggeremail)"'
    expect: "<day@yard.example>"
  - name: The origin recorded accepting it
    run: 'grep -c "accept refs/tags/v0.1.1" /home/learner/lab/capstone/shipping/origin.git/policy.log'
    expect: "1"
  - name: The release note reached the origin
    run: 'cd /home/learner/lab/capstone/shipping/origin.git && git notes --ref=releases list | wc -l'
    expect: "2"
  - name: The note says which image the release published
    run: 'cd /home/learner/lab/capstone/shipping/day && sh tools/released.sh v0.1.1 | grep -c "127.0.0.1:5001/yard/app at sha256:"'
    expect: "1"
  - name: The registry serves that digest under the version's name
    run: 'cd /home/learner/lab/capstone/shipping/day && d=$(sh tools/released.sh v0.1.1 digest) && test -n "$d" && test "$(crane digest 127.0.0.1:5001/yard/app:0.1.1)" = "$d" && echo same'
    expect: "same"
  - name: The release run pointed staging at it
    run: 'cd /home/learner/lab/capstone/shipping/day && d=$(sh tools/released.sh v0.1.1 digest) && test -n "$d" && test "$(crane digest 127.0.0.1:5001/yard/app:staging)" = "$d" && echo same'
    expect: "same"
  - name: Production serves the same digest
    run: 'cd /home/learner/lab/capstone/shipping/day && d=$(sh tools/released.sh v0.1.1 digest) && test -n "$d" && test "$(crane digest 127.0.0.1:5001/yard/app:production)" = "$d" && echo same'
    expect: "same"
  - name: And the project can name the release production is serving
    run: 'cd /home/learner/lab/capstone/shipping/day && sh tools/deployed.sh production | grep -c "which is v0.1.1"'
    expect: "1"
  - name: The saved page is the repaired page at the repaired version
    run: 'head -1 /home/learner/lab/capstone/shipping/page.txt | grep -c "^app 0.1.1 "'
    expect: "1"
  - name: And it has the build line the first contribution added
    run: 'wc -l < /home/learner/lab/capstone/shipping/page.txt'
    expect: "2"
  - name: Main was not moved
    run: 'cd /home/learner/lab/capstone/shipping/day && test "$(git tag | wc -l)" = 2 && test "$(git rev-parse main)" = "$(git -C ../origin.git rev-parse refs/heads/main)" && echo same'
    expect: "same"
setup: |
  FIX_DIR=/home/learner/lab/capstone/shipping
  FIX_REPAIRED=1
  @include shared/fix-start.sh
solution: |
  D=/home/learner/lab/capstone/shipping
  export GNUPGHOME=$D/keyring
  cd $D/day
  git tag -s v0.1.1 -m "release v0.1.1: the page shape test main could not keep"
  git push origin v0.1.1
  sh tools/release-event.sh v0.1.1
  act push -W .github/workflows/release.yml --eventpath events/tag.json -P self-hosted=-self-hosted --env REPO=$PWD
  sh tools/released.sh v0.1.1
  git push origin refs/notes/releases
  sh tools/promote.sh production v0.1.1
  sh tools/deployed.sh production
  docker run --rm --pull always 127.0.0.1:5001/yard/app:production cat /usr/share/nginx/html/index.html > $D/page.txt
  cat $D/page.txt
```

## Check yourself

```quiz
id: fix-why-the-merge-is-the-first-bad-commit
question: "`git bisect run` tested both of the merge's parents and called them both good, then named the merge itself as the first bad commit. How can a commit that introduces no changes of its own be the one that broke the build?"
options:
  - id: a
    text: "Because the merge is the first commit whose tree holds both changes at once, and the failure needs both of them"
    correct: true
  - id: b
    text: "Because merges are tested differently, and the test picks up the merge commit's own metadata"
    correct: false
  - id: c
    text: "Because git resolved a conflict in the merge and chose the wrong side of it"
    correct: false
  - id: d
    text: "Because the second parent was never really good, and bisect reported it wrongly"
    correct: false
explanation: |
  A merge introduces no patch, but it does introduce a tree, and that tree is the first place the two-line page and the one-line assertion exist together. Each side is correct about the world it was written in: the page change was written against a test that said nothing about line counts, and the assertion was written against a page that had one line. The merge is where those two worlds meet, which is exactly what makes it the first bad commit.

  B is wrong: the test reads files out of the working tree and knows nothing about commits. C is wrong and is worth being precise about — there was no conflict at all. The two changes touch different files, so the `ort` strategy had nothing to decide; a conflict git can see is the easy case, and this is the other one. D is wrong: the second parent genuinely passes, which you can see in the bisect log and reproduce by checking it out.
```

```quiz
id: fix-what-m1-reverts
question: "The repair was `git revert --no-edit -m 1 <merge>`, and the commit it produced deleted a proposal file as well as the test assertion that caused the failure. What does `-m 1` select, and why did more come out than the one bad assertion?"
options:
  - id: a
    text: "It names the parent to treat as the mainline, and the revert is the inverse of everything the merge brought in from the other parent"
    correct: true
  - id: b
    text: "It reverts only the first file the merge changed, and the proposal file came out because it sorted first"
    correct: false
  - id: c
    text: "It reverts the merge one commit at a time, starting with the first commit of the merged branch"
    correct: false
  - id: d
    text: "It selects the first of several revert strategies, and a different number would have left the proposal file in place"
    correct: false
explanation: |
  A merge has two parents, so the question what did this commit change has no answer until you say which side you are asking about. `-m 1` says: treat parent 1, the branch the merge was made on, as the mainline, and undo the difference between it and the merge. That difference is the whole of what came in from the other side — the assertion, the second assertion that was harmless, and the proposal file the contribution carried.

  B is wrong on both counts: `-m` has nothing to do with files, and nothing is sorted. C describes reverting each commit of the branch separately, which is a different thing you could do by hand and which would leave the merge commit in the history as a merge of changes that are no longer there. D is wrong: the only other value is `-m 2`, which would treat the contribution as the mainline and undo everything `main` had, which is almost never what anyone wants.
```

```quiz
id: fix-why-the-repair-needed-a-branch
question: "The revert commit sat on `main` and the push was refused with the message that `main` advances by merging a contribution and this commit is not a merge. What did that refusal cost, and what did `git branch -f main origin/main` do about it?"
options:
  - id: a
    text: "Nothing was lost — the commit stayed on the new contribution branch, and the force moved only the `main` ref back to the origin's value, leaving the working tree alone"
    correct: true
  - id: b
    text: "The revert commit was discarded and had to be made again on the branch"
    correct: false
  - id: c
    text: "The working tree was reset to the origin's `main`, which is why the revert had to be committed first"
    correct: false
  - id: d
    text: "The force pushed `main` back to the origin, undoing the rejected push"
    correct: false
explanation: |
  The order is the trick. `tools/propose.sh` creates the branch at the commit you are standing on, so by the time `main` is moved, the revert is already reachable from the contribution branch. `git branch -f` only writes a ref: `HEAD` was on the contribution branch, so neither the index nor the working tree is touched, and `main` simply goes back to pointing where the origin has it.

  B is wrong — nothing was discarded, which is the point of making the branch first. C describes `git reset --hard`, which does move the working tree and is the thing you reach for when `HEAD` is on the branch being moved. D is wrong because nothing was pushed: the rejected push never updated the origin, so there was nothing there to undo.
```

```quiz
id: fix-why-the-note-and-not-the-registry
question: "Production and the registry's `0.1.0` tag both pointed at the same digest, and the release note for `v0.1.0` recorded a different one. Why is the note the thing to repair the deployment from?"
options:
  - id: a
    text: "Because the note was written once by the run that published the image, while a registry tag is a pointer anybody can move at any time"
    correct: true
  - id: b
    text: "Because the registry had garbage collected the released image, so only the note still had a usable reference"
    correct: false
  - id: c
    text: "Because a digest in a note is signed, and a digest in a registry is not"
    correct: false
  - id: d
    text: "Because the registry's tag was pointing at an image from a different repository"
    correct: false
explanation: |
  Two records disagreed, so the question is which one can be trusted, and the answer is the one nothing can quietly change. The release note was written by the release run, pushed to a notes ref the origin refuses to move backwards, and never touched again. The `0.1.0` tag in the registry is a name, and `crane tag` moves a name onto any digest in a second, which is exactly what happened here.

  B is wrong: the released image was still in the registry the whole time, which is why promoting by digest worked immediately. C is wrong — the note is not signed either, and what makes it worth believing is the append-only ref it lives on and the rule the origin enforces about it. D is wrong: both digests are in `yard/app`; one was built by the release run and the other by a later rebuild of the same commit.
```
