# Two versions of the same patch series, so they can be compared. REV_DIR is the folder that holds the
# repository and REV_SHAPE decides what is in it:
#   plain   yard, whose main has four commits, with rota-v1 branched from the third of them and rota-v2 a
#           revised version of the same work branched from the fourth: the first patch is unchanged, the
#           second was edited, the third was reworded, one was dropped and one was added
#   picked  the same, with the first patch of the series already cherry-picked onto main
# An existing repository is left alone, so pressing the setup button twice cannot rebuild it under a
# solution. The dates and the identity are fixed, so every commit has the same hash for everybody; the
# identity is --local, so a learner who has configured none still gets commits and their --global settings
# are untouched.
set -eu
: "${REV_DIR:=/home/learner/lab/advanced-git/review}"
: "${REV_SHAPE:=plain}"
if git -C "$REV_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$REV_DIR"
cd "$REV_DIR"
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

printf 'Monday: Day Baker\nTuesday: Day Baker\n' > rota.md
git add rota.md
c 2026-09-22 'Post the rota'

git switch -q -c rota-v1
printf 'Front: Open at five\n' > signs.md
git add signs.md
c 2026-09-23 'Add the signs'
printf 'Monday: Day Baker\nTuesday: Night Baker\n' > rota.md
c 2026-09-24 'Fix the Tuesday line'
printf 'Timer: 90 seconds a side\n' >> oven.md
c 2026-09-25 'Note the deck oven timer'
printf 'Back: Deliveries only\n' >> signs.md
c 2026-09-26 'Add the back sign'

git switch -q main
printf 'Deliveries leave at six.\n' >> yard.md
c 2026-09-27 'Add the delivery note'

git switch -q -c rota-v2
printf 'Front: Open at five\n' > signs.md
git add signs.md
c 2026-09-28 'Add the signs'
printf 'Monday: Day Baker\nTuesday: Night Baker\nWednesday: Night Baker\n' > rota.md
c 2026-09-29 'Fix the Tuesday line'
printf 'Timer: 90 seconds a side\n' >> oven.md
c 2026-09-30 'Time the deck oven'
printf 'The yard closes at two.\n' >> yard.md
c 2026-10-01 'Add the closing time'

git switch -q main

if [ "$REV_SHAPE" = picked ]; then
  GIT_AUTHOR_DATE='2026-10-02T07:00:00+00:00' GIT_COMMITTER_DATE='2026-10-02T07:00:00+00:00' \
    git cherry-pick rota-v2~3 >/dev/null 2>&1
fi
