: "${FAST_DIR:=/home/learner/lab/testing-in-pipelines/timing}"

if [ -d "$FAST_DIR" ]; then exit 0; fi

mkdir -p "$FAST_DIR"
cd "$FAST_DIR"

git init -q -b main work
cd work
git config set user.name "J Lerner"
git config set user.email "jl@example.invalid"
mkdir -p .github/workflows src tests tools fixtures

cat > .gitignore <<'EOF'
*.log
.flake-count
releases/
.rv-*
EOF

cat > src/lib.sh <<'SHEOF'
#!/bin/sh
# The library under test. Two of its operations wait for something that is
# not there in this lab, which is why two of the tests are slow.
set -u

release_dir() {
	printf '%s\n' "${1:-releases}"
}

write_marker() {
	d=$(release_dir "${2:-}")
	mkdir -p "$d"
	printf '%s\n' "$1" > "$d/current"
}

read_marker() {
	d=$(release_dir "${1:-}")
	[ -f "$d/current" ] || return 1
	cat "$d/current"
}

wait_for_marker() {
	d=$(release_dir "${2:-}")
	i=0
	while [ "$i" -lt "${1:-20}" ]; do
		[ -f "$d/current" ] && { cat "$d/current"; return 0; }
		i=$((i + 1))
		sleep 0.1
	done
	return 1
}
SHEOF

cat > tests/t-quick1.sh <<'SHEOF'
#!/bin/sh
# The default directory.
set -u
. ./src/lib.sh
got=$(release_dir)
[ "$got" = releases ] || { echo "wanted releases, got $got"; exit 1; }
SHEOF

cat > tests/t-quick2.sh <<'SHEOF'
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

cat > tests/t-quick3.sh <<'SHEOF'
#!/bin/sh
# Reading a marker that is not there fails.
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

cat > tests/t-slow1.sh <<'SHEOF'
#!/bin/sh
# Waiting for a marker that never arrives: the timeout, in full.
set -u
. ./src/lib.sh
w=$(mktemp -d)
if wait_for_marker 20 "$w/releases" > /dev/null 2>&1; then
	rm -rf "${w:?}"
	echo "waiting for an absent marker succeeded"
	exit 1
fi
rm -rf "${w:?}"
SHEOF

cat > tests/t-slow2.sh <<'SHEOF'
#!/bin/sh
# Waiting for a marker that arrives late, written by a background shell.
set -u
. ./src/lib.sh
w=$(mktemp -d)
mkdir -p "$w/releases"
(sleep 2; printf 'v9\n' > "$w/releases/current") &
got=$(wait_for_marker 40 "$w/releases")
wait
rm -rf "${w:?}"
[ "$got" = v9 ] || { echo "wanted v9, got $got"; exit 1; }
SHEOF

cat > fixtures/t-flaky.sh <<'SHEOF'
#!/bin/sh
# A test that fails every other time it is run. A real flake is timing or
# ordering; this one counts, so that a lesson can measure it.
set -u
s=${FLAKE_STATE:-.flake-count}
n=0
[ -f "$s" ] && n=$(cat "$s")
n=$((n + 1))
echo "$n" > "$s"
if [ $((n % 2)) = 1 ]; then
	echo "the marker service was not ready on attempt $n"
	exit 1
fi
SHEOF

cat > fixtures/t-broken.sh <<'SHEOF'
#!/bin/sh
# A test that fails every time, because the thing it tests is wrong.
set -u
. ./src/lib.sh
got=$(release_dir)
[ "$got" = publishes ] || { echo "wanted publishes, got $got"; exit 1; }
SHEOF

cat > fixtures/t-marker1.sh <<'SHEOF'
#!/bin/sh
# Writes its own value where the whole checkout can see it, then reads it
# back. Correct on its own, and correct beside every test that leaves that
# path alone. The wait is scaffolding: when the suite is sharded it holds
# this test until its twin has started, so the race happens on every run
# instead of one run in fifty.
set -u
. ./src/lib.sh
mine=v1
if [ -n "${SHARD:-}" ]; then
	printf 'here\n' > .rv-1
	i=0
	while [ ! -f .rv-2 ] && [ "$i" -lt 30 ]; do
		i=$((i + 1))
		sleep 0.1
	done
