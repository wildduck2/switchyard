: "${REUSE_DIR:=/home/learner/lab/github-actions/reuse}"

if [ -d "$REUSE_DIR" ]; then exit 0; fi

docker pull -q ubuntu:24.04 >/dev/null 2>&1

mkdir -p "$REUSE_DIR"
cd "$REUSE_DIR"
mkdir -p tools

git init -q -b main work
cd work
git config set user.name "J Lerner"
git config set user.email "jl@example.invalid"
mkdir -p .github/workflows .github/actions/pack .github/actions/inner .github/actions/outer extra/noshell extra/typed broken

cat > .github/actions/pack/action.yml <<'YMLEOF'
name: pack
description: Builds one line out of a name and a count.
inputs:
  who:
    description: who the line is about
    required: true
  times:
    description: how many of them
    required: false
    default: "1"
outputs:
  line:
    description: the line this action built
    value: ${{ steps.make.outputs.line }}
runs:
  using: composite
  steps:
    - id: make
      shell: bash
      run: |
        out="hello ${{ inputs.who }} x${{ inputs.times }}"
        echo "line=$out" >> "$GITHUB_OUTPUT"
        echo "composite step one made $out"
    - shell: bash
      run: echo "composite step two reads ${{ steps.make.outputs.line }}"
YMLEOF

cat > .github/actions/inner/action.yml <<'YMLEOF'
name: inner
description: The action the outer one calls.
inputs:
  text:
    description: what to say
    required: true
runs:
  using: composite
  steps:
    - shell: bash
      run: echo "inner says ${{ inputs.text }}"
YMLEOF

cat > .github/actions/outer/action.yml <<'YMLEOF'
name: outer
description: A composite action that uses another local action.
runs:
  using: composite
  steps:
    - uses: ./.github/actions/inner
      with:
        text: from-outer
    - shell: bash
      run: echo "outer done"
YMLEOF

cat > .github/workflows/useaction.yml <<'YMLEOF'
name: useaction
on: push
jobs:
  go:
    runs-on: ubuntu-latest
    steps:
      - id: p
        uses: ./.github/actions/pack
        with:
          who: world
          times: "3"
      - run: echo "the job got [${{ steps.p.outputs.line }}]"
YMLEOF

cat > .github/workflows/nested.yml <<'YMLEOF'
name: nested
on: push
jobs:
  go:
    runs-on: ubuntu-latest
    steps:
      - uses: ./.github/actions/outer
YMLEOF

cat > .github/workflows/called.yml <<'YMLEOF'
name: called
on:
  workflow_call:
    inputs:
      target:
        description: where this build is for
        required: true
        type: string
      loud:
        description: whether to shout about it
        required: false
        type: boolean
        default: false
      count:
        description: how many times
        required: false
        type: number
        default: 2
    outputs:
      report:
        description: what the build says it did
        value: ${{ jobs.build.outputs.report }}
    secrets:
      deploy_token:
        description: the token the deploy would use
        required: true
jobs:
  build:
    runs-on: ubuntu-latest
    outputs:
      report: ${{ steps.s.outputs.report }}
    steps:
      - id: s
        run: |
          echo "target is [${{ inputs.target }}]"
          echo "loud is ${{ inputs.loud }}"
          echo "count is ${{ inputs.count }}"
          echo "secret length ${#DT}"
          echo "report=built ${{ inputs.target }}" >> "$GITHUB_OUTPUT"
        env:
          DT: ${{ secrets.deploy_token }}
YMLEOF

cat > .github/workflows/caller.yml <<'YMLEOF'
name: caller
on: push
jobs:
  call:
    uses: ./.github/workflows/called.yml
    with:
      target: staging
      loud: true
      count: 5
    secrets:
      deploy_token: ${{ secrets.LAB_DEPLOY }}
  after:
    runs-on: ubuntu-latest
    needs: call
    steps:
      - run: echo "the report was [${{ needs.call.outputs.report }}]"
YMLEOF

cat > .github/workflows/defaults.yml <<'YMLEOF'
name: defaults
on: push
jobs:
  call:
    uses: ./.github/workflows/called.yml
    with:
      target: dev
    secrets:
      deploy_token: ${{ secrets.LAB_DEPLOY }}
YMLEOF

cat > .github/workflows/inherit.yml <<'YMLEOF'
name: inherit
on: push
jobs:
  call:
    uses: ./.github/workflows/called.yml
    with:
      target: prod
    secrets: inherit
YMLEOF

cat > .github/workflows/matrixcall.yml <<'YMLEOF'
name: matrixcall
on: push
jobs:
  call:
    strategy:
      matrix:
        env: [dev, stage]
    uses: ./.github/workflows/called.yml
    with:
      target: ${{ matrix.env }}
    secrets:
      deploy_token: ${{ secrets.LAB_DEPLOY }}
YMLEOF

cat > extra/noinput.yml <<'YMLEOF'
name: noinput
on: push
jobs:
  call:
    uses: ./.github/workflows/called.yml
    secrets:
      deploy_token: ${{ secrets.LAB_DEPLOY }}
