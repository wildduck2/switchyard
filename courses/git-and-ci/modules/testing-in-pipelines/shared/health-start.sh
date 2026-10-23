: "${HEALTH_DIR:=/home/learner/lab/testing-in-pipelines/integrating}"

if [ -d "$HEALTH_DIR" ]; then exit 0; fi

mkdir -p "$HEALTH_DIR"
cd "$HEALTH_DIR"

git init -q -b main work
cd work
git config set user.name "J Lerner"
git config set user.email "jl@example.invalid"
mkdir -p .github/workflows tools migrations tests

cat > .gitignore <<'EOF'
*.log
*.txt.out
EOF

cat > tools/store.sh <<'SHEOF'
#!/bin/bash
# One command, one answer, over a socket bash opens for itself. The image the
# tests run in has no client for this service, and the protocol takes plain
# lines, so the whole client fits in a page of shell.
#
#   tools/store.sh 127.0.0.1 6379 SET release:count 0
#
# It does not quote, so every argument is one word.
set -u
host=$1
port=$2
shift 2
exec 3<> "/dev/tcp/$host/$port" || exit 7
printf '%s\r\n' "$*" >&3
if ! IFS= read -r -t 2 line <&3; then
	printf 'no answer in two seconds\n' >&2
	exit 8
fi
line=${line%$'\r'}
case "$line" in
	'+'*) printf '%s\n' "${line#+}" ;;
	':'*) printf '%s\n' "${line#:}" ;;
	'$-1') printf 'nothing\n' ;;
	'$'*)
		IFS= read -r value <&3
		printf '%s\n' "${value%$'\r'}"
		;;
	'-'*)
		printf '%s\n' "${line#-}" >&2
		exit 1
		;;
	*) printf '%s\n' "$line" ;;
esac
SHEOF

cat > tools/wait.sh <<'SHEOF'
#!/bin/bash
# Wait until the service answers its own protocol, and say what happened
# either way. A port that accepts a connection is not a service that is
# ready: the accept comes from the kernel, the answer comes from the program.
#
#   tools/wait.sh 127.0.0.1 6379 [tries]
set -u
here=$(dirname "$0")
host=$1
port=$2
tries=${3:-40}
i=0
while [ "$i" -lt "$tries" ]; do
	i=$((i + 1))
	if [ "$("$here"/store.sh "$host" "$port" PING 2>/dev/null)" = PONG ]; then
		printf 'wait: %s:%s answered PING on try %s\n' "$host" "$port" "$i"
		exit 0
	fi
	sleep 0.25
done
printf 'wait: %s:%s never answered PING in %s tries\n' "$host" "$port" "$tries"
exit 1
SHEOF

cat > tools/migrate.sh <<'SHEOF'
#!/bin/bash
# Apply the migrations the store has not seen, in order, and keep the number
# of the last one that finished in the store itself.
#
#   tools/migrate.sh 127.0.0.1 6379
set -u
here=$(dirname "$0")
host=$1
port=$2

at=$("$here"/store.sh "$host" "$port" GET schema:version)
case "$at" in
	nothing | '') at=0 ;;
esac
printf 'migrate: the store is at version %s\n' "$at"

