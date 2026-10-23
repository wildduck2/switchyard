# An organization's repository, its permission manifest, and the hook that enforces the manifest.
# ORG_DIR is the learner's working folder; it holds the clone in work. The organization's side lives
# under /srv/git/<the last part of ORG_DIR>: yard.git is the repository, org.json is the manifest
# (members, teams, per-repository permissions and per-repository rules), and rules/pre-receive is the
# hook that reads the manifest and decides whether a push is allowed.
# ORG_SHAPE decides how much of it is wired up:
#   bare      the manifest and the rules file exist, but no hook is installed and the repository does
#             not accept push options yet
#   guarded   the hook is installed and push options are advertised, so every push is judged
# The commits have fixed dates and identities, so their hashes are the same for everybody. An
# existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${ORG_DIR:=/home/learner/lab/hosted-project-workflows/org}"
: "${ORG_SHAPE:=bare}"
SRV="/srv/git/$(basename "$ORG_DIR")"
if [ -d "$ORG_DIR" ]; then
  exit 0
fi

sudo mkdir -p /srv/git
sudo rm -rf "$SRV"
sudo mkdir -p "$SRV"
sudo chown learner:learner "$SRV"
git init -q --bare -b main "$SRV/yard.git"
mkdir -p "$SRV/rules"

mkdir -p "$ORG_DIR"
cd "$ORG_DIR"
git init -q -b main seed
cd "$ORG_DIR/seed"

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
cd "$ORG_DIR"
rm -rf seed

printf '%s\n' \
  '{' \
  '  "organization": "yard-collective",' \
  '  "members": [' \
  '    { "login": "day-baker", "name": "Day Baker" },' \
  '    { "login": "night-baker", "name": "Night Baker" },' \
  '    { "login": "market-helper", "name": "Market Helper" },' \
  '    { "login": "oven-fitter", "name": "Oven Fitter" }' \
  '  ],' \
  '  "teams": [' \
  '    { "slug": "keepers", "members": ["day-baker"], "permissions": { "yard": "admin" } },' \
  '    { "slug": "bakers", "members": ["day-baker", "night-baker"], "permissions": { "yard": "write" } },' \
  '    { "slug": "market", "members": ["market-helper"], "permissions": { "yard": "read" } }' \
  '  ],' \
  '  "repositories": [' \
  '    {' \
  '      "name": "yard",' \
  '      "protected_branches": ["main"],' \
  '      "tags_require": "admin"' \
  '    }' \
  '  ]' \
  '}' \
  > "$SRV/org.json"

cat > "$SRV/rules/pre-receive" <<'HOOK'
#!/bin/sh
# Decide whether a push is allowed, from the organization's manifest.
#
# The actor is the login the pusher claims with --push-option=actor=<login>. On a hosting service the
# actor is the authenticated account and nobody can claim to be somebody else; on this machine there
# is one account, so the push option stands in for the account.
set -u

MANIFEST=$(git config get org.manifest)
REPO=$(basename "$(pwd)" .git)

rank() {
  case "$1" in
    read) echo 1 ;;
    triage) echo 2 ;;
    write) echo 3 ;;
    maintain) echo 4 ;;
    admin) echo 5 ;;
    *) echo 0 ;;
  esac
}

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

perm=$(jq -r --arg login "$actor" --arg repo "$REPO" '
  ["read", "triage", "write", "maintain", "admin"] as $rank
  | [ .teams[] | select(.members | index($login)) | .permissions[$repo] | select(. != null) ]
  | (map(. as $p | $rank | index($p)) | max) as $i
  | if $i == null then "none" else $rank[$i] end
' "$MANIFEST")

while read -r old new ref; do
  case "$ref" in
    refs/tags/*)
      need=$(jq -r --arg repo "$REPO" '.repositories[] | select(.name == $repo) | .tags_require' "$MANIFEST")
      why="a tag"
      ;;
    refs/heads/*)
      branch=${ref#refs/heads/}
      if jq -e --arg repo "$REPO" --arg branch "$branch" \
        '.repositories[] | select(.name == $repo) | .protected_branches | index($branch)' \
        "$MANIFEST" > /dev/null; then
        need=admin
        why="a protected branch"
      else
        need=write
        why="a branch"
      fi
      ;;
    *)
      need=admin
      why="a ref outside refs/heads and refs/tags"
      ;;
  esac
  if [ "$(rank "$perm")" -lt "$(rank "$need")" ]; then
    echo "$actor has $perm on $REPO, and $ref is $why, which needs $need" >&2
    exit 1
  fi
  echo "$actor has $perm on $REPO, enough for $ref" >&2
done
HOOK
chmod +x "$SRV/rules/pre-receive"

cat > "$SRV/rules/effective.jq" <<'JQ'
# Every member, with the strongest permission any of their teams gives them on the yard repository.
# A member no team lists has no permission at all, which is not the same as read.
["read", "triage", "write", "maintain", "admin"] as $rank
| .teams as $teams
| .members[]
| .login as $login
| [ $teams[] | select(.members | index($login)) | .permissions.yard | select(. != null) ]
| (map(. as $p | $rank | index($p)) | max) as $i
| $login + "  " + (if $i == null then "none" else $rank[$i] end)
JQ

git -C "$SRV/yard.git" config set org.manifest "$SRV/org.json"

if [ "$ORG_SHAPE" = guarded ]; then
  cp "$SRV/rules/pre-receive" "$SRV/yard.git/hooks/pre-receive"
  chmod +x "$SRV/yard.git/hooks/pre-receive"
  git -C "$SRV/yard.git" config set receive.advertisePushOptions true
fi

cd "$ORG_DIR"
git clone -q "$SRV/yard.git" work
cd "$ORG_DIR/work"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example
