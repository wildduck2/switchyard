# A repository with a remote that is never contacted, and three small programs that stand in for
# the credential helpers a real machine would have.
# CRED_DIR is the learner's working folder. It holds book, whose origin is an https URL on the
# made-up host yard.example, and helpers/, which holds askpass, trace and second. askpass answers
# the two prompts Git asks a terminal; trace is a credential helper that records every field Git
# hands it and answers with a username and password; second records and answers nothing, so the
# order helpers are consulted in can be read off the log. The username and password are invented
# for this lesson and work nowhere: nothing in this lesson opens a network connection.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${CRED_DIR:=/home/learner/lab/configuration-and-credentials/credentials}"
if [ -d "$CRED_DIR" ]; then
  exit 0
fi

mkdir -p "$CRED_DIR/helpers"
cd "$CRED_DIR"

cat > helpers/askpass <<'ASK'
#!/bin/sh
# Git runs an askpass program once per thing it needs, with the prompt as the only argument, and
# reads the answer from its standard output. A real one opens a window or asks the terminal; this
# one answers from the fixture, so a lesson can run without anybody typing a password.
case "$1" in
  Username*) echo day ;;
  Password*) echo labpass ;;
  *)         echo labpass ;;
esac
ASK

cat > helpers/trace <<'TRACE'
#!/bin/sh
# A credential helper is any program that reads name=value lines on its standard input and, for
# the get operation, writes back the ones it knows. Git passes the operation as the first
# argument: get, store or erase. This one answers get, and keeps a copy of everything it was
# handed in helper.log, so the exchange can be read after the fact.
set -eu
log=CREDLOG
{ printf '[trace %s]\n' "$1"; cat; } >> "$log"
if [ "$1" = get ]; then
  printf 'username=day\n'
  printf 'password=labpass\n'
fi
TRACE

cat > helpers/second <<'SECOND'
#!/bin/sh
# A second helper, so the order Git consults them in can be seen. It records that it was asked
# and answers nothing, which is what a helper does when it holds no entry for the URL.
set -eu
log=CREDLOG
{ printf '[second %s]\n' "$1"; cat; } >> "$log"
SECOND

sed -i "s|CREDLOG|$CRED_DIR/helper.log|" helpers/trace helpers/second
chmod 755 helpers/askpass helpers/trace helpers/second

git init -q -b main book
cd "$CRED_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example
git remote add origin https://yard.example/team/yard.git

printf 'The yard opens at five.\nThe gate is locked at nine.\n' > yard.md
git add yard.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'
