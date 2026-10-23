---
id: release-idempotence-and-rollbacks
title: "Release idempotence and rollback"
summary: "A pipeline that runs once is a demonstration; a pipeline runs again. This lesson replays one tag event three times and watches the publisher refuse to build the same version twice, recovers a lost local record from the registry without replacing anything, and then takes a release that passes every check in the previous lesson and fails its health check — and puts the last working release back from its signed manifest, building nothing."
minutes: 120
objectives:
  - "Replay a tag event from a file with `act push --eventpath`, and read how a job learns which version it is publishing"
  - "Write the event a tag push would have sent, with the fields a job actually reads"
  - "Make a publisher idempotent by asking the registry what exists instead of rebuilding to find out"
  - "See why a rebuild cannot answer that question, with a cached and an uncached build of one commit"
  - "Recover a lost local record from the registry without replacing a published image"
  - "Keep a job honest about its own trigger, since `act` does not apply a workflow's `tags:` filter"
  - "Watch a signed, published, policy-clean release fail the only check that runs it"
  - "Roll a deployment back to an earlier release from its signed manifest alone, building nothing"
sources:
  - title: "act: usage and flags"
    url: https://nektosact.com/usage/index.html
  - title: "GitHub Actions: events that trigger workflows"
    url: https://docs.github.com/en/actions/using-workflows/events-that-trigger-workflows
  - title: "OCI distribution specification"
    url: https://github.com/opencontainers/distribution-spec/blob/main/spec.md
  - title: "Docker: pulling an image by digest"
    url: https://docs.docker.com/reference/cli/docker/image/pull/#pull-an-image-by-digest-immutable-identifier
resources:
  - title: "Docker: reproducible builds"
    url: https://docs.docker.com/build/ci/github-actions/reproducible-builds/
    kind: docs
    note: "What it takes to make two builds of one commit produce the same bytes, and why they do not by default."
  - title: "crane: the command line"
    url: https://github.com/google/go-containerregistry/blob/main/cmd/crane/doc/crane.md
    kind: reference
    note: "`crane digest`, `crane manifest`, `crane config` and `crane ls`, all of which ask a registry a question without pulling anything."
  - title: "Google SRE: canarying and rollbacks"
    url: https://sre.google/workbook/canarying-releases/
    kind: docs
    note: "Rollback as a first-class operation rather than an emergency, written by people who have had to do it at three in the morning."
---

The pipelines in this module have each run once. One tag, one build, one promotion, one verification — and that is the easy case, because the hard questions about a release pipeline are all about the second time.

A tag event arrives twice because someone re-ran a failed job, or because a runner died after pushing and before recording, or because an operator replayed last week's release to test a change to the pipeline itself. What should happen? Not "a build", because the build would produce different bytes and the version would silently come to mean something new. Not "an error", because re-running a pipeline is a normal thing to do and a pipeline that panics when asked to repeat itself is a pipeline nobody will dare re-run.

And the other hard question: what do you do when a release passes everything the previous lesson taught — signed tag, matching checksums, correct digest, clean policy — and then does not work? Verification is a test of the artifact. The deployment is a test of the contract between the artifact and everything around it, and nothing but a deployment can run it.

This lesson is those two questions, in one lab: a publisher that can be replayed, and a deployment that can be undone.

## What the lab starts with

```console runnable
$ /bin/ls tools events state release
events:
tag-v1.0.0.json
tag-v1.1.0.json

release:
app-1.0.0.manifest
app-1.0.0.manifest.sig
app-1.0.0.sums

state:
deployed.txt
digest-1.0.0.txt
releases.txt

tools:
build.sh
deploy.sh
manifest.sh
publish.sh
rollback.sh
tag-event.sh

$ wc -l tools/*.sh
  20 tools/build.sh
  39 tools/deploy.sh
  26 tools/manifest.sh
  39 tools/publish.sh
  28 tools/rollback.sh
  18 tools/tag-event.sh
 170 total

$ cat state/releases.txt state/deployed.txt
1.0.0 sha256:568f901a8a1275a24a5d0c8cbbe8e3ee9f92ad85dd0d9280513bd37e9405286c 8f92f7c99705bc995abe6d2bcd880eb0c297bef7
1.0.0 sha256:568f901a8a1275a24a5d0c8cbbe8e3ee9f92ad85dd0d9280513bd37e9405286c healthy

$ curl -s http://127.0.0.1:8086/; curl -s http://127.0.0.1:8086/health
app 1.0.0 8f92f7c99705
ok

$ git tag -l; crane ls --insecure 127.0.0.1:5000/app
v1.0.0
v1.1.0
1.0.0
```

Six tools, a hundred and seventy lines of shell between them. `build.sh` makes a tarball and an image from one commit and writes down what it produced; `manifest.sh` writes the signed record of a published version; `publish.sh` is the one this lesson is about; `deploy.sh` runs what a manifest names and insists that it answers; `rollback.sh` puts an earlier release back; `tag-event.sh` writes the event file a tag push would have sent.

There are two ledgers and they are not the same ledger. `state/releases.txt` gets a line each time something is **built**: version, digest, commit. `state/deployed.txt` gets a line each time something is **deployed**, with the one extra fact that building can never tell you — whether it worked. Right now each has a single line, both about 1.0.0, and the front door on `127.0.0.1:8086` is serving it: `app 1.0.0 8f92f7c99705`, with `/health` answering `ok`.

Two tags exist, `v1.0.0` and `v1.1.0`. The registry has exactly one thing in it: `1.0.0`. So `v1.1.0` is a decision that has been made and not yet acted on, which is the state a tag push event is about to find.

## The publisher that asks before it builds

```console runnable
$ cat tools/publish.sh
#!/bin/sh
# publish.sh — publish a tagged version once, and never a second time
set -e
v=${1:?publish.sh needs a version}
mode=${2:-}
: "${REGISTRY:=127.0.0.1:5000}"

git rev-parse --verify --quiet "refs/tags/v$v^{commit}" > /dev/null || {
	echo "publish: there is no tag v$v; a version is published from a tag, not from a working tree" >&2
	exit 1
}

# the registry is the record of what exists, so ask it first
now=$(crane digest --insecure "$REGISTRY/app:$v" 2> /dev/null) || now=""
was=""
if [ -f "state/digest-$v.txt" ]; then was=$(cat "state/digest-$v.txt"); fi

if [ -n "$now" ] && [ "$now" = "$was" ]; then
	printf 'publish: %s is already published as %s; nothing to do\n' "$v" "$now"
	exit 0
fi

if [ -n "$now" ] && [ "$mode" = "--adopt" ]; then
	mkdir -p state
	printf '%s\n' "$now" > "state/digest-$v.txt"
	printf 'publish: adopted %s as the published image for %s\n' "$now" "$v"
	exit 0
fi

if [ -n "$now" ]; then
	echo "publish: the registry already serves $v as $now" >&2
	echo "publish: this checkout records ${was:-nothing} for $v" >&2
	echo "publish: a published version is never rebuilt; adopt what exists or release a new version" >&2
	exit 1
fi

sh tools/build.sh "$v" "v$v"
sh tools/manifest.sh "$v"
printf 'publish: %s published as %s\n' "$v" "$(cat "state/digest-$v.txt")"
```

Thirty-nine lines, and the first thing in it is a refusal.

A version is published **from a tag**. `git rev-parse --verify --quiet refs/tags/v$v^{commit}` resolves the tag to the commit it points at, and if there is no such tag the tool stops: *a version is published from a tag, not from a working tree*. That single check is what makes the rest of the pipeline trustworthy, because it means no run can publish whatever happens to be checked out at the time.

Then the important line, and the whole idea of the lesson is in it:

`now=$(crane digest --insecure "$REGISTRY/app:$v" 2> /dev/null) || now=""`

Before deciding what to do, ask the registry what already exists. `crane digest` fetches a tag's manifest digest without pulling the image — one request, no layers — and if the tag is not there it fails, which is why its complaint goes to `/dev/null` and the failure is turned into an empty string. The local record is read the same careful way: `if [ -f "state/digest-$v.txt" ]; then was=$(cat ...); fi`, because under `set -e` a bare `[ -f file ] && was=$(cat file)` would end the script the moment the file is missing — which is exactly the situation this tool exists to survive.

From the two answers, four outcomes:

