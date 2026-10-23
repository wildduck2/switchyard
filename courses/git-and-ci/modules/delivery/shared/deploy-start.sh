#!/bin/sh
# deploy-start.sh — a two-slot service, a router in front of it, and a registry to deploy from
# DEPLOY_DIR is the learner's working folder. It holds work, a repository whose tools build an
# image, run a slot from a digest, point the router at slots, probe what answers, and promote or
# roll back; a registry on 127.0.0.1:5000; a router published on 127.0.0.1:8080; and one slot
# already live on 1.0.0. Everything runs on this machine, so every digest is this machine's.
set -eu
: "${DEPLOY_DIR:=/home/learner/lab/delivery/promoting}"
REGISTRY=${REGISTRY:-127.0.0.1:5000}

rm -rf "$DEPLOY_DIR"
mkdir -p "$DEPLOY_DIR"
cd "$DEPLOY_DIR"

# ---------------------------------------------------------------- a clean slate
for c in router slot-blue slot-green reg; do
	docker rm -f "$c" > /dev/null 2>&1 || true
done
docker network rm yard > /dev/null 2>&1 || true
docker network create yard > /dev/null

# ---------------------------------------------------------------- the project
git init -q -b main work
cd work
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example
git config set --local commit.gpgsign false

mkdir -p src tools router state/router .github/workflows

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

cat > router/nginx.conf.in <<'NGINX'
# one worker, so a weighted upstream divides a run of requests the same way every time
worker_processes 1;
events { worker_connections 64; }
http {
	access_log off;
	upstream app {
@UPSTREAM@
	}
	server {
		listen 80;
		location / {
			proxy_pass http://app;
			proxy_connect_timeout 1s;
		}
	}
}
NGINX

cat > CHANGELOG.md <<'MD'
# Changelog

- 1.0.0 the service, a router in front of two slots, and the tools that promote it
MD

cat > .gitignore <<'IGNORE'
state/
*.log
IGNORE

# ---------------------------------------------------------------- the tools
cat > tools/build.sh <<'SH'
#!/bin/sh
# build.sh — one image from one commit, published, with its digest written down
set -e
v=${1:?build.sh needs a version}
rev=${2:-HEAD}
: "${REGISTRY:=127.0.0.1:5000}"
c=$(git rev-parse --verify --quiet "$rev^{commit}") || {
	echo "build: there is no such revision: $rev" >&2
	exit 1
}
git archive --format=tar "$c" | docker build -q \
	--build-arg VERSION="$v" --build-arg REVISION="$(git rev-parse --short=12 "$c")" \
	--provenance=false -t "app:$v" - > /dev/null
docker tag "app:$v" "$REGISTRY/app:$v"
d=$(docker push "$REGISTRY/app:$v" | sed -n 's/.*digest: \(sha256:[0-9a-f]*\).*/\1/p')
mkdir -p state
printf '%s %s %s\n' "$v" "$d" "$c" >> state/releases.txt
printf '%s\n' "$d" > "state/digest-$v.txt"
printf 'built %s %s\n' "$v" "$d"
SH

cat > tools/slot.sh <<'SH'
#!/bin/sh
# slot.sh — run one slot from one digest, and do not return until it answers
set -e
s=${1:?slot.sh needs a slot}
d=${2:?slot.sh needs a digest}
: "${REGISTRY:=127.0.0.1:5000}"
case $d in
sha256:*) ;;
*)
	echo "slot: $d is not a digest; a slot is never deployed from a tag" >&2
	exit 1
	;;
esac
docker rm -f "slot-$s" > /dev/null 2>&1 || true
docker run -d --name "slot-$s" --network yard "$REGISTRY/app@$d" > /dev/null
i=0
while [ "$i" -lt 50 ]; do
	if docker exec "slot-$s" wget -q -O - http://127.0.0.1/health > /dev/null 2>&1; then
		printf 'slot %s is %s\n' "$s" "$(docker exec "slot-$s" wget -q -O - http://127.0.0.1/)"
		exit 0
	fi
	i=$((i + 1))
	sleep 0.2
