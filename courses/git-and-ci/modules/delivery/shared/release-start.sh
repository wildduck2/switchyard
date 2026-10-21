#!/bin/sh
# release-start.sh — a project whose releases are built from commits, and a registry to push them to
# Usage: sh release-start.sh            (builds in /home/learner/lab/delivery/shipping)
#        RELEASE_DIR=... sh release-start.sh
set -e

D=${RELEASE_DIR:-/home/learner/lab/delivery/shipping}
REG_NAME=${REG_NAME:-reg}
REG_PORT=${REG_PORT:-5000}

rm -rf "$D"
mkdir -p "$D"
cd "$D"

# ---------------------------------------------------------------- the project
git init -q -b main work
cd work
git config set user.name "J Lerner"
git config set user.email "jl@example.invalid"
git config set commit.gpgsign false
mkdir -p src tools .github/workflows

cat > src/report.sh <<'SH'
# report.sh — how the tool describes itself
report_version() {
	printf 'kv %s\n' "$VERSION"
	printf 'built from %s\n' "$REVISION"
}
SH

cat > src/run.sh <<'SH'
#!/bin/sh
# run.sh — the command this project ships
VERSION=${VERSION:-0.0.0}
REVISION=${REVISION:-unknown}
. "$(dirname "$0")/report.sh"
case ${1:-version} in
version)
	report_version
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

cat > Dockerfile <<'DF'
FROM alpine:3.22
ARG VERSION=0.0.0
ARG REVISION=unknown
LABEL org.opencontainers.image.version=$VERSION
LABEL org.opencontainers.image.revision=$REVISION
ENV VERSION=$VERSION
ENV REVISION=$REVISION
COPY src/ /app/
ENTRYPOINT ["/bin/sh", "/app/run.sh"]
DF

# ---------------------------------------------------------------- the tools
cat > tools/build.sh <<'SH'
#!/bin/sh
# build.sh — the files a release is made of, taken from a commit rather than from the tree
set -e
rev=${1:?build.sh needs a commit}
v=${VERSION:?build.sh needs VERSION in the environment}
c=$(git rev-parse --verify --quiet "$rev^{commit}") || {
	echo "build: $rev is not a commit in this repository" >&2
	exit 1
}

rm -rf dist
mkdir -p dist

t=$(mktemp -d)
git archive --format=tar "$c" | tar -xf - -C "$t"
git archive --format=tar.gz --prefix="app-$v/" "$c" > "dist/app-$v.tar.gz"

printf '#!/bin/sh\n' > dist/app
printf '# app %s, built from %s\n' "$v" "$c" >> dist/app
printf 'VERSION=%s\n' "$v" >> dist/app
printf 'REVISION=%s\n' "$c" >> dist/app
awk -v inc="$t/src/report.sh" '
/^\. / { while ((getline line < inc) > 0) print line; next }
/^#!/ { next }
{ print }
' "$t/src/run.sh" >> dist/app
chmod +x dist/app
rm -rf "$t"

printf '%s\n' "$c" > dist/commit.txt
( cd dist && sha256sum app "app-$v.tar.gz" > SHA256SUMS )
printf 'build: app %s from %s\n' "$v" "$(git rev-parse --short=12 "$c")"
cat dist/SHA256SUMS
SH

cat > tools/image.sh <<'SH'
#!/bin/sh
# image.sh — the image for a commit, built from that commit's archive
set -e
rev=${1:?image.sh needs a commit}
v=${VERSION:?image.sh needs VERSION in the environment}
c=$(git rev-parse --verify --quiet "$rev^{commit}") || {
	echo "image: $rev is not a commit in this repository" >&2
	exit 1
}
mkdir -p dist
git archive --format=tar "$c" | docker build \
	--build-arg VERSION="$v" \
	--build-arg REVISION="$c" \
	--provenance=false \
	-t "app:$v" - > dist/image.log 2>&1 || {
	tail -n 5 dist/image.log >&2
	exit 1
}
printf 'image: app:%s %s\n' "$v" "$(docker image inspect "app:$v" --format '{{.Id}}')"
SH

