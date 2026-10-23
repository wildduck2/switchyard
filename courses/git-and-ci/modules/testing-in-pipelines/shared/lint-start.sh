: "${LINT_DIR:=/home/learner/lab/testing-in-pipelines/linting}"

if [ -d "$LINT_DIR" ]; then exit 0; fi

mkdir -p "$LINT_DIR"
cd "$LINT_DIR"

git init -q --bare -b main origin.git

cat > origin.git/hooks/pre-receive <<'HEOF'
#!/bin/sh
# The same checks the workflow runs, over the commit arriving, in a
# repository that has no working tree: the pushed tree is extracted where it
# stands and checked there.
set -u
zero=0000000000000000000000000000000000000000
status=0
while read -r old new ref; do
	[ "$ref" = "refs/heads/main" ] || continue
	[ "$new" = "$zero" ] && continue
	tmp=$(mktemp -d)
	git archive "$new" | tar -x -C "$tmp"
	if sh "$tmp/tools/checks.sh" > "$tmp/out" 2>&1; then
		sed -n 's/^checks: /server: /p' "$tmp/out"
	else
		sed -n 's/^would reformat /server: unformatted /p' "$tmp/out"
		sed -n 's/^lints: /server: /p' "$tmp/out"
		sed -n 's/^checks: /server: /p' "$tmp/out"
		echo "server: refusing $new"
		status=1
	fi
	rm -rf "${tmp:?}"
done
exit $status
HEOF
chmod +x origin.git/hooks/pre-receive

git init -q -b main work
cd work
git config set user.name "J Lerner"
git config set user.email "jl@example.invalid"
git remote add origin "$LINT_DIR/origin.git"
mkdir -p .github/workflows src tests tools hooks fixtures/bad

cat > .gitignore <<'EOF'
*.log
EOF

cat > tools/fmt.sh <<'SHEOF'
#!/bin/sh
# The project's formatter. Three rules, and no opinions beyond them: no
# trailing whitespace, indentation with tabs, and one newline at the end.
set -u
mode=--check
case "${1:-}" in
--check | --write)
	mode=$1
	shift
	;;
esac
bad=0
for f in "$@"; do
	[ -f "$f" ] || continue
	off=no
	grep -qE '[[:space:]]+$' "$f" && off=yes
	grep -qE '^ ' "$f" && off=yes
	if [ -s "$f" ]; then
		[ "$(tail -c 1 "$f" | wc -l)" -eq 0 ] && off=yes
		[ -z "$(tail -n 1 "$f")" ] && off=yes
	fi
	if [ "$off" = no ]; then
		continue
	fi
	if [ "$mode" = --check ]; then
		echo "would reformat $f"
		bad=$((bad + 1))
		continue
	fi
	tmp=$(mktemp)
	sed -E -e 's/[[:space:]]+$//' -e ':a' -e 's/^(\t*)    /\1\t/' -e 'ta' "$f" > "$tmp"
	awk '{ line[NR] = $0 } END { last = NR; while (last > 0 && line[last] == "") last--; for (i = 1; i <= last; i++) print line[i] }' "$tmp" > "$f"
	rm -f "$tmp"
	echo "reformatted $f"
done
[ "$bad" -eq 0 ]
SHEOF

