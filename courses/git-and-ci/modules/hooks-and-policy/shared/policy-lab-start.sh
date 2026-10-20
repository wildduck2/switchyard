# A bare repository to push to, a clone to push from, and the policy scripts the lesson installs at
# both ends.
# PLAB_DIR is the learner's working folder. It holds server.git, a bare repository holding the one
# starting commit; book, a clone of it; and policy, the scripts.
# Nothing here goes near a network: both repositories are directories on the same machine.
# The commit has a fixed date, identity and content, so every hash is the same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${PLAB_DIR:=/home/learner/lab/hooks-and-policy/policylab}"
if [ -d "$PLAB_DIR" ]; then
  exit 0
fi

mkdir -p "$PLAB_DIR/policy"
cd "$PLAB_DIR"

cat > policy/receive-policy <<'HOOK'
#!/bin/sh
# One pre-receive hook holding the whole policy. It is handed every reference the push wants to
# change, as the old name, the new name and the reference, one line each, and it answers once for
# the whole push: a non-zero exit refuses all of it.
zero=0000000000000000000000000000000000000000
status=0

while read -r old new ref; do
  # Branches only. Tags and anything else are somebody else's problem.
  case "$ref" in
    refs/heads/*) ;;
    *) continue ;;
  esac

  # Rule one: branches here are not deleted by pushing.
  if [ "$new" = "$zero" ]; then
    echo "policy: $ref would be deleted; branches are removed by hand on the server" >&2
    status=1
    continue
  fi

  if [ "$old" = "$zero" ]; then
    # A new branch. Everything on it that is not already somewhere else is new.
    range="$new --not --all"
  else
    # Rule two: an existing branch only moves forward.
    if ! git merge-base --is-ancestor "$old" "$new"; then
      echo "policy: $ref would not move forward" >&2
      echo "policy: $(git rev-parse --short "$old") is not an ancestor of $(git rev-parse --short "$new")" >&2
      status=1
      continue
    fi
    range="$old..$new"
  fi

  # Rules three and four are about each new commit, so list them.
  for commit in $(git rev-list $range); do
    short=$(git rev-parse --short "$commit")
    subject=$(git log -1 --format=%s "$commit")

    # Rule three: the subject reads "area: what changed", in lower case, and is not long.
    case "$subject" in
      [a-z]*": "[a-z]*) ;;
      *)
        echo "policy: $short has the subject: $subject" >&2
        echo "policy: subjects must read 'area: what changed', starting in lower case" >&2
        status=1
        ;;
    esac
    if [ "${#subject}" -gt 50 ]; then
      echo "policy: $short has a subject of ${#subject} characters; the limit is 50" >&2
      status=1
    fi

    # Rule four: nothing under release/ changes on the way in.
    if git diff-tree -r --no-commit-id --name-only "$commit" | grep -q '^release/'; then
      echo "policy: $short changes something under release/" >&2
      echo "policy: that folder is the release manager's, and is edited on the server" >&2
      status=1
    fi
  done
done

if [ "$status" -ne 0 ]; then
  echo "policy: nothing was written" >&2
fi
exit $status
HOOK

cat > policy/subject-rule <<'HOOK'
#!/bin/sh
# The same subject rule, on the client, as a commit-msg hook. $1 is the file holding the message.
subject=$(sed -n '1p' "$1")
case "$subject" in
  [a-z]*": "[a-z]*) ;;
  *)
    echo "subject-rule: subjects must read 'area: what changed', starting in lower case" >&2
    exit 1
    ;;
esac
if [ "${#subject}" -gt 50 ]; then
  echo "subject-rule: that subject is ${#subject} characters; the limit is 50" >&2
  exit 1
fi
exit 0
HOOK

cat > policy/keep-release <<'HOOK'
#!/bin/sh
# The path rule, on the client, as a pre-commit hook.
if git diff --cached --name-only | grep -q '^release/'; then
  echo "keep-release: release/ is the release manager's folder" >&2
  exit 1
fi
exit 0
HOOK

chmod 755 policy/receive-policy policy/subject-rule policy/keep-release

git init -q --bare -b main server.git

git init -q -b main seed
cd "$PLAB_DIR/seed"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example
printf '%s\n' \
  'The yard opens at five.' \
  'The gate is locked at nine.' \
  > yard.md
mkdir release
printf '%s\n' 'Autumn opening: the sixth of October.' > release/notes.md
git add .
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'yard: start the book'
git push -q ../server.git main

cd "$PLAB_DIR"
rm -rf seed
git clone -q server.git book
cd "$PLAB_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example
# A relative remote, so the lesson's output does not depend on where the folder sits.
git remote set-url origin ../server.git
