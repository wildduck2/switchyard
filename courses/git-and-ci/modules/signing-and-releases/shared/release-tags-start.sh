# One repository whose history has releases in it, so that tags can be asked about rather than made
# up.
# RTAG_DIR is the learner's working folder. It holds book, a repository with nine commits on main,
# a side branch of two more, and four tags: three annotated releases and one lightweight marker.
# Every commit and tag has a fixed date, identity and content, so every hash is the same for
# everybody and `git describe` says the same thing on every machine.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${RTAG_DIR:=/home/learner/lab/signing-and-releases/tags}"
if [ -d "$RTAG_DIR" ]; then
  exit 0
fi

mkdir -p "$RTAG_DIR"
cd "$RTAG_DIR"

git init -q -b main book
cd "$RTAG_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

n=0
say() {
  n=$((n + 1))
  printf '%s\n' "$2" >> "$1"
  git add "$1"
  GIT_AUTHOR_DATE="2026-09-$(printf '%02d' $((9 + n)))T07:00:00+00:00" \
  GIT_COMMITTER_DATE="2026-09-$(printf '%02d' $((9 + n)))T07:00:00+00:00" \
    git commit -q -m "$3"
}

tag_it() {
  GIT_COMMITTER_DATE="2026-09-$(printf '%02d' $((9 + n)))T08:00:00+00:00" \
    git tag -a "$1" -m "$2"
}

say yard.md 'The yard opens at five.'            'yard: start the book'
say yard.md 'The gate is locked at nine.'        'yard: note the gate'
tag_it v0.9.0-rc1 'A first look, before the opening.'
say yard.md 'The jam stall opens at six.'        'yard: note the jam stall'
say yard.md 'The cheese stall opens at seven.'   'yard: note the cheese stall'
tag_it v1.0.0 'The first opening.'
say oven.md 'The deck oven is lit at four.'      'oven: note the deck oven'
say oven.md 'The rack oven is lit at five.'      'oven: note the rack oven'
tag_it v1.1.0 'The second opening, with the ovens.'
say yard.md 'The bins go out on Friday.'         'yard: note the bin day'
git tag nightly
say yard.md 'The compost goes out on Thursday.'  'yard: note the compost day'
say yard.md 'The flour comes on Tuesday.'        'yard: note the flour delivery'

git switch -q -c side v1.1.0
say stall.md 'The bread stall opens at eight.'   'stall: note the bread stall'
say stall.md 'The pie stall opens at nine.'      'stall: note the pie stall'
git switch -q main
