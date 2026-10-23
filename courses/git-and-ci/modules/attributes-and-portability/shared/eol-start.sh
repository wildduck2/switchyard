# A repository whose files arrived with three different line endings, for practising text attributes.
# EOL_DIR is the learner's working folder. It holds book, a repository with no .gitattributes at all,
# committed on a machine where core.autocrlf was off, so whatever bytes each file had went into the
# object database unchanged: yard.md ends its lines with LF, windows.txt with CRLF, mixed.txt with
# both, and logo.png is binary with a CRLF inside it. That is the state a project reaches when
# several people commit from different operating systems without agreeing on anything, and it is the
# state the text attribute exists to clean up.
# The commit has a fixed date, identity and content, so every hash is the same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${EOL_DIR:=/home/learner/lab/attributes-and-portability/lineendings}"
if [ -d "$EOL_DIR" ]; then
  exit 0
fi

mkdir -p "$EOL_DIR"
cd "$EOL_DIR"

git init -q -b main book
cd "$EOL_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example
# core.autocrlf is off by default on this machine, and the lessons turn it on themselves. Writing it
# into the repository's own config makes that explicit, so a learner who has set it globally while
# experimenting still starts from the same place as everybody else
git config set --local core.autocrlf false

printf 'The yard opens at five.\nThe gate is locked at nine.\nThe compost goes out on Thursday.\n' > yard.md
printf 'Stall 1: bread\r\nStall 2: jam\r\nStall 3: cheese\r\n' > windows.txt
printf 'Deck oven: 40 minutes\r\nRack oven: 25 minutes\nProving drawer: 90 minutes\r\n' > mixed.txt
# a believable PNG header, a CRLF of its own and a NUL byte, which is what makes Git call it binary
printf '\211PNG\r\n\032\n\000\000\000\015IHDR a yard sign\r\n' > logo.png

git add .
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'
