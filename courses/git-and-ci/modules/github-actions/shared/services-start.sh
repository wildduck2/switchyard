: "${SERVICES_DIR:=/home/learner/lab/github-actions/servicing}"

if [ -d "$SERVICES_DIR" ]; then exit 0; fi

mkdir -p "$SERVICES_DIR"
cd "$SERVICES_DIR"
mkdir -p tools

git init -q -b main work
cd work
git config set user.name "J Lerner"
git config set user.email "jl@example.invalid"
mkdir -p .github/workflows extra

cat > .github/workflows/app.yml <<'YMLEOF'
name: app
on: push
jobs:
  app:
    runs-on: ubuntu-latest
    container:
      image: alpine:3.22
    services:
      web:
        image: nginx:alpine
    steps:
      - name: wait until the service answers
        run: |
          i=0
          until nc -z web 80; do
            i=$((i + 1))
            if [ $i -ge 30 ]; then
              echo "web never answered"
              exit 1
            fi
            sleep 1
          done
          echo "web answered after $i tries"
      - name: read one page from it
        run: wget -q -O - http://web:80/ | sed -n '4p'
YMLEOF

cat > .github/workflows/health.yml <<'YMLEOF'
name: health
on: push
jobs:
  cache:
    runs-on: ubuntu-latest
    container:
      image: redis:alpine
      env:
        WHO: inside
    services:
      kv:
        image: redis:alpine
        options: >-
          --health-cmd "redis-cli ping"
          --health-interval 1s
          --health-timeout 2s
          --health-retries 10
    steps:
      - run: |
          echo "container env WHO is $WHO"
          redis-cli -h kv ping
          redis-cli -h kv set colour blue
          redis-cli -h kv get colour
YMLEOF

cat > .github/workflows/two.yml <<'YMLEOF'
name: two
on: push
jobs:
  cache:
    runs-on: ubuntu-latest
    container:
      image: alpine:3.22
    services:
      kv:
        image: redis:alpine
        options: --health-cmd "redis-cli ping" --health-interval 1s --health-retries 10
    steps:
      - run: echo "the cache job ran"
  plain:
    runs-on: ubuntu-latest
    container:
      image: alpine:3.22
    steps:
      - run: echo "the plain job ran"
YMLEOF

cat > extra/inside.yml <<'YMLEOF'
name: inside
on: push
jobs:
  look:
    runs-on: ubuntu-latest
    container:
      image: alpine:3.22
    steps:
      - run: |
          echo "distribution is $(sed -n '1p' /etc/os-release)"
          echo "user is $(id -un)"
          echo "workspace is $GITHUB_WORKSPACE"
          ls .github/workflows 2>&1 | head -2
YMLEOF

cat > extra/mapped.yml <<'YMLEOF'
name: mapped
on: push
jobs:
  probe:
    runs-on: ubuntu-latest
    container:
      image: alpine:3.22
    services:
      web:
        image: nginx:alpine
        ports:
          - 8080:80
    steps:
      - run: |
          i=0
          until nc -z web 80; do
            i=$((i + 1))
            if [ $i -ge 30 ]; then
              echo "web never answered"
              exit 1
            fi
            sleep 1
          done
          echo "by the service label:"
          wget -q -O - http://web:80/ | sed -n '4p'
          echo "by the mapped port, from inside the job container:"
          wget -q -O - http://127.0.0.1:8080/ 2>&1 | head -1
          echo "holding the job open"
          sleep 12
YMLEOF

cat > extra/hostjob.yml <<'YMLEOF'
name: hostjob
on: push
jobs:
  probe:
    runs-on: ubuntu-latest
    services:
      web:
        image: nginx:alpine
    steps:
      - run: |
          echo "containers this runner can see: $(docker ps -q | wc -l)"
          echo "networks this runner can see: $(docker network ls --format '{{.Name}}' | xargs)"
          i=0
          until curl -s -o /dev/null --max-time 2 http://web:80/; do
            i=$((i + 1))
            if [ $i -ge 3 ]; then
              echo "web never answered, and the job carries on"
              break
            fi
            sleep 1
          done
YMLEOF

cat > extra/hostmapped.yml <<'YMLEOF'
name: hostmapped
on: push
jobs:
  a:
    runs-on: ubuntu-latest
    services:
      web:
        image: nginx:alpine
        ports:
          - 8082:80
    steps:
      - run: curl -s http://127.0.0.1:8082/ | sed -n '4p'
YMLEOF

cat > extra/bare.yml <<'YMLEOF'
name: bare
on: push
jobs:
  a:
    runs-on: ubuntu-latest
    container:
      image: alpine:3.22
    services:
      web:
        image: nginx
    steps:
      - run: wget -q -O - http://web:80/ | sed -n '4p'
YMLEOF

cat > extra/missing.yml <<'YMLEOF'
name: missing
on: push
jobs:
  a:
    runs-on: ubuntu-latest
    container:
      image: alpine:3.22
    services:
      db:
        image: nosuchimage:1
    steps:
      - run: echo "no step in this job ever runs"
YMLEOF

git add -A >/dev/null 2>&1
git -c user.name="J Lerner" -c user.email="jl@example.invalid" commit -qm "the services lab" >/dev/null 2>&1

cat > "$SERVICES_DIR/tools/services.py" <<'PYEOF'
# Four rules about job containers and service containers, all of them about
# the difference between what a workflow says and what a local run can
# honour. Reads the workflow through yq, because the node has no yaml
# module for python.
import json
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


