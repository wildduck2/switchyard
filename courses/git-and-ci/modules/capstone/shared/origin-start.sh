#!/bin/sh
# origin-start.sh — a bare origin with a receive-side policy, and two clones to push at it
# ORIGIN_DIR is the learner's working folder. It holds origin.git, a bare repository whose
# pre-receive hook decides what this project accepts; day, the maintainer's clone; and ash, a
# contributor's clone. The project itself is the app the rest of the capstone builds, releases
# and recovers. The hooks were installed after the project was seeded, which is how policy
# arrives at a repository that already exists.
set -eu
: "${ORIGIN_DIR:=/home/learner/lab/capstone/receiving}"

rm -rf "$ORIGIN_DIR"
mkdir -p "$ORIGIN_DIR"
cd "$ORIGIN_DIR"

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

cat > src/health.html <<'HTML'
ok
HTML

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

`tools/propose.sh <topic> "<title>"` starts a contribution that satisfies rules 1 and 2.
`tools/proposals.sh` reads every contribution offered to the origin.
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

printf 'origin-start: origin.git is bare and policed, day and ash are clones of it, and nothing has been contributed yet\n'
