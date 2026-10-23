# A small repository and one ready-made external command, for practising aliases.
# ALIAS_DIR is the learner's working folder. It holds book, a repository with three commits, a
# subdirectory to run commands from, and tools/git-stalls: an ordinary shell script whose name
# starts with git-, which is all it takes for Git to run it as a subcommand once the directory
# holding it is on PATH.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${ALIAS_DIR:=/home/learner/lab/configuration-and-credentials/aliases}"
if [ -d "$ALIAS_DIR" ]; then
  exit 0
fi

mkdir -p "$ALIAS_DIR/tools"

cat > "$ALIAS_DIR/tools/git-stalls" <<'TOOL'
#!/bin/sh
# Prints the stall list out of a commit. Git runs this for `git stalls` because the name starts
# with git- and the directory is on PATH. Unlike an alias beginning with !, an external command
# is not moved to the top of the working tree first: it starts where you were standing.
set -eu
printf 'from %s\n' "$(basename "$PWD")"
git show "${1:-HEAD}:stalls.md"
TOOL
chmod 755 "$ALIAS_DIR/tools/git-stalls"

git init -q -b main "$ALIAS_DIR/book"
cd "$ALIAS_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

printf '%s\n' \
  'The yard opens at five.' \
  'The gate is locked at nine.' \
  > yard.md
git add yard.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'

printf 'Stall 1: bread\nStall 2: jam\n' > stalls.md
git add stalls.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'Add the stall list'

mkdir -p notes
printf 'The oven needs an hour.\n' > notes/oven.md
printf 'Stall 3: cheese\n' >> stalls.md
git add notes/oven.md stalls.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -m 'Write down the oven time'
