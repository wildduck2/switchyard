# One repository whose history has been signed by three different keys, and by nobody at all.
# VTRUST_DIR is the learner's working folder. It holds keys, with three disposable SSH key pairs
# made here so they can be thrown away with the lab; and book, a repository already set up to sign
# with the first of them.
# main has one unsigned commit and one signed by day. Three branches hang off it: signed-side,
# signed by day; unsigned-side, signed by nobody; stranger, signed by night; and revoked, signed by
# gone. There are three tags: v1.0.0 signed by day, v0.9.0 annotated but unsigned, and nightly,
# which is lightweight.
# No allowed signers file exists yet, so nothing can be verified until the lesson writes one.
# Every commit has a fixed date, identity and message. The hashes differ from machine to machine
# because each key pair is new, so nothing in the lesson depends on a particular one.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${VTRUST_DIR:=/home/learner/lab/signing-and-releases/trust}"
if [ -d "$VTRUST_DIR" ]; then
  exit 0
fi

mkdir -p "$VTRUST_DIR/keys"
cd "$VTRUST_DIR"
chmod 700 keys
for k in day night gone; do
  ssh-keygen -q -t ed25519 -C "$k@yard.example" -N '' -f "keys/$k"
done

git init -q -b main book
cd "$VTRUST_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example
git config set --local gpg.format ssh
git config set --local user.signingKey "$VTRUST_DIR/keys/day.pub"

export GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00'
export GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00'

printf '%s\n' 'The yard opens at five.' > yard.md
git add yard.md
git commit -q -m 'yard: start the book'

GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git tag -a v0.9.0 -m 'The quiet opening.'
git tag nightly

printf '%s\n' 'The gate is locked at nine.' >> yard.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -a -S -m 'yard: note the gate'
GIT_AUTHOR_DATE='2026-09-22T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T08:00:00+00:00' \
  git tag -s v1.0.0 -m 'The first opening.'

side() {
  git switch -q -c "$1" main
  printf '%s\n' "$3" > "$2"
  git add "$2"
  GIT_AUTHOR_DATE="2026-09-$4T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-$4T07:00:00+00:00" \
    git commit -q $5 -m "$6"
  git switch -q main
}

side signed-side   jam.md    'The jam stall opens at six.'      23 -S 'stall: add the jam stall'
side unsigned-side bread.md  'The bread stall opens at eight.'  24 '' 'stall: add the bread stall'

git config set --local user.signingKey "$VTRUST_DIR/keys/night.pub"
side stranger cheese.md 'The cheese stall opens at seven.' 25 -S 'stall: add the cheese stall'

git config set --local user.signingKey "$VTRUST_DIR/keys/gone.pub"
side revoked herbs.md 'The herb stall opens at nine.' 26 -S 'stall: add the herb stall'

git config set --local user.signingKey "$VTRUST_DIR/keys/day.pub"
