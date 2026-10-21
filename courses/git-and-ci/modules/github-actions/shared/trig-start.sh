: "${TRIG_DIR:=/home/learner/lab/github-actions/triggers}"

if [ -d "$TRIG_DIR" ]; then exit 0; fi

mkdir -p "$TRIG_DIR"
cd "$TRIG_DIR"
mkdir -p events tools

git init -q -b main work
cd work
git config set user.name "J Lerner"
git config set user.email "jl@example.invalid"
mkdir -p .github/workflows extra docs src

cat > .github/workflows/simple.yml <<'YMLEOF'
name: simple
on: push
jobs:
  always:
    runs-on: ubuntu-latest
    steps:
      - run: echo "simple ran"
YMLEOF

cat > .github/workflows/ci.yml <<'YMLEOF'
name: ci
on: [push, pull_request]
jobs:
  check:
    runs-on: ubuntu-latest
    steps:
      - run: echo "ci ran for ${{ github.event_name }}"
YMLEOF

cat > .github/workflows/mainline.yml <<'YMLEOF'
name: mainline
on:
  push:
    branches:
      - main
      - "release/**"
      - "!release/old-*"
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - run: echo "mainline ran for ${{ github.ref }}"
YMLEOF

cat > .github/workflows/docs.yml <<'YMLEOF'
name: docs
on:
  push:
    branches: [release]
    paths:
      - "docs/**"
      - "!docs/drafts/**"
jobs:
  publish:
    runs-on: ubuntu-latest
    steps:
      - run: echo "docs ran"
YMLEOF

cat > .github/workflows/quiet.yml <<'YMLEOF'
name: quiet
on:
  push:
    paths-ignore:
      - "docs/**"
      - "**.md"
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - run: echo "quiet ran"
YMLEOF

cat > .github/workflows/tags.yml <<'YMLEOF'
name: tags
on:
  push:
    tags:
      - "v*.*.*"
      - "!v*.*.*-rc*"
jobs:
  release:
    runs-on: ubuntu-latest
    steps:
      - run: echo "tags ran for ${{ github.ref_name }}"
YMLEOF

cat > .github/workflows/review.yml <<'YMLEOF'
name: review
on:
  pull_request:
    types: [opened, reopened]
    branches: [main]
    paths: ["src/**"]
jobs:
  review:
    runs-on: ubuntu-latest
    steps:
      - run: echo "review ran for ${{ github.event.action }}"
YMLEOF

cat > .github/workflows/nightly.yml <<'YMLEOF'
name: nightly
on:
  schedule:
    - cron: "17 3 * * *"
jobs:
  sweep:
    runs-on: ubuntu-latest
    steps:
      - run: echo "nightly ran"
YMLEOF

cat > .github/workflows/manual.yml <<'YMLEOF'
name: manual
on:
  workflow_dispatch:
    inputs:
      level:
        description: "how much to do"
        type: choice
        required: true
        options: [quick, full]
      dry:
        description: "stop before writing anything"
        type: boolean
        default: true
      note:
        description: "a line for the log"
        type: string
        default: none
jobs:
  run:
    runs-on: ubuntu-latest
    steps:
      - run: echo "manual ran at level ${{ inputs.level }}"
YMLEOF

cat > extra/both.yml <<'YMLEOF'
name: both
on:
  push:
    branches: [main]
    branches-ignore: ["wip/**"]
jobs:
  confused:
    runs-on: ubuntu-latest
    steps:
      - run: echo "both ran"
YMLEOF

printf 'alpha\n' > src/app.js
printf 'the guide\n' > docs/guide.md
printf 'the readme\n' > README.md
git add -A
git commit -q -m "the trigger workflows"

cat > "$TRIG_DIR/events/main-push.json" <<'EOF'
{
  "ref": "refs/heads/main",
  "head_commit": { "message": "a change to the source", "modified": ["src/app.js"] }
}
EOF

cat > "$TRIG_DIR/events/release-push.json" <<'EOF'
{
  "ref": "refs/heads/release",
  "head_commit": { "message": "a change to the source", "modified": ["src/app.js"] }
}
EOF

cat > "$TRIG_DIR/events/docs-push.json" <<'EOF'
{
  "ref": "refs/heads/release",
  "head_commit": { "message": "a change to the guide", "modified": ["docs/guide.md"] }
}
EOF

cat > "$TRIG_DIR/events/draft-push.json" <<'EOF'
{
  "ref": "refs/heads/release",
  "head_commit": { "message": "a draft", "added": ["docs/drafts/next.md"] }
}
EOF

cat > "$TRIG_DIR/events/old-push.json" <<'EOF'
{
  "ref": "refs/heads/release/old-1.9",
  "head_commit": { "message": "a change on an old branch", "modified": ["src/app.js"] }
}
EOF

