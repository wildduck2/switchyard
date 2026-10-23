# A repository whose files exercise everything a filesystem can disagree about.
# NAMES_DIR is the learner's working folder. It holds book, a repository with one commit that
# contains a plain file, two shell scripts that are not executable yet, and a symbolic link. The
# scripts are deliberately left at mode 644 so that making one of them a program is the learner's
# job; the link is there because the index records it as a third kind of entry entirely.
# The commit has a fixed date, identity and content, so every hash is the same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${NAMES_DIR:=/home/learner/lab/attributes-and-portability/portable}"
if [ -d "$NAMES_DIR" ]; then
  exit 0
fi

mkdir -p "$NAMES_DIR"
cd "$NAMES_DIR"

git init -q -b main book
cd "$NAMES_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

printf '%s\n' \
  'The yard opens at five.' \
  'The gate is locked at nine.' \
  'The compost goes out on Thursday.' \
  > yard.md

printf '%s\n' \
  '# Sweep the yard and empty the bins.' \
  'find /var/yard -name "*.leaf" -delete' \
  > sweep.sh

printf '%s\n' \
  '# Bring the deck oven up to temperature.' \
  'printf 230 > /var/run/oven.target' \
  > oven.sh

# a symbolic link, which the index stores as a mode of its own with the target as its contents
ln -s yard.md latest.md

git add .
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'
