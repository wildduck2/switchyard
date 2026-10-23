# A project with twenty-four commits whose tally tool stopped printing the right total
# somewhere after the v1 tag. One pair of commits in the middle is a rewrite that does not
# run at all, so a test script has to report those as untestable rather than good or bad.
# BISECT_DIR is the working folder and yard is the repository.
set -eu
: "${BISECT_DIR:=/home/learner/lab/debugging-and-automation/bisect}"
if [ -d "$BISECT_DIR" ]; then
  exit 0
fi
mkdir -p "$BISECT_DIR"
cd "$BISECT_DIR"

n=0
commit() { # commit <message>
  n=$((n + 1))
  d=$(printf '2026-02-%02dT09:00:00Z' "$n")
  GIT_AUTHOR_NAME="J Lerner" GIT_AUTHOR_EMAIL=jl@example.invalid GIT_AUTHOR_DATE="$d" \
  GIT_COMMITTER_NAME="J Lerner" GIT_COMMITTER_EMAIL=jl@example.invalid GIT_COMMITTER_DATE="$d" \
    git commit -q -m "$1"
}

good_tally() {
  printf 'n=$1\ns=0\ni=1\nwhile [ $i -le $n ]; do\n  s=$((s + i))\n  i=$((i + 1))\ndone\necho $s\n' > src/tally.sh
}
broken_tally() {
  printf 'n=$1\ns=0\ni=1\nwhile [ $i -le $n ]\n  s=$((s + i))\n  i=$((i + 1))\ndone\necho $s\n' > src/tally.sh
}
off_by_one_tally() {
  printf 'n=$1\ns=0\ni=1\nwhile [ $i -lt $n ]; do\n  s=$((s + i))\n  i=$((i + 1))\ndone\necho $s\n' > src/tally.sh
}

git init -q -b main yard
cd yard
git config set user.name "J Lerner"
git config set user.email jl@example.invalid
mkdir -p src docs

printf 'the tally\n' > README.md
git add README.md
commit "a readme"

good_tally
git add src/tally.sh
commit "the tally tool"

GIT_COMMITTER_NAME="J Lerner" GIT_COMMITTER_EMAIL=jl@example.invalid \
GIT_COMMITTER_DATE="2026-02-02T09:00:00Z" \
  git tag -a v1 -m "the last release that worked"

i=3
while [ $i -le 11 ]; do
  printf 'note %d\n' "$i" >> docs/notes.md
  git add docs/notes.md
  commit "a note about step $i"
  i=$((i + 1))
done

broken_tally
git add src/tally.sh
commit "start rewriting the loop"

printf 'the rewrite is in progress\n' >> docs/notes.md
git add docs/notes.md
commit "note the rewrite"

good_tally
git add src/tally.sh
commit "finish rewriting the loop"

off_by_one_tally
git add src/tally.sh
commit "tighten the loop"

i=16
while [ $i -le 24 ]; do
  printf 'note %d\n' "$i" >> docs/notes.md
  git add docs/notes.md
  commit "a note about step $i"
  i=$((i + 1))
done

git gc -q --prune=now 2>/dev/null
