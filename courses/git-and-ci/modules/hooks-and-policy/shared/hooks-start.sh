# A repository and a folder of ready-made hooks that are not installed yet.
# HOOKS_DIR is the learner's working folder. It holds book, a repository with one commit and a
# subdirectory to run commands from, and policy, three small hook scripts of the kind a team keeps
# in a shared folder. None of the three is executable: that is deliberate, because a hook without
# the executable bit is the single most common reason a hook does nothing, and the lesson starts
# by walking into it.
# The commit has a fixed date, identity and content, so every hash is the same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${HOOKS_DIR:=/home/learner/lab/hooks-and-policy/discovery}"
if [ -d "$HOOKS_DIR" ]; then
  exit 0
fi

mkdir -p "$HOOKS_DIR/policy"
cd "$HOOKS_DIR"

# reports where Git ran it and what Git told it, and allows the commit
cat > policy/pre-commit <<'HOOK'
#!/bin/sh
# Say where this hook was run and what the environment says, then allow the commit.
echo "pre-commit: cwd is $(pwd)"
echo "pre-commit: GIT_DIR is ${GIT_DIR:-not set}"
echo "pre-commit: GIT_INDEX_FILE is ${GIT_INDEX_FILE:-not set}"
echo "pre-commit: GIT_AUTHOR_NAME is ${GIT_AUTHOR_NAME:-not set}"
exit 0
HOOK

# reports its arguments and anything handed to it on standard input
cat > policy/post-checkout <<'HOOK'
#!/bin/sh
# Say how many arguments arrived and what they were, then read standard input to the end.
echo "post-checkout: $# arguments: $*"
while IFS= read -r line; do
  echo "post-checkout: on stdin: $line"
done
exit 0
HOOK

# refuses everything, to show what a non-zero exit does to the command that called it
cat > policy/refuse-commit <<'HOOK'
#!/bin/sh
# Refuse every commit. Installed as pre-commit, this is what a failing check looks like.
echo "refuse-commit: the yard is closed, nothing goes in today" >&2
exit 1
HOOK

# left at mode 644 on purpose
chmod 644 policy/pre-commit policy/post-checkout policy/refuse-commit

git init -q -b main book
cd "$HOOKS_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

printf '%s\n' \
  'The yard opens at five.' \
  'The gate is locked at nine.' \
  > yard.md

mkdir -p notes
printf '%s\n' 'The compost contract runs out in March.' > notes/compost.md

git add .
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'
