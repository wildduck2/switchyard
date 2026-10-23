# A project whose render tool grew a --width option somewhere between the v1 tag and the
# tip. The option arrived on a branch that was merged, the branch has one commit in the
# middle that does not parse, and most of the commits on the way only touch docs.
# MERGES_DIR is the working folder and yard is the repository.
set -eu
: "${MERGES_DIR:=/home/learner/lab/debugging-and-automation/merges}"
if [ -d "$MERGES_DIR" ]; then
  exit 0
fi
mkdir -p "$MERGES_DIR"
cd "$MERGES_DIR"

n=0
commit() { # commit <message>
  n=$((n + 1))
  d=$(printf '2026-03-%02dT09:00:00Z' "$n")
  GIT_AUTHOR_NAME="J Lerner" GIT_AUTHOR_EMAIL=jl@example.invalid GIT_AUTHOR_DATE="$d" \
  GIT_COMMITTER_NAME="J Lerner" GIT_COMMITTER_EMAIL=jl@example.invalid GIT_COMMITTER_DATE="$d" \
    git commit -q -m "$1"
}
merge_in() { # merge_in <branch> <message>
  n=$((n + 1))
  d=$(printf '2026-03-%02dT09:00:00Z' "$n")
  GIT_AUTHOR_NAME="J Lerner" GIT_AUTHOR_EMAIL=jl@example.invalid GIT_AUTHOR_DATE="$d" \
  GIT_COMMITTER_NAME="J Lerner" GIT_COMMITTER_EMAIL=jl@example.invalid GIT_COMMITTER_DATE="$d" \
    git merge -q --no-ff -m "$2" "$1"
}
note() { # note <text>
  printf '%s\n' "$1" >> docs/notes.md
  git add docs/notes.md
}

fixed_render() {
  printf 'i=0\nwhile [ $i -lt 4 ]; do\n  printf "#"\n  i=$((i + 1))\ndone\necho\n' > src/render.sh
}
broken_render() {
  printf 'i=0\nwhile [ $i -lt 4 ]\n  printf "#"\n  i=$((i + 1))\ndone\necho\n' > src/render.sh
}
wide_render() {
  printf 'w=4\nif [ "$1" = "--width" ]; then\n  w=$2\nfi\ni=0\nwhile [ $i -lt $w ]; do\n  printf "#"\n  i=$((i + 1))\ndone\necho\n' > src/render.sh
}

git init -q -b main yard
cd yard
git config set user.name "J Lerner"
git config set user.email jl@example.invalid
mkdir -p src docs

printf 'the yard\n' > README.md
git add README.md
commit "a readme"

fixed_render
git add src/render.sh
commit "the render tool"

GIT_COMMITTER_NAME="J Lerner" GIT_COMMITTER_EMAIL=jl@example.invalid \
GIT_COMMITTER_DATE="2026-03-02T09:00:00Z" \
  git tag -a v1 -m "the release with the fixed width"

note "the yard renders a bar"
commit "a note about the bar"

note "the bar is four wide"
commit "another note"

printf 'the yard\n\nrun src/render.sh to draw a bar.\n' > README.md
git add README.md
commit "tidy the readme"

note "nobody has asked for a wider bar yet"
commit "a third note"

git checkout -q -b widen

broken_render
git add src/render.sh
commit "start the width option"

fixed_render
printf 'the width option is half written\n' > docs/widen.md
git add src/render.sh docs/widen.md
commit "make it parse again"

wide_render
git add src/render.sh
commit "add the width option"

printf 'the width option takes a number\n' > docs/widen.md
git add docs/widen.md
commit "document the width option"

git checkout -q main
merge_in widen "merge the width option"

note "the bar can be any width now"
commit "a fourth note"

note "somebody asked about colours"
commit "a fifth note"

git checkout -q -b tidy
note "the notes need sorting"
commit "sort the notes"
note "the notes are sorted"
commit "finish sorting the notes"
git checkout -q main
merge_in tidy "merge the note tidying"

note "a sixth note"
commit "a sixth note"

note "a seventh note"
commit "a seventh note"

note "an eighth note"
commit "an eighth note"

git branch -q -D widen
git branch -q -D tidy
git gc -q --prune=now 2>/dev/null
