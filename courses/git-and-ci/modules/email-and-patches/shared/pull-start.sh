# Four repositories, for asking a maintainer to pull a branch.
# PULL_DIR is the learner's working folder. It holds:
#   yard.git      the project's own repository, bare, where the maintainer pushes
#   fork.git      the contributor's public repository, bare, a clone of yard.git
#   work          the contributor's clone of fork.git, with yard.git as a second remote
#   maintainer    the maintainer's clone of yard.git
# work has a branch called series with three commits on it, and none of them is pushed. The
# maintainer has already written one of the three by hand, with a different message and the same
# diff, which is the duplicate git cherry and git patch-id are for. The commits have fixed dates,
# identities and content, so every hash is the same for everybody. An existing working folder is
# left alone, so pressing the setup button twice cannot rebuild a repository under a solution.
set -eu
: "${PULL_DIR:=/home/learner/lab/email-and-patches/pulls}"
if [ -d "$PULL_DIR" ]; then
  exit 0
fi

mkdir -p "$PULL_DIR"
cd "$PULL_DIR"

git init -q -b main --bare yard.git

git init -q -b main seed
cd "$PULL_DIR/seed"
git config set --local user.name 'Yard Keeper'
git config set --local user.email keeper@yard.example
printf '%s\n' \
  'The yard opens at five.' \
  'The gate is locked at nine.' \
  'The compost goes out on Thursday.' \
  > yard.md
printf 'Deck oven: 40 minutes\nRack oven: 25 minutes\n' > oven.md
git add .
GIT_AUTHOR_DATE='2026-09-18T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-18T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'
printf 'Steam: 12 seconds\n' >> oven.md
GIT_AUTHOR_DATE='2026-09-19T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-19T07:00:00+00:00' \
  git commit -q -a -m 'Note the steam time'
git push -q "$PULL_DIR/yard.git" main
cd "$PULL_DIR"
rm -rf seed

git clone -q --bare "$PULL_DIR/yard.git" fork.git

git clone -q "$PULL_DIR/fork.git" work
cd "$PULL_DIR/work"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example
git remote add yard "$PULL_DIR/yard.git"
git switch -q -c series
printf 'Stall 1: bread\nStall 2: jam\n' > stalls.md
git add stalls.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'Add the stall list'
printf 'Stall 3: cheese\n' >> stalls.md
GIT_AUTHOR_NAME='Night Baker' GIT_AUTHOR_EMAIL='night@yard.example' \
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -a -m 'Add the cheese stall

The cheesemonger asked for a corner near the door.

Signed-off-by: Night Baker <night@yard.example>'
sed -i '1s/five/half past four/' yard.md
GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git commit -q -a -m 'Open the yard earlier'
git config set --local branch.series.description 'Lay out the market stalls

The cheese stall needs a corner, and the opening time moves with it.'

cd "$PULL_DIR"
git clone -q "$PULL_DIR/yard.git" maintainer
cd "$PULL_DIR/maintainer"
git config set --local user.name 'Yard Keeper'
git config set --local user.email keeper@yard.example
printf 'Stall 1: bread\nStall 2: jam\n' > stalls.md
git add stalls.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Write the two stalls down before I forget them'
git push -q origin main
