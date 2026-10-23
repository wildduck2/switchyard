# A server and a history with enough shape to see where a shallow clone stops.
# SHAL_DIR is the learner's working folder. It holds src, a repository of twelve commits made on
# twelve consecutive days, with two tags and a side branch that was merged back; and yard.git, a
# bare copy of it standing in for a server.
# The dates matter: --shallow-since cuts by date, so the commits are a day apart and the cut falls
# in a predictable place. The merge matters too, because depth is counted along every parent.
# Nothing here goes near a network: both repositories are directories on this machine, reached
# through a file:// URL.
# Commits have fixed dates, identities and content, so every hash is the same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${SHAL_DIR:=/home/learner/lab/sparse-and-partial/shallow}"
if [ -d "$SHAL_DIR" ]; then
  exit 0
fi

mkdir -p "$SHAL_DIR"
cd "$SHAL_DIR"
git init -q -b main src
cd "$SHAL_DIR/src"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

# $1 is the day in September, $2 the message.
on() {
  git add -A
  GIT_AUTHOR_DATE="2026-09-$1T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-$1T07:00:00+00:00" \
    git commit -q -m "$2"
}

printf '%s\n' 'The yard book.' > README.md
on 01 'book: start the yard book'

mkdir yard
printf '%s\n' 'The yard opens at five.' > yard/open.md
printf '%s\n' 'The gate is locked at nine.' > yard/gate.md
on 02 'yard: opening and locking'

mkdir bakery
printf '%s\n' 'The ovens are lit at four.' > bakery/ovens.md
printf '%s\n' 'The flour comes on Tuesday.' > bakery/flour.md
on 03 'bakery: ovens and flour'
git tag -a v1 -m 'the first season' \
  --cleanup=verbatim 2>/dev/null || git tag v1

printf '%s\n' 'The compost goes out on Thursday.' >> yard/open.md
on 04 'yard: note the compost day'

printf '%s\n' 'The second oven is lit at six.' >> bakery/ovens.md
on 05 'bakery: note the second oven'

mkdir docs
printf '%s\n' 'How the yard is run.' > docs/handbook.md
on 06 'docs: start the handbook'

printf '%s\n' 'The hose is on the south wall.' >> yard/gate.md
on 07 'yard: note the hose'

printf '%s\n' 'Two hundred loaves a day.' > docs/numbers.md
on 08 'docs: the numbers'
git tag v2

git switch -q -c nightwork 'HEAD~2'
printf '%s\n' 'The night bread goes in at one.' > bakery/night.md
on 07 'night: the bread timings'
printf '%s\n' 'The second shift starts at three.' >> bakery/night.md
on 08 'night: the second shift'

git switch -q main
GIT_AUTHOR_DATE='2026-09-09T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-09T07:00:00+00:00' \
  git merge -q --no-ff -m 'book: bring in the night work' nightwork

mkdir tools
printf '%s\n' '#!/bin/sh' 'echo sweeping the yard' > tools/sweep.sh
chmod 755 tools/sweep.sh
on 10 'tools: sweeping'

printf '%s\n' 'Day on Monday, night on Friday.' > docs/rota.md
on 11 'docs: the rota'

printf '%s\n' 'The gate code changes every spring.' >> docs/handbook.md
on 12 'yard: the gate code'

cd "$SHAL_DIR"
git clone -q --bare src yard.git
