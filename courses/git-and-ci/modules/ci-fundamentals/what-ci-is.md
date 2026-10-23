---
id: what-ci-is
title: "What CI/CD is"
summary: "CI is not a product: it is a program that runs when a ref moves. This lesson builds the whole chain out of parts you can read — a bare repository whose `post-receive` hook writes down the ref, the old id and the new id; a tool that turns that line into the GitHub push event a hosted runner would have been handed; and `act`, which runs the workflow on this node from that event. Three jobs answer the three different questions people mean by CI/CD: does this commit pass, is it ready to release, and does it go out."
minutes: 110
objectives:
  - "Read what a server is told by a push: the ref, the old object id and the new one, from a `post-receive` hook"
  - "Build a GitHub push event from that line, and name the fields `act` reads from it"
  - "Run one job of a workflow with `act push --eventpath --job` and read its exit status"
  - "Explain why a run can report one commit while testing another, and keep the event honest"
  - "Tell an integration check, a release build and a deployment apart by the question each answers"
  - "Gate a deployment on a recorded approval, and deploy the bytes the release job produced"
sources:
  - title: "githooks(5)"
    url: https://git-scm.com/docs/githooks
  - title: "act user guide"
    url: https://nektosact.com/
  - title: "Push event payload"
    url: https://docs.github.com/en/webhooks/webhook-events-and-payloads#push
resources:
  - title: "About continuous integration with GitHub Actions"
    url: https://docs.github.com/en/actions/concepts/overview/continuous-integration
    kind: docs
    note: "GitHub's own account of what the integration half is for."
  - title: "About continuous deployment"
    url: https://docs.github.com/en/actions/concepts/overview/continuous-deployment
    kind: docs
    note: "The delivery half, and where approvals sit in it."
  - title: "act: events and payloads"
    url: https://nektosact.com/usage/index.html
    kind: tool
    note: "The command line this lesson uses: events, `--eventpath`, `--job` and `--list`."
---

## A server, a clone, and one workflow

```console runnable
$ ls
events
origin.git
records
tools
work

$ git -C origin.git rev-parse --is-bare-repository
true

$ cat origin.git/hooks/post-receive
#!/bin/sh
# One line of standard input per updated ref: the value it had, the value it has now, its name.
while read -r before after ref; do
	printf '%s %s %s\n' "$ref" "$before" "$after" >> "$GIT_DIR/received.log"
	echo "received $ref at $(git rev-parse --short "$after")"
done

$ ls work; cat work/.env
core.txt
test.sh
LAB=/home/learner/lab/ci-fundamentals/first

$ grep -n "^  [a-z]*:\|needs:\|if:\|name: [a-z]" work/.github/workflows/ci.yml
1:name: ci
5:  check:
6:    name: check
10:      - name: record what the run was given
15:      - name: run the tests
18:  release:
19:    name: release
20:    needs: check
21:    if: startsWith(github.ref, 'refs/tags/')
25:      - name: build the artifact the tag names
34:  deploy:
35:    name: deploy
36:    needs: release
37:    if: startsWith(github.ref, 'refs/tags/')
40:      - name: require an approval for this tag
47:      - name: put the artifact live
```

Nothing in this lab is a service. `origin.git` is a bare repository — no working tree, which is what `--is-bare-repository` reports — and it stands in for the hosted one. Its `post-receive` hook is six lines long, and those six lines are the whole trigger mechanism: Git hands the hook one line per updated ref on standard input, and the hook writes each one into `received.log` and echoes a sentence back to whoever pushed.

`work` is the clone. `records`, `events` and `tools` are the lab's own: the runs write their findings into `records`, the event files live in `events`, and `tools/event.sh` is the one program here that is not Git or act.

`work/.env` is how the jobs find the lab. act reads a `.env` beside the workflow by default and passes what it finds to every step, so `$LAB` inside the workflow is this directory. The file is in `.gitignore`: it is local configuration, not part of the project.

The workflow has three jobs — `check`, `release` and `deploy` — and the two `if:` lines and the two `needs:` lines are the entire policy. Those twelve numbered lines are the lesson: everything below is what they do when a ref moves.

## The push is the trigger

```console runnable
$ cat test.sh
#!/bin/sh
# The project's whole test suite: core.txt is written in lower case.
if grep -q '[A-Z]' core.txt; then
	echo "core.txt shouts: $(grep -n '[A-Z]' core.txt | head -1)"
	exit 1
fi
echo "core.txt is quiet"

$ git log --oneline
8ac4042 the first import

$ git push -u origin main
remote: received refs/heads/main at 8ac4042
To ../origin.git
 * [new branch]      main -> main
branch 'main' set up to track 'origin/main'.

$ cat ../origin.git/received.log
refs/heads/main 0000000000000000000000000000000000000000 8ac40424e9c6bfa82432577c79af5e422ba3f74e

$ git rev-parse main
8ac40424e9c6bfa82432577c79af5e422ba3f74e
```

`test.sh` is the project's whole test suite: it fails when `core.txt` has a capital letter in it. Small enough to read, which is the only thing that matters here.

Then the push, and the first interesting line in this lesson is the one that comes back prefixed with `remote:`. That is the hook talking: it ran on the server, inside the bare repository, with the push still in progress. Everything a continuous-integration system knows at the moment it starts is in `received.log`:

- the **ref** that moved — `refs/heads/main`;
- the id it had — forty zeroes, because the branch did not exist yet;
- the id it has now.

`git rev-parse main` in the clone prints the same id as the third field. That is the only reason any of this works: both sides are naming the same commit object, and the name is the content.

A hosted CI adds nothing to this. It wraps those three fields in JSON, adds who pushed and which repository it was, and starts a program. [[hooks-and-policy]] is where the hooks themselves live, including the one that can refuse a push rather than report it.

## The event