- the registry serves this version and it matches the local record: **nothing to do**, exit 0;
- the registry serves it, the record disagrees, and `--adopt` was asked for: write the registry's digest into the record and stop;
- the registry serves it and the record disagrees: **refuse**, and say what both sides think;
- the registry has nothing for this version: build it, write the manifest, report the digest.

Only the last branch builds anything. Notice what the publisher never does: it never compares a fresh build against the published image to decide whether it is the same. The next section is why.

## The event is the input

```console runnable
$ cat events/tag-v1.1.0.json
{
  "ref": "refs/tags/v1.1.0",
  "ref_type": "tag",
  "head_commit": { "id": "93223af3b553bb2e64f4272a455a467bab7efc11" },
  "repository": { "name": "app", "full_name": "yard/app", "default_branch": "main" }
}

$ cat .github/workflows/publish.yml
name: publish
on:
  push:
    tags:
      - "v*"
jobs:
  publish:
    runs-on: self-hosted
    steps:
      - name: this job only publishes tags
        run: |
          echo "the event says $GITHUB_REF ($GITHUB_REF_TYPE)"
          [ "$GITHUB_REF_TYPE" = tag ] || {
            echo "publish: this run is not a tag event; GitHub would never have started it" >&2
            exit 1
          }
      - name: publish the version the tag names, unless it is published already
        run: |
          cd "$REPO"
          sh tools/publish.sh "${GITHUB_REF_NAME#v}"
      - name: and put it behind the front door
        run: |
          cd "$REPO"
          sh tools/deploy.sh "${GITHUB_REF_NAME#v}"

$ act push -l
time="2026-10-21T16:06:00Z" level=info msg="Using docker host 'unix:///var/run/docker.sock', and daemon socket 'unix:///var/run/docker.sock'"
Stage  Job ID   Job name  Workflow name  Workflow file  Events
0      publish  publish   publish        publish.yml    push  
```

An event file is the JSON GitHub would have posted to the runner, and `[[ci-fundamentals]]` has the full mechanism; what matters here are the fields this job reads. `ref` is `refs/tags/v1.1.0`, which becomes `GITHUB_REF`, and the last path component becomes `GITHUB_REF_NAME` — `v1.1.0`. `ref_type` becomes `GITHUB_REF_TYPE` — `tag`. `head_commit.id` is there because a real tag push event carries it, and because a job that wants to know what it is publishing should be able to read it from the event rather than from whatever the working tree is on.

The workflow turns that into a version with one substitution: `${GITHUB_REF_NAME#v}` strips a leading `v`, so `v1.1.0` becomes `1.1.0`. No argument, no input, no guess. The version is a property of the event.

Its first step is the one worth copying. Before anything else, the job checks `GITHUB_REF_TYPE` and stops unless it is `tag`. On GitHub that check is redundant: the `tags: ["v*"]` filter under `on: push` means a branch push never starts this workflow at all. Locally it is not redundant, and the `untagged` section below shows why.

`act push -l` lists what would run: one stage, one job called `publish`, from `publish.yml`, for the `push` event. The listing says nothing about tags, which is the first hint.

## The first publication

```console runnable
$ act push --eventpath events/tag-v1.1.0.json -P self-hosted=-self-hosted --env REPO="$PWD" > ../first.log 2>&1; echo "act exit status $?"
act exit status 0

$ grep -E "Run Main|  \| |Job succeeded|Job failed" ../first.log
[publish/publish] ⭐ Run Main this job only publishes tags
[publish/publish]   | the event says refs/tags/v1.1.0 (tag)
[publish/publish] ⭐ Run Main publish the version the tag names, unless it is published already
[publish/publish]   | built 1.1.0 from 93223af3b553 as sha256:5e598c2177fa4f19ef9a5a236aa1a070790f9293815ad60d606521fe9ce818d0
[publish/publish]   | recorded release/app-1.1.0.manifest, signed by day@yard.example
[publish/publish]   | publish: 1.1.0 published as sha256:5e598c2177fa4f19ef9a5a236aa1a070790f9293815ad60d606521fe9ce818d0
[publish/publish] ⭐ Run Main and put it behind the front door
[publish/publish]   | deployed 1.1.0: app 1.1.0 93223af3b553
[publish/publish] 🏁  Job succeeded

$ crane digest --insecure 127.0.0.1:5000/app:1.1.0; cat state/digest-1.1.0.txt
sha256:5e598c2177fa4f19ef9a5a236aa1a070790f9293815ad60d606521fe9ce818d0
sha256:5e598c2177fa4f19ef9a5a236aa1a070790f9293815ad60d606521fe9ce818d0
```

Three steps, each one line of output. The guard reports what it was given: `the event says refs/tags/v1.1.0 (tag)`. Then `publish.sh 1.1.0` finds no tag `1.1.0` in the registry and takes its last branch: `build.sh` archives the tag's commit, builds the image with the version and the short commit baked in, pushes it, and prints `built 1.1.0 from 93223af3b553 as sha256:5e598c2177fa…`. `manifest.sh` writes and signs the record. The publisher reports the digest it ended up with, and then `deploy.sh` starts that exact digest and the front door says `app 1.1.0 93223af3b553`.

`act` exits 0, and the two digests at the end agree: what the registry serves for the tag `1.1.0` is what `state/digest-1.1.0.txt` records. That agreement is the thing the next run is going to check.

## The second time the same event arrives

```console runnable
$ act push --eventpath events/tag-v1.1.0.json -P self-hosted=-self-hosted --env REPO="$PWD" > ../again.log 2>&1; echo "act exit status $?"
act exit status 0

$ grep -E "  \| |Job succeeded|Job failed" ../again.log
[publish/publish]   | the event says refs/tags/v1.1.0 (tag)
[publish/publish]   | publish: 1.1.0 is already published as sha256:5e598c2177fa4f19ef9a5a236aa1a070790f9293815ad60d606521fe9ce818d0; nothing to do
[publish/publish]   | deployed 1.1.0: app 1.1.0 93223af3b553
[publish/publish] 🏁  Job succeeded

$ crane digest --insecure 127.0.0.1:5000/app:1.1.0
sha256:5e598c2177fa4f19ef9a5a236aa1a070790f9293815ad60d606521fe9ce818d0

$ cat state/releases.txt; cat state/deployed.txt
1.0.0 sha256:568f901a8a1275a24a5d0c8cbbe8e3ee9f92ad85dd0d9280513bd37e9405286c 8f92f7c99705bc995abe6d2bcd880eb0c297bef7
1.1.0 sha256:5e598c2177fa4f19ef9a5a236aa1a070790f9293815ad60d606521fe9ce818d0 93223af3b553bb2e64f4272a455a467bab7efc11
1.0.0 sha256:568f901a8a1275a24a5d0c8cbbe8e3ee9f92ad85dd0d9280513bd37e9405286c healthy
1.1.0 sha256:5e598c2177fa4f19ef9a5a236aa1a070790f9293815ad60d606521fe9ce818d0 healthy
1.1.0 sha256:5e598c2177fa4f19ef9a5a236aa1a070790f9293815ad60d606521fe9ce818d0 healthy

$ curl -s http://127.0.0.1:8086/
app 1.1.0 93223af3b553
```

The same command, the same file, the same everything — and this time the middle line is `publish: 1.1.0 is already published as sha256:5e598c2177fa…; nothing to do`. No build. No push. No new manifest. The job succeeds, `act` exits 0, and the registry still serves the digest it served before.

Look closely at the two ledgers, because they tell different stories on purpose. `state/releases.txt` has one line for 1.1.0 and will never get another, because nothing built. `state/deployed.txt` has **two** 1.1.0 lines, one per run, because the second run really did deploy — it stopped the container and started another one from the same digest.

That is what idempotence means in a pipeline, and it is worth stating precisely: not that a repeated run does nothing, but that a repeated run leaves the same state behind. The published artifact is identical because it was never rebuilt. The deployment is identical because it is addressed by digest rather than by tag. What differs is the record of having done it, and a record of each attempt is a feature — it is how you find out that something has been re-run forty times in an hour.

## Why the publisher cannot just rebuild and compare

There is an obvious alternative to asking the registry. Build the version, look at what came out, and if it matches what is published, do nothing. It even sounds safer: it checks the *content* rather than trusting a tag. Here is that idea, tested twice on the same commit.

