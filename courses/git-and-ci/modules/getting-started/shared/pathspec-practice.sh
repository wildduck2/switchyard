# Two commits distinguish the main branch from the file named main. Names with a space and a
# leading dash, plus nested text files, give pathspecs something real to select. PATHS_DIRTY=1
# edits every text file and the Markdown file for a selective staging task. Never reset an
# existing repository or touch global identity settings.
set -eu
: "${PATHS_REPO:=/home/learner/lab/getting-started/command-line-and-paths/selection}"
: "${PATHS_DIRTY:=0}"
if git -C "$PATHS_REPO" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$PATHS_REPO/docs/archive"
cd "$PATHS_REPO"
git init -b main -q
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com
printf 'sourdough\n' > 'menu board.txt'
printf 'opening notes\n' > main
printf 'draft\n' > ./-draft.txt
printf 'sourdough\n' > docs/today.txt
printf 'rye\n' > docs/archive/old.txt
printf 'Archive notes\n' > docs/archive/notes.md
git add .
git commit -q -m 'Write the bakery notes'
printf 'rye\n' >> docs/today.txt
git add docs/today.txt
git commit -q -m 'Add rye to today'
if [ "$PATHS_DIRTY" = 1 ]; then
  printf 'ready\n' >> ./-draft.txt
  printf 'rye\n' >> 'menu board.txt'
  printf 'spelt\n' >> docs/today.txt
  printf 'archived\n' >> docs/archive/old.txt
  printf 'Keep this edit for later\n' >> docs/archive/notes.md
fi
