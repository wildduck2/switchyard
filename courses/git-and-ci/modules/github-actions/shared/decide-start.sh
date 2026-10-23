: "${DECIDE_DIR:=/home/learner/lab/github-actions/deciding}"

if [ -d "$DECIDE_DIR" ]; then exit 0; fi

mkdir -p "$DECIDE_DIR"
cd "$DECIDE_DIR"
mkdir -p tools scenarios

git init -q -b main work
cd work
git config set user.name "J Lerner"
git config set user.email "jl@example.invalid"
mkdir -p .github/workflows extra

cat > .github/workflows/cond.yml <<'YMLEOF'
name: cond
on: push
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - id: ok
        name: a step that works
        run: echo "the first step ran"
      - id: bad
        name: a step that fails
        run: |
          echo "about to fail"
          exit 3
      - name: no condition at all
        run: echo "this step states no condition"
      - if: success()
        name: only on success
        run: echo "this step needs an unbroken job"
      - if: failure()
        name: only on failure
        run: echo "this step runs because something failed"
      - if: always()
        name: whatever happened
        run: echo "this step always runs"
      - if: cancelled()
        name: only when cancelled
        run: echo "this step runs only for a cancelled run"
      - if: always()
        name: what each step came to
        run: |
          echo "ok was ${{ steps.ok.outcome }} and counted as ${{ steps.ok.conclusion }}"
          echo "bad was ${{ steps.bad.outcome }} and counted as ${{ steps.bad.conclusion }}"
YMLEOF

cat > .github/workflows/chain.yml <<'YMLEOF'
name: chain
on: push
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - name: build the thing
        run: |
          echo "building"
          exit 1
  deploy:
    needs: build
    runs-on: ubuntu-latest
    steps:
      - name: deploy the thing
        run: echo "deploying"
  report:
    needs: [build, deploy]
    if: always()
    runs-on: ubuntu-latest
    steps:
      - name: say what happened
        run: |
          echo "build came to ${{ needs.build.result }}"
          echo "deploy came to ${{ needs.deploy.result }}"
YMLEOF

cat > .github/workflows/ci.yml <<'YMLEOF'
name: ci
on: push
concurrency:
  group: ${{ github.workflow }}-${{ github.ref }}
  cancel-in-progress: true
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - name: the tests
        run: echo "superseded by the next push, on the real thing"
YMLEOF

cat > .github/workflows/deploy.yml <<'YMLEOF'
name: deploy
on: push
concurrency:
  group: deploy-${{ github.ref }}
  cancel-in-progress: false
jobs:
  ship:
    runs-on: ubuntu-latest
    steps:
      - name: the deployment
        run: echo "never interrupted, and never two at once"
YMLEOF

cat > extra/steps.yml <<'YMLEOF'
name: steps
on: push
env:
  FLAG: 'no'
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - if: env.FLAG == 'yes'
        name: the flag is on
        run: echo "this step is off today"
      - if: env.FLAG == 'no'
        name: the flag is off
        run: echo "the flag is off"
      - if: contains(github.ref, 'main')
        name: on the main branch
        run: echo "the ref contains main"
      - if: startsWith(github.event_name, 'pull')
        name: on a pull request
        run: echo "this event does not start with pull"
YMLEOF

cat > extra/jobif.yml <<'YMLEOF'
name: jobif
on: push
jobs:
  never:
    if: ${{ false }}
    runs-on: ubuntu-latest
    steps:
      - name: a step in a job that is skipped
        run: echo "this job never runs"
  onpr:
    if: github.event_name == 'pull_request'
    runs-on: ubuntu-latest
    steps:
      - name: a step for pull requests only
        run: echo "this job runs on another event"
  always:
    runs-on: ubuntu-latest
    steps:
      - name: the only job with no condition
        run: echo "this job has nothing to satisfy"
YMLEOF

cat > extra/soft.yml <<'YMLEOF'
name: soft
on: push
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - id: tolerated
        continue-on-error: true
        name: a failure nobody minds
        run: |
          echo "this failure is tolerated"
          exit 4
      - name: what the job makes of it
        run: |
          echo "the job carried on"
          echo "it was ${{ steps.tolerated.outcome }} and counted as ${{ steps.tolerated.conclusion }}"
      - if: failure()
        name: only on failure
        run: echo "no failure was counted, so this never runs"
YMLEOF

cat > extra/jobsoft.yml <<'YMLEOF'
name: jobsoft
on: push
jobs:
  soft:
    runs-on: ubuntu-latest
    continue-on-error: true
    steps:
      - name: a job that fails on purpose
        run: exit 5
  after:
    needs: soft
    runs-on: ubuntu-latest
    steps:
      - name: the job behind it
        run: echo "whether this runs is the question"
