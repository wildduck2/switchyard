---
id: build-the-pipeline
title: "Build the pipeline"
summary: "The origin accepts work in the right shape and knows nothing about whether it works. This lesson gives the project a four-job pipeline — lint, test, build, scan — run locally with `act` from an event file, and makes every run leave a status record filed under the exact commit it was about. Then it tries to fool that record with a stale event file, an amended commit, a failing test and a refused scan, and watches which of the three states a gate has to tell apart."
minutes: 120
objectives:
  - "Run a four-job pipeline locally with `act`, from an event file rather than from whatever is checked out"
  - "Find out where a runner's own `GITHUB_SHA` comes from, and why a project should not build its evidence on it"
  - "Refuse to attest a commit the working tree is not on"
  - "Chain jobs with `needs` and read the stage plan `act --list` prints"
  - "Record one status per check per commit, with the commit inside the record as well as in its path"
  - "Separate the three states a gate must never confuse, which are green, failed, and never run"
  - "Watch evidence stay with the commit it was made about when the branch moves on"
  - "Write the gate the next lesson installs in the origin's hook"
sources:
  - title: "act: usage"
    url: https://nektosact.com/usage/index.html
  - title: "GitHub Actions: workflow syntax"
    url: https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax
  - title: "GitHub Actions: store information in variables"
    url: https://docs.github.com/en/actions/tutorials/store-and-share-data/variables
  - title: "GitHub REST API: commit statuses"
    url: https://docs.github.com/en/rest/commits/statuses
resources:
  - title: "Webhook events and payloads, push"
    url: https://docs.github.com/en/webhooks/webhook-events-and-payloads#push
    kind: reference
    note: "The real shape of the event file this lab writes by hand. Worth skimming for how much a hosted run knows about a push that a local run has to be told."
  - title: "Continuous delivery: the deployment pipeline"
    url: https://continuousdelivery.com/implementing/patterns/
    kind: docs
    note: "Where the stage-by-stage idea comes from, and why the later stages are the expensive ones. Written before hosted CI existed, which is why none of it is about a particular product."
  - title: "act: runners and the host executor"
    url: https://nektosact.com/usage/runners.html
    kind: reference
    note: "What the self-hosted label maps to, and what act does differently from GitHub's runners."
---

The origin from the previous lesson is strict about shape and completely incurious about substance. A contribution lands if it is in the right namespace with a valid proposal, and nothing has asked whether the project still builds. `docs/CONTRIBUTING.md` already has a fifth rule saying a contribution is read with its pipeline evidence, and that rule is a request rather than a rule, because there is no pipeline and nothing to read.

Building one is two jobs, and the second is the one people get wrong. The easy half is running checks — lint, test, build an image, scan it. The hard half is leaving behind an answer that is still worth something later: an answer that says *which commit* it is about, that cannot be confused with the answer for a different commit, and that a gate can read without trusting whoever is standing in front of it. Hosted CI makes the first half feel like the whole problem, because the service quietly does the second half for you. Every status it records is attached to a commit, in a database you cannot edit. Locally, you do that part yourself.

So this lesson runs the pipeline with `act`, and spends most of its effort on the evidence.

## What the lab starts with

```console runnable
$ /bin/ls; cat VERSION; cat .gitignore
Dockerfile
VERSION
docs
proposals
src
tools
0.1.0
status/
logs/
dist/
events/

$ /bin/ls .github/workflows tools
.github/workflows:
ci.yml

tools:
build.sh
event-sha.sh
event.sh
lint.sh
proposals.sh
propose.sh
require.sh
same-commit.sh
scan.sh
status.sh
statuses.sh
test.sh

$ git log --oneline -2; git status --short --branch
86ba618 feat: a health endpoint the deployment can probe
2a388bd feat: the app, its Dockerfile and the rules for contributing to it
## contrib/ash/health-endpoint

$ /bin/ls status
ls: cannot access 'status': No such file or directory
```

The project has grown. `VERSION` holds `0.1.0`, there is a `.github/workflows/ci.yml`, and `tools/` has ten more scripts than it did: four are the checks the pipeline runs, three are about recording and reading what happened, two are about the event, and one is the guard.

`.gitignore` is worth reading first, because it says which of the directories about to appear are *working files* rather than *the project*. None of `status/`, `logs/`, `dist/` or `events/` is committed. That is a deliberate choice and it has a consequence the last lesson of the capstone will have to deal with: evidence that is not in a commit is not in a clone either, so it lives on exactly one machine until something copies it somewhere.

`ash` is on `contrib/ash/health-endpoint`, one commit ahead of `main`, and the origin has already accepted it. That commit is the subject of everything below. And `status` does not exist yet, because no pipeline has ever run here.

## The rule nobody enforces yet

```console runnable
$ tail -n 9 docs/CONTRIBUTING.md

5. A contribution is read with its pipeline evidence. `tools/require.sh <commit>` must be green
   on lint, test, build and scan for the exact commit offered — not for the branch, for the
   commit. The origin does not enforce this one yet.

`tools/propose.sh <topic> "<title>"` starts a contribution that satisfies rules 1 and 2.
`tools/proposals.sh` reads every contribution offered to the origin.
`tools/event.sh` writes the event a pipeline run is about, and `.github/workflows/ci.yml` is the
pipeline itself.
```

Rule 5 is the one this lesson serves, and the wording is chosen carefully: *for the exact commit offered — not for the branch, for the commit*. A branch is a name that moves. Asking whether a branch is green is asking a question that goes stale between the asking and the answering, and the whole of this lesson's second half is that distinction being demonstrated rather than asserted.

## The pipeline

```console runnable
$ cat .github/workflows/ci.yml
name: ci
on: [push]
jobs:
  lint:
    runs-on: self-hosted
    steps:
      - name: the commit this run is about
        run: |
          cd "$REPO"
          sha=$(sh tools/event-sha.sh "$GITHUB_EVENT_PATH")
          sh tools/same-commit.sh "$sha" "$GITHUB_REF_NAME"
          echo "SHA=$sha" >> "$GITHUB_ENV"
      - name: lint
        run: |
          cd "$REPO"
          mkdir -p logs
          s=$(printf '%.12s' "$SHA")
          if sh tools/lint.sh > "logs/lint-$s.log" 2>&1; then c=success; else c=failure; fi
          sh tools/status.sh "$SHA" lint "$c" "$(tail -n 1 "logs/lint-$s.log")"
          cat "logs/lint-$s.log"
          [ "$c" = success ]
  test:
    needs: lint
    runs-on: self-hosted
    steps:
      - name: the commit this run is about
        run: |
          cd "$REPO"
          sha=$(sh tools/event-sha.sh "$GITHUB_EVENT_PATH")
          sh tools/same-commit.sh "$sha" "$GITHUB_REF_NAME"
          echo "SHA=$sha" >> "$GITHUB_ENV"
      - name: test
        run: |
          cd "$REPO"
          mkdir -p logs
          s=$(printf '%.12s' "$SHA")
          if sh tools/test.sh "$(cat VERSION)" "$s" > "logs/test-$s.log" 2>&1; then c=success; else c=failure; fi
          sh tools/status.sh "$SHA" test "$c" "$(tail -n 1 "logs/test-$s.log")"
          cat "logs/test-$s.log"
          [ "$c" = success ]
  build:
    needs: test
    runs-on: self-hosted
    steps:
      - name: the commit this run is about
        run: |
          cd "$REPO"
          sha=$(sh tools/event-sha.sh "$GITHUB_EVENT_PATH")
          sh tools/same-commit.sh "$sha" "$GITHUB_REF_NAME"
          echo "SHA=$sha" >> "$GITHUB_ENV"
      - name: build
        run: |
          cd "$REPO"
          mkdir -p logs
          s=$(printf '%.12s' "$SHA")
          if sh tools/build.sh "$SHA" > "logs/build-$s.log" 2>&1; then c=success; else c=failure; fi
          sh tools/status.sh "$SHA" build "$c" "$(tail -n 1 "logs/build-$s.log")"
          cat "logs/build-$s.log"
          [ "$c" = success ]
  scan:
    needs: build
    runs-on: self-hosted
    steps:
      - name: the commit this run is about
        run: |
          cd "$REPO"
          sha=$(sh tools/event-sha.sh "$GITHUB_EVENT_PATH")
          sh tools/same-commit.sh "$sha" "$GITHUB_REF_NAME"
          echo "SHA=$sha" >> "$GITHUB_ENV"
      - name: scan
        run: |
          cd "$REPO"
          mkdir -p logs
          s=$(printf '%.12s' "$SHA")
          if sh tools/scan.sh "$SHA" > "logs/scan-$s.log" 2>&1; then c=success; else c=failure; fi
          sh tools/status.sh "$SHA" scan "$c" "$(tail -n 1 "logs/scan-$s.log")"
          cat "logs/scan-$s.log"
          [ "$c" = success ]
```

Four jobs, each with two steps, and the file is mostly repetition on purpose — a reader should be able to understand one job and know all four.

`on: [push]` is the trigger. On GitHub that means the workflow runs when somebody pushes; here it means `act push` selects this workflow. One thing to be clear about, because it is a real difference rather than a detail: **act does not apply the event filters.** A workflow restricted to one branch still runs locally when you say `act push` with an event file naming another. Locally the filter is you.

`runs-on: self-hosted` names a runner label. GitHub would look for a self-hosted runner registered to the repository; act is told what to do with the label on the command line, which a later section gets to.

Each job's first step is the guard, and the only step that is not about a check:

```
          cd "$REPO"
          sha=$(sh tools/event-sha.sh "$GITHUB_EVENT_PATH")
          sh tools/same-commit.sh "$sha" "$GITHUB_REF_NAME"
          echo "SHA=$sha" >> "$GITHUB_ENV"
```

Three mechanisms in four lines.

`$GITHUB_EVENT_PATH` is the path to the event payload on disk. Every run has one, hosted or local, and it is the authoritative statement of what the run is for. `$GITHUB_REF_NAME` is the branch the event names, used here only in a message.