YMLEOF

cat > extra/nosecret.yml <<'YMLEOF'
name: nosecret
on: push
jobs:
  call:
    uses: ./.github/workflows/called.yml
    with:
      target: dev
YMLEOF

cat > extra/extrainput.yml <<'YMLEOF'
name: extrainput
on: push
jobs:
  call:
    uses: ./.github/workflows/called.yml
    with:
      target: dev
      nosuch: 1
    secrets:
      deploy_token: ${{ secrets.LAB_DEPLOY }}
YMLEOF

cat > extra/wrongout.yml <<'YMLEOF'
name: wrongout
on: push
jobs:
  call:
    uses: ./.github/workflows/called.yml
    with:
      target: dev
    secrets:
      deploy_token: ${{ secrets.LAB_DEPLOY }}
  after:
    runs-on: ubuntu-latest
    needs: call
    steps:
      - run: echo "typo [${{ needs.call.outputs.reprot }}] real [${{ needs.call.outputs.report }}]"
YMLEOF

cat > extra/noshell/action.yml <<'YMLEOF'
name: noshell
description: A composite action whose step forgets to name a shell.
runs:
  using: composite
  steps:
    - run: echo "this step never says which shell runs it"
YMLEOF

cat > extra/usenoshell.yml <<'YMLEOF'
name: usenoshell
on: push
jobs:
  go:
    runs-on: ubuntu-latest
    steps:
      - uses: ./extra/noshell
YMLEOF

cat > extra/typed/action.yml <<'YMLEOF'
name: typed
description: An action that tries to declare a boolean input.
inputs:
  flag:
    description: a flag, supposedly
    required: false
    default: false
    type: boolean
runs:
  using: composite
  steps:
    - shell: bash
      run: echo "flag is [${{ inputs.flag }}] and the negation is [${{ !inputs.flag }}]"
YMLEOF

cat > extra/usetyped.yml <<'YMLEOF'
name: usetyped
on: push
jobs:
  go:
    runs-on: ubuntu-latest
    steps:
      - uses: ./extra/typed
      - uses: ./extra/typed
        with:
          flag: true
YMLEOF

cat > broken/both.yml <<'YMLEOF'
name: both
on: push
jobs:
  call:
    uses: ./.github/workflows/called.yml
    with:
      target: dev
    steps:
      - run: echo "a job cannot both call a workflow and have steps"
YMLEOF

git add -A >/dev/null 2>&1
git -c user.name="J Lerner" -c user.email="jl@example.invalid" commit -qm "the reuse lab" >/dev/null 2>&1

cat > "$REUSE_DIR/secrets.env" <<'EOF'
LAB_DEPLOY=labtoken
deploy_token=labpass
EOF

cat > "$REUSE_DIR/tools/reuse.py" <<'PYEOF'
"""Check what a workflow asks of a local reusable workflow, and what a local
composite action promises, against the files themselves. The runner used here
enforces almost none of this, and the workflow linter does not read action
metadata at all, so these rules have to live somewhere.

	python3 reuse.py workflow <workflow.yml>
	python3 reuse.py action   <action-dir-or-action.yml>

Both print one line per problem and a count, and exit 1 if there is any.
Paths beginning ./ are resolved against the current directory, which is how
the runner resolves them too, so run this from the top of the repository.
"""

import json
import os
import re
import subprocess
import sys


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


def required_names(block):
	"""The names in an inputs or secrets block that the caller must supply."""
	names = []
	for name, spec in as_dict(block).items():
		spec = as_dict(spec)
		if spec.get("required") and "default" not in spec:
			names.append(name)
	return names


def action_file(ref):
	"""Where a ./path action reference keeps its metadata."""
	base = ref[2:] if ref.startswith("./") else ref
	if base.endswith(".yml") or base.endswith(".yaml"):
		return base if os.path.exists(base) else None
	for name in ("action.yml", "action.yaml"):
		path = os.path.join(base, name)
		if os.path.exists(path):
			return path
	return None


def check_call(job_name, job, problems):
	ref = job.get("uses", "")
	if not ref.startswith("./"):
		return
	path = ref[2:]
	if not os.path.exists(path):
		problems.append("call: %s uses %s which is not in this repository" % (job_name, ref))
		return

	called = read_yaml(path)
	trigger = as_dict(as_dict(called.get("on")).get("workflow_call"))
	if "workflow_call" not in as_dict(called.get("on")):
		problems.append("call: %s is not callable, it has no workflow_call trigger" % ref)
		return

	given = as_dict(job.get("with"))
	declared = as_dict(trigger.get("inputs"))
	for name in required_names(declared):
		if name not in given:
			problems.append("input: %s does not pass %s which %s requires" % (job_name, name, ref))
	for name in given:
		if name not in declared:
			problems.append("input: %s passes %s which %s does not declare" % (job_name, name, ref))

	secrets = job.get("secrets")
	declared_secrets = as_dict(trigger.get("secrets"))
	if secrets == "inherit":
		pass
	else:
		passed = as_dict(secrets)
		for name in required_names(declared_secrets):
			if name not in passed:
				problems.append("secret: %s does not pass %s which %s requires" % (job_name, name, ref))
		for name in passed:
			if name not in declared_secrets:
				problems.append("secret: %s passes %s which %s does not declare" % (job_name, name, ref))

	if "steps" in job or "runs-on" in job:
		problems.append("shape: %s calls a workflow, so it cannot have steps or runs-on" % job_name)


