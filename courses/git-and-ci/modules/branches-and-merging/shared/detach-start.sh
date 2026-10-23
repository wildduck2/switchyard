# A small yard book with a release tag to stand on. DETACH_DIR chooses where the repository goes. The
# history is three commits on main -- Start the yard book, Post the rota, Add the oven list -- with an
# annotated tag v1.0 on the third. There is only one branch, so anything a lesson or a task detaches is
# its own doing. The repository is left on main with a clean tree. An existing repository is left alone,
# so pressing the setup button twice cannot rebuild it under a solution. The dates and the identity are
# fixed, so every commit and the tag object have the same hash for everybody; the identity is --local,
# so a learner who has configured none still gets commits and their --global settings are untouched.
set -eu
: "${DETACH_DIR:=/home/learner/lab/branches-and-merging/detached}"
if git -C "$DETACH_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$DETACH_DIR"
cd "$DETACH_DIR"
git init -b main -q
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

printf 'The yard opens at five.\n' > yard.md
git add yard.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'

printf 'Monday: Day Baker\nTuesday: Day Baker\n' > rota.md
git add rota.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'Post the rota'

printf 'Deck oven: 40 minutes\n' > oven.md
git add oven.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -m 'Add the oven list'

GIT_COMMITTER_DATE='2026-09-22T08:00:00+00:00' \
  git tag -a v1.0 -m 'Release 1.0: the first yard book'
