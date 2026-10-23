: "${HARDEN_DIR:=/home/learner/lab/github-actions/hardening}"

if [ -d "$HARDEN_DIR" ]; then exit 0; fi

mkdir -p "$HARDEN_DIR"
cd "$HARDEN_DIR"
mkdir -p tools

git init -q -b main work
cd work
git config set user.name "J Lerner"
git config set user.email "jl@example.invalid"
mkdir -p .github/workflows .github/actions/noop extra events

cat > .github/actions/noop/action.yml <<'YMLEOF'
name: noop
description: A local action that does nothing in particular.
runs:
  using: composite
  steps:
    - shell: bash
      run: echo "the local action ran"
YMLEOF

cat > .github/workflows/perms.yml <<'YMLEOF'
name: perms
on: push
permissions:
  contents: read
jobs:
  look:
    runs-on: ubuntu-latest
    permissions:
      contents: read
      pull-requests: write
    steps:
      - run: |
          echo "token length ${#T}"
          echo "actor is ${{ github.actor }}"
        env:
          T: ${{ github.token }}
YMLEOF

cat > .github/workflows/release.yml <<'YMLEOF'
name: release
on:
  push:
    tags: ["v*"]
permissions:
  contents: read
jobs:
  publish:
    runs-on: ubuntu-latest
    permissions:
      contents: write
    steps:
      - run: echo "this is the one job allowed to write to the repository"
YMLEOF

cat > .github/workflows/pinned.yml <<'YMLEOF'
name: pinned
on: push
permissions:
  contents: read
jobs:
  a:
    runs-on: ubuntu-latest
    permissions: {}
    steps:
      - uses: docker/setup-buildx-action@c47758b77c9736f4b2ef4073d4d51994fabfe349 # v3.7.1
      - uses: docker/login-action@0d4c9c5ea7693da7b068278f7b52bda2a190a446 # v3.2.0
      - uses: ./.github/actions/noop
YMLEOF

cat > .github/workflows/safe.yml <<'YMLEOF'
name: safe
on:
  issues:
    types: [opened]
permissions:
  contents: read
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - run: echo "safe title is $TITLE"
        env:
          TITLE: ${{ github.event.issue.title }}
YMLEOF

cat > .github/workflows/fork.yml <<'YMLEOF'
name: fork
on: pull_request
permissions:
  contents: read
env:
  DEPLOY_KEY: ${{ secrets.DEPLOY_KEY }}
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - run: echo "fork is ${{ github.event.pull_request.head.repo.fork }}"
      - run: |
          if [ -n "$DEPLOY_KEY" ]; then
            echo "would deploy"
          else
            echo "no deploy secret, running tests only"
          fi
YMLEOF

cat > extra/badperms.yml <<'YMLEOF'
name: badperms
on: push
permissions: write-all
jobs:
  a:
    runs-on: ubuntu-latest
    permissions:
      contents: write
      nosuch-scope: read
      issues: sideways
    steps:
      - run: echo "this job can do anything the token can do"
YMLEOF

cat > extra/tagged.yml <<'YMLEOF'
name: tagged
on: push
permissions:
  contents: read
jobs:
  a:
    runs-on: ubuntu-latest
    permissions: {}
    steps:
      - uses: docker/login-action@v3
YMLEOF

cat > extra/interp.yml <<'YMLEOF'
name: interp
on:
  issues:
    types: [opened]
permissions:
  contents: read
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - run: echo "title is ${{ github.event.issue.title }}"
      - run: echo "safe title is $TITLE"
        env:
          TITLE: ${{ github.event.issue.title }}
YMLEOF

cat > extra/target.yml <<'YMLEOF'
name: target
on: pull_request_target
permissions:
  contents: read
jobs:
  a:
    runs-on: ubuntu-latest
    permissions:
      contents: read
    steps:
      - uses: docker/setup-buildx-action@c47758b77c9736f4b2ef4073d4d51994fabfe349 # v3.7.1
        with:
          ref: ${{ github.event.pull_request.head.sha }}
      - run: echo "this job has the base repository token and the fork code"
YMLEOF

cat > extra/refs.yml <<'YMLEOF'
name: refs
on: pull_request
permissions:
  contents: read
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - run: echo "base is ${{ github.event.pull_request.base.ref }} head is ${{ github.event.pull_request.head.ref }}"
YMLEOF

cat > extra/secretif.yml <<'YMLEOF'
name: secretif
on: push
permissions:
  contents: read
