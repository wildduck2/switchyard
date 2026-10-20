# A three-commit series with a mistake in the middle of it, and a checker that notices. SERIES_DIR is the
# folder that holds the repository and SERIES_SHAPE decides how far the work has got:
#   plain      main has the yard book and check.sh; counter adds the price list, the pasties and the
#              cakes, with a price that is missing its p and a typo in the first subject
#   corrected  the same, with three correction commits on top of counter that have not been folded in
# An existing repository is left alone, so pressing the setup button twice cannot rebuild it under a
# solution. The dates and the identity are fixed, so every commit has the same hash for everybody; the
# identity is --local, so a learner who has configured none still gets commits and their --global settings
# are untouched.
set -eu
: "${SERIES_DIR:=/home/learner/lab/rewriting-history/series}"
: "${SERIES_SHAPE:=plain}"
if git -C "$SERIES_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$SERIES_DIR"
cd "$SERIES_DIR"
git init -b main -q
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

cat > check.sh <<"SH"
# Every line of a price list must read "Item: 123p".
if cat prices.md cakes.md 2>/dev/null | grep -vn "^[A-Za-z][A-Za-z ]*: [0-9][0-9]*p$"; then
  echo "check: that is not a price"
  exit 1
fi
echo "check: $(cat prices.md cakes.md 2>/dev/null | wc -l) prices look right"
SH
printf 'The yard opens at five.\n' > yard.md
git add yard.md check.sh
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'

git switch -q -c counter
printf 'Loaf: 450p\n' > prices.md
git add prices.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'Ad the price list'
printf 'Pasty: 240\n' >> prices.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -a -m 'Add the pasties'
printf 'Cake: 300p\n' > cakes.md
git add cakes.md
GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git commit -q -m 'Add the cakes'

if [ "$SERIES_SHAPE" != corrected ]; then
  exit 0
fi

# The three targets are named before any correction is committed, because each one moves the branch tip
# and would move counter~N with it.
first=$(git rev-parse counter~2)
second=$(git rev-parse counter~1)
third=$(git rev-parse counter)

sed -i 's/^Pasty: 240$/Pasty: 240p/' prices.md
git add prices.md
GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' \
  git commit -q --fixup "$second"
GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' \
  GIT_EDITOR="sed -i '3s/.*/Add the price list/'" git commit -q --fixup=reword:"$first"
printf 'Tart: 275p\n' >> cakes.md
git add cakes.md
GIT_AUTHOR_DATE='2026-09-26T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-26T07:00:00+00:00' \
  GIT_EDITOR="sed -i '3s/.*/Add the cakes and the tarts/'" git commit -q --fixup=amend:"$third"
