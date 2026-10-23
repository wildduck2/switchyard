# A small repository with a bare repository beside it to push to. HOOKS_DIR is the folder that holds both
# and HOOKS_SHAPE decides what is already set up inside the working one:
#   plain  nothing but the repository and an empty shared.git it can push to
#   armed  githooks/pre-commit is written, committed and in use through core.hooksPath, and main has
#          already been pushed to shared.git
# The hook refuses a commit whose added lines still say TODO, and leaves its own directory out of the
# search so that it does not match itself. An existing repository is left alone, so pressing the setup
# button twice cannot rebuild it under a solution. The dates and the identity are fixed, so every commit
# has the same hash for everybody; the identity is --local, so a learner who has configured none still
# gets commits and their --global settings are untouched.
set -eu
: "${HOOKS_DIR:=/home/learner/lab/advanced-git/hooks}"
: "${HOOKS_SHAPE:=plain}"
if git -C "$HOOKS_DIR/yard" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$HOOKS_DIR"
cd "$HOOKS_DIR"
git init -q --bare -b main shared.git
git init -q -b main yard
cd yard
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com
git remote add origin ../shared.git
printf 'The yard opens at five.\n' > yard.md
git add yard.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'

if [ "$HOOKS_SHAPE" = armed ]; then
  mkdir githooks
  cat > githooks/pre-commit <<'SH'
#!/bin/sh
# Refuse a commit whose added lines still say TODO. The hooks themselves are left out of the
# search, because this file would otherwise match itself.
staged="git diff --cached -U0 -- . :(exclude)githooks"
if $staged | grep -q "^+.*TODO"; then
  echo "pre-commit: a staged line still says TODO" >&2
  exit 1
fi
echo "pre-commit: checked $(git diff --cached --name-only | wc -l) staged files"
SH
  chmod +x githooks/pre-commit
  git config set --local core.hooksPath githooks
  git add githooks/pre-commit
  GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
    git commit -q -m 'Add a pre-commit hook' >/dev/null 2>&1
  git push -q origin main
fi
