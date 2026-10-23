#!/bin/sh
# verify-start.sh — a release with evidence: checksums, an SBOM, a signed manifest and a policy
# VERIFY_DIR is the learner's working folder. It holds work, a repository whose tools build and
# package a version, describe it with an SBOM, release it behind a signed manifest, check every
# claim that manifest makes and refuse to deploy anything that fails; a registry on
# 127.0.0.1:5000; and 1.0.0 built, released, verified and serving on 127.0.0.1:8085. The signing
# key is made inside the lab so it can be thrown away with it.
set -eu
: "${VERIFY_DIR:=/home/learner/lab/delivery/verifying}"
REGISTRY=${REGISTRY:-127.0.0.1:5000}

rm -rf "$VERIFY_DIR"
mkdir -p "$VERIFY_DIR"
cd "$VERIFY_DIR"

# ---------------------------------------------------------------- a clean slate
for c in app-live reg; do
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
git config set --local user.signingKey "$VERIFY_DIR/keys/signing.pub"
git config set --local gpg.ssh.allowedSignersFile "$VERIFY_DIR/keys/allowed_signers"

mkdir -p src tools policy .github/workflows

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
sbom/
release/
*.log
IGNORE

cat > README.md <<'MD'
# app

Nothing here deploys without evidence. A release is a tag, a tarball, an image, an SBOM and a
manifest that names all four by checksum or digest, signed by whoever released it.
MD

# ---------------------------------------------------------------- the policy
cat > policy/policy.txt <<'POLICY'
# the rules every release has to satisfy, one per line
# an SBOM with almost nothing in it is a broken SBOM, not a small image
min-components 20
# a runtime image has no business carrying these
denied-package bash
denied-package git
denied-package openssl
# licenses this project will not ship
denied-license AGPL-1.0-only
denied-license AGPL-3.0-only
POLICY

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
printf 'built %s %s\n' "$v" "$d"
printf 'packaged dist/app-%s.tar.gz\n' "$v"
SH

cat > tools/sbom.sh <<'SH'
#!/bin/sh
# sbom.sh — what is inside the image, as CycloneDX, read from the registry by digest
set -e
v=${1:?sbom.sh needs a version}
: "${REGISTRY:=127.0.0.1:5000}"
[ -f "state/digest-$v.txt" ] || {
	echo "sbom: nothing has been built for $v" >&2
	exit 1
}
d=$(cat "state/digest-$v.txt")
mkdir -p sbom
trivy image --quiet --format cyclonedx --scanners license \
	--output "sbom/app-$v.cdx.json" "$REGISTRY/app@$d"
n=$(jq -r '(.components // []) | length' "sbom/app-$v.cdx.json")
printf 'described %s: %s components in sbom/app-%s.cdx.json\n' "$v" "$n" "$v"
SH

cat > tools/policy.sh <<'SH'
#!/bin/sh
# policy.sh — the rules in policy/policy.txt, applied to one SBOM
set -e
s=${1:?policy.sh needs an sbom}
p=${2:-policy/policy.txt}
[ -f "$s" ] || {
	echo "policy: there is no sbom at $s" >&2
	exit 1
}
n=$(jq -r '(.components // []) | length' "$s")
min=$(sed -n 's/^min-components //p' "$p" | tail -n 1)
: "${min:=1}"
[ "$n" -ge "$min" ] || {
	echo "policy: the sbom lists $n components and the policy asks for at least $min" >&2
	exit 1
}
bad=""
for pkg in $(sed -n 's/^denied-package //p' "$p"); do
	hit=$(jq -r --arg p "$pkg" '[.components[] | select(.name == $p) | "\(.name)/\(.version)"] | join(" ")' "$s")
	if [ -n "$hit" ]; then bad="$bad $hit"; fi
done
for lic in $(sed -n 's/^denied-license //p' "$p"); do
	hit=$(jq -r --arg l "$lic" '[.components[] | select(((.licenses // []) | map(.license.id // .license.name)) | index($l)) | .name] | join(",")' "$s")
	if [ -n "$hit" ]; then bad="$bad $lic($hit)"; fi