cat > tools/publish.sh <<'SH'
#!/bin/sh
# publish.sh — the image into a registry, and the digest the registry gave it
set -e
v=${VERSION:?publish.sh needs VERSION in the environment}
reg=${REGISTRY:-127.0.0.1:5000}
docker tag "app:$v" "$reg/app:$v"
docker push "$reg/app:$v" > dist/push.log 2>&1 || {
	tail -n 3 dist/push.log >&2
	exit 1
}
d=$(sed -n 's/.*digest: \(sha256:[0-9a-f]*\).*/\1/p' dist/push.log | tail -n 1)
printf '%s\n' "$d" > dist/image-digest.txt
printf 'publish: %s/app:%s %s\n' "$reg" "$v" "$d"
SH

cat > tools/record.sh <<'SH'
#!/bin/sh
# record.sh — what this release is, written down in terms anyone can re-derive
set -e
v=${VERSION:?record.sh needs VERSION in the environment}
[ -f dist/commit.txt ] || {
	echo "record: no dist/commit.txt; refusing to describe files it cannot attribute" >&2
	exit 1
}
c=$(cat dist/commit.txt)
( cd dist && sha256sum -c SHA256SUMS > /dev/null 2>&1 ) || {
	echo "record: the files in dist do not match SHA256SUMS; refusing to describe them" >&2
	exit 1
}
{
	printf 'version %s\n' "$v"
	printf 'commit %s\n' "$c"
	printf 'source %s\n' "$(git rev-parse "$c:src")"
	sed 's/^/file /' dist/SHA256SUMS
	if [ -f dist/image-digest.txt ]; then
		lab=$(docker image inspect "app:$v" --format '{{index .Config.Labels "org.opencontainers.image.revision"}}' 2> /dev/null) || lab=unknown
		printf 'image %s\n' "$(cat dist/image-digest.txt)"
		printf 'label %s\n' "${lab:-unknown}"
	else
		printf 'image none\n'
	fi
} > dist/release.txt
cat dist/release.txt
SH

chmod +x tools/build.sh tools/image.sh tools/publish.sh tools/record.sh

# ---------------------------------------------------------------- the pipeline
cat > .github/workflows/release.yml <<'YML'
name: release
on: [push]
# the version is written here for now; the next lesson takes it from the tag instead
env:
  VERSION: "1.0.0"
jobs:
  build:
    runs-on: self-hosted
    steps:
      - name: the files this commit makes
        run: |
          cd "$REPO"
          sh tools/build.sh HEAD
      - name: the image this commit makes
        run: |
          cd "$REPO"
          sh tools/image.sh HEAD
  publish:
    needs: build
    runs-on: self-hosted
    steps:
      - name: into the registry
        run: |
          cd "$REPO"
          sh tools/publish.sh
      - name: what went out
        run: |
          cd "$REPO"
          sh tools/record.sh
YML

printf 'dist/\n*.log\n' > .gitignore

git add -A
git commit -q -m "the tool, and the tools that release it"
git -c advice.detachedHead=false tag -a v1.0.0 -m "1.0.0" 2>/dev/null || true

# ---------------------------------------------------------------- the registry
docker rm -f "$REG_NAME" > /dev/null 2>&1 || true
docker run -d --name "$REG_NAME" -p "127.0.0.1:$REG_PORT:5000" registry:3 > /dev/null
i=0
while [ "$i" -lt 60 ]; do
	if curl -fsS "http://127.0.0.1:$REG_PORT/v2/" > /dev/null 2>&1; then
		break
	fi
	i=$((i + 1))
	sleep 1
done
if ! curl -fsS "http://127.0.0.1:$REG_PORT/v2/" > /dev/null 2>&1; then
	echo "release-start: the registry on 127.0.0.1:$REG_PORT never answered" >&2
	docker logs "$REG_NAME" 2>&1 | tail -n 5 >&2
	exit 1
fi

# nothing from an earlier run of this script
docker image rm -f app:1.0.0 app:1.0.1 app:tree app:nc-a app:nc-b app:nc-c app:nc-d \
	"127.0.0.1:$REG_PORT/app:1.0.0" "127.0.0.1:$REG_PORT/app:1.0.1" > /dev/null 2>&1 || true

echo "release-start: a project in $D/work, a registry on 127.0.0.1:$REG_PORT"
