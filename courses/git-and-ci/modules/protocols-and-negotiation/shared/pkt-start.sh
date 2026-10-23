set -eu

: "${PKT_DIR:=/home/learner/lab/protocols-and-negotiation/pkt}"
: "${PKT_PORT:=9420}"

SRV="$PKT_DIR/srv"

if [ ! -d "$PKT_DIR" ]; then
  mkdir -p "$SRV"
  git init -q --bare -b main "$SRV/yard.git"
  git init -q -b main "$PKT_DIR/seed"
  cd "$PKT_DIR/seed"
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
  cd "$PKT_DIR"
  rm -rf seed
  git clone -q "$SRV/yard.git" work
  git -C work config set --local user.name "Day Baker"
  git -C work config set --local user.email "day@yard.example"
fi

if ! ss -ltn | grep -q ":$PKT_PORT "; then
  git daemon --detach --reuseaddr --pid-file="$PKT_DIR/daemon.pid" \
    --listen=127.0.0.1 --port="$PKT_PORT" --base-path="$SRV" \
    --export-all --informative-errors
  until ss -ltn | grep -q ":$PKT_PORT "; do :; done
fi