```console runnable
$ cat ../tools/event.sh
#!/bin/sh
# The push event a hosted CI would have been sent, built from the last line the server logged.
set -eu
zero=0000000000000000000000000000000000000000
set -- $(tail -n 1 "$1")
jq -n --arg ref "$1" --arg before "$2" --arg after "$3" --arg zero "$zero" '{
  ref: $ref,
  before: $before,
  after: $after,
  created: ($before == $zero),
  deleted: false,
  forced: false,
  head_commit: { id: $after },
  pusher: { name: "jlerner", email: "jl@example.invalid" },
  repository: { full_name: "lab/app", default_branch: "main" }
}'

$ sh ../tools/event.sh ../origin.git/received.log > ../events/push.json; jq . ../events/push.json
{
  "ref": "refs/heads/main",
  "before": "0000000000000000000000000000000000000000",
  "after": "8ac40424e9c6bfa82432577c79af5e422ba3f74e",
  "created": true,
  "deleted": false,
  "forced": false,
  "head_commit": {
    "id": "8ac40424e9c6bfa82432577c79af5e422ba3f74e"
  },
  "pusher": {
    "name": "jlerner",
    "email": "jl@example.invalid"
  },
  "repository": {
    "full_name": "lab/app",
    "default_branch": "main"
  }
}

$ jq -r ".after" ../events/push.json; git rev-parse main
8ac40424e9c6bfa82432577c79af5e422ba3f74e
8ac40424e9c6bfa82432577c79af5e422ba3f74e
```

`tools/event.sh` takes the last line of the log and prints the push event a hosted runner would have been handed. Nine lines of shell and a `jq` template; the fields are GitHub's, and act reads them:

- `ref` is what the run calls `github.ref`, and it decides the whole flow: every `if:` in this workflow is a question about it.
- `before` and `after` are the hook's first two fields. `created` is true exactly when `before` is all zeroes — the branch was new.
- `after` is also what `github.sha` becomes, but only because `deleted` is in the file and false. That is act's rule, and it is worth knowing: for a push event act takes `github.sha` from `after` when the event says `"deleted": false`, and otherwise ignores the event and uses whatever `HEAD` is in the clone. An event file written without that one key produces runs that report the commit you happen to have checked out.
- `head_commit`, `pusher` and `repository` are context. Nothing in this workflow reads them; a workflow that posts a status or names an artifact after the repository would.

The last two lines are the check worth making every time: the `after` in the event and `git rev-parse main` in the clone are the same forty characters. The event and the repository agree about which commit this run is about.

## The first question: does this commit pass?

```console runnable
$ sed -n "5,16p" .github/workflows/ci.yml
  check:
    name: check
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - name: record what the run was given
        run: |
          printf 'event %s\nref %s\ntype %s\nsha %s\n' \
            "$GITHUB_EVENT_NAME" "$GITHUB_REF" "$GITHUB_REF_TYPE" "$GITHUB_SHA" \
            > "$LAB/records/check.txt"
      - name: run the tests
        run: sh test.sh

$ act --list
Stage  Job ID   Job name  Workflow name  Workflow file  Events
0      check    check     ci             ci.yml         push
1      release  release   ci             ci.yml         push
2      deploy   deploy    ci             ci.yml         push

$ act push --eventpath ../events/push.json --job check; print "act $?"
[ci/check] ⭐ Run Set up job
[ci/check]   ✅  Success - Set up job
[ci/check] ⭐ Run Main actions/checkout@v7
[ci/check]   ✅  Success - Main actions/checkout@v7 [2.242083ms]
[ci/check] ⭐ Run Main record what the run was given
[ci/check]   ✅  Success - Main record what the run was given [1.242459ms]
[ci/check] ⭐ Run Main run the tests
[ci/check]   | core.txt is quiet
[ci/check]   ✅  Success - Main run the tests [1.299083ms]
[ci/check] ⭐ Run Complete job
[ci/check] Cleaning up container for job check
[ci/check]   ✅  Success - Complete job
[ci/check] 🏁  Job succeeded
act 0

$ cat ../records/check.txt
event push
ref refs/heads/main
type branch
sha 8ac40424e9c6bfa82432577c79af5e422ba3f74e
```

`act --list` reads the workflow and prints the plan without running anything. **Stage** is the order `needs:` produces: `check` is stage 0, `release` needs `check` so it is stage 1, and `deploy` needs `release` so it is stage 2. Jobs in the same stage would run at the same time.

Then the run. `act push --eventpath ../events/push.json --job check` means: pretend the `push` event in that file just arrived, and run the job whose id is `check`. The sandbox's `~/.actrc` sends `ubuntu-latest` jobs to this node itself rather than into a runner image of several gigabytes, so the steps run here, as the learner, in a directory act copies the working tree into. (act also writes one line to standard error naming the Docker socket it found; it is the same line every time and the blocks in this lesson leave it out.)

Read the job's log as four parts: `Set up job`, then one `Run Main` line per step, then `Complete job`, then the verdict. `actions/checkout@v7` takes milliseconds because act does not clone anything — it copies the files beside you, including changes you have not committed, which is a difference from the hosted runner worth remembering. `run the tests` printed the test's own line, `core.txt is quiet`. `Job succeeded`, and act exited 0.

`records/check.txt` is what the job wrote down: the event name, the ref, the ref type and the commit id. That is an integration check: one question — *does this commit pass the project's own tests* — asked about one named commit, answered yes or no.

## The answer that matters is no