```console runnable
$ C=$(git rev-parse v1.1.0^{commit}); grep "^1.1.0 " state/releases.txt | cut -d" " -f3
93223af3b553bb2e64f4272a455a467bab7efc11

$ git archive --format=tar $C | docker build -q --build-arg VERSION=1.1.0 --build-arg REVISION=$(git rev-parse --short=12 $C) --provenance=false -t rebuild:cached - > /dev/null; docker tag rebuild:cached 127.0.0.1:5000/rebuild:cached; docker push -q 127.0.0.1:5000/rebuild:cached > /dev/null; crane digest --insecure 127.0.0.1:5000/rebuild:cached
sha256:5e598c2177fa4f19ef9a5a236aa1a070790f9293815ad60d606521fe9ce818d0

$ git archive --format=tar $C | docker build -q --no-cache --build-arg VERSION=1.1.0 --build-arg REVISION=$(git rev-parse --short=12 $C) --provenance=false -t rebuild:cold - > /dev/null; docker tag rebuild:cold 127.0.0.1:5000/rebuild:cold; docker push -q 127.0.0.1:5000/rebuild:cold > /dev/null; crane digest --insecure 127.0.0.1:5000/rebuild:cold
sha256:42caa182de06897b537a9144a26b0044962b17f4a4989a4132c560abb6aa55d1

$ cat state/digest-1.1.0.txt
sha256:5e598c2177fa4f19ef9a5a236aa1a070790f9293815ad60d606521fe9ce818d0

$ diff <(crane manifest --insecure 127.0.0.1:5000/app:1.1.0) <(crane manifest --insecure 127.0.0.1:5000/rebuild:cold)
6c6
<     "digest": "sha256:7a2147e9a94e767478a9e03ba371e5eeb6759eea5d4f76581cadd4ce8ba9d0c6",
---
>     "digest": "sha256:cb87078dd852a0b51324b453a1aafeedf2568807eb1189e4bac5191db43eb39c",
52c52
<       "digest": "sha256:3ce60df01bb6219cbf1bc6f96f741e94df9794fb4ebaf8602cb7b3d9374ee6c7",
---
>       "digest": "sha256:c68f90c1a06eebd0e7178ec593c9172245bcc6d4a01bd6f02512845db3330e9e",
57,58c57,58
<       "digest": "sha256:7903cdef6a9fde9838ef2418196932d34bd72d843594892e55b66366cadcd8c0",
<       "size": 310
---
>       "digest": "sha256:fcf1288fe521bdf75eaab4de6176b0ddf9ac30ccbdcb2decb764b983bde4365b",
>       "size": 313

$ crane config --insecure 127.0.0.1:5000/app:1.1.0 | jq -r .created; crane config --insecure 127.0.0.1:5000/rebuild:cold | jq -r .created
2026-10-21T16:00:00.955017041Z
2026-10-21T16:06:02.759795709Z
```

The first rebuild uses exactly the inputs the publisher used — the same commit, archived the same way, with the same build arguments — and it produces exactly the published digest, `sha256:5e598c2177fa…`. Byte for byte identical. So far the idea works.

The second rebuild adds `--no-cache` and nothing else. It produces `sha256:42caa182de06…`, and the `diff` of the two manifests says where they part company: the config digest differs, and so do two of the ten layers — the last one is 310 bytes in the published image and 313 in the rebuild. The two configs do not even claim to be the same age: one was created when that image was first built, the other a few minutes later, when I asked for it again.

Nothing was tampered with. A container image embeds times and metadata that come from the moment of the build, and a layer's bytes depend on the modification times of the files in it, so two builds of one commit agree only when the second one did not really happen — when the cache answered instead. That is a statement about a local, perishable thing. A different runner, a pruned cache, a new base image under the same tag, a week later: the bytes change while the source does not.

So "rebuild and compare" is not an identity test. It is a test of your build cache, with a build's worth of time and a build's worth of risk attached. Builds *can* be made reproducible — `SOURCE_DATE_EPOCH` and friends, in the resources — and projects that do that gain something real. But even there, a registry answers "does this exist?" with one request and no build, and the answer it gives is the one that matters: not *could I make these bytes again*, but *what are the bytes that other people have already been given*.

## When the local record is lost

A fresh runner has no `state/` directory. A pruned workspace has no `state/` directory. What happens when the registry remembers something the checkout does not?

```console runnable
$ rm state/digest-1.1.0.txt; sh tools/publish.sh 1.1.0; echo "publish exit status $?"
publish: the registry already serves 1.1.0 as sha256:5e598c2177fa4f19ef9a5a236aa1a070790f9293815ad60d606521fe9ce818d0
publish: this checkout records nothing for 1.1.0
publish: a published version is never rebuilt; adopt what exists or release a new version
publish exit status 1

$ crane digest --insecure 127.0.0.1:5000/app:1.1.0
sha256:5e598c2177fa4f19ef9a5a236aa1a070790f9293815ad60d606521fe9ce818d0

$ sh tools/publish.sh 1.1.0 --adopt; cat state/digest-1.1.0.txt
publish: adopted sha256:5e598c2177fa4f19ef9a5a236aa1a070790f9293815ad60d606521fe9ce818d0 as the published image for 1.1.0
sha256:5e598c2177fa4f19ef9a5a236aa1a070790f9293815ad60d606521fe9ce818d0

$ sh tools/publish.sh 1.1.0; echo "publish exit status $?"
publish: 1.1.0 is already published as sha256:5e598c2177fa4f19ef9a5a236aa1a070790f9293815ad60d606521fe9ce818d0; nothing to do
publish exit status 0
```

The record for 1.1.0 is deleted, and `publish.sh` refuses in three lines: what the registry serves, what this checkout records — `nothing` — and what it will not do about it. *A published version is never rebuilt; adopt what exists or release a new version.* Exit 1.

This is a deliberate choice, and the alternative is worth thinking through. The publisher could notice the missing record, build the version again, and push. The push would succeed. The registry would then serve a *different* digest under the tag `1.1.0` — the thing [[signing-and-releases]] exists to prevent, and the thing every signed manifest for 1.1.0 would now be wrong about. Everyone who had verified 1.1.0 would be holding a correct document about an image the registry no longer serves. One missing file in a workspace is not a good enough reason for that.

The recovery is one explicit argument. `publish.sh 1.1.0 --adopt` writes the registry's digest into the record and says so. The image is not touched; nothing is pushed; the only thing that changes is a local file that was supposed to hold that digest all along. Afterwards the publisher is a no-op again, exit 0, and the next replay of the event passes straight through.

Note what `--adopt` does not restore: the manifest, the tarball, the checksum file. Those are evidence, and recovering evidence is a different subject with its own lesson — this flag restores the publisher's own bookkeeping, nothing more.

## A run that should never have started

```console runnable
$ sh tools/publish.sh 1.4.0; echo "publish exit status $?"
publish: there is no tag v1.4.0; a version is published from a tag, not from a working tree
publish exit status 1

$ printf "%s\n" "{ \"ref\": \"refs/heads/main\" }" > events/branch-main.json; act push --eventpath events/branch-main.json -P self-hosted=-self-hosted --env REPO="$PWD" > ../branch.log 2>&1; echo "act exit status $?"
act exit status 1

$ grep -E "  \| |Failure|Job failed" ../branch.log
[publish/publish]   | the event says refs/heads/main (branch)
[publish/publish]   | publish: this run is not a tag event; GitHub would never have started it
[publish/publish]   ❌  Failure - Main this job only publishes tags [1.701458ms]
[publish/publish] 🏁  Job failed
```

Two refusals, from the two ends of the same idea.

`publish.sh 1.4.0` has no tag to publish from, and says so. Nothing in the working tree can make up for that.

Then the interesting one. The event file names a branch, not a tag, and the workflow is declared `on: push` with `tags: ["v*"]`. On GitHub this run would not exist. `act` started it anyway — the ref filter is read as part of the workflow file and not applied to the event — and the job's own first step caught it in 1.7 milliseconds: `publish: this run is not a tag event; GitHub would never have started it`, failure, `act` exits 1.

This is a fact about the tool, not a bug to work around, and it changes how a workflow should be written if you intend to run it locally. The `tags:` filter is still correct and still necessary — it is what stops the run on the hosted side — but locally it is documentation. Anything the job genuinely depends on belongs in the job: the version comes from the ref, so the job checks that the ref is the kind of ref it can read. A job that states its own preconditions is a job you can run anywhere, which is the whole bargain [[github-actions]] offers when you take a workflow off the hosted runner.

