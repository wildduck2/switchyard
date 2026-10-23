# The rota conflict again, in a repository set up for rerere. RERERE_DIR chooses where it goes and
# RERERE_SHAPE what has happened already:
#   plain     rerere is off and nothing has been recorded
#   recorded  rerere is on and the conflict between main and night-rota has been resolved once, as
#             "Wednesday: Day Baker and Night Baker", so the resolution is in .git/rr-cache; a second
#             branch late-rota asks for the same change from the same root, so it raises the same
#             conflict text
#   wrong     the same, but the recorded resolution is "Wednesday: nobody on duty", which is not what
#             anybody wants
# In every shape the merge itself has been undone: the repository is left on main, one commit behind a
# merge, with a clean tree. An existing repository is left alone, so pressing the setup button twice
# cannot rebuild it under a solution. The dates and the identity are fixed, so every commit has the same
# hash for everybody; the identity is --local, so a learner who has configured none still gets commits
# and their --global settings are untouched.
set -eu
: "${RERERE_DIR:=/home/learner/lab/merge-engine/rerere}"
: "${RERERE_SHAPE:=plain}"
if git -C "$RERERE_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$RERERE_DIR"
cd "$RERERE_DIR"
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

if [ "$RERERE_SHAPE" = plain ]; then
  exit 0
fi

resolution='Wednesday: Day Baker and Night Baker'
if [ "$RERERE_SHAPE" = wrong ]; then
  resolution='Wednesday: nobody on duty'
fi

git switch -q -c late-rota "$(git rev-list --max-parents=0 HEAD)"
printf 'Monday: Day Baker\nTuesday: Day Baker\nWednesday: Night Baker\n' > rota.md
GIT_AUTHOR_DATE='2026-09-22T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T08:00:00+00:00' \
  git commit -q -a -m 'Ask for the night shift again'

git switch -q main
git config set --local rerere.enabled true
git merge --no-edit night-rota >/dev/null 2>&1 || true
printf 'Monday: Day Baker\nTuesday: Day Baker\n%s\n' "$resolution" > rota.md
git add rota.md
GIT_AUTHOR_DATE='2026-09-22T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T09:00:00+00:00' \
  git commit -q --no-edit >/dev/null 2>&1
git reset -q --hard HEAD~1
