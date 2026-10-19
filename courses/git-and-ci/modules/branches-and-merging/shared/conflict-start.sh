# Two branches that changed the same line of the same file, so a merge of them conflicts. CONFLICT_DIR
# chooses where it goes and CONFLICT_SHAPE what is configured in it:
#   plain   nothing but the two branches
#   tooled  adds a mergetool called labmerge, which resolves a conflict by keeping the lines of both
#           sides, so git mergetool --tool=labmerge runs without asking anything
# No merge has been started: the repository is left on main with a clean tree. An existing repository is
# left alone, so pressing the setup button twice cannot rebuild it under a solution. The dates and the
# identity are fixed, so every commit has the same hash for everybody; the identity is --local, so a
# learner who has configured none still gets commits and their --global settings are untouched.
set -eu
: "${CONFLICT_DIR:=/home/learner/lab/branches-and-merging/conflict}"
: "${CONFLICT_SHAPE:=plain}"
if git -C "$CONFLICT_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$CONFLICT_DIR"
cd "$CONFLICT_DIR"
git init -b main -q
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

printf 'Monday: Day Baker\nTuesday: Day Baker\n' > rota.md
git add rota.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Post the rota'

git switch -q -c night-rota
printf 'Wednesday: Night Baker\n' >> rota.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -a -m 'Put the night shift on Wednesday'

git switch -q main
printf 'Wednesday: Day Baker\n' >> rota.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -a -m 'Put the day shift on Wednesday'

if [ "$CONFLICT_SHAPE" = tooled ]; then
  git config set --local mergetool.labmerge.cmd 'git merge-file -p --union "$LOCAL" "$BASE" "$REMOTE" > "$MERGED"'
  git config set --local mergetool.labmerge.trustExitCode true
  git config set --local mergetool.prompt false
fi