## A release that is perfect and does not work

Someone renames the health endpoint. `/health` becomes `/healthz`, which is a perfectly ordinary tidying-up — plenty of projects spell it that way — and the commit is small, obvious and correct.

```console runnable
$ git mv src/health.html src/healthz.html; sed -i -e "s|src/health\.html|src/healthz.html|" -e "s|/tmp/health\.html /usr/share/nginx/html/health|/tmp/healthz.html /usr/share/nginx/html/healthz|" -e "s|/tmp/health\.html$|/tmp/healthz.html|" Dockerfile; git diff --stat HEAD
 Dockerfile                        | 6 +++---
 src/{health.html => healthz.html} | 0
 2 files changed, 3 insertions(+), 3 deletions(-)

$ git commit -q -am "refactor: the health endpoint is /healthz now"; git tag -s v1.2.0 -m "app 1.2.0"; sh tools/tag-event.sh 1.2.0
wrote events/tag-v1.2.0.json for 73da13f06cfc

$ act push --eventpath events/tag-v1.2.0.json -P self-hosted=-self-hosted --env REPO="$PWD" > ../bad.log 2>&1; echo "act exit status $?"
act exit status 1

$ grep -E "  \| |Failure|Job failed" ../bad.log
[publish/publish]   | the event says refs/tags/v1.2.0 (tag)
[publish/publish]   | built 1.2.0 from 73da13f06cfc as sha256:9a050487569e6ae11876139ad2f9d8a545a20d035682e8310d0ad72e3a83f173
[publish/publish]   | recorded release/app-1.2.0.manifest, signed by day@yard.example
[publish/publish]   | publish: 1.2.0 published as sha256:9a050487569e6ae11876139ad2f9d8a545a20d035682e8310d0ad72e3a83f173
[publish/publish]   | deploy: 1.2.0 is running and /health does not answer; this is not fit to serve
[publish/publish]   | deploy: put the last healthy release back with tools/rollback.sh
[publish/publish]   ❌  Failure - Main and put it behind the front door [10.869526005s]
[publish/publish] 🏁  Job failed
```

Three lines of the Dockerfile and a rename in `src`, committed, tagged `v1.2.0` with a signature, and the event file written by `tag-event.sh` for commit `73da13f06cfc`. Then the event is replayed, and read the run carefully, because the two halves disagree.

The publish half works. `built 1.2.0 from 73da13f06cfc as sha256:9a050487569e…`, a signed manifest, `publish: 1.2.0 published as sha256:9a050487569e…`. The artifact exists and the registry serves it.

The deploy half does not. `deploy: 1.2.0 is running and /health does not answer; this is not fit to serve`, then the instruction, then a failed step that took 10.87 seconds — the fifty health polls, two tenths of a second apart, that the deployment waited before giving up. `act` exits 1.

## Nothing was forged

```console runnable
$ curl -s http://127.0.0.1:8086/; curl -s -o /dev/null -w "/health answers %{http_code}\n" http://127.0.0.1:8086/health; curl -s -o /dev/null -w "/healthz answers %{http_code}\n" http://127.0.0.1:8086/healthz
app 1.2.0 73da13f06cfc
/health answers 404
/healthz answers 200

$ tail -2 state/deployed.txt
1.1.0 sha256:5e598c2177fa4f19ef9a5a236aa1a070790f9293815ad60d606521fe9ce818d0 healthy
1.2.0 sha256:9a050487569e6ae11876139ad2f9d8a545a20d035682e8310d0ad72e3a83f173 unhealthy

$ crane digest --insecure 127.0.0.1:5000/app:1.2.0; cat release/app-1.2.0.manifest
sha256:9a050487569e6ae11876139ad2f9d8a545a20d035682e8310d0ad72e3a83f173
version 1.2.0
tag v1.2.0
commit 73da13f06cfcef5176397337eb14913c48c9c52b
image sha256:9a050487569e6ae11876139ad2f9d8a545a20d035682e8310d0ad72e3a83f173
sums 7ae89aa8fc9115c052e4db479c2a30e35495f1535c771c23345798e8d74a0ea3
signer day@yard.example

$ git verify-tag v1.2.0
Good "git" signature for day@yard.example with ED25519 key SHA256:E+Etnu4qaFmmlM18+vi8FHhNGxEQ+jlbRObejygr00c

$ ssh-keygen -Y verify -f ../keys/allowed_signers -I day@yard.example -n file -s release/app-1.2.0.manifest.sig < release/app-1.2.0.manifest
Good "file" signature for day@yard.example with ED25519 key SHA256:E+Etnu4qaFmmlM18+vi8FHhNGxEQ+jlbRObejygr00c
```

This is the part to sit with. The front page is **fine**: `app 1.2.0 73da13f06cfc`, exactly what it should say. `/healthz` answers 200, because the rename worked perfectly. `/health` answers 404, because the deployment asks for `/health`.

And every check from the previous lesson passes on this release. The registry serves the digest the manifest names. The manifest's signature verifies: `Good "file" signature for day@yard.example`. The tag's signature verifies: `Good "git" signature for day@yard.example`. The commit is the commit. Nothing is tampered with, nothing is missing, nobody did anything wrong. The deployment ledger has the only unkind word in the whole lab — `unhealthy` — and it is the only line in any of this that was produced by *running* the thing.

That is the division of labour between verification and deployment. Verification asks whether the artifact is what the release says it is, and it can answer completely, offline, from hashes and signatures. Deployment asks whether the artifact works where it has to work, and that question involves everything the artifact does not contain: the probe path, the load balancer's expectations, the port, the environment, the database schema, the other service's version. No amount of signing reaches any of that. The only test is to run it, which means the only safety is being able to stop.

## The rollback

```console runnable
$ cat tools/rollback.sh
#!/bin/sh
# rollback.sh — put a release back from its manifest, building nothing
set -e
: "${PORT:=8086}"
[ -f state/deployed.txt ] || {
	echo "rollback: nothing has been deployed here" >&2
	exit 1
}
cur=$(tail -n 1 state/deployed.txt | cut -d' ' -f1)
v=${1:-}
if [ -z "$v" ]; then
	v=$(awk '$3 == "healthy" && $1 != cur { last = $1 } END { print last }' cur="$cur" state/deployed.txt)
	[ -n "$v" ] || {
		echo "rollback: there is no earlier healthy deployment to go back to" >&2
		exit 1
	}
fi
[ "$v" != "$cur" ] || {
	echo "rollback: $v is what is deployed now" >&2
	exit 1
}
[ -f "release/app-$v.manifest" ] || {
	echo "rollback: there is no manifest for $v; there is nothing to go back to" >&2
	exit 1
}
printf 'rolling back %s to %s\n' "$cur" "$v"
sh tools/deploy.sh "$v"
printf 'rollback: %s is serving again, out of its manifest and the registry\n' "$v"
```

Twenty-eight lines, and it builds nothing. It reads.

`cur` is the version on the last line of the deployment ledger — what is in front right now, healthy or not. With no argument, `awk` walks the ledger and keeps the last version that was recorded `healthy` and is not `cur`; with an argument, you have named the version yourself. Either way the next line is the gate that makes the whole thing possible: `release/app-$v.manifest` has to exist, because the manifest is what a rollback is made of. Then it calls `deploy.sh`, which verifies that manifest's signature, confirms the registry still has the digest it names, starts it and health-checks it. The old release has to earn the front door again, exactly like a new one.

```console runnable
$ sh tools/rollback.sh; echo "rollback exit status $?"
rolling back 1.2.0 to 1.1.0
deployed 1.1.0: app 1.1.0 93223af3b553
rollback: 1.1.0 is serving again, out of its manifest and the registry
rollback exit status 0

$ curl -s http://127.0.0.1:8086/; curl -s http://127.0.0.1:8086/health
app 1.1.0 93223af3b553
ok

$ docker inspect --format "{{.Config.Image}}" app-serve; sed -n "s/^image //p" release/app-1.1.0.manifest
127.0.0.1:5000/app@sha256:5e598c2177fa4f19ef9a5a236aa1a070790f9293815ad60d606521fe9ce818d0
sha256:5e598c2177fa4f19ef9a5a236aa1a070790f9293815ad60d606521fe9ce818d0

$ cat state/releases.txt
1.0.0 sha256:568f901a8a1275a24a5d0c8cbbe8e3ee9f92ad85dd0d9280513bd37e9405286c 8f92f7c99705bc995abe6d2bcd880eb0c297bef7
1.1.0 sha256:5e598c2177fa4f19ef9a5a236aa1a070790f9293815ad60d606521fe9ce818d0 93223af3b553bb2e64f4272a455a467bab7efc11
1.2.0 sha256:9a050487569e6ae11876139ad2f9d8a545a20d035682e8310d0ad72e3a83f173 73da13f06cfcef5176397337eb14913c48c9c52b
```

