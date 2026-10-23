# A repository with four kinds of file Git cannot read well out of the box, for practising diff drivers.
# DIFF_DIR is the learner's working folder. It holds book, a repository with no .gitattributes:
# recipes.md and oven.py, whose hunk headers the built-in drivers improve; yard.conf, an invented
# format no built-in driver knows, for writing an xfuncname by hand; and prices.csv.gz, a compressed
# file Git can only call binary until a textconv is configured for it. There are two commits, so
# git log -L has somewhere to walk back to.
# The commits have fixed dates, identities and content, and the compressed file is built with gzip -n
# so that it holds no timestamp, which makes every hash the same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${DIFF_DIR:=/home/learner/lab/attributes-and-portability/diffdrivers}"
if [ -d "$DIFF_DIR" ]; then
  exit 0
fi

mkdir -p "$DIFF_DIR"
cd "$DIFF_DIR"

git init -q -b main book
cd "$DIFF_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

cat > recipes.md <<'MD'
# The yard book

## Oven

Deck oven: 40 minutes.
Rack oven: 25 minutes.

## Stalls

Stall 1: bread.
Stall 2: jam.

## Compost

Out on Thursday.
MD

cat > oven.py <<'PY'
"""Timings for the yard ovens."""


class Oven:
    """One of the two ovens behind the yard."""

    def deck(self, loaves):
        """Minutes a deck oven needs for this many loaves."""
        minutes = 40
        if loaves > 12:
            minutes += 10
        return minutes + loaves

    def rack(self, trays):
        """Minutes a rack oven needs for this many trays."""
        minutes = 25
        if trays > 6:
            minutes += 5
        return minutes + trays
PY

cat > yard.conf <<'CONF'
[stall "bread"]
    opens = 05:00
    closes = 13:00

[stall "jam"]
    opens = 07:00
    closes = 13:00

[stall "cheese"]
    opens = 07:00
    closes = 12:00
CONF

printf 'stall,item,price\nbread,sourdough,4.50\njam,damson,3.00\ncheese,tomme,6.00\n' > prices.csv
gzip -n prices.csv

git add .
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'

sed -i 's/minutes = 40/minutes = 45/' oven.py
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -a -m 'The deck oven needs five minutes more'