```console runnable
$ printf "alpha\nBETA\ngamma\n" > core.txt; git commit -q -am "a line that shouts"; git push origin main
remote: received refs/heads/main at 42e6e19
To ../origin.git
   8ac4042..42e6e19  main -> main

$ act push --eventpath ../events/push.json --job check; print "act $?"
[ci/check] ⭐ Run Set up job
[ci/check]   ✅  Success - Set up job
[ci/check] ⭐ Run Main actions/checkout@v7
[ci/check]   ✅  Success - Main actions/checkout@v7 [2.68675ms]
[ci/check] ⭐ Run Main record what the run was given
[ci/check]   ✅  Success - Main record what the run was given [1.006167ms]
[ci/check] ⭐ Run Main run the tests
[ci/check]   | core.txt shouts: 2:BETA
[ci/check]   ❌  Failure - Main run the tests [1.9455ms]
[ci/check] exit status 1
[ci/check] ⭐ Run Complete job
[ci/check]   ✅  Success - Complete job
[ci/check] 🏁  Job failed
Error: Job 'check' failed
act 1

$ grep sha ../records/check.txt; git rev-parse main
sha 8ac40424e9c6bfa82432577c79af5e422ba3f74e
42e6e1973c07e3f7cb72b70a4feac76e8d9f0983

$ sh ../tools/event.sh ../origin.git/received.log > ../events/push.json; jq -r ".before, .after" ../events/push.json
8ac40424e9c6bfa82432577c79af5e422ba3f74e
42e6e1973c07e3f7cb72b70a4feac76e8d9f0983

$ act push --eventpath ../events/push.json --job check; print "act $?"
[ci/check] ⭐ Run Set up job
[ci/check]   ✅  Success - Set up job
[ci/check] ⭐ Run Main actions/checkout@v7
[ci/check]   ✅  Success - Main actions/checkout@v7 [3.287792ms]
[ci/check] ⭐ Run Main record what the run was given
[ci/check]   ✅  Success - Main record what the run was given [953.667µs]
[ci/check] ⭐ Run Main run the tests
[ci/check]   | core.txt shouts: 2:BETA
[ci/check]   ❌  Failure - Main run the tests [1.709417ms]
[ci/check] exit status 1
[ci/check] ⭐ Run Complete job
[ci/check]   ✅  Success - Complete job
[ci/check] 🏁  Job failed
Error: Job 'check' failed
act 1

$ cat ../records/check.txt
event push
ref refs/heads/main
type branch
sha 42e6e1973c07e3f7cb72b70a4feac76e8d9f0983
```

A capital letter goes into `core.txt`, it is committed, and it is pushed: the hook logs a second line, this time with a real id in the old-value field.

The next command is the interesting one, because the event file was not regenerated. act runs the workflow, the test fails on the file as it is now — `core.txt shouts: 2:BETA` — the step is marked `❌  Failure`, the job is `Job failed`, and act exits 1. A failing job means a non-zero exit status, which is the only thing a script wrapping act needs to read.

But look at what the run recorded: `sha` is still the first commit, while `git rev-parse main` is the second. The run tested the second commit's content and reported the first commit's id. act never fetched, never checked anything out, and never compared the two: it took the sha from the event file and the files from the directory it was started in. A hosted runner would have checked out the id in the event, so the two can never disagree there; locally they can, and a record that names the wrong commit is worse than no record at all.

Regenerating the event from the log fixes it. `before` is now the first commit and `after` the second, the run fails again — the content really is broken — and this time the record names the commit that failed. The refusal is the point of the whole job: an integration check earns its keep on the days it says no, and the id in that `no` is what makes it actionable. [[undo-and-recovery]] has the commands for getting out of the mess; what CI owes you is the news.

## The second question: is this ready to release?

```console runnable
$ printf "alpha\nbeta\ngamma\n" > core.txt; git commit -q -am "the shouting line, quietened"; git push -q origin main
remote: received refs/heads/main at 5a1e9e5

$ git tag -a v1.0.0 -m "the first release"; git push origin v1.0.0
remote: received refs/tags/v1.0.0 at fad6af1
To ../origin.git
 * [new tag]         v1.0.0 -> v1.0.0

$ tail -1 ../origin.git/received.log; git rev-parse v1.0.0; git rev-parse v1.0.0^{commit}
refs/tags/v1.0.0 0000000000000000000000000000000000000000 fad6af1e29c1e49574bfd8304f60596038372eef
fad6af1e29c1e49574bfd8304f60596038372eef
5a1e9e589ad0a2d45bf71d2d12c688032529f76a

$ sh ../tools/event.sh ../origin.git/received.log > ../events/tag.json; jq -r ".ref, .after, .created" ../events/tag.json
refs/tags/v1.0.0
fad6af1e29c1e49574bfd8304f60596038372eef
true

$ sed -n "18,32p" .github/workflows/ci.yml
  release:
    name: release
    needs: check
    if: startsWith(github.ref, 'refs/tags/')
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - name: build the artifact the tag names
        run: |
          v="${GITHUB_REF#refs/tags/}"
          mkdir -p "$LAB/dist"
          tar --sort=name --owner=0 --group=0 --numeric-owner --mtime=@1789117200 \
            -czf "$LAB/dist/app-$v.tar.gz" core.txt test.sh
          printf '%s %s %s\n' "$v" "$GITHUB_SHA" \
            "$(sha256sum "$LAB/dist/app-$v.tar.gz" | cut -c1-16)" > "$LAB/records/release.txt"

$ act push --eventpath ../events/tag.json --job release; print "act $?"
[ci/check] ⭐ Run Set up job
[ci/check]   ✅  Success - Set up job
[ci/check] ⭐ Run Main actions/checkout@v7
[ci/check]   ✅  Success - Main actions/checkout@v7 [2.547041ms]
[ci/check] ⭐ Run Main record what the run was given
[ci/check]   ✅  Success - Main record what the run was given [1.094833ms]
[ci/check] ⭐ Run Main run the tests
[ci/check]   | core.txt is quiet
[ci/check]   ✅  Success - Main run the tests [1.248625ms]
[ci/check] ⭐ Run Complete job
[ci/check] Cleaning up container for job check
[ci/check]   ✅  Success - Complete job
[ci/check] 🏁  Job succeeded
[ci/release] ⭐ Run Set up job
[ci/release]   ✅  Success - Set up job
[ci/release] ⭐ Run Main actions/checkout@v7
[ci/release]   ✅  Success - Main actions/checkout@v7 [2.270084ms]
[ci/release] ⭐ Run Main build the artifact the tag names
[ci/release]   ✅  Success - Main build the artifact the tag names [3.12625ms]
[ci/release] ⭐ Run Complete job
[ci/release] Cleaning up container for job release
[ci/release]   ✅  Success - Complete job
[ci/release] 🏁  Job succeeded
act 0

$ ls ../dist; cat ../records/release.txt ../records/check.txt
app-v1.0.0.tar.gz
v1.0.0 fad6af1e29c1e49574bfd8304f60596038372eef 61bd7ef99bfee5af
event push
ref refs/tags/v1.0.0
type tag
sha fad6af1e29c1e49574bfd8304f60596038372eef
```

