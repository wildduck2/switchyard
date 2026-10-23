# A repository big enough that the settings in this module change the numbers.
# SCALE_DIR is the learner's working folder. It holds yard.git, a bare repository with a hundred
# and twenty commits over six directories of ten files each, and nothing else: every clone in the
# lesson is made from it.
# SCALE_STAGE decides how far the setup goes. base, the default, leaves the bare repository with
# every object loose, the way it comes out of a local clone. packed runs maintenance on it. clones
# carries on and makes the two clones the lesson measures: full, an ordinary one with a commit of
# its own so that it has loose objects to tidy up, and narrow, a partial clone with a
# two-directory cone and a sparse index.
# The files are generated from one template with the path stamped into them, so they are large
# enough to matter, different from each other, and identical for every learner.
# The bare repository allows filtered fetches, which is what a partial clone needs from a server.
# Every commit has a fixed date, identity and content, so every hash is the same for everybody.
# Nothing here goes near a network: the clones in the lesson are made from a path.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${SCALE_DIR:=/home/learner/lab/monorepo-operations/scale}"
: "${SCALE_STAGE:=base}"
if [ -d "$SCALE_DIR" ]; then
  exit 0
fi

mkdir -p "$SCALE_DIR"
cd "$SCALE_DIR"

git init -q -b main build
cd "$SCALE_DIR/build"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

# One template, about eight kilobytes, with a placeholder for the file's own name.
i=1
while [ $i -le 200 ]; do
  printf 'line %04d of NAME, written when the yard was quiet\n' "$i"
  i=$((i + 1))
done > "$SCALE_DIR/template.tmp"

for dir in bakery mill office store tools yard; do
  mkdir "$dir"
  n=1
  while [ $n -le 10 ]; do
    name="$dir/sheet$(printf '%02d' $n).txt"
    sed -e "s|NAME|$name|" "$SCALE_DIR/template.tmp" > "$name"
    n=$((n + 1))
  done
done
rm -f "$SCALE_DIR/template.tmp"

printf '%s\n' 'The yard book.' > README.md
git add -A
GIT_AUTHOR_DATE='2026-09-01T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-01T07:00:00+00:00' \
  git commit -q -m 'book: the whole yard, in sixty sheets'

# A hundred and nineteen more commits, each appending to one sheet in rotation, so that the
# history has depth and the blobs have versions.
c=1
while [ $c -le 119 ]; do
  dir=$(printf '%s\n' bakery mill office store tools yard | sed -n -e "$(( (c % 6) + 1 ))p")
  name="$dir/sheet$(printf '%02d' $(( (c % 10) + 1 ))).txt"
  printf 'amended on day %03d\n' "$c" >> "$name"
  git add "$name"
  day=$(printf '%02d' $(( (c % 28) + 1 )))
  month=$(printf '%02d' $(( (c / 28) + 1 )))
  GIT_AUTHOR_DATE="2026-$month-${day}T08:00:00+00:00" GIT_COMMITTER_DATE="2026-$month-${day}T08:00:00+00:00" \
    git commit -q -m "book: amend $name on day $c"
  c=$((c + 1))
done

cd "$SCALE_DIR"
git clone -q --bare build yard.git
git -C yard.git config set uploadpack.allowFilter true
git -C yard.git config set uploadpack.allowAnySHA1InWant true
rm -rf "$SCALE_DIR/build"

if [ "$SCALE_STAGE" = "base" ]; then
  exit 0
fi

git -C yard.git maintenance run --task=gc

if [ "$SCALE_STAGE" = "packed" ]; then
  exit 0
fi

git clone -q "file://$SCALE_DIR/yard.git" full
cd "$SCALE_DIR/full"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example
printf 'amended after the clone\n' >> office/sheet01.txt
git add office/sheet01.txt
GIT_AUTHOR_DATE='2026-10-01T07:00:00+00:00' GIT_COMMITTER_DATE='2026-10-01T07:00:00+00:00' \
  git commit -q -m 'book: a note added in the clone'
cd "$SCALE_DIR"

git clone -q --filter=blob:none --sparse "file://$SCALE_DIR/yard.git" narrow
cd "$SCALE_DIR/narrow"
git sparse-checkout set --cone bakery mill
git sparse-checkout init --cone --sparse-index
git status --porcelain=v2 >/dev/null
