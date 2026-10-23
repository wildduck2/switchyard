#!/bin/sh
# version-start.sh — a released project, four commits past its release, with a signing key of its own
# VERSION_DIR is the learner's working folder. It holds work, a repository whose history is written
# in the Conventional Commits style, a v1.0.0 tag, a CHANGELOG with one section in it, and the
# tools a release uses. The signing key is made inside the lab so it can be thrown away with it.
# Every commit has a fixed date, identity and content, so every hash is the same for everybody.
set -eu
: "${VERSION_DIR:=/home/learner/lab/delivery/versioning}"

rm -rf "$VERSION_DIR"
mkdir -p "$VERSION_DIR"
cd "$VERSION_DIR"

# ---------------------------------------------------------------- a key for this lab only
mkdir -p keys
ssh-keygen -q -t ed25519 -C "day@yard.example" -N "" -f keys/signing
printf 'day@yard.example %s\n' "$(cat keys/signing.pub)" > keys/allowed_signers

# ---------------------------------------------------------------- the project
git init -q -b main work
cd work
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example
git config set --local commit.gpgsign false
git config set --local gpg.format ssh
git config set --local user.signingKey "$VERSION_DIR/keys/signing.pub"
git config set --local gpg.ssh.allowedSignersFile "$VERSION_DIR/keys/allowed_signers"

mkdir -p src tools .github/workflows events

n=0
commit() {
	n=$((n + 1))
	git add -A
	GIT_AUTHOR_DATE="2026-09-$(printf '%02d' $((9 + n)))T07:00:00+00:00" \
		GIT_COMMITTER_DATE="2026-09-$(printf '%02d' $((9 + n)))T07:00:00+00:00" \
		git commit -q -m "$1"
}

cat > src/run.sh <<'SH'
#!/bin/sh
# run.sh — the command this project ships
VERSION=${VERSION:-0.0.0}
case ${1:-version} in
version)
	printf 'kv %s\n' "$VERSION"
	;;
count)
	awk 'END { print NR " records" }'
	;;
*)
	echo "run.sh: no such command: $1" >&2
	exit 2
	;;
esac
SH
chmod +x src/run.sh
commit "feat: a run command with version and count"

cat > README.md <<'MD'
# app

A small tool. `app version` says what it is; `app count` counts the lines it is given.
MD
commit "docs: a README"

cat > CHANGELOG.md <<'MD'
# Changelog

## 1.0.0 - 2026-09-11

### Added

- a run command with version and count (first release)
MD
commit "release: 1.0.0"
tail -n +3 CHANGELOG.md > notes-1.0.0.txt
GIT_COMMITTER_DATE="2026-09-12T07:00:00+00:00" git tag -a v1.0.0 -F notes-1.0.0.txt
rm -f notes-1.0.0.txt

# ---------------------------------------------------------------- four commits since the release
cat > src/run.sh <<'SH'
#!/bin/sh
# run.sh — the command this project ships
VERSION=${VERSION:-0.0.0}
case ${1:-version} in
version)
	printf 'kv %s\n' "$VERSION"
	;;
count)
	awk 'END { print NR+0 " records" }'
	;;
*)
	echo "run.sh: no such command: $1" >&2
	exit 2
	;;
esac
SH
commit "fix: count prints zero records for empty input"

printf '\nThe count is of lines, and empty input counts as zero.\n' >> README.md
commit "docs: say what count counts"

cat > src/run.sh <<'SH'
#!/bin/sh
# run.sh — the command this project ships
VERSION=${VERSION:-0.0.0}
case ${1:-version} in
version)
	printf 'kv %s\n' "$VERSION"
	;;
count)
	awk 'END { print NR+0 " records" }'
	;;
json)
	printf '{"version":"%s"}\n' "$VERSION"
	;;
*)
	echo "run.sh: no such command: $1" >&2
	exit 2
	;;
esac
SH
commit "feat: a json command for the version"

cat > .gitignore <<'MD'
events/
release-meta.txt
*.log
MD
commit "chore: ignore what the pipeline writes"

# ---------------------------------------------------------------- the release tools
cat > tools/version.sh <<'SH'
#!/bin/sh
# version.sh — the next version, decided by the commits since the last release
set -e
last=$(git describe --tags --abbrev=0 --match "v[0-9]*" 2> /dev/null) || last=
if [ -z "$last" ]; then
	echo "1.0.0 no release yet"
	exit 0
