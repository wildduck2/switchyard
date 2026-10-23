# Three repositories for the two checks Git makes before it trusts what it finds on disk.
# TRUST_DIR is the learner's working folder. It holds mine, an ordinary repository owned by the
# learner; theirs, a copy of it owned by root, which is what an untrusted repository looks like
# from Git's side; and super, a small superproject whose one submodule is a plain path on this
# machine, so the transport restriction that stops a clone from fetching a submodule over the
# file protocol has something to stop. theirs carries a safe.directory setting in its own
# configuration file, put there before the owner changed, because a repository vouching for
# itself is precisely what Git refuses to believe.
# Making theirs root-owned needs one sudo, and that is the only thing here that does; the node's
# reset runs as root and clears the lab folder whatever it holds.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${TRUST_DIR:=/home/learner/lab/configuration-and-credentials/trust}"
if [ -d "$TRUST_DIR" ]; then
  exit 0
fi

mkdir -p "$TRUST_DIR"
cd "$TRUST_DIR"

git init -q -b main mine
cd "$TRUST_DIR/mine"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example
printf 'The yard opens at five.\nThe gate is locked at nine.\n' > yard.md
git add yard.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'

cd "$TRUST_DIR"
cp -r mine theirs
git -C theirs config set --local safe.directory "$TRUST_DIR/theirs"
sudo chown -R root:root theirs

git init -q -b main super
cd "$TRUST_DIR/super"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example
printf 'The market has two stalls.\n' > market.md
git add market.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'Start the market'
git -c protocol.file.allow=always submodule add -q "$TRUST_DIR/mine" yard
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -m 'Add the yard book as a submodule'
