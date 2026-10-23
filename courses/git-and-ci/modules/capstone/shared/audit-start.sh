#!/bin/sh
# audit-start.sh — the whole project, finished: every lesson of the capstone has happened, the
# origin was lost and restored, and one last change has been proposed, read with its evidence,
# merged with the maintainer's signature on the merge, released as v0.1.2 and promoted. Nothing
# here is broken. It is a project to audit: a running deployment, a signed release that claims it,
# a review that approved it and a policy log that has been keeping score the whole time.
# AUDIT_DIR is the learner's working folder: origin.git, the bare policed repository, with its
# hooks, its public release keyring and its policy log; day, the maintainer's clone, which holds
# the signing key; ash, the contributor's clone; keyring, a throwaway GnuPG home holding the
# maintainer's key and a second key the project has never authorized; and backups, the bundle and
# tar of the previous lesson. The registry is a container of the course's own on 127.0.0.1:5001,
# and it serves v0.1.0, v0.1.1 and v0.1.2 along with the environment tags.
set -eu
: "${AUDIT_DIR:=/home/learner/lab/capstone/auditing}"
ORIGIN_DIR=$AUDIT_DIR

rm -rf "$ORIGIN_DIR"
mkdir -p "$ORIGIN_DIR"
cd "$ORIGIN_DIR"
old=$(docker image ls --filter "reference=app:*" -q)
if [ -n "$old" ]; then
	docker image rm -f $old > /dev/null 2>&1 || true
fi

