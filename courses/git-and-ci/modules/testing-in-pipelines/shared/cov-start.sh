: "${COV_DIR:=/home/learner/lab/testing-in-pipelines/reporting}"

if [ -d "$COV_DIR" ]; then exit 0; fi

mkdir -p "$COV_DIR/arts" "$COV_DIR/pr"
cd "$COV_DIR"

git init -q -b main work
cd work
git config set user.name "J Lerner"
git config set user.email "jl@example.invalid"
mkdir -p .github/workflows src tests tools fixtures

cat > .gitignore <<'EOF'
reports/
*.log
EOF

cat > src/lib.sh <<'SHEOF'
#!/bin/sh
# The release library the suite exercises. Every function announces itself to
# the coverage recorder on its first line and is otherwise ordinary; that one
# line is all the instrumentation a report of this kind needs.
_cov() {
	[ -n "${COV_FILE:-}" ] || return 0
	echo "$1" >> "$COV_FILE"
}

release_dir() {
	_cov release_dir
	printf '%s\n' "${1:-releases}"
}

write_marker() {
	_cov write_marker
	d=$(release_dir "${2:-}")
	mkdir -p "$d"
	printf '%s\n' "$1" > "$d/current"
}

read_marker() {
	_cov read_marker
	d=$(release_dir "${1:-}")
	[ -f "$d/current" ] || return 1
	cat "$d/current"
}

prune_old() {
	_cov prune_old
	d=$(release_dir "${1:-}")
	n=0
	for f in "$d"/old-*; do
		[ -f "$f" ] || continue
		rm -f "$f"
		n=$((n + 1))
	done
	printf '%s\n' "$n"
}

rollback_to() {
	_cov rollback_to
	d=$(release_dir "${2:-}")
	[ -f "$d/old-$1" ] || return 1
	cp "$d/old-$1" "$d/current"
	printf '%s\n' "$1"
}
SHEOF

cat > tests/t-marker.sh <<'SHEOF'
#!/bin/sh
# Writing a marker and reading it back.
set -u
. ./src/lib.sh
w=$(mktemp -d)
write_marker v1 "$w/releases"
got=$(read_marker "$w/releases")
rm -rf "${w:?}"
[ "$got" = v1 ] || { echo "wanted v1, got $got"; exit 1; }
SHEOF

cat > tests/t-default.sh <<'SHEOF'
#!/bin/sh
# The default directory when none is given.
set -u
. ./src/lib.sh
got=$(release_dir)
[ "$got" = releases ] || { echo "wanted releases, got $got"; exit 1; }
SHEOF

cat > tests/t-missing.sh <<'SHEOF'
#!/bin/sh
# Reading a marker that is not there fails rather than printing nothing.
set -u
. ./src/lib.sh
w=$(mktemp -d)
if read_marker "$w/releases" > /dev/null 2>&1; then
	rm -rf "${w:?}"
	echo "reading an absent marker succeeded"
	exit 1
fi
rm -rf "${w:?}"
SHEOF

cat > tests/t-prune.sh <<'SHEOF'
#!/bin/sh
# Pruning counts what it removed and leaves the current marker alone.
set -u
. ./src/lib.sh
w=$(mktemp -d)
write_marker v3 "$w/releases"
: > "$w/releases/old-v1"
: > "$w/releases/old-v2"
n=$(prune_old "$w/releases")
left=$(read_marker "$w/releases")
rm -rf "${w:?}"
[ "$n" = 2 ] || { echo "wanted 2 pruned, got $n"; exit 1; }
[ "$left" = v3 ] || { echo "wanted v3 still current, got $left"; exit 1; }
SHEOF

cat > fixtures/t-rollback.sh <<'SHEOF'
#!/bin/sh
# Rolling back to a kept release. Written, reviewed, and never wired up.
set -u
. ./src/lib.sh
w=$(mktemp -d)
write_marker v3 "$w/releases"
printf 'v2\n' > "$w/releases/old-v2"
got=$(rollback_to v2 "$w/releases")
now=$(read_marker "$w/releases")
rm -rf "${w:?}"
[ "$got" = v2 ] || { echo "wanted v2 rolled back, got $got"; exit 1; }
[ "$now" = v2 ] || { echo "wanted v2 current, got $now"; exit 1; }
SHEOF

cat > tools/suite.sh <<'SHEOF'
#!/bin/sh
# Runs every test file in tests, writes two machine-readable reports and says
# in two lines what it found. Nothing here is specific to this project except
# the shape of the library it instruments.
set -u
cd "$(dirname "$0")/.." || exit 2
mkdir -p reports
COV_FILE=$(mktemp)
export COV_FILE
cases=$(mktemp)
n=0
f=0
for t in $(find tests -name 't-*.sh' | sort); do
	n=$((n + 1))
	name=$(basename "$t" .sh | sed 's/^t-//')
	if out=$(sh "$t" 2>&1); then
		echo "ok $name"
		printf '<testcase classname="suite" name="%s"/>\n' "$name" >> "$cases"
	else
		echo "not ok $name"
		printf '%s\n' "$out" | sed 's/^/    /'
		f=$((f + 1))
		msg=$(printf '%s\n' "$out" | head -n 1 | tr '<>&"' '    ')
		printf '<testcase classname="suite" name="%s"><failure message="%s"/></testcase>\n' "$name" "$msg" >> "$cases"
	fi
