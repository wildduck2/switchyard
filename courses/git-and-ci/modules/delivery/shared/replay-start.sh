#!/bin/sh
# replay-start.sh — a publisher that runs twice and changes nothing, and a rollback that rebuilds nothing
# REPLAY_DIR is the learner's working folder. It holds work, a repository whose tools publish a
# tagged version exactly once, deploy the digest a signed manifest names, and put an earlier
# release back when a deployment fails; a registry on 127.0.0.1:5000; event files that act can
# replay; and 1.0.0 published and serving on 127.0.0.1:8086, with v1.1.0 tagged and not yet
# published. The signing key is made inside the lab so it can be thrown away with it.
set -eu
: "${REPLAY_DIR:=/home/learner/lab/delivery/replaying}"
REGISTRY=${REGISTRY:-127.0.0.1:5000}

rm -rf "$REPLAY_DIR"
mkdir -p "$REPLAY_DIR"
cd "$REPLAY_DIR"

# ---------------------------------------------------------------- a clean slate
for c in app-serve reg; do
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
git config set --local user.signingKey "$REPLAY_DIR/keys/signing.pub"
git config set --local gpg.ssh.allowedSignersFile "$REPLAY_DIR/keys/allowed_signers"

mkdir -p src tools events .github/workflows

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
*.log
IGNORE

cat > README.md <<'MD'
# app

A version is published from a tag, once. The registry is the record of what exists; the manifest
is the record of what it was; the deployment is the only one of the three that can be undone.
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