# ---------------------------------------------------------------- the bare origin
git init -q --bare -b main origin.git
rm -f origin.git/hooks/*.sample

# ---------------------------------------------------------------- the project, seeded before the policy
git init -q -b main seed
cd seed
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example
git config set --local commit.gpgsign false
mkdir -p src tools docs proposals

cat > src/index.html.in <<'HTML'
app @VERSION@ @REVISION@
HTML

cat > Dockerfile <<'DOCKER'
FROM nginx:alpine
ARG VERSION=0.0.0
ARG REVISION=unknown
COPY src/index.html.in /tmp/
RUN sed -e "s/@VERSION@/$VERSION/" -e "s/@REVISION@/$REVISION/" /tmp/index.html.in \
	> /usr/share/nginx/html/index.html \
	&& rm /tmp/index.html.in
DOCKER

cat > docs/CONTRIBUTING.md <<'MD'
# Contributing

Eight rules, enforced by the origin's `pre-receive` hook rather than by trust:

1. Work lives under `contrib/<your name>/<topic>`, and `<your name>` is the local part of the
   email on the branch tip. Nothing else under `refs/heads` is accepted.
2. Every contribution branch carries its proposal: `proposals/<name>-<topic>.json`, valid JSON,
   with `id`, `title`, `author`, `base` and `branch` filled in, naming the branch it is pushed to
   and a base of `main`.
3. `main` moves forward only, is never deleted, and advances only by merging a branch this origin
   has already accepted.
4. A rejected push changes nothing. The whole push is accepted or none of it is.

5. A contribution is read with its pipeline evidence, and the evidence travels with the commit.
   `tools/publish.sh <commit>` attaches a run's four conclusions to it as a note on
   `refs/notes/pipeline`, and the origin refuses to move `main` onto a merge whose contribution
   does not carry a green run of its own — for the exact commit merged, not for the branch.
6. `main` takes work somebody other than its author has read. `tools/review.sh <commit> approved`
   records that reading as a note on `refs/notes/reviews`, and the origin reads it from there.

7. A release is a signed annotated tag named `v<version>`, and the origin asks five things of one
   before it keeps it: the signature verifies against a key the origin itself holds, the key is on
   the origin's list of keys this project releases with, the commit is on `main`, that commit
   carries a green pipeline run, and `VERSION` on the tree it names is the version in the tag.
8. A release tag is written once. The origin refuses to move one and refuses to delete one, because
   a release names something that was built and deployed, and a name that moves is not evidence.

The three kinds of note are refs, so they are pushed by name: `git push origin refs/notes/pipeline`.
This origin accepts those three refs and release tags, and nothing else outside the contribution
namespace, and it never lets a note move backwards. The keys it verifies tags against live in
`origin.git/release-keys`, and the fingerprints it will accept a release from are one per line in
`origin.git/release-keys/authorized`.

`tools/propose.sh <topic> "<title>"` starts a contribution that satisfies rules 1 and 2.
`tools/proposals.sh` reads every contribution offered to the origin.
`tools/event.sh` writes the event a pipeline run is about, and `.github/workflows/ci.yml` is the
pipeline itself.
`tools/require.sh <commit>` is the gate over one machine's own records of a run.
`tools/evidence.sh <commit>` is the same gate over what the commit carries, which is the question
a reviewer in another clone can actually ask. `tools/reviews.sh <commit>` prints both notes.
`tools/release-event.sh <tag>` writes the tag event a release run is about, and
`.github/workflows/release.yml` is the release: it checks what the tag names with
`tools/releasable.sh`, builds and pushes the image with `tools/publish-image.sh`, records what it
published with `tools/release-note.sh` on `refs/notes/releases`, and points staging at it.
`tools/released.sh <tag>` prints what a release published, `tools/promote.sh <environment> <tag>`
points an environment at that release's digest, and `tools/deployed.sh <environment>` says which
release an environment is serving.
MD

cat > tools/propose.sh <<'SH'
#!/bin/sh
# propose.sh — start a contribution in the shape this project accepts
set -e
topic=${1:?propose.sh needs a topic}
title=${2:?propose.sh needs a title}
who=$(git config get user.email)
name=${who%@*}
b="contrib/$name/$topic"
if ! git switch -q "$b" 2> /dev/null; then
	git switch -q -c "$b"
fi
mkdir -p proposals
f="proposals/$name-$(echo "$topic" | tr / -).json"
cat > "$f" <<JSON
{
  "id": "p-$name-$topic",
  "title": "$title",
  "author": "$who",
  "base": "main",
  "branch": "$b",
  "risk": "low"
}
JSON
printf 'wrote %s on %s\n' "$f" "$b"
SH

cat > tools/proposals.sh <<'SH'
#!/bin/sh
# proposals.sh — every contribution offered to the origin, read without checking any of them out
set -e
git fetch -q --prune origin
git for-each-ref --format='%(refname)' refs/remotes/origin/contrib | while read -r r; do
	b=${r#refs/remotes/origin/}
	name=$(echo "$b" | cut -d/ -f2)
	topic=$(echo "$b" | cut -d/ -f3- | tr / -)
	f="proposals/$name-$topic.json"
	printf '%s  %s\n' "$(git rev-parse --short=12 "$r")" "$b"
	if git cat-file -e "$r:$f" 2> /dev/null; then
		git cat-file -p "$r:$f" | python3 -I -c 'import json, sys
p = json.load(sys.stdin)
print("  %s  %s  by %s" % (p["id"], p["title"], p["author"]))'
	else
		printf '  no %s on this branch\n' "$f"
	fi
done
SH

chmod +x tools/propose.sh tools/proposals.sh

cat > tools/publish.sh <<'SH'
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
SH

cat > tools/evidence.sh <<'SH'
#!/bin/sh
# evidence.sh — the gate of require.sh, asked of what a commit carries instead of what one machine
# happens to have on disk. This is the question a reviewer in another clone can answer.
set -eu
sha=$(git rev-parse "${1:?evidence.sh needs a commit}^{commit}")
short=$(printf '%.12s' "$sha")
if ! git notes --ref=pipeline list "$sha" > /dev/null 2>&1; then
	printf 'evidence: %s carries no pipeline evidence; nobody has published a run for it\n' "$short" >&2
	exit 1
fi
git notes --ref=pipeline show "$sha" | python3 -I -c 'import json, sys
sha = sys.argv[1]
short = sha[:12]
want = ["lint", "test", "build", "scan"]
e = json.load(sys.stdin)
if e.get("sha") != sha:
    sys.exit("evidence: the note on %s says it is about %.12s" % (short, str(e.get("sha"))))
checks = e.get("checks") or {}
for c in want:
    r = checks.get(c)
    if not r:
        sys.exit("evidence: the evidence for %s has no %s in it" % (short, c))
    if r.get("conclusion") != "success":
        sys.exit("evidence: %s on %s concluded %s" % (c, short, r.get("conclusion")))
print("evidence: %s is green on lint, test, build and scan [%s]" % (short, checks["build"]["note"]))' "$sha"
SH

cat > tools/review.sh <<'SH'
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
SH

cat > tools/reviews.sh <<'SH'
#!/bin/sh
# reviews.sh — what a commit carries, both kinds, as two lines
set -eu
sha=$(git rev-parse "${1:?reviews.sh needs a commit}^{commit}")
printf '%.12s\n' "$sha"
if git notes --ref=pipeline list "$sha" > /dev/null 2>&1; then
	git notes --ref=pipeline show "$sha" | python3 -I -c 'import json, sys
e = json.load(sys.stdin)
c = e.get("checks") or {}
print("  pipeline  " + " ".join("%s=%s" % (k, c[k]["conclusion"]) for k in sorted(c)))'
else
	printf '  pipeline  nothing published\n'
fi
if git notes --ref=reviews list "$sha" > /dev/null 2>&1; then
	git notes --ref=reviews show "$sha" | python3 -I -c 'import json, sys
r = json.load(sys.stdin)
print("  review    %s by %s" % (r.get("verdict"), r.get("reviewer")))'
else
	printf '  review    nobody has read it\n'
fi
SH

chmod +x tools/publish.sh tools/evidence.sh tools/review.sh tools/reviews.sh

cat > tools/event-ref.sh <<'SH'
#!/bin/sh
# event-ref.sh — the ref the event in this file is about, which is not the runner's business
set -eu
f=${1:?event-ref.sh needs an event file}
python3 -I -c 'import json, sys
print(json.load(open(sys.argv[1]))["ref"])' "$f"
SH

cat > tools/release-event.sh <<'SH'
#!/bin/sh
# release-event.sh — write the tag push event a release run is about
set -eu
tag=${1:?release-event.sh needs a tag}
obj=$(git rev-parse --verify "$tag")
sha=$(git rev-parse "$tag^{commit}")
subject=$(git log -1 --format=%s "$sha" | sed 's/\\/\\\\/g; s/"/\\"/g')
mkdir -p events
f="events/tag-$tag.json"
cat > "$f" <<JSON
{
  "ref": "refs/tags/$tag",
  "before": "0000000000000000000000000000000000000000",
  "after": "$obj",
  "head_commit": { "id": "$sha", "message": "$subject" },
  "pusher": { "email": "$(git config get user.email)" },
  "repository": { "name": "app", "full_name": "yard/app", "default_branch": "main" }
}
JSON
cp "$f" events/tag.json
printf 'release-event: %s says %s is the tag %.12s on %.12s\n' "$f" "$tag" "$obj" "$sha"
SH

cat > tools/releasable.sh <<'SH'
#!/bin/sh
# releasable.sh — the three things this project asks of a tag before it ships what the tag names
set -eu
tag=${1:?releasable.sh needs a tag}
sha=$(git rev-parse "$tag^{commit}")
short=$(printf '%.12s' "$sha")
if ! git merge-base --is-ancestor "$sha" main; then
	printf 'releasable: %s names %s, which is not on main; a release is cut from integrated work\n' "$tag" "$short" >&2
	exit 1
fi
if ! sh tools/evidence.sh "$sha" > /dev/null 2>&1; then
	printf 'releasable: %s names %s, which carries no green pipeline evidence\n' "$tag" "$short" >&2
	exit 1
fi
v=$(git cat-file -p "$sha:VERSION")
if [ "v$v" != "$tag" ]; then
	printf 'releasable: %s names version %s and VERSION on %s says %s\n' "$tag" "${tag#v}" "$short" "$v" >&2
	exit 1
fi
printf 'releasable: %s is %s, on main, green, and the tree it names says %s\n' "$tag" "$short" "$v"
SH

cat > tools/publish-image.sh <<'SH'
#!/bin/sh
# publish-image.sh — build the release image, push it to the registry, and write down what was pushed
set -eu
: "${REGISTRY:=127.0.0.1:5001}"
tag=${1:?publish-image.sh needs a tag}
v=${tag#v}
sha=$(git rev-parse "$tag^{commit}")
short=$(printf '%.12s' "$sha")
img="$REGISTRY/yard/app:$v"
docker build -q --build-arg VERSION="$v" --build-arg REVISION="$short" -t "$img" . > /dev/null
docker push -q "$img" > /dev/null
d=$(crane digest "$img")
mkdir -p releases
cat > "releases/$tag.json" <<JSON
{
  "tag": "$tag",
  "version": "$v",
  "commit": "$sha",
  "image": "$REGISTRY/yard/app",
  "digest": "$d",
  "at": "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}
JSON
printf 'publish-image: %s is %s at %s\n' "$tag" "$img" "$d"
SH

cat > tools/release-note.sh <<'SH'
#!/bin/sh
# release-note.sh — attach a release's manifest to the commit it was built from
set -eu
tag=${1:?release-note.sh needs a tag}
sha=$(git rev-parse "$tag^{commit}")
f="releases/$tag.json"
if [ ! -f "$f" ]; then
	printf 'release-note: there is no %s to record; the image is published first\n' "$f" >&2
	exit 1
fi
git notes --ref=releases add -f -F "$f" "$sha"
printf 'release-note: %.12s now carries %s as a note on refs/notes/releases\n' "$sha" "$tag"
SH

cat > tools/released.sh <<'SH'
#!/bin/sh
# released.sh — what this project published for a release, read from the note the commit carries
set -eu
tag=${1:?released.sh needs a tag}
field=${2:-}
if ! sha=$(git rev-parse --verify --quiet "$tag^{commit}"); then
	printf 'released: there is no tag %s here\n' "$tag" >&2
	exit 1
fi
if ! git notes --ref=releases list "$sha" > /dev/null 2>&1; then
	printf 'released: nothing has been published for %s\n' "$tag" >&2
	exit 1
fi
note=$(git notes --ref=releases show "$sha")
get() {
	printf '%s' "$note" | python3 -I -c 'import json, sys
print(json.load(sys.stdin).get(sys.argv[1], ""))' "$1"
}
claimed=$(get tag)
if [ "$claimed" != "$tag" ]; then
	printf 'released: the release note on %.12s is about %s\n' "$sha" "$claimed" >&2
	exit 1
fi
if [ -n "$field" ]; then
	get "$field"
	exit 0
fi
printf 'released: %s is %.12s, %s at %s\n' "$tag" "$(get commit)" "$(get image)" "$(get digest)"
SH

cat > tools/promote.sh <<'SH'
#!/bin/sh
# promote.sh — point an environment at the digest a release recorded, and at nothing else
set -eu
: "${REGISTRY:=127.0.0.1:5001}"
env=${1:?promote.sh needs an environment}
tag=${2:?promote.sh needs a release tag}
case "$env" in
staging | production) ;;
*)
	printf 'promote: the environments are staging and production, and %s is neither\n' "$env" >&2
	exit 1
	;;
esac
d=$(sh tools/released.sh "$tag" digest)
crane tag "$REGISTRY/yard/app@$d" "$env" > /dev/null 2>&1
now=$(crane digest "$REGISTRY/yard/app:$env")
if [ "$now" != "$d" ]; then
	printf 'promote: %s serves %s and %s is %s\n' "$env" "$now" "$tag" "$d" >&2
	exit 1
fi
printf 'promote: %s now serves %s, which is %s\n' "$env" "$d" "$tag"
SH

cat > tools/deployed.sh <<'SH'
#!/bin/sh
# deployed.sh — which release an environment is serving, answered by the registry and the notes
set -eu
: "${REGISTRY:=127.0.0.1:5001}"
env=${1:?deployed.sh needs an environment}
if ! d=$(crane digest "$REGISTRY/yard/app:$env" 2> /dev/null); then
	printf 'deployed: nothing is deployed to %s\n' "$env" >&2
	exit 1
fi
for c in $(git notes --ref=releases list | cut -d' ' -f2); do
	n=$(git notes --ref=releases show "$c")
	if printf '%s' "$n" | grep -q "\"digest\": \"$d\""; then
		t=$(printf '%s' "$n" | python3 -I -c 'import json, sys
print(json.load(sys.stdin)["tag"])')
		printf 'deployed: %s serves %s, which is %s from %.12s\n' "$env" "$d" "$t" "$c"
		exit 0
	fi
done
printf 'deployed: %s serves %s, and no release recorded here claims it\n' "$env" "$d" >&2
exit 1
SH

printf '0.1.0\n' > VERSION

cat > .gitignore <<'IGN'
status/
logs/
dist/
events/
releases/
IGN

mkdir -p .github/workflows
cat > .github/workflows/ci.yml <<'YML'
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
YML

cat > .github/workflows/release.yml <<'YML'
name: release
# GitHub runs this for pushed release tags and nothing else. act does not apply the filter, so a
# run here names the workflow it means with -W, and the first step refuses anything but a tag.
on:
  push:
    tags:
      - 'v*'
jobs:
  check:
    runs-on: self-hosted
    steps:
      - name: the tag this run is about
        run: |
          cd "$REPO"
          ref=$(sh tools/event-ref.sh "$GITHUB_EVENT_PATH")
          case "$ref" in
          refs/tags/*) ;;
          *) echo "release: this workflow releases tags, and this event is about $ref"; exit 1 ;;
          esac
          echo "TAG=${ref#refs/tags/}" >> "$GITHUB_ENV"
      - name: releasable
        run: |
          cd "$REPO"
          sh tools/releasable.sh "$TAG"
  publish:
    needs: check
    runs-on: self-hosted
    steps:
      - name: the tag this run is about
        run: |
          cd "$REPO"
          ref=$(sh tools/event-ref.sh "$GITHUB_EVENT_PATH")
          echo "TAG=${ref#refs/tags/}" >> "$GITHUB_ENV"
      - name: publish
        run: |
          cd "$REPO"
          sh tools/publish-image.sh "$TAG"
  record:
    needs: publish
    runs-on: self-hosted
    steps:
      - name: the tag this run is about
        run: |
          cd "$REPO"
          ref=$(sh tools/event-ref.sh "$GITHUB_EVENT_PATH")
          echo "TAG=${ref#refs/tags/}" >> "$GITHUB_ENV"
      - name: record
        run: |
          cd "$REPO"
          sh tools/release-note.sh "$TAG"
      - name: stage
        run: |
          cd "$REPO"
          sh tools/promote.sh staging "$TAG"
YML

cat > tools/event.sh <<'SH'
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
SH

cat > tools/event-sha.sh <<'SH'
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
SH

cat > tools/same-commit.sh <<'SH'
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
SH

cat > tools/lint.sh <<'SH'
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
SH

cat > tools/test.sh <<'SH'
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
printf 'test: the page renders to [%s]\n' "$(tr '\n' ' ' < "$t/index.html")"
SH

cat > tools/build.sh <<'SH'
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
SH

cat > tools/scan.sh <<'SH'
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
SH

cat > tools/status.sh <<'SH'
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
SH

cat > tools/statuses.sh <<'SH'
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
SH

cat > tools/require.sh <<'SH'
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
SH

chmod +x tools/event.sh tools/event-sha.sh tools/same-commit.sh tools/lint.sh tools/test.sh tools/build.sh \
	tools/scan.sh tools/status.sh tools/statuses.sh tools/require.sh

cat > proposals/day-project.json <<'JSON'
{
  "id": "p-day-project",
  "title": "The app, its Dockerfile and the contribution rules",
  "author": "day@yard.example",
  "base": "main",
  "branch": "main",
  "risk": "low"
}
JSON

git add -A
GIT_AUTHOR_DATE="2026-10-12T08:00:00+00:00" GIT_COMMITTER_DATE="2026-10-12T08:00:00+00:00" \
	git commit -q -m "feat: the app, its Dockerfile and the rules for contributing to it"
git remote add origin "$ORIGIN_DIR/origin.git"
git push -q origin main
cd "$ORIGIN_DIR"
rm -rf seed

# ---------------------------------------------------------------- the policy
cat > origin.git/hooks/pre-receive <<'SH'
#!/bin/sh
# pre-receive — one decision for the whole push: all of these refs, or none of them
set -u
zero=0000000000000000000000000000000000000000
ref=?
nl='
'
# Accepted refs are logged only once the whole push has been accepted, because a log that
# records an accept for a ref the push never created is a log that lies.
accepted=""

stamp() { date -u +%Y-%m-%dT%H:%M:%SZ; }

reject() {
	printf 'policy: %s\n' "$1" >&2
	printf '%s reject %s %s\n' "$(stamp)" "$ref" "$1" >> policy.log
	exit 1
}

note() { accepted="$accepted$(stamp) accept $1$nl"; }

while read -r old new ref; do
	case "$ref" in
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
	refs/notes/pipeline | refs/notes/reviews | refs/notes/releases)
		if [ "$new" = "$zero" ]; then
			reject "${ref#refs/} is not deletable; what this origin has been told stays told"
		fi
		if [ "$old" != "$zero" ] && ! git merge-base --is-ancestor "$old" "$new"; then
			reject "${ref#refs/} moves forward only; this push would discard notes this origin already holds"
		fi
		note "$ref $(git rev-parse --short=12 "$new") recorded"
		printf 'policy: %s accepted\n' "$ref" >&2
		;;
	refs/heads/contrib/*/*)
		if [ "$new" = "$zero" ]; then
			note "$ref deleted"
			continue
		fi
		rest=${ref#refs/heads/contrib/}
		name=$(echo "$rest" | cut -d/ -f1)
		topic=$(echo "$rest" | cut -d/ -f2- | tr / -)
		who=$(git log -1 --format=%ae "$new")
		if [ "${who%@*}" != "$name" ]; then
			reject "contrib/$name is $name's namespace and the tip commit is by $who"
		fi
		f="proposals/$name-$topic.json"
		if ! git cat-file -e "$new:$f" 2> /dev/null; then
			reject "there is no $f on this branch; see docs/CONTRIBUTING.md"
		fi
		id=$(git cat-file -p "$new:$f" | python3 -I hooks/validate-proposal.py "${ref#refs/heads/}" 2>&1) || reject "$f $id"
		note "$ref $(git rev-parse --short=12 "$new") $id"
		printf 'policy: %s accepted as %s\n' "$ref" "$id" >&2
		;;
	refs/tags/v*)
		tag=${ref#refs/tags/}
		if [ "$new" = "$zero" ]; then
			reject "$tag is a release; a release tag is written once and this origin does not delete one"
		fi
		if [ "$old" != "$zero" ]; then
			reject "$tag already names $(git rev-parse --short=12 "$old^{commit}") here; a release tag is written once"
		fi
		if [ "$(git cat-file -t "$new")" != tag ]; then
			reject "$tag is not an annotated tag; a release carries a tagger, a message and a signature"
		fi
		who=$(git cat-file -p "$new" | sed -n 's/^tagger .*<\(.*\)> .*/\1/p')
		# the keyring is this origin's own, named here rather than inherited: a push over a local
		# transport hands the hook the pusher's environment, GNUPGHOME and all
		raw=$(GNUPGHOME=$PWD/release-keys git verify-tag --raw "$new" 2>&1 || true)
		fpr=$(printf '%s\n' "$raw" | sed -n 's/^\[GNUPG:\] VALIDSIG \([0-9A-F]*\) .*/\1/p')
		if [ -z "$fpr" ]; then
			reject "$tag carries no signature this origin can verify, and a release is signed"
		fi
		if ! grep -qx "$fpr" release-keys/authorized; then
			reject "$tag is signed by $fpr, which is not a key this project releases with"
		fi
		c=$(git rev-parse "$new^{commit}")
		short=$(git rev-parse --short=12 "$c")
		if ! git merge-base --is-ancestor "$c" refs/heads/main; then
			reject "$tag names $short, which is not on main; a release is cut from integrated work"
		fi
		if ! git notes --ref=pipeline list "$c" > /dev/null 2>&1; then
			reject "no pipeline evidence has arrived for $short, and $tag names it"
		fi
		ev=$(git notes --ref=pipeline show "$c" | python3 -I hooks/check-evidence.py "$c" 2>&1) || reject "$ev"
		v=$(git cat-file -p "$c:VERSION" 2> /dev/null || echo none)
		if [ "v$v" != "$tag" ]; then
			reject "$tag names version ${tag#v} and VERSION on $short says $v"
		fi
		note "$ref $(git rev-parse --short=12 "$new") released $short signed by $who"
		printf 'policy: %s accepted, signed by %s\n' "$tag" "$who" >&2
		;;
	*)
		reject "$ref is not a ref this project accepts; contributions live under refs/heads/contrib/<name>/<topic>"
		;;
	esac
