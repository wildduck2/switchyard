---
id: review-and-integrate
title: "Review and integrate"
summary: "A green pipeline run is worth nothing to anybody who cannot see it. This lesson moves a run's conclusions off the machine that produced them and onto the commit, as a note on `refs/notes/pipeline`, pushes them to the origin, and teaches the origin to refuse `main` unless the contribution it merges carries green evidence and a review by somebody other than its author. Along the way: reading a contribution with the three-dot diff, a review round compared with `git range-diff`, and an honest look at what an unsigned note proves."
minutes: 120
objectives:
  - "Read a contribution with `git log main..branch` and `git diff main...branch`, and know what the third dot changes"
  - "Publish a run's conclusions as a note on `refs/notes/pipeline`, so the evidence leaves the machine that made it"
  - "See a note as the objects it is made of, and push a ref that is not a branch"
  - "Find out that `git fetch` does not bring notes, and write the refspec that does"
  - "Ask the gate question in a clone that has never run the pipeline"
  - "Record a review as a note, and refuse to let anybody review their own work"
  - "Make the origin demand green evidence and a second reader before `main` moves"
  - "Compare two rounds of a contribution with `git range-diff`, and say what an unsigned note does not prove"
sources:
  - title: "git-notes"
    url: https://git-scm.com/docs/git-notes
  - title: "git-range-diff"
    url: https://git-scm.com/docs/git-range-diff
  - title: "git-diff: the three-dot form"
    url: https://git-scm.com/docs/git-diff
  - title: "gitrevisions"
    url: https://git-scm.com/docs/gitrevisions
resources:
  - title: "Pro Git: refspecs"
    url: https://git-scm.com/book/en/v2/Git-Internals-The-Refspec
    kind: book
    note: "Why `git fetch` brings branches and nothing else, and how to tell it otherwise. The chapter this lesson's one-line configuration change comes from."
  - title: "git-notes: notes.rewriteRef"
    url: https://git-scm.com/docs/git-notes#Documentation/git-notes.txt-notesrewriteRef
    kind: reference
    note: "The setting that copies notes across an amend or a rebase. Read it to understand why this project must not switch it on for evidence."
  - title: "GitHub: about protected branches and required reviews"
    url: https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-protected-branches/about-protected-branches
    kind: docs
    note: "The hosted version of the two rules this lesson adds to the hook, with the same gaps in the same places."
---

The pipeline from the previous lesson produced four green records, and every one of them is a file in one directory on one machine. `status/` is in `.gitignore`. It is not in a commit, so it is not in a clone, so the maintainer — who is a different person in a different directory — has no way to ask whether a contribution passed. They can take the contributor's word for it, which is not a gate, or run the pipeline themselves, which answers a question about *their* checkout rather than about the commit they were offered.

So this lesson moves the evidence. It attaches a run's conclusions to the commit as a git note, pushes that note to the origin as a ref of its own, and then makes the origin hard about two things: `main` does not move onto a merge whose contribution has no green evidence here, and it does not move onto work nobody but its author has read.

That is the shape of every code review system you have used, and [[hosted-project-workflows]] is where you met the hosted one. This one is forty lines of shell and two small readers, which is enough to see where the trust actually sits.

## What the lab starts with

```console runnable
$ git log --oneline -2; git status --short --branch
db9a699 feat: a health endpoint the deployment can probe
b733b08 feat: the app, its Dockerfile and the rules for contributing to it
## contrib/ash/health-endpoint

$ sh tools/require.sh HEAD
require: db9a6998c88c is green on lint, test, build and scan [build: app:db9a6998c88c is sha256:1cb35bf9b718059034013da99df573ff8cc6ba71436922971c488f159c26f12b]

$ sh tools/reviews.sh HEAD
db9a6998c88c
  pipeline  nothing published
  review    nobody has read it

$ /bin/ls tools
build.sh
event-sha.sh
event.sh
evidence.sh
lint.sh
proposals.sh
propose.sh
publish.sh
require.sh
review.sh
reviews.sh
same-commit.sh
scan.sh
status.sh
statuses.sh
test.sh
```

`ash` is where the last lesson ended. The contribution is one commit on `contrib/ash/health-endpoint`, the origin has accepted the branch, and the pipeline has run green on the exact commit that is checked out — `require.sh` says so out of `status/`, the directory on this machine.

`reviews.sh` asks the question this lesson is about, and gets two noes: nothing has been published about this commit, and nobody has read it. Those are the two things the origin is about to insist on.

`tools/` has four more scripts than it did. `publish.sh` turns a run's records into a note; `evidence.sh` is the gate again, asked of the note instead of the directory; `review.sh` records a reading; `reviews.sh` prints both notes for a commit.

## The two new rules

```console runnable
$ tail -n 18 docs/CONTRIBUTING.md
5. A contribution is read with its pipeline evidence, and the evidence travels with the commit.
   `tools/publish.sh <commit>` attaches a run's four conclusions to it as a note on
   `refs/notes/pipeline`, and the origin refuses to move `main` onto a merge whose contribution
   does not carry a green run of its own — for the exact commit merged, not for the branch.
6. `main` takes work somebody other than its author has read. `tools/review.sh <commit> approved`
   records that reading as a note on `refs/notes/reviews`, and the origin reads it from there.

Both kinds of note are refs, so they are pushed by name: `git push origin refs/notes/pipeline`.
This origin accepts those two refs and nothing else outside the contribution namespace, and it
never lets either of them move backwards.

`tools/propose.sh <topic> "<title>"` starts a contribution that satisfies rules 1 and 2.
`tools/proposals.sh` reads every contribution offered to the origin.
`tools/event.sh` writes the event a pipeline run is about, and `.github/workflows/ci.yml` is the
pipeline itself.
`tools/require.sh <commit>` is the gate over one machine's own records of a run.
`tools/evidence.sh <commit>` is the same gate over what the commit carries, which is the question
a reviewer in another clone can actually ask. `tools/reviews.sh <commit>` prints both notes.
```

Rule 5 has grown teeth and a second half. The pipeline evidence is no longer something a contributor is asked to have, it is something that has to *arrive* — and the sentence that matters is *for the exact commit merged, not for the branch*, which is the previous lesson's lesson restated where it can be enforced.

Rule 6 is new, and it is the one every project has in some form. The wording is deliberate: somebody other than its author has read it. Not approved by a committee, not two of four maintainers; one other person, recorded.

The paragraph after them is the mechanical part. Notes are refs, in the sense [[refs-and-storage]] gave that word, so they travel by being pushed by name, and this origin accepts exactly two of them.

## What the hook now asks of main

```console runnable
$ sed -n "/refs\/heads\/main)/,/^\t\t;;$/p" ../origin.git/hooks/pre-receive
	refs/heads/main)
		if [ "$new" = "$zero" ]; then
			reject "main is not deletable"
		fi
		if [ "$old" != "$zero" ] && ! git merge-base --is-ancestor "$old" "$new"; then
			reject "main moves forward only; this push would discard $(git rev-parse --short=12 "$old")"
		fi
		p2=$(git rev-parse --verify --quiet "$new^2" || true)
		if [ -z "$p2" ]; then
			reject "main advances by merging a contribution, and $(git rev-parse --short=12 "$new") is not a merge"
		fi
		short=$(git rev-parse --short=12 "$p2")
		if ! grep -q "accept refs/heads/contrib/.* $short " policy.log 2> /dev/null; then
			reject "the branch merged into main was never accepted here: $short"
		fi
		if ! git notes --ref=pipeline list "$p2" > /dev/null 2>&1; then
			reject "no pipeline evidence has arrived for $short; publish a green run before integrating it"
		fi
		ev=$(git notes --ref=pipeline show "$p2" | python3 -I hooks/check-evidence.py "$p2" 2>&1) || reject "$ev"
		if ! git notes --ref=reviews list "$p2" > /dev/null 2>&1; then
			reject "$short has no review; main takes work somebody other than its author has read"
		fi
		rv=$(git notes --ref=reviews show "$p2" |
			python3 -I hooks/check-review.py "$p2" "$(git log -1 --format=%ae "$p2")" 2>&1) || reject "$rv"
		note "$ref $(git rev-parse --short=12 "$new") integrated $short approved by $rv"
		;;
```

The first four tests are the previous lesson's, and the hook is the one [[hooks-and-policy]] built: not a delete, not a rewind, a merge, and a merge of something this origin accepted. Then the two new ones, and both of them are asked of `$p2` — the merge's **second parent**, which is the contribution being integrated, not the merge commit itself. That choice is the whole design in one variable. Evidence is about the work somebody did; a merge commit is a thing the maintainer made a moment ago, and nobody has ever run a pipeline on it.

