#!/bin/sh
# evidence-start.sh — releases whose evidence outlives the workspace, and a restore drill
# EVID_DIR is the learner's working folder. It holds work, a repository whose tools release a
# version behind a signed manifest, approve a digest, deploy what the manifest names, pack the
# evidence for a release into one archive that proves itself, audit an archive, prune old ones
# and restore a release from its archive alone; a registry on 127.0.0.1:5000; and 1.0.0 released,
# approved, archived and serving on 127.0.0.1:8087. The signing key is made inside the lab so it
# can be thrown away with it.
set -eu
: "${EVID_DIR:=/home/learner/lab/delivery/archiving}"
REGISTRY=${REGISTRY:-127.0.0.1:5000}

rm -rf "$EVID_DIR"
mkdir -p "$EVID_DIR"
cd "$EVID_DIR"

# ---------------------------------------------------------------- a clean slate
for c in app-kept reg; do
	docker rm -f "$c" > /dev/null 2>&1 || true
done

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
git config set --local user.signingKey "$EVID_DIR/keys/signing.pub"
git config set --local gpg.ssh.allowedSignersFile "$EVID_DIR/keys/allowed_signers"

mkdir -p src tools logs .github/workflows

cat > src/index.html.in <<'HTML'
app @VERSION@ @REVISION@
HTML

cat > src/health.html <<'HTML'
ok
HTML

cat > Dockerfile <<'DOCKER'
FROM nginx:alpine
ARG VERSION=0.0.0
ARG REVISION=unknown
COPY src/index.html.in src/health.html /tmp/
RUN sed -e "s/@VERSION@/$VERSION/" -e "s/@REVISION@/$REVISION/" /tmp/index.html.in \
	> /usr/share/nginx/html/index.html \
	&& cp /tmp/health.html /usr/share/nginx/html/health \
	&& rm /tmp/index.html.in /tmp/health.html
LABEL org.opencontainers.image.version="$VERSION"
LABEL org.opencontainers.image.revision="$REVISION"
DOCKER

cat > .gitignore <<'IGNORE'
state/
dist/
release/
archive/
audit/
evidence/
logs/
*.log
IGNORE

cat > README.md <<'MD'
# app

The registry keeps the bytes. The repository keeps the source. Everything else that proves a
release happened — the run that made it, who approved it, what it was signed as — exists only
because somebody archived it.
MD

# ---------------------------------------------------------------- the tools
cat > tools/build.sh <<'SH'
#!/bin/sh
# build.sh — one image and one tarball from one commit, with both written down
set -e
v=${1:?build.sh needs a version}
rev=${2:-HEAD}
: "${REGISTRY:=127.0.0.1:5000}"
c=$(git rev-parse --verify --quiet "$rev^{commit}") || {
	echo "build: there is no such revision: $rev" >&2
	exit 1
}
mkdir -p dist state
git archive --format=tar.gz --prefix="app-$v/" "$c" > "dist/app-$v.tar.gz"
git archive --format=tar "$c" | docker build -q \
	--build-arg VERSION="$v" --build-arg REVISION="$(git rev-parse --short=12 "$c")" \
	--provenance=false -t "app:$v" - > /dev/null
docker tag "app:$v" "$REGISTRY/app:$v"
d=$(docker push "$REGISTRY/app:$v" | sed -n 's/.*digest: \(sha256:[0-9a-f]*\).*/\1/p')
printf '%s %s %s\n' "$v" "$d" "$c" >> state/releases.txt
printf '%s\n' "$d" > "state/digest-$v.txt"
printf 'built %s from %s as %s\n' "$v" "$(git rev-parse --short=12 "$c")" "$d"
SH