`$GITHUB_ENV` is a file, not a variable. A step appends lines of the form NAME=value to it, and every *later step in the same job* starts with those names in its environment. That is how a value computed in one step reaches the next one, and it is scoped to the job — a later job sees nothing of it, which is why all four jobs compute the commit again instead of inheriting it. Passing values between *jobs* is `outputs`, and on a real runner it is the only way, because jobs do not share a filesystem. The syntax for both is in [[github-actions]].

And `cd "$REPO"` is the lab's one visible compromise, which the section on the green run explains.

The second step of each job is the same shape with one word changed. Here are the last four lines of the lint job's:

```
          if sh tools/lint.sh > "logs/lint-$s.log" 2>&1; then c=success; else c=failure; fi
          sh tools/status.sh "$SHA" lint "$c" "$(tail -n 1 "logs/lint-$s.log")"
          cat "logs/lint-$s.log"
          [ "$c" = success ]
```

Read the order. The check runs and its exit status is captured into a variable rather than allowed to end the step; the status is recorded *whatever happened*; the log is printed so a human watching the run can see it; and only then does the step fail, with a bare test, if the check failed. Putting the record before the failure is the whole trick, and it is not an optimisation. A step that records evidence only when it passes produces a project where every commit is either green or unknown, and a gate cannot tell a failure from a check that never ran.

GitHub has a feature for exactly this, an `if: always()` condition on a later step, and it exists because people kept writing pipelines that lost their own failures.

## Four jobs, four stages

```console runnable
$ act --list -P self-hosted=-self-hosted
time="2026-10-21T17:30:41Z" level=info msg="Using docker host 'unix:///var/run/docker.sock', and daemon socket 'unix:///var/run/docker.sock'"
Stage  Job ID  Job name  Workflow name  Workflow file  Events
0      lint    lint      ci             ci.yml         push  
1      test    test      ci             ci.yml         push  
2      build   build     ci             ci.yml         push  
3      scan    scan      ci             ci.yml         push  
```

`act --list` reads the workflows and prints the plan without running anything. The stage column is the useful part: each job's `needs` puts it behind the one it depends on, so this pipeline is four stages of one job each, in the order lint, test, build, scan.

That order is a cost decision, not a taste one. Linting takes milliseconds, the test takes a few more, the build takes half a second here and minutes on a real project, and the scan needs the build to have happened. Putting the cheap checks first means a missing semicolon costs you a few milliseconds instead of a build. Jobs with no `needs` between them would run concurrently, which is the right answer when two checks are independent and you are paying for wall-clock time, at the cost of a log that interleaves.

It also means a failure early in the chain leaves the later jobs *not run at all*. Remember that, because it comes back as the second of the three states a gate has to handle.

## Which commit is a run about

```console runnable
$ cat tools/event.sh
#!/bin/sh
# event.sh — write the push event a run of the pipeline is about
set -eu
ref=$(git symbolic-ref HEAD)
sha=$(git rev-parse HEAD)
before=$(git rev-parse --verify --quiet "$sha^" || echo 0000000000000000000000000000000000000000)
subject=$(git log -1 --format=%s | sed 's/\\/\\\\/g; s/"/\\"/g')
mkdir -p events
f="events/push-$(printf '%.12s' "$sha").json"
cat > "$f" <<JSON
{
  "ref": "$ref",
  "before": "$before",
  "after": "$sha",
  "head_commit": { "id": "$sha", "message": "$subject" },
  "pusher": { "email": "$(git config get user.email)" },
  "repository": { "name": "app", "full_name": "yard/app", "default_branch": "main" }
}
JSON
cp "$f" events/push.json
printf 'event: %s says %.12s on %s\n' "$f" "$sha" "${ref#refs/heads/}"

$ cat tools/event-sha.sh
#!/bin/sh
# event-sha.sh — the commit an event file is about, which is a different question from what is
# checked out where the job runs: a runner fills GITHUB_SHA from its own repository, and the
# event file is the only thing that says which push this run is for.
set -eu
python3 -I -c 'import json, sys
e = json.load(open(sys.argv[1]))
sha = e.get("after") or e.get("head_commit", {}).get("id") or ""
if len(sha) != 40:
    sys.exit("event-sha: %s does not name a commit" % sys.argv[1])
print(sha)' "${1:?event-sha.sh needs an event file}"
```

`tools/event.sh` writes the event file. It reads the branch from `git symbolic-ref HEAD`, the commit from `git rev-parse HEAD`, the parent as the `before` field, the subject of the commit as the message, and the pusher's address from the local configuration, and writes a push payload with those values. The file is named for the commit it is about, and copied to `events/push.json` so there is always a *current* one and always a record of the older ones. That naming is what makes the stale-file demonstration below possible, and on a hosted service the equivalent files are kept for you.

`tools/event-sha.sh` is five lines and a comment that gives away the point of the whole section. It reads `after` out of the event, falls back to the head commit's id, insists on a forty-character value, and prints it.

Why not use `$GITHUB_SHA`, which every runner sets and which is meant to be exactly this value? Because **the two are not the same thing here, and this lesson measures it.** GitHub fills `GITHUB_SHA` from the event: for a push it is the commit the push landed on. Act fills it from the repository it was started in, which is the current `HEAD`, regardless of what the event file says. When those agree, nothing is wrong. When they disagree, a pipeline built on `GITHUB_SHA` files its evidence under whatever the runner happened to have checked out, which is the one value that is guaranteed *not* to be under the control of the thing that asked for the run.

So the project reads the event. It is the same value on GitHub, it is the right value locally, and it is the value the person who asked for the run actually named.

## The guard

```console runnable
$ cat tools/same-commit.sh
#!/bin/sh
# same-commit.sh — refuse to attest a commit this working tree is not on
set -eu
claimed=${1:?same-commit.sh needs the commit the event names}
branch=${2:-unknown}
head=$(git rev-parse HEAD)
if [ "$claimed" != "$head" ]; then
	printf 'pipeline: the event names %.12s and the repository is at %.12s; this run would attest a commit it is not testing\n' \
		"$claimed" "$head" >&2
	printf 'pipeline: the runner set GITHUB_SHA to %.12s, which follows the repository and not the event\n' \
		"${GITHUB_SHA:-none}" >&2
	exit 1
fi
printf 'pipeline: testing %.12s on %s\n' "$claimed" "$branch"
```

Eleven lines, and they are the difference between evidence and decoration.

The event says which commit the run is about. The working tree is what the checks will actually read. Those two can differ — trivially, by running an old event file against a repository that has moved on — and when they differ, every status the run writes is a sentence of the form *commit X is green*, produced by testing something else. There is no way to detect that afterwards from the records, because the records look exactly like honest ones.

So every job starts by comparing the claim to the fact and refusing to go on if they disagree. The refusal names both commits, and then names `GITHUB_SHA` as well, which is how this lesson proves the claim in the previous section instead of asking you to take it on trust: in a refused run you can see the runner's value sitting on the repository's side of the disagreement.

On a hosted runner the same guard is still worth having, for a different failure. A job that checks out a branch by name instead of by commit gets whatever the branch points at when the job starts, which on a busy repository is not always the commit that triggered the run.

## The checks that need nothing built

```console runnable
$ cat tools/lint.sh
#!/bin/sh
# lint.sh — the checks that need nothing built
set -eu
n=0
for f in tools/*.sh; do
	if ! sh -n "$f"; then
		printf 'lint: %s is not valid shell\n' "$f"
		exit 1
	fi
	n=$((n + 1))
done
p=0
for f in proposals/*.json; do
	if ! python3 -I -c 'import json, sys; json.load(open(sys.argv[1]))' "$f" 2> /dev/null; then
		printf 'lint: %s is not valid JSON\n' "$f"
		exit 1
	fi
	p=$((p + 1))
done
if ! grep -qE '^FROM [a-z0-9./-]+:[a-z0-9._-]+$' Dockerfile; then
	printf 'lint: the Dockerfile does not pin its base image to a tag\n'
	exit 1
fi
if ! grep -qE '^[0-9]+\.[0-9]+\.[0-9]+$' VERSION; then
	printf 'lint: VERSION is not three numbers\n'
	exit 1
fi
if ! grep -q '@VERSION@' src/index.html.in; then
	printf 'lint: src/index.html.in has no @VERSION@ for the build to fill in\n'
	exit 1
fi
printf 'lint: %s scripts parse, %s proposals are valid JSON, the base image is pinned, VERSION is %s\n' \
	"$n" "$p" "$(cat VERSION)"

$ cat tools/test.sh
#!/bin/sh
# test.sh — the app's behaviour, produced the way the image produces it
set -eu
v=${1:-0.0.0}
r=${2:-unknown}
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
sed -e "s/@VERSION@/$v/" -e "s/@REVISION@/$r/" src/index.html.in > "$t/index.html"
if grep -q '@' "$t/index.html"; then
	printf 'test: the rendered page still has a placeholder in it: %s\n' "$(tr '\n' ' ' < "$t/index.html")"
	exit 1
fi
if ! grep -q "^app $v $r\$" "$t/index.html"; then
	printf 'test: the page does not say the version and revision it was built from: %s\n' "$(tr '\n' ' ' < "$t/index.html")"
	exit 1
fi
if [ "$(cat src/health.html)" != ok ]; then
	printf 'test: the health page must be exactly ok, and it says [%s]\n' "$(cat src/health.html)"
	exit 1
fi
printf 'test: the page renders to [%s] and the health page says ok\n' "$(tr '\n' ' ' < "$t/index.html")"
```

`lint.sh` is five checks over the repository as text. Every script in `tools/` parses as shell — `sh -n` reads and parses without executing, which is the whole of a shell linter you can rely on existing. Every file in `proposals/` is valid JSON. The `Dockerfile` pins its base image to a tag rather than taking whatever `latest` means today. `VERSION` is three numbers. And `src/index.html.in` still has the placeholder the build fills in. Its success line counts what it checked, which is what makes the status record afterwards worth reading: *12 scripts parse, 2 proposals are valid JSON* is a sentence you can compare between two commits.