Each new test comes in two halves: is there a note at all, and does the note say what it needs to say. The first half gets its own message, because *no evidence has arrived* and *the evidence is not good enough* are different problems for the person being refused — the first one usually means they forgot to push a ref.

The accept line carries what the hook learned: the contribution it integrated and the reviewer who approved it. A log of accepts that records only what moved is a log that cannot answer why.

## The two refs it accepts, and the reader it uses

```console runnable
$ sed -n "/refs\/notes\/pipeline | refs\/notes\/reviews)/,/^\t\t;;$/p" ../origin.git/hooks/pre-receive
	refs/notes/pipeline | refs/notes/reviews)
		if [ "$new" = "$zero" ]; then
			reject "${ref#refs/} is not deletable; what this origin has been told stays told"
		fi
		if [ "$old" != "$zero" ] && ! git merge-base --is-ancestor "$old" "$new"; then
			reject "${ref#refs/} moves forward only; this push would discard notes this origin already holds"
		fi
		note "$ref $(git rev-parse --short=12 "$new") recorded"
		printf 'policy: %s accepted\n' "$ref" >&2
		;;

$ cat ../origin.git/hooks/check-evidence.py
# check-evidence.py — read a commit's published pipeline evidence on stdin and say what is wrong
# with it, or nothing at all. The origin never runs the pipeline itself; this is all it knows.
import json
import sys

commit = sys.argv[1]
short = commit[:12]
try:
    e = json.load(sys.stdin)
except json.JSONDecodeError as exc:
    print("the evidence on %s is not valid JSON (%s)" % (short, exc.msg))
    sys.exit(1)
if e.get("sha") != commit:
    print("the evidence attached to %s says it is about %.12s" % (short, str(e.get("sha"))))
    sys.exit(1)
checks = e.get("checks") or {}
for c in ("lint", "test", "build", "scan"):
    r = checks.get(c)
    if not r:
        print("the evidence for %s has no %s in it" % (short, c))
        sys.exit(1)
    if r.get("conclusion") != "success":
        print("%s on %s concluded %s" % (c, short, r.get("conclusion")))
        sys.exit(1)
print("green")
```

The notes case is short because notes need less policing than branches: they are append-only by nature, since adding a note to a new commit makes a new notes commit on top of the old one. So the hook asks for a fast-forward and refuses deletes, with a message that says what the refusal is protecting — what this origin has been told stays told.

`check-evidence.py` is twenty lines and it is the whole of the origin's opinion about pipelines. It reads JSON on standard input, requires the `sha` field to be the commit the note is attached to, and then requires all four checks with `success`. It never runs anything, it has no idea what a test is, and it cannot tell a real run from a well-formed lie. That is not a hole to be patched here but a fact to be stated: a note is a claim, and the origin checks the claim's shape and its subject, not its truth. Who may *make* such a claim is the question signing answers, and the next lesson starts answering it.

The review reader beside it is the same shape, with one extra test: the reviewer's address must not be the author's. The hook passes it the author of the contribution, read out of the commit it is about to let in.

## Reading the contribution

```console runnable
$ cd ../day; git log --oneline main..origin/contrib/ash/health-endpoint
db9a699 feat: a health endpoint the deployment can probe

$ git diff --stat main...origin/contrib/ash/health-endpoint
 Dockerfile                         | 5 +++--
 proposals/ash-health-endpoint.json | 8 ++++++++
 src/health.html                    | 1 +
 tools/test.sh                      | 6 +++++-
 4 files changed, 17 insertions(+), 3 deletions(-)
```

The maintainer's clone already has the branch, because the origin accepted it and `git fetch` brought it.

Two ranges, two meanings, and the difference matters more here than anywhere else in git. `git log main..branch` is the commits on the branch that are not on `main` — the contribution's own history, one commit in this case. `git diff --stat main...branch`, with three dots, is the diff from the **merge base** of the two to the branch's tip: what this branch changed, with anything `main` did in the meantime left out of the picture.

Two dots in a diff would be different, and usually wrong for a review: `git diff main..branch` is the plain difference between the two tips, so every commit that landed on `main` since the branch started shows up backwards, as though the contributor had deleted it. On a branch cut this morning the two forms agree, which is exactly why the habit of writing three catches you only on the day it matters.

```console runnable
$ git diff main...origin/contrib/ash/health-endpoint
diff --git a/Dockerfile b/Dockerfile
index f0266e1..1733e26 100644
--- a/Dockerfile
+++ b/Dockerfile
@@ -1,7 +1,8 @@
 FROM nginx:alpine
 ARG VERSION=0.0.0
 ARG REVISION=unknown
-COPY src/index.html.in /tmp/
+COPY src/index.html.in src/health.html /tmp/
 RUN sed -e "s/@VERSION@/$VERSION/" -e "s/@REVISION@/$REVISION/" /tmp/index.html.in \
 	> /usr/share/nginx/html/index.html \
-	&& rm /tmp/index.html.in
+	&& cp /tmp/health.html /usr/share/nginx/html/health \
+	&& rm /tmp/index.html.in /tmp/health.html
diff --git a/proposals/ash-health-endpoint.json b/proposals/ash-health-endpoint.json
new file mode 100644
index 0000000..e6c0ebf
--- /dev/null
+++ b/proposals/ash-health-endpoint.json
@@ -0,0 +1,8 @@
+{
+  "id": "p-ash-health-endpoint",
+  "title": "A health endpoint the deployment can probe",
+  "author": "ash@yard.example",
+  "base": "main",
+  "branch": "contrib/ash/health-endpoint",
+  "risk": "low"
+}
diff --git a/src/health.html b/src/health.html
new file mode 100644
index 0000000..9766475
--- /dev/null
+++ b/src/health.html
@@ -0,0 +1 @@
+ok
diff --git a/tools/test.sh b/tools/test.sh
index 46e7729..95d2736 100755
--- a/tools/test.sh
+++ b/tools/test.sh
@@ -14,4 +14,8 @@ if ! grep -q "^app $v $r\$" "$t/index.html"; then
 	printf 'test: the page does not say the version and revision it was built from: %s\n' "$(tr '\n' ' ' < "$t/index.html")"
 	exit 1
 fi
-printf 'test: the page renders to [%s]\n' "$(tr '\n' ' ' < "$t/index.html")"
+if [ "$(cat src/health.html)" != ok ]; then
+	printf 'test: the health page must be exactly ok, and it says [%s]\n' "$(cat src/health.html)"
+	exit 1
+fi
+printf 'test: the page renders to [%s] and the health page says ok\n' "$(tr '\n' ' ' < "$t/index.html")"
```

That is the contribution, and it is small enough to read in a minute, which is the point of insisting on one commit and a proposal. The Dockerfile copies a second file and serves it, `src/health.html` is the word `ok`, the test grows an assertion about it, and the proposal is there because the origin's rule 2 required it.

A review is a person reading this. Nothing about the rest of the lesson replaces that; the machinery is only there to make sure the person is reading the thing that was actually tested, and that their reading is recorded where a machine can see it.

## The question the maintainer cannot answer yet

```console runnable
$ sh tools/reviews.sh origin/contrib/ash/health-endpoint
db9a6998c88c
  pipeline  nothing published
  review    nobody has read it

$ sh tools/evidence.sh origin/contrib/ash/health-endpoint
evidence: db9a6998c88c carries no pipeline evidence; nobody has published a run for it
```

`evidence.sh` is `require.sh` with its source swapped. Instead of reading `status/<sha>/*.json` from the local disk it reads the note the commit carries, which means it can be asked in a clone that has never run the pipeline, about a commit this machine has never built. The answer here is no, and the honest form of that no is *nobody has published a run for it* rather than *this commit is not green*.

## Integration refused for want of evidence

```console runnable
$ git merge -q --no-ff -m "merge: a health endpoint the deployment can probe" origin/contrib/ash/health-endpoint && git push origin main
remote: policy: no pipeline evidence has arrived for db9a6998c88c; publish a green run before integrating it        
To /home/learner/lab/capstone/reviewing/origin.git
 ! [remote rejected] main -> main (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/capstone/reviewing/origin.git'

$ git reset -q --hard origin/main; git log --oneline -1
b733b08 feat: the app, its Dockerfile and the rules for contributing to it

$ tail -n 2 ../origin.git/policy.log
2026-10-21T18:02:36Z accept refs/heads/contrib/ash/health-endpoint db9a6998c88c p-ash-health-endpoint
2026-10-21T18:02:38Z reject refs/heads/main no pipeline evidence has arrived for db9a6998c88c; publish a green run before integrating it
```

The merge happens locally — `git merge --no-ff` always makes a merge commit, which rule 3 demands, and nothing about the merge needs the origin's permission. The push is where the policy lives, and the refusal names the commit, the missing thing, and what to do about it.

