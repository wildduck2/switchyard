# Two repositories and the hook scripts for watching every reference change, and for taking a push
# into a working tree.
# RTHOOKS_DIR is the learner's working folder. It holds book, a repository with one commit whose
# `site` remote is the second repository; site, an ordinary non-bare clone standing in for a
# machine that serves files straight out of its working tree; and policy, the scripts the lesson
# installs, together with two instruction files for `git update-ref --stdin`.
# Nothing here goes near a network: both repositories are directories on the same machine.
# The commit has a fixed date, identity and content, so every hash is the same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${RTHOOKS_DIR:=/home/learner/lab/hooks-and-policy/refs}"
if [ -d "$RTHOOKS_DIR" ]; then
  exit 0
fi

mkdir -p "$RTHOOKS_DIR/policy"
cd "$RTHOOKS_DIR"

cat > policy/trace-refs <<'HOOK'
#!/bin/sh
# $1 is the state of the transaction: prepared, committed or aborted. Every reference in it
# arrives on standard input as the old name, the new name and the reference.
# Only real references and HEAD are reported, so that the names Git keeps for its own bookkeeping
# do not drown the output; one later block puts them back.
while read -r old new ref; do
  case "$ref" in
    refs/*|HEAD) printf 'reference-transaction %s: %s %s %s\n' "$1" "$old" "$new" "$ref" ;;
  esac
done
exit 0
HOOK

cat > policy/trace-every-ref <<'HOOK'
#!/bin/sh
# The same, with nothing filtered out at all.
while read -r old new ref; do
  printf 'reference-transaction %s: %s %s %s\n' "$1" "$old" "$new" "$ref"
done
exit 0
HOOK

cat > policy/protect-release <<'HOOK'
#!/bin/sh
# Refuses, while the transaction is still only prepared, to let a release branch be created here.
state=$1
while read -r old new ref; do
  printf 'protect-release %s: %s\n' "$state" "$ref"
  case "$state:$ref" in
    prepared:refs/heads/release/*)
      echo "protect-release: release branches are made by the release manager, not here" >&2
      exit 1
      ;;
  esac
done
exit 0
HOOK

cat > policy/deploy-tree <<'HOOK'
#!/bin/sh
# Takes over the job of putting a pushed commit into this repository's working tree.
# $1 is the commit that has just been received.
echo "deploy-tree: putting $1 into the working tree" >&2
git update-index -q --refresh
git read-tree -u -m HEAD "$1" || exit 1
exit 0
HOOK

cat > policy/frozen <<'HOOK'
#!/bin/sh
# A push-to-checkout that refuses, so nothing is deployed and the branch does not move.
echo "frozen: the site is not taking deployments today" >&2
exit 1
HOOK

cat > policy/create-three.txt <<'TX'
create refs/heads/one HEAD
create refs/heads/two HEAD
create refs/tags/marker HEAD
TX

cat > policy/delete-two.txt <<'TX'
delete refs/heads/one
delete refs/heads/two
TX

chmod 755 policy/trace-refs policy/trace-every-ref policy/protect-release policy/deploy-tree \
  policy/frozen
chmod 644 policy/create-three.txt policy/delete-two.txt

git init -q -b main book
cd "$RTHOOKS_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

printf '%s\n' \
  'The yard opens at five.' \
  'The gate is locked at nine.' \
  > yard.md
git add .
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'yard: start the book'

cd "$RTHOOKS_DIR"
git clone -q book site
cd "$RTHOOKS_DIR/site"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

cd "$RTHOOKS_DIR/book"
git remote add site ../site