The shouting line is quietened, committed and pushed, and then the second kind of event arrives: a tag.

`git tag -a` makes an annotated tag — an object of its own, with a message — and pushing it logs a line whose ref is `refs/tags/v1.0.0`. The id in that line is the **tag object's** id, not the commit's: `git rev-parse v1.0.0` prints the tag object, and `git rev-parse v1.0.0^{commit}` prints the commit it points at. GitHub's push event for a tag carries the same thing in `after`, so `github.sha` in a tag run is the tag object. A job that needs the commit has to ask for it, with `^{commit}`, exactly as here. [[signing-and-releases]] is where annotated and signed tags are made properly.

The `release` job has two conditions on it. `needs: check` means it does not start until the tests have passed — in the log you can see `check` run first, even though the command asked for `release` by name, because act runs a job's dependencies. `if: startsWith(github.ref, 'refs/tags/')` means it runs for tags and nothing else.

What it produces is the other half of the difference: an artifact. The `tar` flags — `--sort=name`, `--owner=0`, `--group=0`, `--numeric-owner`, `--mtime=@…` — are there so the same input makes the same bytes, which is what lets the next job check that what it deploys is what was built. The record is the version, the id the event named, and the first sixteen characters of the archive's SHA-256.

Release readiness is a different question from integration. Integration asks whether a commit is sound; a release asks what gets shipped, under what version, and produces the bytes that will be shipped. The `check` record proves it: same workflow, same job, but `ref` is now a tag and `type` is `tag`.

## The third question: does it go out?

```console runnable
$ sed -n "34,53p" .github/workflows/ci.yml
  deploy:
    name: deploy
    needs: release
    if: startsWith(github.ref, 'refs/tags/')
    runs-on: ubuntu-latest
    steps:
      - name: require an approval for this tag
        run: |
          v="${GITHUB_REF#refs/tags/}"
          if ! grep -q "^$v\$" "$LAB/approved" 2>/dev/null; then
            echo "no approval on file for $v"
            exit 1
          fi
      - name: put the artifact live
        run: |
          v="${GITHUB_REF#refs/tags/}"
          mkdir -p "$LAB/live"
          cp "$LAB/dist/app-$v.tar.gz" "$LAB/live/app.tar.gz"
          printf '%s %s %s\n' "$v" "$GITHUB_SHA" \
            "$(sha256sum "$LAB/live/app.tar.gz" | cut -c1-16)" > "$LAB/records/deploy.txt"

$ act push --eventpath ../events/tag.json --job deploy; print "act $?"
[ci/check] ⭐ Run Set up job
[ci/check]   ✅  Success - Set up job
[ci/check] ⭐ Run Main actions/checkout@v7
[ci/check]   ✅  Success - Main actions/checkout@v7 [2.957625ms]
[ci/check] ⭐ Run Main record what the run was given
[ci/check]   ✅  Success - Main record what the run was given [899.792µs]
[ci/check] ⭐ Run Main run the tests
[ci/check]   | core.txt is quiet
[ci/check]   ✅  Success - Main run the tests [1.374916ms]
[ci/check] ⭐ Run Complete job
[ci/check] Cleaning up container for job check
[ci/check]   ✅  Success - Complete job
[ci/check] 🏁  Job succeeded
[ci/release] ⭐ Run Set up job
[ci/release]   ✅  Success - Set up job
[ci/release] ⭐ Run Main actions/checkout@v7
[ci/release]   ✅  Success - Main actions/checkout@v7 [2.069292ms]
[ci/release] ⭐ Run Main build the artifact the tag names
[ci/release]   ✅  Success - Main build the artifact the tag names [3.308583ms]
[ci/release] ⭐ Run Complete job
[ci/release] Cleaning up container for job release
[ci/release]   ✅  Success - Complete job
[ci/release] 🏁  Job succeeded
[ci/deploy ] ⭐ Run Set up job
[ci/deploy ]   ✅  Success - Set up job
[ci/deploy ] ⭐ Run Main require an approval for this tag
[ci/deploy ]   | no approval on file for v1.0.0
[ci/deploy ]   ❌  Failure - Main require an approval for this tag [1.266917ms]
[ci/deploy ] exit status 1
[ci/deploy ] ⭐ Run Complete job
[ci/deploy ]   ✅  Success - Complete job
[ci/deploy ] 🏁  Job failed
Error: Job 'deploy' failed
act 1

$ ls ../live; ls ../records
ls: cannot access '../live': No such file or directory
check.txt
release.txt

$ printf "v1.0.0\n" > ../approved

$ act push --eventpath ../events/tag.json --job deploy; print "act $?"
[ci/check] ⭐ Run Set up job
[ci/check]   ✅  Success - Set up job
[ci/check] ⭐ Run Main actions/checkout@v7
[ci/check]   ✅  Success - Main actions/checkout@v7 [2.8385ms]
[ci/check] ⭐ Run Main record what the run was given
[ci/check]   ✅  Success - Main record what the run was given [1.024208ms]
[ci/check] ⭐ Run Main run the tests
[ci/check]   | core.txt is quiet
[ci/check]   ✅  Success - Main run the tests [1.274167ms]
[ci/check] ⭐ Run Complete job
[ci/check] Cleaning up container for job check
[ci/check]   ✅  Success - Complete job
[ci/check] 🏁  Job succeeded
[ci/release] ⭐ Run Set up job
[ci/release]   ✅  Success - Set up job
[ci/release] ⭐ Run Main actions/checkout@v7
[ci/release]   ✅  Success - Main actions/checkout@v7 [2.004ms]
[ci/release] ⭐ Run Main build the artifact the tag names
[ci/release]   ✅  Success - Main build the artifact the tag names [2.989084ms]
[ci/release] ⭐ Run Complete job
[ci/release] Cleaning up container for job release
[ci/release]   ✅  Success - Complete job
[ci/release] 🏁  Job succeeded
[ci/deploy ] ⭐ Run Set up job
[ci/deploy ]   ✅  Success - Set up job
[ci/deploy ] ⭐ Run Main require an approval for this tag
[ci/deploy ]   ✅  Success - Main require an approval for this tag [1.2615ms]
[ci/deploy ] ⭐ Run Main put the artifact live
[ci/deploy ]   ✅  Success - Main put the artifact live [2.391208ms]
[ci/deploy ] ⭐ Run Complete job
[ci/deploy ] Cleaning up container for job deploy
[ci/deploy ]   ✅  Success - Complete job
[ci/deploy ] 🏁  Job succeeded
act 0

$ cat ../records/deploy.txt ../records/release.txt
v1.0.0 fad6af1e29c1e49574bfd8304f60596038372eef 61bd7ef99bfee5af
v1.0.0 fad6af1e29c1e49574bfd8304f60596038372eef 61bd7ef99bfee5af

$ sha256sum ../live/app.tar.gz ../dist/app-v1.0.0.tar.gz | cut -c1-16
61bd7ef99bfee5af
61bd7ef99bfee5af
```