Then the important half: `git reset --hard origin/main` and `main` is back where it was. A refused push changed nothing on either side, and the maintainer's local history was theirs to throw away. The log shows the refusal recorded beside the accept from earlier, which is the origin's own account of what it has been asked for.

## Publishing the evidence

```console runnable
$ cd ../ash; cat tools/publish.sh
#!/bin/sh
# publish.sh — put a commit's pipeline evidence somewhere it can travel
set -eu
sha=$(git rev-parse "${1:?publish.sh needs a commit}^{commit}")
short=$(printf '%.12s' "$sha")
d="status/$sha"
if [ ! -d "$d" ]; then
	printf 'publish: there is nothing recorded about %s to publish\n' "$short" >&2
	exit 1
fi
note=$(python3 -I -c 'import glob, json, sys
sha, d = sys.argv[1], sys.argv[2]
checks = {}
for f in sorted(glob.glob(d + "/*.json")):
    p = json.load(open(f))
    checks[p["check"]] = {"conclusion": p["conclusion"], "at": p["at"], "note": p["note"]}
print(json.dumps({"sha": sha, "checks": checks}, indent=2, sort_keys=True))' "$sha" "$d")
printf '%s\n' "$note" | git notes --ref=pipeline add -f -F - "$sha"
printf 'publish: %s now carries %s conclusions as a note on refs/notes/pipeline\n' \
	"$short" "$(printf '%s\n' "$note" | grep -c '"conclusion"')"
```

`publish.sh` reads the four status files a run left and folds them into one object: the commit, and for each check its conclusion, when it happened, and the note the check printed. Then it hands that to `git notes --ref=pipeline add -f -F -`, which attaches it to the commit.

Three details worth stopping on. The `--ref=pipeline` puts these notes in `refs/notes/pipeline` rather than the default `refs/notes/commits`, so evidence and reviews cannot tread on each other and neither collides with whatever `git notes` was last used for in this repository. The `-F -` reads the note from standard input rather than opening an editor. And `-f` overwrites an existing note for the same commit, which is what you want when a commit is re-run — the record of the run is the status directory, the note is a summary of the latest one.

The summary keeps the conclusions and drops the rest of each record. A note is pushed to everybody who fetches it and stored forever; a log is not. Publishing a conclusion and a sentence is a different act from publishing a build log.

```console runnable
$ sh tools/publish.sh HEAD
publish: db9a6998c88c now carries 4 conclusions as a note on refs/notes/pipeline

$ git notes --ref=pipeline show HEAD
{
  "checks": {
    "build": {
      "at": "2026-10-21T18:02:37Z",
      "conclusion": "success",
      "note": "build: app:db9a6998c88c is sha256:1cb35bf9b718059034013da99df573ff8cc6ba71436922971c488f159c26f12b"
    },
    "lint": {
      "at": "2026-10-21T18:02:36Z",
      "conclusion": "success",
      "note": "lint: 16 scripts parse, 2 proposals are valid JSON, the base image is pinned, VERSION is 0.1.0"
    },
    "scan": {
      "at": "2026-10-21T18:02:37Z",
      "conclusion": "success",
      "note": "scan: app:db9a6998c88c has no leftovers, nothing credential-shaped, and a page naming db9a6998c88c"
    },
    "test": {
      "at": "2026-10-21T18:02:36Z",
      "conclusion": "success",
      "note": "test: the page renders to [app 0.1.0 db9a6998c88c ] and the health page says ok"
    }
  },
  "sha": "db9a6998c88c4f5a04b48334a230ec09dbd22ec1"
}
```

One note, four conclusions, with the commit inside it as well as attached to it. The `sha` field is the same redundancy the status files had, for the same reason: a note can be copied onto another commit, and a reader that only trusted the attachment would believe it.

## A note is a commit, a tree and a blob

```console runnable
$ git rev-parse refs/notes/pipeline; git log --oneline refs/notes/pipeline
c50a6d6a90b4121232edb32f26e39de2d2229d20
c50a6d6 Notes added by 'git notes add'

$ git cat-file -p refs/notes/pipeline^{tree}
100644 blob 732a3d47d17c6d2437cdf6a72579e811c4f9a737	db9a6998c88c4f5a04b48334a230ec09dbd22ec1

$ git cat-file -t $(git rev-parse refs/notes/pipeline^{tree}:$(git rev-parse HEAD))
blob
```

Nothing new is going on underneath, and [[git-internals]] named every piece of it. `refs/notes/pipeline` is a ref pointing at a commit; that commit's tree has one entry per annotated object, named with the **full forty characters of the commit it annotates**; and the entry is a blob holding the note's text.

That is why notes behave the way they do. They are a parallel history, so pushing them is pushing a ref and merging two people's notes is merging two trees. They are addressed by the commit's name, so a note follows a commit and nothing else — not a branch, not a tag. And a rewritten commit has a different name, so it has no note, which this lesson's second round is about to demonstrate the hard way.

## Pushing a ref that is not a branch

```console runnable
$ git push origin refs/notes/pipeline
remote: policy: refs/notes/pipeline accepted        
remote: origin: notes/pipeline is now c50a6d6a90b4        
To /home/learner/lab/capstone/reviewing/origin.git
 * [new reference]   refs/notes/pipeline -> refs/notes/pipeline
```

`git push origin refs/notes/pipeline` names the ref on both sides. The hook's notes case accepts it, the log records it, and `post-receive` says what the origin now holds.

This is the step people forget, and the symptom is a maintainer who cannot see evidence the contributor is sure they produced. `git push` on its own pushes branches: the default `push.default` of `simple` pushes the current branch to its upstream, and nothing in that sentence includes a notes ref.

## Fetch does not bring notes either

```console runnable
$ cd ../day; git fetch -q origin; git for-each-ref refs/notes; git notes --ref=pipeline list | wc -l
0

$ git config get --all remote.origin.fetch; git ls-remote origin "refs/notes/*"
+refs/heads/*:refs/remotes/origin/*
c50a6d6a90b4121232edb32f26e39de2d2229d20	refs/notes/pipeline

$ git fetch origin "refs/notes/*:refs/notes/*"
From /home/learner/lab/capstone/reviewing/origin
 * [new ref]         refs/notes/pipeline -> refs/notes/pipeline

$ sh tools/evidence.sh origin/contrib/ash/health-endpoint
evidence: db9a6998c88c is green on lint, test, build and scan [build: app:db9a6998c88c is sha256:1cb35bf9b718059034013da99df573ff8cc6ba71436922971c488f159c26f12b]

$ sh tools/reviews.sh origin/contrib/ash/health-endpoint
db9a6998c88c
  pipeline  build=success lint=success scan=success test=success
  review    nobody has read it
```

Here is the other half of the same gap, and it is worth seeing in this order. The maintainer fetches — a plain, successful `git fetch` — and has no notes at all. The origin has them, as `git ls-remote` shows. The reason is in the line above it: `remote.origin.fetch` is a single refspec covering `refs/heads/*` — the one [[remotes-and-collaboration]] read apart — and a notes ref is not a head.

Fetch them by name and the gate answers. The same `evidence.sh`, in a clone that has never run a check, reading a claim that travelled with the commit: green on all four, with the image the build produced. `reviews.sh` now says one of its two lines has an answer.

## Integration refused for want of a reader

```console runnable
$ git merge -q --no-ff -m "merge: a health endpoint the deployment can probe" origin/contrib/ash/health-endpoint && git push origin main
remote: policy: db9a6998c88c has no review; main takes work somebody other than its author has read        
To /home/learner/lab/capstone/reviewing/origin.git
 ! [remote rejected] main -> main (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/capstone/reviewing/origin.git'

$ git reset -q --hard origin/main
```

Rule 6, from the other side. The evidence arrived and the origin still says no, because nobody has read the work.

## Recording a reading

```console runnable
$ cat tools/review.sh
#!/bin/sh
# review.sh — one reviewer's verdict on one commit, recorded where the origin can read it
set -eu
sha=$(git rev-parse "${1:?review.sh needs a commit}^{commit}")
verdict=${2:?review.sh needs approved or rejected}
short=$(printf '%.12s' "$sha")
me=$(git config get user.email)
author=$(git log -1 --format=%ae "$sha")
case "$verdict" in
approved | rejected) ;;
*)
	printf 'review: a verdict is approved or rejected, and %s is neither\n' "$verdict" >&2
	exit 1
	;;
esac
if [ "$me" = "$author" ]; then
	printf 'review: %s is by %s, and a review is somebody else reading it\n' "$short" "$author" >&2
	exit 1
fi
printf '{\n  "commit": "%s",\n  "reviewer": "%s",\n  "verdict": "%s",\n  "at": "%s"\n}\n' \
	"$sha" "$me" "$verdict" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" |
	git notes --ref=reviews add -f -F - "$sha"
printf 'review: %s %s %s\n' "$me" "$verdict" "$short"
```

