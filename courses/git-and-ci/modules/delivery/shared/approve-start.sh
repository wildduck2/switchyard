#!/bin/sh
# approve-start.sh — two environments, one artifact, and an approval that names a digest
# APPROVE_DIR is the learner's working folder. It holds work, a repository whose tools build an
# image, promote one digest into an environment and approve a digest for production; a registry
# on 127.0.0.1:5000; staging on 127.0.0.1:8081 and production on 127.0.0.1:8082, both already
# serving 1.0.0. The deploy tokens are lab values kept in files, the way a runner would be given
# them by the service it runs under.
set -eu
: "${APPROVE_DIR:=/home/learner/lab/delivery/environments}"
REGISTRY=${REGISTRY:-127.0.0.1:5000}

rm -rf "$APPROVE_DIR"
mkdir -p "$APPROVE_DIR"
cd "$APPROVE_DIR"

# ---------------------------------------------------------------- a clean slate
for c in env-stage env-prod reg; do
	docker rm -f "$c" > /dev/null 2>&1 || true
done
docker network inspect estate > /dev/null 2>&1 || docker network create estate > /dev/null

# ---------------------------------------------------------------- the project
git init -q -b main work
cd work
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example
git config set --local commit.gpgsign false

mkdir -p src tools approvals state/tokens .github/workflows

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
.secrets
*.log
IGNORE

cat > README.md <<'MD'
# app

One artifact, two environments. Staging answers on 8081 and production on 8082;
both run the same image, and the only thing that moves between them is a digest.
MD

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

cat > tools/approve.sh <<'SH'
#!/bin/sh
# approve.sh — one approval, naming one digest, for one environment
set -e
v=${1:?approve.sh needs a version}
env=${2:?approve.sh needs an environment}
who=${APPROVER:-day@yard.example}
[ -f "state/digest-$v.txt" ] || {
	echo "approve: nothing has been built for $v; there is no digest to approve" >&2
	exit 1
}
d=$(cat "state/digest-$v.txt")
grep -q "^$v $d " state/releases.txt || {
	echo "approve: $d is not in the release ledger" >&2
	exit 1
}
c=$(grep "^$v $d " state/releases.txt | tail -n 1 | cut -d" " -f3)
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

cat > tools/promote.sh <<'SH'
#!/bin/sh
# promote.sh — the same digest into one environment, if this environment will have it
set -e
env=${1:?promote.sh needs an environment}
v=${2:?promote.sh needs a version}
: "${REGISTRY:=127.0.0.1:5000}"
case $env in
stage) port=8081 ;;
prod) port=8082 ;;
*)
	echo "promote: there is no environment called $env" >&2
	exit 1
	;;
esac
[ -f "state/digest-$v.txt" ] || {
	echo "promote: nothing has been built for $v; there is no digest to promote" >&2
	exit 1
}
d=$(cat "state/digest-$v.txt")

# the environment's secret: given to the run, never stored in the repository
[ -n "${DEPLOY_TOKEN:-}" ] || {
	echo "promote: this run was given no deploy token for $env" >&2
	exit 1
}
[ "$DEPLOY_TOKEN" = "$(cat "state/tokens/$env")" ] || {
	echo "promote: the deploy token this run was given is not $env's" >&2
	exit 1
}

if [ "$env" = prod ]; then
	[ -f "approvals/$d.prod" ] || {
		echo "promote: nobody has approved $d for prod" >&2
		exit 1
	}
	grep -q "^digest $d$" "approvals/$d.prod" || {
		echo "promote: the approval does not name $d" >&2
		exit 1
	}
	grep -q "^stage $v $d " state/promotions.txt 2> /dev/null || {
		echo "promote: $d has never been in stage; production is downstream of staging" >&2
		exit 1
	}
	printf 'approval %s\n' "$(sed -n 's/^approved-by //p' "approvals/$d.prod")"
fi

docker rm -f "env-$env" > /dev/null 2>&1 || true
docker run -d --name "env-$env" --network estate -p "127.0.0.1:$port:80" \
	"$REGISTRY/app@$d" > /dev/null