done

printf '%s' "$accepted" >> policy.log
SH

cat > origin.git/hooks/validate-proposal.py <<'PY'
# validate-proposal.py — read a proposal on stdin, print its id or say what is wrong with it
import json
import sys

ref = sys.argv[1]
raw = sys.stdin.read()
try:
    p = json.loads(raw)
except json.JSONDecodeError as e:
    print("is not valid JSON (%s at line %d column %d)" % (e.msg, e.lineno, e.colno))
    sys.exit(1)
if not isinstance(p, dict):
    print("is valid JSON but not an object")
    sys.exit(1)
missing = [k for k in ("id", "title", "author", "base", "branch") if not p.get(k)]
if missing:
    print("is missing " + ", ".join(missing))
    sys.exit(1)
if p["branch"] != ref:
    print("names the branch %s and arrived on %s" % (p["branch"], ref))
    sys.exit(1)
if p["base"] != "main":
    print("proposes a base of %s; this project integrates into main" % p["base"])
    sys.exit(1)
print(p["id"])
PY

cat > origin.git/hooks/check-evidence.py <<'PY'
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
PY

cat > origin.git/hooks/check-review.py <<'PY'
# check-review.py — read a review note on stdin and say why it does not authorise an integration,
# or print the reviewer it came from.
import json
import sys

