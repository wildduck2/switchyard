# A history with structure worth keeping, so that rebasing it can be compared with and without that
# structure. TOPO_DIR is the folder that holds the repository and TOPO_SHAPE decides what is in it:
#   merged   yard, where topic holds a merge of its own side branch and main has moved on since topic
#            started
#   stacked  yard, where three branches sit on one another — step-one, step-two and step-three, two
#            commits each — and main has moved on since step-one started
# An existing repository is left alone, so pressing the setup button twice cannot rebuild it under a
# solution. The dates and the identity are fixed, so every commit has the same hash for everybody; the
# identity is --local, so a learner who has configured none still gets commits and their --global settings
# are untouched.
set -eu
: "${TOPO_DIR:=/home/learner/lab/rewriting-history/topo}"
: "${TOPO_SHAPE:=merged}"
if git -C "$TOPO_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$TOPO_DIR"
cd "$TOPO_DIR"
git init -b main -q
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

c() {
  GIT_AUTHOR_DATE="$1T07:00:00+00:00" GIT_COMMITTER_DATE="$1T07:00:00+00:00" \
    git commit -q -a -m "$2"
}

printf 'The yard opens at five.\n' > yard.md
git add yard.md
c 2026-09-20 'Start the yard book'

printf 'Deck oven: 40 minutes\nRack oven: 25 minutes\n' > oven.md
git add oven.md
c 2026-09-21 'Add the oven list'

if [ "$TOPO_SHAPE" = stacked ]; then
  git switch -q -c step-one
  printf 'Monday: Day Baker\nTuesday: Day Baker\n' > rota.md
  git add rota.md
  c 2026-09-22 'Add the rota'
  printf 'Wednesday: Day Baker\n' >> rota.md
  c 2026-09-23 'Add Wednesday to the rota'

  git switch -q -c step-two
  printf 'Front: Open at five\n' > signs.md
  git add signs.md
  c 2026-09-24 'Add the front sign'
  printf 'Back: Deliveries only\n' >> signs.md
  c 2026-09-25 'Add the back sign'

  git switch -q -c step-three
  printf 'Sourdough: 1000g flour, 700g water, 20g salt.\n' > recipes.md
  git add recipes.md
  c 2026-09-26 'Draft the sourdough recipe'
  printf 'Rye: 800g rye flour, 200g wheat, 750g water.\n' >> recipes.md
  c 2026-09-27 'Draft the rye recipe'

  git switch -q main
  printf 'The counter opens at seven.\n' > hours.md
  git add hours.md
  c 2026-09-28 'Post the opening hours'
  exit 0
fi

git switch -q -c topic
printf 'Monday: Day Baker\nTuesday: Day Baker\n' > rota.md
git add rota.md
c 2026-09-22 'Add the rota'

git switch -q -c signs
printf 'Front: Open at five\n' > signs.md
git add signs.md
c 2026-09-23 'Add the front sign'
printf 'Back: Deliveries only\n' >> signs.md
c 2026-09-24 'Add the back sign'

git switch -q topic
printf 'Deliveries leave at six.\n' >> yard.md
c 2026-09-25 'Note the delivery window'
GIT_AUTHOR_DATE='2026-09-26T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-26T07:00:00+00:00' \
  git merge -q --no-ff -m 'Merge the signs into the topic' signs

git switch -q main
printf 'The counter opens at seven.\n' > hours.md
git add hours.md
c 2026-09-27 'Post the opening hours'
