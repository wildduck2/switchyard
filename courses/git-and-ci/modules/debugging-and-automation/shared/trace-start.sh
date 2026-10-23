# A repository with enough files to make Git do visible work, cloned from a bare
# remote over a file:// URL so a fetch spawns a real upload-pack, with the remote
# two commits ahead and the working tree left dirty.
# TRACE_DIR is the working folder; work is the clone and origin.git is the remote.
set -eu
: "${TRACE_DIR:=/home/learner/lab/debugging-and-automation/trace}"
if [ -d "$TRACE_DIR" ]; then
  exit 0
fi
mkdir -p "$TRACE_DIR"
cd "$TRACE_DIR"

n=0
commit() { # commit <message>
  n=$((n + 1))
  d=$(printf '2026-07-%02dT09:00:00Z' "$n")
  GIT_AUTHOR_NAME="J Lerner" GIT_AUTHOR_EMAIL=jl@example.invalid GIT_AUTHOR_DATE="$d" \
  GIT_COMMITTER_NAME="J Lerner" GIT_COMMITTER_EMAIL=jl@example.invalid GIT_COMMITTER_DATE="$d" \
    git commit -q -m "$1"
}

git init -q -b main up
cd up
git config set user.name "J Lerner"
git config set user.email jl@example.invalid

i=1
while [ "$i" -le 40 ]; do
  mkdir -p "src/pack$i"
  j=1
  while [ "$j" -le 8 ]; do
    printf 'pack %d part %d\n' "$i" "$j" > "src/pack$i/file$j.txt"
    j=$((j + 1))
  done
  i=$((i + 1))
done
git add -A
commit "the first load"

i=1
while [ "$i" -le 11 ]; do
  printf 'pack %d part 1\nrevised in round %d\n' "$i" "$i" > "src/pack$i/file1.txt"
  git add -A
  commit "round $i of the revisions"
  i=$((i + 1))
done

cd "$TRACE_DIR"
git clone -q --bare up origin.git
git clone -q "file://$TRACE_DIR/origin.git" work

cd "$TRACE_DIR/up"
printf 'pack 1 part 2\na late change\n' > src/pack1/file2.txt
git add -A
commit "a late change"
printf 'pack 2 part 2\nanother late change\n' > src/pack2/file2.txt
git add -A
commit "another late change"
git push -q "$TRACE_DIR/origin.git" main

cd "$TRACE_DIR/work"
git config set user.name "J Lerner"
git config set user.email jl@example.invalid
printf 'pack 1 part 1\nedited here\n' > src/pack1/file1.txt
printf 'not added yet\n' > src/pack2/scratch.txt
