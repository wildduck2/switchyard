# A branchy repository and seven ready-made hook scripts, for watching the hooks that fire when
# Git moves the working tree or rewrites a commit.
# RHOOKS_DIR is the learner's working folder. It holds book, a repository whose main branch has one
# commit and whose five side branches all grow from it, and policy, the scripts the lesson installs:
# six that only report what they were handed, and one pre-rebase that always says no. All seven are
# executable already; the executable bit was an earlier lesson's business.
# The commits have fixed dates, identities and content, so every hash is the same for everybody.
# The merges and rebases the lesson makes are new commits with the learner's own clock in them, so
# their hashes differ from the ones printed in the lesson, which is what the output below is for.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${RHOOKS_DIR:=/home/learner/lab/hooks-and-policy/rewrites}"
if [ -d "$RHOOKS_DIR" ]; then
  exit 0
fi

mkdir -p "$RHOOKS_DIR/policy"
cd "$RHOOKS_DIR"

cat > policy/trace-post-checkout <<'HOOK'
#!/bin/sh
# Runs whenever Git has finished putting files in the working tree.
# $1 is where HEAD was, $2 is where it is now, $3 is 1 for a whole branch and 0 for single files.
printf 'post-checkout: from %s to %s, branch flag %s\n' "$1" "$2" "$3"
exit 0
HOOK

cat > policy/trace-pre-merge-commit <<'HOOK'
#!/bin/sh
# Runs on a merge that is about to make a commit, with no arguments at all.
echo "pre-merge-commit: no arguments; the tree is merged and the commit is next"
exit 0
HOOK

cat > policy/trace-post-merge <<'HOOK'
#!/bin/sh
# Runs after a merge that succeeded. $1 is 1 for a squash merge and 0 for every other kind.
printf 'post-merge: squash flag %s\n' "$1"
exit 0
HOOK

cat > policy/trace-pre-rebase <<'HOOK'
#!/bin/sh
# Runs before a rebase starts. $1 is the upstream, $2 the branch being moved, which is empty
# when that branch is the one you are standing on.
printf 'pre-rebase: upstream %s, branch %s\n' "$1" "${2:-the current one}"
exit 0
HOOK

cat > policy/strict-pre-rebase <<'HOOK'
#!/bin/sh
# Always says no, so the refusal is easy to see. A real one would read $1 and $2 and decide.
printf 'pre-rebase: upstream %s, branch %s\n' "$1" "${2:-the current one}"
echo "pre-rebase: that branch is already published; rebase it somewhere else" >&2
exit 1
HOOK

cat > policy/trace-post-rewrite <<'HOOK'
#!/bin/sh
# Runs after commits have been replaced. $1 is the command that did it, and every commit it
# replaced arrives on standard input as an old name and a new one.
printf 'post-rewrite: command %s\n' "$1"
while IFS= read -r line; do
  printf 'post-rewrite:   %s\n' "$line"
done
exit 0
HOOK

cat > policy/trace-pre-commit <<'HOOK'
#!/bin/sh
# Runs before an ordinary commit, so it can be told apart from pre-merge-commit.
echo "pre-commit: an ordinary commit is on its way"
exit 0
HOOK

cat > policy/pick-to-reword <<'HOOK'
#!/bin/sh
# Not a hook: a stand-in for the editor `git rebase -i` opens, so the lesson needs no typing.
# It turns the second line of the instruction sheet from pick into reword.
sed -i '2s/^pick/reword/' "$1"
HOOK

cat > policy/new-subject <<'HOOK'
#!/bin/sh
# Not a hook either: a stand-in for the editor the reword opens, which writes the new subject.
sed -i '1s/.*/yard: count the trays in the rack/' "$1"
HOOK

chmod 755 policy/trace-post-checkout policy/trace-pre-merge-commit policy/trace-post-merge \
  policy/trace-pre-rebase policy/strict-pre-rebase policy/trace-post-rewrite \
  policy/trace-pre-commit policy/pick-to-reword policy/new-subject

git init -q -b main book
cd "$RHOOKS_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

printf '%s\n' \
  'The yard opens at five.' \
  'The gate is locked at nine.' \
  'The compost goes out on Thursday.' \
  > yard.md
git add .
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'yard: start the book'

# seven branches, every one of them growing straight out of that single commit
git switch -q -c side
printf 'Stall 1: bread\nStall 2: jam\n' > stalls.md
git add stalls.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'yard: list the stalls'

git switch -q -c other main
sed -i '1s/five/half past four/' yard.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -a -m 'yard: open the gate earlier'

git switch -q -c rota main
printf 'Monday: Day Baker\nTuesday: Night Baker\n' > rota.md
git add rota.md
GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git commit -q -m 'yard: draft the night rota'

# clash changes the same line of yard.md as other, so merging both makes a conflict
git switch -q -c clash main
sed -i '1s/five/six/' yard.md
GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' \
  git commit -q -a -m 'yard: open the gate later'

git switch -q -c gates main
printf 'The side gate is bolted from inside.\n' > gates.md
git add gates.md
GIT_AUTHOR_DATE='2026-09-27T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-27T07:00:00+00:00' \
  git commit -q -m 'yard: bolt the side gate'

git switch -q -c bins main
printf 'The bins stand by the back wall.\n' > bins.md
git add bins.md
GIT_AUTHOR_DATE='2026-09-28T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-28T07:00:00+00:00' \
  git commit -q -m 'yard: move the bins'

git switch -q -c topic main
printf 'Flour: 50 kg a week\n' > flour.md
git add flour.md
GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' \
  git commit -q -m 'yard: weigh the flour'

printf 'Trays: 24 in the rack\n' > trays.md
git add trays.md
GIT_AUTHOR_DATE='2026-09-26T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-26T07:00:00+00:00' \
  git commit -q -m 'yard: count the trays'

git switch -q main
