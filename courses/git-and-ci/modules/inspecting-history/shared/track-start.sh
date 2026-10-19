# The seven-commit Python project from the lesson on following code through time, for practising
# --follow, -S, -G and -L. TRACK_DIR chooses where it goes. The history contains one pure rename
# (prices.csv into menu/), one rename with an edit in the same commit (orders.py to billing.py, tax
# rate raised), one reordering that moved a function without changing it, and one commit that added
# code. The first commit sets *.py diff=python, which is what -L :name:file depends on.
# An existing repository is left alone, so pressing the setup button twice cannot rebuild it under a
# solution. The identity is --local, so a learner who has configured none still gets commits and
# their --global settings are untouched.
set -eu
: "${TRACK_DIR:=/home/learner/lab/inspecting-history/tracking}"
if git -C "$TRACK_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$TRACK_DIR"
cd "$TRACK_DIR"
git init -b main -q
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

printf '*.py diff=python\n' > .gitattributes
printf 'sourdough,3.20\nrye,2.80\nolive,4.10\n' > prices.csv
cat > orders.py <<'PY'
TAX_RATE = 0.07


def line_total(quantity, price):
    return quantity * price


def compute_total(order):
    total = 0
    for item in order:
        total += line_total(item.quantity, item.price)
    return total
PY
git add .
git commit -q -m 'Record the order sheet and the totals'

sed -i 's/^    return total$/    total += total * TAX_RATE\n    return total/' orders.py
git commit -q -a -m 'Add tax to the order total'

mkdir menu
git mv prices.csv menu/prices.csv
git commit -q -m 'Move the price list under menu'

printf 'spelt,3.60\n' >> menu/prices.csv
git commit -q -a -m 'Add spelt to the price list'

cat > orders.py <<'PY'
TAX_RATE = 0.07


def compute_total(order):
    total = 0
    for item in order:
        total += line_total(item.quantity, item.price)
    total += total * TAX_RATE
    return total


def line_total(quantity, price):
    return quantity * price
PY
git commit -q -a -m 'Reorder the helpers below the entry point'

cat > orders.py <<'PY'
TAX_RATE = 0.07


def compute_discount(order):
    if len(order) > 10:
        return 0.05
    return 0.0


def compute_total(order):
    total = 0
    for item in order:
        total += line_total(item.quantity, item.price)
    total -= total * compute_discount(order)
    total += total * TAX_RATE
    return total


def line_total(quantity, price):
    return quantity * price
PY
git commit -q -a -m 'Give bulk orders a discount'

git mv orders.py billing.py
sed -i 's/^TAX_RATE = 0.07$/TAX_RATE = 0.08/' billing.py
git commit -q -a -m 'Rename the module and raise the tax rate'
