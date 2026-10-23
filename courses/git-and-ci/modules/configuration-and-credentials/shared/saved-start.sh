# A repository, a stand-in password prompt and a directory for a cache daemon's socket.
# SAVED_DIR is the learner's working folder. It holds book, whose origin is an https URL on the
# made-up host yard.example; askpass, which answers the two prompts Git asks a terminal so the
# lesson runs without anybody typing; and cache, an empty directory for the credential cache's
# socket. That directory is deliberately created with ordinary permissions rather than 0700,
# because the first thing the cache helper does with a directory somebody else could read is
# refuse to use it, and seeing that refusal once is worth more than reading about it.
# The usernames and passwords in this lesson are invented and work nowhere, and nothing here
# opens a network connection.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${SAVED_DIR:=/home/learner/lab/configuration-and-credentials/saved}"
if [ -d "$SAVED_DIR" ]; then
  exit 0
fi

mkdir -p "$SAVED_DIR"
cd "$SAVED_DIR"

cat > askpass <<'ASK'
#!/bin/sh
# Git runs an askpass program once per thing it needs, with the prompt as the only argument, and
# reads the answer from its standard output. A real one opens a window or asks the terminal.
case "$1" in
  Username*) echo day ;;
  Password*) echo labpass ;;
  *)         echo labpass ;;
esac
ASK
chmod 755 askpass

mkdir cache
chmod 0755 cache

git init -q -b main book
cd "$SAVED_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example
git remote add origin https://yard.example/team/yard.git

printf 'The yard opens at five.\nThe gate is locked at nine.\n' > yard.md
git add yard.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'
