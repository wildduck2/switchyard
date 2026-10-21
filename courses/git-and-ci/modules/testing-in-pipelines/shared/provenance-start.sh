: "${PROV_DIR:=/home/learner/lab/testing-in-pipelines/attesting}"

if [ -d "$PROV_DIR" ]; then exit 0; fi

mkdir -p "$PROV_DIR"
cd "$PROV_DIR"

git init -q -b main work
cd work
git config set user.name "J Lerner"
git config set user.email "jl@example.invalid"
mkdir -p .github/workflows src tests tools

cat > .gitignore <<'EOF'
dist/
releases/
*.log
EOF

cat > src/core.sh <<'SHEOF'
#!/bin/sh
# Where releases live, and what the marker inside one is called.
set -u

release_dir() {
	printf '%s\n' "${1:-releases}"
}

marker_path() {
	printf '%s/current\n' "$(release_dir "${1:-}")"
}
SHEOF

cat > src/report.sh <<'SHEOF'
#!/bin/sh
# Says what is in a release directory.
set -u
. ./src/core.sh

summarise() {
	d=$(release_dir "${1:-}")
	printf '%s: %s entries\n' "$d" "$(ls "$d" 2>/dev/null | wc -l | tr -d ' ')"
}
SHEOF

cat > src/cli.sh <<'SHEOF'
#!/bin/sh
# The one command this project has.
set -u
. ./src/report.sh

dispatch() {
	case "${1:-}" in
		where) marker_path "${2:-}" ;;
		what) summarise "${2:-}" ;;
		*)
			printf 'usage: where | what\n' >&2
			return 2
			;;
	esac
}
SHEOF

cat > tests/t-core.sh <<'SHEOF'
#!/bin/sh
set -u
. ./src/core.sh
[ "$(release_dir)" = releases ] || exit 1
[ "$(marker_path)" = releases/current ] || exit 1
SHEOF

cat > tests/t-report.sh <<'SHEOF'
#!/bin/sh
set -u
. ./src/report.sh
mkdir -p releases
: > releases/current
case "$(summarise)" in
	'releases: 1 entries') ;;
	*) exit 1 ;;
esac
SHEOF

cat > tests/t-cli.sh <<'SHEOF'
#!/bin/sh
set -u
. ./src/cli.sh
[ "$(dispatch where)" = releases/current ] || exit 1
dispatch nonsense 2> /dev/null && exit 1
exit 0
SHEOF

cat > tools/suite.sh <<'SHEOF'
#!/bin/sh
# One line per test, then a count. The record is built from these lines, so
# their shape is part of the pipeline's interface.
set -u
n=0
bad=0
for t in tests/t-*.sh; do
	[ -f "$t" ] || continue
	n=$((n + 1))
	if sh "$t" > /dev/null 2>&1; then
		printf 'ok %s\n' "$(basename "$t")"
	else
		bad=$((bad + 1))
		printf 'not ok %s\n' "$(basename "$t")"
	fi
done
printf 'suite: %s tests, %s failures\n' "$n" "$bad"
[ "$bad" -eq 0 ]
SHEOF

cat > tools/build.sh <<'SHEOF'
#!/bin/sh
# The artifact, built so that the same source gives the same bytes: no
# timestamps, no owners, a fixed order.
set -u
mkdir -p dist
tar --sort=name --mtime='2026-01-01 00:00:00 UTC' --owner=0 --group=0 \
	--numeric-owner -cf dist/app.tar src
printf 'build: dist/app.tar %s\n' "$(sha256sum dist/app.tar | cut -c1-16)"
SHEOF

cat > tools/record.sh <<'SHEOF'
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
SHEOF

cat > .github/workflows/ci.yml <<'EOF'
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
EOF

chmod +x tools/*.sh tests/*.sh src/*.sh

git add -A
git commit -qm "the project, its suite and the pipeline that records what it proved"

cat > .git/hooks/pre-push <<'EOF'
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
EOF
chmod +x .git/hooks/pre-push


cd "$PROV_DIR"
git init -q --bare origin.git

cat > origin.git/hooks/pre-receive <<'HOOKEOF'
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
HOOKEOF
chmod +x origin.git/hooks/pre-receive

{
	printf '# The pipelines this project accepts results from.\n'
	printf 'workflow %s\n' "$(git -C work rev-parse "HEAD:.github/workflows/ci.yml")"
	printf '# Every one of these has to have passed.\n'
	printf 'required t-core.sh\n'
	printf 'required t-report.sh\n'
	printf 'required t-cli.sh\n'
} > origin.git/ci-policy.txt

cd work
git remote add origin "$PROV_DIR/origin.git"