done
[ -z "$bad" ] || {
	echo "policy: the release is refused for:$bad" >&2
	exit 1
}
printf 'ok  the policy allows it: %s components, nothing denied\n' "$n"
SH

cat > tools/release.sh <<'SH'
#!/bin/sh
# release.sh — a signed tag, a checksum file and a manifest that names everything by hash
set -e
v=${1:?release.sh needs a version}
: "${KEYS:=../keys}"
: "${RELEASER:=day@yard.example}"
[ -f "state/digest-$v.txt" ] || {
	echo "release: nothing has been built for $v" >&2
	exit 1
}
[ -f "sbom/app-$v.cdx.json" ] || {
	echo "release: there is no sbom for $v; describe it before releasing it" >&2
	exit 1
}
if git rev-parse --verify --quiet "refs/tags/v$v" > /dev/null; then
	echo "release: v$v is already released" >&2
	exit 1
fi
c=$(git rev-parse HEAD)
mkdir -p release
git tag -s "v$v" -m "app $v"
sha256sum "dist/app-$v.tar.gz" "sbom/app-$v.cdx.json" > "release/app-$v.sums"
{
	printf 'version %s\n' "$v"
	printf 'tag v%s\n' "$v"
	printf 'commit %s\n' "$c"
	printf 'image %s\n' "$(cat "state/digest-$v.txt")"
	printf 'sums %s\n' "$(sha256sum "release/app-$v.sums" | cut -d' ' -f1)"
	printf 'signer %s\n' "$RELEASER"
} > "release/app-$v.manifest"
ssh-keygen -Y sign -f "$KEYS/signing" -n file "release/app-$v.manifest" > /dev/null 2>&1
printf 'released %s: tag v%s, release/app-%s.manifest signed by %s\n' "$v" "$v" "$v" "$RELEASER"
SH

cat > tools/verify.sh <<'SH'
#!/bin/sh
# verify.sh — every claim the manifest makes, checked before anything is allowed to run
set -e
v=${1:?verify.sh needs a version}
: "${REGISTRY:=127.0.0.1:5000}"
: "${KEYS:=../keys}"
m="release/app-$v.manifest"
[ -f "$m" ] || {
	echo "verify: there is no manifest for $v" >&2
	exit 1
}
[ -f "$m.sig" ] || {
	echo "verify: the manifest for $v carries no signature" >&2
	exit 1
}

# 1 — the manifest is signed by somebody this project trusts
who=$(sed -n 's/^signer //p' "$m")
ssh-keygen -Y verify -f "$KEYS/allowed_signers" -I "$who" -n file -s "$m.sig" < "$m" > /dev/null 2>&1 || {
	echo "verify: the manifest for $v is not signed by anyone this project trusts" >&2
	exit 1
}
printf 'ok  the manifest is signed by %s\n' "$who"

# 2 — the checksum file is the one the manifest named
s="release/app-$v.sums"
[ -f "$s" ] || {
	echo "verify: the manifest names a checksum file that is not here" >&2
	exit 1
}
[ "$(sed -n 's/^sums //p' "$m")" = "$(sha256sum "$s" | cut -d' ' -f1)" ] || {
	echo "verify: $s is not the checksum file the manifest signed for" >&2
	exit 1
}
printf 'ok  the checksum file is the one the manifest names\n'

# 3 — and the artifacts match it
sha256sum -c "$s" || {
	echo "verify: an artifact does not match the checksum the release recorded" >&2
	exit 1
}

# 4 — the source the artifacts came from is tagged and signed
t=$(sed -n 's/^tag //p' "$m")
c=$(sed -n 's/^commit //p' "$m")
git verify-tag "$t" > /dev/null 2>&1 || {
	echo "verify: the source tag $t is missing or not signed" >&2
	exit 1
}
[ "$(git rev-parse --verify --quiet "$t^{commit}")" = "$c" ] || {
	echo "verify: $t does not point at the commit the manifest names" >&2
	exit 1
}
printf 'ok  the source tag %s is signed and points at %s\n' "$t" "$(git rev-parse --short=12 "$c")"