commit, author = sys.argv[1], sys.argv[2]
short = commit[:12]
try:
    r = json.load(sys.stdin)
except json.JSONDecodeError as exc:
    print("the review on %s is not valid JSON (%s)" % (short, exc.msg))
    sys.exit(1)
if r.get("commit") != commit:
    print("the review attached to %s says it is about %.12s" % (short, str(r.get("commit"))))
    sys.exit(1)
if r.get("verdict") != "approved":
    print("the review of %s says %s" % (short, r.get("verdict")))
    sys.exit(1)
who = r.get("reviewer") or "nobody"
if who == author:
    print("the review of %s is by its own author, %s" % (short, author))
    sys.exit(1)
print(who)
PY

cat > origin.git/hooks/post-receive <<'SH'
#!/bin/sh
# post-receive — the push has happened; say what the maintainer can do about it
set -u
while read -r old new ref; do
	case "$ref" in
	refs/heads/contrib/*)
		if [ "$new" != "0000000000000000000000000000000000000000" ]; then
			printf 'origin: %s is offered; the maintainer sees it with tools/proposals.sh\n' \
				"${ref#refs/heads/}" >&2
		fi
		;;
	refs/heads/main)
		printf 'origin: main is now %s\n' "$(git rev-parse --short=12 "$new")" >&2
		;;
	refs/notes/*)
		printf 'origin: %s is now %s\n' "${ref#refs/}" "$(git rev-parse --short=12 "$new")" >&2
		;;
	refs/tags/*)
		printf 'origin: %s is released, at %s\n' "${ref#refs/tags/}" \
			"$(git rev-parse --short=12 "$new^{commit}")" >&2
		;;
	esac
done
SH

chmod +x origin.git/hooks/pre-receive origin.git/hooks/post-receive
: > origin.git/policy.log

# ---------------------------------------------------------------- the clones
git clone -q origin.git day
cd day
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example
git config set --local commit.gpgsign false
cd "$ORIGIN_DIR"

git clone -q origin.git ash
cd ash
git config set --local user.name 'Ash Rowan'
git config set --local user.email ash@yard.example
git config set --local commit.gpgsign false
cd "$ORIGIN_DIR"

# ---------------------------------------------------------------- the contribution the pipeline will run on
cd ash
sh tools/propose.sh health-endpoint "A health endpoint the deployment can probe" > /dev/null
printf 'ok\n' > src/health.html

cat > Dockerfile <<'DOCKER'
FROM nginx:alpine
ARG VERSION=0.0.0
ARG REVISION=unknown
COPY src/index.html.in src/health.html /tmp/
RUN sed -e "s/@VERSION@/$VERSION/" -e "s/@REVISION@/$REVISION/" /tmp/index.html.in \
	> /usr/share/nginx/html/index.html \
	&& cp /tmp/health.html /usr/share/nginx/html/health \
	&& rm /tmp/index.html.in /tmp/health.html
DOCKER

cat > tools/test.sh <<'SH'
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
SH
chmod +x tools/test.sh

git add -A
GIT_AUTHOR_DATE="2026-10-13T09:00:00+00:00" GIT_COMMITTER_DATE="2026-10-13T09:00:00+00:00" \
	git commit -q -m "feat: a health endpoint the deployment can probe"
git push -q origin HEAD 2> /dev/null
cd "$ORIGIN_DIR"

# ---------------------------------------------------------------- the contribution, integrated
# the three lessons before this one, run again so this one starts where that one ended: a green
# pipeline run published, a review recorded, and the merge accepted by the origin
cd ash
sh tools/event.sh > /dev/null
act push -W .github/workflows/ci.yml --eventpath events/push.json -P self-hosted=-self-hosted --env REPO="$PWD" > /dev/null 2>&1
if ! sh tools/require.sh HEAD > /dev/null 2>&1; then
	printf 'audit-start: the pipeline did not go green in the fixture\n' >&2
	exit 1
fi
sh tools/publish.sh HEAD > /dev/null
git push -q origin refs/notes/pipeline
cd "$ORIGIN_DIR/day"
git config set --local --append remote.origin.fetch "+refs/notes/*:refs/notes/*"
git fetch -q origin
sh tools/review.sh origin/contrib/ash/health-endpoint approved > /dev/null
git push -q origin refs/notes/reviews
git merge -q --no-ff -m "merge: a health endpoint the deployment can probe" origin/contrib/ash/health-endpoint
if ! git push -q origin main 2> /dev/null; then
	printf 'audit-start: the origin would not take the merge in the fixture\n' >&2
	exit 1
fi
cd "$ORIGIN_DIR"

# ---------------------------------------------------------------- the keys
# a keyring inside the lab, so the keys can be thrown away with the folder and touch nothing else
# on the machine: the maintainer's key, and a second one the project has not authorized
export GNUPGHOME="$ORIGIN_DIR/keyring"
mkdir -p "$GNUPGHOME"
chmod 700 "$GNUPGHOME"
gpg --batch --passphrase '' --quick-generate-key 'Day Baker <day@yard.example>' ed25519 sign never > /dev/null 2>&1
gpg --batch --passphrase '' --quick-generate-key 'Yard Robot <robot@yard.example>' ed25519 sign never > /dev/null 2>&1
dayfpr=$(gpg --list-keys --with-colons day@yard.example | sed -n 's/^fpr:*\([0-9A-F]*\):.*/\1/p' | head -1)
robotfpr=$(gpg --list-keys --with-colons robot@yard.example | sed -n 's/^fpr:*\([0-9A-F]*\):.*/\1/p' | head -1)
git -C day config set --local user.signingkey "$dayfpr"