cat > "$TRIG_DIR/events/branch-push.json" <<'EOF'
{
  "ref": "refs/heads/release/2.1",
  "head_commit": { "message": "a change on a release branch", "modified": ["src/app.js"] }
}
EOF

cat > "$TRIG_DIR/events/tag-push.json" <<'EOF'
{
  "ref": "refs/tags/v1.2.0",
  "head_commit": { "message": "the release commit", "modified": ["src/app.js"] }
}
EOF

cat > "$TRIG_DIR/events/rc-push.json" <<'EOF'
{
  "ref": "refs/tags/v1.3.0-rc1",
  "head_commit": { "message": "a candidate", "modified": ["src/app.js"] }
}
EOF

cat > "$TRIG_DIR/events/pr-opened.json" <<'EOF'
{
  "action": "opened",
  "pull_request": {
    "number": 7,
    "title": "make the source better",
    "base": { "ref": "main" },
    "head": { "ref": "work/better" }
  },
  "changed": ["src/app.js"]
}
EOF

cat > "$TRIG_DIR/events/pr-synchronize.json" <<'EOF'
{
  "action": "synchronize",
  "pull_request": {
    "number": 7,
    "title": "make the source better",
    "base": { "ref": "main" },
    "head": { "ref": "work/better" }
  },
  "changed": ["src/app.js"]
}
EOF

cat > "$TRIG_DIR/events/pr-docs.json" <<'EOF'
{
  "action": "opened",
  "pull_request": {
    "number": 8,
    "title": "fix a typo in the guide",
    "base": { "ref": "main" },
    "head": { "ref": "work/typo" }
  },
  "changed": ["docs/guide.md"]
}
EOF

cat > "$TRIG_DIR/events/dispatch.json" <<'EOF'
{
  "inputs": { "level": "full", "dry": "true" }
}
EOF

cat > "$TRIG_DIR/events/dispatch-bad.json" <<'EOF'
{
  "inputs": { "level": "everything" }
}
EOF

cat > "$TRIG_DIR/events/schedule.json" <<'EOF'
{
  "schedule": "17 3 * * *"
}
EOF

cat > "$TRIG_DIR/tools/triggers.py" <<'PYEOF'
#!/usr/bin/env python3
"""Say whether the hosted service would start a workflow for an event.

The runner on this machine selects workflows by event name alone. This
script applies the filter rules the service documents -- branches, tags,
paths, their negations and their ignore forms, pull request types and
dispatch inputs -- to a workflow and an event payload, prints one line per
decision, and ends with a verdict. It reads the workflow through yq and
contacts nothing.

  python3 triggers.py <workflow.yml> <event> <payload.json>
  python3 triggers.py --match <pattern> <name>
"""

import json
import re
import subprocess
import sys


def read_workflow(path):
	done = subprocess.run(
		["yq", "-o=json", ".", path], capture_output=True, text=True
	)
	if done.returncode != 0:
		print("cannot read %s: %s" % (path, done.stderr.strip()))
		raise SystemExit(2)
	return json.loads(done.stdout)


def to_regex(pattern):
	"""Translate a filter pattern into a regular expression.

	* matches anything but a slash, ** matches anything, ? and + are
	quantifiers on the character before them, [] is a character range.
	"""
	parts = ["^"]
	i = 0
	while i < len(pattern):
		char = pattern[i]
		if char == "*":
			if pattern[i : i + 2] == "**":
				parts.append(".*")
				i += 2
			else:
				parts.append("[^/]*")
				i += 1
		elif char in "?+":
			parts.append(char)
			i += 1
		elif char == "[":
			end = pattern.find("]", i)
			if end < 0:
				parts.append(re.escape(char))
				i += 1
			else:
				parts.append(pattern[i : end + 1])
				i = end + 1
		else:
			parts.append(re.escape(char))
			i += 1
	parts.append("$")
	return "".join(parts)


def one_matches(pattern, name):
	return re.match(to_regex(pattern), name) is not None


def included(patterns, name):
	"""Apply an ordered pattern list, where a later match wins."""
	verdict = None
	for pattern in patterns:
		negated = pattern.startswith("!")
		bare = pattern[1:] if negated else pattern
		if one_matches(bare, name):
			verdict = not negated
	if verdict is None:
		verdict = all(p.startswith("!") for p in patterns)
	return verdict


def as_list(value):
	if value is None:
		return []
	if isinstance(value, list):
		return value
	return [value]


def declared_events(section):
	if section is None:
		return {}
	if isinstance(section, str):
		return {section: {}}
	if isinstance(section, list):
		return dict((name, {}) for name in section)
	return dict((name, filters or {}) for name, filters in section.items())


