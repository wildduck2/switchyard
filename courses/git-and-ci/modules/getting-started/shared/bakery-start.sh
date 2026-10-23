# One committed menu and one committed hours file. BAKERY_START chooses the repository;
# BAKERY_STAGE_RYE=1 prepares a staged edit for the unstaging exercise. Existing repositories
# are left alone, so pressing setup twice cannot erase a solution or append a second rye line.
# A local identity makes the fixture and later learner commits independent of global settings.
set -eu
: "${BAKERY_START:=/home/learner/lab/getting-started/a-first-repository/source}"
: "${BAKERY_STAGE_RYE:=0}"
if git -C "$BAKERY_START" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$BAKERY_START"
cd "$BAKERY_START"
git init -b main -q
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com
printf 'sourdough\n' > menu.txt
printf 'seven until two\n' > hours.txt
git add menu.txt hours.txt
git commit -q -m 'Open the bakery'
if [ "$BAKERY_STAGE_RYE" = 1 ]; then
  printf 'rye\n' >> menu.txt
  git add menu.txt
fi
