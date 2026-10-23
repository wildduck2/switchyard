# A small repository laid out for searching: two commits that rename a function, a term staged but not
# committed, another term edited but not staged, an untracked file, a subdirectory, and a .gitattributes
# that gives the Python files a function-name pattern so --show-function has something to report.
# SEARCH_DIR chooses where it goes. An existing repository is left alone, so pressing the setup button
# twice cannot rebuild it under a solution. The dates and the identity are fixed, so the two commits have
# the same hashes for everybody; the identity is --local, so a learner who has configured none still gets
# commits and their --global settings are untouched.
set -eu
: "${SEARCH_DIR:=/home/learner/lab/inspecting-history/search}"
if git -C "$SEARCH_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$SEARCH_DIR/kitchen"
cd "$SEARCH_DIR"
git init -b main -q
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

printf '*.py diff=python\n' > .gitattributes
cat > orders.py <<'TXT'
DISCOUNT = 0.1


def total_loaves(orders):
    return sum(int(o.split()[1]) for o in orders)


def discounted(total):
    return total * (1 - DISCOUNT)
TXT
cat > kitchen/oven.py <<'TXT'
from orders import total_loaves


def preheat(minutes):
    return minutes * 2


def capacity(orders):
    return total_loaves(orders) // 2
TXT
cat > notes.md <<'TXT'
# Yard notes

The morning delivery leaves at six.
Returns are counted on arrival.
The evening delivery leaves at four.
TXT
# The spelt row carries a real typo, 3920 for 39.20, so a regular expression written 3.20 finds it and
# a fixed-string search does not.
cat > prices.csv <<'TXT'
item,price
sourdough,3.20
rye,2.80
spelt,3920
TXT
git add .
GIT_AUTHOR_DATE='2026-09-05T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-05T07:00:00+00:00' \
  git commit -q -m 'Add the order functions and the yard notes'

# The second commit renames the function, so the old name survives only in the first commit's tree.
sed -i 's/total_loaves/loaf_total/' orders.py kitchen/oven.py
GIT_AUTHOR_DATE='2026-09-06T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-06T07:00:00+00:00' \
  git commit -q -a -m 'Rename total_loaves to loaf_total'

# SURCHARGE is staged and not committed; REFUND is edited and not staged. Searching the working tree,
# the index and HEAD therefore gives three different answers.
printf 'SURCHARGE = 0.05\n' >> orders.py
git add orders.py
printf 'REFUND = 0.0\n' >> orders.py

# An untracked file, for --untracked.
printf 'The late delivery is a guess, not a promise.\n' > scratch.md