YMLEOF

cat > extra/long.yml <<'YMLEOF'
name: long
on: push
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - name: a step with time to be interrupted
        run: |
          echo "the long step has started"
          sleep 60
          echo "the long step finished"
      - if: cancelled()
        name: only when cancelled
        run: echo "the cancelled branch ran"
      - if: always()
        name: whatever happened
        run: echo "the always branch ran"
YMLEOF

cat > extra/slow.yml <<'YMLEOF'
name: slow
on: push
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - timeout-minutes: 1
        name: a step that outstays its limit
        run: |
          echo "sleeping past the limit"
          sleep 75
          echo "this line never prints"
      - if: always()
        name: whatever happened
        run: echo "the always branch ran"
YMLEOF

cat > extra/badif.yml <<'YMLEOF'
name: badif
on: push
concurrency:
  group: ${{ github.nosuchthing }}
  cancel-in-progress: true
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - if: ${{ sucess() }}
        run: echo "a typo in a function name"
      - if: always() && steps.nosuchstep.outcome == 'failure'
        run: echo "a step that does not exist"
YMLEOF

git add -A >/dev/null 2>&1
git -c user.name="J Lerner" -c user.email="jl@example.invalid" commit -qm "the deciding lab" >/dev/null 2>&1

cat > "$DECIDE_DIR/scenarios/burst.txt" <<'EOF'
# Three pushes to the same branch in quick succession, then the last one
# is allowed to finish. Runs are numbered in the order they arrive.
push main
push main
push main
finish 3
EOF

cat > "$DECIDE_DIR/scenarios/queue.txt" <<'EOF'
# Two pushes to the same branch while the first run is still going, then
# the first finishes and whatever is waiting gets its turn.
push main
push main
push main
finish 1
finish 3
EOF

cat > "$DECIDE_DIR/scenarios/branches.txt" <<'EOF'
# One push per branch. Whether these three share a group is the whole
# question a group template answers.
push main
push release
push topic
finish 1
finish 2
finish 3
EOF

cat > "$DECIDE_DIR/tools/conc.py" <<'PYEOF'
# A state machine for the one part of a workflow the local runner ignores
# completely: concurrency. It reads a workflow's group template and its
# cancel-in-progress setting, replays a scenario of pushes and finishes,
# and says which runs would have been cancelled on the hosted service.
#
# The rules are the documented ones. One run per group at a time. A new run
# with cancel-in-progress cancels the one in progress and takes its place.
# Without it the new run waits, and a run that was already waiting in that
# group is cancelled, because only the newest pending run is kept.
import json
import re
import subprocess
import sys


def load(path):
    out = subprocess.run(
        ["yq", "-o=json", ".", path], capture_output=True, text=True
    )
    if out.returncode != 0:
        print("unreadable: " + path)
        sys.exit(2)
    return json.loads(out.stdout or "{}")


def expand(template, workflow, ref):
    group = template.replace("${{ github.workflow }}", workflow)
    group = group.replace("${{ github.ref }}", "refs/heads/" + ref)
    left = re.search(r"\$\{\{[^}]*\}\}", group)
    if left:
        print("unexpanded: this simulator does not know " + left.group(0))
        sys.exit(2)
    return group


def main():
    workflow = load(sys.argv[1])
    concurrency = workflow.get("concurrency")
    if not concurrency:
        print("nogroup: this workflow declares no concurrency at all")
        sys.exit(2)
    if isinstance(concurrency, str):
        concurrency = {"group": concurrency, "cancel-in-progress": False}
    template = str(concurrency.get("group", ""))
    cancel = bool(concurrency.get("cancel-in-progress"))
    name = str(workflow.get("name", "workflow"))

    running = {}
    pending = {}
    group_of = {}
    counts = {"started": 0, "cancelled": 0, "finished": 0}
    next_id = 1

    for raw in open(sys.argv[2]):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        parts = line.split()
        if parts[0] == "push":
            rid = next_id
            next_id += 1
            group = expand(template, name, parts[1])
            group_of[rid] = group
            if group not in running:
                running[group] = rid
                counts["started"] += 1
                print("run %d starts on group %s" % (rid, group))
            elif cancel:
                old = running[group]
                counts["cancelled"] += 1
                print("run %d cancels run %d on group %s" % (rid, old, group))
                running[group] = rid
                counts["started"] += 1
                print("run %d starts on group %s" % (rid, group))
            else:
                if group in pending:
                    counts["cancelled"] += 1
                    print(
                        "run %d takes the place of waiting run %d, which is "
                        "cancelled" % (rid, pending[group])
                    )
                pending[group] = rid
                print(
                    "run %d waits behind run %d on group %s"
                    % (rid, running[group], group)
                )
        elif parts[0] == "finish":
            rid = int(parts[1])
            group = group_of.get(rid)
            if group is None or running.get(group) != rid:
                print("run %d is not the one in progress, so nothing happens" % rid)
                continue
            del running[group]
            counts["finished"] += 1
            print("run %d finishes on group %s" % (rid, group))
            if group in pending:
                waiting = pending.pop(group)
                running[group] = waiting
                counts["started"] += 1
                print("waiting run %d starts on group %s" % (waiting, group))
        else:
            print("unknown event: " + line)
            sys.exit(2)

    print(
        "started %d finished %d waiting %d"
        % (counts["started"], counts["finished"], len(pending))
    )
    print("cancelled: %d" % counts["cancelled"])


