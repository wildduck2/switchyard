# A repository and two credential helpers of the kind you would write yourself.
# SELECT_DIR is the learner's working folder. It holds book, whose origin is an https URL on the
# made-up host yard.example; tools, a directory holding git-credential-vault and
# git-credential-offline, named that way so Git can find them by a bare word once the directory
# is on PATH; vault, an empty directory the first of those two keeps its entries in; and askpass,
# a stand-in for the password prompt. The vault helper is a complete one — it answers get, saves
# on store and deletes on erase — so a lesson can watch a helper do all three without a keychain,
# a desktop session or a network. Every username and password here is invented and works nowhere.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${SELECT_DIR:=/home/learner/lab/configuration-and-credentials/selection}"
if [ -d "$SELECT_DIR" ]; then
  exit 0
fi

mkdir -p "$SELECT_DIR/tools" "$SELECT_DIR/vault"
cd "$SELECT_DIR"

cat > tools/git-credential-vault <<'VAULT'
#!/bin/sh
# A credential helper backed by a directory of files, one per host. Every helper has this shape:
# read the request from standard input, work out which entry it is about, and then answer it,
# save it or delete it depending on the operation in the first argument. A helper for a real
# keychain differs only in what it does with the entry; a helper that knows nothing about the
# request exits 0 without printing, which is how it declines.
set -eu
dir=VAULTDIR
op=${1:-}
host=
user=
pass=
while IFS= read -r line; do
  case "$line" in
    host=*)     host=${line#host=} ;;
    username=*) user=${line#username=} ;;
    password=*) pass=${line#password=} ;;
  esac
done
[ -n "$host" ] || exit 0
entry="$dir/$host"
case "$op" in
  get)
    [ -f "$entry" ] || exit 0
    cat "$entry"
    ;;
  store)
    [ -n "$user" ] && [ -n "$pass" ] || exit 0
    umask 077
    printf 'username=%s\npassword=%s\n' "$user" "$pass" > "$entry"
    ;;
  erase)
    rm -f "$entry"
    ;;
esac
VAULT

cat > tools/git-credential-offline <<'OFFLINE'
#!/bin/sh
# A helper that cannot do its job. It complains on standard error and exits non-zero, which is a
# failure rather than a decline: Git prints the complaint and carries on to the next source.
echo 'git-credential-offline: cannot reach the vault' >&2
exit 3
OFFLINE

cat > askpass <<'ASK'
#!/bin/sh
# Git runs an askpass program once per thing it needs, with the prompt as the only argument, and
# reads the answer from its standard output.
case "$1" in
  Username*) echo night ;;
  Password*) echo labpass2 ;;
  *)         echo labpass2 ;;
esac
ASK

sed -i "s|VAULTDIR|$SELECT_DIR/vault|" tools/git-credential-vault
chmod 755 tools/git-credential-vault tools/git-credential-offline askpass

git init -q -b main book
cd "$SELECT_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example
git remote add origin https://yard.example/team/yard.git

printf 'The yard opens at five.\nThe gate is locked at nine.\n' > yard.md
git add yard.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'