done
{
	echo '<?xml version="1.0" encoding="UTF-8"?>'
	printf '<testsuite name="suite" tests="%s" failures="%s">\n' "$n" "$f"
	sed 's/^/  /' "$cases"
	echo '</testsuite>'
} > reports/junit.xml
rm -f "${cases:?}"
hit=$(sort -u "$COV_FILE")
rm -f "${COV_FILE:?}"
: > reports/coverage.txt
nh=0
na=0
for fn in $(grep -oE '_cov [a-z_]+' src/lib.sh | awk '{ print $2 }' | sort -u); do
	na=$((na + 1))
	if printf '%s\n' "$hit" | grep -qx "$fn"; then
		echo "hit $fn" >> reports/coverage.txt
		nh=$((nh + 1))
	else
		echo "miss $fn" >> reports/coverage.txt
	fi
done
printf 'coverage: %s of %s functions, %s%%\n' "$nh" "$na" "$((nh * 100 / na))" >> reports/coverage.txt
echo "suite: $n tests, $f failures"
tail -n 1 reports/coverage.txt
[ "$f" -eq 0 ]
SHEOF

cat > tools/threshold.sh <<'SHEOF'
#!/bin/sh
# Compares a coverage report against the threshold the project keeps in a
# file. Both paths are arguments with defaults, so the rule can be tested
# against reports that were never measured here.
set -u
cd "$(dirname "$0")/.." || exit 2
rep=${1:-reports/coverage.txt}
th=${2:-tools/thresholds.txt}
[ -f "$rep" ] || { echo "threshold: no coverage report at $rep"; exit 2; }
want=$(sed -n 's/^coverage //p' "$th")
got=$(sed -n 's/^coverage: [0-9]* of [0-9]* functions, \([0-9]*\)%$/\1/p' "$rep")
[ -n "$got" ] || { echo "threshold: $rep has no coverage line"; exit 2; }
echo "threshold: wanted $want%, measured $got%"
if [ "$got" -lt "$want" ]; then
	grep '^miss ' "$rep" | sed 's/^miss /threshold: not covered: /'
	exit 1
fi
SHEOF

cat > tools/report.sh <<'SHEOF'
#!/bin/sh
# Reads the JUnit report the way a machine reads it: the counts from the
# testsuite element, then the name and message of every failure.
set -u
cd "$(dirname "$0")/.." || exit 2
x=${1:-reports/junit.xml}
[ -f "$x" ] || { echo "report: no report at $x"; exit 2; }
t=$(sed -n 's/.*<testsuite [^>]*tests="\([0-9]*\)".*/\1/p' "$x")
f=$(sed -n 's/.*<testsuite [^>]*failures="\([0-9]*\)".*/\1/p' "$x")
echo "report: $t tests, $f failures"
sed -n 's|.*<testcase [^>]*name="\([^"]*\)"><failure message="\([^"]*\)".*|report: failed \1: \2|p' "$x"
[ "$f" -eq 0 ]
SHEOF

cat > tools/upload.sh <<'SHEOF'
#!/bin/sh
# What the upload action does, in the three calls it makes: create a
# container for the artifact, put each file into it, finalise with the total
# size. The address and the credential come from the variables the runner
# exports, and the credential is never printed.
set -u
name=${1:?artifact name}
shift
base="${ACTIONS_RUNTIME_URL}_apis/pipelines/workflows/${GITHUB_RUN_ID}/artifacts"
auth="Authorization: Bearer ${ACTIONS_RUNTIME_TOKEN}"
c=$(curl -sS -X POST "$base?api-version=6.0-preview" -H "$auth" \
	-H "Content-Type: application/json" \
	-d "{\"Type\":\"actions_storage\",\"Name\":\"$name\"}")
url=$(printf '%s' "$c" | sed -n 's/.*"fileContainerResourceUrl":"\([^"]*\)".*/\1/p')
[ -n "$url" ] || { echo "upload: no container in the reply"; exit 1; }
echo "upload: container for $name on run ${GITHUB_RUN_ID}"
total=0
for f in "$@"; do
	[ -f "$f" ] || { echo "upload: no file at $f"; exit 1; }
	b=$(basename "$f")
	size=$(wc -c < "$f")
	curl -sS -X PUT "$url?itemPath=$name%2F$b" -H "$auth" \
		-H "Content-Type: application/octet-stream" \
		-H "Content-Range: bytes 0-$((size - 1))/$size" \
		--data-binary "@$f" > /dev/null
	echo "upload: sent $b, $size bytes"
	total=$((total + size))
done
curl -sS -X PATCH "$base?api-version=6.0-preview&artifactName=$name" -H "$auth" \
	-H "Content-Type: application/json" -d "{\"Size\":$total}" > /dev/null
echo "upload: finalised $name, $total bytes"
SHEOF