i=0
while [ "$i" -lt 50 ]; do
	curl -fsS -m 2 "http://127.0.0.1:$port/health" > /dev/null 2>&1 && break
	i=$((i + 1))
	sleep 0.2
done
[ "$i" -lt 50 ] || {
	echo "promote: env-$env never answered on $port" >&2
	exit 1
}
c=$(grep "^$v $d " state/releases.txt | tail -n 1 | cut -d" " -f3)
printf '%s %s %s %s\n' "$env" "$v" "$d" "$c" >> state/promotions.txt
printf 'promoted %s to %s: %s\n' "$v" "$env" "$(curl -s "http://127.0.0.1:$port/")"
SH

cat > tools/front.sh <<'SH'
#!/bin/sh
# front.sh — what each environment is answering, and from which digest
set -e
for e in stage prod; do
	case $e in
	stage) port=8081 ;;
	prod) port=8082 ;;
	esac
	a=$(curl -s -m 2 "http://127.0.0.1:$port/" || echo "no answer")
	d=$(docker inspect --format '{{.Config.Image}}' "env-$e" 2> /dev/null | sed 's/.*@//')
	printf '%-5s %s  %s\n' "$e" "$a" "${d:-nothing running}"
done
SH

chmod +x tools/build.sh tools/approve.sh tools/promote.sh tools/front.sh

cat > .github/workflows/promote.yml <<'YML'
name: promote
on: push
env:
  # the version this run carries from one environment to the next
  VERSION: "1.1.0"
jobs:
  build:
    runs-on: self-hosted
    steps:
      - name: build and publish the version
        run: |
          cd "$REPO"
          sh tools/build.sh "$VERSION" HEAD
  staging:
    runs-on: self-hosted
    needs: build
    # on a hosted runner this name carries the service's protection rules; here it is a label
    environment: staging
    env:
      DEPLOY_TOKEN: ${{ secrets.STAGE_TOKEN }}
    steps:
      - name: the token arrives from outside the repository
        run: |
          echo "the run was given a token of ${#DEPLOY_TOKEN} characters"
          echo "printing it gives $DEPLOY_TOKEN"
      - name: promote to staging
        run: |
          cd "$REPO"
          sh tools/promote.sh stage "$VERSION"
  production:
    runs-on: self-hosted
    needs: staging
    environment: production
    env:
      DEPLOY_TOKEN: ${{ secrets.PROD_TOKEN }}
    steps:
      - name: promote to production
        run: |
          cd "$REPO"
          sh tools/promote.sh prod "$VERSION"
YML

git add -A
GIT_AUTHOR_DATE="2026-10-05T07:00:00+00:00" GIT_COMMITTER_DATE="2026-10-05T07:00:00+00:00" \
	git commit -q -m "feat: two environments and the tools that promote one digest through them"

# ---------------------------------------------------------------- the lab values a service would hold
printf 'labtoken-stage\n' > state/tokens/stage
printf 'labtoken-prod\n' > state/tokens/prod
chmod 600 state/tokens/stage state/tokens/prod
{
	printf 'STAGE_TOKEN=labtoken-stage\n'
	printf 'PROD_TOKEN=labtoken-prod\n'
} > .secrets
chmod 600 .secrets

# ---------------------------------------------------------------- a registry and both environments on 1.0.0
docker run -d --name reg -p 127.0.0.1:5000:5000 --network estate registry:3 > /dev/null
i=0
while [ "$i" -lt 50 ]; do
	curl -fsS http://127.0.0.1:5000/v2/ > /dev/null 2>&1 && break
	i=$((i + 1))
	sleep 0.2
done

REGISTRY="$REGISTRY" sh tools/build.sh 1.0.0 HEAD > /dev/null
DEPLOY_TOKEN=labtoken-stage sh tools/promote.sh stage 1.0.0 > /dev/null
sh tools/approve.sh 1.0.0 prod > /dev/null
DEPLOY_TOKEN=labtoken-prod sh tools/promote.sh prod 1.0.0 > /dev/null

printf 'approve-start: 1.0.0 is in both environments, stage on 8081 and prod on 8082\n'
