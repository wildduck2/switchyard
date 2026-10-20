# A repository and six ready-made hook scripts, for watching the commit hooks fire.
# CHOOKS_DIR is the learner's working folder. It holds book, a repository with one commit, and
# policy, the scripts the lesson installs one at a time: four that only report what they were
# given, one that adds a trailer to every message, and one that refuses a subject line that does
# not name the part of the yard it touches. All six are executable already; the executable bit was
# the previous lesson's business.
# The commit has a fixed date, identity and content, so every hash is the same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${CHOOKS_DIR:=/home/learner/lab/hooks-and-policy/messages}"
if [ -d "$CHOOKS_DIR" ]; then
  exit 0
fi

mkdir -p "$CHOOKS_DIR/policy"
cd "$CHOOKS_DIR"

cat > policy/trace-pre-commit <<'HOOK'
#!/bin/sh
# Runs before the message is prepared, with no arguments at all.
echo "pre-commit: no arguments; nothing has been written yet"
exit 0
HOOK

cat > policy/trace-prepare-commit-msg <<'HOOK'
#!/bin/sh
# Runs with the message file, where it came from, and sometimes an object name.
echo "prepare-commit-msg: file is $1, source is ${2:-none}, object is ${3:-none}"
echo "prepare-commit-msg: the message so far is"
head -4 "$1" | while IFS= read -r line || [ -n "$line" ]; do printf '    | %s\n' "$line"; done
exit 0
HOOK

cat > policy/trace-commit-msg <<'HOOK'
#!/bin/sh
# Runs with the finished message, as the last chance to change or refuse it.
echo "commit-msg: file is $1, and its first line is"
head -1 "$1" | while IFS= read -r line || [ -n "$line" ]; do printf '    | %s\n' "$line"; done
exit 0
HOOK

cat > policy/trace-post-commit <<'HOOK'
#!/bin/sh
# Runs after the commit exists. Nothing it does can undo it.
echo "post-commit: HEAD is now $(git rev-parse --short HEAD)"
exit 0
HOOK

cat > policy/angry-post-commit <<'HOOK'
#!/bin/sh
# Fails on purpose, to show what a failing post-commit costs the commit.
echo "angry-post-commit: I object, for the record" >&2
exit 3
HOOK

cat > policy/add-trailer <<'HOOK'
#!/bin/sh
# Adds one trailer to every message, leaving an existing one alone.
git interpret-trailers --in-place --if-exists doNothing --trailer "Yard: night shift" "$1"
exit 0
HOOK

cat > policy/subject-rule <<'HOOK'
#!/bin/sh
# Refuses a subject that does not name the part of the yard it touches.
if head -1 "$1" | grep -qE '^(yard|oven|gate): .'; then
  exit 0
fi
echo "subject-rule: the subject must begin with yard:, oven: or gate:" >&2
exit 1
HOOK

chmod 755 policy/trace-pre-commit policy/trace-prepare-commit-msg policy/trace-commit-msg \
  policy/trace-post-commit policy/angry-post-commit policy/add-trailer policy/subject-rule

git init -q -b main book
cd "$CHOOKS_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

printf '%s\n' \
  'The yard opens at five.' \
  'The gate is locked at nine.' \
  > yard.md

git add .
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'yard: start the book'