fi
write_marker "$mine" releases
sleep 3
got=$(read_marker releases)
rm -f .rv-1
[ "$got" = "$mine" ] || { echo "wanted $mine in the shared marker, got $got"; exit 1; }
SHEOF

cat > fixtures/t-marker2.sh <<'SHEOF'
#!/bin/sh
# The twin of the test above, writing its own value to the same path.
set -u
. ./src/lib.sh
mine=v2
if [ -n "${SHARD:-}" ]; then
	printf 'here\n' > .rv-2
	i=0
	while [ ! -f .rv-1 ] && [ "$i" -lt 30 ]; do
		i=$((i + 1))
		sleep 0.1
	done
fi
write_marker "$mine" releases
sleep 3
got=$(read_marker releases)
rm -f .rv-2
[ "$got" = "$mine" ] || { echo "wanted $mine in the shared marker, got $got"; exit 1; }
SHEOF

cat > tools/suite.sh <<'SHEOF'
#!/bin/sh
# Runs the test files, or one shard of them, and keeps quarantined failures
# out of the count that decides the exit status.
set -u
cd "$(dirname "$0")/.." || exit 2
shard=
if [ "${1:-}" = --shard ]; then
	shard=$2
	shift 2
fi
files=$(find tests -name 't-*.sh' | sort)
if [ -n "$shard" ]; then
	k=${shard%/*}
	m=${shard#*/}
	files=$(printf '%s\n' "$files" | awk -v k="$k" -v m="$m" 'NR % m == k % m')
	SHARD=$k
	export SHARD
	echo "suite: shard $k of $m"
fi
n=0
f=0
qn=0
for t in $files; do
	n=$((n + 1))
	name=$(basename "$t")
	if out=$(sh "$t" 2>&1); then
		echo "ok $name"
	elif grep -qx "$name" tools/quarantine.txt 2>/dev/null; then
		echo "flaky $name"
		printf '%s\n' "$out" | sed 's/^/    /'
		qn=$((qn + 1))
	else
		echo "not ok $name"
		printf '%s\n' "$out" | sed 's/^/    /'
		f=$((f + 1))
	fi
done
echo "suite: $n tests, $f failures, $qn quarantined"
[ "$f" -eq 0 ]
SHEOF

cat > tools/timings.py <<'PYEOF'
import re
import sys

# Every finished step in an act log carries the time it took in brackets.
LINE = re.compile(r"^\[([^\]]+)\].*- (Main .*) \[([0-9][^\]]*)\]$")
DUR = re.compile(r"^(?:(\d+)m)?([0-9.]+)(ms|m?s|.s)$")


def ms(text):
    m = DUR.match(text)
    if not m:
        return 0.0
    minutes, value, unit = m.groups()
    value = float(value)
    if unit == "ms":
        value = value
    elif unit == "s":
        value = value * 1000
    else:
        value = value / 1000
    if minutes:
        value += int(minutes) * 60000
    return value


def main():
    rows = []
    for line in open(sys.argv[1], errors="replace"):
        m = LINE.match(line.rstrip("\n"))
        if m:
            rows.append((m.group(1), m.group(2), ms(m.group(3))))
    if not rows:
        print("timings: no finished steps in the log")
        return 2
    order = []
    total = {}
    for job, step, value in rows:
        if job not in total:
            order.append(job)
            total[job] = 0.0
        total[job] += value
        print(f"timings: {job:14} {step:28} {value:8.0f}ms")
    for job in order:
        print(f"timings: {job:14} {'the whole job':28} {total[job]:8.0f}ms")
    longest = max(order, key=lambda j: total[j])
    print(f"timings: longest job {longest}, {total[longest]:.0f}ms")
    return 0


if __name__ == "__main__":
    sys.exit(main())
PYEOF

