#!/bin/sh
# A repository whose one workflow has six jobs and a dependency graph:
# lint, then unit and style together, then build, then publish and report.
set -eu
: "${PIPE_DIR:=/home/learner/lab/ci-fundamentals/pipeline}"
if [ -d "$PIPE_DIR" ]; then exit 0; fi

mkdir -p "$PIPE_DIR"
cd "$PIPE_DIR"
mkdir -p records times

export GIT_AUTHOR_NAME="J Lerner" GIT_AUTHOR_EMAIL="jl@example.invalid"
export GIT_COMMITTER_NAME="J Lerner" GIT_COMMITTER_EMAIL="jl@example.invalid"
export GIT_AUTHOR_DATE="2026-09-12T09:00:00+0000" GIT_COMMITTER_DATE="2026-09-12T09:00:00+0000"

git init -q -b main work
cd work
git config set user.name "J Lerner"
git config set user.email "jl@example.invalid"

printf 'alpha\nbeta\ngamma\n' > core.txt

mkdir -p tools .github/workflows

cat > tools/lint.sh <<'EOF'
#!/bin/sh
# Refuses a line that ends in a space.
set -eu
if grep -n ' $' core.txt; then
	echo "core.txt has a line that ends in a space"
	exit 1
fi
echo "core.txt is tidy"
EOF

cat > tools/unit.sh <<'EOF'
#!/bin/sh
# Refuses a core.txt that is not three lines long.
set -eu
n=$(wc -l < core.txt)
if [ "$n" -ne 3 ]; then
	echo "core.txt has $n lines, expected 3"
	exit 1
fi
echo "core.txt is three lines"
EOF

cat > tools/style.sh <<'EOF'
#!/bin/sh
# Refuses a line that starts with a capital.
set -eu
if grep -n '^[A-Z]' core.txt; then
	echo "core.txt has a line that starts with a capital"
	exit 1
fi
echo "core.txt is lower case"
EOF

cat > tools/overlap.sh <<'EOF'
#!/bin/sh
# Did the two jobs of the second stage run at the same time?
# Two intervals overlap when each one starts before the other ends.
set -eu
d=$1
us=$(cat "$d/unit.start"); ue=$(cat "$d/unit.end")
ss=$(cat "$d/style.start"); se=$(cat "$d/style.end")
if [ "$us" -lt "$se" ] && [ "$ss" -lt "$ue" ]; then
	echo "overlapped"
else
	echo "one at a time"
fi
EOF

chmod +x tools/lint.sh tools/unit.sh tools/style.sh tools/overlap.sh

cat > .github/workflows/pipe.yml <<'EOF'
name: pipe
on: [push, pull_request]
jobs:
  lint:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - run: 'rm -f $LAB/ran.txt $LAB/records/*.txt; rm -f $LAB/times/*'
      - run: 'echo lint >> $LAB/ran.txt'
      - run: 'sh tools/lint.sh'

  unit:
    needs: lint
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - run: 'date +%s%N > $LAB/times/unit.start; sleep 0.3; date +%s%N > $LAB/times/unit.end'
      - run: 'echo unit >> $LAB/ran.txt'
      - run: 'sh tools/unit.sh'

  style:
    needs: lint
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - run: 'date +%s%N > $LAB/times/style.start; sleep 0.3; date +%s%N > $LAB/times/style.end'
      - run: 'echo style >> $LAB/ran.txt'
      - run: 'sh tools/style.sh'

  build:
    needs: [unit, style]
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - run: 'echo build >> $LAB/ran.txt'
      - run: 'sha256sum core.txt | cut -c1-16 > $LAB/records/build.txt'

  publish:
    needs: build
    if: github.ref == 'refs/heads/release'
    runs-on: ubuntu-latest
    steps:
      - run: 'echo publish >> $LAB/ran.txt'
      - run: 'echo "published from ${{ github.ref }}" | tee $LAB/records/publish.txt'

  report:
    needs: [unit, style, build]
    if: always()
    runs-on: ubuntu-latest
    steps:
      - run: 'echo report >> $LAB/ran.txt'
      - run: 'echo "unit=${{ needs.unit.result }} style=${{ needs.style.result }} build=${{ needs.build.result }}" | tee $LAB/records/report.txt'
EOF

printf 'LAB=%s\n' "$PIPE_DIR" > .env
printf '.env\n' > .gitignore

git add -A
git commit -q -m "the first import"

if [ -n "${PIPE_CAPITAL:-}" ]; then
	printf 'alpha\nBeta\ngamma\n' > core.txt
	git commit -q -am "a capital on line two"
fi