cat > tools/release.sh <<'SH'
#!/bin/sh
# release.sh — a checksum file and a signed manifest naming the tag, the commit and the digest
set -e
v=${1:?release.sh needs a version}
: "${KEYS:=../keys}"
: "${RELEASER:=day@yard.example}"
[ -f "state/digest-$v.txt" ] || {
	echo "release: nothing has been built for $v" >&2
	exit 1
}
c=$(git rev-parse --verify --quiet "refs/tags/v$v^{commit}") || {
	echo "release: there is no tag v$v; a release is cut from a tag, not from a working tree" >&2
	exit 1
}
mkdir -p release
sha256sum "dist/app-$v.tar.gz" > "release/app-$v.sums"
{
	printf 'version %s\n' "$v"
	printf 'tag v%s\n' "$v"
	printf 'commit %s\n' "$c"
	printf 'image %s\n' "$(cat "state/digest-$v.txt")"
	printf 'sums %s\n' "$(sha256sum "release/app-$v.sums" | cut -d' ' -f1)"
	printf 'signer %s\n' "$RELEASER"
} > "release/app-$v.manifest"
ssh-keygen -Y sign -f "$KEYS/signing" -n file "release/app-$v.manifest" > /dev/null 2>&1
printf 'released %s: tag v%s and release/app-%s.manifest, signed by %s\n' "$v" "$v" "$v" "$RELEASER"
SH

cat > tools/approve.sh <<'SH'
#!/bin/sh
# approve.sh — one approval, naming the digest it approves and nothing vaguer
set -e
v=${1:?approve.sh needs a version}
env=${2:?approve.sh needs an environment}
who=${APPROVER:-ash@yard.example}
[ -f "release/app-$v.manifest" ] || {
	echo "approve: $v has not been released; there is nothing to approve" >&2
	exit 1
}
d=$(sed -n 's/^image //p' "release/app-$v.manifest")
c=$(sed -n 's/^commit //p' "release/app-$v.manifest")
mkdir -p approvals
{
	printf 'digest %s\n' "$d"
	printf 'version %s\n' "$v"
	printf 'commit %s\n' "$c"
	printf 'environment %s\n' "$env"
	printf 'approved-by %s\n' "$who"
} > "approvals/$d.$env"
printf 'approved %s for %s by %s\n' "$d" "$env" "$who"
SH

cat > tools/deploy.sh <<'SH'
#!/bin/sh
# deploy.sh — run the digest a signed manifest names, and insist that it answers
set -e
v=${1:?deploy.sh needs a version}
: "${REGISTRY:=127.0.0.1:5000}"
: "${KEYS:=../keys}"
: "${PORT:=8087}"
m="release/app-$v.manifest"
[ -f "$m" ] || {
	echo "deploy: there is no manifest for $v" >&2
	exit 1
}
ssh-keygen -Y verify -f "$KEYS/allowed_signers" -I "$(sed -n 's/^signer //p' "$m")" \
	-n file -s "$m.sig" < "$m" > /dev/null 2>&1 || {
	echo "deploy: the manifest for $v is not signed by anyone this project trusts" >&2
	exit 1
}
d=$(sed -n 's/^image //p' "$m")
mkdir -p state
docker rm -f app-kept > /dev/null 2>&1 || true
docker run -d --name app-kept -p "127.0.0.1:$PORT:80" "$REGISTRY/app@$d" > /dev/null
i=0
while [ "$i" -lt 50 ]; do
	curl -fsS -m 2 "http://127.0.0.1:$PORT/health" > /dev/null 2>&1 && break
	i=$((i + 1))
	sleep 0.2
done
[ "$i" -lt 50 ] || {
	printf '%s %s unhealthy\n' "$v" "$d" >> state/deployed.txt
	echo "deploy: $v never answered on $PORT" >&2
	exit 1
}
printf '%s %s healthy\n' "$v" "$d" >> state/deployed.txt
printf 'deployed %s: %s\n' "$v" "$(curl -s "http://127.0.0.1:$PORT/")"
SH

