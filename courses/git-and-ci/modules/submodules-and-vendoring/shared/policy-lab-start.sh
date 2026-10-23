# A superproject whose dependencies are reachable only through an offline mirror, with one mirror
# left behind the pin on purpose.
# POLL_DIR is the learner's working folder. It holds mirror, three bare repositories standing in for
# a company mirror of the dependency servers; updates, a bundle holding the commits the mirror is
# missing; policy, a script that compares the pins in a superproject against the mirror; yard.git,
# the superproject's bare repository; and book, a plain clone of it with no submodule initialised.
# The submodule URLs recorded in .gitmodules point at file:///srv/yard, a dependency server
# that is not mounted here, so nothing can be fetched until the mirror is put in its place.
# benchkit's mirror deliberately stops one commit short of the pin the superproject records.
# Nothing here goes near a network: every repository is a directory on the same machine.
# Commits have fixed dates, identities and content, so every hash is the same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${POLL_DIR:=/home/learner/lab/submodules-and-vendoring/policy-lab}"
if [ -d "$POLL_DIR" ]; then
  exit 0
fi

D=$POLL_DIR
mkdir -p "$D/mirror" "$D/updates" "$D/policy" "$D/build"

GIT_AUTHOR_NAME='Day Baker'
GIT_COMMITTER_NAME='Day Baker'
GIT_AUTHOR_EMAIL=day@yard.example
GIT_COMMITTER_EMAIL=day@yard.example
export GIT_AUTHOR_NAME GIT_COMMITTER_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_EMAIL
n=0
commit() {
  n=$((n + 1))
  git add -A
  GIT_AUTHOR_DATE="2026-09-$(printf '%02d' $((9 + n)))T07:00:00+00:00" \
    GIT_COMMITTER_DATE="2026-09-$(printf '%02d' $((9 + n)))T07:00:00+00:00" \
    git commit -q -m "$1"
}

cat > "$D/policy/check-mirror.sh" <<'SCRIPT'
#!/bin/sh
# Reads every gitlink recorded in HEAD and asks the mirror whether it holds that commit.
# Usage, from inside a superproject: sh ../policy/check-mirror.sh <mirror directory>
mirror=$1
git ls-tree -r HEAD | while read -r mode type sha path; do
  [ "$type" = commit ] || continue
  repo="$mirror/$(basename "$path").git"
  if git -C "$repo" cat-file -e "$sha^{commit}" 2>/dev/null; then
    echo "ok      $path $sha"
  else
    echo "MISSING $path $sha"
  fi
done
SCRIPT
chmod 644 "$D/policy/check-mirror.sh"

git init -q -b main "$D/build/tinylib"
cd "$D/build/tinylib"
printf '%s\n' 'Weights and measures for the yard.' > tinylib.md
git add .
commit 'tinylib: start the measures'
git clone -q --bare . "$D/mirror/tinylib.git"

git init -q -b main "$D/build/benchkit"
cd "$D/build/benchkit"
printf '%s\n' 'The bench runs at dawn.' > benchkit.md
git add .
commit 'benchkit: start the bench'
git -c protocol.file.allow=always submodule add -q "$D/mirror/tinylib.git" vendor/tinylib
git config set --file .gitmodules submodule.vendor/tinylib.url file:///srv/yard/tinylib.git
git add .gitmodules vendor/tinylib
commit 'benchkit: measure with tinylib'
git clone -q --bare . "$D/mirror/benchkit.git"
printf '%s\n' 'The second bench runs at noon.' >> benchkit.md
commit 'benchkit: add the noon bench'
git bundle create "$D/updates/benchkit.bundle" main 2>/dev/null >/dev/null

git init -q -b main "$D/build/yardlib"
cd "$D/build/yardlib"
printf '%s\n' 'Opening times for the yard.' > yardlib.md
git add .
commit 'yardlib: start the times'
printf '%s\n' 'The gate is locked at nine.' >> yardlib.md
commit 'yardlib: note the gate'
git clone -q --bare . "$D/mirror/yardlib.git"

git init -q -b main "$D/build/yard"
cd "$D/build/yard"
printf '%s\n' 'The yard book.' > README.md
git add .
commit 'book: start the yard book'
git -c protocol.file.allow=always submodule add -q "$D/mirror/yardlib.git" deps/yardlib
git -c protocol.file.allow=always submodule add -q "$D/build/benchkit" deps/benchkit
git config set --file .gitmodules submodule.deps/yardlib.url file:///srv/yard/yardlib.git
git config set --file .gitmodules submodule.deps/benchkit.url file:///srv/yard/benchkit.git
git add .gitmodules deps
commit 'book: depend on yardlib and benchkit'
git clone -q --bare . "$D/yard.git"

cd "$D"
git clone -q yard.git book
cd "$D/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

cd "$D"
rm -rf "$D/build"