# the origin's own keyring holds both public keys, and its list of keys this project releases with
# holds one of them
mkdir -p origin.git/release-keys
chmod 700 origin.git/release-keys
gpg --armor --export day@yard.example robot@yard.example > origin.git/release-keys/public.asc
GNUPGHOME="$ORIGIN_DIR/origin.git/release-keys" gpg --batch --quiet --import origin.git/release-keys/public.asc
printf '%s\n' "$dayfpr" > origin.git/release-keys/authorized
unset GNUPGHOME

# ---------------------------------------------------------------- the registry this project deploys to
# one container for the course, on 5001, with deletion enabled so a lab can start with an empty
# repository; an existing one is left running and its tags are cleared instead
if ! docker inspect yard-registry > /dev/null 2>&1; then
	docker run -d --name yard-registry -p 5001:5000 -e REGISTRY_STORAGE_DELETE_ENABLED=true registry:3 > /dev/null
fi
n=0
until curl -fs http://127.0.0.1:5001/v2/ > /dev/null 2>&1; do
	n=$((n + 1))
	if [ "$n" -gt 60 ]; then
		printf 'audit-start: the registry on 127.0.0.1:5001 never answered\n' >&2
		exit 1
	fi
	sleep 0.5
done
for t in 0.1.0 staging production; do
	crane delete "127.0.0.1:5001/yard/app:$t" > /dev/null 2>&1 || true
	# and the machine's own copy, so a run of a released image is a pull from the registry
	docker image rm -f "127.0.0.1:5001/yard/app:$t" > /dev/null 2>&1 || true
