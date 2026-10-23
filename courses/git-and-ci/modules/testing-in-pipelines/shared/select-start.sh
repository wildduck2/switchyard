: "${SELECT_DIR:=/home/learner/lab/testing-in-pipelines/selecting}"

if [ -d "$SELECT_DIR" ]; then exit 0; fi

mkdir -p "$SELECT_DIR"
cd "$SELECT_DIR"

git init -q -b main work
cd work
git config set user.name "J Lerner"
git config set user.email "jl@example.invalid"
mkdir -p .github/workflows src tests tools docs

cat > .gitignore <<'EOF'
*.log
EOF

cat > src/core.sh <<'SHEOF'
#!/bin/sh
# The shared part: where releases live, and what the marker inside one is
# called. The other two source this, which is the whole reason the manifest
# sends a change here to every suite.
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
	m=$(marker_path "${1:-}")
	c=0
	[ -f "$m" ] && c=1
	printf 'dir %s, marker %s\n' "$d" "$c"
}
SHEOF

cat > src/cli.sh <<'SHEOF'
#!/bin/sh
# A dispatcher: one command name in, one of the library's answers out.
set -u
. ./src/core.sh

dispatch() {
	case "${1:-}" in
	where) release_dir "${2:-}" ;;
	marker) marker_path "${2:-}" ;;
	*)
		echo "no such command: ${1:-}"
		return 2
		;;
	esac
}
SHEOF

cat > tests/t-core.sh <<'SHEOF'
#!/bin/sh
# The two answers the shared part gives.
set -u
. ./src/core.sh
got=$(release_dir)
[ "$got" = releases ] || { echo "wanted releases, got $got"; exit 1; }
got=$(marker_path /srv)
[ "$got" = /srv/current ] || { echo "wanted /srv/current, got $got"; exit 1; }
SHEOF

cat > tests/t-report.sh <<'SHEOF'
#!/bin/sh
# The summary, with and without a marker in place.
set -u
. ./src/core.sh
. ./src/report.sh
w=$(mktemp -d)
mkdir -p "$w/releases"
got=$(summarise "$w/releases")
[ "$got" = "dir $w/releases, marker 0" ] || { echo "wanted marker 0, got $got"; rm -rf "${w:?}"; exit 1; }
printf 'v1\n' > "$w/releases/current"
got=$(summarise "$w/releases")
[ "$got" = "dir $w/releases, marker 1" ] || { echo "wanted marker 1, got $got"; rm -rf "${w:?}"; exit 1; }
rm -rf "${w:?}"
SHEOF

cat > tests/t-cli.sh <<'SHEOF'
#!/bin/sh
# The dispatcher: two names it knows and one it does not.
set -u
. ./src/core.sh
. ./src/cli.sh
got=$(dispatch where)
[ "$got" = releases ] || { echo "wanted releases, got $got"; exit 1; }
got=$(dispatch marker /srv)
[ "$got" = /srv/current ] || { echo "wanted /srv/current, got $got"; exit 1; }
if dispatch nonsense > /dev/null 2>&1; then
	echo "an unknown command succeeded"
	exit 1
fi
SHEOF

cat > docs/guide.md <<'EOF'
# The guide

Releases live in a directory, and the directory holds a marker naming the
release that is current. Nothing in this file is executed by anything.
EOF

