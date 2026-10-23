# Four branches that disagree in four different ways, for practising merge drivers.
# MERGE_DIR is the learner's working folder. It holds book, a repository with no .gitattributes, and
# tools/merge-prices.py, a merge driver written for one of its files. In book, main and night both
# add a row to prices.csv and a line to CHANGELOG.md and both change logo.png, so merging them the
# ordinary way conflicts three times over; dawn and dusk change the same row of prices.csv to two
# different prices, which is the disagreement no clever driver can settle; and winsrv is a branch
# committed from a machine that writes CRLF line endings, so every line of yard.md looks changed.
# The commits have fixed dates, identities and content, so every hash is the same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${MERGE_DIR:=/home/learner/lab/attributes-and-portability/mergedrivers}"
if [ -d "$MERGE_DIR" ]; then
  exit 0
fi

mkdir -p "$MERGE_DIR/tools"
cd "$MERGE_DIR"

cat > tools/merge-prices.py <<'PYEOF'
#!/usr/bin/env python3
"""A merge driver for a price list, one row per stall and item.

Git runs this with the three versions of the file it wants merged, and expects
the result to be written over the second one. The arguments are whatever the
driver's command line asked for; this one asks for %O %A %B %L %P, which is the
common ancestor, our version, their version, the conflict marker size and the
path the file will have in the working tree. Three more are available, %S %X and
%Y, the labels Git writes on its own conflict markers, and this driver uses them
when the command line passes them.

Rows are matched on their first two fields rather than on their position, so two
branches that each added a row, or that changed rows in different places, merge
cleanly however the lines happen to be ordered. A row both sides changed to two
different values is a real disagreement: the driver writes conflict markers for
that row alone and exits non-zero, which is how a merge driver reports a
conflict to Git.
"""
import sys

ancestor, ours, theirs, marker_size, path = sys.argv[1:6]
size = int(marker_size)
# %S %X %Y, if the command line asked for them: the labels Git would have written on the
# conflict markers itself. A driver that is not given them has to invent its own
labels = sys.argv[6:9]
ours_label = labels[1] if len(labels) > 1 else "ours"
theirs_label = labels[2] if len(labels) > 2 else "theirs"


def read(name):
    with open(name) as handle:
        lines = [line.rstrip("\n") for line in handle if line.strip()]
    header = lines[0]
    rows = {}
    for line in lines[1:]:
        rows[",".join(line.split(",")[:2])] = line
    return header, rows


header, base = read(ancestor)
_, mine = read(ours)
_, yours = read(theirs)

out = [header]
clashes = []
for key in sorted(set(base) | set(mine) | set(yours)):
    was, a, b = base.get(key), mine.get(key), yours.get(key)
    if a == b:
        if a is not None:
            out.append(a)
    elif a == was:
        if b is not None:
            out.append(b)
    elif b == was:
        if a is not None:
            out.append(a)
    else:
        clashes.append(key)
        out.append("<" * size + " " + ours_label)
        if a is not None:
            out.append(a)
        out.append("=" * size)
        if b is not None:
            out.append(b)
        out.append(">" * size + " " + theirs_label)

with open(ours, "w") as handle:
    handle.write("\n".join(out) + "\n")

if clashes:
    sys.stderr.write(
        "merge-prices: %s: both sides changed %s\n" % (path, ", ".join(clashes))
    )
    sys.exit(1)
PYEOF
chmod 755 tools/merge-prices.py

git init -q -b main book
cd "$MERGE_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example
git config set --local core.autocrlf false

printf 'stall,item,price\nbread,sourdough,4.50\njam,damson,3.00\n' > prices.csv
printf '# Changes\n\n- The yard opens at five.\n' > CHANGELOG.md
printf 'The yard opens at five.\nThe gate is locked at nine.\nThe compost goes out on Thursday.\nThe bins are emptied on Friday.\nThe keys live in the office.\n' > yard.md
printf '\211PNG\r\n\032\n\000 one yard sign\n' > logo.png

git add .
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'

# the branches that disagree about a row, a line and a picture
git switch -q -c night
printf 'honey,heather,5.00\n' >> prices.csv
sed -i '2a\
- The honey stall arrives.' CHANGELOG.md
printf '\211PNG\r\n\032\n\000 a honey sign\n' > logo.png
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -a -m 'Add the honey stall'

git switch -q main
printf 'cheese,tomme,6.00\n' >> prices.csv
sed -i '2a\
- The cheese stall arrives.' CHANGELOG.md
printf '\211PNG\r\n\032\n\000 a cheese sign\n' > logo.png
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -a -m 'Add the cheese stall'

# the two branches that disagree about one price, which no driver can settle
git switch -q -c dawn
sed -i 's/jam,damson,3.00/jam,damson,3.25/' prices.csv
GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git commit -q -a -m 'Damson jam goes up to 3.25'

git switch -q -c dusk main
sed -i 's/jam,damson,3.00/jam,damson,3.50/' prices.csv
GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' \
  git commit -q -a -m 'Damson jam goes up to 3.50'

# the branch committed from a machine that writes CRLF
git switch -q -c winsrv main
sed -i 's/emptied on Friday/emptied on Monday/' yard.md
sed -i 's/$/\r/' yard.md
GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' \
  git commit -q -a -m 'The bins are emptied on Monday'

git switch -q main
sed -i 's/opens at five/opens at half past four/' yard.md
GIT_AUTHOR_DATE='2026-09-26T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-26T07:00:00+00:00' \
  git commit -q -a -m 'The yard opens earlier'
