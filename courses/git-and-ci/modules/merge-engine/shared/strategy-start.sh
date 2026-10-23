# A pair of branches to merge, in the shape each strategy option is for. STRATEGY_DIR chooses where
# the repository goes and STRATEGY_SHAPE what the two sides did:
#   conflict  both sides rewrote the same line of rota.md, and only one side touched oven.md, so a
#             plain merge conflicts in one file and takes the other side's work in the other
#   renamed   main renamed two files, rewriting one of them heavily, while the branch edited them
#             under their old names
#   endings   the branch edited a file that still has CRLF line endings while main normalised it to
#             LF under a text=auto attribute
# No merge has been started: the repository is left on main with a clean tree. An existing repository
# is left alone, so pressing the setup button twice cannot rebuild it under a solution. The dates and
# the identity are fixed, so every commit has the same hash for everybody; the identity is --local, so
# a learner who has configured none still gets commits and their --global settings are untouched.
set -eu
: "${STRATEGY_DIR:=/home/learner/lab/merge-engine/strategy}"
: "${STRATEGY_SHAPE:=conflict}"
if git -C "$STRATEGY_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$STRATEGY_DIR"
cd "$STRATEGY_DIR"
git init -b main -q
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

if [ "$STRATEGY_SHAPE" = renamed ]; then
  printf 'Rack oven\nPreheat to 230\nLoad from the left\nSteam for 10 seconds\n' > rack.md
  printf 'Deck oven\nPreheat to 250\nStone shelf\nLoad with the peel\nSteam for 15 seconds\nBake 40 minutes\nVent at 30 minutes\nCool on the rack\nWipe the glass\nLog the batch\n' > oven.md
  git add rack.md oven.md
  GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
    git commit -q -m 'Write up the ovens'

  git switch -q -c night-rota
  printf 'Night crew: half load\n' >> rack.md
  sed -i 's/^Preheat to 250$/Preheat to 240 for the night bake/' oven.md
  GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
    git commit -q -a -m 'Add the night crew notes'

  git switch -q main
  git mv rack.md rack-oven.md
  git mv oven.md deck-oven.md
  printf 'Deck oven\nPreheat to 250\nStone shelf\nSlide the loaves in from the right\nSteam twice, 8 seconds each\nBake for 38 minutes\nTurn the trays at 20\nRest on the wire rack\nWipe the glass\nSign the batch sheet\n' > deck-oven.md
  GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
    git commit -q -a -m 'Rename and rewrite the oven sheets'
  exit 0
fi

if [ "$STRATEGY_SHAPE" = endings ]; then
  printf 'Open at five\r\nFirst bake at six\r\nShop opens at seven\r\n' > hours.txt
  git add hours.txt
  GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
    git commit -q -m 'Write down the hours'

  git switch -q -c night-rota
  printf 'Open at five\r\nFirst bake at six\r\nShop opens at seven\r\nLast bake at eight\r\n' > hours.txt
  GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
    git commit -q -a -m 'Add the last bake'

  git switch -q main
  printf '* text=auto\n' > .gitattributes
  git add .gitattributes
  git add --renormalize .
  GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
    git commit -q -m 'Normalise the line endings'
  exit 0
fi

printf 'Monday: Day Baker\nTuesday: Day Baker\nWednesday: Day Baker\n' > rota.md
printf 'Deck oven: 40 minutes\n' > oven.md
git add rota.md oven.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Post the rota'

git switch -q -c night-rota
printf 'Monday: Day Baker\nTuesday: Day Baker\nWednesday: Night Baker\n' > rota.md
printf 'Rack oven: 25 minutes\n' >> oven.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -a -m 'Night shift on Wednesday'

git switch -q main
printf 'Monday: Day Baker\nTuesday: Day Baker\nWednesday: Two Day Bakers\n' > rota.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -a -m 'Two day bakers on Wednesday'
