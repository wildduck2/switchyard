# Two repositories for reading Git's configuration out of the scopes it comes from.
# SCOPES_DIR is the learner's working folder. It holds work, a repository with a local identity
# and a few local settings, and clients/acme/site, a second repository used to show a conditional
# include that matches on where a repository sits. identity.conf beside it is the file such an
# include pulls in. Neither the global nor the system file is touched: the lesson writes those
# itself, and every lesson starts with both of them gone.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${SCOPES_DIR:=/home/learner/lab/configuration-and-credentials/scopes}"
if [ -d "$SCOPES_DIR" ]; then
  exit 0
fi

mkdir -p "$SCOPES_DIR/clients/acme"

git init -q -b main "$SCOPES_DIR/work"
cd "$SCOPES_DIR/work"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example
git config set --local core.autocrlf false
git config set --local pull.rebase true
git config set --local gc.pruneExpire '3.weeks.ago'
git config set --local gc.reflogExpire '2026-12-01 00:00:00 +0000'
printf '%s\n' \
  'The yard opens at five.' \
  'The gate is locked at nine.' \
  > yard.md
git add yard.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'

# this one deliberately has no identity of its own: the lesson gives it one with a conditional
# include, which only shows anything if the local file is silent
git init -q -b main "$SCOPES_DIR/clients/acme/site"
cd "$SCOPES_DIR/clients/acme/site"
printf 'The Acme stall is on the east side.\n' > stall.md
git add stall.md
GIT_AUTHOR_NAME='Day Baker' GIT_AUTHOR_EMAIL='day@yard.example' \
GIT_COMMITTER_NAME='Day Baker' GIT_COMMITTER_EMAIL='day@yard.example' \
GIT_AUTHOR_DATE='2026-09-20T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T08:00:00+00:00' \
  git commit -q -m 'Start the Acme notes'

# the file a conditional include will read: written with git itself, so it is laid out the way
# git writes configuration rather than the way a heredoc would
CONF="$SCOPES_DIR/clients/acme/identity.conf"
git config set --file "$CONF" user.email day@acme.example
git config set --file "$CONF" core.whitespace 'trailing-space,tab-in-indent'
git config set --file "$CONF" commit.template "$SCOPES_DIR/clients/acme/message.txt"
printf '\n# Acme work: put the ticket number on the first line.\n' \
  > "$SCOPES_DIR/clients/acme/message.txt"