`test.sh` tests the app by doing what the image does. It renders the template with `sed`, then makes three assertions about the result: that no placeholder survived, that the page says exactly the version and revision it was given, and that the health page is exactly `ok`. It takes the version and revision as arguments, which is what lets the same script be run by hand and by the pipeline with the real commit.

Note what the test does *not* do. It does not start a container, make an HTTP request, or wait for anything. There is a real test of the running image later in the capstone, and this is not it — [[testing-in-pipelines]] is where the difference between the cheap check and the expensive one gets its vocabulary. A test that renders the same template the build renders catches the mistake that actually happens — a typo in a placeholder — in six milliseconds and with no Docker involved.

## The two that need an image

```console runnable
$ cat tools/build.sh
#!/bin/sh
# build.sh — the image for one commit, tagged with the commit it came from
set -eu
sha=${1:?build.sh needs the commit it is building}
short=$(printf '%.12s' "$sha")
docker build -q --build-arg VERSION="$(cat VERSION)" --build-arg REVISION="$short" -t "app:$short" . > /dev/null
id=$(docker image inspect "app:$short" --format '{{.Id}}')
mkdir -p dist
printf '%s\n' "$id" > "dist/image-$short.txt"
printf 'build: app:%s is %s\n' "$short" "$id"

$ cat tools/scan.sh
#!/bin/sh
# scan.sh — what this project refuses to ship inside an image
set -eu
sha=${1:?scan.sh needs the commit that was built}
short=$(printf '%.12s' "$sha")
img="app:$short"
if ! docker image inspect "$img" > /dev/null 2>&1; then
	printf 'scan: there is no %s to scan; the build comes first\n' "$img"
	exit 1
fi
left=$(docker run --rm --entrypoint sh "$img" -c 'ls /tmp 2> /dev/null' || true)
if [ -n "$left" ]; then
	printf 'scan: %s still carries what the build copied in: %s\n' "$img" "$(echo $left)"
	exit 1
fi
creds=$(docker run --rm --entrypoint sh "$img" -c \
	'grep -r -l -i -E "private key|secret_access_key|password[[:space:]]*=" /usr/share/nginx/html 2> /dev/null' || true)
if [ -n "$creds" ]; then
	printf 'scan: %s has something credential-shaped in it: %s\n' "$img" "$(echo $creds)"
	exit 1
fi
page=$(docker run --rm --entrypoint sh "$img" -c 'cat /usr/share/nginx/html/index.html')
if ! printf '%s' "$page" | grep -q "$short"; then
	printf 'scan: the page in %s does not name the commit it came from: %s\n' "$img" "$page"
	exit 1
fi
printf 'scan: %s has no leftovers, nothing credential-shaped, and a page naming %s\n' "$img" "$short"
```

`build.sh` builds the image with the version and the short commit as build arguments and tags it with that short commit. Two details carry weight later. The tag is the commit, so an image can always be traced back to what it was built from without asking anyone, and the capstone's audit lesson does exactly that. And the image id is written both to a file under `dist/` and into its own line of output, which the pipeline turns into the build status's note, so the gate can print the image when it says a commit is green.

`scan.sh` is the honest part of this lesson. A real scan job asks a vulnerability scanner whether the image's packages have known CVEs, and that requires a vulnerability database the scanner downloads from the internet, which this sandbox does not have. Rather than pretend, the scan here is the half you can do offline, and it is a half worth doing: the image carries nothing the build left in `/tmp`, nothing credential-shaped anywhere it serves from, and a page that names the commit it was built from. Those are three real policies, each of them a thing that has gone wrong in real projects, and each of them checked by running the image rather than by reading the Dockerfile.

What a real scan job would add on top is a scanner such as `trivy image` against a current database, a severity threshold that decides what fails the build, and an SBOM written beside the image so the question can be asked again later without the image. The shape of this job — run it after the build, record a status, fail the step — is the same either way.

## Recording what happened

```console runnable
$ cat tools/status.sh
#!/bin/sh
# status.sh — record what one check concluded about one commit
set -eu
sha=${1:?status.sh needs a commit}
check=${2:?status.sh needs a check name}
conclusion=${3:?status.sh needs a conclusion}
note=$(printf '%s' "${4:-}" | sed 's/\\/\\\\/g; s/"/\\"/g')
d="status/$sha"
mkdir -p "$d"
cat > "$d/$check.json" <<JSON
{
  "sha": "$sha",
  "check": "$check",
  "conclusion": "$conclusion",
  "workflow": "${GITHUB_WORKFLOW:-none}",
  "run": "${GITHUB_RUN_ID:-0}",
  "at": "$(date -u +%Y-%m-%dT%H:%M:%SZ)",
  "note": "$note"
}
JSON
printf 'status: %s on %.12s is %s\n' "$check" "$sha" "$conclusion"

$ cat tools/statuses.sh
#!/bin/sh
# statuses.sh — every check recorded against one commit
set -eu
sha=$(git rev-parse "${1:?statuses.sh needs a commit}^{commit}")
d="status/$sha"
printf '%.12s\n' "$sha"
if [ ! -d "$d" ]; then
	printf '  nothing has been recorded about this commit\n'
	exit 0
fi
for f in "$d"/*.json; do
	python3 -I -c 'import json, sys
p = json.load(open(sys.argv[1]))
print("  %-5s %-7s %s" % (p["check"], p["conclusion"], p["note"]))' "$f"
done
```

`status.sh` writes one file per check per commit, under a directory named for the full commit, holding the commit, the check, the conclusion, the workflow and run that produced it, a timestamp, and the note. Four things about that are chosen rather than incidental.

The commit is in the path **and** in the file. That looks redundant until you ask what a gate should do with a status that is filed under one commit and says it is about another, which is what a copied directory looks like. `require.sh` checks, and the answer is to refuse.

The directory is the full forty characters, not the short form. A short commit is for humans and for messages; a path is an identifier, and identifiers get the whole thing.

The conclusion is a word, and it is GitHub's word — `success` or `failure`, the same values the commit statuses API uses — so the lab's records and a hosted service's records say the same thing in the same vocabulary. [[hosted-project-workflows]] is where those statuses turn into a green tick on a pull request.

And the note is one line of prose from the check itself, escaped for JSON. A status that only says *failure* sends you to the log; a status that says *the rendered page still has a placeholder in it* often does not.

`statuses.sh` reads them back for one commit, as one line per check. The checks come out alphabetical — build, lint, scan, test — because that is the order the files glob in, which is not the order the pipeline ran them. Worth noticing rather than fixing: the record is a set of facts about a commit, not a transcript of a run.

## The gate

```console runnable
$ cat tools/require.sh
#!/bin/sh
# require.sh — four green checks for exactly this commit, or the reason there are not
set -eu
sha=$(git rev-parse "${1:?require.sh needs a commit}^{commit}")
short=$(printf '%.12s' "$sha")
field() {
	python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1])).get(sys.argv[2], ""))' "$1" "$2"
}
image=none
for c in lint test build scan; do
	f="status/$sha/$c.json"
	if [ ! -f "$f" ]; then
		printf 'require: there is no %s status for %s; the pipeline has not run on this commit\n' "$c" "$short" >&2
		exit 1
	fi
	if [ "$(field "$f" sha)" != "$sha" ]; then
		printf 'require: the %s status filed under %s is about %.12s\n' "$c" "$short" "$(field "$f" sha)" >&2
		exit 1
	fi
	v=$(field "$f" conclusion)
	if [ "$v" != success ]; then
		printf 'require: %s on %s concluded %s\n' "$c" "$short" "$v" >&2
		exit 1
	fi
	if [ "$c" = build ]; then
		image=$(field "$f" note)
	fi
done
printf 'require: %s is green on lint, test, build and scan [%s]\n' "$short" "$image"
```

`require.sh` is the reason the rest exists, and it is the piece the next lesson installs in the origin's hook, using the machinery of [[hooks-and-policy]].

It resolves whatever you hand it — a ref, a short commit, `HEAD` — into a full commit, so the gate and the person agree on what is being asked about. Then for each of the four checks, in the pipeline's order, it refuses for one of three reasons and says which:

- there is no status file, so *the pipeline has not run on this commit*;
- the file is filed under this commit but says it is about another one;
- the conclusion is not `success`.

Only when all four are green does it print a verdict, with the image from the build status in brackets. One sentence to say yes, three specific sentences to say no.

Those three refusals are the three states, and a gate that collapses them is a gate that lies in both directions. *No status* is not *failed*: it usually means an earlier stage failed, or that nobody ran anything. *Failed* is not *no status*: treating a failure as missing evidence invites somebody to delete the file and call it unknown. And a status about another commit is neither — it is a mistake or a forgery, and it has to be named as its own thing.

## The event file

```console runnable
$ sh tools/event.sh; cat events/push.json
event: events/push-86ba6186d3c5.json says 86ba6186d3c5 on contrib/ash/health-endpoint
{
  "ref": "refs/heads/contrib/ash/health-endpoint",
  "before": "2a388bd5cdf964e95f1aa5e883a756ede24d6070",
  "after": "86ba6186d3c5ab8fefa9b792bc6eac4cf2e5b7a4",
  "head_commit": { "id": "86ba6186d3c5ab8fefa9b792bc6eac4cf2e5b7a4", "message": "feat: a health endpoint the deployment can probe" },
  "pusher": { "email": "ash@yard.example" },
  "repository": { "name": "app", "full_name": "yard/app", "default_branch": "main" }
}
```

`tools/event.sh` writes the file and prints what it says. The payload is eight lines, enough fields to run the pipeline and name the push: the ref, the commit before and after, the head commit's id and subject, the pusher, and the repository. A real push payload from GitHub is a few hundred lines and contains every one of these.

The file is the run's subject, written down and reusable. That is the property the rest of the lesson leans on in both directions: a run can be repeated exactly by running the same file again, and a run can be made to lie by running a file that no longer matches the repository.

## A green run