done
echo "slot: slot-$s never answered its health check" >&2
docker logs --tail 5 "slot-$s" >&2
exit 1
SH

cat > tools/route.sh <<'SH'
#!/bin/sh
# route.sh — what the router sends where, checked before it is applied
set -e
mode=${1:?route.sh needs a mode}
case $mode in
to) up="		server slot-$2:80;" ;;
both) up="		server slot-$2:80;
		server slot-$3:80;" ;;
split) up="		server slot-$2:80 weight=$3;
		server slot-$4:80 weight=$5;" ;;
*)
	echo "route: there is no such mode: $mode" >&2
	exit 1
	;;
esac
cp state/router/nginx.conf state/router/nginx.conf.last
awk -v up="$up" '{ sub(/@UPSTREAM@/, up); print }' router/nginx.conf.in > state/router/nginx.conf
docker exec router nginx -t > /dev/null 2>&1 || {
	echo "route: the router refused the configuration and is still serving the old one" >&2
	docker exec router nginx -t 2>&1 | sed -n 's/^nginx: //p' >&2
	cp state/router/nginx.conf.last state/router/nginx.conf
	exit 1
}
docker exec router nginx -s reload 2> /dev/null
# a reload is not instant: until the worker that held the old configuration has
# gone, requests can still be answered by it. Wait for exactly one worker again.
i=0
while [ "$i" -lt 50 ]; do
	[ "$(docker exec router sh -c 'ps -o args= | grep -c "^nginx: worker process$"')" = "1" ] && break
	i=$((i + 1))
	sleep 0.1
done
printf '%s\n' "$*" > state/route.txt
printf 'route %s\n' "$*"
SH

cat > tools/probe.sh <<'SH'
#!/bin/sh
# probe.sh — what the front door answers, counted
set -e
n=${1:-20}
i=0
while [ "$i" -lt "$n" ]; do
	curl -s -m 5 http://127.0.0.1:8080/ || echo "no answer"
	i=$((i + 1))
done | sort | uniq -c | sed 's/^ *//'
SH

cat > tools/deploy.sh <<'SH'
#!/bin/sh
# deploy.sh — the same digest promoted three different ways
set -e
strategy=${1:?deploy.sh needs a strategy}
v=${2:?deploy.sh needs a version}
case $strategy in
rolling | blue-green | canary) ;;
*)
	echo "deploy: there is no such strategy: $strategy" >&2
	exit 1
	;;
esac
[ -f "state/digest-$v.txt" ] || {
	echo "deploy: nothing has been built for $v; there is no digest to promote" >&2
	exit 1
}
d=$(cat "state/digest-$v.txt")
live=$(cut -d" " -f1 state/live.txt | tail -n 1)
case $live in
blue) idle=green ;;
*) idle=blue ;;
esac
printf 'deploy %s %s %s\n' "$strategy" "$v" "$d"
printf 'live slot %s, idle slot %s\n' "$live" "$idle"
case $strategy in
rolling)
	sh tools/slot.sh "$idle" "$d"
	sh tools/route.sh both "$live" "$idle"
	sh tools/probe.sh 10 | sed 's/^/during /'
	sh tools/slot.sh "$live" "$d"
	sh tools/route.sh both "$live" "$idle"
	;;
blue-green)
	sh tools/slot.sh "$idle" "$d"
	printf 'checked %s before any traffic: %s\n' "$idle" \
		"$(docker exec "slot-$idle" wget -q -O - http://127.0.0.1/)"
	sh tools/route.sh to "$idle"
	;;
canary)
	sh tools/slot.sh "$idle" "$d"
	sh tools/route.sh split "$live" 9 "$idle" 1
	sh tools/probe.sh 20 | sed 's/^/at one in ten /'
	sh tools/route.sh split "$live" 1 "$idle" 1
	sh tools/probe.sh 20 | sed 's/^/at one in two /'
	sh tools/route.sh to "$idle"
	;;