def changed_files(payload):
	files = []
	commit = payload.get("head_commit") or {}
	for key in ("added", "modified", "removed"):
		files.extend(as_list(commit.get(key)))
	for commit in as_list(payload.get("commits")):
		for key in ("added", "modified", "removed"):
			files.extend(as_list(commit.get(key)))
	files.extend(as_list(payload.get("changed")))
	return files


def show(label, text):
	print("%s: %s" % (label, text))


def check_paths(filters, files):
	if "paths" in filters and "paths-ignore" in filters:
		show("invalid", "paths and paths-ignore cannot both be used")
		return False
	if not files:
		show("paths", "the payload lists no changed files")
	if "paths" in filters:
		patterns = as_list(filters["paths"])
		hits = [name for name in files if included(patterns, name)]
		show(
			"paths",
			"%s against %s -> %s"
			% (
				" ".join(files) or "nothing",
				" ".join(patterns),
				"included" if hits else "no match",
			),
		)
		return bool(hits)
	if "paths-ignore" in filters:
		patterns = as_list(filters["paths-ignore"])
		kept = [name for name in files if not included(patterns, name)]
		show(
			"paths-ignore",
			"%s against %s -> %s"
			% (
				" ".join(files) or "nothing",
				" ".join(patterns),
				"something is left" if kept else "everything is ignored",
			),
		)
		return bool(kept)
	return True


def push_rules(filters, payload):
	ref = payload.get("ref", "")
	if "branches" in filters and "branches-ignore" in filters:
		show("invalid", "branches and branches-ignore cannot both be used")
		return False
	if ref.startswith("refs/tags/"):
		name = ref[len("refs/tags/") :]
		show("ref", "%s is the tag %s" % (ref, name))
		if "branches" in filters or "branches-ignore" in filters:
			show("branches", "a tag push never matches a branch filter")
			return False
		if "tags" in filters:
			patterns = as_list(filters["tags"])
			verdict = included(patterns, name)
			show(
				"tags",
				"%s against %s -> %s"
				% (name, " ".join(patterns), "included" if verdict else "no match"),
			)
			if not verdict:
				return False
		if "tags-ignore" in filters:
			patterns = as_list(filters["tags-ignore"])
			verdict = not included(patterns, name)
			show(
				"tags-ignore",
				"%s against %s -> %s"
				% (name, " ".join(patterns), "kept" if verdict else "ignored"),
			)
			if not verdict:
				return False
		if "paths" in filters or "paths-ignore" in filters:
			show("paths", "path filters are not evaluated for a tag push")
		return True

	name = ref.split("refs/heads/")[-1]
	show("ref", "%s is the branch %s" % (ref, name))
	if "tags" in filters or "tags-ignore" in filters:
		show("tags", "a branch push never matches a tag filter")
		return False
	if "branches" in filters:
		patterns = as_list(filters["branches"])
		verdict = included(patterns, name)
		show(
			"branches",
			"%s against %s -> %s"
			% (name, " ".join(patterns), "included" if verdict else "no match"),
		)
		if not verdict:
			return False
	if "branches-ignore" in filters:
		patterns = as_list(filters["branches-ignore"])
		verdict = not included(patterns, name)
		show(
			"branches-ignore",
			"%s against %s -> %s"
			% (name, " ".join(patterns), "kept" if verdict else "ignored"),
		)
		if not verdict:
			return False
	return check_paths(filters, changed_files(payload))


def pull_request_rules(filters, payload):
	action = payload.get("action", "")
	wanted = as_list(filters.get("types")) or [
		"opened",
		"synchronize",
		"reopened",
	]
	show(
		"types",
		"%s against %s -> %s"
		% (action or "nothing", " ".join(wanted), "included" if action in wanted else "no match"),
	)
	if action not in wanted:
		return False
	base = ((payload.get("pull_request") or {}).get("base") or {}).get("ref", "")
	show("base", "the pull request targets %s" % (base or "nothing"))
	if "branches" in filters:
		patterns = as_list(filters["branches"])
		verdict = included(patterns, base)
		show(
			"branches",
			"%s against %s -> %s"
			% (base, " ".join(patterns), "included" if verdict else "no match"),
		)
		if not verdict:
			return False
	if "branches-ignore" in filters:
		patterns = as_list(filters["branches-ignore"])
		verdict = not included(patterns, base)
		show(
			"branches-ignore",
			"%s against %s -> %s"
			% (base, " ".join(patterns), "kept" if verdict else "ignored"),
		)
		if not verdict:
			return False
	return check_paths(filters, changed_files(payload))


