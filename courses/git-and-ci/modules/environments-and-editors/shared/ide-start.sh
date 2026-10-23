# A bare repository, a second clone standing in for a teammate, and a working
# clone that is one commit ahead, one commit behind, and dirty — the state an
# IDE's version-control panel is usually looking at.
# IDE_DIR is the working folder; origin.git is bare, seed is the teammate's
# clone and work is yours.
set -eu
: "${IDE_DIR:=/home/learner/lab/environments-and-editors/ide}"
if [ -d "$IDE_DIR" ]; then
  exit 0
fi
mkdir -p "$IDE_DIR"
cd "$IDE_DIR"

c() {
  GIT_AUTHOR_NAME="J Lerner" GIT_AUTHOR_EMAIL=jl@example.invalid GIT_AUTHOR_DATE="$1" \
  GIT_COMMITTER_NAME="J Lerner" GIT_COMMITTER_EMAIL=jl@example.invalid GIT_COMMITTER_DATE="$1" \
    git commit -q -m "$2"
}

git init -q --bare -b main origin.git

git init -q -b main seed
cd seed
git config set user.name "J Lerner"
git config set user.email jl@example.invalid
printf 'alpha\nbeta\ngamma\n' > core.txt
printf 'notes for the team\n' > notes.md
git add core.txt notes.md
c "2026-09-10T09:00:00Z" "the first import"
git remote add origin "$IDE_DIR/origin.git"
git push -q -u origin main

cd "$IDE_DIR"
git clone -q origin.git work

cd seed
printf 'delta\n' >> core.txt
git add core.txt
c "2026-09-11T10:00:00Z" "a fourth line upstream"
git push -q origin main

cd "$IDE_DIR/work"
git config set user.name "J Lerner"
git config set user.email jl@example.invalid
printf 'a local note\n' >> notes.md
git add notes.md
c "2026-09-12T11:00:00Z" "a local note"
printf 'alpha\nbeta changed\ngamma\n' > core.txt
printf 'work in progress, do not commit\n' > wip.txt