```console runnable
$ act push --eventpath events/push.json -P self-hosted=-self-hosted --env REPO=$PWD
time="2026-10-21T17:30:42Z" level=info msg="Using docker host 'unix:///var/run/docker.sock', and daemon socket 'unix:///var/run/docker.sock'"
[ci/lint] ⭐ Run Set up job
[ci/lint]   ✅  Success - Set up job
[ci/lint] ⭐ Run Main the commit this run is about
[ci/lint]   | pipeline: testing 86ba6186d3c5 on contrib/ash/health-endpoint
[ci/lint]   ✅  Success - Main the commit this run is about [12.962208ms]
[ci/lint]   ⚙  ::set-env:: SHA=86ba6186d3c5ab8fefa9b792bc6eac4cf2e5b7a4
[ci/lint] ⭐ Run Main lint
[ci/lint]   | status: lint on 86ba6186d3c5 is success
[ci/lint]   | lint: 12 scripts parse, 2 proposals are valid JSON, the base image is pinned, VERSION is 0.1.0
[ci/lint]   ✅  Success - Main lint [28.311625ms]
[ci/lint] ⭐ Run Complete job
[ci/lint] Cleaning up container for job lint
[ci/lint]   ✅  Success - Complete job
[ci/lint] 🏁  Job succeeded
[ci/test] ⭐ Run Set up job
[ci/test]   ✅  Success - Set up job
[ci/test] ⭐ Run Main the commit this run is about
[ci/test]   | pipeline: testing 86ba6186d3c5 on contrib/ash/health-endpoint
[ci/test]   ✅  Success - Main the commit this run is about [11.019ms]
[ci/test]   ⚙  ::set-env:: SHA=86ba6186d3c5ab8fefa9b792bc6eac4cf2e5b7a4
[ci/test] ⭐ Run Main test
[ci/test]   | status: test on 86ba6186d3c5 is success
[ci/test]   | test: the page renders to [app 0.1.0 86ba6186d3c5 ] and the health page says ok
[ci/test]   ✅  Success - Main test [5.974125ms]
[ci/test] ⭐ Run Complete job
[ci/test] Cleaning up container for job test
[ci/test]   ✅  Success - Complete job
[ci/test] 🏁  Job succeeded
[ci/build] ⭐ Run Set up job
[ci/build]   ✅  Success - Set up job
[ci/build] ⭐ Run Main the commit this run is about
[ci/build]   | pipeline: testing 86ba6186d3c5 on contrib/ash/health-endpoint
[ci/build]   ✅  Success - Main the commit this run is about [10.944333ms]
[ci/build]   ⚙  ::set-env:: SHA=86ba6186d3c5ab8fefa9b792bc6eac4cf2e5b7a4
[ci/build] ⭐ Run Main build
[ci/build]   | status: build on 86ba6186d3c5 is success
[ci/build]   | build: app:86ba6186d3c5 is sha256:a9751f9ba57ac582943ca00f7212ffa2a26e34db332c45e5a66aa1986f249cb8
[ci/build]   ✅  Success - Main build [429.595542ms]
[ci/build] ⭐ Run Complete job
[ci/build] Cleaning up container for job build
[ci/build]   ✅  Success - Complete job
[ci/build] 🏁  Job succeeded
[ci/scan ] ⭐ Run Set up job
[ci/scan ]   ✅  Success - Set up job
[ci/scan ] ⭐ Run Main the commit this run is about
[ci/scan ]   | pipeline: testing 86ba6186d3c5 on contrib/ash/health-endpoint
[ci/scan ]   ✅  Success - Main the commit this run is about [10.940459ms]
[ci/scan ]   ⚙  ::set-env:: SHA=86ba6186d3c5ab8fefa9b792bc6eac4cf2e5b7a4
[ci/scan ] ⭐ Run Main scan
[ci/scan ]   | status: scan on 86ba6186d3c5 is success
[ci/scan ]   | scan: app:86ba6186d3c5 has no leftovers, nothing credential-shaped, and a page naming 86ba6186d3c5
[ci/scan ]   ✅  Success - Main scan [480.238167ms]
[ci/scan ] ⭐ Run Complete job
[ci/scan ] Cleaning up container for job scan
[ci/scan ]   ✅  Success - Complete job
[ci/scan ] 🏁  Job succeeded
```

That is the whole pipeline, and it is worth reading as output rather than skimming.

The command first. `act push` says which event to simulate. `--eventpath events/push.json` hands over the payload; without it act makes one up from the local repository, which is exactly the dependence on *what is checked out* this project is trying to avoid. `-P self-hosted=-self-hosted` maps the self-hosted label to the host executor — the leading dash is act's way of saying *no container image, run the steps on this machine* — which is why a sandbox with no network can run a pipeline at all. `--env REPO=$PWD` passes the real repository path in, because act's host executor copies the workspace to a directory under the cache and runs there. Every step starts by changing into the directory that variable names, to get back to the actual repository.

That shared directory is the lab's simplification, and it is worth naming precisely. On GitHub, each job gets a fresh workspace on a fresh machine, checks the repository out itself, and shares nothing with the other jobs — so a status written by the lint job would be invisible to the build job, and getting it anywhere useful means uploading an artifact or calling the statuses API. Here all four jobs write into one directory on one machine. The pipeline's *shape* is honest; the plumbing between jobs is not, and the capstone's audit lesson is where that bill arrives.

Then the run itself: four jobs, each printing `Set up job`, the guard, the check, `Complete job`, and a line saying the job succeeded. Each job's guard says `pipeline: testing 86ba6186d3c5 on contrib/ash/health-endpoint`, which is the event's commit and not a value act supplied. Each check prints its own sentence. And the line after each guard is act reporting the `$GITHUB_ENV` write as a `set-env` of the full forty characters, which is the mechanism from the workflow section showing itself in the log.

Only two steps in the whole run take longer than a few tens of milliseconds, and they are the two that talk to Docker.

## What a run leaves behind

```console runnable
$ sha=$(git rev-parse HEAD); /bin/ls status; /bin/ls status/$sha
86ba6186d3c5ab8fefa9b792bc6eac4cf2e5b7a4
build.json
lint.json
scan.json
test.json

$ cat status/$sha/build.json
{
  "sha": "86ba6186d3c5ab8fefa9b792bc6eac4cf2e5b7a4",
  "check": "build",
  "conclusion": "success",
  "workflow": "ci",
  "run": "1",
  "at": "2026-10-21T17:30:43Z",
  "note": "build: app:86ba6186d3c5 is sha256:a9751f9ba57ac582943ca00f7212ffa2a26e34db332c45e5a66aa1986f249cb8"
}

$ sh tools/statuses.sh HEAD
86ba6186d3c5
  build success build: app:86ba6186d3c5 is sha256:a9751f9ba57ac582943ca00f7212ffa2a26e34db332c45e5a66aa1986f249cb8
  lint  success lint: 12 scripts parse, 2 proposals are valid JSON, the base image is pinned, VERSION is 0.1.0
  scan  success scan: app:86ba6186d3c5 has no leftovers, nothing credential-shaped, and a page naming 86ba6186d3c5
  test  success test: the page renders to [app 0.1.0 86ba6186d3c5 ] and the health page says ok

$ /bin/ls logs dist; cat dist/image-$(printf "%.12s" $sha).txt; docker image ls app --format "{{.Repository}}:{{.Tag}}  {{.ID}}"
dist:
image-86ba6186d3c5.txt

logs:
build-86ba6186d3c5.log
lint-86ba6186d3c5.log
scan-86ba6186d3c5.log
test-86ba6186d3c5.log
sha256:a9751f9ba57ac582943ca00f7212ffa2a26e34db332c45e5a66aa1986f249cb8
app:86ba6186d3c5  a9751f9ba57a
```

One directory named for the commit, four files in it, and the JSON is readable without tooling.

`statuses.sh` prints the four as four lines, and this is the moment to notice how much of the lesson is already in them. Each note is a sentence about what was actually checked, the build's note carries the image id, and every one of them is filed under the same forty characters.

`logs/` has one log per check per commit, named the same way. `dist/` has the image id in a file. `docker image ls` shows the image tagged with the commit. Four places, one subject, all agreeing — and the only one of them that a gate reads is `status/`.

## The gate on a green commit

```console runnable
$ sh tools/require.sh HEAD
require: 86ba6186d3c5 is green on lint, test, build and scan [build: app:86ba6186d3c5 is sha256:a9751f9ba57ac582943ca00f7212ffa2a26e34db332c45e5a66aa1986f249cb8]
```

One line. The commit, the four checks, and the image the build produced.

This is the sentence the next lesson's hook will demand before it lets `main` move, and it is deliberately boring. A gate that prints a paragraph on success trains people to ignore it.

## Evidence is about a commit, not a branch

```console runnable
$ old=$(git rev-parse --short=12 HEAD); echo $old
86ba6186d3c5

$ git commit -q --amend -m "feat: a health endpoint the deployment can probe, reworded"; git log --oneline -1
1df1279 feat: a health endpoint the deployment can probe, reworded

$ sh tools/require.sh HEAD
require: there is no lint status for 1df127938f28; the pipeline has not run on this commit

$ sh tools/require.sh $old
require: 86ba6186d3c5 is green on lint, test, build and scan [build: app:86ba6186d3c5 is sha256:a9751f9ba57ac582943ca00f7212ffa2a26e34db332c45e5a66aa1986f249cb8]

$ sh tools/statuses.sh HEAD
1df127938f28
  nothing has been recorded about this commit
```

Nothing was done to the project here except rewording a commit message. The tree is byte for byte what it was, the branch is the same branch, the checks would all pass. And the evidence is gone, because `git commit --amend` made a new commit and the evidence was never about the branch.

Read the three results in order. `require.sh HEAD` refuses, naming the new commit and saying the pipeline has not run on it. `require.sh` on the old commit still says green — the record did not become false when the branch moved, it became **irrelevant**, which is a different thing and the reason the old record is not deleted. And `statuses.sh HEAD` says nothing has been recorded about this commit at all.