`rolling back 1.2.0 to 1.1.0`, and eleven seconds of failure are undone by one container start. The front door says `app 1.1.0 93223af3b553` and `/health` says `ok`.

The two lines after that are the point of the exercise. What the container is running is `127.0.0.1:5000/app@sha256:5e598c2177fa…`, and what 1.1.0's manifest names is `sha256:5e598c2177fa…` — the same digest, taken from a signed file that was written when 1.1.0 was published, and resolved without a tag anywhere in the path. And `state/releases.txt` still has three lines, one per version built. **Nothing was built to recover.** That is what makes a rollback fast enough to be the first thing you reach for: the bytes you need have existed since the day they were published, and all that is required is to say which ones.

## The same bad release, again

```console runnable
$ act push --eventpath events/tag-v1.2.0.json -P self-hosted=-self-hosted --env REPO="$PWD" > ../bad2.log 2>&1; echo "act exit status $?"
act exit status 1

$ grep -E "publish:|deploy:|Job failed" ../bad2.log
[publish/publish]   | publish: 1.2.0 is already published as sha256:9a050487569e6ae11876139ad2f9d8a545a20d035682e8310d0ad72e3a83f173; nothing to do
[publish/publish]   | deploy: 1.2.0 is running and /health does not answer; this is not fit to serve
[publish/publish]   | deploy: put the last healthy release back with tools/rollback.sh
[publish/publish] 🏁  Job failed

$ sh tools/rollback.sh 1.1.0
rolling back 1.2.0 to 1.1.0
deployed 1.1.0: app 1.1.0 93223af3b553
rollback: 1.1.0 is serving again, out of its manifest and the registry

$ sh tools/rollback.sh 1.1.0; echo "rollback exit status $?"
rollback: 1.1.0 is what is deployed now
rollback exit status 1
```

Someone replays the 1.2.0 event — maybe to see whether the failure was a flake, maybe because the pipeline re-ran itself. The publisher says `already published … nothing to do`, as it should: 1.2.0 is a real release and the registry's copy of it is not in question. Then the deployment fails again, in exactly the same way, and `act` exits 1 again.

Idempotence does not make a bad release good. It makes it the same bad release, every time, which is the most useful property it could have: the failure is reproducible, the artifact under investigation is unchanged, and nothing is accumulating. A publisher that rebuilt on each replay would have given you three different images to debug and a tag that means something new every time you look.

The rollback, run again by name, puts 1.1.0 back; run a second time it refuses — `rollback: 1.1.0 is what is deployed now`, exit 1 — because there is nothing to do. One habit worth keeping from this: a bare `rollback.sh` steps back exactly one healthy deployment, so repeating it walks further and further into the past. When you know where you want to be, name it.

## What is left

```console runnable
$ git tag -l | tr "\n" " "; echo; crane ls --insecure 127.0.0.1:5000/app | sort | tr "\n" " "; echo
v1.0.0 v1.1.0 v1.2.0 
1.0.0 1.1.0 1.2.0 

$ cat state/deployed.txt
1.0.0 sha256:568f901a8a1275a24a5d0c8cbbe8e3ee9f92ad85dd0d9280513bd37e9405286c healthy
1.1.0 sha256:5e598c2177fa4f19ef9a5a236aa1a070790f9293815ad60d606521fe9ce818d0 healthy
1.1.0 sha256:5e598c2177fa4f19ef9a5a236aa1a070790f9293815ad60d606521fe9ce818d0 healthy
1.2.0 sha256:9a050487569e6ae11876139ad2f9d8a545a20d035682e8310d0ad72e3a83f173 unhealthy
1.1.0 sha256:5e598c2177fa4f19ef9a5a236aa1a070790f9293815ad60d606521fe9ce818d0 healthy
1.2.0 sha256:9a050487569e6ae11876139ad2f9d8a545a20d035682e8310d0ad72e3a83f173 unhealthy
1.1.0 sha256:5e598c2177fa4f19ef9a5a236aa1a070790f9293815ad60d606521fe9ce818d0 healthy

$ /bin/ls release
app-1.0.0.manifest
app-1.0.0.manifest.sig
app-1.0.0.sums
app-1.1.0.manifest
app-1.1.0.manifest.sig
app-1.1.0.sums
app-1.2.0.manifest
app-1.2.0.manifest.sig
app-1.2.0.sums

$ curl -s http://127.0.0.1:8086/; curl -s http://127.0.0.1:8086/health
app 1.1.0 93223af3b553
ok
```

Three tags, three published versions, nine files in `release/` — three per version — and a deployment ledger that is the only honest history of what actually ran here, including the thing that did not work. The front door is serving 1.1.0.

Note what a rollback did **not** do. `v1.2.0` is still a tag. `1.2.0` is still published, still signed, still verifiable, still in the registry. Nothing was deleted, nothing was re-pointed, and the `unhealthy` line is still in the ledger. A rollback is to a deployment what a revert is to history in [[undo-and-recovery]]: a new state that puts back what worked, recorded as having happened, rather than a pretence that the bad state never existed.