done

# ---------------------------------------------------------------- v0.1.0, released and deployed
# the previous lesson, run again so this one starts where it ended: main's own pipeline run, the
# signed tag the origin keeps, the release workflow, the manifest pushed, and production serving
# what the release published
export GNUPGHOME="$ORIGIN_DIR/keyring"
cd "$ORIGIN_DIR/day"
sh tools/event.sh > /dev/null
act push -W .github/workflows/ci.yml --eventpath events/push.json -P self-hosted=-self-hosted --env REPO="$PWD" > /dev/null 2>&1
if ! sh tools/require.sh HEAD > /dev/null 2>&1; then
	printf 'audit-start: the pipeline did not go green on main in the fixture\n' >&2
	exit 1
fi
sh tools/publish.sh HEAD > /dev/null
git push -q origin refs/notes/pipeline
git tag -s v0.1.0 -m "release v0.1.0: a health endpoint the deployment can probe"
if ! git push -q origin v0.1.0 2> /dev/null; then
	printf 'audit-start: the origin would not take the release in the fixture\n' >&2
	exit 1
fi
sh tools/release-event.sh v0.1.0 > /dev/null
act push -W .github/workflows/release.yml --eventpath events/tag.json -P self-hosted=-self-hosted --env REPO="$PWD" > /dev/null 2>&1
if ! sh tools/released.sh v0.1.0 > /dev/null 2>&1; then
	printf 'audit-start: the release run published nothing in the fixture\n' >&2
	exit 1
fi
git push -q origin refs/notes/releases
sh tools/promote.sh production v0.1.0 > /dev/null

# ---------------------------------------------------------------- somebody rebuilt the release
# the same commit, built again with no cache, pushed over the version's name in the registry, and
# the environment retagged by hand — which is the one thing tools/promote.sh will not do
docker build -q --no-cache --build-arg VERSION=0.1.0 \
	--build-arg REVISION="$(git rev-parse --short=12 'v0.1.0^{commit}')" \
	-t 127.0.0.1:5001/yard/app:0.1.0 . > /dev/null
docker push -q 127.0.0.1:5001/yard/app:0.1.0 > /dev/null
rebuilt=$(crane digest 127.0.0.1:5001/yard/app:0.1.0)
crane tag "127.0.0.1:5001/yard/app@$rebuilt" production > /dev/null 2>&1

# ---------------------------------------------------------------- a helper for the two contributions
# each one is proposed, run, published and pushed from the clone it was written in; the fixture
# fetches the notes first, because the origin refuses a notes ref that has gone backwards
offer() { # offer <message>
	git add -A
	git commit -q -m "$1"
	git fetch -q origin "+refs/notes/*:refs/notes/*"
	sh tools/event.sh > /dev/null
	act push -W .github/workflows/ci.yml --eventpath events/push.json -P self-hosted=-self-hosted --env REPO="$PWD" > /dev/null 2>&1
	if ! sh tools/require.sh HEAD > /dev/null 2>&1; then
		printf 'audit-start: %s did not go green in the fixture\n' "$(git rev-parse --abbrev-ref HEAD)" >&2
		exit 1
	fi
	sh tools/publish.sh HEAD > /dev/null
	git push -q origin HEAD 2> /dev/null
	git push -q origin refs/notes/pipeline
}

# ---------------------------------------------------------------- the first contribution
# the page grows a second line, which the test of the day asks nothing about
cd "$ORIGIN_DIR/ash"
git fetch -q origin
git switch -q --detach origin/main
sh tools/propose.sh version-banner "Show the build on the page" > /dev/null
printf 'app @VERSION@ @REVISION@\nbuild @REVISION@\n' > src/index.html.in
offer "feat: show the build on the page"
printf 'app @VERSION@ @REVISION@\nbuild @REVISION@ on nginx\n' > src/index.html.in
offer "feat: name the server on the build line"
cd "$ORIGIN_DIR/day"
git fetch -q origin
git fetch -q origin "+refs/notes/*:refs/notes/*"
sh tools/review.sh origin/contrib/ash/version-banner approved > /dev/null
git push -q origin refs/notes/reviews
git switch -q main
git merge -q --no-ff -m "merge: show the build on the page" origin/contrib/ash/version-banner
if ! git push -q origin main 2> /dev/null; then
	printf 'audit-start: the origin would not take the first merge in the fixture\n' >&2
	exit 1
