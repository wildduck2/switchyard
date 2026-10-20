# A protected branch, the records a hosting service keeps about it, and the hook that enforces them.
# GATE_DIR is the learner's working folder; it holds the clone in work. The service's side lives
# under /srv/git/<the last part of GATE_DIR>: yard.git is the repository, records.json holds the
# protected branches, the reviews and the check runs, rules/pre-receive is the hook that reads the
# records and decides whether a push is allowed, and rules/record.sh writes a review or a check run
# the way the service would.
# GATE_SHAPE decides how much of it is wired up:
#   bare       the records and the rules exist, but no hook is installed and the repository does not
#              accept push options yet
#   guarded    the hook is installed and push options are advertised, so every push is judged, and
#              nothing has been approved
#   approved   the hook is installed, and the commit main already points at has one approval from
#              day-baker and two passing check runs
# The commits have fixed dates and identities, so their hashes are the same for everybody. An
# existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${GATE_DIR:=/home/learner/lab/hosted-project-workflows/gate}"
: "${GATE_SHAPE:=bare}"
SRV="/srv/git/$(basename "$GATE_DIR")"
if [ -d "$GATE_DIR" ]; then
  exit 0
fi

sudo mkdir -p /srv/git
sudo rm -rf "$SRV"
sudo mkdir -p "$SRV"
sudo chown learner:learner "$SRV"
git init -q --bare -b main "$SRV/yard.git"
mkdir -p "$SRV/rules"

mkdir -p "$GATE_DIR"
cd "$GATE_DIR"
git init -q -b main seed
cd "$GATE_DIR/seed"

day() {
  GIT_AUTHOR_NAME='Day Baker' GIT_AUTHOR_EMAIL=day@yard.example \
    GIT_COMMITTER_NAME='Day Baker' GIT_COMMITTER_EMAIL=day@yard.example \
    GIT_AUTHOR_DATE="$1T07:00:00+00:00" GIT_COMMITTER_DATE="$1T07:00:00+00:00" \
    git commit -q -a -m "$2"
}

printf 'The yard opens at five.\n' > yard.md
git add yard.md
day 2026-09-20 'Start the yard book'

printf 'Deck oven: 40 minutes\n' > oven.md
git add oven.md
day 2026-09-21 'Add the oven list'

printf 'The yard opens at five.\nThe gate is locked at nine.\n' > yard.md
day 2026-09-22 'Note the gate hour'

git push -q "$SRV/yard.git" main
cd "$GATE_DIR"
rm -rf seed

printf '%s\n' \
  '{' \
  '  "repository": "yard",' \
  '  "protected_branches": ["main"],' \
  '  "reviews": [],' \
  '  "checks": []' \
  '}' \
  > "$SRV/records.json"

cat > "$SRV/rules/pre-receive" <<'HOOK'
#!/bin/sh
# Decide whether a push is allowed, from the service's review and check records.
#
# A protected branch only moves forward, cannot be deleted, and only arrives at a commit that
# somebody other than the pusher has approved and that every recorded check run passed for. The
# records name commits by their full hash, so an approval given for one commit says nothing at all
# about any other commit.
#
# The actor is the login the pusher claims with --push-option=actor=<login>. On a hosting service
# the actor is the authenticated account; on this machine there is one account, so the push option
# stands in for it.
set -u

RECORDS=$(git config get gate.records)
ZERO=0000000000000000000000000000000000000000