Which leaves the actual repair for whoever comes next, and it is not a rollback. Either the application keeps answering on `/health` — because that path is a contract, and other things depend on it — or the deployment learns to ask for `/healthz`; and then 1.2.1 is tagged, published once, and deployed. The rollback did not fix anything. It bought the time to fix it properly, with the site up.
```task
id: rep-the-publication-that-happens-once
title: The publication that happens once
goal: |
  `~/lab/delivery/repeating` holds the lab: a project in `work` whose tools publish a tagged version exactly once, deploy the digest a signed manifest names and put an earlier release back when a deployment fails; a registry on `127.0.0.1:5000`; event files in `work/events`; and `1.0.0` published and serving on `127.0.0.1:8086`, with `v1.1.0` tagged and not published yet.

  Publish `1.1.0` by replaying its tag event through the workflow, and then replay the very same event two more times. Write three files in the lab directory:

  - `first.txt`: everything the first run printed, both streams;
  - `again.txt`: everything the third run printed, both streams;
  - `digest.txt`: the digest the registry serves for `1.1.0`, on a line of its own.

  Nothing may be built after the first run, and the image the registry serves for `1.1.0` at the end must be the one that run produced.
hints:
  - 'The job runs on the machine, so the run needs `-P self-hosted=-self-hosted` and the repository path in `REPO`.'
  - 'The event is not a workflow file, so it goes to `act` as `--eventpath events/tag-v1.1.0.json`.'
  - '`crane digest --insecure 127.0.0.1:5000/app:1.1.0` asks the registry what a tag resolves to without pulling anything.'
  - '`state/releases.txt` gets one line per build, and `state/deployed.txt` one line per deployment.'
  - 'Replaying means the same event file, not a second tag.'
checks:
  - name: The first run published the version the event named
    run: 'cd /home/learner/lab/delivery/repeating && grep -c "publish: 1.1.0 published as sha256:[0-9a-f]\{64\}$" first.txt'
    expect: "1"
  - name: And deployed it behind the front door
    run: 'cd /home/learner/lab/delivery/repeating && grep -c "deployed 1.1.0: app 1.1.0 [0-9a-f]\{12\}$" first.txt'
    expect: "1"
  - name: The third run published nothing, because there was nothing to publish
    run: 'cd /home/learner/lab/delivery/repeating && grep -c "publish: 1.1.0 is already published as sha256:[0-9a-f]\{64\}; nothing to do$" again.txt'
    expect: "1"
  - name: And said nothing about building
    run: 'cd /home/learner/lab/delivery/repeating && grep -c "^.*built 1.1.0" again.txt'
    expect: "0"
  - name: Both of those runs succeeded
    run: 'cd /home/learner/lab/delivery/repeating && grep -c "Job succeeded" first.txt again.txt | cut -d: -f2 | sort -u'
    expect: "1"
  - name: The digest you saved is the one the registry serves
    run: 'cd /home/learner/lab/delivery/repeating && grep -qE "^sha256:[0-9a-f]{64}$" digest.txt && [ "$(cat digest.txt)" = "$(crane digest --insecure 127.0.0.1:5000/app:1.1.0)" ] && echo the-same'
    expect: "the-same"
  - name: And the one the signed manifest names
    run: 'cd /home/learner/lab/delivery/repeating/work && grep -qE "^sha256:[0-9a-f]{64}$" ../digest.txt && [ "$(cat ../digest.txt)" = "$(sed -n "s/^image //p" release/app-1.1.0.manifest)" ] && echo the-same'
    expect: "the-same"
  - name: 1.1.0 was built exactly once, however many times the event arrived
    run: 'cd /home/learner/lab/delivery/repeating/work && grep -c "^1.1.0 " state/releases.txt'
    expect: "1"
  - name: While every run deployed, and the ledger says so
    run: 'cd /home/learner/lab/delivery/repeating/work && n=$(grep -c "^1.1.0 sha256:[0-9a-f]\{64\} healthy$" state/deployed.txt) && [ "$n" -ge 3 ] && echo every-run'
    expect: "every-run"
  - name: And what is running is the digest the manifest names
    run: 'cd /home/learner/lab/delivery/repeating/work && d=$(sed -n "s/^image //p" release/app-1.1.0.manifest) && curl -s http://127.0.0.1:8086/ | grep -q "^app 1.1.0 " && docker inspect --format "{{.Config.Image}}" app-serve | grep -c "@$d$"'
    expect: "1"
setup: |
  REPLAY_DIR=/home/learner/lab/delivery/repeating
  @include shared/replay-start.sh
solution: |
  D=/home/learner/lab/delivery/repeating
  cd $D/work
  act push --eventpath events/tag-v1.1.0.json -P self-hosted=-self-hosted --env REPO="$PWD" > $D/first.txt 2>&1
  act push --eventpath events/tag-v1.1.0.json -P self-hosted=-self-hosted --env REPO="$PWD" > /dev/null 2>&1
  act push --eventpath events/tag-v1.1.0.json -P self-hosted=-self-hosted --env REPO="$PWD" > $D/again.txt 2>&1
  crane digest --insecure 127.0.0.1:5000/app:1.1.0 > $D/digest.txt
```
```task
id: rep-the-record-that-was-lost
title: The record that was lost
goal: |
  `~/lab/delivery/adopting` holds the same lab, with `1.1.0` published and serving on `127.0.0.1:8086` — except that `work/state/digest-1.1.0.txt`, the file recording which image `1.1.0` was published as, is gone. A fresh runner, a pruned workspace, the same thing.

  Find out what the publisher does about that, and then put the record back **without replacing the published image**. Write two files in the lab directory:

  - `refused.txt`: everything the publisher said when the record was missing, both streams;
  - `quiet.txt`: what the publisher says once the record is back, both streams.

  When you are done, `1.1.0` must still be the image it was published as, and nothing may have been built.
hints:
  - '`publish.sh` takes a version and, when you need it, one more argument.'
  - 'The registry is the record of what exists; `crane digest --insecure 127.0.0.1:5000/app:1.1.0` reads it.'
  - 'The refusal goes to the error stream, so redirect both when you save it — and it is only available before you fix anything.'
  - '`state/releases.txt` gets a line per build: it must not grow.'
  - 'The manifest in `release/` already names the digest that was published.'
checks:
  - name: The publisher refused, and said what both sides thought
    run: 'cd /home/learner/lab/delivery/adopting && grep -c -e "^publish: the registry already serves 1.1.0 as sha256:[0-9a-f]\{64\}$" -e "^publish: this checkout records nothing for 1.1.0$" -e "^publish: a published version is never rebuilt" refused.txt'
    expect: "3"
  - name: The record is back
    run: 'cd /home/learner/lab/delivery/adopting/work && grep -cE "^sha256:[0-9a-f]{64}$" state/digest-1.1.0.txt'
    expect: "1"
  - name: And it is what the registry serves
    run: 'cd /home/learner/lab/delivery/adopting/work && [ "$(cat state/digest-1.1.0.txt)" = "$(crane digest --insecure 127.0.0.1:5000/app:1.1.0)" ] && echo the-same'
    expect: "the-same"
  - name: Which is still the image the signed manifest names
    run: 'cd /home/learner/lab/delivery/adopting/work && grep -qE "^sha256:[0-9a-f]{64}$" state/digest-1.1.0.txt && [ "$(sed -n "s/^image //p" release/app-1.1.0.manifest)" = "$(crane digest --insecure 127.0.0.1:5000/app:1.1.0)" ] && echo untouched'
    expect: "untouched"
  - name: Nothing was built to recover it
    run: 'cd /home/learner/lab/delivery/adopting/work && grep -q "nothing to do$" ../quiet.txt && grep -c "^1.1.0 " state/releases.txt'
    expect: "1"
  - name: The publisher is a no-op again
    run: 'cd /home/learner/lab/delivery/adopting && grep -c "publish: 1.1.0 is already published as sha256:[0-9a-f]\{64\}; nothing to do$" quiet.txt'
    expect: "1"
  - name: And it exits without complaining
    run: 'cd /home/learner/lab/delivery/adopting/work && sh tools/publish.sh 1.1.0 > /dev/null 2>&1 && echo quiet'
    expect: "quiet"
  - name: The front door never stopped serving 1.1.0 from that digest
    run: 'cd /home/learner/lab/delivery/adopting/work && d=$(cat state/digest-1.1.0.txt) && curl -s http://127.0.0.1:8086/ | grep -q "^app 1.1.0 " && docker inspect --format "{{.Config.Image}}" app-serve | grep -c "@$d$"'
    expect: "1"
setup: |
  REPLAY_DIR=/home/learner/lab/delivery/adopting
  @include shared/replay-start.sh
  cd /home/learner/lab/delivery/adopting/work
  sh tools/publish.sh 1.1.0 > /dev/null
  sh tools/deploy.sh 1.1.0 > /dev/null
  rm state/digest-1.1.0.txt
solution: |
  D=/home/learner/lab/delivery/adopting
  cd $D/work
  sh tools/publish.sh 1.1.0 > $D/refused.txt 2>&1
  sh tools/publish.sh 1.1.0 --adopt > /dev/null
  sh tools/publish.sh 1.1.0 > $D/quiet.txt 2>&1
```
```task
id: rep-the-release-that-broke-the-front-door
title: The release that broke the front door
goal: |
  `~/lab/delivery/breaking` holds the same lab, with `1.1.0` published and serving on `127.0.0.1:8086`.

  Rename the application's health endpoint from `/health` to `/healthz` — the file in `src` and the two places in the `Dockerfile` that copy it — commit that, tag it as a signed `v1.2.0`, write the event a push of that tag would have sent, and replay it through the workflow. Write two files in the lab directory:

  - `run.txt`: everything the run printed, both streams;
  - `codes.txt`: two lines, the status code the front door answers with for `/health` and then the one for `/healthz`.

  `1.2.0` is a real release and must end up published, signed and in the registry — the only thing wrong with it is that it does not pass the deployment's health check.
hints:
  - '`git mv` moves the file and stages the rename in one step.'
  - 'The `Dockerfile` names the file twice after the `COPY` line: once where it is copied into place, once where it is removed.'
  - '`sh tools/tag-event.sh 1.2.0` writes the event file, and refuses if the tag is not there yet.'
  - 'The run fails, so save it with both streams redirected and do not let the failure stop you.'
  - '`curl -s -o /dev/null -w "%{http_code}\n" http://127.0.0.1:8086/health` prints a status code and nothing else.'
