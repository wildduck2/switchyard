set -eu
# A local origin whose hook writes down every push, a clone with one workflow, and the tool that
# turns what the server logged into the push event a hosted CI would have been sent.
: "${CI_DIR:=/home/learner/lab/ci-fundamentals/first}"
if [ -d "$CI_DIR" ]; then exit 0; fi
mkdir -p "$CI_DIR"
cd "$CI_DIR"
mkdir -p records events tools

export GIT_AUTHOR_NAME="J Lerner" GIT_AUTHOR_EMAIL="jl@example.invalid"
export GIT_COMMITTER_NAME="J Lerner" GIT_COMMITTER_EMAIL="jl@example.invalid"
export GIT_AUTHOR_DATE="2026-09-10T09:00:00+0000" GIT_COMMITTER_DATE="2026-09-10T09:00:00+0000"

# the server: a bare repository whose post-receive hook writes down exactly what it was told
git init -q --bare origin.git
cat > origin.git/hooks/post-receive <<'HOOK'
#!/bin/sh
# One line of standard input per updated ref: the value it had, the value it has now, its name.
while read -r before after ref; do
	printf '%s %s %s\n' "$ref" "$before" "$after" >> "$GIT_DIR/received.log"
	echo "received $ref at $(git rev-parse --short "$after")"
done
HOOK
chmod +x origin.git/hooks/post-receive

# the tool: the server's log line in, a GitHub push event out
cat > tools/event.sh <<'TOOL'
#!/bin/sh
# The push event a hosted CI would have been sent, built from the last line the server logged.
set -eu
zero=0000000000000000000000000000000000000000
set -- $(tail -n 1 "$1")
jq -n --arg ref "$1" --arg before "$2" --arg after "$3" --arg zero "$zero" '{
  ref: $ref,
  before: $before,
  after: $after,
  created: ($before == $zero),
  deleted: false,
  forced: false,
  head_commit: { id: $after },
  pusher: { name: "jlerner", email: "jl@example.invalid" },
  repository: { full_name: "lab/app", default_branch: "main" }
}'
TOOL
chmod +x tools/event.sh

# the project: three lines, a test that fails when they shout, and one workflow
git init -q -b main work
cd work
git config set user.name "J Lerner"
git config set user.email "jl@example.invalid"
printf 'alpha\nbeta\ngamma\n' > core.txt
cat > test.sh <<'SH'
#!/bin/sh
# The project's whole test suite: core.txt is written in lower case.
if grep -q '[A-Z]' core.txt; then
	echo "core.txt shouts: $(grep -n '[A-Z]' core.txt | head -1)"
	exit 1
fi
echo "core.txt is quiet"
SH
chmod +x test.sh
printf '.env\n' > .gitignore
mkdir -p .github/workflows
cat > .github/workflows/ci.yml <<'YML'
name: ci
on: [push]

jobs:
  check:
    name: check
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - name: record what the run was given
        run: |
          printf 'event %s\nref %s\ntype %s\nsha %s\n' \
            "$GITHUB_EVENT_NAME" "$GITHUB_REF" "$GITHUB_REF_TYPE" "$GITHUB_SHA" \
            > "$LAB/records/check.txt"
      - name: run the tests
        run: sh test.sh

  release:
    name: release
    needs: check
    if: startsWith(github.ref, 'refs/tags/')
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - name: build the artifact the tag names
        run: |
          v="${GITHUB_REF#refs/tags/}"
          mkdir -p "$LAB/dist"
          tar --sort=name --owner=0 --group=0 --numeric-owner --mtime=@1789117200 \
            -czf "$LAB/dist/app-$v.tar.gz" core.txt test.sh
          printf '%s %s %s\n' "$v" "$GITHUB_SHA" \
            "$(sha256sum "$LAB/dist/app-$v.tar.gz" | cut -c1-16)" > "$LAB/records/release.txt"

  deploy:
    name: deploy
    needs: release
    if: startsWith(github.ref, 'refs/tags/')
    runs-on: ubuntu-latest
    steps:
      - name: require an approval for this tag
        run: |
          v="${GITHUB_REF#refs/tags/}"
          if ! grep -q "^$v\$" "$LAB/approved" 2>/dev/null; then
            echo "no approval on file for $v"
            exit 1
          fi
      - name: put the artifact live
        run: |
          v="${GITHUB_REF#refs/tags/}"
          mkdir -p "$LAB/live"
          cp "$LAB/dist/app-$v.tar.gz" "$LAB/live/app.tar.gz"
          printf '%s %s %s\n' "$v" "$GITHUB_SHA" \
            "$(sha256sum "$LAB/live/app.tar.gz" | cut -c1-16)" > "$LAB/records/deploy.txt"
YML
git add -A
git commit -q -m "the first import"
git remote add origin ../origin.git
printf 'LAB=%s\n' "$CI_DIR" > .env

# where a task starts from: CI_PUSHED leaves main on the server, CI_TAGGED leaves the tag there too
# and the event file that push produced
if [ -n "${CI_PUSHED:-}${CI_TAGGED:-}" ]; then
	git push -q -u origin main 2>/dev/null
fi
if [ -n "${CI_TAGGED:-}" ]; then
	git tag -a v2.0.0 -m "the second release"
	git push -q origin v2.0.0 2>/dev/null
	sh "$CI_DIR/tools/event.sh" "$CI_DIR/origin.git/received.log" > "$CI_DIR/events/tag.json"
fi