cat > tools/deps.txt <<'EOF'
# One rule per line: a path pattern, then what a change to a matching path
# selects. The first matching rule wins, so the specific patterns come
# first. ALL is every test, NONE is no test, SELF is the changed file
# itself. A path no rule matches selects every test.
docs/*		NONE
*.md		NONE
src/core.sh	tests/t-core.sh tests/t-report.sh tests/t-cli.sh
src/report.sh	tests/t-report.sh
src/cli.sh	tests/t-cli.sh
tests/t-*.sh	SELF
tools/*		ALL
.github/*	ALL
EOF

cat > tools/changed.sh <<'SHEOF'
#!/bin/sh
# Prints the paths a branch changed, measured from the point it forked off
# rather than from wherever the other branch has got to since.
set -u
cd "$(dirname "$0")/.." || exit 2
base=${1:?base ref}
head=${2:-HEAD}
git diff --name-only --merge-base "$base" "$head"
SHEOF

cat > tools/select.sh <<'SHEOF'
#!/bin/sh
# Reads changed paths on standard input, one per line, and prints the tests
# they select. Every path gets a line saying what it selected, and a path no
# rule matches selects every test, because a selector that has to guess must
# guess in the direction that cannot lose a failure.
set -u
cd "$(dirname "$0")/.." || exit 2
rules=${SELECT_DEPS:-tools/deps.txt}
all=$(find tests -name 't-*.sh' | sort)
picked=$(mktemp)
while IFS= read -r p; do
	[ -n "$p" ] || continue
	targets=
	while read -r glob rest; do
		case "${glob:-}" in '' | '#'*) continue ;; esac
		case "$p" in
		$glob)
			targets=$rest
			break
			;;
		esac
	done < "$rules"
	if [ -z "$targets" ]; then
		echo "select: $p matches no rule, so every test runs"
		printf '%s\n' "$all" >> "$picked"
	elif [ "$targets" = ALL ]; then
		echo "select: $p selects every test"
		printf '%s\n' "$all" >> "$picked"
	elif [ "$targets" = NONE ]; then
		echo "select: $p selects nothing"
	elif [ "$targets" = SELF ]; then
		echo "select: $p selects itself"
		printf '%s\n' "$p" >> "$picked"
	else
		echo "select: $p selects $targets"
		printf '%s\n' $targets >> "$picked"
	fi
done
sed '/^$/d' "$picked" | sort -u > "$picked.u"
sed 's/^/run /' "$picked.u"
echo "select: $(wc -l < "$picked.u" | tr -d ' ') of $(printf '%s\n' "$all" | wc -l | tr -d ' ') tests"
rm -f "$picked" "$picked.u"
SHEOF

cat > tools/suite.sh <<'SHEOF'
#!/bin/sh
# Runs the tests it is given, or every test when it is given none, and says
# plainly when the answer is that there was nothing to run.
set -u
cd "$(dirname "$0")/.." || exit 2
given=0
list=
if [ "${1:-}" = --only ]; then
	list=${2:-}
	given=1
	shift 2
fi
if [ "$given" = 1 ]; then
	files=$list
else
	files=$(find tests -name 't-*.sh' | sort)
fi
if [ -z "$files" ]; then
	echo "suite: nothing was selected, so nothing ran"
	exit 0
fi
n=0
f=0
for t in $files; do
	n=$((n + 1))
	if out=$(sh "$t" 2>&1); then
		echo "ok $(basename "$t")"
	else
		echo "not ok $(basename "$t")"
		printf '%s\n' "$out" | sed 's/^/    /'
		f=$((f + 1))
	fi
done
echo "suite: $n tests, $f failures"
[ "$f" -eq 0 ]
SHEOF

cat > tools/globals.sh <<'SHEOF'
#!/bin/sh
# The checks that run whatever changed. A selector decides which tests are
# worth running; it does not get to decide whether the project still parses
# or whether every source file says what interprets it.
set -u
cd "$(dirname "$0")/.." || exit 2
n=0
f=0

n=$((n + 1))
bad=0
for s in src/*.sh tests/t-*.sh tools/*.sh; do
	sh -n "$s" 2>/dev/null || { echo "globals: $s does not parse"; bad=1; }
done
if [ "$bad" = 0 ]; then
	echo "globals: every script parses"
else
	f=$((f + 1))
fi

n=$((n + 1))
bad=0
for s in src/*.sh; do
	head -n 1 "$s" | grep -qx '#!/bin/sh' || { echo "globals: $s does not say what runs it"; bad=1; }
done
if [ "$bad" = 0 ]; then
	echo "globals: every source file says what runs it"
else
	f=$((f + 1))
fi

echo "globals: $n checks, $f failures"
[ "$f" -eq 0 ]
SHEOF

cat > tools/contract.sh <<'SHEOF'
#!/bin/sh
# Every row of cases.txt is a changed path and the tests it has to select.
# The selector is what the pipeline's judgement about what to run rests on,
# so it gets a table of its own.
set -u
cd "$(dirname "$0")/.." || exit 2
ok=0
all=0
while read -r p want; do
	case "${p:-}" in '' | '#'*) continue ;; esac
	all=$((all + 1))
	got=$(printf '%s\n' "$p" | sh tools/select.sh | sed -n 's/^run //p' | sed 's|.*/||' | sort | paste -sd, -)
	[ -n "$got" ] || got=none
	if [ "$got" = "$want" ]; then
		ok=$((ok + 1))
	else
		echo "disagrees: $p wanted $want got $got"
	fi