`review.sh` is twenty-three lines and the interesting ones are the guards. A verdict is `approved` or `rejected` and nothing else, because a free-text verdict is a thing a machine has to guess about. And the reviewer may not be the author, which is checked here, in the contributor's own tool, as a courtesy — the origin checks it again, because a check that only runs in the tool you were asked to use is a suggestion.

```console runnable
$ cd ../ash; sh tools/review.sh HEAD approved
review: db9a6998c88c is by ash@yard.example, and a review is somebody else reading it
```

The author of the commit is read out of the commit, and the reviewer out of this repository's configuration. Both are configuration, which is the honest limit of this: `git config set user.email day@yard.example` in ash's clone would produce a review note that passes every test the origin makes. The lesson's last section comes back to that.

## A review that says no

```console runnable
$ cd ../day; sh tools/review.sh origin/contrib/ash/health-endpoint rejected
review: day@yard.example rejected db9a6998c88c

$ git notes --ref=reviews show origin/contrib/ash/health-endpoint
{
  "commit": "db9a6998c88c4f5a04b48334a230ec09dbd22ec1",
  "reviewer": "day@yard.example",
  "verdict": "rejected",
  "at": "2026-10-21T18:02:38Z"
}

$ git push origin refs/notes/reviews
remote: policy: refs/notes/reviews accepted        
remote: origin: notes/reviews is now 3253c13230f3        
To /home/learner/lab/capstone/reviewing/origin.git
 * [new reference]   refs/notes/reviews -> refs/notes/reviews

$ git merge -q --no-ff -m "merge: a health endpoint the deployment can probe" origin/contrib/ash/health-endpoint && git push origin main
remote: policy: the review of db9a6998c88c says rejected        
To /home/learner/lab/capstone/reviewing/origin.git
 ! [remote rejected] main -> main (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/capstone/reviewing/origin.git'

$ git reset -q --hard origin/main; tail -n 1 ../origin.git/policy.log
2026-10-21T18:02:38Z reject refs/heads/main the review of db9a6998c88c says rejected
```

A rejection is evidence too, and it travels the same way. The origin accepts the note — it accepts *any* well-formed review, because recording what a reviewer said is not the same as agreeing with it — and then refuses the integration, naming the verdict.

This is worth contrasting with a hosted service, where *request changes* is a state on a pull request rather than an object in the repository. Here the verdict is attached to a commit, which means that when the commit changes the verdict does not come along — and that is the correct behaviour, as the next two sections show.

## The second round

```console runnable
$ cd ../ash; printf "The deployment probes /health, which serves src/health.html.\n" > docs/HEALTH.md

$ git add docs/HEALTH.md; git commit -q -a --amend --no-edit; git log --oneline -1
4c3a1a7 feat: a health endpoint the deployment can probe

$ git push --force-with-lease origin HEAD
remote: policy: refs/heads/contrib/ash/health-endpoint accepted as p-ash-health-endpoint        
remote: origin: contrib/ash/health-endpoint is offered; the maintainer sees it with tools/proposals.sh        
To /home/learner/lab/capstone/reviewing/origin.git
 + db9a699...4c3a1a7 HEAD -> contrib/ash/health-endpoint (forced update)
```

The reviewer asked for the endpoint to be documented. Ash writes `docs/HEALTH.md` and amends, keeping the contribution to one commit, which is what the project's shape asks for and what [[rewriting-history]] was practice for.

The push needs `--force-with-lease` because the branch no longer fast-forwards. The lease is the safety: it tells the origin to accept the overwrite only if the ref is still where this clone last saw it, so a second contributor who pushed in the meantime is not silently discarded. A bare `--force` would make that promise to nobody.

The origin accepts the forced update — the contribution namespace has no fast-forward rule, because a contribution is a proposal and proposals get rewritten — and re-runs rules 1 and 2 on the new tip, which is why the acceptance line prints again with the proposal's id.

## What changed between the rounds

```console runnable
$ cd ../day; git fetch -q origin; git log --oneline -1 origin/contrib/ash/health-endpoint@{1}
db9a699 feat: a health endpoint the deployment can probe

$ git range-diff main..origin/contrib/ash/health-endpoint@{1} main..origin/contrib/ash/health-endpoint
1:  db9a699 ! 1:  4c3a1a7 feat: a health endpoint the deployment can probe
    @@ Dockerfile
     +	&& cp /tmp/health.html /usr/share/nginx/html/health \
     +	&& rm /tmp/index.html.in /tmp/health.html
     
    + ## docs/HEALTH.md (new) ##
    +@@
    ++The deployment probes /health, which serves src/health.html.
    +
      ## proposals/ash-health-endpoint.json (new) ##
     @@
     +{
```

The maintainer has already read round one. The question now is not *what does this branch do* but *what did the contributor change since I read it*, and `git range-diff` is the command for exactly that.

It takes two ranges — here the branch as it was and the branch as it is, both measured from `main` — pairs their commits up, and prints a diff of the diffs. The header line is the pairing: commit 1 of the old range against commit 1 of the new, with `!` meaning *same commit, different content*. An unchanged commit would be `=`, a dropped one `<`, and an added one `>`.

Inside, the lines with a leading `+` on top of the diff markers are what the new version of this commit adds to what the old version did. Here that is the new file and nothing else: the Dockerfile hunk and the proposal are shown as context, unchanged between rounds. On a ten-commit series rebased onto a moved `main`, this is the only practical way to answer *did they change anything other than the rebase*.

The old tip is addressable because the maintainer's clone remembers where its remote-tracking ref used to point: `origin/contrib/ash/health-endpoint@{1}` is the reflog of that ref, one move ago. That reflog is local, which is worth knowing — it is the maintainer's memory of their own fetches, not something the origin keeps for them.

## The evidence did not follow

```console runnable
$ sh tools/evidence.sh origin/contrib/ash/health-endpoint
evidence: 4c3a1a759169 carries no pipeline evidence; nobody has published a run for it

$ sh tools/reviews.sh origin/contrib/ash/health-endpoint
4c3a1a759169
  pipeline  nothing published
  review    nobody has read it
```

The amended commit has a different name, and notes are addressed by name, so the amended commit has no note. Both the evidence and the review are gone, and the work is back to the state it was in at the start of this lesson.

Git can be told to do otherwise. `notes.rewriteRef` makes `git commit --amend` and `git rebase` copy notes from the old commit to the new one, and for a notes ref holding review comments that is often exactly right. For this one it would be a catastrophe: it would move a statement that four checks passed on one tree onto a different tree, automatically, with nobody deciding anything. The evidence not following a rewrite is not a limitation of notes, it is the property that makes them usable as evidence.

## The second run

```console runnable
$ cd ../ash; sh tools/event.sh
event: events/push-4c3a1a759169.json says 4c3a1a759169 on contrib/ash/health-endpoint

$ act push --eventpath events/push.json -P self-hosted=-self-hosted --env REPO=$PWD 2>&1 | grep -E "status:|Job succeeded|Job failed"
[ci/lint]   | status: lint on 4c3a1a759169 is success
[ci/lint] 🏁  Job succeeded
[ci/test]   | status: test on 4c3a1a759169 is success
[ci/test] 🏁  Job succeeded
[ci/build]   | status: build on 4c3a1a759169 is success
[ci/build] 🏁  Job succeeded
[ci/scan ]   | status: scan on 4c3a1a759169 is success
[ci/scan ] 🏁  Job succeeded

$ sh tools/publish.sh HEAD; git push -q origin refs/notes/pipeline && echo pushed
publish: 4c3a1a759169 now carries 4 conclusions as a note on refs/notes/pipeline
remote: policy: refs/notes/pipeline accepted        
remote: origin: notes/pipeline is now 9c9e56de8b4e        
pushed

$ git notes --ref=pipeline list
ae60cb2a8ae903576acd10d31cba687dae03faa2 4c3a1a759169a8e7cc7d31361c4496969916edbc
732a3d47d17c6d2437cdf6a72579e811c4f9a737 db9a6998c88c4f5a04b48334a230ec09dbd22ec1
```

A new event, a green run, a new note, pushed.

`event.sh` names each event file after the commit it is about and keeps the old ones, copying the
newest to `events/push.json` for the run to use — so the file the run is given is current while the
history of what was asked for stays on disk. The run is the previous lesson's four jobs, and the
grep keeps the lines that say what each one concluded.

