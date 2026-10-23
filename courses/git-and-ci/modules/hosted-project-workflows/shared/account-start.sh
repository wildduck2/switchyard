# The three identities a hosted account keeps apart, as files on one machine: a manifest standing in
# for the account page (its name, its addresses and which of them are verified, its two-factor
# settings, the key fingerprints it trusts and the tokens it has issued), two key pairs, a file of
# recovery codes, and a repository whose commits were made under more than one address.
# ACCT_DIR is the learner's working folder. Nothing in it talks to a hosted service: account.json is
# the account page, and every check is a local one.
# ACCT_SHAPE decides what is in it:
#   plain  the manifest lists key-a, the codes file is owner-only, and work has three commits, one
#          of them authored with an address the account lists but has not verified
#   keys   the manifest lists the other key pair, so which key it is has to be worked out
#   mixed  work has five commits from three addresses, two of which the account does not know
#   loose  the private keys and the codes file are readable by everybody
# The commits have fixed dates and identities, so their hashes are the same for everybody. The key
# pairs are generated, so every fingerprint in this folder is yours alone. An existing working
# folder is left alone, so pressing the setup button twice cannot rebuild an account under a
# solution.
set -eu
: "${ACCT_DIR:=/home/learner/lab/hosted-project-workflows/account}"
: "${ACCT_SHAPE:=plain}"
if [ -d "$ACCT_DIR" ]; then
  exit 0
fi

mkdir -p "$ACCT_DIR"
cd "$ACCT_DIR"

ssh-keygen -q -t ed25519 -N '' -C 'yard-keeper on the counter machine' -f key-a
ssh-keygen -q -t ed25519 -N '' -C 'yard-keeper on the office machine' -f key-b

LISTED=key-a
if [ "$ACCT_SHAPE" = keys ]; then
  LISTED=key-b
fi
FPR=$(ssh-keygen -lf "$LISTED.pub" | cut -d' ' -f2)

n=1
while [ "$n" -le 10 ]; do
  printf 'labcode-%02d\n' "$n"
  n=$((n + 1))
done > recovery-codes.txt
chmod 600 recovery-codes.txt

printf '%s\n' \
  '{' \
  '  "account": "yard-keeper",' \
  '  "emails": [' \
  '    { "address": "keeper@yard.example", "verified": true, "primary": true },' \
  '    { "address": "yard-keeper@users.noreply.yard.example", "verified": true, "primary": false },' \
  '    { "address": "keeper@laptop.local", "verified": false, "primary": false }' \
  '  ],' \
  '  "two_factor": {' \
  '    "method": "authenticator app",' \
  '    "recovery_codes": 10,' \
  '    "recovery_codes_file": "recovery-codes.txt"' \
  '  },' \
  '  "ssh_keys": [' \
  "    { \"title\": \"the machine on the counter\", \"fingerprint\": \"$FPR\" }" \
  '  ],' \
  '  "tokens": [' \
  '    { "name": "yard-ci", "scopes": ["read:contents"], "expires": "2026-12-31" }' \
  '  ]' \
  '}' \
  > account.json

git init -q -b main work
cd "$ACCT_DIR/work"
git config set --local user.name 'Yard Keeper'
git config set --local user.email keeper@yard.example

commit_as() {
  GIT_AUTHOR_NAME='Yard Keeper' GIT_AUTHOR_EMAIL="$1" \
    GIT_COMMITTER_NAME='Yard Keeper' GIT_COMMITTER_EMAIL="$1" \
    GIT_AUTHOR_DATE="$2T07:00:00+00:00" GIT_COMMITTER_DATE="$2T07:00:00+00:00" \
    git commit -q -a -m "$3"
}

printf 'The yard opens at five.\n' > yard.md
git add yard.md
commit_as keeper@yard.example 2026-09-20 'Start the yard book'

printf 'Deck oven: 40 minutes\n' > oven.md
git add oven.md
if [ "$ACCT_SHAPE" = mixed ]; then
  commit_as keeper@old-laptop.local 2026-09-21 'Add the oven list'
else
  commit_as keeper@laptop.local 2026-09-21 'Add the oven list'
fi

printf 'The yard opens at five.\nThe gate is locked at nine.\n' > yard.md
if [ "$ACCT_SHAPE" = mixed ]; then
  commit_as keeper@old-laptop.local 2026-09-22 'Note the gate hour'
else
  commit_as keeper@yard.example 2026-09-22 'Note the gate hour'
fi

if [ "$ACCT_SHAPE" = mixed ]; then
  printf 'Monday: rye\n' > specials.md
  git add specials.md
  commit_as keeper@keeper-pc.local 2026-09-23 'Start the specials board'

  printf 'The yard opens at five.\nThe gate is locked at nine.\nCompost goes out on Thursday.\n' > yard.md
  commit_as keeper@yard.example 2026-09-24 'Add the compost day'
fi

cd "$ACCT_DIR"
if [ "$ACCT_SHAPE" = loose ]; then
  chmod 644 key-a key-b recovery-codes.txt
fi
