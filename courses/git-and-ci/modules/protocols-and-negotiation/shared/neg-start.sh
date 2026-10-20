set -eu

: "${NEG_DIR:=/home/learner/lab/protocols-and-negotiation/negotiate}"

if [ -d "$NEG_DIR" ]; then exit 0; fi

mkdir -p "$NEG_DIR/srv"
cd "$NEG_DIR"
git init -q --bare -b main srv/yard.git
git init -q -b main seed
cd seed

export GIT_AUTHOR_NAME="Day Baker" GIT_AUTHOR_EMAIL="day@yard.example"
export GIT_COMMITTER_NAME="Day Baker" GIT_COMMITTER_EMAIL="day@yard.example"

n=1
while [ "$n" -le 40 ]; do
  export GIT_AUTHOR_DATE="2026-09-01T07:00:$(printf '%02d' "$n")+00:00"
  export GIT_COMMITTER_DATE="$GIT_AUTHOR_DATE"
  printf 'entry %d\n' "$n" >> ledger.md
  git add ledger.md
  git commit -q -m "yard: entry $n"
  if [ "$n" = 10 ]; then git branch east; fi
  if [ "$n" = 25 ]; then git branch west; fi
  n=$((n + 1))
done

for b in east west; do
  git switch -q "$b"
  k=1
  while [ "$k" -le 3 ]; do
    export GIT_AUTHOR_DATE="2026-09-02T07:00:0$k+00:00"
    export GIT_COMMITTER_DATE="$GIT_AUTHOR_DATE"
    printf '%s %d\n' "$b" "$k" >> "$b.md"
    git add "$b.md"
    git commit -q -m "yard: $b $k"
    k=$((k + 1))
  done
done

git switch -q main
git push -q "$NEG_DIR/srv/yard.git" main east west
cd "$NEG_DIR"
rm -rf seed

git clone -q srv/yard.git base
git clone -q srv/yard.git ahead
cd "$NEG_DIR/ahead"
k=1
while [ "$k" -le 2 ]; do
  export GIT_AUTHOR_DATE="2026-09-05T07:00:0$k+00:00"
  export GIT_COMMITTER_DATE="$GIT_AUTHOR_DATE"
  printf 'late %d\n' "$k" >> ledger.md
  git add ledger.md
  git commit -q -m "yard: late $k"
  k=$((k + 1))
done
git push -q origin main
cd "$NEG_DIR"
rm -rf ahead
