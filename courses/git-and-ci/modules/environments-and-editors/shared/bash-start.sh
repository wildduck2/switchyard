# A bare origin with two branches and an annotated tag, plus a clone that has
# only main locally — enough for the prompt script to have state to report and
# for the completion script to have refs to offer.
# BASH_DIR is the working folder; origin.git is bare, seed is where the history
# is built and shop is the clone you work in.
set -eu
: "${BASH_DIR:=/home/learner/lab/environments-and-editors/bash}"
if [ -d "$BASH_DIR" ]; then
  exit 0
fi
mkdir -p "$BASH_DIR"
cd "$BASH_DIR"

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
git add core.txt
c "2026-10-01T09:00:00Z" "the first import"
GIT_COMMITTER_NAME="J Lerner" GIT_COMMITTER_EMAIL=jl@example.invalid \
  GIT_COMMITTER_DATE="2026-10-01T09:00:00Z" git tag -a v1 -m "the first release"
printf 'delta\n' >> core.txt
git add core.txt
c "2026-10-02T09:00:00Z" "a fourth line"
git remote add origin "$BASH_DIR/origin.git"
git push -q -u origin main
git push -q origin v1
git checkout -q -b topic
printf 'epsilon\n' >> core.txt
git add core.txt
c "2026-10-03T09:00:00Z" "a line on the topic branch"
git push -q -u origin topic
git checkout -q main

cd "$BASH_DIR"
git clone -q origin.git shop
cd shop
git config set user.name "J Lerner"
git config set user.email jl@example.invalid