The `deploy` job has no tests and no build. Its first step is a question about policy: is there an approval on file for this version? There is not, so the step prints `no approval on file for v1.0.0`, exits 1, and the job fails. `live` does not exist, and `records` holds two files, not three. Nothing went out.

A one-line file is a poor approval system and a perfectly good illustration: the gate is not a technical step the pipeline can satisfy by trying harder. Somebody has to decide. On a hosted runner the same decision is an environment with required reviewers, and the job waits instead of failing; the shape — *the pipeline stops until a human has recorded a decision about this exact version* — is the same.

With `v1.0.0` written into `approved`, the same command runs the same three jobs and this time `deploy` copies the archive into `live` and records what it did. The last two commands are the check that makes the word *deployment* mean something: the digest in `live` is the digest the `release` job recorded. The deploy job built nothing. It shipped the bytes that were tested, and it can say so.

## Three questions, one history

```console runnable
$ cat ../origin.git/received.log
refs/heads/main 0000000000000000000000000000000000000000 8ac40424e9c6bfa82432577c79af5e422ba3f74e
refs/heads/main 8ac40424e9c6bfa82432577c79af5e422ba3f74e 42e6e1973c07e3f7cb72b70a4feac76e8d9f0983
refs/heads/main 42e6e1973c07e3f7cb72b70a4feac76e8d9f0983 5a1e9e589ad0a2d45bf71d2d12c688032529f76a
refs/tags/v1.0.0 0000000000000000000000000000000000000000 fad6af1e29c1e49574bfd8304f60596038372eef

$ git log --oneline --decorate
5a1e9e5 (HEAD -> main, tag: v1.0.0, origin/main) the shouting line, quietened
42e6e19 a line that shouts
8ac4042 the first import

$ act push --eventpath ../events/push.json; print "act $?"
[ci/check] ⭐ Run Set up job
[ci/check]   ✅  Success - Set up job
[ci/check] ⭐ Run Main actions/checkout@v7
[ci/check]   ✅  Success - Main actions/checkout@v7 [2.269ms]
[ci/check] ⭐ Run Main record what the run was given
[ci/check]   ✅  Success - Main record what the run was given [936.542µs]
[ci/check] ⭐ Run Main run the tests
[ci/check]   | core.txt is quiet
[ci/check]   ✅  Success - Main run the tests [1.313ms]
[ci/check] ⭐ Run Complete job
[ci/check] Cleaning up container for job check
[ci/check]   ✅  Success - Complete job
[ci/check] 🏁  Job succeeded
act 0

$ act push --eventpath ../events/push.json --verbose 2>&1 | grep "Skipping job"
[ci/release] [DEBUG] Skipping job 'release' due to 'startsWith(github.ref, 'refs/tags/')'
[ci/deploy ] [DEBUG] Skipping job 'deploy' due to 'startsWith(github.ref, 'refs/tags/')'

$ cat ../records/check.txt ../records/release.txt ../records/deploy.txt
event push
ref refs/heads/main
type branch
sha 42e6e1973c07e3f7cb72b70a4feac76e8d9f0983
v1.0.0 fad6af1e29c1e49574bfd8304f60596038372eef 61bd7ef99bfee5af
v1.0.0 fad6af1e29c1e49574bfd8304f60596038372eef 61bd7ef99bfee5af
```

Four lines in `received.log`, and they are the complete record of what the server was told: three pushes to `main` — a creation and two updates — and one tag. `git log --decorate` shows the same four facts from the clone's side.

Run the workflow on the branch event with no `--job` and only `check` runs. The other two are not failures and not errors; they are simply not started, and at the default log level act says nothing about them at all. `--verbose` prints the reason, once per job, quoting the expression that came out false. A job that is skipped because its `if:` is false is the normal state of most jobs in most runs.