The notes ref now holds two notes, one per commit, and both are true about what they name. The one
for the abandoned commit is not wrong, it is simply about something nobody is offering any more.

## Approved

```console runnable
$ cd ../day; git fetch -q origin "refs/notes/*:refs/notes/*"; sh tools/evidence.sh origin/contrib/ash/health-endpoint
evidence: 4c3a1a759169 is green on lint, test, build and scan [build: app:4c3a1a759169 is sha256:958d4b7857db6ad83231478367548bb26db41415bf03ead6b82404513d187a8e]

$ sh tools/review.sh origin/contrib/ash/health-endpoint approved; git push -q origin refs/notes/reviews && echo pushed
review: day@yard.example approved 4c3a1a759169
remote: policy: refs/notes/reviews accepted        
remote: origin: notes/reviews is now d834beb01408        
pushed

$ sh tools/reviews.sh origin/contrib/ash/health-endpoint
4c3a1a759169
  pipeline  build=success lint=success scan=success test=success
  review    approved by day@yard.example
```

The maintainer fetches, asks the gate, gets green for the commit they just reviewed, records the approval and pushes it. `reviews.sh` now answers both its questions, which is precisely the state the origin's two new rules are looking for.

## Integrated

```console runnable
$ git merge --no-ff -m "merge: a health endpoint the deployment can probe" origin/contrib/ash/health-endpoint > /dev/null; git push origin main
remote: origin: main is now dd2ef1c53820        
To /home/learner/lab/capstone/reviewing/origin.git
   b733b08..dd2ef1c  main -> main

$ git log --oneline --graph -4
*   dd2ef1c merge: a health endpoint the deployment can probe
|\  
| * 4c3a1a7 feat: a health endpoint the deployment can probe
|/  
* b733b08 feat: the app, its Dockerfile and the rules for contributing to it
```

The merge lands. `main` is a merge commit whose first parent is the old `main` and whose second parent is the contribution, which is the shape rule 3 has demanded since the first lesson of this capstone, and the shape the hook reads `$p2` out of.

Everything the origin needed was already in its own object store before the push arrived: the branch, the evidence note, the review note. The final push had nothing left to prove.

## Notes do not move backwards

```console runnable
$ cd ../ash; git push origin refs/notes/pipeline~1:refs/notes/pipeline
To /home/learner/lab/capstone/reviewing/origin.git
 ! [rejected]        refs/notes/pipeline~1 -> refs/notes/pipeline (non-fast-forward)
error: failed to push some refs to '/home/learner/lab/capstone/reviewing/origin.git'
hint: Updates were rejected because a pushed branch tip is behind its remote
hint: counterpart. If you want to integrate the remote changes, use 'git pull'
hint: before pushing again.
hint: See the 'Note about fast-forwards' in 'git push --help' for details.

$ git push --force origin refs/notes/pipeline~1:refs/notes/pipeline
remote: policy: notes/pipeline moves forward only; this push would discard notes this origin already holds        
To /home/learner/lab/capstone/reviewing/origin.git
 ! [remote rejected] refs/notes/pipeline~1 -> refs/notes/pipeline (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/capstone/reviewing/origin.git'
```

Ash tries to put the notes ref back where it was one commit ago, which would erase the evidence for
the second commit and leave the origin holding a claim about work nobody is offering. Git refuses
before the origin hears about it: a notes ref is a commit chain like any other, and this push is not
a fast-forward, so the client declines it and says so in the same vocabulary it uses for branches.

Then the same push with `--force`, which is how you find out whether the client-side check was the
only one. It was not. The hook's notes case asks the same question the client did and gives the
answer the project wrote down: what this origin has been told stays told.

The client-side refusal is a courtesy to the person pushing. The hook's refusal is the rule.

## What a note proves, and what it does not

```console runnable
$ git notes --ref=pipeline show HEAD | git notes --ref=pipeline add -f -F - HEAD~1

$ sh tools/evidence.sh HEAD~1
evidence: the note on b733b08fe60b says it is about 4c3a1a759169

$ git notes --ref=pipeline remove HEAD~1
Removing note for object HEAD~1
```

Copying a note from one commit onto another is caught, and by the cheapest possible test: the field
inside the note that says what it is about. The note is attached to the first commit of the project
now, and it still says it is about `59d41f56cb79`, so `evidence.sh` says so and refuses. That is the
same redundancy the status files carried in the previous lesson, for the same reason — a reader that
trusted the attachment alone would believe whatever it was handed.

What is *not* caught is the obvious thing. Ash could write a note by hand saying four checks passed,
put their own commit's name in the `sha` field, attach it, and push it. Every test the origin makes
would pass, because every test the origin makes is about shape and subject. The origin has no idea
which machine ran a pipeline, or whether one ran at all.

That is the honest state of this system, and naming it is more useful than pretending otherwise.
Closing it needs something a forger cannot produce: a signature by a key the origin trusts, over the
claim. The next lesson signs a tag, which is [[signing-and-releases]] pointed at this problem; a project that
wanted signed evidence would have the runner sign the note and the hook verify it against a list of
keys it holds. What that buys is not *the evidence is true* but *this evidence came from the machine
we agreed would produce it*, which is as far as cryptography takes anybody.

## Making the fetch automatic

```console runnable
$ cd ../day; git update-ref -d refs/notes/pipeline; git update-ref -d refs/notes/reviews; git for-each-ref refs/notes | wc -l
0

$ git config set --local --append remote.origin.fetch "+refs/notes/*:refs/notes/*"

$ git config get --all remote.origin.fetch
+refs/heads/*:refs/remotes/origin/*
+refs/notes/*:refs/notes/*

$ git fetch -q origin; git for-each-ref refs/notes
9c9e56de8b4e85b0e2c508715a7f95ddc2498d4a commit	refs/notes/pipeline
d834beb01408de2039bc89069bce657ab06bd375 commit	refs/notes/reviews
```

The maintainer throws their local notes refs away first, so the next fetch has something to prove —
`git update-ref -d` deletes a ref, and after two of them `refs/notes` holds nothing.

Then one line of configuration. `--append` adds a second refspec rather than replacing the first,
which is what you want: the branches refspec is still there, and a notes one sits beside it. The
leading plus makes it a forced update, appropriate for refs you mirror from a server and never edit
locally. From here on a plain `git fetch` brings both notes refs back, which is exactly what the
reviewer wants and exactly what the previous fetch would not do.

Do this in the maintainer's clone and not in a script that runs for everybody. A refspec that
overwrites local notes refs is the right default for somebody who only reads them, and the wrong one
for anybody who writes notes of their own.

## The whole story in one log

```console runnable
$ cat ../origin.git/policy.log
2026-10-21T18:02:36Z accept refs/heads/contrib/ash/health-endpoint db9a6998c88c p-ash-health-endpoint
2026-10-21T18:02:38Z reject refs/heads/main no pipeline evidence has arrived for db9a6998c88c; publish a green run before integrating it
2026-10-21T18:02:38Z accept refs/notes/pipeline c50a6d6a90b4 recorded
2026-10-21T18:02:38Z reject refs/heads/main db9a6998c88c has no review; main takes work somebody other than its author has read
2026-10-21T18:02:38Z accept refs/notes/reviews 3253c13230f3 recorded
2026-10-21T18:02:38Z reject refs/heads/main the review of db9a6998c88c says rejected
2026-10-21T18:02:38Z accept refs/heads/contrib/ash/health-endpoint 4c3a1a759169 p-ash-health-endpoint
2026-10-21T18:02:39Z accept refs/notes/pipeline 9c9e56de8b4e recorded
2026-10-21T18:02:39Z accept refs/notes/reviews d834beb01408 recorded
2026-10-21T18:02:39Z accept refs/heads/main dd2ef1c53820 integrated 4c3a1a759169 approved by day@yard.example
2026-10-21T18:02:39Z reject refs/notes/pipeline notes/pipeline moves forward only; this push would discard notes this origin already holds

$ git -C ../origin.git log --oneline --graph -3 main
*   dd2ef1c merge: a health endpoint the deployment can probe
|\  
| * 4c3a1a7 feat: a health endpoint the deployment can probe
|/  
* b733b08 feat: the app, its Dockerfile and the rules for contributing to it

$ sh tools/reviews.sh main^2
4c3a1a759169
  pipeline  build=success lint=success scan=success test=success
  review    approved by day@yard.example
capture exit 0
```

Eleven lines, in order, written by a hook that has no memory other than this file.

Four refusals, and every one of them names the rule that was not met rather than merely saying no:
three for `main` — no evidence, no review, a review that said no — and one for a notes ref somebody
tried to rewind. Six accepts for things that are not `main` at all: the contribution twice, once per
round, and the two notes refs twice each. And one line this whole lesson was for: `main` moved, it
integrated a named commit, and that commit was approved by a named person.