def check_outputs_read(doc, problems):
	"""Every needs.<job>.outputs.<name> must be a name the called workflow
	declares, because an output that does not exist reads as empty."""
	jobs = as_dict(doc.get("jobs"))
	text = json.dumps(doc)
	for producer, name in re.findall(r"needs\.([A-Za-z0-9_-]+)\.outputs\.([A-Za-z0-9_-]+)", text):
		job = as_dict(jobs.get(producer))
		ref = job.get("uses", "")
		if ref.startswith("./") and os.path.exists(ref[2:]):
			called = read_yaml(ref[2:])
			trigger = as_dict(as_dict(called.get("on")).get("workflow_call"))
			if name not in as_dict(trigger.get("outputs")):
				problems.append("output: %s does not declare %s, which a later job reads" % (ref, name))
		elif producer in jobs and "outputs" in job:
			if name not in as_dict(job.get("outputs")):
				problems.append("output: job %s does not declare %s, which a later job reads" % (producer, name))


def do_workflow(path):
	doc = read_yaml(path)
	problems = []
	for job_name, job in as_dict(doc.get("jobs")).items():
		check_call(job_name, as_dict(job), problems)
	check_outputs_read(doc, problems)
	for line in problems:
		print(line)
	print("problems: %d" % len(problems))
	return 1 if problems else 0


def do_action(ref):
	path = action_file(ref if ref.startswith("./") else "./" + ref)
	if path is None:
		print("action: %s has no action.yml" % ref)
		print("problems: 1")
		return 1

	doc = read_yaml(path)
	problems = []
	if not doc.get("description"):
		problems.append("meta: %s has no description" % path)

	runs = as_dict(doc.get("runs"))
	steps = runs.get("steps") or []
	if runs.get("using") == "composite":
		ids = [as_dict(s).get("id") for s in steps]
		for index, step in enumerate(steps):
			step = as_dict(step)
			if "run" in step and not step.get("shell"):
				problems.append("shell: step %d of %s runs a script with no shell" % (index + 1, path))
			used = step.get("uses", "")
			if used.startswith("./") and action_file(used) is None:
				problems.append("uses: step %d of %s points at %s which has no action.yml" % (index + 1, path, used))

		for name, spec in as_dict(doc.get("outputs")).items():
			value = str(as_dict(spec).get("value", ""))
			for step_id in re.findall(r"steps\.([A-Za-z0-9_-]+)\.outputs\.", value):
				if step_id not in ids:
					problems.append("output: %s reads step %s which this action has no step with" % (name, step_id))

	for name, spec in as_dict(doc.get("inputs")).items():
		if "type" in as_dict(spec):
			problems.append("input: %s names a type, and an action input is always a string" % name)

	for line in problems:
		print(line)
	print("problems: %d" % len(problems))
	return 1 if problems else 0


def main(argv):
	if len(argv) >= 3 and argv[1] == "workflow":
		return do_workflow(argv[2])
	if len(argv) >= 3 and argv[1] == "action":
		return do_action(argv[2])
	sys.stderr.write(__doc__)
	return 2


if __name__ == "__main__":
	sys.exit(main(sys.argv))
PYEOF

cat > "$REUSE_DIR/tools/cases.txt" <<'EOF'
workflow .github/workflows/caller.yml 0
workflow .github/workflows/defaults.yml 0
workflow .github/workflows/inherit.yml 0
workflow extra/noinput.yml 1
workflow extra/nosecret.yml 1
workflow extra/extrainput.yml 1
workflow extra/wrongout.yml 1
action .github/actions/pack 0
action .github/actions/outer 0
action extra/noshell 1
action extra/typed 1
EOF

cat > "$REUSE_DIR/tools/contract.sh" <<'SHEOF'
#!/bin/sh
# Every line of cases.txt names a kind, a path and how many problems the
# checker should find there. Zero is a promise too.
set -u
D=$(cd "$(dirname "$0")/.." && pwd)
cd "$D/work" || exit 2
ok=0
all=0
while read -r kind path want; do
	[ -n "${kind:-}" ] || continue
	all=$((all + 1))
	got=$(python3 "$D/tools/reuse.py" "$kind" "$path" | sed -n 's/^problems: //p')
	if [ "$got" = "$want" ]; then
		ok=$((ok + 1))
	else
		echo "disagrees: $kind $path wanted $want got ${got:-none}"
	fi
done < "$D/tools/cases.txt"
echo "$ok of $all as the table says"
[ "$ok" = "$all" ]
SHEOF
chmod +x "$REUSE_DIR/tools/contract.sh"
