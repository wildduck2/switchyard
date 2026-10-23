# A branch of four untidy commits, ready for an interactive rebase. REBASE_DIR chooses where it goes.
# On main there is one commit, the start of the counter price list. On counter there are four:
#   Note the opening hours                      a new file, hours.md, nothing else touches it
#   Add the loaf prices                         prices.md, with the rye price typed as 3.08
#   Add the pasties and start the allergen list two jobs in one commit, prices.md and allergens.md
#   Ad the cake prices                          prices.md, with a typo in the subject line
# The tag messy marks the branch tip as it was built, so git reset --hard messy puts a rebase that went
# wrong back where it started. An existing repository is left alone, so pressing the setup button twice
# cannot rebuild it under a solution. The dates and the identity are fixed, so every commit has the same
# hash for everybody; the identity is --local, so a learner who has configured none still gets commits
# and their --global settings are untouched.
set -eu
: "${REBASE_DIR:=/home/learner/lab/advanced-git/rebase}"
if git -C "$REBASE_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$REBASE_DIR"
cd "$REBASE_DIR"
git init -b main -q
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

printf '# Counter prices\n\nSourdough: 4.20\n' > prices.md
git add prices.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the price list'

git switch -q -c counter
printf 'Counter opens at seven.\n' > hours.md
git add hours.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'Note the opening hours'

printf 'Rye: 3.08\nSeeded: 4.50\n' >> prices.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -a -m 'Add the loaf prices'

printf 'Cheese pasty: 3.60\nSteak pasty: 4.10\n' >> prices.md
printf 'Cheese pasty: milk\nSteak pasty: gluten\n' > allergens.md
git add -A
GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git commit -q -m 'Add the pasties and start the allergen list'

printf 'Carrot slice: 2.90\nLemon slice: 2.80\n' >> prices.md
GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' \
  git commit -q -a -m 'Ad the cake prices'

git tag messy