cat > tools/manifest.sh <<'SH'
#!/bin/sh
# manifest.sh — the signed record of what a published version is made of
set -e
v=${1:?manifest.sh needs a version}
: "${KEYS:=../keys}"
: "${RELEASER:=day@yard.example}"
[ -f "state/digest-$v.txt" ] || {
	echo "manifest: nothing has been published for $v" >&2
	exit 1
}
c=$(git rev-parse --verify --quiet "refs/tags/v$v^{commit}") || {
	echo "manifest: there is no tag v$v" >&2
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
printf 'recorded release/app-%s.manifest, signed by %s\n' "$v" "$RELEASER"
SH

cat > tools/publish.sh <<'SH'
#!/bin/sh
# publish.sh — publish a tagged version once, and never a second time
set -e
v=${1:?publish.sh needs a version}
mode=${2:-}
: "${REGISTRY:=127.0.0.1:5000}"

git rev-parse --verify --quiet "refs/tags/v$v^{commit}" > /dev/null || {
	echo "publish: there is no tag v$v; a version is published from a tag, not from a working tree" >&2
	exit 1
}

# the registry is the record of what exists, so ask it first
now=$(crane digest --insecure "$REGISTRY/app:$v" 2> /dev/null) || now=""
was=""
if [ -f "state/digest-$v.txt" ]; then was=$(cat "state/digest-$v.txt"); fi

if [ -n "$now" ] && [ "$now" = "$was" ]; then
	printf 'publish: %s is already published as %s; nothing to do\n' "$v" "$now"
	exit 0
fi

if [ -n "$now" ] && [ "$mode" = "--adopt" ]; then
	mkdir -p state
	printf '%s\n' "$now" > "state/digest-$v.txt"
	printf 'publish: adopted %s as the published image for %s\n' "$now" "$v"
	exit 0
fi

if [ -n "$now" ]; then
	echo "publish: the registry already serves $v as $now" >&2
	echo "publish: this checkout records ${was:-nothing} for $v" >&2
	echo "publish: a published version is never rebuilt; adopt what exists or release a new version" >&2
	exit 1
fi

sh tools/build.sh "$v" "v$v"
sh tools/manifest.sh "$v"
printf 'publish: %s published as %s\n' "$v" "$(cat "state/digest-$v.txt")"
SH

cat > tools/deploy.sh <<'SH'
#!/bin/sh
# deploy.sh — run the digest a signed manifest names, and insist that it answers
set -e
v=${1:?deploy.sh needs a version}
: "${REGISTRY:=127.0.0.1:5000}"
: "${KEYS:=../keys}"
: "${PORT:=8086}"
m="release/app-$v.manifest"
[ -f "$m" ] || {
	echo "deploy: nothing has been published for $v" >&2
	exit 1
}
ssh-keygen -Y verify -f "$KEYS/allowed_signers" -I "$(sed -n 's/^signer //p' "$m")" \
	-n file -s "$m.sig" < "$m" > /dev/null 2>&1 || {
	echo "deploy: the manifest for $v is not signed by anyone this project trusts" >&2
	exit 1
}
d=$(sed -n 's/^image //p' "$m")
crane manifest --insecure "$REGISTRY/app@$d" > /dev/null 2>&1 || {
	echo "deploy: the registry no longer has $d" >&2
	exit 1
}
mkdir -p state
docker rm -f app-serve > /dev/null 2>&1 || true
docker run -d --name app-serve -p "127.0.0.1:$PORT:80" "$REGISTRY/app@$d" > /dev/null
i=0
while [ "$i" -lt 50 ]; do
	curl -fsS -m 2 "http://127.0.0.1:$PORT/health" > /dev/null 2>&1 && break
	i=$((i + 1))
	sleep 0.2
done
if [ "$i" -ge 50 ]; then
	printf '%s %s unhealthy\n' "$v" "$d" >> state/deployed.txt
	echo "deploy: $v is running and /health does not answer; this is not fit to serve" >&2
	echo "deploy: put the last healthy release back with tools/rollback.sh" >&2
	exit 1
fi
printf '%s %s healthy\n' "$v" "$d" >> state/deployed.txt
printf 'deployed %s: %s\n' "$v" "$(curl -s "http://127.0.0.1:$PORT/")"
SH

cat > tools/rollback.sh <<'SH'
#!/bin/sh
# rollback.sh — put a release back from its manifest, building nothing
set -e
: "${PORT:=8086}"
[ -f state/deployed.txt ] || {
	echo "rollback: nothing has been deployed here" >&2
	exit 1
}
cur=$(tail -n 1 state/deployed.txt | cut -d' ' -f1)
v=${1:-}
if [ -z "$v" ]; then
	v=$(awk '$3 == "healthy" && $1 != cur { last = $1 } END { print last }' cur="$cur" state/deployed.txt)
	[ -n "$v" ] || {
		echo "rollback: there is no earlier healthy deployment to go back to" >&2
		exit 1
	}
fi
[ "$v" != "$cur" ] || {
	echo "rollback: $v is what is deployed now" >&2
	exit 1
}
[ -f "release/app-$v.manifest" ] || {
	echo "rollback: there is no manifest for $v; there is nothing to go back to" >&2
	exit 1
}
printf 'rolling back %s to %s\n' "$cur" "$v"
sh tools/deploy.sh "$v"
printf 'rollback: %s is serving again, out of its manifest and the registry\n' "$v"
SH

cat > tools/tag-event.sh <<'SH'
#!/bin/sh
# tag-event.sh — the event a tag push would have sent, written where act can replay it
set -e
v=${1:?tag-event.sh needs a version}
c=$(git rev-parse --verify --quiet "refs/tags/v$v^{commit}") || {
	echo "tag-event: there is no tag v$v" >&2
	exit 1
}
mkdir -p events
cat > "events/tag-v$v.json" <<JSON
{
  "ref": "refs/tags/v$v",
  "ref_type": "tag",
  "head_commit": { "id": "$c" },
  "repository": { "name": "app", "full_name": "yard/app", "default_branch": "main" }
}
JSON
printf 'wrote events/tag-v%s.json for %s\n' "$v" "$(git rev-parse --short=12 "$c")"
SH

chmod +x tools/build.sh tools/manifest.sh tools/publish.sh tools/deploy.sh tools/rollback.sh tools/tag-event.sh

cat > .github/workflows/publish.yml <<'YML'
name: publish
on:
  push:
    tags:
      - "v*"
jobs:
  publish:
    runs-on: self-hosted
    steps:
      - name: this job only publishes tags
        run: |
          echo "the event says $GITHUB_REF ($GITHUB_REF_TYPE)"
          [ "$GITHUB_REF_TYPE" = tag ] || {
            echo "publish: this run is not a tag event; GitHub would never have started it" >&2
            exit 1
          }
      - name: publish the version the tag names, unless it is published already
        run: |
          cd "$REPO"
          sh tools/publish.sh "${GITHUB_REF_NAME#v}"
      - name: and put it behind the front door
        run: |
          cd "$REPO"
          sh tools/deploy.sh "${GITHUB_REF_NAME#v}"
YML

cat > .github/workflows/README.md <<'MD'
The publish workflow is driven by the event, not by the working tree: whatever tag the event
names is the version it publishes. Replaying an event file is how you find out what the pipeline
would do a second time.
MD

git add -A
GIT_AUTHOR_DATE="2026-10-07T07:00:00+00:00" GIT_COMMITTER_DATE="2026-10-07T07:00:00+00:00" \
	git commit -q -m "feat: publish a tagged version once, and deploy what the manifest names"

# ---------------------------------------------------------------- a registry
docker run -d --name reg -p 127.0.0.1:5000:5000 registry:3 > /dev/null
i=0
while [ "$i" -lt 50 ]; do
	curl -fsS http://127.0.0.1:5000/v2/ > /dev/null 2>&1 && break
	i=$((i + 1))
	sleep 0.2
done
[ "$i" -lt 50 ] || {
	echo "replay-start: the registry on 127.0.0.1:5000 never answered" >&2
	exit 1
}

# ---------------------------------------------------------------- 1.0.0 published and serving
git tag -s v1.0.0 -m "app 1.0.0" > /dev/null 2>&1
sh tools/publish.sh 1.0.0 > /dev/null
sh tools/deploy.sh 1.0.0 > /dev/null
sh tools/tag-event.sh 1.0.0 > /dev/null

# ---------------------------------------------------------------- and 1.1.0 tagged, waiting
printf '%s\n' "" "Every release is published from a tag, and only once." >> README.md
GIT_AUTHOR_DATE="2026-10-08T07:00:00+00:00" GIT_COMMITTER_DATE="2026-10-08T07:00:00+00:00" \
	git commit -q -am "docs: say that a release is published once"
git tag -s v1.1.0 -m "app 1.1.0" > /dev/null 2>&1
sh tools/tag-event.sh 1.1.0 > /dev/null

printf 'replay-start: 1.0.0 is published and serving on 127.0.0.1:8086; v1.1.0 is tagged and not published yet\n'