fi

# ---------------------------------------------------------------- the second contribution
# cut from the release rather than from main, so the page it is tested against is the page of the
# release: one line. The test it adds demands exactly that, and is green where it was written.
git switch -q --detach 'v0.1.0^{commit}'
sh tools/propose.sh page-shape "Demand a page of one line" > /dev/null
python3 -I - <<'PY'
import pathlib
p = pathlib.Path("tools/test.sh")
s = p.read_text()
old = 'if [ "$(cat src/health.html)" != ok ]; then'
new = '''if [ "$(wc -l < "$t/index.html")" -ne 1 ]; then
\tprintf 'test: the page is one line, and this one is %s\\n' "$(wc -l < "$t/index.html")"
\texit 1
fi
if [ "$(cat src/health.html)" != ok ]; then'''
assert s.count(old) == 1
p.write_text(s.replace(old, new))
PY
offer "test: demand a page of one line"
python3 -I - <<'PY'
import pathlib
p = pathlib.Path("tools/test.sh")
s = p.read_text()
old = "printf 'test: the page renders to"
new = '''if [ ! -s "$t/index.html" ]; then
\tprintf 'test: the page is empty\\n'
\texit 1
fi
printf 'test: the page renders to'''
assert s.count(old) == 1
p.write_text(s.replace(old, new))
PY
offer "test: refuse an empty page"
cd "$ORIGIN_DIR/ash"
git fetch -q origin
git fetch -q origin "+refs/notes/*:refs/notes/*"
sh tools/review.sh origin/contrib/day/page-shape approved > /dev/null
git push -q origin refs/notes/reviews
cd "$ORIGIN_DIR/day"
git fetch -q origin
git switch -q main
git merge -q --no-ff -m "merge: demand a page of one line" origin/contrib/day/page-shape
if ! git push -q origin main 2> /dev/null; then
	printf 'audit-start: the origin would not take the second merge in the fixture\n' >&2
	exit 1
fi
unset GNUPGHOME

# ---------------------------------------------------------------- the backup, taken while red
# one bundle of every ref the origin has and one tar of what is in no clone at all: the hooks,
# the public release keyring with its authorized list, and the policy log. It is taken now, which
# is to say before the repair, so that the only copy of anything newer is in the clones
mkdir -p "$ORIGIN_DIR/backups"
git -C "$ORIGIN_DIR/origin.git" bundle create "$ORIGIN_DIR/backups/yard.bundle" --all > /dev/null 2>&1
tar -cf "$ORIGIN_DIR/backups/policy.tar" --exclude="S.*" -C "$ORIGIN_DIR/origin.git" \
	hooks release-keys policy.log
date -u +%Y-%m-%dT%H:%M:%SZ > "$ORIGIN_DIR/backups/taken-at"

# ---------------------------------------------------------------- the repair of the last lesson
# the bad merge is reverted on a contribution branch, run, reviewed by the other party and merged
# back into main, which is then run on its own
export GNUPGHOME="$ORIGIN_DIR/keyring"
cd "$ORIGIN_DIR/day"
git revert --no-edit -m 1 "$(git rev-parse main)" > /dev/null
sh tools/propose.sh page-shape-revert "Revert the merge that made main red" > /dev/null
git add proposals
git commit -q -m "propose: revert the merge that made main red"
printf '0.1.1\n' > VERSION
git commit -q -a -m "release: 0.1.1 is the repaired version"
git branch -q -f main origin/main
sh tools/event.sh > /dev/null
act push -W .github/workflows/ci.yml --eventpath events/push.json -P self-hosted=-self-hosted --env REPO="$PWD" > /dev/null 2>&1
if ! sh tools/require.sh HEAD > /dev/null 2>&1; then
	printf 'audit-start: the repair did not go green in the fixture\n' >&2
	exit 1
fi
sh tools/publish.sh HEAD > /dev/null
git push -q origin HEAD 2> /dev/null
git push -q origin refs/notes/pipeline
cd "$ORIGIN_DIR/ash"
git fetch -q origin
git fetch -q origin "+refs/notes/*:refs/notes/*"
sh tools/review.sh origin/contrib/day/page-shape-revert approved > /dev/null
git push -q origin refs/notes/reviews
cd "$ORIGIN_DIR/day"
git switch -q main
git merge -q --no-ff -m "merge: revert the page-shape merge and call it 0.1.1" origin/contrib/day/page-shape-revert
if ! git push -q origin main 2> /dev/null; then
	printf 'audit-start: the origin would not take the repair in the fixture\n' >&2
	exit 1
fi
sh tools/event.sh > /dev/null
act push -W .github/workflows/ci.yml --eventpath events/push.json -P self-hosted=-self-hosted --env REPO="$PWD" > /dev/null 2>&1
if ! sh tools/require.sh HEAD > /dev/null 2>&1; then
	printf 'audit-start: the repaired main did not go green in the fixture\n' >&2
	exit 1
fi
sh tools/publish.sh HEAD > /dev/null
git push -q origin refs/notes/pipeline
unset GNUPGHOME

# ---------------------------------------------------------------- v0.1.1, released and deployed
# the repair is shipped the way the previous lesson shipped it: a signed tag the origin keeps, a
# release run that publishes an image and records it, and production promoted to that digest
export GNUPGHOME="$ORIGIN_DIR/keyring"
cd "$ORIGIN_DIR/day"
git tag -s v0.1.1 -m "release v0.1.1: the page shape test main could not keep"
if ! git push -q origin v0.1.1 2> /dev/null; then
	printf 'audit-start: the origin would not take v0.1.1 in the fixture\n' >&2
	exit 1
fi
sh tools/release-event.sh v0.1.1 > /dev/null
act push -W .github/workflows/release.yml --eventpath events/tag.json -P self-hosted=-self-hosted --env REPO="$PWD" > /dev/null 2>&1
if ! sh tools/released.sh v0.1.1 > /dev/null 2>&1; then
	printf 'audit-start: the release run published nothing for v0.1.1 in the fixture\n' >&2
	exit 1