def dispatch_rules(filters, payload):
	declared = filters.get("inputs") or {}
	supplied = payload.get("inputs") or {}
	good = True
	for name, spec in declared.items():
		spec = spec or {}
		value = supplied.get(name)
		if value is None:
			if spec.get("required"):
				show("inputs", "%s is required and was not supplied" % name)
				good = False
			else:
				fallback = spec.get("default", "")
				if isinstance(fallback, bool):
					fallback = "true" if fallback else "false"
				show(
					"inputs",
					"%s was not supplied, so the default %s is used"
					% (name, fallback),
				)
			continue
		kind = spec.get("type", "string")
		if kind == "choice":
			options = as_list(spec.get("options"))
			if value in options:
				show("inputs", "%s=%s is one of %s" % (name, value, " ".join(options)))
			else:
				show(
					"inputs",
					"%s=%s is not one of %s" % (name, value, " ".join(options)),
				)
				good = False
		elif kind == "boolean":
			if str(value) in ("true", "false"):
				show("inputs", "%s=%s is a boolean" % (name, value))
			else:
				show("inputs", "%s=%s is not true or false" % (name, value))
				good = False
		else:
			show("inputs", "%s=%s is a %s" % (name, value, kind))
	for name in supplied:
		if name not in declared:
			show("inputs", "%s was supplied but the workflow declares no such input" % name)
			good = False
	return good


def decide(workflow, event, payload):
	events = declared_events(workflow.get("on"))
	if event not in events:
		show("event", "%s is not declared in this workflow" % event)
		return False
	show("event", "%s is declared" % event)
	filters = events[event] or {}
	if event == "push":
		return push_rules(filters, payload)
	if event in ("pull_request", "pull_request_target"):
		return pull_request_rules(filters, payload)
	if event == "schedule":
		show("schedule", "the service runs this on the default branch, at best effort")
		return True
	if event == "workflow_dispatch":
		return dispatch_rules(filters, payload)
	show("filters", "none are defined for %s" % event)
	return True


def main(argv):
	if len(argv) == 4 and argv[1] == "--match":
		pattern, name = argv[2], argv[3]
		verdict = "matches" if one_matches(pattern, name) else "does not match"
		print("%s %s %s" % (name, verdict, pattern))
		return 0
	if len(argv) != 4:
		print(__doc__.strip())
		return 2
	workflow = read_workflow(argv[1])
	with open(argv[3]) as handle:
		payload = json.load(handle)
	verdict = decide(workflow, argv[2], payload)
	print("verdict: would %srun" % ("" if verdict else "not "))
	return 0 if verdict else 1


if __name__ == "__main__":
	raise SystemExit(main(sys.argv))
PYEOF
chmod +x "$TRIG_DIR/tools/triggers.py"

cat > "$TRIG_DIR/tools/cases.txt" <<'EOF'
simple.yml push main-push.json run
ci.yml push main-push.json run
ci.yml pull_request pr-opened.json run
mainline.yml push main-push.json run
mainline.yml push branch-push.json run
mainline.yml push old-push.json skip
mainline.yml push tag-push.json skip
docs.yml push docs-push.json run
docs.yml push release-push.json skip
docs.yml push draft-push.json skip
docs.yml push main-push.json skip
quiet.yml push main-push.json run
quiet.yml push docs-push.json skip
tags.yml push tag-push.json run
tags.yml push rc-push.json skip
tags.yml push main-push.json skip
review.yml pull_request pr-opened.json run
review.yml pull_request pr-synchronize.json skip
review.yml pull_request pr-docs.json skip
review.yml push main-push.json skip
nightly.yml schedule schedule.json run
manual.yml workflow_dispatch dispatch.json run
manual.yml workflow_dispatch dispatch-bad.json skip
EOF

cat > "$TRIG_DIR/tools/contract.sh" <<'SHEOF'
#!/bin/sh
# Check every case in cases.txt against the trigger rules, and report the
# ones that disagree with what the table says should happen.
set -u
D=$(cd "$(dirname "$0")/.." && pwd)
cases="$D/tools/cases.txt"
good=0
bad=0
while read -r workflow event payload want; do
	[ -n "${workflow:-}" ] || continue
	case "$workflow" in \#*) continue ;; esac
	if python3 "$D/tools/triggers.py" "$D/work/.github/workflows/$workflow" \
		"$event" "$D/events/$payload" > /dev/null 2>&1; then
		got=run
	else
		got=skip
	fi
	if [ "$got" = "$want" ]; then
		good=$((good + 1))
	else
		bad=$((bad + 1))
		echo "disagrees: $workflow $event $payload wanted $want got $got"
	fi
done < "$cases"
echo "$good of $((good + bad)) as the table says"
[ "$bad" = "0" ]
SHEOF
chmod +x "$TRIG_DIR/tools/contract.sh"
