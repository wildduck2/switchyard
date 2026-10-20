# A repository, four patches in a folder, and the hook scripts that watch patches arrive and leave.
# MHOOKS_DIR is the learner's working folder. It holds book, a repository with one commit; patches,
# four files made with `git format-patch` from a branch that was then deleted, so the only way the
# work can get in is by mail; and policy, the scripts the lesson installs one at a time.
# The third patch has a subject that names no part of the yard, which is what the refusing hooks
# are there to catch. The fourth touches a different file, so it can be applied after them.
# The commits have fixed dates, identities and content, so every hash and every patch file is the
# same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${MHOOKS_DIR:=/home/learner/lab/hooks-and-policy/mail}"
if [ -d "$MHOOKS_DIR" ]; then
  exit 0
fi

mkdir -p "$MHOOKS_DIR/policy"
cd "$MHOOKS_DIR"

cat > policy/trace-applypatch-msg <<'HOOK'
#!/bin/sh
# Runs first, with the message of the patch about to be applied. A non-zero exit stops the am.
echo "applypatch-msg: file $1"
echo "applypatch-msg: subject $(head -1 "$1")"
exit 0
HOOK

cat > policy/trace-pre-applypatch <<'HOOK'
#!/bin/sh
# Runs with no arguments, after the patch is in the index and before the commit is made.
echo "pre-applypatch: no arguments; the change is staged and the commit is next"
exit 0
HOOK

cat > policy/trace-post-applypatch <<'HOOK'
#!/bin/sh
# Runs with no arguments, after the commit exists. Nothing it does can undo it.
echo "post-applypatch: HEAD is now $(git rev-parse --short HEAD)"
exit 0
HOOK

cat > policy/trace-pre-commit <<'HOOK'
#!/bin/sh
# Here only to prove it is never called while patches are being applied.
echo "pre-commit: an ordinary commit is on its way"
exit 0
HOOK

cat > policy/trace-commit-msg <<'HOOK'
#!/bin/sh
# Here only to prove it is never called while patches are being applied.
echo "commit-msg: an ordinary commit message is being checked"
exit 0
HOOK

cat > policy/add-arrival-trailer <<'HOOK'
#!/bin/sh
# An applypatch-msg that edits the message it was handed, instead of judging it.
git interpret-trailers --in-place --if-exists doNothing --trailer "Arrived-by: mail" "$1"
exit 0
HOOK

cat > policy/subject-rule <<'HOOK'
#!/bin/sh
# An applypatch-msg that refuses a subject naming no part of the yard.
if head -1 "$1" | grep -qE '^(yard|oven|gate): .'; then
  exit 0
fi
echo "subject-rule: the subject must begin with yard:, oven: or gate:" >&2
exit 1
HOOK

cat > policy/no-stalls <<'HOOK'
#!/bin/sh
# A pre-applypatch that refuses a staged change to one particular file.
if git diff --cached --name-only | grep -qx 'stalls.md'; then
  echo "no-stalls: stalls.md is edited in person, not by mail" >&2
  exit 1
fi
exit 0
HOOK

cat > policy/angry-post-applypatch <<'HOOK'
#!/bin/sh
# Fails on purpose, to show what a failing post-applypatch costs the commit.
echo "angry-post-applypatch: I object, for the record" >&2
exit 7
HOOK

cat > policy/trace-sendemail-validate <<'HOOK'
#!/bin/sh
# Runs once per patch before anything is sent, with the patch file and a header file.
echo "sendemail-validate: patch $GIT_SENDEMAIL_FILE_COUNTER of $GIT_SENDEMAIL_FILE_TOTAL"
echo "sendemail-validate: subject $(sed -n 's/^Subject: //p' "$1" | head -1)"
exit 0
HOOK

cat > policy/show-header <<'HOOK'
#!/bin/sh
# A sendemail-validate that prints the second argument, the headers Git would send.
echo "show-header: the envelope for patch $GIT_SENDEMAIL_FILE_COUNTER would be"
sed 's/^/    | /' "$2"
exit 0
HOOK

cat > policy/subject-rule-validate <<'HOOK'
#!/bin/sh
# A sendemail-validate with the same rule as subject-rule, applied on the way out.
if sed -n 's/^Subject: //p' "$1" | head -1 | grep -qE '^(\[PATCH[^]]*\] )?(yard|oven|gate): .'; then
  exit 0
fi
echo "subject-rule-validate: patch $GIT_SENDEMAIL_FILE_COUNTER names no part of the yard" >&2
exit 1
HOOK

chmod 755 policy/trace-applypatch-msg policy/trace-pre-applypatch policy/trace-post-applypatch \
  policy/trace-pre-commit policy/trace-commit-msg policy/add-arrival-trailer policy/subject-rule \
  policy/no-stalls policy/angry-post-applypatch policy/trace-sendemail-validate \
  policy/show-header policy/subject-rule-validate

git init -q -b main book
cd "$MHOOKS_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

printf '%s\n' \
  'The yard opens at five.' \
  'The gate is locked at nine.' \
  > yard.md
git add .
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'yard: start the book'

# the four patches are made from a branch that is deleted again, so the only way this work can
# reach main is through the mailbox
git switch -q -c series
printf 'Stall 1: bread\n' > stalls.md
git add stalls.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'yard: add the stall list'

printf 'Stall 2: jam\n' >> stalls.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -a -m 'yard: add the jam stall'

printf 'Stall 3: cheese\n' >> stalls.md
GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git commit -q -a -m 'add the cheese stall'

printf 'Deck oven: 40 minutes\n' > oven.md
git add oven.md
GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' \
  git commit -q -m 'oven: note the deck oven'

git format-patch -q -o "$MHOOKS_DIR/patches" main..series
git switch -q main
git branch -q -D series
