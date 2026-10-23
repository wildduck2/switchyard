# A bare origin, an annotated tag and a clone with a subdirectory, so that
# vcs_info has a branch, a tag, a repository name and a subdirectory to
# report, and so that a conflict can be arranged inside the clone.
# ZSH_DIR is the working folder; origin.git is bare and shop is the clone.
set -eu
: "${ZSH_DIR:=/home/learner/lab/environments-and-editors/zsh}"
if [ -d "$ZSH_DIR" ]; then
  exit 0
fi
mkdir -p "$ZSH_DIR"
cd "$ZSH_DIR"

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
mkdir docs
printf 'the handbook\n' > docs/handbook.md
git add core.txt docs/handbook.md
c "2026-10-05T09:00:00Z" "the first import"
GIT_COMMITTER_NAME="J Lerner" GIT_COMMITTER_EMAIL=jl@example.invalid \
  GIT_COMMITTER_DATE="2026-10-05T09:00:00Z" git tag -a v1 -m "the first release"
printf 'delta\n' >> core.txt
git add core.txt
c "2026-10-06T09:00:00Z" "a fourth line"
git remote add origin "$ZSH_DIR/origin.git"
git push -q -u origin main
git push -q origin v1

cd "$ZSH_DIR"
git clone -q origin.git shop
cd shop
git config set user.name "J Lerner"
git config set user.email jl@example.invalid
