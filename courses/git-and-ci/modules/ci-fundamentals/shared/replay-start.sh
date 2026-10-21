: "${REPLAY_DIR:=/home/learner/lab/ci-fundamentals/replay}"

if [ -d "$REPLAY_DIR" ]; then exit 0; fi

mkdir -p "$REPLAY_DIR"
cd "$REPLAY_DIR"
mkdir -p events env store-a store-b

git init -q --bare -b main origin.git
git clone -q origin.git work 2>/dev/null
cd work
git config set user.name "J Lerner"
git config set user.email "jl@example.invalid"

mkdir -p .github/workflows
cat > .github/workflows/replay.yml <<'YMLEOF'
name: replay
on: [push, workflow_dispatch]

jobs:
  record:
    runs-on: ubuntu-latest
    steps:
      - run: |
          {
            echo "event=${{ github.event_name }}"
            echo "ref=${{ github.ref }}"
            echo "ref_name=${{ github.ref_name }}"
            echo "sha=${{ github.sha }}"
            echo "actor=${{ github.actor }}"
            echo "repository=${{ github.repository }}"
            echo "message=${{ github.event.head_commit.message }}"
            echo "input_level=${{ github.event.inputs.level }}"
            echo "flavour=${BUILD_FLAVOUR:-unset}"
            echo "lab=${LAB:-unset}"
            echo "release=$(. /etc/os-release; echo $VERSION_ID)"
          } | tee manifest.txt
      - run: |
          if [ -z "${ACTIONS_RUNTIME_URL:-}" ]; then
            echo "no artifact server: the manifest stays in the workspace"
            exit 0
          fi
          api="${ACTIONS_RUNTIME_URL}_apis/pipelines/workflows/${GITHUB_RUN_ID}/artifacts?api-version=6.0-preview"
          auth="Authorization: Bearer ${ACTIONS_RUNTIME_TOKEN}"
          url=$(curl -sS -X POST "$api" -H "$auth" -H 'Content-Type: application/json' \
                 -d '{"Type":"actions_storage","Name":"manifest"}' \
                | sed -n 's/.*"fileContainerResourceUrl":"\([^"]*\)".*/\1/p')
          size=$(wc -c < manifest.txt)
          curl -sS -X PUT "$url?itemPath=manifest%2Fmanifest.txt" -H "$auth" \
            -H 'Content-Type: application/octet-stream' \
            -H "Content-Range: bytes 0-$((size - 1))/$size" \
            --data-binary @manifest.txt > /dev/null
          curl -sS -X PATCH "$api" -H "$auth" -H 'Content-Type: application/json' \
            -d "{\"Size\":$size}" > /dev/null
          echo "recorded manifest/manifest.txt, $size bytes"
YMLEOF

printf 'alpha\nbeta\n' > core.txt
printf 'LAB=%s\nBUILD_FLAVOUR=plain\n' "$REPLAY_DIR" > .env
printf '.env\nmanifest.txt\n' > .gitignore
git add -A
git commit -q -m "the first import"
git push -q origin main

printf 'gamma\n' >> core.txt
git commit -qam "a second commit"
git push -q origin main

SHA=$(git rev-parse HEAD)
OLD=$(git rev-parse HEAD~1)

cat > "$REPLAY_DIR/events/push.json" <<EOF
{
  "ref": "refs/heads/main",
  "before": "$OLD",
  "after": "$SHA",
  "repository": { "full_name": "lab/replay", "default_branch": "main" },
  "pusher": { "name": "jlerner" },
  "head_commit": { "id": "$SHA", "message": "a second commit" }
}
EOF

sed 's|refs/heads/main|refs/heads/release|' "$REPLAY_DIR/events/push.json" \
	> "$REPLAY_DIR/events/release.json"

cat > "$REPLAY_DIR/events/dispatch.json" <<EOF
{
  "ref": "refs/heads/main",
  "repository": { "full_name": "lab/replay", "default_branch": "main" },
  "inputs": { "level": "full" }
}
EOF

printf 'level=quick\n' > "$REPLAY_DIR/events/dispatch.input"
printf 'LAB=%s\nBUILD_FLAVOUR=rich\n' "$REPLAY_DIR" > "$REPLAY_DIR/env/rich.env"
printf 'BUILD_FLAVOUR=rich\n' > "$REPLAY_DIR/env/only-flavour.env"
