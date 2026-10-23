: "${GATE_DIR:=/home/learner/lab/testing-in-pipelines/gating}"

if [ -d "$GATE_DIR" ]; then exit 0; fi

mkdir -p "$GATE_DIR"
cd "$GATE_DIR"
mkdir -p tools fixtures/good fixtures/bad

git init -q --bare -b main origin.git
mkdir -p origin.git/ci-records

cat > origin.git/hooks/pre-receive <<'HEOF'
#!/bin/sh
# The gate. One record per commit, named after the commit, and it has to
# agree with itself. Nothing else is trusted: not the branch it arrives on,
# not the commit message, not who is pushing.
set -u
zero=0000000000000000000000000000000000000000
status=0
while read -r old new ref; do
	[ "$ref" = "refs/heads/main" ] || continue
	[ "$new" = "$zero" ] && continue
	rec=ci-records/$new
	if [ ! -f "$rec" ]; then
		echo "gate: no record of a run for $new"
		status=1
		continue
	fi
	said=$(sed -n 's/^sha //p' "$rec")
	code=$(sed -n 's/^status //p' "$rec")
	if [ "$said" != "$new" ]; then
		echo "gate: the record names $said, not $new"
		status=1
	elif [ "$code" != "0" ]; then
		echo "gate: the recorded run exited $code"
		status=1
	else
		echo "gate: a passing run is on record for $new"
	fi
done
exit $status
HEOF
chmod +x origin.git/hooks/pre-receive

git init -q -b main work
cd work
git config set user.name "J Lerner"
git config set user.email "jl@example.invalid"
git remote add origin "$GATE_DIR/origin.git"
mkdir -p .github/workflows events tests

cat > .gitignore <<'EOF'
# Run logs are deliberately outside the claim a record makes about a commit.
*.log
EOF

cat > tests/run.sh <<'EOF'
#!/bin/sh
# The whole test suite. It reads a file from the tree it was given, which is
# the point: a run tests what it can see, and nothing else.
set -u
echo "suite: greeting.txt says $(cat greeting.txt)"
if grep -q "hello" greeting.txt; then
	echo "suite: all cases passed"
else
	echo "suite: the greeting case failed"
	exit 1
fi
EOF
chmod +x tests/run.sh

printf 'hello\n' > greeting.txt

cat > .github/workflows/pr.yml <<'EOF'
name: pr
on:
  pull_request:
    branches: [main]
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - name: say which commit this is
        run: |
          echo "event name ${{ github.event_name }}"
          echo "github sha ${{ github.sha }}"
          echo "event head sha ${{ github.event.pull_request.head.sha }}"
          echo "they agree: ${{ github.sha == github.event.pull_request.head.sha }}"
      - name: run the suite
        run: sh tests/run.sh
EOF

cat > events/pr.json <<'EOF'
{
  "action": "opened",
  "number": 7,
  "pull_request": {
    "number": 7,
    "head": {
      "sha": "1111111111111111111111111111111111111111",
      "ref": "topic"
    },
    "base": { "ref": "main" }
  }
}
EOF

git add -A
git -c user.name="J Lerner" -c user.email="jl@example.invalid" commit -qm "the gating lab"

cat > "$GATE_DIR/tools/record.sh" <<'SHEOF'
#!/bin/sh
# Runs the pull_request workflow and writes one record, named after the
# commit it tested. It refuses to write anything when the tracked tree does
# not match that commit, because a bound run tests the tree, not the commit,
# and a record that confuses the two is worse than no record at all.
set -u
D=$(cd "$(dirname "$0")/.." && pwd)
cd "$D/work" || exit 2
sha=$(git rev-parse HEAD)
changes=$(git status --porcelain | wc -l)
if [ "$changes" -ne 0 ]; then
	echo "refusing to record: $changes tracked change(s) are not in $sha"
	git status --short
	exit 2
fi
act pull_request --eventpath events/pr.json -W .github/workflows/pr.yml \
	-P ubuntu-latest=ubuntu:24.04 --pull=false --bind > "$D/run-$sha.log" 2>&1
code=$?
mkdir -p "$D/origin.git/ci-records"
{
	echo "sha $sha"
	echo "status $code"
	echo "workflow .github/workflows/pr.yml"
	echo "event pull_request"
} > "$D/origin.git/ci-records/$sha"
echo "recorded status $code for $sha"
SHEOF
chmod +x "$GATE_DIR/tools/record.sh"

cat > "$GATE_DIR/tools/evidence.py" <<'PYEOF'
# A record is only evidence if it is about one commit and says so plainly.
# Five rules, one tag each, over a directory of records. With a bare
# repository named as well, two more questions can be asked: does the commit
# exist there, and is it still reachable from any ref.
import os
import re
import subprocess
import sys

FIELDS = ("sha", "status", "workflow", "event")
NAME = re.compile(r"^[0-9a-f]{40}$")


def fields(path):
    out = {}
    with open(path) as fh:
        for line in fh:
            line = line.rstrip("\n")
            if not line or " " not in line:
                continue
            key, value = line.split(" ", 1)
            out[key] = value
    return out


