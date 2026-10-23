# The three-commit repository the object lessons read: menu.txt and hours.txt, then a copy of the
# menu, then a line added to the menu. Built the same way the lesson builds it, so the shapes the
# tasks ask about are the ones the lesson showed: one blob shared by two paths, and one file whose
# blob changes while the other files' blobs do not.
#
# $BAKERY is where it goes; a task sets it before including this, or it lands beside the lesson it
# was written for. An existing repository is left alone, so a later task can build on an earlier
# one. The identity is --local, so a learner who has set none still gets commits, and their own
# --global setting is not touched.
set -eu
: "${BAKERY:=/home/learner/lab/getting-started/git-history-and-design/bakery}"
if git -C "$BAKERY" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
rm -rf "$BAKERY"
mkdir -p "$BAKERY"
cd "$BAKERY"
git init -b main -q
git config set --local user.name "Hillside Bakery"
git config set --local user.email "bakery@example.com"
printf 'sourdough\nrye\n' > menu.txt
printf 'seven until two\n' > hours.txt
git add .
git commit -q -m "Open the shop"
cp menu.txt menu-copy.txt
git add menu-copy.txt
git commit -q -m "Keep a copy of the menu"
printf 'spelt\n' >> menu.txt
git add menu.txt
git commit -q -m "Add spelt to the menu"