def main():
    path = sys.argv[1]
    workflow = load(path) or {}
    problems = []
    for name, job in (workflow.get("jobs") or {}).items():
        services = job.get("services") or {}
        if not services:
            continue
        in_container = bool(job.get("container"))
        if not in_container:
            problems.append(
                "nocontainer: job %s declares services and no container, "
                "so a local run ignores them" % name
            )
        scripts = "\n".join(
            str(step.get("run", "")) for step in (job.get("steps") or [])
        )
        for sid, service in services.items():
            if isinstance(service, str):
                service = {"image": service}
            image = str(service.get("image", ""))
            if ":" not in image.rsplit("/", 1)[-1]:
                problems.append(
                    "unpinned: service %s of job %s asks for %s with no tag"
                    % (sid, name, image)
                )
            options = str(service.get("options", ""))
            waited = "--health-cmd" in options or (
                "until " in scripts and sid in scripts
            )
            if not waited:
                problems.append(
                    "nowait: service %s has no health command and job %s "
                    "never waits for it" % (sid, name)
                )
            if service.get("ports") and in_container:
                problems.append(
                    "mapping: service %s maps a port, which job %s cannot "
                    "reach from inside its container" % (sid, name)
                )
    for problem in problems:
        print(problem)
    print("problems: %d" % len(problems))
    sys.exit(1 if problems else 0)


main()
PYEOF

cat > "$SERVICES_DIR/tools/cases.txt" <<'EOF'
.github/workflows/app.yml 0
.github/workflows/health.yml 0
.github/workflows/two.yml 0
extra/inside.yml 0
extra/mapped.yml 1
extra/hostjob.yml 1
extra/missing.yml 1
extra/bare.yml 2
extra/hostmapped.yml 2
EOF

cat > "$SERVICES_DIR/tools/contract.sh" <<'SHEOF'
#!/bin/sh
# Every line of cases.txt names a workflow and how many problems it should
# have. The zeroes are the files that are meant to work locally.
set -u
D=$(cd "$(dirname "$0")/.." && pwd)
cd "$D/work" || exit 2
ok=0
all=0
while read -r file want; do
	[ -n "${file:-}" ] || continue
	all=$((all + 1))
	got=$(python3 "$D/tools/services.py" "$file" | sed -n 's/^problems: //p')
	if [ "$got" = "$want" ]; then
		ok=$((ok + 1))
	else
		echo "disagrees: $file wanted $want got ${got:-none}"
	fi
done < "$D/tools/cases.txt"
echo "$ok of $all as the table says"
[ "$ok" = "$all" ]
SHEOF
chmod +x "$SERVICES_DIR/tools/contract.sh"

cat > "$SERVICES_DIR/tools/members.sh" <<'SHEOF'
#!/bin/sh
# Prints what act attached to the one network it made for the job running
# now, with the run's own hash replaced so the output is stable.
set -u
net=$(docker network ls --format '{{.Name}}' | grep '^act-' | head -1)
if [ -z "$net" ]; then
	echo "no act network is up"
	exit 1
fi
echo "network $net" | sed -E 's/[0-9a-f]{64}/<hash>/'
docker network inspect "$net" --format '{{range .Containers}}{{.Name}}
{{end}}' | sed '/^$/d' | while read -r c; do
	img=$(docker inspect "$c" --format '{{.Config.Image}}')
	als=$(docker inspect "$c" --format '{{range $k, $v := .NetworkSettings.Networks}}{{$v.Aliases}}{{end}}')
	echo "member $img answers to the name $als"
done | sort
SHEOF
chmod +x "$SERVICES_DIR/tools/members.sh"

cat > "$SERVICES_DIR/tools/inflight.sh" <<'SHEOF'
#!/bin/sh
# Starts a workflow in the background and returns once its job has printed
# the line named as the second argument, so that the engine can be looked at
# while the run is still in flight. Never a fixed sleep: the wait is for the
# line, and it gives up loudly.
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
chmod +x "$SERVICES_DIR/tools/inflight.sh"

cat > "$SERVICES_DIR/tools/finish.sh" <<'SHEOF'
#!/bin/sh
# Waits for the backgrounded run to end, then prints how it cleaned up.
set -u
D=$(cd "$(dirname "$0")/.." && pwd)
pid=$(cat "$D/run.pid" 2>/dev/null || echo)
if [ -n "$pid" ]; then
	while kill -0 "$pid" 2>/dev/null; do sleep 1; done
fi
grep -E "Cleaning up" "$D/run.log" | sed -E 's/[0-9a-f]{64}/<hash>/'
SHEOF
chmod +x "$SERVICES_DIR/tools/finish.sh"

cat > "$SERVICES_DIR/tools/stop.sh" <<'SHEOF'
#!/bin/sh
# Ends the backgrounded run the hard way, giving act no chance to clean up
# after itself.
set -u
D=$(cd "$(dirname "$0")/.." && pwd)
pid=$(cat "$D/run.pid" 2>/dev/null || echo)
if [ -n "$pid" ]; then
	kill -9 "$pid" 2>/dev/null
fi
sleep 1
echo "the run is gone"
SHEOF
chmod +x "$SERVICES_DIR/tools/stop.sh"

cat > "$SERVICES_DIR/tools/sweep.sh" <<'SHEOF'
#!/bin/sh
# Removes what a killed run left behind, and nothing else: only containers
# and networks act named after itself.
set -u
docker ps -aq --filter 'name=^act-' | xargs -r docker rm -f > /dev/null
docker network ls --format '{{.Name}}' | grep '^act-' | xargs -r docker network rm > /dev/null
echo "act containers left: $(docker ps -aq --filter 'name=^act-' | wc -l)"
echo "networks left: $(docker network ls --format '{{.Name}}' | xargs)"
SHEOF
chmod +x "$SERVICES_DIR/tools/sweep.sh"