The three records are the three answers, and they are what the vocabulary actually means:

- **Continuous integration** is `check` running on every push, automatically. The commit is tested whether or not anyone asks.
- **Continuous delivery** is `release` running on the tag, automatically: every accepted change ends up as an artifact that *could* be shipped, built once, with its digest written down.
- **Continuous deployment** is `deploy` running without the `approved` file — the same pipeline with the gate removed. Shipping is then a consequence of merging, not a decision of its own.

Which of the three you want is a judgement about the project, not about the tool. All three are the same program: a workflow, started by a ref moving, reading an event that says which ref and which id.

## What the manual says

```console runnable
$ MANWIDTH=78 git help hooks 2>/dev/null | col -bx | sed -n "/^   post-receive$/,+8p"
   post-receive
       This hook is invoked by git-receive-pack(1) when it reacts to git push
       and updates reference(s) in its repository. The hook executes on the
       remote repository once after all the proposed ref updates are
       processed and if at least one ref is updated as the result.

       The hook takes no arguments. It receives one line on standard input
       for each ref that is successfully updated following the same format as
       the pre-receive hook.

$ MANWIDTH=78 git help hooks 2>/dev/null | col -bx | sed -n "/^   pre-receive$/,+16p" | tail -9
       input a line of the format:

           <old-oid> SP <new-oid> SP <ref-name> LF

       where <old-oid> is the old object name stored in the ref, <new-oid> is
       the new object name to be stored in the ref and <ref-name> is the full
       name of the ref. When creating a new ref, <old-oid> is the all-zeroes
       object name.


$ act --help | sed -n "/-e, --eventpath/p; /-j, --job/p; /-l, --list/p; /--env-file/p"
      --env-file string                                   environment file to read and use as env in the containers (default ".env")
  -e, --eventpath string                                  path to event JSON file
  -j, --job string                                        run a specific job ID
  -l, --list                                              list workflows
```

Two passages and three options.

`githooks(5)` on `post-receive`: it is invoked by `git receive-pack` when it reacts to `git push` and updates references, it executes once after all the proposed updates are processed and only if at least one ref was actually updated, and it takes no arguments — it receives one line on standard input per updated ref, in the same format as `pre-receive`.

That format is the one this lab's whole trigger is built on: `<old-oid> SP <new-oid> SP <ref-name> LF`, with the all-zeroes name when a ref is being created. Three fields, one line, and every CI system in the world starts from them.

And act's own help for the three options this lesson used: `-e, --eventpath` for the path to the event JSON, `-j, --job` to run one job id, `-l, --list` to list without running, and `--env-file`, whose default is the `.env` the lab relies on.

The next lesson takes the same workflow apart along the other axis: jobs, stages, what `needs` really orders, and how a run reports success, failure and the jobs it never started.

```task
id: ci-what-the-server-knew
title: Write down what the server was told
goal: |
  `~/lab/ci-fundamentals/told` holds the lab: `origin.git` with its `post-receive` hook, and `work`, a clone with one commit that has never been pushed.

  Push `main`, then record what the push told the server. Write four files in the lab directory, not in the clone:

  - `remote.txt`: the lines of the push's output that came back from the hook, the ones that start with `remote:`;
  - `ref.txt`: the ref field of the line the hook logged;
  - `before.txt`: the value that ref had before the push;
  - `after.txt`: the value it has now.
hints:
  - 'The hook appends to `received.log` inside the bare repository, and the push prints its own output on standard error.'
  - 'The log line is three fields separated by spaces: the ref, the old id, the new id.'
  - '`cut -d" " -f1` takes the first field of a line, and `-f2` and `-f3` take the others.'
  - 'A ref that did not exist before has forty zeroes as its old value, and you should not have to type them.'
checks:
  - name: The hook answered the push
    run: 'cd /home/learner/lab/ci-fundamentals/told && grep -c "^remote: received refs/heads/main at " remote.txt'
    expect: "1"
  - name: The ref that moved
    run: 'cd /home/learner/lab/ci-fundamentals/told && cat ref.txt'
    expect: "refs/heads/main"
  - name: Created from nothing
    run: 'cd /home/learner/lab/ci-fundamentals/told && b=$(cat before.txt) && test "$b" = "$(printf "%040d" 0)" && echo zeroes'
    expect: "zeroes"
  - name: Both sides name the same commit
    run: 'cd /home/learner/lab/ci-fundamentals/told && a=$(cat after.txt) && test -n "$a" && test "$a" = "$(git -C work rev-parse main)" && echo same'
    expect: "same"
setup: |
  CI_DIR=/home/learner/lab/ci-fundamentals/told
  @include shared/ci-start.sh
solution: |
  T=/home/learner/lab/ci-fundamentals/told
  cd $T/work
  git push -u origin main 2>&1 | grep '^remote:' > $T/remote.txt
  L=$(tail -1 $T/origin.git/received.log)
  echo "$L" | cut -d' ' -f1 > $T/ref.txt
  echo "$L" | cut -d' ' -f2 > $T/before.txt
  echo "$L" | cut -d' ' -f3 > $T/after.txt
```