cat > tools/lint.sh <<'SHEOF'
#!/bin/sh
# The project's shell linter. Five rules, each with a tag, each a thing that
# has gone wrong in somebody's deployment script.
set -u
found=$(mktemp)
for f in "$@"; do
	[ -f "$f" ] || continue
	if [ "$(head -n 1 "$f")" != "#!/bin/sh" ]; then
		echo "lints: $f:1: the first line is not a POSIX shell shebang [noshebang]" >> "$found"
	fi
	if ! grep -qE '^set -[a-z]*u' "$f"; then
		echo "lints: $f:1: nothing sets the unset-variable option [nosetu]" >> "$found"
	fi
	grep -nE '\[[^]]+ == ' "$f" | cut -d: -f1 | while read -r n; do
		echo "lints: $f:$n: a double equals inside test brackets is not portable [bashism]" >> "$found"
	done
	grep -nE 'echo[[:space:]]+-' "$f" | cut -d: -f1 | while read -r n; do
		echo "lints: $f:$n: echo with an option is not portable, use printf [echoe]" >> "$found"
	done
	grep -nE '/tmp/[A-Za-z0-9._-]' "$f" | cut -d: -f1 | while read -r n; do
		echo "lints: $f:$n: a fixed path under the temporary directory, use mktemp [tmpfile]" >> "$found"
	done
done
sort "$found"
n=$(grep -c '^lints: ' "$found" || true)
rm -f "${found:?}"
[ "$n" -eq 0 ]
SHEOF

