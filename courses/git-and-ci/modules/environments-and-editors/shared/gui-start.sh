# A repository with a side branch, a merge, a tag and a dirty working tree, so
# that the terminal substitutes for a graphical history browser and a graphical
# staging pane have something to show.
# GUI_DIR is the working folder; gallery is the repository.
set -eu
: "${GUI_DIR:=/home/learner/lab/environments-and-editors/gui}"
if [ -d "$GUI_DIR" ]; then
  exit 0
fi
mkdir -p "$GUI_DIR"
cd "$GUI_DIR"

git init -q -b main gallery
cd gallery
git config set user.name "J Lerner"
git config set user.email jl@example.invalid

c() {
  GIT_AUTHOR_NAME="J Lerner" GIT_AUTHOR_EMAIL=jl@example.invalid GIT_AUTHOR_DATE="$1" \
  GIT_COMMITTER_NAME="J Lerner" GIT_COMMITTER_EMAIL=jl@example.invalid GIT_COMMITTER_DATE="$1" \
    git commit -q -m "$2"
}

cat > catalog.txt <<'EOF'
hall one
  a study in rust
  the long window
hall two
  low tide
  the ferry
hall three
  nightjar
  the orchard
notes
  lighting checked
  frames ordered
EOF
git add catalog.txt
c "2026-08-01T09:00:00Z" "the first catalogue"

printf 'The gallery opens at ten.\n' > notes.md
git add notes.md
c "2026-08-02T10:00:00Z" "a note about opening"

git switch -q -c side
printf 'oak, two metres, ordered\n' > frame.txt
git add frame.txt
c "2026-08-03T11:00:00Z" "a frame for the big one"

git switch -q main
sed -i 's/^  low tide$/  low tide, reframed/' catalog.txt
git add catalog.txt
c "2026-08-04T12:00:00Z" "a third pass over hall two"

GIT_AUTHOR_NAME="J Lerner" GIT_AUTHOR_EMAIL=jl@example.invalid GIT_AUTHOR_DATE="2026-08-05T13:00:00Z" \
GIT_COMMITTER_NAME="J Lerner" GIT_COMMITTER_EMAIL=jl@example.invalid GIT_COMMITTER_DATE="2026-08-05T13:00:00Z" \
  git merge -q --no-ff -m "hang the framed one" side

GIT_COMMITTER_NAME="J Lerner" GIT_COMMITTER_EMAIL=jl@example.invalid GIT_COMMITTER_DATE="2026-08-05T13:30:00Z" \
  git tag -a v1 -m "the opening"

sed -i 's/^  a study in rust$/  a study in rust, sold/' catalog.txt
sed -i 's/^  lighting checked$/  lighting checked twice/' catalog.txt
printf 'ask about the ferry print\n' > scratch.txt