actor=
i=0
while [ "$i" -lt "${GIT_PUSH_OPTION_COUNT:-0}" ]; do
  eval "opt=\${GIT_PUSH_OPTION_$i}"
  case "$opt" in
    actor=*) actor=${opt#actor=} ;;
  esac
  i=$((i + 1))
done

if [ -z "$actor" ]; then
  echo "no actor was given: push with --push-option=actor=<login>" >&2
  exit 1
fi

while read -r old new ref; do
  branch=${ref#refs/heads/}

  if ! jq -e --arg branch "$branch" '.protected_branches | index($branch)' "$RECORDS" > /dev/null; then
    echo "$ref is not protected, so it is yours to move" >&2
    continue
  fi

  if [ "$new" = "$ZERO" ]; then
    echo "$branch is protected and cannot be deleted" >&2
    exit 1
  fi

  if [ "$old" != "$ZERO" ] && ! git merge-base --is-ancestor "$old" "$new"; then
    echo "$branch is protected and only moves forward, and $(git rev-parse --short "$old") is not an ancestor of $(git rev-parse --short "$new")" >&2
    exit 1
  fi

  short=$(git rev-parse --short "$new")

  approvers=$(jq -r --arg sha "$new" --arg actor "$actor" \
    '[.reviews[] | select(.state == "approved" and .commit_id == $sha and .user != $actor) | .user] | unique | join(" ")' \
    "$RECORDS")
  if [ -z "$approvers" ]; then
    echo "$short has no approval from anybody other than $actor" >&2
    jq -r '.reviews[] | select(.state == "approved") | "  there is an approval by " + .user + " for " + .commit_id[0:7]' "$RECORDS" >&2
    exit 1
  fi

  total=$(jq --arg sha "$new" '[.checks[] | select(.sha == $sha)] | length' "$RECORDS")
  failed=$(jq -r --arg sha "$new" '[.checks[] | select(.sha == $sha and .conclusion != "success") | .name] | join(" ")' "$RECORDS")
  if [ "$total" -eq 0 ]; then
    echo "no check has run for $short" >&2
    exit 1
  fi
  if [ -n "$failed" ]; then
    echo "a check failed for $short: $failed" >&2
    exit 1
  fi

  echo "$short is approved by $approvers, and $total checks passed" >&2
done
HOOK
chmod +x "$SRV/rules/pre-receive"

cat > "$SRV/rules/record.sh" <<'TOOL'
#!/bin/sh
# Write one record into the service's database, the way a hosting service would.
#   record.sh approve <login> <sha>                  an approval, for that exact commit
#   record.sh check <name> <sha> <success|failure>   the result of one check run
# A second result for the same check and the same commit replaces the first, which is what happens
# when a check is run again.
set -eu
RECORDS=$(cd "$(dirname "$0")/.." && pwd)/records.json

case "${1:-}" in
  approve)
    jq --arg user "$2" --arg sha "$3" \
      '.reviews += [{ user: $user, state: "approved", commit_id: $sha }]' \
      "$RECORDS" > "$RECORDS.next"
    ;;
  check)
    jq --arg name "$2" --arg sha "$3" --arg conclusion "$4" \
      '.checks |= (map(select(.name != $name or .sha != $sha)) + [{ name: $name, sha: $sha, conclusion: $conclusion }])' \
      "$RECORDS" > "$RECORDS.next"
    ;;
  *)
    echo "usage: record.sh approve <login> <sha> | record.sh check <name> <sha> <success|failure>" >&2
    exit 2
    ;;
esac
mv "$RECORDS.next" "$RECORDS"
TOOL
chmod +x "$SRV/rules/record.sh"

git -C "$SRV/yard.git" config set gate.records "$SRV/records.json"

if [ "$GATE_SHAPE" != bare ]; then
  cp "$SRV/rules/pre-receive" "$SRV/yard.git/hooks/pre-receive"
  chmod +x "$SRV/yard.git/hooks/pre-receive"
  git -C "$SRV/yard.git" config set receive.advertisePushOptions true
fi

if [ "$GATE_SHAPE" = approved ]; then
  TIP=$(git -C "$SRV/yard.git" rev-parse main)
  "$SRV/rules/record.sh" approve day-baker "$TIP"
  "$SRV/rules/record.sh" check lint "$TIP" success
  "$SRV/rules/record.sh" check tests "$TIP" success
fi

cd "$GATE_DIR"
git clone -q "$SRV/yard.git" work
cd "$GATE_DIR/work"
git config set --local user.name 'Night Baker'
git config set --local user.email night@yard.example
