# A repository in the shape one of the special merge strategies is for. SPECIAL_DIR chooses where it
# goes and SPECIAL_SHAPE which shape is built:
#   superseded  main wrote plan B while old-plan carried on with plan A, so the branch has to be
#               recorded as merged without any of its work arriving
#   topics      three branches off the same commit, each adding one file, none of them conflicting
#   renamed     main renamed the rack oven sheet while night-rota edited it under the old name
#   vendored    an unrelated recipes branch has been imported under recipes/ with an ours merge and a
#               read-tree, and has since gained a commit of its own
# An existing repository is left alone, so pressing the setup button twice cannot rebuild it under a
# solution. The dates and the identity are fixed, so every commit has the same hash for everybody; the
# identity is --local, so a learner who has configured none still gets commits and their --global
# settings are untouched.
set -eu
: "${SPECIAL_DIR:=/home/learner/lab/merge-engine/special}"
: "${SPECIAL_SHAPE:=superseded}"
if git -C "$SPECIAL_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$SPECIAL_DIR"
cd "$SPECIAL_DIR"
git init -b main -q
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

if [ "$SPECIAL_SHAPE" = topics ]; then
  printf 'The yard opens at five.\n' > yard.md
  git add yard.md
  GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
    git commit -q -m 'Start the yard book'
  git switch -q -c oven main
  printf 'Oven notes\n' > oven.md
  git add oven.md
  GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
    git commit -q -m 'Add the oven notes'

  git switch -q -c rota main
  printf 'Rota notes\n' > rota.md
  git add rota.md
  GIT_AUTHOR_DATE='2026-09-21T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T08:00:00+00:00' \
    git commit -q -m 'Add the rota notes'

  git switch -q -c sweep main
  printf 'Sweep notes\n' > sweep.md
  git add sweep.md
  GIT_AUTHOR_DATE='2026-09-21T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T09:00:00+00:00' \
    git commit -q -m 'Add the sweep notes'

  git switch -q main
  exit 0
fi

if [ "$SPECIAL_SHAPE" = renamed ]; then
  printf 'Rack oven\nPreheat to 230\n' > rack.md
  printf 'The yard opens at five.\n' > yard.md
  git add rack.md yard.md
  GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
    git commit -q -m 'Start the yard book'

  git switch -q -c night-rota
  printf 'Night crew: half load\n' >> rack.md
  GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
    git commit -q -a -m 'Add the night crew note'

  git switch -q main
  git mv rack.md rack-oven.md
  GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
    git commit -q -m 'Rename the rack oven sheet'
  exit 0
fi

if [ "$SPECIAL_SHAPE" = vendored ]; then
  printf 'The yard opens at five.\n' > yard.md
  git add yard.md
  GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
    git commit -q -m 'Start the yard book'

  git switch -q --orphan recipes
  printf 'Sourdough: 20 hours\n' > sourdough.md
  printf 'Rye: 14 hours\n' > rye.md
  git add sourdough.md rye.md
  GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
    git commit -q -m 'Write the first two recipes'

  # the import: record the branch as a parent without taking its tree, then read its tree in under a
  # prefix, so that later merges of the branch have a merge base to work from
  git switch -q main
  git merge -q -s ours --no-commit --allow-unrelated-histories recipes >/dev/null 2>&1
  git read-tree --prefix=recipes/ -u recipes
  GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
    git commit -q -m 'Bring the recipes in under recipes/'

  git switch -q recipes
  printf 'Baguette: 6 hours\n' > baguette.md
  git add baguette.md
  printf 'Rye: 16 hours\n' > rye.md
  GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
    git commit -q -a -m 'Add the baguette and lengthen the rye'
  git switch -q main
  exit 0
fi

printf 'The yard opens at five.\n' > yard.md
git add yard.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'

git switch -q -c old-plan
printf 'Plan A: two ovens\nPlan A: one baker\n' > plan.md
git add plan.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'Write plan A'
printf 'Plan A: three ovens\n' >> plan.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -a -m 'Add a third oven to plan A'

git switch -q main
printf 'Plan B: one oven, two bakers\n' > plan.md
git add plan.md
GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git commit -q -m 'Write plan B'
