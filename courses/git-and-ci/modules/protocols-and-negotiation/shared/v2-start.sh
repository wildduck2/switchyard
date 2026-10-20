set -eu

: "${V2_DIR:=/home/learner/lab/protocols-and-negotiation/v2}"
: "${V2_PORT:=9425}"

SRV="$V2_DIR/srv"

if [ ! -d "$V2_DIR" ]; then
  mkdir -p "$SRV"
  git init -q --bare -b main "$SRV/yard.git"
  git init -q -b main "$V2_DIR/seed"
  cd "$V2_DIR/seed"
  export GIT_AUTHOR_NAME="Day Baker" GIT_AUTHOR_EMAIL="day@yard.example"
  export GIT_COMMITTER_NAME="Day Baker" GIT_COMMITTER_EMAIL="day@yard.example"
  export GIT_AUTHOR_DATE="2026-09-01T07:00:00+00:00"
  export GIT_COMMITTER_DATE="2026-09-01T07:00:00+00:00"
  printf 'The yard ledger\n' > ledger.md
  git add ledger.md
  git commit -q -m "yard: open the books"
  export GIT_AUTHOR_DATE="2026-09-02T07:00:00+00:00"
  export GIT_COMMITTER_DATE="2026-09-02T07:00:00+00:00"
  printf 'entry 1\n' >> ledger.md
  git add ledger.md
  git commit -q -m "yard: entry 1"
  git tag -a v1 -m "first week"
  export GIT_AUTHOR_DATE="2026-09-03T07:00:00+00:00"
  export GIT_COMMITTER_DATE="2026-09-03T07:00:00+00:00"
  git switch -q -c specials
  printf 'rye\n' > specials.md
  git add specials.md
  git commit -q -m "yard: the specials board"
  git switch -q main
  git push -q "$SRV/yard.git" main specials v1
  cd "$V2_DIR"
  rm -rf seed
  git clone -q "$SRV/yard.git" work
  git -C work config set --local user.name "Day Baker"
  git -C work config set --local user.email "day@yard.example"
  git clone -q "$SRV/yard.git" ahead
  export GIT_AUTHOR_DATE="2026-09-04T07:00:00+00:00"
  export GIT_COMMITTER_DATE="2026-09-04T07:00:00+00:00"
  cd "$V2_DIR/ahead"
  printf 'entry 2\n' >> ledger.md
  git add ledger.md
  git commit -q -m "yard: entry 2"
  git push -q origin main
  cd "$V2_DIR"
  rm -rf ahead
fi

if ! ss -ltn | grep -q ":$V2_PORT "; then
  git daemon --detach --reuseaddr --pid-file="$V2_DIR/daemon.pid" \
    --listen=127.0.0.1 --port="$V2_PORT" --base-path="$SRV" \
    --export-all --informative-errors
  until ss -ltn | grep -q ":$V2_PORT "; do :; done
fi