This is the behaviour you want, and it is worth sitting with, because it is the opposite of convenient. Every rebase, every amend, every squash throws away the evidence for the commits it replaces. On a hosted service this shows up as a pull request that was green turning grey after a rebase, and everyone has felt the temptation to treat that as a formality. It is not a formality: the thing that was tested no longer exists, and the thing that exists has not been tested. The cost of running the pipeline again is the price of that sentence being true.

## The run that would have lied

```console runnable
$ act push --eventpath events/push-$old.json -P self-hosted=-self-hosted --env REPO=$PWD
time="2026-10-21T17:30:44Z" level=info msg="Using docker host 'unix:///var/run/docker.sock', and daemon socket 'unix:///var/run/docker.sock'"
[ci/lint] ⭐ Run Set up job
[ci/lint]   ✅  Success - Set up job
[ci/lint] ⭐ Run Main the commit this run is about
[ci/lint]   | pipeline: the event names 86ba6186d3c5 and the repository is at 1df127938f28; this run would attest a commit it is not testing
[ci/lint]   | pipeline: the runner set GITHUB_SHA to 1df127938f28, which follows the repository and not the event
[ci/lint]   ❌  Failure - Main the commit this run is about [10.837333ms]
[ci/lint] exit status 1
[ci/lint] ⭐ Run Complete job
[ci/lint]   ✅  Success - Complete job
[ci/lint] 🏁  Job failed
Error: Job 'lint' failed

$ /bin/ls status
86ba6186d3c5ab8fefa9b792bc6eac4cf2e5b7a4
```

Here is the failure the guard exists for, in the simplest possible form: run the pipeline with the event file from before the amend.

Everything about this run is normal. The workflow is unchanged, the checks would all pass, the tree is fine. The event file says `86ba6186d3c5`, the repository is at `1df127938f28`, and the lint job's guard refuses at that, saying this run would attest a commit it is not testing. The second line of the refusal is the measurement promised earlier — the runner set `GITHUB_SHA` to the repository's commit, which follows the checkout and not the event — and there it is in a log, rather than as a claim in prose.

The job fails, the jobs that needed it never run, and `status/` is untouched. No new directory, nothing written under either commit. A run that cannot say truthfully what it is about has written nothing, which is the only acceptable outcome.

Without the guard, this run would have produced four green statuses under `86ba6186d3c5` from a tree that is a different commit. Nothing downstream could have caught it. The gate would have been satisfied, the review would have seen green, and the evidence would have been about a commit nobody tested.

## A fresh event file, and a green run

```console runnable
$ sh tools/event.sh
event: events/push-1df127938f28.json says 1df127938f28 on contrib/ash/health-endpoint

$ act push --eventpath events/push.json -P self-hosted=-self-hosted --env REPO=$PWD | grep -E "pipeline:|status:|lint:|test:|build:|scan:|Job succeeded|Job failed"
time="2026-10-21T17:30:44Z" level=info msg="Using docker host 'unix:///var/run/docker.sock', and daemon socket 'unix:///var/run/docker.sock'"
[ci/lint]   | pipeline: testing 1df127938f28 on contrib/ash/health-endpoint
[ci/lint]   | status: lint on 1df127938f28 is success
[ci/lint]   | lint: 12 scripts parse, 2 proposals are valid JSON, the base image is pinned, VERSION is 0.1.0
[ci/lint] 🏁  Job succeeded
[ci/test]   | pipeline: testing 1df127938f28 on contrib/ash/health-endpoint
[ci/test]   | status: test on 1df127938f28 is success
[ci/test]   | test: the page renders to [app 0.1.0 1df127938f28 ] and the health page says ok
[ci/test] 🏁  Job succeeded
[ci/build]   | pipeline: testing 1df127938f28 on contrib/ash/health-endpoint
[ci/build]   | status: build on 1df127938f28 is success
[ci/build]   | build: app:1df127938f28 is sha256:0ae74ebebf04327f7a3d4af807bacd6396a7553126d7db95218f4d8d59e80526
[ci/build] 🏁  Job succeeded
[ci/scan ]   | pipeline: testing 1df127938f28 on contrib/ash/health-endpoint
[ci/scan ]   | status: scan on 1df127938f28 is success
[ci/scan ]   | scan: app:1df127938f28 has no leftovers, nothing credential-shaped, and a page naming 1df127938f28
[ci/scan ] 🏁  Job succeeded

$ sh tools/require.sh HEAD; /bin/ls status
require: 1df127938f28 is green on lint, test, build and scan [build: app:1df127938f28 is sha256:0ae74ebebf04327f7a3d4af807bacd6396a7553126d7db95218f4d8d59e80526]
1df127938f28f8ef38f5aec4cea8bc5def7cad8a
86ba6186d3c5ab8fefa9b792bc6eac4cf2e5b7a4
```

`tools/event.sh` again, and now the event names what is actually here. The run is green, this time filtered through `grep` to the lines that matter, and `status/` holds two commits: the amended one and the one it replaced. Both are green, one is irrelevant, and nothing in the directory structure says which. That is the gate's job, and the gate asks about a specific commit precisely so it never has to guess.

The `time=` line here, and act's `Error:` line in the two runs below, come out above the piped output rather than in sequence, because act writes those to standard error while the job logs go to standard output. Only one of the two streams is going through the pipe.

## When a check fails, the stages after it do not run

```console runnable
$ sed -i "s/@REVISION@/@REVSION@/" src/index.html.in; git commit -q -am "feat: say which build the page came from"; sh tools/event.sh
event: events/push-5f6b51bed27c.json says 5f6b51bed27c on contrib/ash/health-endpoint

$ act push --eventpath events/push.json -P self-hosted=-self-hosted --env REPO=$PWD
time="2026-10-21T17:30:45Z" level=info msg="Using docker host 'unix:///var/run/docker.sock', and daemon socket 'unix:///var/run/docker.sock'"
[ci/lint] ⭐ Run Set up job
[ci/lint]   ✅  Success - Set up job
[ci/lint] ⭐ Run Main the commit this run is about
[ci/lint]   | pipeline: testing 5f6b51bed27c on contrib/ash/health-endpoint
[ci/lint]   ✅  Success - Main the commit this run is about [11.271542ms]
[ci/lint]   ⚙  ::set-env:: SHA=5f6b51bed27cf4f0b4c0d21006ce9c9849255142
[ci/lint] ⭐ Run Main lint
[ci/lint]   | status: lint on 5f6b51bed27c is success
[ci/lint]   | lint: 12 scripts parse, 2 proposals are valid JSON, the base image is pinned, VERSION is 0.1.0
[ci/lint]   ✅  Success - Main lint [24.348541ms]
[ci/lint] ⭐ Run Complete job
[ci/lint] Cleaning up container for job lint
[ci/lint]   ✅  Success - Complete job
[ci/lint] 🏁  Job succeeded
[ci/test] ⭐ Run Set up job
[ci/test]   ✅  Success - Set up job
[ci/test] ⭐ Run Main the commit this run is about
[ci/test]   | pipeline: testing 5f6b51bed27c on contrib/ash/health-endpoint
[ci/test]   ✅  Success - Main the commit this run is about [10.752ms]
[ci/test]   ⚙  ::set-env:: SHA=5f6b51bed27cf4f0b4c0d21006ce9c9849255142
[ci/test] ⭐ Run Main test
[ci/test]   | status: test on 5f6b51bed27c is failure
[ci/test]   | test: the rendered page still has a placeholder in it: app 0.1.0 @REVSION@ 
[ci/test]   ❌  Failure - Main test [5.086542ms]
[ci/test] exit status 1
[ci/test] ⭐ Run Complete job
[ci/test]   ✅  Success - Complete job
[ci/test] 🏁  Job failed
Error: Job 'test' failed
```

A real mistake this time: a typo in the placeholder, committed with a message that sounds entirely reasonable.

`lint` passes, because the placeholder it checks for is the version one and that is intact. A lint that looked for every possible typo would be a test, and this is a lint. `test` catches it, and catches it by the fact the learner can see — the rendered page still contains an at-sign, printed in the message. The status is recorded as a failure with that sentence in it, and *then* the step fails.

And that is where the run stops. `build` and `scan` have `needs` chains leading back to `test`, so act never starts them.

```console runnable
$ sh tools/statuses.sh HEAD; /bin/ls status/$(git rev-parse HEAD)
5f6b51bed27c
  lint  success lint: 12 scripts parse, 2 proposals are valid JSON, the base image is pinned, VERSION is 0.1.0
  test  failure test: the rendered page still has a placeholder in it: app 0.1.0 @REVSION@ 
lint.json
test.json

$ sh tools/require.sh HEAD
require: test on 5f6b51bed27c concluded failure
```

Two status files, not four. `lint` is green, `test` is a failure, and `build` and `scan` do not exist for this commit — not as failures, not as anything.

`require.sh` refuses with the sentence about `test`, which is the first failure in its own order. Had the build been the thing that broke, the message would have been about the build, and the checks after it would have been reported as *the pipeline has not run* if you asked about them directly. The gate checks in the pipeline's order so that the sentence it prints is the first thing that actually went wrong.

## A green build and a refused scan