esac
case $strategy in
rolling) printf '%s %s %s\n' both "$v" "$d" >> state/live.txt ;;
*) printf '%s %s %s\n' "$idle" "$v" "$d" >> state/live.txt ;;
esac
tail -n 1 state/live.txt | while read -r slot ver dig; do
	printf 'promoted %s to slot %s at %s\n' "$ver" "$slot" "$dig"
done
SH

cat > tools/rollback.sh <<'SH'
#!/bin/sh
# rollback.sh — the digest that was live before this one, promoted again
set -e
[ "$(wc -l < state/live.txt)" -gt 1 ] || {
	echo "rollback: there is nothing to roll back to; only one release has been live" >&2
	exit 1
}
prev=$(tail -n 2 state/live.txt | head -n 1)
v=$(echo "$prev" | cut -d" " -f2)
d=$(echo "$prev" | cut -d" " -f3)
live=$(tail -n 1 state/live.txt | cut -d" " -f1)
case $live in
blue) idle=green ;;
*) idle=blue ;;
esac
printf 'rollback to %s %s\n' "$v" "$d"
sh tools/slot.sh "$idle" "$d"
sh tools/route.sh to "$idle"
printf '%s %s %s\n' "$idle" "$v" "$d" >> state/live.txt
printf 'rolled back to %s on slot %s\n' "$v" "$idle"
SH

chmod +x tools/build.sh tools/slot.sh tools/route.sh tools/probe.sh tools/deploy.sh tools/rollback.sh

cat > .github/workflows/deliver.yml <<'YML'
name: deliver
on: push
env:
  # the version the pipeline builds and promotes; a tag would supply it in a real one
  VERSION: "2.0.0"
jobs:
  build:
    runs-on: self-hosted
    steps:
      - name: build and publish the version
        run: |
          cd "$REPO"
          sh tools/build.sh "$VERSION" HEAD
  deploy:
    runs-on: self-hosted
    needs: build
    steps:
      - name: promote the digest that was built
        run: |
          cd "$REPO"
          sh tools/deploy.sh blue-green "$VERSION"
      - name: and see what the front door answers
        run: |
          cd "$REPO"
          sh tools/probe.sh 10
YML

git add -A
GIT_AUTHOR_DATE="2026-10-02T07:00:00+00:00" GIT_COMMITTER_DATE="2026-10-02T07:00:00+00:00" \
	git commit -q -m "feat: a service, a router and the tools that promote it"

# ---------------------------------------------------------------- a registry, a router, one live slot
docker run -d --name reg -p 127.0.0.1:5000:5000 --network yard --restart no registry:3 > /dev/null
i=0
while [ "$i" -lt 50 ]; do
	curl -fsS http://127.0.0.1:5000/v2/ > /dev/null 2>&1 && break
	i=$((i + 1))
	sleep 0.2
done

REGISTRY="$REGISTRY" sh tools/build.sh 1.0.0 HEAD > /dev/null

printf 'blue 1.0.0 %s\n' "$(cat state/digest-1.0.0.txt)" > state/live.txt
sh tools/slot.sh blue "$(cat state/digest-1.0.0.txt)" > /dev/null

awk -v up="		server slot-blue:80;" '{ sub(/@UPSTREAM@/, up); print }' \
	router/nginx.conf.in > state/router/nginx.conf
docker run -d --name router -p 127.0.0.1:8080:80 --network yard \
	-v "$DEPLOY_DIR/work/state/router/nginx.conf:/etc/nginx/nginx.conf:ro" nginx:alpine > /dev/null
printf 'to blue\n' > state/route.txt
i=0
while [ "$i" -lt 50 ]; do
	curl -fsS -m 2 http://127.0.0.1:8080/ > /dev/null 2>&1 && break
	i=$((i + 1))
	sleep 0.2
done

printf 'deploy-start: 1.0.0 is live on slot blue, the front door is 127.0.0.1:8080\n'
