# Five words and their counts, for the task that lays out one statement over several lines. The
# words are chosen so that the lower-case a ones are a strict subset: Alpha is capitalised on
# purpose, so that a pattern of 'A%' and one of 'a%' give different totals.
set -eu
d=/home/learner/lab/sql-syntax/comments
mkdir -p "$d"
rm -f "$d"/report.sql "$d"/answer.txt
psql -q -c "DROP TABLE IF EXISTS tokens" \
  -c "CREATE TABLE tokens (id int PRIMARY KEY, word text NOT NULL, n int NOT NULL)" \
  -c "INSERT INTO tokens VALUES (1, 'alpha', 12), (2, 'ampersand', 21), (3, 'Alpha', 7), (4, 'bravo', 5), (5, 'charlie', 3)"