```console runnable
$ sed -i "s/@REVSION@/@REVISION@/" src/index.html.in; printf "<!-- the admin password = labpass -->\n" >> src/index.html.in; git commit -q -am "feat: a note for whoever operates this"; sh tools/event.sh
event: events/push-b5926994ef91.json says b5926994ef91 on contrib/ash/health-endpoint

$ act push --eventpath events/push.json -P self-hosted=-self-hosted --env REPO=$PWD | grep -E "pipeline:|status:|lint:|test:|build:|scan:|Job succeeded|Job failed"
time="2026-10-21T17:30:45Z" level=info msg="Using docker host 'unix:///var/run/docker.sock', and daemon socket 'unix:///var/run/docker.sock'"
Error: Job 'scan' failed
[ci/lint]   | pipeline: testing b5926994ef91 on contrib/ash/health-endpoint
[ci/lint]   | status: lint on b5926994ef91 is success
[ci/lint]   | lint: 12 scripts parse, 2 proposals are valid JSON, the base image is pinned, VERSION is 0.1.0
[ci/lint] 🏁  Job succeeded
[ci/test]   | pipeline: testing b5926994ef91 on contrib/ash/health-endpoint
[ci/test]   | status: test on b5926994ef91 is success
[ci/test]   | test: the page renders to [app 0.1.0 b5926994ef91 <!-- the admin password = labpass --> ] and the health page says ok
[ci/test] 🏁  Job succeeded
[ci/build]   | pipeline: testing b5926994ef91 on contrib/ash/health-endpoint
[ci/build]   | status: build on b5926994ef91 is success
[ci/build]   | build: app:b5926994ef91 is sha256:be762cb209c202b94d3003df4ff42699109503390746503ad2890dc803781e5e
[ci/build] 🏁  Job succeeded
[ci/scan ]   | pipeline: testing b5926994ef91 on contrib/ash/health-endpoint
[ci/scan ]   | status: scan on b5926994ef91 is failure
[ci/scan ]   | scan: app:b5926994ef91 has something credential-shaped in it: /usr/share/nginx/html/index.html
[ci/scan ] 🏁  Job failed
```

The typo is fixed, and something else is added: an HTML comment with a password in it, in exactly the tone of voice that gets a line like this committed.

`lint` is green, because the file is not a script or a proposal and nothing in `lint.sh` reads page content. `test` is green, and its note now shows the page it rendered including the comment — the test's job is that the placeholders resolved and the health page says `ok`, and both are still true. `build` is green: the image builds, with a comment in its index page. And `scan` refuses, naming the file inside the image it found the credential in.

```console runnable
$ sh tools/statuses.sh HEAD
b5926994ef91
  build success build: app:b5926994ef91 is sha256:be762cb209c202b94d3003df4ff42699109503390746503ad2890dc803781e5e
  lint  success lint: 12 scripts parse, 2 proposals are valid JSON, the base image is pinned, VERSION is 0.1.0
  scan  failure scan: app:b5926994ef91 has something credential-shaped in it: /usr/share/nginx/html/index.html
  test  success test: the page renders to [app 0.1.0 b5926994ef91 <!-- the admin password = labpass --> ] and the health page says ok

$ sh tools/require.sh HEAD
require: scan on b5926994ef91 concluded failure

$ docker image ls app --format "{{.Repository}}:{{.Tag}}"; cat status/$(git rev-parse HEAD)/scan.json
app:b5926994ef91
app:1df127938f28
app:86ba6186d3c5
{
  "sha": "b5926994ef912dddbe2672ed6e9f4f15914fcb6c",
  "check": "scan",
  "conclusion": "failure",
  "workflow": "ci",
  "run": "1",
  "at": "2026-10-21T17:30:46Z",
  "note": "scan: app:b5926994ef91 has something credential-shaped in it: /usr/share/nginx/html/index.html"
}
```

Three greens and a failure, and two things about that state are worth being explicit about.

The image still exists. A refused scan does not un-build anything — `docker image ls` shows it, tagged with the commit, exactly as if it had passed. The thing that stops a refused image from reaching anybody is nobody promoting it, which is the next lesson's subject and the reason the capstone's release step takes a digest rather than a tag, in the shape [[delivery]] set out.

And the scan's status is a record of a specific refusal, with the path inside the image in it. That is what makes this a check and not an obstacle: the person who committed the comment finds out what is wrong and where, from the record, without running anything again.

## Four commits, two green

```console runnable
$ /bin/ls status | wc -l
4

$ for s in $(/bin/ls status); do sh tools/require.sh $s > /dev/null 2>&1 && echo "green   $(printf "%.12s" $s)" || echo "refused $(printf "%.12s" $s)"; done
green   1df127938f28
refused 5f6b51bed27c
green   86ba6186d3c5
refused b5926994ef91

$ git log --oneline -4
b592699 feat: a note for whoever operates this
5f6b51b feat: say which build the page came from
1df1279 feat: a health endpoint the deployment can probe, reworded
2a388bd feat: the app, its Dockerfile and the rules for contributing to it
```

Four commits have been through the pipeline, and `status/` has a directory for each. Two of them are green, the first version of the contribution and its amended twin. Two are refused, one for a failing test and one for a refused scan.

That listing is the whole argument of the lesson in one place. The unit of evidence is a commit. A green record for a commit nobody is offering is harmless and useless. A red record is as valuable as a green one, because the alternative — deleting it — makes failure look like absence. And the gate is a script that takes a commit and answers in one sentence, which means it can be run by a person, by a pipeline, or by a hook that refuses to let `main` move.

The next lesson is that hook. Rule 5 stops being a request and becomes the same kind of thing as the other four — and because the policy will be reading records written by the pipeline, the lesson after that has something worth asking about them: who wrote them, and what stops somebody writing one by hand.

## What to remember

- `act push --eventpath F -P self-hosted=-self-hosted` runs a workflow from an event file, on this machine, with no runner image to pull. Without the event path, act invents the event from whatever is checked out.
- Act does not apply a workflow's event filters. Locally, the filter is you.
- `$GITHUB_EVENT_PATH` is the payload on disk and the authoritative statement of what a run is for. `$GITHUB_SHA` is the runner's idea of the same thing, and act's idea follows the checkout, so bind evidence to the event.
- Every job compares the event's commit against the working tree and refuses if they differ. A run that cannot say truthfully what it is about must write nothing.
- `$GITHUB_ENV` carries a value to later steps in the same job, and nowhere else. Between jobs it is `outputs`, and on a real runner it is artifacts or an API call.
- Record the status before failing the step, so that a failure is a record rather than a silence.
- Put the commit in the path and in the record, use the full forty characters, and use `success` and `failure`, because that is what the hosted statuses say.
- A gate must separate green, failed and never-run. `needs` makes never-run the normal consequence of a failure upstream.
- Evidence belongs to a commit. Amending, rebasing or squashing does not move it, and the old record stays true about the commit it names while becoming irrelevant to the branch.
## Tasks

```task
id: pipe-run-the-pipeline
title: Run the pipeline and keep what it proves
goal: |
  `~/lab/capstone/piping` holds the lab from the lesson: a policed `origin.git`, the maintainer's clone `day`, and `ash` sitting on `contrib/ash/health-endpoint`, which the origin has already accepted. The project has the four-job pipeline and nothing has run it.

  Working in `ash`, write the event for the commit that is checked out and run the pipeline on it so that all four checks are green. Save both streams of that run to `run.txt` in the lab directory.

  Do not edit the workflow or the tools.
hints:
  - '`tools/event.sh` writes the event file, and `docs/CONTRIBUTING.md` says what the workflow is.'
  - 'The lesson ran `act push` with four arguments. One of them is the event file, one maps the runner label, and one tells the steps where the repository is.'
  - 'Four jobs each print a line of their own, so a run that worked says `Job succeeded` four times.'
checks:
  - name: The event names the commit that is checked out
    run: 'cd /home/learner/lab/capstone/piping/ash && grep -c "\"after\": \"$(git rev-parse HEAD)\"" events/push.json'
    expect: "1"
  - name: Four checks were recorded for that commit
    run: 'cd /home/learner/lab/capstone/piping/ash && /bin/ls status/$(git rev-parse HEAD) | wc -l'
    expect: "4"
  - name: All four concluded success
    run: 'cd /home/learner/lab/capstone/piping/ash && grep -h conclusion status/$(git rev-parse HEAD)/*.json | grep -c success'
    expect: "4"
  - name: And none of them concluded failure
    run: 'cd /home/learner/lab/capstone/piping/ash && grep -q "\"check\": \"scan\"" status/$(git rev-parse HEAD)/scan.json && grep -h failure status/$(git rev-parse HEAD)/*.json | wc -l'
    expect: "0"
  - name: Every record names the commit it is filed under
    run: 'cd /home/learner/lab/capstone/piping/ash && grep -h "\"sha\": \"$(git rev-parse HEAD)\"" status/$(git rev-parse HEAD)/*.json | wc -l'
    expect: "4"
  - name: The gate is satisfied
    run: 'cd /home/learner/lab/capstone/piping/ash && sh tools/require.sh HEAD | grep -c "is green on lint, test, build and scan"'
    expect: "1"
  - name: And its verdict is about this commit
    run: 'cd /home/learner/lab/capstone/piping/ash && sh tools/require.sh HEAD | grep -c "^require: $(git rev-parse --short=12 HEAD) is green"'
    expect: "1"
  - name: The saved run has four jobs succeeding
    run: 'cd /home/learner/lab/capstone/piping && grep -c "Job succeeded" run.txt'
    expect: "4"
  - name: And no job in it failed
    run: 'cd /home/learner/lab/capstone/piping && grep -q "Job succeeded" run.txt && grep -c "Job failed" run.txt'
    expect: "0"
  - name: Each job said which commit it was testing
    run: 'cd /home/learner/lab/capstone/piping && grep -c "pipeline: testing $(git -C ash rev-parse --short=12 HEAD) on contrib/ash/health-endpoint" run.txt'
    expect: "4"
  - name: The image is tagged with the commit
    run: 'cd /home/learner/lab/capstone/piping/ash && docker image inspect app:$(git rev-parse --short=12 HEAD) --format "{{.Id}}" | grep -c "^sha256:"'
    expect: "1"
  - name: And the build record names that image
    run: 'cd /home/learner/lab/capstone/piping/ash && grep -c "$(docker image inspect app:$(git rev-parse --short=12 HEAD) --format "{{.Id}}")" status/$(git rev-parse HEAD)/build.json'
    expect: "1"
  - name: There is a log per check
    run: 'cd /home/learner/lab/capstone/piping/ash && /bin/ls logs | wc -l'
    expect: "4"
setup: |
  PIPE_DIR=/home/learner/lab/capstone/piping
  @include shared/pipeline-start.sh
solution: |
  D=/home/learner/lab/capstone/piping
  cd $D/ash
  sh tools/event.sh
  act push --eventpath events/push.json -P self-hosted=-self-hosted --env REPO=$PWD > $D/run.txt 2>&1
  sh tools/require.sh HEAD
```

