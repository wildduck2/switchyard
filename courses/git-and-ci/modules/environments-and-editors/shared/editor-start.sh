set -eu
: "${EDITOR_DIR:=/home/learner/lab/environments-and-editors/editors}"
if [ -d "$EDITOR_DIR" ]; then exit 0; fi

mkdir -p "$EDITOR_DIR/bin" "$EDITOR_DIR/my editors"
cd "$EDITOR_DIR"

cat > bin/wait-ed <<'SH'
#!/bin/sh
# An editor that waits: it writes the file it was given, and only then
# returns. Git reads the file after the editor exits, so the message lands.
printf 'a message from the editor\n' > "$1"
SH

cat > bin/fork-ed <<'SH'
#!/bin/sh
# An editor that does not wait: it hands the file to a background job and
# returns at once, the way a windowed editor does without its --wait flag.
( sleep 2; printf 'a late message\n' > "$1" ) &
exit 0
SH

cat > bin/half-ed <<'SH'
#!/bin/sh
# An editor that writes the message and then fails, the way a real editor
# does when it cannot save, or when it is killed with the window still open.
printf 'the message I was typing\n' > "$1"
exit 1
SH

cat > bin/to-reword <<'SH'
#!/bin/sh
# A sequence editor: turn the first pick into a reword and save.
sed -i '1s/^pick/reword/' "$1"
SH

cat > bin/new-message <<'SH'
#!/bin/sh
# A message editor, for the reword the sequence editor asked for.
printf 'the first change, reworded\n' > "$1"
SH

cat > bin/add-break <<'SH'
#!/bin/sh
# A sequence editor: stop before the first commit is replayed.
printf 'break\n' > "$1.new"
cat "$1" >> "$1.new"
mv "$1.new" "$1"
SH

chmod +x bin/wait-ed bin/fork-ed bin/half-ed bin/to-reword bin/new-message bin/add-break
cp bin/wait-ed "my editors/wait ed"
chmod +x "my editors/wait ed"

git init -q -b main work
cd work
git config set user.name "J Lerner"
git config set user.email "jl@example.invalid"

c() {
  GIT_AUTHOR_NAME="J Lerner" GIT_AUTHOR_EMAIL="jl@example.invalid" \
  GIT_COMMITTER_NAME="J Lerner" GIT_COMMITTER_EMAIL="jl@example.invalid" \
  GIT_AUTHOR_DATE="$1" GIT_COMMITTER_DATE="$1" \
  git commit -q -m "$2"
}

printf 'alpha\nbeta\ngamma\n' > core.txt
git add core.txt
c "2026-09-10T09:00:00 +0000" "the first import"

printf 'alpha\nbeta\ngamma\ndelta\n' > core.txt
git add core.txt
c "2026-09-11T10:00:00 +0000" "the first change"

printf 'alpha\nbeta\ngamma\ndelta\nepsilon\n' > core.txt
git add core.txt
c "2026-09-12T11:00:00 +0000" "the second change"