cat > tools/archive.sh <<'SH'
#!/bin/sh
# archive.sh — everything that proves a release, in one archive that proves itself
set -e
v=${1:?archive.sh needs a version}
m="release/app-$v.manifest"
[ -f "$m" ] || {
	echo "archive: there is no manifest for $v" >&2
	exit 1
}
[ -f "logs/release-$v.log" ] || {
	echo "archive: there is no run log for $v; a release nobody recorded is not evidence" >&2
	exit 1
}
d=$(sed -n 's/^image //p' "$m")
rm -rf "evidence/$v"
mkdir -p "evidence/$v/approvals" archive
cp "$m" "$m.sig" "release/app-$v.sums" "evidence/$v/"
cp "logs/release-$v.log" "evidence/$v/run.log"
n=0
for a in approvals/"$d".*; do
	if [ -f "$a" ]; then
		cp "$a" "evidence/$v/approvals/"
		n=$((n + 1))
	fi
done
[ "$n" -gt 0 ] || {
	echo "archive: nothing has approved $d; an unapproved release is not evidence of a decision" >&2
	exit 1
}
{
	printf 'version %s\n' "$v"
	printf 'image %s\n' "$d"
	printf 'approvals %s\n' "$n"
	printf 'archived-at %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
} > "evidence/$v/index.txt"
(
	cd "evidence/$v"
	find . -type f | sed 's|^\./||' | sort > ../../.files
	: > evidence.sums
	while read -r f; do sha256sum "$f" >> evidence.sums; done < ../../.files
)
files=$(wc -l < .files | tr -d ' ')
rm -f .files
tar -czf "archive/evidence-$v.tar.gz" -C evidence "$v"
rm -rf "evidence/$v"
rmdir evidence 2> /dev/null || true
sha256sum "archive/evidence-$v.tar.gz" > "archive/evidence-$v.tar.gz.sha256"
# the ledger is an index of the archives that exist, one line each, oldest first
if [ -f archive/ledger.txt ]; then
	grep -v "^$v " archive/ledger.txt > archive/ledger.new || true
	mv archive/ledger.new archive/ledger.txt
fi
printf '%s %s %s\n' "$v" "$(cut -d' ' -f1 < "archive/evidence-$v.tar.gz.sha256")" \
	"$(wc -c < "archive/evidence-$v.tar.gz" | tr -d ' ')" >> archive/ledger.txt
printf 'archived %s: %s files in archive/evidence-%s.tar.gz\n' "$v" "$files" "$v"
SH

cat > tools/audit.sh <<'SH'
#!/bin/sh
# audit.sh — read a release out of its archive, and take nothing else on trust
set -e
v=${1:?audit.sh needs a version}
: "${REGISTRY:=127.0.0.1:5000}"
: "${KEYS:=../keys}"
W=$(pwd)
a="archive/evidence-$v.tar.gz"
[ -f "$a" ] || {
	echo "audit: there is no archive for $v" >&2
	exit 1
}

# 1 — the archive is the archive that was written down
sha256sum -c "$a.sha256" || {
	echo "audit: $a is not the archive that was recorded" >&2
	exit 1
}

# 2 — unpack it somewhere that is not the workspace
rm -rf "audit/$v"
mkdir -p audit
tar -xzf "$a" -C audit
cd "audit/$v"

# 3 — every file in it is the file that went in
sha256sum -c evidence.sums > /dev/null || {
	echo "audit: the archive's own checksums do not match what is in it" >&2
	exit 1
}
printf 'ok  %s files match the checksums inside the archive\n' "$(wc -l < evidence.sums | tr -d ' ')"

# 4 — the manifest in the archive is signed by this project
m="app-$v.manifest"
ssh-keygen -Y verify -f "$W/$KEYS/allowed_signers" -I "$(sed -n 's/^signer //p' "$m")" \
	-n file -s "$m.sig" < "$m" > /dev/null 2>&1 || {
	echo "audit: the manifest in the archive is not signed by anyone this project trusts" >&2
	exit 1
}
printf 'ok  the archived manifest is signed by %s\n' "$(sed -n 's/^signer //p' "$m")"