checks:
  - name: The tag is signed by the project's key
    run: 'cd /home/learner/lab/delivery/breaking/work && git verify-tag v1.2.0 2>&1 | grep -c "^Good \"git\" signature for day@yard.example"'
    expect: "1"
  - name: And the commit it points at is the one that renamed the endpoint
    run: 'cd /home/learner/lab/delivery/breaking/work && git ls-tree -r --name-only v1.2.0 | grep -c -e "^src/healthz.html$" -e "^src/health.html$"'
    expect: "1"
  - name: The event names that tag
    run: 'cd /home/learner/lab/delivery/breaking/work && grep -c "\"refs/tags/v1.2.0\"" events/tag-v1.2.0.json'
    expect: "1"
  - name: The run published the version
    run: 'cd /home/learner/lab/delivery/breaking && grep -c "publish: 1.2.0 published as sha256:[0-9a-f]\{64\}$" run.txt'
    expect: "1"
  - name: And then refused to call it deployed
    run: 'cd /home/learner/lab/delivery/breaking && grep -c -e "deploy: 1.2.0 is running and /health does not answer" -e "Job failed" run.txt'
    expect: "2"
  - name: The deployment ledger records the attempt, and that it did not work
    run: 'cd /home/learner/lab/delivery/breaking/work && tail -n 1 state/deployed.txt | grep -c "^1.2.0 sha256:[0-9a-f]\{64\} unhealthy$"'
    expect: "1"
  - name: The release itself is genuine — the manifest is signed by the project
    run: 'cd /home/learner/lab/delivery/breaking/work && ssh-keygen -Y verify -f ../keys/allowed_signers -I day@yard.example -n file -s release/app-1.2.0.manifest.sig < release/app-1.2.0.manifest 2>&1 | grep -c "^Good \"file\" signature for day@yard.example"'
    expect: "1"
  - name: And the registry serves exactly the digest it names
    run: 'cd /home/learner/lab/delivery/breaking/work && d=$(sed -n "s/^image //p" release/app-1.2.0.manifest) && echo "$d" | grep -qE "^sha256:[0-9a-f]{64}$" && [ "$d" = "$(crane digest --insecure 127.0.0.1:5000/app:1.2.0)" ] && echo published'
    expect: "published"
  - name: The front page works and the health path does not
    run: 'cd /home/learner/lab/delivery/breaking && grep -c -e "^404$" -e "^200$" codes.txt'
    expect: "2"
  - name: Which is the order they were asked in
    run: 'cd /home/learner/lab/delivery/breaking && head -n 1 codes.txt'
    expect: "404"
setup: |
  REPLAY_DIR=/home/learner/lab/delivery/breaking
  @include shared/replay-start.sh
  cd /home/learner/lab/delivery/breaking/work
  sh tools/publish.sh 1.1.0 > /dev/null
  sh tools/deploy.sh 1.1.0 > /dev/null
solution: |
  D=/home/learner/lab/delivery/breaking
  cd $D/work
  git mv src/health.html src/healthz.html
  sed -i -e 's|src/health\.html|src/healthz.html|' -e 's|/tmp/health\.html /usr/share/nginx/html/health|/tmp/healthz.html /usr/share/nginx/html/healthz|' -e 's|/tmp/health\.html$|/tmp/healthz.html|' Dockerfile
  git commit -q -am "refactor: the health endpoint is /healthz now"
  git tag -s v1.2.0 -m "app 1.2.0"
  sh tools/tag-event.sh 1.2.0
  act push --eventpath events/tag-v1.2.0.json -P self-hosted=-self-hosted --env REPO="$PWD" > $D/run.txt 2>&1 || true
  curl -s -o /dev/null -w "%{http_code}\n" http://127.0.0.1:8086/health > $D/codes.txt
  curl -s -o /dev/null -w "%{http_code}\n" http://127.0.0.1:8086/healthz >> $D/codes.txt
```
```task
id: rep-the-rollback-that-needed-no-rebuild
title: The rollback that needed no rebuild
goal: |
  `~/lab/delivery/restoring` holds the lab in the state the last task left behind: `1.0.0`, `1.1.0` and `1.2.0` are all published, `1.2.0` renamed the health endpoint, and `1.2.0` is what is running — so the front door answers on `/` and the health path answers 404. The deployment failed and nobody has done anything about it yet.

  Put the last release that worked back in front, building nothing. Write three files in the lab directory:

  - `rollback.txt`: everything the rollback printed;
  - `front.txt`: two lines, what the front door answers at `/` and then at `/health`;
  - `serving.txt`: the digest the running container was started from, on a line of its own.

  Leave the history alone: `v1.2.0` stays a tag, `1.2.0` stays published, and the failed deployment stays in the ledger.
hints:
  - '`tools/rollback.sh` with no argument goes back one healthy deployment; with a version it goes to that one.'
  - 'A rollback reads `release/app-<version>.manifest` — that file is what it is made of.'
  - '`docker inspect --format "{{.Config.Image}}" app-serve` prints what the running container was started from.'
  - 'The digest alone is the part after the `@`, which `cut -d@ -f2` keeps.'
  - '`state/releases.txt` has one line per build: if it grows, something was rebuilt.'
checks:
  - name: The rollback named what it was replacing and what it went back to
    run: 'cd /home/learner/lab/delivery/restoring && grep -c "^rolling back 1.2.0 to 1.1.0$" rollback.txt'
    expect: "1"
  - name: And where it got 1.1.0 from
    run: 'cd /home/learner/lab/delivery/restoring && grep -c "^rollback: 1.1.0 is serving again, out of its manifest and the registry$" rollback.txt'
    expect: "1"
  - name: What is serving is the digest 1.1.0's own manifest names
    run: 'cd /home/learner/lab/delivery/restoring/work && grep -qE "^sha256:[0-9a-f]{64}$" ../serving.txt && [ "$(cat ../serving.txt)" = "$(sed -n "s/^image //p" release/app-1.1.0.manifest)" ] && echo the-same'
    expect: "the-same"
  - name: And it is what the container was actually started from
    run: 'cd /home/learner/lab/delivery/restoring && [ "$(cat serving.txt)" = "$(docker inspect --format "{{.Config.Image}}" app-serve | cut -d@ -f2)" ] && echo running'
    expect: "running"
  - name: The front door is 1.1.0 again, and healthy
    run: 'cd /home/learner/lab/delivery/restoring && grep -c -e "^app 1.1.0 [0-9a-f]\{12\}$" -e "^ok$" front.txt'
    expect: "2"
  - name: Nothing was built to recover
    run: 'cd /home/learner/lab/delivery/restoring/work && curl -s http://127.0.0.1:8086/ | grep -q "^app 1.1.0 " && grep -c "^1\.[0-9]\.0 sha256:[0-9a-f]\{64\} [0-9a-f]\{40\}$" state/releases.txt'
    expect: "3"
  - name: 1.2.0 is still published, and still the digest its manifest names
    run: 'cd /home/learner/lab/delivery/restoring/work && curl -s http://127.0.0.1:8086/ | grep -q "^app 1.1.0 " && [ "$(sed -n "s/^image //p" release/app-1.2.0.manifest)" = "$(crane digest --insecure 127.0.0.1:5000/app:1.2.0)" ] && echo published'
    expect: "published"
  - name: Its tag is still there and still signed
    run: 'cd /home/learner/lab/delivery/restoring/work && curl -s http://127.0.0.1:8086/ | grep -q "^app 1.1.0 " && git verify-tag v1.2.0 2>&1 | grep -c "^Good \"git\" signature for day@yard.example"'
    expect: "1"
  - name: The deployment that did not work is still in the ledger
    run: 'cd /home/learner/lab/delivery/restoring/work && curl -s http://127.0.0.1:8086/ | grep -q "^app 1.1.0 " && grep -c "^1.2.0 sha256:[0-9a-f]\{64\} unhealthy$" state/deployed.txt'
    expect: "1"
  - name: And the ledger ends with the deployment that did
    run: 'cd /home/learner/lab/delivery/restoring/work && tail -n 1 state/deployed.txt | grep -c "^1.1.0 sha256:[0-9a-f]\{64\} healthy$"'
    expect: "1"
setup: |
  REPLAY_DIR=/home/learner/lab/delivery/restoring
  @include shared/replay-start.sh
  cd /home/learner/lab/delivery/restoring/work
  sh tools/publish.sh 1.1.0 > /dev/null
  sh tools/deploy.sh 1.1.0 > /dev/null
  git mv src/health.html src/healthz.html
  sed -i -e 's|src/health\.html|src/healthz.html|' -e 's|/tmp/health\.html /usr/share/nginx/html/health|/tmp/healthz.html /usr/share/nginx/html/healthz|' -e 's|/tmp/health\.html$|/tmp/healthz.html|' Dockerfile
  git commit -q -am "refactor: the health endpoint is /healthz now"
  git tag -s v1.2.0 -m "app 1.2.0" > /dev/null 2>&1
  sh tools/tag-event.sh 1.2.0 > /dev/null
  sh tools/publish.sh 1.2.0 > /dev/null
  sh tools/deploy.sh 1.2.0 > /dev/null 2>&1 || true