jobs:
  a:
    runs-on: ubuntu-latest
    permissions: {}
    steps:
      - if: ${{ secrets.DEPLOY_KEY != '' }}
        run: echo "would deploy"
YMLEOF

cat > events/issue.json <<'YMLEOF'
{
  "action": "opened",
  "issue": {
    "number": 4,
    "title": "please fix $HOME in the readme"
  }
}
YMLEOF

cat > events/forkpr.json <<'YMLEOF'
{
  "action": "opened",
  "number": 7,
  "pull_request": {
    "number": 7,
    "title": "add a flag",
    "head": {
      "ref": "feature",
      "sha": "1111111111111111111111111111111111111111",
      "repo": { "fork": true, "full_name": "someone/their-fork" }
    },
    "base": { "ref": "main", "repo": { "full_name": "team/project" } }
  }
}
YMLEOF

cat > events/localpr.json <<'YMLEOF'
{
  "action": "opened",
  "number": 8,
  "pull_request": {
    "number": 8,
    "title": "tidy the logs",
    "head": {
      "ref": "tidy-logs",
      "sha": "2222222222222222222222222222222222222222",
      "repo": { "fork": false, "full_name": "team/project" }
    },
    "base": { "ref": "main", "repo": { "full_name": "team/project" } }
  }
}
YMLEOF

git add -A >/dev/null 2>&1
git -c user.name="J Lerner" -c user.email="jl@example.invalid" commit -qm "the hardening lab" >/dev/null 2>&1

cat > "$HARDEN_DIR/nodeploy.env" <<'EOF'
LAB_ONLY=labpass
EOF

cat > "$HARDEN_DIR/withdeploy.env" <<'EOF'
LAB_ONLY=labpass
DEPLOY_KEY=labpass2
EOF

cat > "$HARDEN_DIR/token.env" <<'EOF'
GITHUB_TOKEN=labtoken
EOF

cat > "$HARDEN_DIR/tools/policy.yml" <<'YMLEOF'
# What a workflow in this repository is allowed to ask for. None of this is
# enforced by the local runner, which has no token and no permission model, so
# the policy is only worth as much as the check that reads it.
forbid-write-all: true
require-permissions: true
contents-write-allowed:
  - release.yml
pin-external-actions: true
untrusted:
  - github.event.issue.title
  - github.event.issue.body
  - github.event.pull_request.title
  - github.event.pull_request.body
  - github.event.pull_request.head.ref
  - github.event.comment.body
  - github.head_ref
dangerous-events:
  - pull_request_target
  - workflow_run
YMLEOF

cat > "$HARDEN_DIR/tools/harden.py" <<'PYEOF'
"""Check one workflow against this repository's hardening policy.

	python3 harden.py <workflow.yml> <policy.yml>

Prints one line per problem and a count, and exits 1 if there is any. Every
rule here is a rule the local runner cannot test: it has no token, so it
cannot enforce permissions; it runs whatever reference you give it, so it
cannot insist on a pin; and it substitutes an expression into a script
whether or not the text came from a stranger.
"""

import json
import os
import re
import subprocess
import sys

SHA = re.compile(r"^[0-9a-f]{40}$")
EXPR = re.compile(r"\$\{\{(.*?)\}\}", re.S)


def read_yaml(path):
	out = subprocess.run(
		["yq", "-o=json", ".", path],
		capture_output=True, text=True,
	)
	if out.returncode != 0:
		sys.stderr.write(out.stderr)
		sys.exit(2)
	return json.loads(out.stdout)


def as_dict(value):
	return value if isinstance(value, dict) else {}


def as_list(value):
	if value is None:
		return []
	if isinstance(value, list):
		return value
	return [value]


def event_names(doc):
	trigger = doc.get("on")
	if isinstance(trigger, dict):
		return list(trigger.keys())
	return [str(name) for name in as_list(trigger)]


def expressions(text):
	return [m.strip() for m in EXPR.findall(str(text))]


def check_permissions(doc, policy, name, problems):
	top = doc.get("permissions")
	allowed = as_list(policy.get("contents-write-allowed"))

	def one(scope_block, where):
		if scope_block == "write-all":
			if policy.get("forbid-write-all"):
				problems.append("write-all: %s asks for every scope at once" % where)
			return
		for scope, level in as_dict(scope_block).items():
			if scope == "contents" and level == "write" and name not in allowed:
				problems.append("scope: %s asks for contents write, which only %s may" % (where, " ".join(allowed)))

	one(top, "the workflow")

	for job_name, job in as_dict(doc.get("jobs")).items():
		job = as_dict(job)
		if "permissions" in job:
			one(job["permissions"], "job %s" % job_name)
		elif policy.get("require-permissions") and top is None:
			problems.append("cover: job %s declares no permissions and the workflow declares none either" % job_name)