# 5 — an approval in the archive names the digest the manifest names
d=$(sed -n 's/^image //p' "$m")
if ! grep -l "^digest $d$" approvals/* > /dev/null 2>&1; then
	echo "audit: no approval in the archive names $d" >&2
	exit 1
fi
printf 'ok  %s approves %s\n' "$(sed -n 's/^approved-by //p' approvals/* | sort -u | tr '\n' ' ' | sed 's/ $//')" "$v"

# 6 — the run that made it was recorded
grep -q "Job succeeded" run.log || {
	echo "audit: the run log in the archive does not record a successful run" >&2
	exit 1
}
printf 'ok  the run log records a job that succeeded, %s lines of it\n' "$(wc -l < run.log | tr -d ' ')"

cd "$W"

# 7 — the tag the archive names is still signed, and still points where it said
t=$(sed -n 's/^tag //p' "audit/$v/app-$v.manifest")
c=$(sed -n 's/^commit //p' "audit/$v/app-$v.manifest")
git verify-tag "$t" > /dev/null 2>&1 || {
	echo "audit: the source tag $t is missing or not signed" >&2
	exit 1
}
[ "$(git rev-parse --verify --quiet "$t^{commit}")" = "$c" ] || {
	echo "audit: $t no longer points at $c" >&2
	exit 1
}
printf 'ok  %s is signed and still points at %s\n' "$t" "$(git rev-parse --short=12 "$c")"

# 8 — and the registry still has the bytes it is all about
crane manifest --insecure "$REGISTRY/app@$d" > /dev/null 2>&1 || {
	echo "audit: the registry no longer has $d" >&2
	exit 1
}
printf 'ok  the registry still serves %s\n' "$d"

printf 'audit: %s is fully attested\n' "$v"
SH

cat > tools/prune.sh <<'SH'
#!/bin/sh
# prune.sh — keep the newest archives, and never the evidence for what is running
set -e
keep=${1:?prune.sh needs a number of archives to keep}
[ -f archive/ledger.txt ] || {
	echo "prune: nothing has been archived" >&2
	exit 1
}
live=""
if [ -f state/deployed.txt ]; then
	live=$(grep " healthy$" state/deployed.txt | tail -n 1 | cut -d' ' -f1)
fi
total=$(wc -l < archive/ledger.txt | tr -d ' ')
drop=$((total - keep))
kept() { cut -d' ' -f1 < archive/ledger.txt | tr '\n' ' ' | sed 's/ $//'; }
if [ "$drop" -le 0 ]; then
	printf 'prune: nothing to remove, keeping %s\n' "$(kept)"
	exit 0
fi
old=$(head -n "$drop" archive/ledger.txt | cut -d' ' -f1)
for v in $old; do
	if [ "$v" = "$live" ]; then
		echo "prune: $v is what is deployed; its evidence is not expendable" >&2
		exit 1
	fi
done
for v in $old; do
	rm -f "archive/evidence-$v.tar.gz" "archive/evidence-$v.tar.gz.sha256"
	printf 'removed the evidence for %s\n' "$v"
done
sed -i "1,${drop}d" archive/ledger.txt
printf 'prune: kept %s\n' "$(kept)"
SH

cat > tools/restore.sh <<'SH'
#!/bin/sh
# restore.sh — put a release back out of its archive: the evidence first, then the deployment
set -e
v=${1:?restore.sh needs a version}
sh tools/audit.sh "$v" > /dev/null 2>&1 || {
	echo "restore: $v did not audit; nothing was restored" >&2
	exit 1
}
mkdir -p release state
cp "audit/$v/app-$v.manifest" "audit/$v/app-$v.manifest.sig" "audit/$v/app-$v.sums" release/
d=$(sed -n 's/^image //p' "release/app-$v.manifest")
printf '%s\n' "$d" > "state/digest-$v.txt"
printf 'restored the evidence for %s: manifest, signature and checksums\n' "$v"
sh tools/deploy.sh "$v"
printf 'restore: %s is serving again, out of its archive and the registry\n' "$v"
SH

cat > tools/tag-event.sh <<'SH'
#!/bin/sh
# tag-event.sh — the push event a tag would send, written to a file so a run can be replayed
set -e
v=${1:?tag-event.sh needs a version}
c=$(git rev-parse --verify --quiet "refs/tags/v$v^{commit}") || {
	echo "tag-event.sh: there is no tag v$v" >&2
	exit 1
}
mkdir -p events
cat > "events/tag-v$v.json" <<JSON
{
  "ref": "refs/tags/v$v",
  "ref_type": "tag",
  "head_commit": { "id": "$c" },
  "repository": { "full_name": "yard/app" }
}
JSON
printf 'wrote events/tag-v%s.json for %s\n' "$v" "$c"
SH

chmod +x tools/build.sh tools/release.sh tools/approve.sh tools/deploy.sh \
	tools/archive.sh tools/audit.sh tools/prune.sh tools/restore.sh tools/tag-event.sh

cat > .github/workflows/release.yml <<'YML'
name: release
on:
  push:
    tags: ["v*"]
jobs:
  release:
    runs-on: self-hosted
    steps:
      - name: this job releases the tag it was given
        run: |
          echo "the event says $GITHUB_REF ($GITHUB_REF_TYPE)"
          [ "$GITHUB_REF_TYPE" = tag ] || exit 1
      - name: build and release the version the tag names
        run: |
          cd "$REPO"
          v="${GITHUB_REF_NAME#v}"
          sh tools/build.sh "$v" "$GITHUB_REF_NAME"
          sh tools/release.sh "$v"
      - name: and put it behind the front door
        run: |
          cd "$REPO"
          sh tools/deploy.sh "${GITHUB_REF_NAME#v}"
YML

git add -A
GIT_AUTHOR_DATE="2026-10-09T07:00:00+00:00" GIT_COMMITTER_DATE="2026-10-09T07:00:00+00:00" \
	git commit -q -m "feat: a release whose evidence can outlive the workspace"

# ---------------------------------------------------------------- a registry
docker run -d --name reg -p 127.0.0.1:5000:5000 registry:3 > /dev/null
i=0
while [ "$i" -lt 50 ]; do
	curl -fsS http://127.0.0.1:5000/v2/ > /dev/null 2>&1 && break
	i=$((i + 1))
	sleep 0.2
done
[ "$i" -lt 50 ] || {
	echo "evidence-start: the registry on 127.0.0.1:5000 never answered" >&2
	exit 1
}

# ---------------------------------------------------------------- 1.0.0, released and archived
git tag -s v1.0.0 -m "app 1.0.0"
sh tools/tag-event.sh 1.0.0 > /dev/null
act push --eventpath events/tag-v1.0.0.json -P self-hosted=-self-hosted \
	--env REPO="$PWD" > logs/release-1.0.0.log 2>&1
grep -q "Job succeeded" logs/release-1.0.0.log || {
	echo "evidence-start: the release run for 1.0.0 did not succeed" >&2
	tail -n 20 logs/release-1.0.0.log >&2
	exit 1
}
sh tools/approve.sh 1.0.0 prod > /dev/null
sh tools/archive.sh 1.0.0 > /dev/null

# ---------------------------------------------------------------- and 1.1.0, tagged and waiting
sed -i 's/^The registry keeps the bytes/A registry keeps the bytes/' README.md
git add README.md
GIT_AUTHOR_DATE="2026-10-10T09:30:00+00:00" GIT_COMMITTER_DATE="2026-10-10T09:30:00+00:00" \
	git commit -q -m "docs: say it about any registry, not only ours"
git tag -s v1.1.0 -m "app 1.1.0"
sh tools/tag-event.sh 1.1.0 > /dev/null

printf 'evidence-start: 1.0.0 is released, approved, archived and serving on 127.0.0.1:8087; v1.1.0 is tagged and not released yet\n'
