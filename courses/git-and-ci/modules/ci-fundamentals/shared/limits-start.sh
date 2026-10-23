: "${LIMITS_DIR:=/home/learner/lab/ci-fundamentals/limits}"

if [ -d "$LIMITS_DIR" ]; then exit 0; fi

mkdir -p "$LIMITS_DIR"
cd "$LIMITS_DIR"
mkdir -p events hosted local tools

git init -q -b main work
cd work
git config set user.name "J Lerner"
git config set user.email "jl@example.invalid"
mkdir -p .github/workflows extra docs

cat > .github/workflows/limits.yml <<'YMLEOF'
name: limits
on: [push, workflow_dispatch]

jobs:
  token:
    runs-on: ubuntu-latest
    permissions: {}
    steps:
      - run: |
          echo "secret token length ${#TOKEN}"
          echo "context token length ${#CTX}"
        env:
          TOKEN: ${{ secrets.GITHUB_TOKEN }}
          CTX: ${{ github.token }}

  first:
    runs-on: ubuntu-latest
    concurrency:
      group: deploy
      cancel-in-progress: true
    steps:
      - run: echo "first started"; sleep 2; echo "first finished"

  second:
    runs-on: ubuntu-latest
    concurrency:
      group: deploy
      cancel-in-progress: true
    steps:
      - run: echo "second started"; sleep 2; echo "second finished"

  gated:
    runs-on: ubuntu-latest
    environment:
      name: production
      url: https://example.invalid/app
    steps:
      - run: echo "deploying to production"

  elsewhere:
    runs-on: windows-latest
    steps:
      - run: echo "this one needs a windows runner"
YMLEOF

cat > .github/workflows/nightly.yml <<'YMLEOF'
name: nightly
on:
  schedule:
    - cron: "every night at three"

jobs:
  nightly:
    runs-on: ubuntu-latest
    steps:
      - run: echo "nightly ran for event ${{ github.event_name }}"
YMLEOF

cat > extra/writer.yml <<'YMLEOF'
name: writer
on: [push]
jobs:
  writer:
    runs-on: ubuntu-latest
    steps:
      - run: |
          echo "hostname is $(hostname)"
          echo "workspace is $GITHUB_WORKSPACE"
          date > /var/tmp/limits-marker.txt
          echo "wrote the marker"
YMLEOF

cat > extra/numbers.yml <<'YMLEOF'
name: numbers
on: [push]
jobs:
  numbers:
    runs-on: ubuntu-latest
    steps:
      - run: |
          echo "run_id=${{ github.run_id }}"
          echo "run_number=${{ github.run_number }}"
          echo "run_attempt=${{ github.run_attempt }}"
          echo "server=${{ github.server_url }}"
          echo "api=${{ github.api_url }}"
          echo "runner_name=${{ runner.name }}"
          echo "runner_os=${{ runner.os }}"
YMLEOF

cat > extra/slow.yml <<'YMLEOF'
name: slow
on: [push]
jobs:
  slow:
    runs-on: ubuntu-latest
    steps:
      - timeout-minutes: 1
        run: |
          echo "the slow step started"
          sleep 70
          echo "the slow step finished"
YMLEOF

cat > extra/filters.yml <<'YMLEOF'
name: filters
on:
  push:
    branches: [release]
    paths: ["docs/**"]
jobs:
  only_release:
    runs-on: ubuntu-latest
    steps:
      - run: echo "the filtered job ran"
YMLEOF

cat > extra/graph.yml <<'YMLEOF'
name: graph
on: [push]
jobs:
  one:
    runs-on: ubuntu-latest
    needs: [nosuchjob]
    steps:
      - run: echo "one ran"
YMLEOF

cat > extra/cycle.yml <<'YMLEOF'
name: cycle
on: [push]
jobs:
  a:
    runs-on: ubuntu-latest
    needs: [b]
    steps:
      - run: echo "a ran"
  b:
    runs-on: ubuntu-latest
    needs: [a]
    steps:
      - run: echo "b ran"
