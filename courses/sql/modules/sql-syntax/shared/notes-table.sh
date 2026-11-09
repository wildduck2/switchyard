# An empty table for the four-bodies task, and an empty folder beside it. The table is created
# rather than filled, because what the task is graded on is the four strings the learner writes.
set -eu
d=/home/learner/lab/sql-syntax/constants
mkdir -p "$d"
rm -f "$d"/lengths.txt
psql -q -c "DROP TABLE IF EXISTS notes" \
  -c "CREATE TABLE notes (id int PRIMARY KEY, body text NOT NULL)"
