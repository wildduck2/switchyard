# A project's hosting metadata, beside the repository it talks about.
# META_DIR is the learner's working folder; it holds the clone in work. The service's side lives
# under /srv/git/<the last part of META_DIR>: yard.git is the repository, and issues.json,
# discussions.json, releases.json and labels.json are what the service knows that no repository
# holds. The commits carry trailers naming the issues they close, and one of them names an issue the
# service has never heard of.
# META_SHAPE decides whether the repository already carries notes:
#   plain    no notes anywhere
#   noted    the repository has two notes on refs/notes/commits, which a clone does not copy
# The commits, the tag and the notes have fixed dates and identities, so their hashes are the same
# for everybody. An existing working folder is left alone, so pressing the setup button twice cannot
# rebuild a repository under a solution.
set -eu
: "${META_DIR:=/home/learner/lab/hosted-project-workflows/meta}"
: "${META_SHAPE:=plain}"
SRV="/srv/git/$(basename "$META_DIR")"
if [ -d "$META_DIR" ]; then
  exit 0
fi

sudo mkdir -p /srv/git
sudo rm -rf "$SRV"
sudo mkdir -p "$SRV"
sudo chown learner:learner "$SRV"
git init -q --bare -b main "$SRV/yard.git"

mkdir -p "$META_DIR"
cd "$META_DIR"
git init -q -b main seed
cd "$META_DIR/seed"

commit_as() {
  # commit_as <who> <date> <message file>
  case "$1" in
    day) name='Day Baker'; email=day@yard.example ;;
    *) name='Night Baker'; email=night@yard.example ;;
  esac
  GIT_AUTHOR_NAME="$name" GIT_AUTHOR_EMAIL="$email" \
    GIT_COMMITTER_NAME="$name" GIT_COMMITTER_EMAIL="$email" \
    GIT_AUTHOR_DATE="$2T07:00:00+00:00" GIT_COMMITTER_DATE="$2T07:00:00+00:00" \
    git commit -q -a -F "$3"
}

printf 'The yard opens at five.\n' > yard.md
git add yard.md
printf 'Start the yard book\n' > ../msg
commit_as day 2026-09-20 ../msg

printf 'Deck oven: 40 minutes\n' > oven.md
git add oven.md
printf '%s\n' \
  'Add the oven list' \
  '' \
  'The oven times were on a card by the door and nowhere else.' \
  '' \
  'Fixes: #4' \
  'Reviewed-by: Night Baker <night@yard.example>' \
  > ../msg
commit_as day 2026-09-21 ../msg

printf 'The yard opens at five.\nThe gate is locked at nine.\n' > yard.md
printf '%s\n' \
  'Note the gate hour' \
  '' \
  'Fixes: #7' \
  'Reviewed-by: Day Baker <day@yard.example>' \
  > ../msg
commit_as night 2026-09-22 ../msg

printf 'Compost goes out on Thursday.\n' > compost.md
git add compost.md
printf '%s\n' \
  'Correct the compost day' \
  '' \
  'It was written as Tuesday on the old board.' \
  '' \
  'Fixes: #9' \
  'Co-authored-by: Market Helper <market@yard.example>' \
  > ../msg
commit_as day 2026-09-23 ../msg

GIT_COMMITTER_NAME='Day Baker' GIT_COMMITTER_EMAIL=day@yard.example \
  GIT_COMMITTER_DATE='2026-09-23T08:00:00+00:00' \
  git tag -a v1 -m 'The first printed book'

printf 'Deck oven: 40 minutes\nRack oven: 25 minutes\n' > oven.md
printf '%s\n' \
  'Tidy the oven list' \
  '' \
  'Refs: #4' \
  > ../msg
commit_as night 2026-09-24 ../msg

printf 'Deck oven: 40 minutes\nRack oven: 25 minutes\nSteam: 3 seconds\n' > oven.md
printf '%s\n' \
  'Note the steam setting' \
  '' \
  'Fixes: #12' \
  > ../msg
commit_as day 2026-09-25 ../msg

rm -f ../msg

if [ "$META_SHAPE" = noted ]; then
  note_as() {
    GIT_AUTHOR_NAME='Day Baker' GIT_AUTHOR_EMAIL=day@yard.example \
      GIT_COMMITTER_NAME='Day Baker' GIT_COMMITTER_EMAIL=day@yard.example \
      GIT_AUTHOR_DATE="$1T09:00:00+00:00" GIT_COMMITTER_DATE="$1T09:00:00+00:00" \
      git notes add -m "$2" "$3"
  }
  note_as 2026-09-21 'Printed on the Monday board.' "$(git rev-parse HEAD~4)"
  note_as 2026-09-23 'Checked against the market helper notebook in the Tuesday meeting.' "$(git rev-parse v1^{commit})"
fi

git push -q "$SRV/yard.git" main v1
if [ "$META_SHAPE" = noted ]; then
  git push -q "$SRV/yard.git" 'refs/notes/*:refs/notes/*'
fi

cd "$META_DIR"
rm -rf seed

printf '%s\n' \
  '{' \
  '  "repository": "yard",' \
  '  "issues": [' \
  '    {' \
  '      "number": 4,' \
  '      "title": "The oven times are not written down",' \
  '      "state": "closed",' \
  '      "author": "market-helper",' \
  '      "labels": ["book"]' \
  '    },' \
  '    {' \
  '      "number": 7,' \
  '      "title": "When is the gate locked?",' \
  '      "state": "closed",' \
  '      "author": "night-baker",' \
  '      "labels": ["book", "question"]' \
  '    },' \
  '    {' \
  '      "number": 9,' \
  '      "title": "Compost day is wrong on the board",' \
  '      "state": "closed",' \
  '      "author": "day-baker",' \
  '      "labels": ["book"]' \
  '    },' \
  '    {' \
  '      "number": 11,' \
  '      "title": "Nobody knows who holds the spare key",' \
  '      "state": "open",' \
  '      "author": "oven-fitter",' \
  '      "labels": ["question"]' \
  '    }' \
  '  ]' \
  '}' \
  > "$SRV/issues.json"

printf '%s\n' \
  '{' \
  '  "discussions": [' \
  '    {' \
  '      "number": 2,' \
  '      "category": "ideas",' \
  '      "title": "Should the yard book live in the repository at all?",' \
  '      "author": "oven-fitter",' \
  '      "replies": 6' \
  '    },' \
  '    {' \
  '      "number": 5,' \
  '      "category": "questions",' \
  '      "title": "Who prints the board on Mondays?",' \
  '      "author": "market-helper",' \
  '      "replies": 2' \
  '    }' \
  '  ]' \
  '}' \
  > "$SRV/discussions.json"

printf '%s\n' \
  '{' \
  '  "releases": [' \
  '    {' \
  '      "tag": "v1",' \
  '      "name": "The first printed book",' \
  '      "published_at": "2026-09-23T10:00:00Z",' \
  '      "body": "The yard book, the oven list and the compost day, printed and pinned by the door.",' \
  '      "assets": [' \
  '        { "name": "yard-book-v1.pdf", "size": 18422 }' \
  '      ]' \
  '    }' \
  '  ]' \
  '}' \
  > "$SRV/releases.json"

printf '%s\n' \
  '{' \
  '  "labels": [' \
  '    { "name": "book", "description": "the printed yard book" },' \
  '    { "name": "question", "description": "somebody needs an answer" },' \
  '    { "name": "chore", "description": "work nobody will notice" }' \
  '  ]' \
  '}' \
  > "$SRV/labels.json"

cd "$META_DIR"
git clone -q "$SRV/yard.git" work
cd "$META_DIR/work"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example