done < tools/cases.txt
echo "$ok of $all as the table says"
[ "$ok" = "$all" ]
SHEOF

cat > tools/cases.txt <<'EOF'
docs/guide.md none
src/report.sh t-report.sh
src/cli.sh t-cli.sh
src/core.sh t-cli.sh,t-core.sh,t-report.sh
tests/t-cli.sh t-cli.sh
Makefile t-cli.sh,t-core.sh,t-report.sh
EOF

cat > .github/workflows/ci.yml <<'EOF'
name: ci
on: [push, pull_request]
jobs:
  select:
    runs-on: self-hosted
    outputs:
      tests: ${{ steps.pick.outputs.tests }}
      count: ${{ steps.pick.outputs.count }}
    steps:
      - id: pick
        name: the selection
        run: |
          cd "$REPO"
          sh tools/changed.sh "${BASE:-main}" HEAD > ../changed.txt
          sh tools/select.sh < ../changed.txt > ../selected.txt
          cat ../selected.txt
          t=$(sed -n 's/^run //p' ../selected.txt | tr '\n' ' ')
          echo "tests=$t" >> "$GITHUB_OUTPUT"
          sed -n 's/^run //p' ../selected.txt | wc -l | tr -d ' ' | sed 's/^/count=/' >> "$GITHUB_OUTPUT"
  test:
    needs: select
    runs-on: ubuntu-latest
    steps:
      - name: the selected tests
        run: sh tools/suite.sh --only "${{ needs.select.outputs.tests }}"
  globals:
    runs-on: self-hosted
    steps:
      - name: the checks that always run
        run: cd "$REPO" && sh tools/globals.sh
EOF

cat > .github/workflows/skip.yml <<'EOF'
name: skip
on: [push, pull_request]
jobs:
  select:
    runs-on: self-hosted
    outputs:
      tests: ${{ steps.pick.outputs.tests }}
      count: ${{ steps.pick.outputs.count }}
    steps:
      - id: pick
        name: the selection
        run: |
          cd "$REPO"
          sh tools/changed.sh "${BASE:-main}" HEAD > ../changed.txt
          sh tools/select.sh < ../changed.txt > ../selected.txt
          t=$(sed -n 's/^run //p' ../selected.txt | tr '\n' ' ')
          echo "tests=$t" >> "$GITHUB_OUTPUT"
          sed -n 's/^run //p' ../selected.txt | wc -l | tr -d ' ' | sed 's/^/count=/' >> "$GITHUB_OUTPUT"
  test:
    needs: select
    if: needs.select.outputs.count != '0'
    runs-on: ubuntu-latest
    steps:
      - name: the selected tests
        run: sh tools/suite.sh --only "${{ needs.select.outputs.tests }}"
  globals:
    runs-on: self-hosted
    steps:
      - name: the checks that always run
        run: cd "$REPO" && sh tools/globals.sh
EOF

chmod +x tools/*.sh src/*.sh tests/*.sh

git add -A
git commit -qm "the project, its tests and the manifest that joins them"
