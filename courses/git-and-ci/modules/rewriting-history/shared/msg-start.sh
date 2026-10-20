# Three commits whose metadata needs work: one authored by somebody else, one with a typo in its subject
# and the wrong author on it. MSG_DIR is the folder that holds the repository and MSG_SHAPE decides what
# the messages carry:
#   plain     nothing but a subject on each commit
#   reviewed  the first two commits also carry a Reviewed-by trailer
# An existing repository is left alone, so pressing the setup button twice cannot rebuild it under a
# solution. The dates and the identities are fixed, so every commit has the same hash for everybody; the
# identity is --local, so a learner who has configured none still gets commits and their --global settings
# are untouched.
set -eu
: "${MSG_DIR:=/home/learner/lab/rewriting-history/messages}"
: "${MSG_SHAPE:=plain}"
if git -C "$MSG_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$MSG_DIR"
cd "$MSG_DIR"
git init -b main -q
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

printf 'The yard opens at five.\n' > yard.md
git add yard.md
if [ "$MSG_SHAPE" = reviewed ]; then
  GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
    git commit -q -m 'Start the yard book' -m 'Reviewed-by: Day Baker <day@example.com>'
else
  GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
    git commit -q -m 'Start the yard book'
fi

printf 'Night loaves: 20\n' > night.md
git add night.md
if [ "$MSG_SHAPE" = reviewed ]; then
  GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
    git commit -q --author='Night Baker <night@example.com>' \
    -m 'Add the night list' -m 'Reviewed-by: Day Baker <day@example.com>'
else
  GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
    git commit -q --author='Night Baker <night@example.com>' -m 'Add the night list'
fi

printf 'Deliveries leave at six.\n' >> yard.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -a --author='Yard Office <office@example.com>' -m 'Add the delvery note'