Read the whole thing top to bottom and it is the contribution's history, told by the only party that
was present for all of it.

The capstone has three things it still needs to do with this. The next lesson releases it, by signing a tag and promoting an image by digest. Then one breaks, and the lesson after that recovers the origin from nothing. And the last one reads this log back, from a deployed image to the commit it came from, to find out whether the story it tells holds up.

## What to remember

- `git log main..branch` is the branch's own commits. `git diff main...branch` — three dots — is the diff from the merge base, which is what the branch changed; two dots in a diff shows you `main`'s own progress backwards.
- A note is a blob, in a tree keyed by the full commit name, on a commit, on a ref under `refs/notes/`. That is why a note belongs to one commit and never follows a rewrite.
- `git notes --ref=NAME add -f -F -` writes a note from standard input into a named notes ref.
- Notes are not pushed by `git push` and not fetched by `git fetch`. Push by name; fetch with `refs/notes/*:refs/notes/*`, or append that refspec to `remote.origin.fetch` once.
- `notes.rewriteRef` makes amends and rebases copy notes forward. Never switch it on for evidence about a tree.
- Enforce evidence and review against the merge's second parent, which is the contribution, not against the merge commit nobody tested.
- Say *no evidence has arrived* differently from *the evidence is not good enough*; the first is usually a forgotten push.
- `git range-diff old-range new-range` compares two rounds of a contribution and tells you what changed between readings; `!` means a commit that stayed but changed.
- `--force-with-lease` overwrites only if the ref is where you last saw it. `--force` promises nothing to anybody.
- A note is a claim. Checking its shape and its subject is cheap and worth doing; checking who made it needs a signature, and without one the gate is only as strong as who can push.
## Tasks

```task
id: review-publish-the-evidence
title: Make the evidence travel
goal: |
  `~/lab/capstone/publishing` holds the lab from the lesson: a policed `origin.git`, the maintainer's clone `day`, and `ash` on `contrib/ash/health-endpoint` with a green pipeline run recorded on its own disk. The origin holds the branch and no notes.

  Working in `ash`, attach that run's conclusions to the commit and send them to the origin. Then, working in `day`, bring in what the origin now holds and save the gate's verdict about the contribution to `evidence.txt` in the lab directory.

  Leave `day`'s configuration as you found it, and do not move `main`.
hints:
  - '`tools/publish.sh` takes a commit and turns what is in `status/` into a note.'
  - 'A notes ref is not a branch, so `git push` on its own does not send it. Name the ref.'
  - '`git fetch` on its own does not bring it either. The lesson fetched with an explicit refspec.'
checks:
  - name: The contribution carries a pipeline note
    run: 'cd /home/learner/lab/capstone/publishing/ash && git notes --ref=pipeline list | wc -l'
    expect: "1"
  - name: The note says which commit it is about
    run: 'cd /home/learner/lab/capstone/publishing/ash && git notes --ref=pipeline show HEAD | grep -c "\"sha\": \"$(git rev-parse HEAD)\""'
    expect: "1"
  - name: It holds four conclusions of success
    run: 'cd /home/learner/lab/capstone/publishing/ash && git notes --ref=pipeline show HEAD | grep -c "\"conclusion\": \"success\""'
    expect: "4"
  - name: And no conclusion in it is anything else
    run: 'cd /home/learner/lab/capstone/publishing/ash && test "$(git notes --ref=pipeline show HEAD | grep -c conclusion)" = 4 && git notes --ref=pipeline show HEAD | grep "\"conclusion\"" | grep -vc success'
    expect: "0"
  - name: The origin holds the same notes ref
    run: 'cd /home/learner/lab/capstone/publishing/ash && git rev-parse --verify --quiet refs/notes/pipeline > /dev/null && test "$(git rev-parse refs/notes/pipeline)" = "$(git -C ../origin.git rev-parse refs/notes/pipeline)" && echo same'
    expect: "same"
  - name: And recorded accepting it
    run: 'cd /home/learner/lab/capstone/publishing && grep -c "accept refs/notes/pipeline" origin.git/policy.log'
    expect: "1"
  - name: The maintainer's clone has the note
    run: 'cd /home/learner/lab/capstone/publishing/day && git notes --ref=pipeline list | wc -l'
    expect: "1"
  - name: The gate is green there for the contribution
    run: 'cd /home/learner/lab/capstone/publishing/day && sh tools/evidence.sh origin/contrib/ash/health-endpoint | grep -c "is green on lint, test, build and scan"'
    expect: "1"
  - name: The saved verdict is about the commit offered
    run: 'cd /home/learner/lab/capstone/publishing && grep -c "^evidence: $(git -C ash rev-parse --short=12 HEAD) is green" evidence.txt'
    expect: "1"
  - name: It was reached without a review
    run: 'cd /home/learner/lab/capstone/publishing/day && sh tools/evidence.sh origin/contrib/ash/health-endpoint > /dev/null && git notes --ref=reviews list | wc -l'
    expect: "0"
  - name: And without moving main
    run: 'cd /home/learner/lab/capstone/publishing/day && sh tools/evidence.sh origin/contrib/ash/health-endpoint > /dev/null && git rev-list --count main'
    expect: "1"
  - name: The clone still fetches branches only
    run: 'cd /home/learner/lab/capstone/publishing/day && sh tools/evidence.sh origin/contrib/ash/health-endpoint > /dev/null && git config get --all remote.origin.fetch | wc -l'
    expect: "1"
setup: |
  REVIEW_DIR=/home/learner/lab/capstone/publishing
  @include shared/review-start.sh
solution: |
  D=/home/learner/lab/capstone/publishing
  cd $D/ash
  sh tools/publish.sh HEAD
  git push origin refs/notes/pipeline
  cd $D/day
  git fetch origin "refs/notes/*:refs/notes/*"
  sh tools/evidence.sh origin/contrib/ash/health-endpoint > $D/evidence.txt 2>&1
  cat $D/evidence.txt
```

```task
id: review-two-refusals
title: Collect both refusals
goal: |
  `~/lab/capstone/refusing` holds the same lab, untouched.

  Make the origin refuse the same integration twice, for two different reasons, and keep what it said.

  First, working in `day`, merge the contribution into `main` with a merge commit and push it. Save both streams of that push to `norun.txt` in the lab directory, then put `main` back where the origin has it. Next, publish the contribution's evidence from `ash` and send it to the origin, bring it into `day`, and try the identical integration again. Save both streams of that push to `noread.txt` and put `main` back again.

  Record no reviews, and leave the origin's `main` where it started.
hints:
  - 'Rule 3 says main advances by merging, so the merge needs `--no-ff`.'
  - 'A refused push changes nothing. `git reset --hard origin/main` puts the clone back.'
  - 'The refusal is written by the origin, so it arrives on the push command''s error stream.'
checks:
  - name: The first refusal names the missing evidence
    run: 'cd /home/learner/lab/capstone/refusing && grep -c "no pipeline evidence has arrived for $(git -C ash rev-parse --short=12 HEAD)" norun.txt'
    expect: "1"
  - name: And says what would fix it
    run: 'cd /home/learner/lab/capstone/refusing && grep -c "publish a green run before integrating it" norun.txt'
    expect: "1"
  - name: The second refusal names the missing reader
    run: 'cd /home/learner/lab/capstone/refusing && grep -c "$(git -C ash rev-parse --short=12 HEAD) has no review" noread.txt'
    expect: "1"
  - name: And says who the reader has to be
    run: 'cd /home/learner/lab/capstone/refusing && grep -c "main takes work somebody other than its author has read" noread.txt'
    expect: "1"
  - name: The second refusal was no longer about evidence
    run: 'cd /home/learner/lab/capstone/refusing && grep -q "has no review" noread.txt && grep -c "no pipeline evidence has arrived" noread.txt'
    expect: "0"
  - name: The origin refused main twice
    run: 'cd /home/learner/lab/capstone/refusing && grep -c "reject refs/heads/main" origin.git/policy.log'
    expect: "2"
  - name: And accepted the evidence in between
    run: 'cd /home/learner/lab/capstone/refusing && grep -c "accept refs/notes/pipeline" origin.git/policy.log'
    expect: "1"
  - name: The origin's main never moved
    run: 'cd /home/learner/lab/capstone/refusing && grep -q "reject refs/heads/main" origin.git/policy.log && git -C origin.git rev-list --count main'
    expect: "1"
  - name: And the maintainer's main is where the origin has it
    run: 'cd /home/learner/lab/capstone/refusing && grep -q "has no review" noread.txt && git -C day rev-parse main origin/main | uniq | wc -l'
    expect: "1"
  - name: Nothing was reviewed to get there
    run: 'cd /home/learner/lab/capstone/refusing && grep -q "has no review" noread.txt && git -C origin.git for-each-ref refs/notes/reviews | wc -l'
    expect: "0"
  - name: The evidence did reach the maintainer
    run: 'cd /home/learner/lab/capstone/refusing/day && sh tools/evidence.sh origin/contrib/ash/health-endpoint | grep -c "is green on lint, test, build and scan"'
    expect: "1"
setup: |
  REVIEW_DIR=/home/learner/lab/capstone/refusing
  @include shared/review-start.sh
solution: |
  D=/home/learner/lab/capstone/refusing
  C=origin/contrib/ash/health-endpoint
  cd $D/day
  git merge -q --no-ff -m "merge: a health endpoint the deployment can probe" $C
  git push origin main > $D/norun.txt 2>&1 || true
  cat $D/norun.txt
  git reset -q --hard origin/main
  cd $D/ash
  sh tools/publish.sh HEAD
  git push -q origin refs/notes/pipeline
  cd $D/day
  git fetch -q origin "refs/notes/*:refs/notes/*"
  git merge -q --no-ff -m "merge: a health endpoint the deployment can probe" $C
  git push origin main > $D/noread.txt 2>&1 || true
  cat $D/noread.txt
  git reset -q --hard origin/main
```

