# A repository with a branch that conflicts on one file, a tracked file with two
# separate working-tree edits, and a third file to throw away, so that an
# editor's source-control view has something to stage, discard and merge.
# STUDIO_DIR is the working folder; studio is the repository.
set -eu
: "${STUDIO_DIR:=/home/learner/lab/environments-and-editors/studio}"
if [ -d "$STUDIO_DIR" ]; then
  exit 0
fi
mkdir -p "$STUDIO_DIR"
cd "$STUDIO_DIR"

git init -q -b main studio
cd studio
git config set user.name "J Lerner"
git config set user.email jl@example.invalid

c() {
  GIT_AUTHOR_NAME="J Lerner" GIT_AUTHOR_EMAIL=jl@example.invalid GIT_AUTHOR_DATE="$1" \
  GIT_COMMITTER_NAME="J Lerner" GIT_COMMITTER_EMAIL=jl@example.invalid GIT_COMMITTER_DATE="$1" \
    git commit -q -m "$2"
}

printf 'title: the spring show\nopens: ten\ncloses: five\n' > show.txt
printf 'one\ntwo\nthree\nfour\nfive\nsix\nseven\neight\nnine\nten\n' > list.txt
printf 'draft poster, not approved\n' > poster.txt
git add show.txt list.txt poster.txt
c "2026-09-01T09:00:00Z" "the first plan"

git switch -q -c evening
printf 'title: the spring show\nopens: ten\ncloses: nine\nstaff: two\n' > show.txt
git add show.txt
c "2026-09-02T10:00:00Z" "an evening timetable"

git switch -q main
printf 'title: the spring show\nopens: ten\ncloses: seven\nstaff: two\n' > show.txt
git add show.txt
c "2026-09-03T11:00:00Z" "a later close"

sed -i 's/^two$/two, revised/; s/^nine$/nine, revised/' list.txt
printf 'draft poster, not approved, and smudged\n' > poster.txt