# 5 — the registry still serves the bytes the manifest names
d=$(sed -n 's/^image //p' "$m")
now=$(crane digest --insecure "$REGISTRY/app:$v" 2> /dev/null) || {
	echo "verify: the registry has nothing tagged $v" >&2
	exit 1
}
[ "$now" = "$d" ] || {
	echo "verify: the registry serves $now for $v and the manifest names $d" >&2
	exit 1
}
printf 'ok  the registry serves %s at the digest the manifest names\n' "$v"

# 6 — and what is inside it is allowed
sh tools/policy.sh "sbom/app-$v.cdx.json"

printf 'verify: %s is fit to deploy\n' "$v"
SH

cat > tools/deploy.sh <<'SH'
#!/bin/sh
# deploy.sh — nothing runs that has not verified
set -e
v=${1:?deploy.sh needs a version}
: "${REGISTRY:=127.0.0.1:5000}"
sh tools/verify.sh "$v" > /dev/null 2>&1 || {
	echo "deploy: $v did not verify; nothing was deployed" >&2
	exit 1
}
d=$(sed -n 's/^image //p' "release/app-$v.manifest")
docker rm -f app-live > /dev/null 2>&1 || true
docker run -d --name app-live -p 127.0.0.1:8085:80 "$REGISTRY/app@$d" > /dev/null
i=0
while [ "$i" -lt 50 ]; do
	curl -fsS -m 2 http://127.0.0.1:8085/health > /dev/null 2>&1 && break
	i=$((i + 1))
	sleep 0.2
done
[ "$i" -lt 50 ] || {
	echo "deploy: app-live never answered on 8085" >&2
	exit 1
}
printf 'deployed %s: %s\n' "$v" "$(curl -s http://127.0.0.1:8085/)"
SH

chmod +x tools/build.sh tools/sbom.sh tools/policy.sh tools/release.sh tools/verify.sh tools/deploy.sh

cat > .github/workflows/verify.yml <<'YML'
name: verify
on: push
env:
  # the version this run builds, describes, releases and then has to justify
  VERSION: "1.2.0"
jobs:
  build:
    runs-on: self-hosted
    steps:
      - name: build, describe and release the version
        run: |
          cd "$REPO"
          sh tools/build.sh "$VERSION" HEAD
          sh tools/sbom.sh "$VERSION"
          sh tools/release.sh "$VERSION"
  verify:
    runs-on: self-hosted
    needs: build
    steps:
      - name: nothing deploys that does not verify
        run: |
          cd "$REPO"
          sh tools/verify.sh "$VERSION"
      - name: and then it deploys
        run: |
          cd "$REPO"
          sh tools/deploy.sh "$VERSION"
YML

git add -A
GIT_AUTHOR_DATE="2026-10-06T07:00:00+00:00" GIT_COMMITTER_DATE="2026-10-06T07:00:00+00:00" \
	git commit -q -m "feat: a release that has to prove what it is before it runs"

# ---------------------------------------------------------------- a registry, and 1.0.0 through the whole flow
docker run -d --name reg -p 127.0.0.1:5000:5000 registry:3 > /dev/null
i=0
while [ "$i" -lt 50 ]; do
	curl -fsS http://127.0.0.1:5000/v2/ > /dev/null 2>&1 && break
	i=$((i + 1))
	sleep 0.2
done

REGISTRY="$REGISTRY" sh tools/build.sh 1.0.0 HEAD > /dev/null
sh tools/sbom.sh 1.0.0 > /dev/null
sh tools/release.sh 1.0.0 > /dev/null
sh tools/deploy.sh 1.0.0 > /dev/null

printf 'verify-start: 1.0.0 is released, verified and serving on 127.0.0.1:8085\n'
