# One repository with three branches, for working on more than one of them at a time.
# WT_DIR is the learner's working folder. It holds book, a repository of five commits on main with
# two other branches: nightwork, one commit ahead of where it left main, and release, two commits
# behind the tip.
# Worktrees are made beside it during the lesson, which is why the folder has room for them.
# Commits have fixed dates, identities and content, so every hash is the same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${WT_DIR:=/home/learner/lab/monorepo-operations/worktrees}"
if [ -d "$WT_DIR" ]; then
  exit 0
fi

mkdir -p "$WT_DIR"
cd "$WT_DIR"
git init -q -b main book
cd "$WT_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

# $1 is the day in September, $2 the message.
on() {
  git add -A
  GIT_AUTHOR_DATE="2026-09-$1T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-$1T07:00:00+00:00" \
    git commit -q -m "$2"
}

printf '%s\n' 'The yard book.' > README.md
on 01 'book: start the yard book'

mkdir yard
printf '%s\n' 'The yard opens at five.' > yard/open.md
printf '%s\n' 'The gate is locked at nine.' > yard/gate.md
on 02 'yard: opening and locking'

mkdir bakery
printf '%s\n' 'The ovens are lit at four.' > bakery/ovens.md
on 03 'bakery: light the ovens'

git branch release

printf '%s\n' 'The flour comes on Tuesday.' > bakery/flour.md
on 04 'bakery: the flour delivery'

printf '%s\n' 'The compost goes out on Thursday.' >> yard/open.md
on 05 'yard: note the compost day'

git switch -q -c nightwork 'HEAD~2'
printf '%s\n' 'The night bread goes in at one.' > bakery/night.md
on 06 'night: the bread timings'

git switch -q main
