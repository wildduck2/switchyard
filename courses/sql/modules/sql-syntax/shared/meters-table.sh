# Four meters for the guarded-division task: one null and one zero, so that an unguarded
# 100 / n fails and a filtered answer is short of rows.
set -eu
d=/home/learner/lab/sql-syntax/guarded
mkdir -p "$d"
rm -f "$d"/rate.sql "$d"/banded.txt "$d"/distinct.txt
psql -q -c "DROP TABLE IF EXISTS meters" \
  -c "CREATE TABLE meters (id int PRIMARY KEY, label text NOT NULL, n int)" \
  -c "INSERT INTO meters VALUES (1, 'north', 4), (2, 'south', NULL), (3, 'east', 0), (4, 'west', 16)"
