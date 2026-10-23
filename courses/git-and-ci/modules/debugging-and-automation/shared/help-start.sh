# A small repository and a bin directory holding one external command, so that
# git help -a has something of ours to list alongside the built-ins.
# HELP_DIR is the working folder; yard is the repository and bin holds git-yard.
set -eu
: "${HELP_DIR:=/home/learner/lab/debugging-and-automation/help}"
if [ -d "$HELP_DIR" ]; then
  exit 0
fi
mkdir -p "$HELP_DIR/bin"
cd "$HELP_DIR"

git init -q -b main yard
cd yard
git config set user.name "J Lerner"
git config set user.email jl@example.invalid
printf 'the yard\n' > README.md
printf 'one\ntwo\nthree\n' > inventory.txt
git add README.md inventory.txt
GIT_AUTHOR_NAME="J Lerner" GIT_AUTHOR_EMAIL=jl@example.invalid GIT_AUTHOR_DATE="2026-08-01T09:00:00Z" \
GIT_COMMITTER_NAME="J Lerner" GIT_COMMITTER_EMAIL=jl@example.invalid GIT_COMMITTER_DATE="2026-08-01T09:00:00Z" \
  git commit -q -m "the first load"

cd "$HELP_DIR"
{
  printf '#!/bin/sh\n'
  printf '# A tiny external command, run as: git yard [count|where]\n'
  printf 'case "${1:-count}" in\n'
  printf '  count) printf "tracked files: %%s\\n" "$(git ls-files | wc -l)" ;;\n'
  printf '  where) printf "exec path: %%s\\n" "$(git --exec-path)" ;;\n'
  printf '  *) echo "usage: git yard [count|where]" >&2; exit 2 ;;\n'
  printf 'esac\n'
} > bin/git-yard
chmod 755 bin/git-yard
