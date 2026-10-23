# A small repository and three patches somebody sent, for practising git apply.
# PATCH_DIR is the learner's working folder. It holds book, a repository with a branch called edits
# whose one commit has not been merged, and supplied, three patch files written elsewhere:
#   keys.patch   adds a file that is not in the repository yet
#   sweep.patch  adds a line with trailing whitespace
#   steam.diff   a patch written without the a/ and b/ prefixes git apply expects
# main and edits each changed yard.md, on different lines, so a patch made from the branch no longer
# applies to main on its own. The commits and the patches have fixed dates, identities and content,
# so every hash is the same for everybody. An existing working folder is left alone, so pressing the
# setup button twice cannot rebuild a repository under a solution.
set -eu
: "${PATCH_DIR:=/home/learner/lab/email-and-patches/plain}"
if [ -d "$PATCH_DIR" ]; then
  exit 0
fi

mkdir -p "$PATCH_DIR/supplied"
cd "$PATCH_DIR"
git init -q -b main book
cd "$PATCH_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

printf '%s\n' \
  'The yard opens at five.' \
  'The gate is locked at nine.' \
  'The compost goes out on Thursday.' \
  'The market starts at seven.' \
  'The oven is lit at four.' \
  'The board is printed on Monday.' \
  > yard.md
printf 'Deck oven: 40 minutes\nRack oven: 25 minutes\n' > oven.md
printf '\211PNG\r\n\032\n\000\001\002\003\000\004' > stamp.bin
git add .
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'

git switch -q -c edits
sed -i '3s/Thursday/Wednesday/' yard.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -a -m 'Move the compost day'

git switch -q main
sed -i '1s/five/half past four/' yard.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -a -m 'Open the yard earlier'

printf 'The spare key is with the oven fitter.\n' > keys.md
git add -N keys.md
git diff > "$PATCH_DIR/supplied/keys.patch"
git reset -q
rm -f keys.md

printf 'The last sweep is at eight.   \n' >> yard.md
git diff > "$PATCH_DIR/supplied/sweep.patch"
git checkout -q -- yard.md

printf 'Steam: 3 seconds\n' >> oven.md
git diff --no-prefix > "$PATCH_DIR/supplied/steam.diff"
git checkout -q -- oven.md