def check_pins(doc, policy, problems):
	if not policy.get("pin-external-actions"):
		return
	for job_name, job in as_dict(doc.get("jobs")).items():
		job = as_dict(job)
		for index, step in enumerate(job.get("steps") or []):
			ref = as_dict(step).get("uses", "")
			if not ref or ref.startswith("./") or ref.startswith("docker://"):
				continue
			tail = ref.split("@")[-1] if "@" in ref else ""
			if not SHA.match(tail):
				problems.append("pin: step %d of job %s uses %s, which is not a commit" % (index + 1, job_name, ref))


def check_untrusted(doc, policy, problems):
	names = as_list(policy.get("untrusted"))
	for job_name, job in as_dict(doc.get("jobs")).items():
		job = as_dict(job)
		for index, step in enumerate(job.get("steps") or []):
			step = as_dict(step)
			if "run" not in step:
				continue
			for expression in expressions(step["run"]):
				for name in names:
					if name in expression:
						problems.append("untrusted: step %d of job %s puts %s straight into a script" % (index + 1, job_name, name))


def check_dangerous(doc, policy, problems):
	events = event_names(doc)
	risky = [name for name in as_list(policy.get("dangerous-events")) if name in events]
	if not risky:
		return
	for job_name, job in as_dict(doc.get("jobs")).items():
		job = as_dict(job)
		for index, step in enumerate(job.get("steps") or []):
			step = as_dict(step)
			blob = json.dumps(as_dict(step.get("with"))) + str(step.get("run", ""))
			if "head.sha" in blob or "head.ref" in blob or "github.head_ref" in blob:
				problems.append("target: %s checks out the fork head in step %d of job %s" % (" ".join(risky), index + 1, job_name))


def check_contexts(doc, problems):
	"""The secrets context is not available in an if, which the runner reports
	as a schema error about an unknown variable."""
	for job_name, job in as_dict(doc.get("jobs")).items():
		job = as_dict(job)
		places = [("job %s" % job_name, job.get("if"))]
		for index, step in enumerate(job.get("steps") or []):
			places.append(("step %d of job %s" % (index + 1, job_name), as_dict(step).get("if")))
		for where, condition in places:
			if condition is None:
				continue
			if "secrets." in str(condition):
				problems.append("context: %s reads the secrets context in an if, where it does not exist" % where)


def main(argv):
	if len(argv) < 3:
		sys.stderr.write(__doc__)
		return 2
	path, policy_path = argv[1], argv[2]
	doc = read_yaml(path)
	policy = read_yaml(policy_path)
	problems = []

	check_permissions(doc, policy, os.path.basename(path), problems)
	check_pins(doc, policy, problems)
	check_untrusted(doc, policy, problems)
	check_dangerous(doc, policy, problems)
	check_contexts(doc, problems)

	for line in problems:
		print(line)
	print("problems: %d" % len(problems))
	return 1 if problems else 0


if __name__ == "__main__":
	sys.exit(main(sys.argv))
PYEOF

cat > "$HARDEN_DIR/tools/cases.txt" <<'EOF'
.github/workflows/perms.yml 0
.github/workflows/fork.yml 0
.github/workflows/pinned.yml 0
.github/workflows/safe.yml 0
extra/badperms.yml 2
extra/tagged.yml 1
extra/interp.yml 1
extra/secretif.yml 1
EOF

cat > "$HARDEN_DIR/tools/contract.sh" <<'SHEOF'
#!/bin/sh
# Every line of cases.txt names a workflow and how many policy problems it
# should have. The zeroes are the interesting ones.
set -u
D=$(cd "$(dirname "$0")/.." && pwd)
cd "$D/work" || exit 2
ok=0
all=0
while read -r file want; do
	[ -n "${file:-}" ] || continue
	all=$((all + 1))
	got=$(python3 "$D/tools/harden.py" "$file" "$D/tools/policy.yml" | sed -n 's/^problems: //p')
	if [ "$got" = "$want" ]; then
		ok=$((ok + 1))
	else
		echo "disagrees: $file wanted $want got ${got:-none}"
	fi
done < "$D/tools/cases.txt"
echo "$ok of $all as the table says"
[ "$ok" = "$all" ]
SHEOF
chmod +x "$HARDEN_DIR/tools/contract.sh"