def judge(name, path):
    if not NAME.match(name):
        return "not a commit name [badname]"
    f = fields(path)
    for key in FIELDS:
        if key not in f:
            return "missing field %s [missing]" % key
    if f["sha"] != name:
        return "names %s, not itself [mismatch]" % f["sha"]
    if not re.match(r"^-?[0-9]+$", f["status"]):
        return "status %s is not a number [nonnumeric]" % f["status"]
    if not f["workflow"].startswith(".github/workflows/"):
        return "workflow %s is not under .github/workflows [offpath]" % f["workflow"]
    return None


def reachable(repo, sha):
    out = subprocess.run(
        ["git", "--git-dir", repo, "branch", "--all", "--contains", sha],
        capture_output=True,
        text=True,
    )
    return out.returncode == 0 and out.stdout.strip() != ""


def main():
    args = [a for a in sys.argv[1:]]
    repo = None
    if "--repo" in args:
        i = args.index("--repo")
        repo = args[i + 1]
        del args[i : i + 2]
    if not args:
        print("usage: evidence.py <records-dir> [--repo <bare repo>]")
        sys.exit(2)
    where = args[0]
    names = sorted(os.listdir(where))
    good = 0
    for name in names:
        path = os.path.join(where, name)
        if not os.path.isfile(path):
            continue
        problem = judge(name, path)
        if problem:
            print("rejects: %s: %s" % (name, problem))
            continue
        good += 1
        if repo:
            exists = subprocess.run(
                ["git", "--git-dir", repo, "cat-file", "-e", name + "^{commit}"],
                capture_output=True,
            )
            if exists.returncode != 0:
                print("notes: %s: no such commit in the repository" % name)
            elif not reachable(repo, name):
                print("notes: %s: a commit no ref keeps any more" % name)
    print("%d of %d records are evidence" % (good, len(names)))
    sys.exit(0 if good == len(names) else 1)


main()
PYEOF

cat > "$GATE_DIR/tools/cases.txt" <<'EOF'
fixtures/good 3 3
fixtures/bad 0 5
EOF

cat > "$GATE_DIR/tools/contract.sh" <<'SHEOF'
#!/bin/sh
# Every line of cases.txt names a directory of records and how many of them
# are evidence. The rules are what the gate depends on, so they are written
# down and checked rather than remembered.
set -u
D=$(cd "$(dirname "$0")/.." && pwd)
cd "$D" || exit 2
ok=0
all=0
while read -r dir want total; do
	case "${dir:-}" in
	'' | '#'*) continue ;;
	esac
	all=$((all + 1))
	line=$(python3 "$D/tools/evidence.py" "$D/$dir" | sed -n 's/ records are evidence$//p')
	got=$(echo "$line" | awk '{print $1}')
	count=$(echo "$line" | awk '{print $3}')
	if [ "$got" = "$want" ] && [ "$count" = "$total" ]; then
		ok=$((ok + 1))
	else
		echo "disagrees: $dir wanted $want of $total got ${got:-none} of ${count:-none}"
	fi
done < "$D/tools/cases.txt"
echo "$ok of $all as the table says"
[ "$ok" = "$all" ]
SHEOF
chmod +x "$GATE_DIR/tools/contract.sh"

cat > "$GATE_DIR/tools/sweep.sh" <<'SHEOF'
#!/bin/sh
# Removes what a run may have left behind, and nothing else: only containers
# and networks the runner named after itself.
set -u
docker ps -aq --filter 'name=^act-' | xargs -r docker rm -f > /dev/null
docker network ls --format '{{.Name}}' | grep '^act-' | xargs -r docker network rm > /dev/null
echo "act containers left: $(docker ps -aq --filter 'name=^act-' | wc -l)"
SHEOF
chmod +x "$GATE_DIR/tools/sweep.sh"

G=$GATE_DIR/fixtures/good
B=$GATE_DIR/fixtures/bad

write_record() {
	printf 'sha %s\nstatus %s\nworkflow %s\nevent pull_request\n' "$2" "$3" "$4" > "$1"
}

A1=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa1
A2=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa2
A3=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa3
B1=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb1
B2=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb2
B3=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb3
B4=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb4

write_record "$G/$A1" "$A1" 0 .github/workflows/pr.yml
write_record "$G/$A2" "$A2" 1 .github/workflows/pr.yml
write_record "$G/$A3" "$A3" 0 .github/workflows/nightly.yml

# One per rule, in the order the checker applies them.
write_record "$B/not-a-sha" "$B1" 0 .github/workflows/pr.yml
printf 'sha %s\nworkflow %s\nevent pull_request\n' "$B1" .github/workflows/pr.yml > "$B/$B1"
write_record "$B/$B2" "$B3" 0 .github/workflows/pr.yml
write_record "$B/$B3" "$B3" passed .github/workflows/pr.yml
write_record "$B/$B4" "$B4" 0 scripts/pr.yml
