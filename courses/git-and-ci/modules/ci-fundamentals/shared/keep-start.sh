: "${KEEP_DIR:=/home/learner/lab/ci-fundamentals/keeping}"

if [ -d "$KEEP_DIR" ]; then exit 0; fi

mkdir -p "$KEEP_DIR"
cd "$KEEP_DIR"
mkdir -p artifacts tools

printf 'left 1.0\nright 2.0\nmiddle 3.1\n' > deps.lock

cat > tools/artifact.sh <<'ARTEOF'
# A very small actions/upload-artifact and actions/download-artifact, with the
# requests written out. The runner starts an artifact server and puts its
# address in the environment; this is what talks to it.
set -eu

if [ -z "${ACTIONS_RUNTIME_URL:-}" ]; then
	echo "no artifact server: nothing to upload to"
	exit 1
fi

api="${ACTIONS_RUNTIME_URL}_apis/pipelines/workflows/${GITHUB_RUN_ID}/artifacts?api-version=6.0-preview"
auth="Authorization: Bearer ${ACTIONS_RUNTIME_TOKEN}"
hide='s|http://[0-9.]*:[0-9]*|<server>|g'

case "${1:-}" in
upload)
	name=$2
	file=$3
	size=$(wc -c < "$file")
	echo "POST   the container for $name"
	made=$(curl -sS -X POST "$api" -H "$auth" -H 'Content-Type: application/json' \
		-d "{\"Type\":\"actions_storage\",\"Name\":\"$name\"}")
	echo "       $(echo "$made" | sed "$hide")"
	url=$(echo "$made" | sed -n 's/.*"fileContainerResourceUrl":"\([^"]*\)".*/\1/p')
	echo "PUT    $file into it, $size bytes"
	echo "       $(curl -sS -X PUT "$url?itemPath=$name%2F$file" -H "$auth" \
		-H 'Content-Type: application/octet-stream' \
		-H "Content-Range: bytes 0-$((size - 1))/$size" \
		--data-binary "@$file")"
	echo "PATCH  the size, to finish it"
	echo "       $(curl -sS -X PATCH "$api" -H "$auth" -H 'Content-Type: application/json' \
		-d "{\"Size\":$size}")"
	;;
list)
	echo "GET    what this run has"
	echo "       $(curl -sS -H "$auth" "$api" | sed "$hide")"
	;;
download)
	name=$2
	echo "GET    the container for $name"
	list=$(curl -sS -H "$auth" "$api")
	url=$(echo "$list" | sed -n 's/.*"name":"'"$name"'","fileContainerResourceUrl":"\([^"]*\)".*/\1/p')
	echo "       $(echo "$url" | sed "$hide")"
	echo "GET    what is in it"
	items=$(curl -sS -H "$auth" "$url?itemPath=$name")
	echo "       $(echo "$items" | sed "$hide")"
	loc=$(echo "$items" | sed -n 's/.*"contentLocation":"\([^"]*\)".*/\1/p')
	path=$(echo "$items" | sed -n 's/.*"path":"[^/]*\/\([^"]*\)".*/\1/p')
	echo "GET    $path itself"
	curl -sS -H "$auth" "$loc" -o "$path"
	echo "       $(wc -c < "$path") bytes written to $path"
	;;
esac
ARTEOF

cat > tools/cache.sh <<'CACHEEOF'
# A very small actions/cache, with the requests written out. The key here is a
# prefix and a hash of a file, the way a real workflow keys a dependency tree
# on its lock file. A cache is an optimisation, so every path out of this
# script that cannot reach a cache still succeeds.
set -u

want=${1:-}
prefix=${2:-}
lock=${3:-}
file=${4:-}
key="$prefix-$(sha256sum "$lock" | cut -c1-12)"
echo "key    $key"

if [ -z "${ACTIONS_CACHE_URL:-}" ]; then
	echo "       no cache server: nothing to $want"
	exit 0
fi

base="${ACTIONS_CACHE_URL}_apis/artifactcache"
auth="Authorization: Bearer ${ACTIONS_RUNTIME_TOKEN:-none}"

case "$want" in
restore)
	body=$(curl -sS -H "$auth" "$base/cache?keys=$key&version=1")
	if [ -z "$body" ]; then
		echo "       miss: the server has nothing under that key"
		exit 0
	fi
	loc=$(echo "$body" | sed -n 's/.*"archiveLocation":"\([^"]*\)".*/\1/p')
	curl -sS -H "$auth" "$loc" -o "$file"
	echo "       hit: $(wc -c < "$file") bytes restored to $file"
	;;
save)
	if [ -n "$(curl -sS -H "$auth" "$base/cache?keys=$key&version=1")" ]; then
		echo "       the server already has that key, leaving it alone"
		exit 0
	fi
	size=$(wc -c < "$file")
	made=$(curl -sS -X POST "$base/caches" -H "$auth" -H 'Content-Type: application/json' \
		-d "{\"key\":\"$key\",\"version\":\"1\",\"cacheSize\":$size}")
	id=$(echo "$made" | sed -n 's/.*"cacheId":\([0-9]*\).*/\1/p')
	curl -sS -X PATCH "$base/caches/$id" -H "$auth" \
		-H 'Content-Type: application/octet-stream' \
		-H "Content-Range: bytes 0-$((size - 1))/*" --data-binary "@$file" > /dev/null
	curl -sS -X POST "$base/caches/$id" -H "$auth" -H 'Content-Type: application/json' \
		-d "{\"size\":$size}" > /dev/null
	echo "       saved: $size bytes as cache $id"
	;;
esac
CACHEEOF

git init -q -b main work
cd work
git config set user.name "J Lerner"
git config set user.email "jl@example.invalid"

mkdir -p .github/workflows
cat > .github/workflows/keep.yml <<'YMLEOF'
name: keep
on: [push]

jobs:
  servers:
    runs-on: ubuntu-latest
    steps:
      - run: env | grep "^ACTIONS_\|^GITHUB_RUN_ID" | sed "s/TOKEN=.*/TOKEN=<set>/" | sort

  upload:
    runs-on: ubuntu-latest
    steps:
      - run: echo "the built program" > app.bin; wc -c < app.bin
      - run: sh $LAB/tools/artifact.sh upload app app.bin

  fetch:
    needs: upload
    runs-on: ubuntu-latest
    steps:
      - run: echo "this workspace holds $(ls -A | wc -l) files"
      - run: sh $LAB/tools/artifact.sh list
      - run: sh $LAB/tools/artifact.sh download app
      - run: ls -A; cat app.bin

  warm:
    runs-on: ubuntu-latest
    steps:
      - run: echo "this workspace holds $(ls -A | wc -l) files"
      - run: sh $LAB/tools/cache.sh restore deps $LAB/deps.lock tree.txt
      - run: |
          if [ -s tree.txt ]; then
            echo "reusing the tree"
          else
            echo "resolving the tree"
            sed "s/ /==/" $LAB/deps.lock > tree.txt
          fi
          cat tree.txt
      - run: sh $LAB/tools/cache.sh save deps $LAB/deps.lock tree.txt

  keyed:
    runs-on: ubuntu-latest
    steps:
      - run: 'echo "hashFiles says [${{ hashFiles(''deps.lock'') }}]"'
      - run: 'echo "sha256sum says [$(sha256sum $LAB/deps.lock | cut -c1-12)]"'
YMLEOF

printf 'LAB=%s\n' "$KEEP_DIR" > .env
printf '.env\n' > .gitignore
git add -A
git commit -q -m "the first import"