fi
cur=${last#v}
maj=${cur%%.*}
rest=${cur#*.}
min=${rest%%.*}
pat=${rest##*.}
n=$(git rev-list --count --no-merges "$last..HEAD")
if [ "$n" -eq 0 ]; then
	echo "version: nothing has been committed since $last" >&2
	exit 1
fi
breaks=$(git log --no-merges -E --grep="^BREAKING CHANGE:" --grep="^[a-z]+(\([^)]*\))?!:" --format="%H" "$last..HEAD" | wc -l)
feats=$(git log --no-merges --format="%s" "$last..HEAD" | grep -c -E "^feat(\([^)]*\))?:" || true)
fixes=$(git log --no-merges --format="%s" "$last..HEAD" | grep -c -E "^fix(\([^)]*\))?:" || true)
if [ "$breaks" -gt 0 ]; then
	printf '%s.0.0 %s breaking since %s\n' "$((maj + 1))" "$breaks" "$last"
elif [ "$feats" -gt 0 ]; then
	printf '%s.%s.0 %s added since %s\n' "$maj" "$((min + 1))" "$feats" "$last"
else
	printf '%s.%s.%s %s fixed of %s commits since %s\n' "$maj" "$min" "$((pat + 1))" "$fixes" "$n" "$last"
fi
SH

cat > tools/changelog.sh <<'SH'
#!/bin/sh
# changelog.sh — the section for one version, written from the commits it contains
set -e
v=${1:?changelog.sh needs a version}
last=$(git describe --tags --abbrev=0 --match "v[0-9]*" 2> /dev/null) || last=
range=HEAD
[ -n "$last" ] && range="$last..HEAD"
d=$(git log -1 --date=short --format=%cd HEAD)

group() {
	git log --no-merges --reverse --format="%s (%h)" "$range" | sed -n "s/^$1//p" | sed 's/^/- /'
}

{
	printf '## %s - %s\n' "$v" "$d"
	b=$(group "[a-z]*!: ")
	a=$(group "feat[^:!]*: ")
	f=$(group "fix[^:!]*: ")
	c=$(group "perf[^:!]*: ")
	[ -n "$b" ] && printf '\n### Breaking\n\n%s\n' "$b"
	[ -n "$a" ] && printf '\n### Added\n\n%s\n' "$a"
	[ -n "$f" ] && printf '\n### Fixed\n\n%s\n' "$f"
	[ -n "$c" ] && printf '\n### Changed\n\n%s\n' "$c"
	printf '\n'
} > .git/release-notes.txt

{
	head -n 1 CHANGELOG.md
	printf '\n'
	cat .git/release-notes.txt
	tail -n +3 CHANGELOG.md
} > CHANGELOG.new
mv CHANGELOG.new CHANGELOG.md
cat .git/release-notes.txt
SH

cat > tools/release.sh <<'SH'
#!/bin/sh
# release.sh — the changelog, the commit that carries it, and a signed tag on top
set -e
v=${1:?release.sh needs a version}
case $v in
[0-9]*.[0-9]*.[0-9]*) ;;
*)
	echo "release: $v is not a version of three numbers" >&2
	exit 1
	;;
esac
if git rev-parse --verify --quiet "refs/tags/v$v" > /dev/null; then
	echo "release: v$v is already a tag; a released version is never rebuilt" >&2
	exit 1
fi
git diff --quiet HEAD || {
	echo "release: the tree has uncommitted changes; refusing to release it" >&2
	exit 1
}
sh tools/changelog.sh "$v" > /dev/null
git add CHANGELOG.md
git commit -q -m "release: $v"
git tag -s "v$v" --cleanup=verbatim -F .git/release-notes.txt
printf 'release: v%s on %s\n' "$v" "$(git rev-parse --short=12 HEAD)"
git tag -v "v$v" 2>&1 | sed -n 's/^Good/signature: Good/p'
SH

cat > tools/meta.sh <<'SH'
#!/bin/sh
# meta.sh — what a released version is, in ids that cannot drift
set -e
v=${1:?meta.sh needs a version}
t=$(git rev-parse --verify --quiet "refs/tags/v$v") || {
	echo "meta: there is no tag v$v" >&2
	exit 1
}
git tag -v "v$v" > /dev/null 2>&1 || {
	echo "meta: the signature on v$v does not verify" >&2
	exit 1
}
{
	printf 'version %s\n' "$v"
	printf 'tag %s\n' "$t"
	printf 'object %s\n' "$(git cat-file -t "$t")"
	printf 'commit %s\n' "$(git rev-parse "v$v^{commit}")"
	printf 'tree %s\n' "$(git rev-parse "v$v^{tree}")"
	printf 'describe %s\n' "$(git describe --tags --long "v$v")"
	printf 'notes %s\n' "$(git tag -l --format='%(contents:body)' "v$v" | sha256sum | cut -c1-16)"
	printf 'signer %s\n' "$(git tag -v "v$v" 2>&1 | sed -n 's/.*signature for \([^ ]*\) with.*/\1/p')"
} > release-meta.txt
cat release-meta.txt
SH

cat > tools/event.sh <<'SH'
#!/bin/sh
# event.sh — the push event a tag would arrive in
set -e
v=${1:?event.sh needs a version}
t=$(git rev-parse --verify --quiet "refs/tags/v$v") || {
	echo "event: there is no tag v$v" >&2
	exit 1
}
cat <<JSON
{
  "ref": "refs/tags/v$v",
  "before": "0000000000000000000000000000000000000000",
  "after": "$t",
  "created": true,
  "deleted": false,
  "repository": { "name": "app", "full_name": "yard/app" },
  "pusher": { "name": "day" }
}
JSON
SH

chmod +x tools/version.sh tools/changelog.sh tools/release.sh tools/meta.sh tools/event.sh

cat > .github/workflows/tag.yml <<'YML'
name: tag release
on:
  push:
    tags: ["v*"]
jobs:
  release:
    runs-on: self-hosted
    steps:
      - name: what arrived
        run: |
          cd "$REPO"
          echo "event $GITHUB_EVENT_NAME ref $GITHUB_REF type $GITHUB_REF_TYPE"
          echo "sha $GITHUB_SHA is a $(git cat-file -t "$GITHUB_SHA")"
      - name: the version is the tag, and nothing else
        run: |
          cd "$REPO"
          v="${GITHUB_REF#refs/tags/v}"
          sh tools/meta.sh "$v"
YML

commit "chore: the tools a release uses"
echo "version-start: a released project in $VERSION_DIR/work, four commits past v1.0.0"
