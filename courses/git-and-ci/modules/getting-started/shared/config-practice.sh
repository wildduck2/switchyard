# An empty repository with an email override to inspect or repair. CONFIG_REPO may be set by a
# task before this file is included. Keep an existing repository, including the learner's edits.
# No global settings are written: discovering their scope is the exercise.
set -eu
: "${CONFIG_REPO:=/home/learner/lab/getting-started/setting-up-git/work}"
if git -C "$CONFIG_REPO" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$CONFIG_REPO"
cd "$CONFIG_REPO"
git init -b main -q
git config set --local user.email old@example.com
