: "${MATRIX_DIR:=/home/learner/lab/github-actions/matrices}"

if [ -d "$MATRIX_DIR" ]; then exit 0; fi

mkdir -p "$MATRIX_DIR"
cd "$MATRIX_DIR"
mkdir -p tools

git init -q -b main work
cd work
git config set user.name "J Lerner"
git config set user.email "jl@example.invalid"
mkdir -p .github/workflows extra

cat > .github/workflows/basic.yml <<'YMLEOF'
name: basic
on: push
jobs:
  build:
    runs-on: ubuntu-latest
    strategy:
      matrix:
        node: [20, 22]
        target: [debug, release]
    steps:
      - run: echo "node ${{ matrix.node }} target ${{ matrix.target }}"
YMLEOF

cat > .github/workflows/trimmed.yml <<'YMLEOF'
name: trimmed
on: push
jobs:
  build:
    runs-on: ubuntu-latest
    strategy:
      matrix:
        node: [20, 22]
        target: [debug, release]
        exclude:
          - node: 20
            target: release
        include:
          - node: 24
            target: release
            flavour: fresh
    steps:
      - run: echo "node ${{ matrix.node }} target ${{ matrix.target }} flavour [${{ matrix.flavour }}]"
YMLEOF

cat > .github/workflows/five.yml <<'YMLEOF'
name: five
on: push
jobs:
  b:
    runs-on: ubuntu-latest
    strategy:
      fail-fast: false
      matrix:
        fruit: [plum, pear]
        size: [small, big]
        include:
          - fruit: plum
            note: both-plums
          - fruit: fig
            size: huge
          - size: small
            tag: every-small
    steps:
      - run: echo "v ${{ matrix.fruit }} ${{ matrix.size }} note=[${{ matrix.note }}] tag=[${{ matrix.tag }}]"
YMLEOF

cat > .github/workflows/nofail.yml <<'YMLEOF'
name: nofail
on: push
jobs:
  try:
    runs-on: ubuntu-latest
    strategy:
      fail-fast: false
      matrix:
        n: [1, 2, 3]
    steps:
      - run: |
          echo "starting ${{ matrix.n }}"
          test "${{ matrix.n }}" != "2"
YMLEOF

cat > .github/workflows/ordered.yml <<'YMLEOF'
name: ordered
on: push
jobs:
  b:
    runs-on: ubuntu-latest
    strategy:
      max-parallel: 1
      matrix:
        n: [1, 2, 3]
    steps:
      - run: echo "variant ${{ matrix.n }}"
YMLEOF

cat > .github/workflows/three.yml <<'YMLEOF'
name: three
on: push
jobs:
  linux:
    runs-on: ubuntu-latest
    steps:
      - run: echo "linux ran"
  windows:
    runs-on: windows-latest
    steps:
      - run: echo "windows ran"
  mac:
    runs-on: macos-latest
    steps:
      - run: echo "mac ran"
YMLEOF

cat > .github/workflows/platforms.yml <<'YMLEOF'
name: platforms
on: push
jobs:
  build:
    runs-on: ${{ matrix.os }}
    strategy:
      fail-fast: false
      matrix:
        os: [ubuntu-latest, windows-latest, macos-latest]
        node: [20, 22]
        exclude:
          - os: macos-latest
            node: 20
    steps:
      - run: echo "node ${{ matrix.node }} on ${{ matrix.os }}"
YMLEOF

cat > extra/badlabel.yml <<'YMLEOF'
name: badlabel
on: push
jobs:
  build:
    runs-on: ${{ matrix.os }}
    strategy:
      matrix:
        os: [ubuntu-latest, ubuntu-18.04]
        node: [22]
    steps:
      - run: echo "node ${{ matrix.node }} on ${{ matrix.os }}"
YMLEOF

cat > extra/nokey.yml <<'YMLEOF'
name: nokey
on: push
jobs:
  build:
    runs-on: ${{ matrix.os }}
    strategy:
      matrix:
        os: [ubuntu-latest]
        include:
          - os: windows-latest
    steps:
      - run: echo "node ${{ matrix.node }} on ${{ matrix.os }}"
YMLEOF

git add -A >/dev/null 2>&1
git -c user.name="J Lerner" -c user.email="jl@example.invalid" commit -qm "the matrix lab" >/dev/null 2>&1

cat > "$MATRIX_DIR/tools/schema.yml" <<'YMLEOF'
# What a matrix in this repository is allowed to declare. The labels are the
# runners the project pays for; runnable lists the ones this machine can
# actually execute, which is a shorter list and always will be.
labels:
  - ubuntu-latest
  - ubuntu-24.04
  - windows-latest
  - macos-latest
runnable:
  - ubuntu-latest
  - ubuntu-24.04
required:
  - node
max-variants: 12
YMLEOF

cat > "$MATRIX_DIR/tools/matrix.py" <<'PYEOF'
"""Expand a job's matrix the way GitHub documents it, and check the result
against a schema. Nothing here runs a job: expansion is arithmetic on the
workflow file, which is why it can answer for runners this machine has not
got.

	python3 matrix.py expand <workflow.yml> <job>
	python3 matrix.py check  <workflow.yml> <job> <schema.yml>

expand prints one line per variant and the count. check prints one line per
rule it applied and exits 1 if any variant breaks one.
"""

