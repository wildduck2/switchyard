# A repository whose filenames contain the things that break naive parsing: a space, a
# single quote, a non-ASCII letter and a newline. The working tree is left with one of
# each kind of change so that status, diff and ls-files all have something to say.
# AWKWARD_DIR is the working folder and yard is the repository.
set -eu
: "${AWKWARD_DIR:=/home/learner/lab/debugging-and-automation/awkward}"
if [ -d "$AWKWARD_DIR" ]; then
  exit 0
fi
mkdir -p "$AWKWARD_DIR"
cd "$AWKWARD_DIR"

NL=$(printf 'two\nlines.txt')

n=0
commit() { # commit <message>
  n=$((n + 1))
  d=$(printf '2026-05-%02dT09:00:00Z' "$n")
  GIT_AUTHOR_NAME="J Lerner" GIT_AUTHOR_EMAIL=jl@example.invalid GIT_AUTHOR_DATE="$d" \
  GIT_COMMITTER_NAME="J Lerner" GIT_COMMITTER_EMAIL=jl@example.invalid GIT_COMMITTER_DATE="$d" \
    git commit -q -m "$1"
}

git init -q -b main yard
cd yard
git config set user.name "J Lerner"
git config set user.email jl@example.invalid
mkdir -p notes

printf 'the awkward yard\n' > README.md
git add README.md
commit "a readme"

printf 'the first day\n' > "notes/day one.txt"
printf 'the owner of the yard\n' > "notes/it's mine.txt"
printf 'a note in another language\n' > "notes/caffè.txt"
printf 'the first line\nthe second line\n' > "$NL"
git add -A
commit "the awkward names"

printf 'the second day\n' >> "notes/day one.txt"
git add "notes/day one.txt"
commit "a second day"

GIT_COMMITTER_NAME="J Lerner" GIT_COMMITTER_EMAIL=jl@example.invalid \
GIT_COMMITTER_DATE="2026-05-03T09:00:00Z" \
  git tag -a v1 -m "the release with every awkward name"

# one of each kind of change, left in the working tree and the index
git mv "notes/caffè.txt" "notes/coffee.txt"
printf 'a third line\n' >> "$NL"
rm "notes/it's mine.txt"
printf 'not added yet\n' > "a new file.txt"
