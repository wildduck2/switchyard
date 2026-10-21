#!/bin/sh
# pipeline-start.sh — the policed origin of the previous lesson, with a pipeline in the project
# PIPE_DIR is the learner's working folder: origin.git, the bare policed repository; day, the
# maintainer's clone; and ash, a contributor's clone sitting on a contribution the origin has
# already accepted. The project now carries .github/workflows/ci.yml and the tools its four
# jobs call, and nothing has run yet — status/ does not exist, which is where the lesson starts.
set -eu
: "${PIPE_DIR:=/home/learner/lab/capstone/piping}"
ORIGIN_DIR=$PIPE_DIR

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

Four rules, enforced by the origin's `pre-receive` hook rather than by trust:

1. Work lives under `contrib/<your name>/<topic>`, and `<your name>` is the local part of the
   email on the branch tip. Nothing else under `refs/heads` is accepted.
2. Every contribution branch carries its proposal: `proposals/<name>-<topic>.json`, valid JSON,
   with `id`, `title`, `author`, `base` and `branch` filled in, naming the branch it is pushed to
   and a base of `main`.
3. `main` moves forward only, is never deleted, and advances only by merging a branch this origin
   has already accepted.
4. A rejected push changes nothing. The whole push is accepted or none of it is.

5. A contribution is read with its pipeline evidence. `tools/require.sh <commit>` must be green
   on lint, test, build and scan for the exact commit offered — not for the branch, for the
   commit. The origin does not enforce this one yet.

`tools/propose.sh <topic> "<title>"` starts a contribution that satisfies rules 1 and 2.
`tools/proposals.sh` reads every contribution offered to the origin.
`tools/event.sh` writes the event a pipeline run is about, and `.github/workflows/ci.yml` is the
pipeline itself.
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

printf '0.1.0\n' > VERSION

cat > .gitignore <<'IGN'
status/
logs/
dist/
events/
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
		note "$ref $(git rev-parse --short=12 "$new") integrated"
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

printf 'pipeline-start: ash is on contrib/ash/health-endpoint, the origin has accepted it, the project has a four-job pipeline and nothing has run it yet\n'