cat > tools/checks.sh <<'SHEOF'
#!/bin/sh
# One entry point, run in three places: by the workflow, by the commit hook
# and by the server. Everything it needs is in the tree it is standing in.
set -u
cd "$(dirname "$0")/.." || exit 2
files=$(find src tests tools -name '*.sh' | sort; find hooks -type f | sort)
out=$(mktemp -d)
sh tools/fmt.sh --check $files > "$out/fmt" 2>&1
sh tools/lint.sh $files > "$out/lint" 2>&1
actionlint .github/workflows/*.yml > "$out/al" 2>&1
nf=$(grep -c '^would reformat ' "$out/fmt" || true)
nl=$(grep -c '^lints: ' "$out/lint" || true)
na=$(grep -c '^\.github/' "$out/al" || true)
cat "$out/fmt" "$out/lint" "$out/al"
echo "checks: $nf unformatted, $nl problems, $na workflow errors"
rm -rf "${out:?}"
[ "$nf" -eq 0 ] && [ "$nl" -eq 0 ] && [ "$na" -eq 0 ]
SHEOF

cat > tools/rules.sh <<'SHEOF'
#!/bin/sh
# Every line of cases.txt names a fixture and the one rule it breaks. A
# linter whose rules are never exercised is a linter that has stopped
# working without telling anybody.
set -u
D=$(cd "$(dirname "$0")/.." && pwd)
cd "$D" || exit 2
ok=0
all=0
while read -r file tag; do
	case "${file:-}" in
	'' | '#'*) continue ;;
	esac
	all=$((all + 1))
	got=$(sh tools/lint.sh "$file" | sed -n 's/.*\[\([a-z]*\)\]$/\1/p' | sort -u | tr '\n' ' ' | xargs)
	if [ "$got" = "$tag" ]; then
		ok=$((ok + 1))
	else
		echo "disagrees: $file wanted $tag got ${got:-nothing}"
	fi
done < tools/cases.txt
echo "$ok of $all rules still fire"
[ "$ok" = "$all" ]
SHEOF

cat > tools/cases.txt <<'EOF'
fixtures/bad/noshebang.sh noshebang
fixtures/bad/nosetu.sh nosetu
fixtures/bad/bashism.sh bashism
fixtures/bad/echoe.sh echoe
fixtures/bad/tmpfile.sh tmpfile
EOF

cat > hooks/pre-commit <<'SHEOF'
#!/bin/sh
# Runs the project's own checks over what is about to be committed. The
# index is read as a tree and extracted elsewhere, so the working tree is
# neither consulted nor disturbed.
set -u
tree=$(git write-tree) || exit 1
tmp=$(mktemp -d)
git archive "$tree" | tar -x -C "$tmp"
if sh "$tmp/tools/checks.sh" > "$tmp/out" 2>&1; then
	sed -n 's/^checks: /pre-commit: /p' "$tmp/out"
	rm -rf "${tmp:?}"
	exit 0
fi
grep -E '^(would reformat |lints: |checks: )' "$tmp/out" |
	sed -e 's/^would reformat /unformatted /' -e 's/^lints: //' -e 's/^checks: //' -e 's/^/pre-commit: /'
echo "pre-commit: refusing; run sh tools/fmt.sh --write on the files named and fix the rest"
rm -rf "${tmp:?}"
exit 1
SHEOF

cat > src/deploy.sh <<'SHEOF'
#!/bin/sh
# Writes a release marker, which is as much deploying as this lab needs.
set -u
release=${1:-none}
dir=${2:-releases}
if [ "$release" = none ]; then
	echo "deploy: nothing to do"
	exit 0
fi
mkdir -p "$dir"
printf '%s\n' "$release" > "$dir/current"
echo "deploy: wrote $release"
SHEOF

# Four problems on purpose: no option set, a non-portable echo, a fixed
# temporary path, and four-space indentation with trailing whitespace.
printf '%s\n' '#!/bin/sh' > src/backup.sh
printf '%s\n' '# Copies the release marker somewhere safe.' >> src/backup.sh
printf '%s\n' 'dir=${1:-releases}' >> src/backup.sh
printf '%s\n' 'if [ -f "$dir/current" ]; then   ' >> src/backup.sh
printf '%s\n' '    cp "$dir/current" /tmp/backup.marker' >> src/backup.sh
printf '%s\n' '    echo -e "backup: kept\t$dir/current"' >> src/backup.sh
printf '%s\n' 'else' >> src/backup.sh
printf '%s\n' '    echo "backup: nothing to keep"' >> src/backup.sh
printf '%s\n' 'fi' >> src/backup.sh

cat > tests/run.sh <<'SHEOF'
#!/bin/sh
# The suite: deploy into a scratch directory and read the marker back.
set -u
work=$(mktemp -d)
sh src/deploy.sh v1 "$work/releases" > /dev/null
if [ "$(cat "$work/releases/current")" = v1 ]; then
	echo "suite: the marker case passed"
else
	echo "suite: the marker case failed"
	rm -rf "${work:?}"
	exit 1
fi
rm -rf "${work:?}"
echo "suite: all cases passed"
SHEOF

cat > .github/workflows/ci.yml <<'EOF'
name: ci
on: [push, pull_request]
jobs:
  lint:
    runs-on: ubuntu-latest
    steps:
      - name: the project's own checks
        run: sh tools/checks.sh
  test:
    runs-on: ubuntu-latest
    steps:
      - name: the suite
        run: sh tests/run.sh
EOF

printf '%s\n' 'echo "no shebang at all"' > fixtures/bad/noshebang.sh
printf '%s\n' 'set -u' >> fixtures/bad/noshebang.sh

printf '%s\n' '#!/bin/sh' > fixtures/bad/nosetu.sh
printf '%s\n' 'echo "no option is set"' >> fixtures/bad/nosetu.sh

printf '%s\n' '#!/bin/sh' > fixtures/bad/bashism.sh
printf '%s\n' 'set -u' >> fixtures/bad/bashism.sh
printf '%s\n' 'if [ "$1" == yes ]; then echo "double equals"; fi' >> fixtures/bad/bashism.sh

printf '%s\n' '#!/bin/sh' > fixtures/bad/echoe.sh
printf '%s\n' 'set -u' >> fixtures/bad/echoe.sh
printf '%s\n' 'echo -e "a tab\there"' >> fixtures/bad/echoe.sh

printf '%s\n' '#!/bin/sh' > fixtures/bad/tmpfile.sh
printf '%s\n' 'set -u' >> fixtures/bad/tmpfile.sh
printf '%s\n' 'echo keeping > /tmp/fixed.name' >> fixtures/bad/tmpfile.sh

chmod +x tools/*.sh hooks/pre-commit src/*.sh tests/run.sh

git add -A
git -c user.name="J Lerner" -c user.email="jl@example.invalid" commit -qm "the linting lab"