cat > tools/pr-record.sh <<'SHEOF'
#!/bin/sh
# Writes the record for a pull request: the commit that was tested, what the
# suite found, the coverage against the threshold, and where the uploaded
# reports are with their checksums.
set -u
cd "$(dirname "$0")/.." || exit 2
num=${1:?pull request number}
art=${2:?directory the artifacts were uploaded to}
out=${3:-../pr}
x=reports/junit.xml
[ -f "$x" ] || { echo "record: no report at $x"; exit 2; }
sha=$(git rev-parse HEAD)
t=$(sed -n 's/.*<testsuite [^>]*tests="\([0-9]*\)".*/\1/p' "$x")
f=$(sed -n 's/.*<testsuite [^>]*failures="\([0-9]*\)".*/\1/p' "$x")
cov=$(sed -n 's/^coverage: [0-9]* of [0-9]* functions, \([0-9]*\)%$/\1/p' reports/coverage.txt)
want=$(sed -n 's/^coverage //p' tools/thresholds.txt)
if [ "$f" -eq 0 ] && [ "$cov" -ge "$want" ]; then concl=success; else concl=failure; fi
files=$(cd "$art" && find . -type f | sed 's|^\./||' | sort)
[ -n "$files" ] || { echo "record: nothing was uploaded to $art"; exit 2; }
sums=$(cd "$art" && sha256sum $files |
	jq -R -s 'split("\n") | map(select(length > 0)) | map(split("  ")) | map({path: .[1], sha256: .[0]})')
mkdir -p "$out"
jq -n --argjson num "$num" --arg sha "$sha" --argjson tests "$t" --argjson failures "$f" \
	--argjson coverage "$cov" --argjson threshold "$want" --arg conclusion "$concl" \
	--argjson reports "$sums" \
	'{pull_request: $num, sha: $sha, suite: {tests: $tests, failures: $failures}, coverage: {measured: $coverage, threshold: $threshold}, reports: $reports, conclusion: $conclusion}' \
	> "$out/$num.json"
echo "record: wrote $out/$num.json for $sha, $concl"
SHEOF

cat > tools/pr-read.sh <<'SHEOF'
#!/bin/sh
# Reads a pull request record and says in one line whether it may be merged,
# then names every report it points at.
set -u
cd "$(dirname "$0")/.." || exit 2
j=${1:?record}
jq -r '"verdict: pull request \(.pull_request) on \(.sha[0:7]) is \(.conclusion), \(.suite.failures) failures, coverage \(.coverage.measured)% against \(.coverage.threshold)%"' "$j"
jq -r '.reports[] | "evidence: \(.path) \(.sha256[0:12])"' "$j"
[ "$(jq -r .conclusion "$j")" = success ]
SHEOF

cat > tools/contract.sh <<'SHEOF'
#!/bin/sh
# Every line of cases.txt is a coverage number, a threshold and the verdict
# the rule must reach. The rule is a tool with its paths as arguments, so the
# table can ask about reports no run ever produced.
set -u
cd "$(dirname "$0")/.." || exit 2
d=$(mktemp -d)
ok=0
all=0
while read -r got want verdict; do
	case "${got:-}" in
	'' | '#'*) continue ;;
	esac
	all=$((all + 1))
	printf 'coverage: %s of 100 functions, %s%%\n' "$got" "$got" > "$d/cov.txt"
	printf 'coverage %s\n' "$want" > "$d/th.txt"
	if sh tools/threshold.sh "$d/cov.txt" "$d/th.txt" > /dev/null 2>&1; then r=pass; else r=fail; fi
	if [ "$r" = "$verdict" ]; then
		ok=$((ok + 1))
	else
		echo "disagrees: $got against $want wanted $verdict got $r"
	fi
done < tools/cases.txt
rm -rf "${d:?}"
echo "$ok of $all as the table says"
[ "$ok" = "$all" ]
SHEOF

cat > tools/thresholds.txt <<'EOF'
coverage 80
EOF

cat > tools/cases.txt <<'EOF'
80 80 pass
79 80 fail
100 80 pass
0 80 fail
100 100 pass
EOF

cat > .github/workflows/ci.yml <<'EOF'
name: ci
on: [push, pull_request]
jobs:
  test:
    runs-on: ubuntu-latest
    outputs:
      workspace: ${{ steps.where.outputs.dir }}
    steps:
      - id: where
        name: where this ran
        run: echo "dir=$GITHUB_WORKSPACE" >> "$GITHUB_OUTPUT"
      - name: the suite
        run: sh tools/suite.sh
      - name: the coverage threshold
        run: sh tools/threshold.sh
  publish:
    needs: test
    if: always()
    runs-on: self-hosted
    steps:
      - name: upload the reports
        run: |
          W='${{ needs.test.outputs.workspace }}'
          echo "the reports are in $W"
          sh "$W/tools/upload.sh" reports "$W/reports/junit.xml" "$W/reports/coverage.txt"
EOF

chmod +x tools/*.sh tests/*.sh fixtures/*.sh src/lib.sh

git add -A
git -c user.name="J Lerner" -c user.email="jl@example.invalid" commit -qm "the reporting lab"