solution: |
  D=/home/learner/lab/delivery/restoring
  cd $D/work
  sh tools/rollback.sh > $D/rollback.txt 2>&1
  curl -s http://127.0.0.1:8086/ > $D/front.txt
  curl -s http://127.0.0.1:8086/health >> $D/front.txt
  docker inspect --format "{{.Config.Image}}" app-serve | cut -d@ -f2 > $D/serving.txt
```
```quiz
id: rep-why-ask-the-registry
question: "The publisher decides whether a version exists by asking the registry with `crane digest`, never by building the version and comparing. Two rebuilds of the same commit were shown: the cached one reproduced the published digest exactly, and the `--no-cache` one produced different bytes in the config and two layers. What does that pair of results establish?"
options:
  - id: a
    text: "That a rebuild answers a question about the local build cache rather than about the release, so it cannot be an identity test — while one request to the registry answers the only question that matters, which is what other people have already been given"
    correct: true
  - id: b
    text: "That `--no-cache` corrupts a build, so a pipeline should never use it and a cached rebuild is a sound way to check whether a version is already published"
  - id: c
    text: "That image digests are random, so no comparison between builds can mean anything and only tags can identify a release"
  - id: d
    text: "That the two builds used different source, since identical input to a deterministic tool cannot produce different output"
explanation: |
  The cached rebuild agreeing to the byte is the trap: it makes "rebuild and compare" look sound, and it is the result you will get on the machine where you try it, minutes after the original build. The uncached one shows what you were actually relying on. An image embeds the moment it was made and layers embed file modification times, so two builds agree only when the second one did not really happen — when the cache answered for it. A cache is local and perishable: a different runner, a prune, a week later, and the same commit yields different bytes. Meanwhile the registry needs one request, no build, and answers the question you care about — not *could I produce these bytes again* but *what are the bytes already published under this version*. Answer **b** reads the demonstration backwards; `--no-cache` did not corrupt anything, it removed the thing that was hiding the nondeterminism. Answer **c** overshoots: digests are not random, they are exact functions of content, which is precisely why a changed timestamp changes them. Answer **d** states a reasonable principle about deterministic tools and then mistakes a build for one; builds are reproducible only when they are deliberately made so, with `SOURCE_DATE_EPOCH` and friends, which this one is not.
```
```quiz
id: rep-what-adopt-does
question: "With `state/digest-1.1.0.txt` deleted, `publish.sh 1.1.0` refused in three lines and exited 1 rather than building the version again, and the fix was the explicit `publish.sh 1.1.0 --adopt`. Why refuse, and what does adopting actually restore?"
options:
  - id: a
    text: "Because rebuilding would push different bytes under a version that has already been published and verified, making every signed manifest for it wrong about the registry; `--adopt` copies the registry's digest into the local record and touches nothing else"
    correct: true
  - id: b
    text: "Because the tool cannot build without the record, since the record is where the build arguments are kept; `--adopt` reconstructs those arguments so the build can proceed"
  - id: c
    text: "Because a missing state file means the workspace is corrupt and no further work should be trusted; `--adopt` marks the workspace as repaired after a human has checked it"
  - id: d
    text: "Because pushing to an existing tag is rejected by the registry; `--adopt` is how the publisher avoids an error it cannot handle"
explanation: |
  The refusal protects everyone downstream. A rebuild would succeed and the push would succeed, and the registry would then serve a *different* image under `1.1.0` — so every signed manifest for that version, every checksum anybody verified, every record of what was tested, would be a correct document about bytes the registry no longer serves. One missing local file is not a good enough reason for that, and the tool says so rather than guessing. Adoption is the small, explicit alternative: the registry is the record of what exists, so copy its digest into the file that was supposed to hold it. No build, no push, no change to the image. And no change to the evidence either — the manifest, the tarball and the checksum file are a separate matter, which is why the flag's message mentions only the digest. Answer **b** invents a dependency: the build arguments come from the version and the tag, and the record holds one digest. Answer **d** is wrong about registries, which happily accept a new push to an existing tag — that is exactly why the publisher has to refuse, since nothing else will.
```
```quiz
id: rep-why-the-job-checks-its-own-trigger
question: "The workflow is declared `on: push` with a `tags:` filter of `v*`, and yet an event file naming `refs/heads/main` started the job locally — where the job's own first step stopped it in under two milliseconds. What is the right conclusion about that filter and that step?"
options:
  - id: a
    text: "The filter is what decides whether a hosted run happens at all and still belongs there, but `act` does not apply it, so anything the job truly depends on — here, that the ref is a tag it can read a version out of — has to be checked by the job"
    correct: true
  - id: b
    text: "The filter is broken by `act` and should be deleted from workflows that are run locally, since a filter that is not applied is misleading"
  - id: c
    text: "The guard step is redundant defensive programming: the branch event was a mistake of the operator's and the fix is to pass the right event file"
  - id: d
    text: "`act` applied the filter correctly and the job ran because `refs/heads/main` matches the glob `v*` once the `refs/heads/` prefix is stripped"
explanation: |
  Two true things that do not contradict each other. On GitHub the ref filter is a gate in front of the whole run: a branch push never starts this workflow, and deleting the filter would mean every push to every branch tries to publish. Locally, `act` reads the workflow and runs the job whichever ref the event names — so the filter is documentation and the gate is gone. Hence the step. The job derives its version from the ref with `${GITHUB_REF_NAME#v}`, which means a ref that is not a tag makes the version meaningless; a job that states that precondition itself keeps working wherever it is run, which is the whole bargain of taking a workflow off the hosted runner. Answer **b** throws away the hosted gate to tidy up the local story. Answer **c** mistakes the lesson for an accident: operators pass the wrong file, re-runs arrive with stale payloads, and a replay of an old event is a normal thing to do. Answer **d** is simply not what happened — `main` does not match `v*`, and the output shows `ref_type` as `branch` with the job running regardless.
```
```quiz
id: rep-what-a-rollback-undoes
question: "After `1.2.0` failed its health check, `rollback.sh` put `1.1.0` back from `release/app-1.1.0.manifest` and the front door recovered. At the end `v1.2.0` was still a tag, `1.2.0` was still published and verifiable, and `state/deployed.txt` still carried its `unhealthy` line. Is anything about that state wrong, and what made the rollback cheap?"
options:
  - id: a
    text: "Nothing is wrong: a rollback replaces what is running, not what was published, and the bad release stays on the record as something that happened — and it was cheap because the digest it needed was in a signed file and in the registry already, so nothing had to be built"
    correct: true
  - id: b
    text: "The rollback was incomplete: `1.2.0` should have been deleted from the registry and `v1.2.0` removed, since leaving a known-bad release published invites someone to deploy it again"
  - id: c
    text: "The `unhealthy` line should have been removed once the rollback succeeded, so the ledger reflects the current state of the system rather than a history of attempts"
  - id: d
    text: "The rollback should have rebuilt `1.1.0` from its tag rather than reusing the published image, since reusing an old image risks deploying something that no longer matches the source"
explanation: |
  A rollback is to a deployment what a revert is to history: a new state that restores what worked, recorded as having happened. The published artifact is not the problem and cannot be unpublished without breaking everyone who already has it; the tag is a fact about the source; and the `unhealthy` line is the single most valuable line in the lab, because it is the only one produced by actually running the thing. Cheapness follows from where the information lives: the manifest names a digest, the registry still has those bytes, and the rollback is one container start — no build, no cache, no network beyond the registry, which is what makes it the first thing to reach for rather than the last. Answer **b** proposes deleting a release to keep people from deploying it; the way to stop a bad version being deployed is a gate, not an erasure, and erasure breaks every verifier that already recorded it. Answer **c** turns a ledger into a status display and throws away the history that explains the current state. Answer **d** gets the risk exactly backwards: rebuilding is what would introduce bytes nobody has verified, and the manifest exists so that the thing you put back is provably the thing that worked.
```