for f in "$here"/../migrations/*.txt; do
	[ -f "$f" ] || continue
	name=$(basename "$f")
	want=${name%%-*}
	want=$((10#$want))
	if [ "$want" -le "$at" ]; then
		printf 'migrate: %s is already in\n' "$name"
		continue
	fi
	printf 'migrate: applying %s\n' "$name"
	while IFS= read -r line; do
		case "$line" in
			'' | '#'*) continue ;;
		esac
		# The line is deliberately unquoted: it is a command and its
		# arguments, and the client takes them as separate words.
		if ! answer=$("$here"/store.sh "$host" "$port" $line 2>&1); then
			printf 'migrate: %s stopped at: %s\n' "$name" "$line"
			printf 'migrate: the store said: %s\n' "$answer"
			printf 'migrate: the version is still %s\n' "$at"
			exit 1
		fi
	done < "$f"
	"$here"/store.sh "$host" "$port" SET schema:version "$want" > /dev/null
	at=$want
	printf 'migrate: %s is in, the version is now %s\n' "$name" "$at"
done
SHEOF

cat > tools/suite.sh <<'SHEOF'
#!/bin/bash
# Every test here needs the service: there is nothing to assert about a
# release count until something is keeping one.
#
#   tools/suite.sh 127.0.0.1 6379
set -u
here=$(dirname "$0")
host=$1
port=$2
n=0
bad=0
for t in "$here"/../tests/t-*.sh; do
	[ -f "$t" ] || continue
	n=$((n + 1))
	if out=$(STORE_HOST=$host STORE_PORT=$port bash "$t" 2>&1); then
		printf 'ok %s\n' "$(basename "$t")"
	else
		bad=$((bad + 1))
		printf 'not ok %s\n' "$(basename "$t")"
		printf '%s\n' "$out" | sed 's/^/    /'
	fi
done
printf 'suite: %s tests, %s failures\n' "$n" "$bad"
[ "$bad" -eq 0 ]
SHEOF

cat > tools/teardown.sh <<'SHEOF'
#!/bin/bash
# What the job leaves behind, and then not leaving it behind. A declared
# service is thrown away with the job, but a job that shares one with the
# next job has to put the keys back.
set -u
here=$(dirname "$0")
host=$1
port=$2
printf 'teardown: %s keys in the store\n' "$("$here"/store.sh "$host" "$port" DBSIZE)"
"$here"/store.sh "$host" "$port" FLUSHDB > /dev/null
printf 'teardown: %s keys after the flush\n' "$("$here"/store.sh "$host" "$port" DBSIZE)"
SHEOF

cat > migrations/001-the-marker-and-the-count.txt <<'EOF'
# What a release is called, and how many there have been.
SET schema:marker current
SET release:count 0
EOF

cat > migrations/002-the-first-release.txt <<'EOF'
# The release the project already shipped before anybody wrote this down.
INCR release:count
SET release:1 first
EOF

cat > tests/t-marker.sh <<'SHEOF'
#!/bin/bash
# The name of the marker file is kept in the store, because two programs
# need to agree on it.
set -u
here=$(dirname "$0")
got=$("$here"/../tools/store.sh "$STORE_HOST" "$STORE_PORT" GET schema:marker)
[ "$got" = current ] || {
	echo "wanted current in schema:marker, got $got"
	exit 1
}
SHEOF

cat > tests/t-count.sh <<'SHEOF'
#!/bin/bash
# One release has shipped, so the count is one.
set -u
here=$(dirname "$0")
got=$("$here"/../tools/store.sh "$STORE_HOST" "$STORE_PORT" GET release:count)
[ "$got" = 1 ] || {
	echo "wanted 1 in release:count, got $got"
	exit 1
}
SHEOF

cat > .github/workflows/ci.yml <<'EOF'
name: ci
on: [push, pull_request]
jobs:
  integration:
    runs-on: ubuntu-latest
    services:
      store:
        image: redis:alpine
        ports:
          - 6379:6379
        options: >-
          --health-cmd "redis-cli ping"
          --health-interval 1s
          --health-timeout 1s
          --health-retries 10
    steps:
      - name: the service, before anything asks it for data
        run: bash tools/wait.sh 127.0.0.1 6379 40
      - name: the migrations
        run: bash tools/migrate.sh 127.0.0.1 6379
      - name: the tests that need it
        run: bash tools/suite.sh 127.0.0.1 6379
      - name: what the job leaves behind
        if: always()
        run: bash tools/teardown.sh 127.0.0.1 6379
EOF

cat > .github/workflows/bare.yml <<'EOF'
name: bare
on: [push]
jobs:
  integration:
    runs-on: ubuntu-latest
    services:
      store:
        image: redis:alpine
        ports:
          - 6379:6379
    steps:
      - name: straight in, with nothing waiting for anything
        run: bash tools/store.sh 127.0.0.1 6379 PING
      - name: and then the wait that should have been first
        run: bash tools/wait.sh 127.0.0.1 6379 40
EOF

cat > .github/workflows/names.yml <<'EOF'
name: names
on: [push]
jobs:
  integration:
    runs-on: ubuntu-latest
    services:
      store:
        image: redis:alpine
        ports:
          - 6379:6379
        options: >-
          --health-cmd "redis-cli ping"
          --health-interval 1s
          --health-timeout 1s
          --health-retries 10
    steps:
      - name: the two ways a job might address a service
        run: |
          getent hosts store || echo "no address for the name store"
          bash tools/store.sh 127.0.0.1 6379 PING
EOF

cat > .github/workflows/sick.yml <<'EOF'
name: sick
on: [push]
jobs:
  integration:
    runs-on: ubuntu-latest
    services:
      store:
        image: redis:alpine
        ports:
          - 6379:6379
        options: >-
          --health-cmd "redis-cli -p 6380 ping"
          --health-interval 1s
          --health-timeout 1s
          --health-retries 3
    steps:
      - name: a step that never runs
        run: echo "the suite ran"
EOF

cat > .github/workflows/machine.yml <<'EOF'
name: machine
on: [push]
jobs:
  integration:
    runs-on: self-hosted
    services:
      store:
        image: redis:alpine
        ports:
          - 6379:6379
        options: >-
          --health-cmd "redis-cli ping"
          --health-interval 1s
          --health-timeout 1s
          --health-retries 10
    steps:
      - name: asking for a service nobody started
        run: |
          cd "$REPO"
          bash tools/store.sh 127.0.0.1 6379 PING
EOF

cat > .github/workflows/own.yml <<'EOF'
name: own
on: [push]
jobs:
  integration:
    runs-on: self-hosted
    steps:
      - name: the service this job starts for itself
        run: |
          cd "$REPO"
          docker rm -f own-store > /dev/null 2>&1 || true
          docker run -d --name own-store -p 6382:6379 redis:alpine > /dev/null
          bash tools/wait.sh 127.0.0.1 6382 40
      - name: the migrations and the tests
        run: |
          cd "$REPO"
          bash tools/migrate.sh 127.0.0.1 6382
          bash tools/suite.sh 127.0.0.1 6382
      - name: and taking it away again
        if: always()
        run: docker rm -f own-store
EOF

chmod +x tools/*.sh tests/*.sh

git add -A
git commit -qm "the store, its migrations and the tests that need it"

git checkout -q -b third-migration
cat > migrations/003-a-prefix-for-releases.txt <<'EOF'
# Releases are getting names: a prefix, and a number that counts up.
SET release:prefix r
INCR release:prefix
EOF
cat > tests/t-prefix.sh <<'SHEOF'
#!/bin/bash
# The prefix is a letter, and the sequence beside it is a number.
set -u
here=$(dirname "$0")
p=$("$here"/../tools/store.sh "$STORE_HOST" "$STORE_PORT" GET release:prefix)
s=$("$here"/../tools/store.sh "$STORE_HOST" "$STORE_PORT" GET release:prefix:seq)
[ "$p" = r ] || {
	echo "wanted r in release:prefix, got $p"
	exit 1
}
[ "$s" = 1 ] || {
	echo "wanted 1 in release:prefix:seq, got $s"
	exit 1
}
SHEOF
chmod +x tests/t-prefix.sh
git add -A
git commit -qm "releases get a prefix, and a test for it"
git checkout -q main
