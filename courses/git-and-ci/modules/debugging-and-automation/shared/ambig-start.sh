# A repository built to be ambiguous: a branch and a file both called report, a branch
# and a tag both called dup, and a tracked file whose name begins with a dash. One file
# is left modified so that the exit-code options have something to report.
# AMBIG_DIR is the working folder and yard is the repository.
set -eu
: "${AMBIG_DIR:=/home/learner/lab/debugging-and-automation/ambig}"
if [ -d "$AMBIG_DIR" ]; then
  exit 0
fi
mkdir -p "$AMBIG_DIR"
cd "$AMBIG_DIR"

n=0
commit() { # commit <message>
  n=$((n + 1))
  d=$(printf '2026-06-%02dT09:00:00Z' "$n")
  GIT_AUTHOR_NAME="J Lerner" GIT_AUTHOR_EMAIL=jl@example.invalid GIT_AUTHOR_DATE="$d" \
  GIT_COMMITTER_NAME="J Lerner" GIT_COMMITTER_EMAIL=jl@example.invalid GIT_COMMITTER_DATE="$d" \
    git commit -q -m "$1"
}

git init -q -b main yard
cd yard
git config set user.name "J Lerner"
git config set user.email jl@example.invalid

printf 'the yard\n' > README.md
git add README.md
commit "a readme"

printf 'four hundred boxes\nthree hundred crates\n' > report
git add report
commit "the daily report"

printf 'this file is named like an option\n' > -v.txt
git add -- -v.txt
commit "a file named like an option"

printf 'five hundred boxes\nthree hundred crates\n' > report
git add report
commit "a busier day"

GIT_COMMITTER_NAME="J Lerner" GIT_COMMITTER_EMAIL=jl@example.invalid \
GIT_COMMITTER_DATE="2026-06-04T09:00:00Z" \
  git tag -a v1 -m "the release"

# a branch whose name is also a tracked file, and a branch and a tag with one name
git branch report main~2
git branch dup main~2
GIT_COMMITTER_NAME="J Lerner" GIT_COMMITTER_EMAIL=jl@example.invalid \
GIT_COMMITTER_DATE="2026-06-04T09:00:00Z" \
  git tag -a dup -m "a tag with a branch's name"

printf 'the yard\n\nthe report is in report.\n' > README.md