```task
id: ci-run-the-check
title: Ask the integration question
goal: |
  `~/lab/ci-fundamentals/asked` holds the same lab, with `main` already pushed and `received.log` already written.

  Build the push event from the server's log with `tools/event.sh`, save it as `events/push.json`, and run only the `check` job on it. Then record what happened. Write three files in the lab directory:

  - `status.txt`: the exit status `act` returned;
  - `quiet.txt`: the line the test printed inside the run, with the job's prefix removed;
  - `event-sha.txt`: the `after` field of the event you built.

  Leave the job's own `records/check.txt` where it wrote it.
hints:
  - '`sh tools/event.sh origin.git/received.log` prints the event; redirect it into `events/push.json`.'
  - 'act has to run where the workflow is, so run it from inside the clone, and the event path is then one directory up.'
  - 'Save the exit status with `echo $?` on the line after the command, before anything else overwrites it.'
  - 'act prefixes a step''s output with the job name and a bar, and `sed "s/.*| //"` removes everything up to it.'
checks:
  - name: The job passed
    run: 'cd /home/learner/lab/ci-fundamentals/asked && cat status.txt'
    expect: "0"
  - name: The test said so itself
    run: 'cd /home/learner/lab/ci-fundamentals/asked && cat quiet.txt'
    expect: "core.txt is quiet"
  - name: A branch, not a tag
    run: 'cd /home/learner/lab/ci-fundamentals/asked && grep "^type " records/check.txt'
    expect: "type branch"
  - name: The run, the event and the clone agree
    run: 'cd /home/learner/lab/ci-fundamentals/asked && s=$(sed -n "s/^sha //p" records/check.txt) && e=$(cat event-sha.txt) && test -n "$s" && test "$s" = "$e" && test "$e" = "$(git -C work rev-parse main)" && echo same'
    expect: "same"
setup: |
  CI_PUSHED=1
  CI_DIR=/home/learner/lab/ci-fundamentals/asked
  @include shared/ci-start.sh
solution: |
  A=/home/learner/lab/ci-fundamentals/asked
  sh $A/tools/event.sh $A/origin.git/received.log > $A/events/push.json
  cd $A/work
  act push --eventpath ../events/push.json --job check > $A/run.log 2>&1
  echo $? > $A/status.txt
  grep 'core.txt is quiet' $A/run.log | sed 's/.*| //' > $A/quiet.txt
  jq -r .after $A/events/push.json > $A/event-sha.txt
```

```task
id: ci-release-readiness
title: Ask the release question
goal: |
  `~/lab/ci-fundamentals/tagged` holds the same lab, with `main` already pushed.

  Tag the pushed commit as an annotated `v2.0.0` with the message `the second release`, push the tag, build the event for that push as `events/tag.json`, and run the `release` job on it. Then write two files in the lab directory:

  - `tagobject.txt`: the object id the tag itself has;
  - `commit.txt`: the id of the commit that tag names.

  Leave `records/release.txt` and `dist/` where the job put them.
hints:
  - '`git tag -a <name> -m <message>` makes an annotated tag, and pushing a tag means naming it on the `git push` command line.'
  - 'The same `tools/event.sh` works for a tag push: it reads whichever line the hook logged last.'
  - 'An annotated tag is an object of its own. `git rev-parse v2.0.0` prints it, and adding `^{commit}` follows it to the commit.'
  - 'The release job needs the check job, so running it by name runs both; you do not have to ask for `check` yourself.'
checks:
  - name: The version the job recorded
    run: 'cd /home/learner/lab/ci-fundamentals/tagged && cut -d" " -f1 records/release.txt'
    expect: "v2.0.0"
  - name: A tag run is about the tag object
    run: 'cd /home/learner/lab/ci-fundamentals/tagged && r=$(cut -d" " -f2 records/release.txt) && t=$(cat tagobject.txt) && c=$(cat commit.txt) && test -n "$t" && test "$r" = "$t" && test "$t" != "$c" && echo same'
    expect: "same"
  - name: And the commit is still the tip of main
    run: 'cd /home/learner/lab/ci-fundamentals/tagged && c=$(cat commit.txt) && test -n "$c" && test "$c" = "$(git -C work rev-parse main)" && echo same'
    expect: "same"
  - name: The record names the bytes it built
    run: 'cd /home/learner/lab/ci-fundamentals/tagged && r=$(cut -d" " -f3 records/release.txt) && a=$(sha256sum dist/app-v2.0.0.tar.gz | cut -c1-16) && test -n "$r" && test "$r" = "$a" && echo same'
    expect: "same"
setup: |
  CI_PUSHED=1
  CI_DIR=/home/learner/lab/ci-fundamentals/tagged
  @include shared/ci-start.sh
solution: |
  G=/home/learner/lab/ci-fundamentals/tagged
  cd $G/work
  git tag -a v2.0.0 -m "the second release"
  git push origin v2.0.0
  sh $G/tools/event.sh $G/origin.git/received.log > $G/events/tag.json
  act push --eventpath ../events/tag.json --job release > $G/run.log 2>&1
  git rev-parse v2.0.0 > $G/tagobject.txt
  git rev-parse v2.0.0^{commit} > $G/commit.txt
```

```task
id: ci-the-gate
title: Make the deployment wait for a decision
goal: |
  `~/lab/ci-fundamentals/gated` holds the same lab, with `main` pushed, `v2.0.0` tagged and pushed, and `events/tag.json` already built from that push.

  Run the `deploy` job on the tag event, which will refuse. Record the refusal, then record the approval for `v2.0.0` the way the workflow asks for it, and run the same command again. Write three files in the lab directory:

  - `refused.txt`: the exit status of the run that was refused;
  - `message.txt`: the line the refusing step printed, with the job's prefix removed;
  - `empty.txt`: how many files were live at that point.

  Leave `records/deploy.txt` and `live/` where the second run put them.
hints:
  - 'Read the first step of the `deploy` job in the workflow: it says exactly which file it looks in and what it expects to find there.'
  - 'A directory that does not exist yet has nothing in it, and `ls … 2>/dev/null | wc -l` counts that as zero without printing an error.'
  - 'The step prints its message through act, which prefixes it with the job name and a bar.'
  - 'Nothing needs rebuilding between the two runs: the deploy job depends on the release job, so each run builds the artifact again from the same tag.'
checks:
  - name: Refused, with a non-zero status
    run: 'cd /home/learner/lab/ci-fundamentals/gated && cat refused.txt'
    expect: "1"
  - name: And it said why
    run: 'cd /home/learner/lab/ci-fundamentals/gated && cat message.txt'
    expect: "no approval on file for v2.0.0"
  - name: Nothing had gone out
    run: 'cd /home/learner/lab/ci-fundamentals/gated && cat empty.txt'
    expect: "0"
  - name: What went live is what was built
    run: 'cd /home/learner/lab/ci-fundamentals/gated && d=$(cut -d" " -f3 records/deploy.txt) && r=$(cut -d" " -f3 records/release.txt) && l=$(sha256sum live/app.tar.gz | cut -c1-16) && test -n "$r" && test "$d" = "$r" && test "$l" = "$r" && echo same'
    expect: "same"
setup: |
  CI_TAGGED=1
  CI_DIR=/home/learner/lab/ci-fundamentals/gated
  @include shared/ci-start.sh
solution: |
  D=/home/learner/lab/ci-fundamentals/gated
  cd $D/work
  act push --eventpath ../events/tag.json --job deploy > $D/refused.log 2>&1
  echo $? > $D/refused.txt
  grep 'no approval' $D/refused.log | sed 's/.*| //' > $D/message.txt
  ls $D/live 2>/dev/null | wc -l > $D/empty.txt
  echo v2.0.0 > $D/approved
  act push --eventpath ../events/tag.json --job deploy > $D/deploy.log 2>&1
```

