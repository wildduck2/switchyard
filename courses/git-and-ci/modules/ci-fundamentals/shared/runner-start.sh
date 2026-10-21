#!/bin/sh
# A repository whose jobs ask where they are running: who they are, what the
# filesystem looks like, which tools exist, and what the job before them left.
set -eu
: "${RUN_DIR:=/home/learner/lab/ci-fundamentals/runner}"
if [ -d "$RUN_DIR" ]; then exit 0; fi

mkdir -p "$RUN_DIR/out"
printf 'a file on the machine\n' > "$RUN_DIR/out/note.txt"
cd "$RUN_DIR"

export GIT_AUTHOR_NAME="J Lerner" GIT_AUTHOR_EMAIL="jl@example.invalid"
export GIT_COMMITTER_NAME="J Lerner" GIT_COMMITTER_EMAIL="jl@example.invalid"
export GIT_AUTHOR_DATE="2026-09-14T09:00:00+0000" GIT_COMMITTER_DATE="2026-09-14T09:00:00+0000"

git init -q -b main work
cd work
git config set user.name "J Lerner"
git config set user.email "jl@example.invalid"

printf 'alpha\nbeta\ngamma\n' > core.txt
mkdir -p .github/workflows

cat > .github/workflows/runner.yml <<'EOF'
name: runner
on: [push]
jobs:
  where:
    runs-on: ubuntu-latest
    steps:
      - run: 'whoami; id -u; hostname'
      - run: 'head -2 /etc/os-release'
      - run: 'pwd; echo "workspace=$GITHUB_WORKSPACE"; ls -A | wc -l'
      - run: 'ls /home'

  tools:
    runs-on: ubuntu-latest
    steps:
      - run: 'git --version'
      - run: 'node --version'

  outside:
    runs-on: ubuntu-latest
    steps:
      - run: 'echo "lab=$LAB"'
      - run: 'cat $LAB/note.txt'

  first:
    runs-on: ubuntu-latest
    steps:
      - run: 'echo "workspace=$GITHUB_WORKSPACE"; echo "the first job was here" > leftover.txt; ls -A'

  second:
    needs: first
    runs-on: ubuntu-latest
    steps:
      - run: 'echo "workspace=$GITHUB_WORKSPACE"; cat leftover.txt'

  boom:
    runs-on: ubuntu-latest
    steps:
      - run: 'echo before; exit 3'
      - run: 'echo after'
EOF

printf 'LAB=%s\n' "$RUN_DIR/out" > .env
printf '.env\n' > .gitignore

git add -A
git commit -q -m "the first import"

# The runner image this lab maps the label to. The node's engine starts empty and
# pulls through the sandbox mirror, so ask for it once rather than once per run.
docker image inspect ubuntu:24.04 > /dev/null 2>&1 || docker pull -q ubuntu:24.04 > /dev/null