fi
git push -q origin refs/notes/releases
sh tools/promote.sh production v0.1.1 > /dev/null
unset GNUPGHOME

# ---------------------------------------------------------------- the losses
# the bare origin is deleted, and an empty one is put in its place by somebody who noticed it was
# gone; main is reset off the repaired merge, the release tag is deleted and the contribution
# branch with it; and a fetch against the empty origin prunes every remote-tracking ref the
# maintainer's clone had. The contributor's clone is left alone, which matters, because it is the
# only place the review of the repair survives.
rm -rf "$ORIGIN_DIR/origin.git"
git init -q --bare -b main "$ORIGIN_DIR/origin.git"
cd "$ORIGIN_DIR/day"
git reset -q --hard main^1
git tag -d v0.1.1 > /dev/null
git branch -q -D contrib/day/page-shape-revert
git fetch -q --prune origin > /dev/null 2>&1 || true

# ---------------------------------------------------------------- the recovery of the last lesson
# the origin is rebuilt from the backup, the maintainer's clone takes its own refs back out of its
# object database, and the repair is pushed home in the order the policy allows
cd "$ORIGIN_DIR"
rm -rf origin.git
git clone -q --mirror backups/yard.bundle origin.git
git -C origin.git config --remove-section remote.origin
tar -xf backups/policy.tar -C origin.git
rm -f origin.git/hooks/*.sample
git -C day fetch -q origin
cd "$ORIGIN_DIR/day"
git reset -q --hard main@{1}
git branch -q contrib/day/page-shape-revert main^2
git update-ref refs/tags/v0.1.1 "$(git fsck 2> /dev/null | awk '/dangling tag/{print $3}')"
for c in $(git fsck 2> /dev/null | awk '/dangling commit/{print $3}'); do
	body=$(git cat-file -p "$c:$(git ls-tree --name-only $c | head -1)")
	case $body in
	*'"digest"'*) git update-ref refs/notes/releases "$c" ;;
	*'"checks"'*) git update-ref refs/notes/pipeline "$c" ;;
	esac
done
git push -q origin contrib/day/page-shape-revert 2> /dev/null
git push -q origin refs/notes/pipeline 2> /dev/null
git -C "$ORIGIN_DIR/ash" push -q origin refs/notes/reviews 2> /dev/null
if ! git push -q origin main 2> /dev/null; then
	printf 'audit-start: the origin would not take the recovered main in the fixture\n' >&2
	exit 1
fi
GNUPGHOME="$ORIGIN_DIR/keyring" git push -q origin v0.1.1 2> /dev/null
git push -q origin refs/notes/releases 2> /dev/null

# ---------------------------------------------------------------- one last change, labelled
# ash proposes that the image record what it was built from. The page says nothing about it, so
# the tests do not change, and an auditor gains the one thing a registry can be asked without
# trusting anybody: a digest that says which commit it came from.
cd "$ORIGIN_DIR/ash"
git fetch -q origin
git fetch -q origin "+refs/notes/*:refs/notes/*"
git switch -q --detach origin/main
sh tools/propose.sh image-labels "Label the image with the commit it came from" > /dev/null
python3 -I - <<'PY'
import pathlib

p = pathlib.Path("Dockerfile")
s = p.read_text()
old = "COPY src/index.html.in src/health.html /tmp/\n"
new = (
    'LABEL org.opencontainers.image.version="$VERSION"\n'
    'LABEL org.opencontainers.image.revision="$REVISION"\n'
    "COPY src/index.html.in src/health.html /tmp/\n"
)
assert s.count(old) == 1
p.write_text(s.replace(old, new))
PY
offer "feat: label the image with the version and commit it came from"
printf '0.1.2\n' > VERSION
offer "release: 0.1.2 is the labelled version"

# ---------------------------------------------------------------- read, signed and released
# day reads the contribution with its evidence, merges it with a signature of their own, runs the
# pipeline on main and releases the result. Production moves to it; staging is left a release
# behind, which is the ordinary state of two environments and a thing an audit has to notice.
cd "$ORIGIN_DIR/day"
git fetch -q origin
git fetch -q origin "+refs/notes/*:refs/notes/*"
sh tools/review.sh origin/contrib/ash/image-labels approved > /dev/null
git push -q origin refs/notes/reviews
export GNUPGHOME="$ORIGIN_DIR/keyring"
git switch -q main
git merge -q --no-ff -S -m "merge: label the image with the commit it came from" origin/contrib/ash/image-labels
if ! git push -q origin main 2> /dev/null; then
	printf 'audit-start: the origin would not take the labelling merge in the fixture\n' >&2
	exit 1
fi
sh tools/event.sh > /dev/null
act push -W .github/workflows/ci.yml --eventpath events/push.json -P self-hosted=-self-hosted --env REPO="$PWD" > /dev/null 2>&1
if ! sh tools/require.sh HEAD > /dev/null 2>&1; then
	printf 'audit-start: the labelled main did not go green in the fixture\n' >&2
	exit 1
fi
sh tools/publish.sh HEAD > /dev/null
git push -q origin refs/notes/pipeline
git tag -s v0.1.2 -m "release v0.1.2: the image says which commit it came from"
if ! git push -q origin v0.1.2 2> /dev/null; then
	printf 'audit-start: the origin would not take v0.1.2 in the fixture\n' >&2
	exit 1
fi
sh tools/release-event.sh v0.1.2 > /dev/null
act push -W .github/workflows/release.yml --eventpath events/tag.json -P self-hosted=-self-hosted --env REPO="$PWD" > /dev/null 2>&1
if ! sh tools/released.sh v0.1.2 > /dev/null 2>&1; then
	printf 'audit-start: the release run published nothing for v0.1.2 in the fixture\n' >&2
	exit 1
fi
git push -q origin refs/notes/releases
sh tools/promote.sh production v0.1.2 > /dev/null
sh tools/promote.sh staging v0.1.1 > /dev/null
unset GNUPGHOME

printf 'audit-start: v0.1.2 is released from a signed merge and production serves it, staging is a release behind at v0.1.1, and every claim anybody has made about either of them is in the origin\n'
