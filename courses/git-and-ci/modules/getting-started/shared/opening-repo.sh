# A repository with three commits, one file per commit, for the tasks that read history.
#
# It leaves an existing one alone, so a task can build on the repository the task before it made
# and still work on its own if that one was never run. The identity is set with --local, so a
# learner who has not set a name yet still gets commits, and their own --global setting, when they
# have one, is not touched.
set -eu
L=/home/learner/lab/getting-started/what-version-control-is
mkdir -p "$L"
cd "$L"
if git -C opening rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
rm -rf opening
mkdir opening
cd opening
git init -b main -q
git config set --local user.name "Hillside Bakery"
git config set --local user.email "bakery@example.com"
echo "Hillside Bakery" > about.txt
git add about.txt
git commit -q -m "Say who we are"
echo "seven until two" > hours.txt
git add hours.txt
git commit -q -m "Publish the opening hours"
echo "Sourdough, rye" > menu.txt
git add menu.txt
git commit -q -m "List what we bake"