YMLEOF

printf 'alpha\n' > core.txt
printf 'the guide\n' > docs/guide.md
printf 'LAB=%s\n' "$LIMITS_DIR" > .env
printf '.env\n' > .gitignore
git add -A
git commit -q -m "the limits workflows"

printf 'beta\n' >> core.txt
git commit -qam "a change outside the docs"

SHA=$(git rev-parse HEAD)

cat > "$LIMITS_DIR/events/main-push.json" <<EOF
{
  "ref": "refs/heads/main",
  "after": "$SHA",
  "head_commit": { "id": "$SHA", "message": "the limits workflows", "modified": ["core.txt"] }
}
EOF

cat > "$LIMITS_DIR/events/release-push.json" <<EOF
{
  "ref": "refs/heads/release",
  "after": "$SHA",
  "head_commit": { "id": "$SHA", "message": "the limits workflows", "modified": ["docs/guide.md"] }
}
EOF

cat > "$LIMITS_DIR/hosted/record.txt" <<'EOF'
cron_evaluated=yes
filter_evaluated=yes
token_minted=yes
permissions_enforced=yes
concurrency_enforced=yes
environment_gate=yes
all_platforms_run=yes
run_number_increments=yes
EOF

cat > "$LIMITS_DIR/tools/record.sh" <<'SHEOF'
#!/bin/sh
# Record what the local runner actually enforces, in the same eight keys
# the hand-written hosted record uses. Every answer comes from a run.
set -u
D=$(cd "$(dirname "$0")/.." && pwd)
cd "$D/work" || exit 1
mkdir -p "$D/local"
out="$D/local/record.txt"
: > "$out"

if act schedule --job nightly 2>/dev/null | grep -q "| nightly ran"; then
	echo "cron_evaluated=no" >> "$out"
else
	echo "cron_evaluated=yes" >> "$out"
fi

if act push -W extra/filters.yml 2>/dev/null | grep -q "| the filtered job ran"; then
	echo "filter_evaluated=no" >> "$out"
else
	echo "filter_evaluated=yes" >> "$out"
fi

bare=$(act push --job token 2>/dev/null | sed -n 's/.*| secret token length //p')
if [ "$bare" = "0" ]; then
	echo "token_minted=no" >> "$out"
else
	echo "token_minted=yes" >> "$out"
fi

given=$(act push --job token -s GITHUB_TOKEN=labtoken 2>/dev/null | sed -n 's/.*| secret token length //p')
if [ "$given" = "0" ]; then
	echo "permissions_enforced=yes" >> "$out"
else
	echo "permissions_enforced=no" >> "$out"
fi

whole=$(mktemp)
act push > "$whole" 2>/dev/null
if [ "$(grep -c '| .* finished' "$whole")" = "2" ]; then
	echo "concurrency_enforced=no" >> "$out"
else
	echo "concurrency_enforced=yes" >> "$out"
fi
if grep -q "| deploying to production" "$whole"; then
	echo "environment_gate=no" >> "$out"
else
	echo "environment_gate=yes" >> "$out"
fi
if grep -q "Skipping unsupported platform" "$whole"; then
	echo "all_platforms_run=no" >> "$out"
else
	echo "all_platforms_run=yes" >> "$out"
fi
rm -f "$whole"

one=$(act push -W extra/numbers.yml 2>/dev/null | sed -n 's/.*| run_number=//p')
two=$(act push -W extra/numbers.yml 2>/dev/null | sed -n 's/.*| run_number=//p')
if [ "$one" = "$two" ]; then
	echo "run_number_increments=no" >> "$out"
else
	echo "run_number_increments=yes" >> "$out"
fi

echo "wrote $out"
SHEOF
chmod +x "$LIMITS_DIR/tools/record.sh"