main()
PYEOF

cat > "$DECIDE_DIR/tools/cases.txt" <<'EOF'
.github/workflows/ci.yml burst.txt 2
.github/workflows/ci.yml queue.txt 2
.github/workflows/ci.yml branches.txt 0
.github/workflows/deploy.yml burst.txt 1
.github/workflows/deploy.yml queue.txt 1
.github/workflows/deploy.yml branches.txt 0
EOF

cat > "$DECIDE_DIR/tools/contract.sh" <<'SHEOF'
#!/bin/sh
# Every line of cases.txt names a workflow, a scenario and how many runs the
# hosted service would have cancelled. None of it can be run locally, which
# is exactly why it is written down.
set -u
D=$(cd "$(dirname "$0")/.." && pwd)
cd "$D/work" || exit 2
ok=0
all=0
while read -r file scenario want; do
	case "${file:-}" in
	'' | '#'*) continue ;;
	esac
	all=$((all + 1))
	got=$(python3 "$D/tools/conc.py" "$file" "$D/scenarios/$scenario" |
		sed -n 's/^cancelled: //p')
	if [ "$got" = "$want" ]; then
		ok=$((ok + 1))
	else
		echo "disagrees: $file on $scenario wanted $want got ${got:-none}"
	fi
done < "$D/tools/cases.txt"
echo "$ok of $all as the table says"
[ "$ok" = "$all" ]
SHEOF
chmod +x "$DECIDE_DIR/tools/contract.sh"

cat > "$DECIDE_DIR/tools/inflight.sh" <<'SHEOF'
#!/bin/sh
# Starts a workflow in the background and returns once the job has printed
# the line named as the second argument, so it can be interrupted while it
# is still running. A wait for a line, never a guessed sleep.
set -u
D=$(cd "$(dirname "$0")/.." && pwd)
cd "$D/work" || exit 2
rm -f "$D/run.log"
act push -W "$1" --pull=false > "$D/run.log" 2>&1 &
echo $! > "$D/run.pid"
i=0
until grep -q "$2" "$D/run.log" 2>/dev/null; do
	i=$((i + 1))
	if [ "$i" -ge 120 ]; then
		echo "the run never printed $2"
		tail -3 "$D/run.log"
		exit 1
	fi
	sleep 1
done
echo "the job is in flight"
SHEOF
chmod +x "$DECIDE_DIR/tools/inflight.sh"

cat > "$DECIDE_DIR/tools/cancel.sh" <<'SHEOF'
#!/bin/sh
# Interrupts the backgrounded run the way a terminal does, which the runner
# treats as a cancellation, and waits for it to finish unwinding.
set -u
D=$(cd "$(dirname "$0")/.." && pwd)
pid=$(cat "$D/run.pid" 2>/dev/null || echo)
if [ -n "$pid" ]; then
	kill -INT "$pid" 2>/dev/null
	while kill -0 "$pid" 2>/dev/null; do sleep 1; done
fi
echo "the run has been interrupted"
SHEOF
chmod +x "$DECIDE_DIR/tools/cancel.sh"

cat > "$DECIDE_DIR/tools/sweep.sh" <<'SHEOF'
#!/bin/sh
# Removes what a run may have left behind, and nothing else: only containers
# and networks the runner named after itself.
set -u
docker ps -aq --filter 'name=^act-' | xargs -r docker rm -f > /dev/null
docker network ls --format '{{.Name}}' | grep '^act-' | xargs -r docker network rm > /dev/null
echo "act containers left: $(docker ps -aq --filter 'name=^act-' | wc -l)"
SHEOF
chmod +x "$DECIDE_DIR/tools/sweep.sh"