```task
id: review-record-a-reading
title: Record a reading the origin will believe
goal: |
  `~/lab/capstone/reading` holds the same lab, untouched.

  Find out who may record a verdict and what a verdict may say, and then record one properly.

  Working in `ash`, try to approve the contribution and save both streams of the attempt to `own.txt` in the lab directory. Working in `day`, try to record the verdict `looks-fine` on the contribution and save both streams of that attempt to `verdict.txt`. Then, still in `day`, record an approval of the contribution and send it to the origin.

  Do not edit the tools, and do not move `main`.
hints:
  - '`tools/review.sh` takes a commit and a verdict, and it refuses two kinds of nonsense.'
  - 'Both refusals are written to the error stream, so redirect both streams into the file.'
  - 'A reviews note is a ref like any other: it is pushed by name.'
checks:
  - name: The contributor was refused their own work
    run: 'cd /home/learner/lab/capstone/reading && grep -c "is by ash@yard.example, and a review is somebody else reading it" own.txt'
    expect: "1"
  - name: And the refusal named the commit
    run: 'cd /home/learner/lab/capstone/reading && grep -c "^review: $(git -C ash rev-parse --short=12 HEAD) is by" own.txt'
    expect: "1"
  - name: The contributor recorded nothing
    run: 'cd /home/learner/lab/capstone/reading && grep -q "a review is somebody else reading it" own.txt && git -C ash notes --ref=reviews list | wc -l'
    expect: "0"
  - name: The invented verdict was refused
    run: 'cd /home/learner/lab/capstone/reading && grep -c "a verdict is approved or rejected, and looks-fine is neither" verdict.txt'
    expect: "1"
  - name: The review that was recorded is an approval
    run: 'cd /home/learner/lab/capstone/reading/day && git notes --ref=reviews show origin/contrib/ash/health-endpoint | grep -c "\"verdict\": \"approved\""'
    expect: "1"
  - name: It names the maintainer as the reader
    run: 'cd /home/learner/lab/capstone/reading/day && git notes --ref=reviews show origin/contrib/ash/health-endpoint | grep -c "\"reviewer\": \"day@yard.example\""'
    expect: "1"
  - name: And it is about the commit offered
    run: 'cd /home/learner/lab/capstone/reading/day && git notes --ref=reviews show origin/contrib/ash/health-endpoint | grep -c "\"commit\": \"$(git -C ../ash rev-parse HEAD)\""'
    expect: "1"
  - name: Exactly one commit has been reviewed
    run: 'cd /home/learner/lab/capstone/reading/day && git notes --ref=reviews list | wc -l'
    expect: "1"
  - name: The origin holds the same reviews ref
    run: 'cd /home/learner/lab/capstone/reading && git -C day rev-parse --verify --quiet refs/notes/reviews > /dev/null && test "$(git -C day rev-parse refs/notes/reviews)" = "$(git -C origin.git rev-parse refs/notes/reviews)" && echo same'
    expect: "same"
  - name: And recorded accepting it
    run: 'cd /home/learner/lab/capstone/reading && grep -c "accept refs/notes/reviews" origin.git/policy.log'
    expect: "1"
  - name: Nothing was integrated along the way
    run: 'cd /home/learner/lab/capstone/reading && grep -q "accept refs/notes/reviews" origin.git/policy.log && git -C origin.git rev-list --count main'
    expect: "1"
setup: |
  REVIEW_DIR=/home/learner/lab/capstone/reading
  @include shared/review-start.sh
solution: |
  D=/home/learner/lab/capstone/reading
  C=origin/contrib/ash/health-endpoint
  cd $D/ash
  sh tools/review.sh HEAD approved > $D/own.txt 2>&1 || true
  cat $D/own.txt
  cd $D/day
  sh tools/review.sh $C looks-fine > $D/verdict.txt 2>&1 || true
  cat $D/verdict.txt
  sh tools/review.sh $C approved
  git push origin refs/notes/reviews
```

```task
id: review-the-second-round
title: Send it back, then let it in
goal: |
  `~/lab/capstone/rounds` holds the same lab, untouched. This task is the whole story: a contribution read once, sent back, rewritten, read again, and integrated.

  Publish the contribution's evidence from `ash` and send it to the origin. In `day`, bring it in, record a `rejected` verdict on the contribution, send that to the origin, and then try to integrate it anyway — save both streams of that refused push to `rejected.txt` in the lab directory and put `main` back.

  In `ash`, answer the review by adding `docs/HEALTH.md` to the contribution, keeping it to one commit on top of `main`, and offer the rewritten commit to the origin. In `day`, bring in the new tip and save a comparison of the two rounds of this contribution to `rounds.txt`.

  Then finish it: get the rewritten commit a green pipeline run of its own, publish that, record an approval of it, and integrate the contribution into `main` so the origin accepts the push.
hints:
  - 'A rewritten commit has a different name, so the evidence and the review from round one do not come with it.'
  - 'The branch no longer fast-forwards, and `--force-with-lease` is the push that says so safely.'
  - '`git range-diff` takes two ranges. The maintainer''s clone remembers the old tip as `origin/<branch>@{1}`.'
  - 'The pipeline runs on an event, and `tools/event.sh` writes one for the commit that is checked out.'
checks:
  - name: The first round was read and refused
    run: 'cd /home/learner/lab/capstone/rounds && grep -c "the review of .* says rejected" rejected.txt'
    expect: "1"
  - name: And the origin wrote that refusal down
    run: 'cd /home/learner/lab/capstone/rounds && grep -c "reject refs/heads/main the review of .* says rejected" origin.git/policy.log'
    expect: "1"
  - name: The contribution now documents the endpoint
    run: 'cd /home/learner/lab/capstone/rounds/day && git ls-tree --name-only main^2 docs/HEALTH.md'
    expect: "docs/HEALTH.md"
  - name: And it is still one commit on top of main
    run: 'cd /home/learner/lab/capstone/rounds/day && git rev-list --count main^1..main^2'
    expect: "1"
  - name: The comparison pairs the two rounds
    run: 'cd /home/learner/lab/capstone/rounds && grep -c "! 1:" rounds.txt'
    expect: "1"
  - name: And shows what the second round added
    run: 'cd /home/learner/lab/capstone/rounds && grep -c "docs/HEALTH.md (new)" rounds.txt'
    expect: "1"
  - name: Both commits were run and published
    run: 'cd /home/learner/lab/capstone/rounds/ash && git notes --ref=pipeline list | wc -l'
    expect: "2"
  - name: The evidence on the commit that landed is green
    run: 'cd /home/learner/lab/capstone/rounds/day && sh tools/evidence.sh main^2 | grep -c "is green on lint, test, build and scan"'
    expect: "1"
  - name: It was built from the rewritten tree
    run: 'cd /home/learner/lab/capstone/rounds/day && git notes --ref=pipeline show main^2 | grep -c "\"sha\": \"$(git rev-parse main^2)\""'
    expect: "1"
  - name: Both verdicts were recorded
    run: 'cd /home/learner/lab/capstone/rounds/day && git notes --ref=reviews list | wc -l'
    expect: "2"
  - name: And the one on the commit that landed is an approval
    run: 'cd /home/learner/lab/capstone/rounds/day && git notes --ref=reviews show main^2 | grep -c "\"verdict\": \"approved\""'
    expect: "1"
  - name: The origin integrated the rewritten commit
    run: 'cd /home/learner/lab/capstone/rounds && grep -c "accept refs/heads/main .* integrated $(git -C ash rev-parse --short=12 HEAD) approved by day@yard.example" origin.git/policy.log'
    expect: "1"
  - name: Its main is a merge of exactly that commit
    run: 'cd /home/learner/lab/capstone/rounds && test "$(git -C origin.git rev-parse main^2)" = "$(git -C ash rev-parse HEAD)" && echo same'
    expect: "same"
  - name: And the maintainer's main is what the origin has
    run: 'cd /home/learner/lab/capstone/rounds && git -C day rev-parse main^2 > /dev/null && git -C day rev-parse main origin/main | uniq | wc -l'
    expect: "1"
setup: |
  REVIEW_DIR=/home/learner/lab/capstone/rounds
  @include shared/review-start.sh
solution: |
  D=/home/learner/lab/capstone/rounds
  C=origin/contrib/ash/health-endpoint
  cd $D/ash
  sh tools/publish.sh HEAD
  git push -q origin refs/notes/pipeline
  cd $D/day
  git fetch -q origin "refs/notes/*:refs/notes/*"
  sh tools/review.sh $C rejected
  git push -q origin refs/notes/reviews
  git merge -q --no-ff -m "merge: a health endpoint the deployment can probe" $C
  git push origin main > $D/rejected.txt 2>&1 || true
  cat $D/rejected.txt
  git reset -q --hard origin/main
  cd $D/ash
  printf 'The deployment probes /health, which serves src/health.html.\n' > docs/HEALTH.md
  git add docs/HEALTH.md
  git commit -q -a --amend --no-edit
  git push --force-with-lease origin HEAD
  cd $D/day
  git fetch -q origin
  git range-diff main..$C@{1} main..$C > $D/rounds.txt
  cat $D/rounds.txt
  cd $D/ash
  sh tools/event.sh
  act push --eventpath events/push.json -P self-hosted=-self-hosted --env REPO=$PWD > $D/run2.txt 2>&1
  sh tools/publish.sh HEAD
  git push -q origin refs/notes/pipeline
  cd $D/day
  git fetch -q origin "refs/notes/*:refs/notes/*"
  sh tools/evidence.sh $C
  sh tools/review.sh $C approved
  git push -q origin refs/notes/reviews
  git merge -q --no-ff -m "merge: a health endpoint the deployment can probe" $C
  git push origin main
```
## Check yourself

