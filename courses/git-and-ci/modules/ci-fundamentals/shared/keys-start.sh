: "${KEYS_DIR:=/home/learner/lab/ci-fundamentals/secrets}"

if [ -d "$KEYS_DIR" ]; then exit 0; fi

mkdir -p "$KEYS_DIR"
cd "$KEYS_DIR"
mkdir -p artifacts

printf 'LAB_TOKEN=labtoken\nLAB_PASS=labpass\n' > secrets.env
printf 'LAB_REGION=north\n' > vars.env

git init -q -b main work
cd work
git config set user.name "J Lerner"
git config set user.email "jl@example.invalid"

mkdir -p .github/workflows
cat > .github/workflows/keys.yml <<'YMLEOF'
name: keys
on: [push]

jobs:
  byenv:
    runs-on: ubuntu-latest
    steps:
      - env:
          TOKEN: ${{ secrets.LAB_TOKEN }}
        run: 'echo "length ${#TOKEN}"; echo "value $TOKEN"'

  inline:
    runs-on: ubuntu-latest
    steps:
      - run: 'echo "value ${{ secrets.LAB_TOKEN }}"'

  traced:
    runs-on: ubuntu-latest
    steps:
      - env:
          TOKEN: ${{ secrets.LAB_TOKEN }}
        run: |
          set -x
          printf '%s\n' "$TOKEN" > /dev/null
          set +x

  substring:
    runs-on: ubuntu-latest
    steps:
      - run: |
          echo "the report is at /srv/labpass/report.txt"
          echo "the build is labpass2"

  computed:
    runs-on: ubuntu-latest
    steps:
      - run: |
          made=$(echo "northwind")
          echo "before the mask: $made"
          echo "::add-mask::$made"
          echo "after the mask: $made"

  missing:
    runs-on: ubuntu-latest
    steps:
      - env:
          TOKEN: ${{ secrets.NOT_SET }}
        run: 'echo "length ${#TOKEN}"; echo "value [$TOKEN]"'

  guard:
    runs-on: ubuntu-latest
    steps:
      - env:
          TOKEN: ${{ secrets.NOT_SET }}
        run: |
          if [ -z "$TOKEN" ]; then
            echo "NOT_SET is empty: this run was not given it"
            exit 1
          fi
          echo "would use it now"

  byvar:
    runs-on: ubuntu-latest
    steps:
      - run: 'echo "region is ${{ vars.LAB_REGION }}"'

  leak:
    runs-on: ubuntu-latest
    steps:
      - env:
          TOKEN: ${{ secrets.LAB_TOKEN }}
        run: |
          printf 'token = %s\n' "$TOKEN" > app.conf
          echo "wrote $(wc -c < app.conf) bytes, and the log says nothing"
      - run: |
          api="${ACTIONS_RUNTIME_URL}_apis/pipelines/workflows/${GITHUB_RUN_ID}/artifacts?api-version=6.0-preview"
          auth="Authorization: Bearer ${ACTIONS_RUNTIME_TOKEN}"
          url=$(curl -sS -X POST "$api" -H "$auth" -H 'Content-Type: application/json' \
                 -d '{"Type":"actions_storage","Name":"conf"}' \
                | sed -n 's/.*"fileContainerResourceUrl":"\([^"]*\)".*/\1/p')
          size=$(wc -c < app.conf)
          curl -sS -X PUT "$url?itemPath=conf%2Fapp.conf" -H "$auth" \
            -H 'Content-Type: application/octet-stream' \
            -H "Content-Range: bytes 0-$((size - 1))/$size" \
            --data-binary @app.conf > /dev/null
          curl -sS -X PATCH "$api" -H "$auth" -H 'Content-Type: application/json' \
            -d "{\"Size\":$size}" > /dev/null
          echo "uploaded conf/app.conf"
YMLEOF

printf 'LAB=%s\n' "$KEYS_DIR" > .env
printf '.env\n.secrets\n' > .gitignore
git add -A
git commit -q -m "the first import"
