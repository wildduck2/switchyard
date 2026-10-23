# A repository with five branches in different states, and a bare repository beside it to be the remote,
# so that two of the branches have an upstream. AUDIT_DIR chooses where the work tree goes; the bare
# repository is AUDIT_DIR with .git on the end. The history is:
#   main         Start the yard book, Post the rota, then a no-fast-forward merge of oven-timer
#   oven-timer   Add the oven list -- merged into main, so it is a candidate for deletion
#   release/1.0  the same commit as main, created and left alone
#   night-rota   branched at Post the rota: Add a night Wednesday -- not merged
#   sweep        branched at main: Add the sweep note, Sweep the oven as well -- not merged
# main and night-rota are pushed to the bare repository with --set-upstream, so both are in step with
# their upstream; the other three have no upstream at all. The repository is left on main with a clean
# tree. An existing repository is left alone, so pressing the setup button twice cannot rebuild it under
# a solution. The dates and the identity are fixed, so every commit has the same hash for everybody; the
# identity is --local, so a learner who has configured none still gets commits and their --global
# settings are untouched.
set -eu
: "${AUDIT_DIR:=/home/learner/lab/branches-and-merging/audit}"
if git -C "$AUDIT_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
rm -rf "$AUDIT_DIR.git"
mkdir -p "$AUDIT_DIR"
cd "$AUDIT_DIR"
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

git switch -q -c oven-timer
printf 'Deck oven: 40 minutes\n' > oven.md
git add oven.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -m 'Add the oven list'

git switch -q main
GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git merge -q --no-ff --no-edit oven-timer

git switch -q -c night-rota main~1
printf 'Wednesday: Night Baker\n' >> rota.md
GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' \
  git commit -q -a -m 'Add a night Wednesday'

git switch -q -c sweep main
printf 'Sweep at four.\n' > sweep.md
git add sweep.md
GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' \
  git commit -q -m 'Add the sweep note'

printf 'Sweep the oven too.\n' >> sweep.md
GIT_AUTHOR_DATE='2026-09-26T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-26T07:00:00+00:00' \
  git commit -q -a -m 'Sweep the oven as well'

git branch release/1.0 main
git switch -q main

git init --bare -q -b main "$AUDIT_DIR.git"
git remote add origin "$AUDIT_DIR.git"
git push -q -u origin main
git push -q -u origin night-rota