```quiz
id: ci-what-the-server-is-told
question: "A push updates two branches at once and the bare repository's `post-receive` hook runs. What does the hook get?"
options:
  - id: a
    text: "Two lines on standard input, each one the old object id, the new object id and the full ref name, and no command-line arguments"
    correct: true
  - id: b
    text: "Two invocations of the hook, one per ref, each with the ref name as its first argument"
  - id: c
    text: "One line on standard input naming the branch that moved last, with the rest in the reflog"
  - id: d
    text: "The pushed objects on standard input, which the hook is expected to read and index itself"
explanation: |
  `post-receive` runs once for the whole push, takes no arguments, and reads one line per successfully updated ref: `<old-oid> SP <new-oid> SP <ref-name> LF`, with the all-zeroes id when a ref is being created or deleted. `pre-receive` gets the same three fields before anything is written, which is why it is the one that can refuse. Those three fields are all any continuous-integration system is told to begin with: a hosted service wraps them in JSON, adds who pushed and which repository, and starts a program. Everything else a run knows, it goes and looks up.
```

```quiz
id: ci-stale-event-sha
question: "A local run of a workflow reports `github.sha` as a commit from yesterday, but the test fails on a change made this morning. What happened?"
options:
  - id: a
    text: "The event file was not rebuilt, so act took the sha from its `after` field while the steps ran against the files in the working tree"
    correct: true
  - id: b
    text: "act checked out the commit in the event and the working tree change leaked in through a mount"
  - id: c
    text: "The run used a cached result from yesterday, which the step durations in the log would confirm"
  - id: d
    text: "`github.sha` is always the merge-base of the branch and its upstream, which has not moved since yesterday"
explanation: |
  Locally the two halves come from different places. For a push event, act reads `github.sha` out of the event file's `after` when the file says `"deleted": false`, and otherwise falls back to the clone's `HEAD`; the steps, meanwhile, run against a copy of the working tree, uncommitted changes and all, because act's checkout copies rather than clones. A hosted runner cannot drift this way — it checks out the id the event named — so the habit that keeps local runs honest is to generate the event from the push you are actually testing, as `tools/event.sh` does from the server's log.
```

```quiz
id: ci-tag-run-sha
question: "A workflow triggered by pushing the annotated tag `v1.0.0` runs `git show $GITHUB_SHA` and sees a tag message, not a diff. Why?"
options:
  - id: a
    text: "The push event's `after` for a tag ref is the tag object's id, so `github.sha` is the tag, and the commit is `$GITHUB_SHA^{commit}`"
    correct: true
  - id: b
    text: "Annotated tags have no commit until they are merged, so `github.sha` is all that exists"
  - id: c
    text: "`github.sha` is the id of the workflow file for tag events, which is why it is not a commit"
  - id: d
    text: "`git show` prints the tag message whenever the repository is a shallow clone, whatever the id is"
explanation: |
  An annotated tag is an object: it has its own id, a message, a tagger and a pointer to the commit. Pushing it updates `refs/tags/v1.0.0` to the **tag object's** id, so that is what the hook logs, what the push event carries in `after`, and what `github.sha` becomes. A job that wants the commit asks for it — `git rev-parse $GITHUB_SHA^{commit}` — and a job that wants the version takes it from the ref name with `${GITHUB_REF#refs/tags/}`. A lightweight tag points straight at the commit and hides the distinction, which is exactly why release automation prefers the annotated kind.
```

```quiz
id: ci-delivery-versus-deployment
question: "A pipeline runs tests on every push and builds a versioned, checksummed artifact on every tag, but a release only goes live after someone writes the version into an approval file. What is this?"
options:
  - id: a
    text: "Continuous integration and continuous delivery, but not continuous deployment: the artifact is always ready to ship, and shipping is still a decision"
    correct: true
  - id: b
    text: "Continuous deployment, because the pipeline deploys without anyone touching the deployment job"
  - id: c
    text: "Continuous integration only, because a pipeline with a manual gate in it is not delivery"
  - id: d
    text: "Neither, since continuous delivery requires the deployment job to run on every push to the default branch"
explanation: |
  The three words name three different questions. Integration asks whether a commit is sound, and runs on every push. Delivery asks whether the project is shippable, and its evidence is an artifact built once, versioned and recorded — ready whether or not anyone ships it. Deployment asks whether it goes out, and continuous deployment is the case where that question is answered automatically by the first two. Removing the gate turns this pipeline into continuous deployment without changing a single test; keeping it is a judgement about the blast radius of being wrong, not about the tooling.
```
