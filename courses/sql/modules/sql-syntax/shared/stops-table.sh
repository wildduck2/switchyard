# The four stops of the lesson on rows and arrays, rebuilt from scratch: two tags, one tag, an
# empty array and a null one, so that an empty array and a missing array can be told apart.
set -eu
d=/home/learner/lab/sql-syntax/arrays
mkdir -p "$d"
rm -f "$d"/*.txt
psql -q -c "DROP TABLE IF EXISTS stops" \
  -c "CREATE TABLE stops (id int PRIMARY KEY, label text NOT NULL, tags text[], n int)" \
  -c "INSERT INTO stops VALUES (1, 'north', ARRAY['bus', 'tram'], 4), (2, 'south', ARRAY['bus'], 9), (3, 'east', '{}', NULL), (4, 'west', NULL, 16)"
