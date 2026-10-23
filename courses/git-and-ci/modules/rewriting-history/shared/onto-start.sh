# Branches that sit on the wrong base, so they can be moved. ONTO_DIR is the folder that holds the
# repository and ONTO_SHAPE decides what is in it:
#   plain   yard, where main carries the oven fix and the opening hours, hotfix holds the original fix and
#           a note about it, feature sits on top of hotfix with two commits of its own, and drafts sits on
#           main with an unwanted scribble in the middle of three commits
#   rooted  yard, with three commits whose first one has a typo in its message, and an untracked
#           .gitignore that should have been part of it
# An existing repository is left alone, so pressing the setup button twice cannot rebuild it under a
# solution. The dates and the identity are fixed, so every commit has the same hash for everybody; the
# identity is --local, so a learner who has configured none still gets commits and their --global settings
# are untouched.
set -eu
: "${ONTO_DIR:=/home/learner/lab/rewriting-history/onto}"
: "${ONTO_SHAPE:=plain}"
if git -C "$ONTO_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$ONTO_DIR"
cd "$ONTO_DIR"
git init -b main -q
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

c() {
  GIT_AUTHOR_DATE="$1T07:00:00+00:00" GIT_COMMITTER_DATE="$1T07:00:00+00:00" \
    git commit -q -a -m "$2"
}

if [ "$ONTO_SHAPE" = rooted ]; then
  printf 'The yard opens at five.\n' > yard.md
  git add yard.md
  c 2026-09-20 'Ad the yard book'
  printf 'Deck oven: 40 minutes\nRack oven: 25 minutes\n' > oven.md
  git add oven.md
  c 2026-09-21 'Add the oven list'
  printf 'Monday: Day Baker\nTuesday: Day Baker\n' > rota.md
  git add rota.md
  c 2026-09-22 'Post the rota'
  printf 'drafts/\n' > .gitignore
  exit 0
fi

printf 'The yard opens at five.\n' > yard.md
git add yard.md
c 2026-09-20 'Start the yard book'

printf 'Deck oven: 40 minutes\nRack oven: 25 minutes\n' > oven.md
git add oven.md
c 2026-09-21 'Add the oven list'

git switch -q -c hotfix
printf 'Deck oven: 45 minutes\nRack oven: 25 minutes\n' > oven.md
c 2026-09-22 'Fix the deck oven timing'
printf 'The deck oven runs long.\n' >> yard.md
c 2026-09-23 'Note the fix in the yard book'

git switch -q -c feature
printf 'Monday: Day Baker\nTuesday: Day Baker\n' > rota.md
git add rota.md
c 2026-09-24 'Add the rota'
printf 'Front: Open at five\n' > signs.md
git add signs.md
c 2026-09-25 'Add the signs'

git switch -q main
GIT_AUTHOR_DATE='2026-09-26T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-26T07:00:00+00:00' \
  git cherry-pick hotfix~1 >/dev/null 2>&1
printf 'The counter opens at seven.\n' > hours.md
git add hours.md
c 2026-09-27 'Post the opening hours'

git switch -q -c drafts
printf 'Sourdough: 1000g flour, 700g water, 20g salt.\n' > recipes.md
git add recipes.md
c 2026-09-28 'Draft the sourdough recipe'
printf 'Ask about the flour delivery.\n' > notes.md
git add notes.md
c 2026-09-29 'Scribble a note to self'
printf 'Rye: 800g rye flour, 200g wheat, 750g water.\n' >> recipes.md
c 2026-09-30 'Draft the rye recipe'

git switch -q main
