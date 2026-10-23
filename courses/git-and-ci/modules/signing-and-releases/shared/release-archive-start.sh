# One small project with two signed releases, and the key that signed them.
# RELA_DIR is the learner's working folder. It holds keys, with one disposable SSH key pair and an
# allowed signers file naming it, made here so they can be thrown away with the lab; and book, the
# project itself.
# book has two commits. The first adds a README, a source folder, a documentation folder and a
# VERSION file holding two $Format$ placeholders, and is tagged v0.9.0. The second adds a
# .gitattributes that keeps the documentation out of archives and asks for the placeholders to be
# filled in, and is tagged v1.0.0. Both tags are signed.
# Every commit has a fixed date, identity and content; only the signatures differ from machine to
# machine, because the key is new each time.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${RELA_DIR:=/home/learner/lab/signing-and-releases/release}"
if [ -d "$RELA_DIR" ]; then
  exit 0
fi

mkdir -p "$RELA_DIR/keys"
cd "$RELA_DIR"
chmod 700 keys
ssh-keygen -q -t ed25519 -C 'day@yard.example' -N '' -f keys/day
printf 'day@yard.example %s' "$(cat keys/day.pub)" > keys/allowed_signers

git init -q -b main book
cd "$RELA_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example
git config set --local gpg.format ssh
git config set --local user.signingKey "$RELA_DIR/keys/day.pub"
git config set --local gpg.ssh.allowedSignersFile "$RELA_DIR/keys/allowed_signers"

mkdir -p src docs
printf '%s\n' 'The yard opens at five.' 'The gate is locked at nine.' > README.md
printf '%s\n' 'print("the yard is open")' > src/yard.py
printf '%s\n' 'How the long bench was built.' > docs/building.md
printf 'commit: $Format:%%H$\nbuilt:  $Format:%%cI$\n' > VERSION

git add .
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'yard: start the book'
GIT_AUTHOR_DATE='2026-09-20T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T08:00:00+00:00' \
  git tag -s v0.9.0 -m 'The quiet opening.'

printf '%s\n' 'docs/ export-ignore' 'VERSION export-subst' > .gitattributes
git add .gitattributes
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'build: keep the docs out of archives'
GIT_AUTHOR_DATE='2026-09-21T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T08:00:00+00:00' \
  git tag -s v1.0.0 -m 'The first opening.'
