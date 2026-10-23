# A repository whose working tree holds every kind of change a reviewer meets: a reworded paragraph, a
# changed field inside a comma-separated line, a function moved without being edited, whitespace-only
# edits, an added line with trailing blanks, an insertion among repeated lines, and a staged rename.
# REVIEW_DIR chooses where it goes. An existing repository is left alone, so pressing the setup button
# twice cannot rebuild it under a solution. The dates and the identity are fixed, so the two commits have
# the same hashes for everybody; the identity is --local, so a learner who has configured none still gets
# commits and their --global settings are untouched.
set -eu
: "${REVIEW_DIR:=/home/learner/lab/inspecting-history/review}"
if git -C "$REVIEW_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$REVIEW_DIR"
cd "$REVIEW_DIR"
git init -b main -q
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

cat > notes.md <<'TXT'
# Yard notes

The morning delivery leaves the yard at six and reaches the market by seven.
Returns are counted on arrival and logged by the duty baker.
TXT
cat > handlers.py <<'TXT'
def load_orders(path):
    with open(path) as fh:
        return [line.strip() for line in fh]


def total_loaves(orders):
    return sum(int(o.split()[1]) for o in orders)


def report(orders):
    return f"{len(orders)} lines, {total_loaves(orders)} loaves"
TXT
cat > report.py <<'TXT'
from handlers import load_orders, report


def main(path):
    print(report(load_orders(path)))
TXT
cat > queue.py <<'TXT'
def pending(orders):
    return [o for o in orders if not o.endswith("done")]
TXT
cat > settings.conf <<'TXT'
host = yard.example.com
port = 8080
retries = 3
TXT
git add notes.md handlers.py report.py queue.py settings.conf
GIT_AUTHOR_DATE='2026-09-01T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-01T07:00:00+00:00' \
  git commit -q -m 'Add the yard notes and the order handlers'

cat > prices.csv <<'TXT'
item,price,origin
sourdough,3.20,yard
rye,2.80,yard
TXT
cat > menu.txt <<'TXT'
Sourdough
  2 kg
Rye
  2 kg
Olive
  2 kg
TXT
cat > expected-events.txt <<'TXT'
order received
order packed
order received
order packed
order received
order packed
TXT
git add prices.csv menu.txt expected-events.txt
GIT_AUTHOR_DATE='2026-09-02T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-02T07:00:00+00:00' \
  git commit -q -m 'Record the price list and the weekday menu'

# The staged change: report.py becomes summary.py with one line edited, so rename detection has something
# to score and a strict threshold has something to reject.
git mv report.py summary.py
cat > summary.py <<'TXT'
from handlers import load_orders, report


def main(path):
    print(report(load_orders(path)), flush=True)
TXT
git add summary.py

# The unstaged changes.
cat > notes.md <<'TXT'
# Yard notes

The morning delivery leaves the yard at five and reaches the market by seven.
Returns are counted on arrival and signed off by the duty baker.
TXT
cat > prices.csv <<'TXT'
item,price,origin
sourdough,3.40,yard
rye,2.80,yard
TXT
cat > handlers.py <<'TXT'
def load_orders(path):
    with open(path) as fh:
        return [line.strip() for line in fh]


def report(orders):
    return f"{len(orders)} lines, {total_loaves(orders)} loaves"


def total_loaves(orders):
    return sum(int(o.split()[1]) for o in orders)
TXT
cat > menu.txt <<'TXT'
Sourdough
  2 kg
Spelt
  2 kg
Rye
  2 kg
Olive
  2 kg
TXT
cat > expected-events.txt <<'TXT'
order received
order packed
order received
order held
order received
order packed
order received
order packed
TXT
printf 'host  =  yard.example.com\nport = 8080\n\nretries = 3  \n' > settings.conf
printf 'def pending(orders):\n    return [o for o in orders if not o.endswith("done")]\n\n\ndef pending_count(orders):  \n    return len(pending(orders))\n' > queue.py