import json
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


def as_list(value):
	if value is None:
		return []
	if isinstance(value, list):
		return value
	return [value]


def product(keys, matrix):
	"""The cartesian product of the base keys, in declaration order."""
	rows = [{}]
	for key in keys:
		values = as_list(matrix.get(key))
		rows = [dict(row, **{key: value}) for row in rows for value in values]
	return rows


def matches(row, spec):
	"""True when every key the spec names has that value in the row."""
	for key, value in spec.items():
		if key not in row or row[key] != value:
			return False
	return True


def expand(matrix):
	"""Base product, then exclude, then include -- in that order, because
	exclude cannot remove anything include added."""
	base_keys = [k for k in matrix.keys() if k not in ("include", "exclude")]
	rows = product(base_keys, matrix)

	for spec in as_list(matrix.get("exclude")):
		rows = [row for row in rows if not matches(row, spec)]

	for spec in as_list(matrix.get("include")):
		overlap = {k: v for k, v in spec.items() if k in base_keys}
		extra = {k: v for k, v in spec.items() if k not in base_keys}
		hit = [row for row in rows if matches(row, overlap)] if overlap else []
		if hit:
			for row in hit:
				row.update(extra)
		else:
			rows.append(dict(spec))

	return rows


def label_of(runs_on, row):
	"""The runner label a variant resolves to. An expression naming a matrix
	key takes that key's value; anything else is the literal text."""
	text = str(runs_on).strip()
	if text.startswith("${{") and text.endswith("}}"):
		inner = text[3:-2].strip()
		if inner.startswith("matrix."):
			return str(row.get(inner[len("matrix."):], ""))
	return text


def describe(row):
	return " ".join("%s=%s" % (k, row[k]) for k in sorted(row))


def job_of(path, name):
	doc = read_yaml(path)
	jobs = doc.get("jobs") or {}
	if name not in jobs:
		sys.stderr.write("no job called %s in %s\n" % (name, path))
		sys.exit(2)
	return jobs[name]


def do_expand(path, name):
	job = job_of(path, name)
	strategy = job.get("strategy") or {}
	matrix = strategy.get("matrix") or {}
	rows = expand(matrix)
	for row in rows:
		print("variant: %s" % describe(row))
	print("variants: %d" % len(rows))
	print("fail-fast: %s" % str(strategy.get("fail-fast", True)).lower())
	print("max-parallel: %s" % strategy.get("max-parallel", "unset"))
	return 0


def do_check(path, name, schema_path):
	schema = read_yaml(schema_path)
	labels = as_list(schema.get("labels"))
	runnable = as_list(schema.get("runnable"))
	required = as_list(schema.get("required"))
	ceiling = schema.get("max-variants")

	job = job_of(path, name)
	strategy = job.get("strategy") or {}
	rows = expand(strategy.get("matrix") or {})
	runs_on = job.get("runs-on", "")

	bad = 0
	here = 0
	for row in rows:
		label = label_of(runs_on, row)
		if label not in labels:
			print("label: %s is not one of %s" % (label, " ".join(labels)))
			bad += 1
		elif label in runnable:
			here += 1
		missing = [k for k in required if not row.get(k)]
		if missing:
			print("keys: %s has no %s" % (describe(row), " ".join(missing)))
			bad += 1

	if ceiling is not None and len(rows) > ceiling:
		print("count: %d variants is more than the %d allowed" % (len(rows), ceiling))
		bad += 1

	print("declared: %d variants" % len(rows))
	print("runnable here: %d of %d" % (here, len(rows)))
	print("problems: %d" % bad)
	return 1 if bad else 0


def main(argv):
	if len(argv) >= 4 and argv[1] == "expand":
		return do_expand(argv[2], argv[3])
	if len(argv) >= 5 and argv[1] == "check":
		return do_check(argv[2], argv[3], argv[4])
	sys.stderr.write(__doc__)
	return 2


if __name__ == "__main__":
	sys.exit(main(sys.argv))
PYEOF

cat > "$MATRIX_DIR/tools/cases.txt" <<'EOF'
basic.yml build 4
trimmed.yml build 4
five.yml b 5
nofail.yml try 3
ordered.yml b 3
platforms.yml build 5
EOF

cat > "$MATRIX_DIR/tools/contract.sh" <<'SHEOF'
#!/bin/sh
# Every line of cases.txt names a workflow, a job and how many variants its
# matrix should expand to. Expansion is arithmetic, so this is a test.
set -u
D=$(cd "$(dirname "$0")/.." && pwd)
W=$D/work
ok=0
all=0
while read -r file job want; do
	[ -n "${file:-}" ] || continue
	all=$((all + 1))
	if [ -f "$W/.github/workflows/$file" ]; then
		path=$W/.github/workflows/$file
	else
		path=$W/extra/$file
	fi
	got=$(python3 "$D/tools/matrix.py" expand "$path" "$job" | sed -n 's/^variants: //p')
	if [ "$got" = "$want" ]; then
		ok=$((ok + 1))
	else
		echo "disagrees: $file $job wanted $want got ${got:-none}"
	fi
done < "$D/tools/cases.txt"
echo "$ok of $all as the table says"
[ "$ok" = "$all" ]
SHEOF
chmod +x "$MATRIX_DIR/tools/contract.sh"