```task
id: pipe-refuse-the-stale-run
title: Refuse the run that would have lied
goal: |
  `~/lab/capstone/staling` holds the same lab, untouched.

  Working in `ash`, do three things in order. First run the pipeline on the commit that is checked out, so that commit has its four green records. Then make one commit that sets `VERSION` to `0.2.0` and nothing else. Then run the pipeline again *using the event file that was written for the earlier commit*, and save both streams of that run to `stale.txt` in the lab directory.

  Finally save what has been recorded about the new commit to `unknown.txt` in the lab directory.

  Do not edit the workflow or the tools, and do not write a new event file for the new commit.
hints:
  - '`tools/event.sh` names each file it writes after the commit it is about, and keeps the older ones.'
  - 'The stale run fails, so the command that runs it ends with a non-zero status. That is the point of the task, not a mistake.'
  - '`tools/statuses.sh` takes a commit and prints what is recorded about it.'
checks:
  - name: The version was changed in a commit
    run: 'cd /home/learner/lab/capstone/staling/ash && git show HEAD:VERSION'
    expect: "0.2.0"
  - name: And nothing was left uncommitted
    run: 'cd /home/learner/lab/capstone/staling/ash && git show HEAD:VERSION | grep -q "^0.2.0$" && git status --porcelain | wc -l'
    expect: "0"
  - name: The stale run was refused
    run: 'cd /home/learner/lab/capstone/staling && grep -c "this run would attest a commit it is not testing" stale.txt'
    expect: "1"
  - name: The refusal named both commits
    run: 'cd /home/learner/lab/capstone/staling && grep -c "the event names $(git -C ash rev-parse --short=12 HEAD^) and the repository is at $(git -C ash rev-parse --short=12 HEAD)" stale.txt'
    expect: "1"
  - name: And said where the runner got its own value
    run: 'cd /home/learner/lab/capstone/staling && grep -c "the runner set GITHUB_SHA to $(git -C ash rev-parse --short=12 HEAD), which follows the repository and not the event" stale.txt'
    expect: "1"
  - name: One job failed in that run
    run: 'cd /home/learner/lab/capstone/staling && grep -c "Job failed" stale.txt'
    expect: "1"
  - name: And no job in it succeeded
    run: 'cd /home/learner/lab/capstone/staling && grep -q "Job failed" stale.txt && grep -c "Job succeeded" stale.txt'
    expect: "0"
  - name: Exactly one commit has been recorded
    run: 'cd /home/learner/lab/capstone/staling/ash && /bin/ls status | wc -l'
    expect: "1"
  - name: It is the earlier commit, with its four checks
    run: 'cd /home/learner/lab/capstone/staling/ash && /bin/ls status/$(git rev-parse HEAD^) | wc -l'
    expect: "4"
  - name: The gate still passes on the earlier commit
    run: 'cd /home/learner/lab/capstone/staling/ash && sh tools/require.sh HEAD^ | grep -c "is green on lint, test, build and scan"'
    expect: "1"
  - name: Nothing is recorded about the new commit
    run: 'cd /home/learner/lab/capstone/staling && grep -c "nothing has been recorded about this commit" unknown.txt'
    expect: "1"
  - name: And the gate says the pipeline has not run on it
    run: 'cd /home/learner/lab/capstone/staling/ash && sh tools/require.sh HEAD^ > /dev/null && sh tools/require.sh HEAD 2>&1 | grep -c "there is no lint status for $(git rev-parse --short=12 HEAD); the pipeline has not run on this commit"'
    expect: "1"
  - name: No image was built for the new commit
    run: 'cd /home/learner/lab/capstone/staling/ash && docker image ls app --format "{{.Tag}}" | grep -q "^$(git rev-parse --short=12 HEAD^)$" && docker image ls app --format "{{.Tag}}" | grep -c "^$(git rev-parse --short=12 HEAD)$"'
    expect: "0"
setup: |
  PIPE_DIR=/home/learner/lab/capstone/staling
  @include shared/pipeline-start.sh
solution: |
  D=/home/learner/lab/capstone/staling
  cd $D/ash
  sh tools/event.sh
  act push --eventpath events/push.json -P self-hosted=-self-hosted --env REPO=$PWD > $D/first.txt 2>&1
  old=$(git rev-parse --short=12 HEAD)
  printf '0.2.0\n' > VERSION
  git commit -q -am "chore: the version this project is working towards"
  act push --eventpath events/push-$old.json -P self-hosted=-self-hosted --env REPO=$PWD > $D/stale.txt 2>&1 || true
  sh tools/statuses.sh HEAD > $D/unknown.txt
  cat $D/stale.txt
```

```task
id: pipe-record-a-failure
title: Record a failure the gate can read
goal: |
  `~/lab/capstone/failing` holds the same lab, untouched.

  Working in `ash`, make one commit that changes `src/index.html.in` so that the rendered page no longer says the version and the revision it was built from, while leaving the `@VERSION@` placeholder that `lint.sh` insists on in place. Then write the event and run the pipeline on that commit, saving both streams to `failed.txt` in the lab directory.

  Save what is recorded about the commit to `two.txt`, and the gate's answer about it to `refused.txt`, both in the lab directory.

  Do not edit the workflow or the tools.
hints:
  - '`tools/test.sh` asserts three things about the rendered page. The second one is the easiest to break without breaking the first.'
  - 'The page is one line. Changing the word in front of the placeholders is enough.'
  - 'Both the gate and the pipeline write their refusals on stderr, so `> file 2>&1` is what captures them.'
checks:
  - name: The commit changed the page template
    run: 'cd /home/learner/lab/capstone/failing/ash && git show --stat --format= HEAD | grep -c "src/index.html.in"'
    expect: "1"
  - name: The placeholder the lint needs is still there
    run: 'cd /home/learner/lab/capstone/failing/ash && grep -q "\"conclusion\": \"failure\"" status/$(git rev-parse HEAD)/test.json && git show HEAD:src/index.html.in | grep -c "@VERSION@"'
    expect: "1"
  - name: lint was recorded as a success
    run: 'cd /home/learner/lab/capstone/failing/ash && grep -c "\"conclusion\": \"success\"" status/$(git rev-parse HEAD)/lint.json'
    expect: "1"
  - name: test was recorded as a failure
    run: 'cd /home/learner/lab/capstone/failing/ash && grep -c "\"conclusion\": \"failure\"" status/$(git rev-parse HEAD)/test.json'
    expect: "1"
  - name: With the reason inside the record
    run: 'cd /home/learner/lab/capstone/failing/ash && grep -c "the page does not say the version and revision it was built from" status/$(git rev-parse HEAD)/test.json'
    expect: "1"
  - name: Two checks were recorded, not four
    run: 'cd /home/learner/lab/capstone/failing/ash && /bin/ls status/$(git rev-parse HEAD) | wc -l'
    expect: "2"
  - name: Neither the build nor the scan left anything
    run: 'cd /home/learner/lab/capstone/failing/ash && grep -q "\"check\": \"test\"" status/$(git rev-parse HEAD)/test.json && /bin/ls status/$(git rev-parse HEAD) | grep -cE "build|scan"'
    expect: "0"
  - name: And there are two logs
    run: 'cd /home/learner/lab/capstone/failing/ash && /bin/ls logs | wc -l'
    expect: "2"
  - name: One job in the run succeeded
    run: 'cd /home/learner/lab/capstone/failing && grep -c "Job succeeded" failed.txt'
    expect: "1"
  - name: And one failed
    run: 'cd /home/learner/lab/capstone/failing && grep -q "Job succeeded" failed.txt && grep -c "Job failed" failed.txt'
    expect: "1"
  - name: act named the job that stopped the chain
    run: 'cd /home/learner/lab/capstone/failing && grep -cE "Error: Job .test. failed" failed.txt'
    expect: "1"
  - name: The gate refuses, naming the check and its conclusion
    run: 'cd /home/learner/lab/capstone/failing && grep -c "test on $(git -C ash rev-parse --short=12 HEAD) concluded failure" refused.txt'
    expect: "1"
  - name: The record shows the green check and the red one
    run: 'cd /home/learner/lab/capstone/failing && grep -q "lint  success" two.txt && grep -c "test  failure" two.txt'
    expect: "1"
  - name: No image was built for the commit
    run: 'cd /home/learner/lab/capstone/failing/ash && grep -q "\"conclusion\": \"failure\"" status/$(git rev-parse HEAD)/test.json && docker image ls app --format "{{.Tag}}" | grep -c "^$(git rev-parse --short=12 HEAD)$"'
    expect: "0"
setup: |
  PIPE_DIR=/home/learner/lab/capstone/failing
  @include shared/pipeline-start.sh
solution: |
  D=/home/learner/lab/capstone/failing
  cd $D/ash
  sed -i 's/^app /application /' src/index.html.in
  git commit -q -am "feat: say the application name on the page"
  sh tools/event.sh
  act push --eventpath events/push.json -P self-hosted=-self-hosted --env REPO=$PWD > $D/failed.txt 2>&1 || true
  sh tools/statuses.sh HEAD > $D/two.txt
  sh tools/require.sh HEAD > $D/refused.txt 2>&1 || true
  cat $D/two.txt $D/refused.txt
```