```quiz
id: review-why-the-second-parent
question: "Both new rules in the `pre-receive` hook ask their questions about `$p2`, the merge's second parent, rather than about `$new`, the commit `main` is being moved to. Why is that the only choice that can work?"
options:
  - id: a
    text: "The merge commit was made seconds ago by the maintainer and no pipeline has ever run on it, while the second parent is the contribution that was offered, tested and read"
    correct: true
  - id: b
    text: "A merge commit cannot carry a git note, because notes are addressed by tree and a merge has two of them"
  - id: c
    text: "`$new` is not yet in the origin's object store when `pre-receive` runs, so the hook has no way to look anything up about it"
  - id: d
    text: "Notes made in a clone are attached to the second parent automatically, so that is simply where `git notes` puts them"
explanation: |
  Evidence is about work somebody did and a reading is about work somebody read, and both of those happened to the contribution. The merge commit is a thing the maintainer produced a moment before pushing; demanding evidence for it would demand that the maintainer run a pipeline on a commit that will not exist until they make it, and no review could ever have been recorded for it. So the hook reaches past the merge to `$new^2` and asks there. Answer **b** is wrong about notes twice over: a note is addressed by the annotated object's name, not by its tree, and a merge commit can carry one perfectly well. Answer **c** is the opposite of how a push works — the objects are written to the repository before `pre-receive` runs, which is exactly why the hook can inspect them and why rejecting leaves them unreferenced. Answer **d** invents a behaviour git does not have; `git notes add` annotates the object you name and nothing else.
```

```quiz
id: review-why-fetch-brings-nothing
question: "The origin accepted `refs/notes/pipeline`, and `git ls-remote origin` shows it there. In the maintainer's clone a plain `git fetch origin` then succeeds quietly and `git notes --ref=pipeline list` prints nothing. What is going on?"
options:
  - id: a
    text: "The clone's `remote.origin.fetch` refspec covers `refs/heads/*` and nothing else, and a notes ref is not a head"
    correct: true
  - id: b
    text: "The notes arrived but are stored under `refs/remotes/origin/notes/pipeline`, so the local `--ref=pipeline` is looking in the wrong place"
  - id: c
    text: "Notes are fetched lazily, and the objects only come down the first time something asks for a note that is missing"
  - id: d
    text: "The fetch skipped them because the clone has no notes ref of its own to fast-forward, and a fetch will not create a ref it did not clone"
explanation: |
  A fetch brings exactly what its refspec names. The default one a clone is given is `+refs/heads/*:refs/remotes/origin/*`, so branches come down and everything else — notes, and any other ref namespace a project invents — stays on the server. The fetch is not failing or hiding anything; it is doing precisely what it was configured to do, which is why the symptom is so confusing in practice. Answer **b** describes a mapping nothing sets up: notes are fetched into `refs/notes/*` by the refspec in the lesson, and the clone in question has no notes refs at all, as `git for-each-ref refs/notes` shows. Answer **c** invents a lazy-fetch mechanism that git does not have for notes; partial clone fetches objects on demand, but it does not conjure refs. Answer **d** is wrong because a fetch creates refs all the time — that is how a new branch appears in a clone — and the notes ref is created the moment you ask for it by name.
```

```quiz
id: review-why-the-note-did-not-follow
question: "Ash amends the contribution to add a file. Both the pipeline evidence and the review disappear, and `evidence.sh` says the commit carries nothing. Git has a setting, `notes.rewriteRef`, that would have copied the notes onto the amended commit. Why must this project leave it off for `refs/notes/pipeline`?"
options:
  - id: a
    text: "It would move a statement that four checks passed on one tree onto a different tree, automatically and with nobody deciding anything"
    correct: true
  - id: b
    text: "It would break the origin's hook, which refuses any notes push whose ref moved for a reason other than a new note"
  - id: c
    text: "It only works for rebases and would copy nothing here, so switching it on would give a false sense of safety"
  - id: d
    text: "It copies notes in the direction the origin cannot follow, leaving the maintainer's clone and the origin permanently disagreeing about the same commit"
explanation: |
  The evidence says that a named commit was built, tested and scanned. An amended commit is a different tree with a different name, and nothing has run on it. Copying the note forward would produce a claim that is simply false, made by a setting rather than by a person, and the gate would then wave it through — which is worse than the gate failing, because it fails silently in the direction of yes. The note not following a rewrite is the property that makes it usable as evidence, and for a notes ref holding review *comments* the same setting is often exactly right. Answer **b** invents a rule the hook does not have; it checks that the notes ref moves forward, and a copied note would move it forward like any other. Answer **c** is wrong on the facts: `notes.rewriteRef` applies to `git commit --amend` as well as to rebase, which is precisely the case in this lesson. Answer **d** describes a sync problem that would not arise — a copied note is pushed and fetched like any other, and the disagreement here is not about refs but about truth.
```

```quiz
id: review-what-the-note-proves
question: "Ash copies the evidence note from the contribution onto the project's first commit, and `evidence.sh` refuses it. What does that refusal actually establish about the evidence the origin trusts?"
options:
  - id: a
    text: "That the evidence says which commit it is about, so it cannot be moved onto another one — but nothing about who wrote it, which only a signature could answer"
    correct: true
  - id: b
    text: "That only the machine which ran the pipeline can produce a note the origin will accept, since the conclusions are derived from the status files"
  - id: c
    text: "That the origin verified the four conclusions against its own copy of the run, and found the copied note disagreed with them"
  - id: d
    text: "That a note copied between commits loses its attachment, so git itself rejected the second `git notes add`"
explanation: |
  The check that caught the copy is one comparison: the `sha` field inside the note against the name of the commit it hangs on. That is cheap and worth having, and it is the whole of what it proves — the note is about the commit it is attached to. It says nothing about where the note came from. Ash could write four green conclusions by hand, put their own commit's name in the `sha` field and push it, and every test the origin makes would pass, because every test the origin makes is about shape and subject. Closing that needs a signature by a key the origin trusts. Answer **b** is the comfortable assumption the lesson sets out to break: `publish.sh` is a convenience, not a gate, and nothing stops a note being written by hand. Answer **c** credits the origin with knowledge it does not have — it never runs the pipeline and holds no status files, which is the reason the evidence has to travel at all. Answer **d** is contradicted by the output: the second `git notes add` succeeded without complaint, and the refusal came from the tool reading the note afterwards.
```