cat > tools/budget.sh <<'SHEOF'
#!/bin/sh
# Compares the longest job in a run against the budget the project keeps in
# a file. The longest job is the one that decides how long a pipeline takes.
set -u
cd "$(dirname "$0")/.." || exit 2
log=${1:?act log}
b=${2:-tools/budgets.txt}
want=$(sed -n 's/^longest //p' "$b")
got=$(python3 tools/timings.py "$log" | sed -n 's/^timings: longest job [^,]*, \([0-9]*\)ms$/\1/p')
[ -n "$got" ] || { echo "budget: nothing timed in $log"; exit 2; }
echo "budget: wanted $want ms or less, the longest job took $got ms"
if [ "$got" -gt "$want" ]; then
	echo "budget: over by $((got - want)) ms"
	exit 1
fi
SHEOF

cat > tools/classify.sh <<'SHEOF'
#!/bin/sh
# Runs one test several times and says whether it fails always, sometimes or
# never, because in a single run a flake and a regression look the same.
set -u
cd "$(dirname "$0")/.." || exit 2
t=${1:?test file}
k=${2:-4}
[ -f "$t" ] || { echo "classify: no test at $t"; exit 2; }
fails=0
i=0
while [ "$i" -lt "$k" ]; do
	i=$((i + 1))
	if sh "$t" > /dev/null 2>&1; then :; else fails=$((fails + 1)); fi
done
echo "classify: $(basename "$t") failed $fails of $k"
if [ "$fails" -eq 0 ]; then
	echo "verdict: never"
	exit 0
elif [ "$fails" -eq "$k" ]; then
	echo "verdict: always"
	exit 1
else
	echo "verdict: sometimes"
	exit 2
fi
SHEOF

cat > tools/retry.sh <<'SHEOF'
#!/bin/sh
# Runs a command until it succeeds, up to n times, and never lets a retried
# success look like a success.
set -u
n=${1:?attempts}
shift
i=0
while [ "$i" -lt "$n" ]; do
	i=$((i + 1))
	if "$@"; then
		if [ "$i" -gt 1 ]; then
			echo "retry: succeeded on attempt $i of $n, after $((i - 1)) failures"
		fi
		exit 0
	fi
	echo "retry: attempt $i of $n failed"
done
echo "retry: gave up after $n attempts"
exit 1
SHEOF

cat > tools/contract.sh <<'SHEOF'
#!/bin/sh
# Every line of cases.txt names a test, how many runs to give it and the
# verdict the classifier must reach. The flake's counter is kept out of the
# way, so the table measures the rule and not the order of the lesson.
set -u
cd "$(dirname "$0")/.." || exit 2
d=$(mktemp -d)
FLAKE_STATE=$d/flake
export FLAKE_STATE
ok=0
all=0
while read -r t k verdict; do
	case "${t:-}" in
	'' | '#'*) continue ;;
	esac
	all=$((all + 1))
	got=$(sh tools/classify.sh "$t" "$k" | sed -n 's/^verdict: //p')
	if [ "$got" = "$verdict" ]; then
		ok=$((ok + 1))
	else
		echo "disagrees: $t over $k runs wanted $verdict got ${got:-nothing}"
	fi
done < tools/cases.txt
rm -rf "${d:?}"
echo "$ok of $all as the table says"
[ "$ok" = "$all" ]
SHEOF

cat > tools/quarantine.txt <<'EOF'
# One test file per line. A test on this list still runs and is still
# reported; it does not decide the exit status. Every line is a debt.
EOF

cat > tools/budgets.txt <<'EOF'
longest 3000
EOF

cat > tools/cases.txt <<'EOF'
tests/t-quick1.sh 4 never
fixtures/t-broken.sh 4 always
fixtures/t-flaky.sh 4 sometimes
EOF

cat > .github/workflows/ci.yml <<'EOF'
name: ci
on: [push, pull_request]
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - name: the suite
        run: sh tools/suite.sh
EOF

cat > .github/workflows/split.yml <<'EOF'
name: split
on: [push, pull_request]
jobs:
  test:
    runs-on: ubuntu-latest
    strategy:
      fail-fast: false
      matrix:
        shard: [1, 2]
    steps:
      - name: the suite
        run: sh tools/suite.sh --shard ${{ matrix.shard }}/2
EOF

chmod +x tools/*.sh tests/*.sh fixtures/*.sh src/lib.sh

git add -A
git -c user.name="J Lerner" -c user.email="jl@example.invalid" commit -qm "the timing lab"