```task
id: pipe-the-copied-record
title: A record filed under the wrong commit
goal: |
  `~/lab/capstone/copying` holds the same lab, untouched.

  Working in `ash`, run the pipeline on the commit that is checked out so it is green. Then make one commit that adds `docs/OPERATING.md` saying how the app is operated.

  Now do the thing somebody in a hurry does instead of running the pipeline again: copy the green commit's whole status directory to a directory named for the new commit, and save the gate's answer about the new commit to `copied.txt` in the lab directory.

  Then earn it properly — write the event for the new commit, run the pipeline on it, and save the gate's answer to `earned.txt` in the lab directory.

  Do not edit the workflow or the tools.
hints:
  - 'A status directory is named for the full forty characters of the commit, and `git rev-parse HEAD` prints them.'
  - 'The gate reads the checks in the pipeline''s order, so the first one it reaches is the one it complains about.'
  - 'A real run writes all four records again, so the copied ones do not need deleting first.'
checks:
  - name: The new commit added the operating notes
    run: 'cd /home/learner/lab/capstone/copying/ash && git cat-file -e HEAD:docs/OPERATING.md && echo there'
    expect: "there"
  - name: The gate caught the copied record
    run: 'cd /home/learner/lab/capstone/copying && grep -c "the lint status filed under $(git -C ash rev-parse --short=12 HEAD) is about $(git -C ash rev-parse --short=12 HEAD^)" copied.txt'
    expect: "1"
  - name: And it refused for that reason rather than a conclusion
    run: 'cd /home/learner/lab/capstone/copying && grep -q "is about" copied.txt && grep -c "concluded" copied.txt'
    expect: "0"
  - name: The gate is satisfied once the pipeline has run
    run: 'cd /home/learner/lab/capstone/copying && grep -c "^require: $(git -C ash rev-parse --short=12 HEAD) is green on lint, test, build and scan" earned.txt'
    expect: "1"
  - name: Four records are filed under the new commit
    run: 'cd /home/learner/lab/capstone/copying/ash && /bin/ls status/$(git rev-parse HEAD) | wc -l'
    expect: "4"
  - name: Each of them says it is about the new commit
    run: 'cd /home/learner/lab/capstone/copying/ash && grep -h "\"sha\": \"$(git rev-parse HEAD)\"" status/$(git rev-parse HEAD)/*.json | wc -l'
    expect: "4"
  - name: And none of them is left over from the copy
    run: 'cd /home/learner/lab/capstone/copying/ash && grep -q "\"sha\": \"$(git rev-parse HEAD)\"" status/$(git rev-parse HEAD)/lint.json && grep -h "$(git rev-parse HEAD^)" status/$(git rev-parse HEAD)/*.json | wc -l'
    expect: "0"
  - name: All four are green
    run: 'cd /home/learner/lab/capstone/copying/ash && grep -h conclusion status/$(git rev-parse HEAD)/*.json | grep -c success'
    expect: "4"
  - name: The image for the new commit exists
    run: 'cd /home/learner/lab/capstone/copying/ash && docker image inspect app:$(git rev-parse --short=12 HEAD) --format "{{.Id}}" | grep -c "^sha256:"'
    expect: "1"
  - name: And the build record names it
    run: 'cd /home/learner/lab/capstone/copying/ash && grep -c "$(docker image inspect app:$(git rev-parse --short=12 HEAD) --format "{{.Id}}")" status/$(git rev-parse HEAD)/build.json'
    expect: "1"
  - name: The earlier commit is still green
    run: 'cd /home/learner/lab/capstone/copying/ash && sh tools/require.sh HEAD^ | grep -c "is green on lint, test, build and scan"'
    expect: "1"
  - name: Two commits have records
    run: 'cd /home/learner/lab/capstone/copying/ash && /bin/ls status | wc -l'
    expect: "2"
setup: |
  PIPE_DIR=/home/learner/lab/capstone/copying
  @include shared/pipeline-start.sh
solution: |
  D=/home/learner/lab/capstone/copying
  cd $D/ash
  sh tools/event.sh
  act push --eventpath events/push.json -P self-hosted=-self-hosted --env REPO=$PWD > $D/first.txt 2>&1
  old=$(git rev-parse HEAD)
  printf 'The app serves one page, and a health endpoint the deployment probes.\n' > docs/OPERATING.md
  git add docs/OPERATING.md
  git commit -q -m "docs: how this app is operated"
  cp -r status/$old status/$(git rev-parse HEAD)
  sh tools/require.sh HEAD > $D/copied.txt 2>&1 || true
  sh tools/event.sh
  act push --eventpath events/push.json -P self-hosted=-self-hosted --env REPO=$PWD > $D/second.txt 2>&1
  sh tools/require.sh HEAD > $D/earned.txt 2>&1
  cat $D/copied.txt $D/earned.txt
```
## Check yourself

```quiz
id: pipe-why-the-event-not-the-runner
question: "Every job reads the commit out of the event file with `tools/event-sha.sh` instead of using `$GITHUB_SHA`, which the runner sets for free. What did this lesson measure that justifies the extra script?"
options:
  - id: a
    text: "Act fills `GITHUB_SHA` from the repository it was started in rather than from the event, so with a stale event file it names the checkout instead of the push the run is for"
    correct: true
  - id: b
    text: "Act leaves `GITHUB_SHA` empty, so reading it would give the jobs nothing to file their records under"
  - id: c
    text: "`GITHUB_SHA` is the merge commit on pull-request events, and a project that files evidence under it would be describing a commit that exists nowhere in the branch"
  - id: d
    text: "Reading the event file is cheaper than reading the environment, which matters because all four jobs do it"
explanation: |
  The refused run prints both values two lines apart: the event names one commit, the repository is at another, and `GITHUB_SHA` is sitting on the repository's side of that disagreement. That is the measurement. A pipeline that files its evidence under the runner's variable is filing it under whatever happened to be checked out, which is the one value not under the control of the thing that asked for the run — and locally, with a reusable event file, the two come apart the moment you amend a commit. Answer **b** is simply not what the output shows; the variable is set, and the refusal prints it. Answer **c** describes something real about GitHub's `pull_request` events, where `GITHUB_SHA` is the test merge rather than your commit, and it is a good reason to be careful with the variable in general — but it is not what this lesson measured, and this workflow runs on pushes. Answer **d** is backwards: `event-sha.sh` starts a Python process in every job, so reading the event is strictly the more expensive option. Correctness is the only thing paying for it.
```

```quiz
id: pipe-why-record-before-failing
question: "Each check step captures the check's exit status into a variable, records the status, prints the log, and only then fails with a bare test. What breaks if the step just runs the check and lets a failure end it?"
options:
  - id: a
    text: "A failing check leaves no record, so every commit is either green or unrecorded, and the gate cannot tell a failure from a check that never ran"
    correct: true
  - id: b
    text: "Nothing important breaks, but act stops printing the log, so a human watching the run has to open the file afterwards"
  - id: c
    text: "The later jobs run anyway, because act only stops a `needs` chain when a step has recorded a failure status"
  - id: d
    text: "The status file keeps the previous run's conclusion, because nothing overwrites it on the way out"
explanation: |
  Recording before failing is what gives `require.sh` three distinct refusals instead of two. *Concluded failure* and *the pipeline has not run on this commit* are different states that need different responses — one is a red check somebody has to fix, the other is an unknown — and a pipeline that writes evidence only on success collapses them into a single shrug. The task in this lesson that breaks the test is the proof: the commit ends up with a `test` record saying `failure`, with the reason in it, which is strictly more than the absence of a file would have told anybody. Answer **b** undervalues it; the log is the smaller loss, and in this workflow the `cat` of the log comes after the record for exactly that reason. Answer **c** has act's behaviour wrong: the chain stops on the step's exit status, and the record has nothing to do with it. Answer **d** imagines a file that does not exist — each commit gets its own directory, so a commit with no run has no file to go stale.
```

```quiz
id: pipe-what-the-old-record-is-worth
question: "Rewording a commit message left the amended commit with no evidence, while `require.sh` on the commit it replaced still printed a green verdict. What is the right description of that older record?"
options:
  - id: a
    text: "It is still true about the commit it names, and simply irrelevant to the branch, which now points somewhere else"
    correct: true
  - id: b
    text: "It is stale and should be deleted, because the commit it names is no longer on any branch"
  - id: c
    text: "It is false, because the tree it describes has been replaced by an identical one under a new commit"
  - id: d
    text: "It became a forgery the moment the branch moved, which is what the `sha` field inside the record exists to catch"
explanation: |
  True and irrelevant are different things, and keeping them apart is the point of filing evidence under a commit rather than under a branch. The record claimed that four checks passed on one specific tree, that tree still exists under that commit, and nothing about the amend made the claim untrue — it made it uninteresting, because nobody is offering that commit any more. Answer **b** is the tempting one and it is how a project loses its history: the last lesson of this capstone has to answer questions about what was shipped weeks ago, and it answers them out of records for commits that are long since off the tip of a branch. Answer **c** reaches for falseness because the trees are identical, which is backwards — identical trees are why re-running is cheap, not why the old answer is wrong. Answer **d** misreads the `sha` field, which exists to catch a record *filed under a commit it is not about*, the copied-directory case. An honest record for an abandoned commit matches its own path perfectly.
```

```quiz
id: pipe-reading-a-half-run
question: "A commit's status directory holds exactly two files, `lint` concluding `success` and `test` concluding `failure`. There is no `build` and no `scan`. What does that tell a reviewer?"
options:
  - id: a
    text: "`test` failed, so `build` and `scan` never started, and nothing at all is known about whether this commit builds or what is in its image"
    correct: true
  - id: b
    text: "The build and the scan ran and found nothing worth reporting, which is why they wrote no record"
  - id: c
    text: "The build and the scan were skipped by a condition in the workflow, because act does not start a job whose dependency concluded `failure`"
  - id: d
    text: "The build and the scan crashed hard enough to take the runner with them, which is why neither a record nor a log survives"
explanation: |
  Absence means never-run, and in a `needs` chain it is the normal consequence of a failure upstream rather than a sign of anything unusual. The gate reports the first thing that actually went wrong — `test on … concluded failure` — and the two unknowns behind it stay unknown, which is the honest answer to a question nobody asked the machine. Answer **b** inverts the design: every check here records its conclusion whether it passes or fails, so silence is never good news. Answer **c** is close enough to be worth untangling — the effect is right, the mechanism is wrong. There is no `if:` condition anywhere in this workflow; `needs` makes the dependency, and act stops the chain because the job it depended on exited non-zero. And answer **d** is ruled out by act's own last line, which names the job that stopped the run, and by the logs directory, which holds exactly the two logs the two jobs that ran produced.
```
