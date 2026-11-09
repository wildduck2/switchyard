# Five thousand rows with a btree index on the text column, so that the learner can watch the
# planner refuse to use it for a leading wildcard and then take a trigram index instead. The
# bodies contain the word the task searches for in about one row in sixteen, as md5 output does.
set -eu
mkdir -p /home/learner/lab/getting-started/when-not-to-use-sql
psql -q -c "DROP TABLE IF EXISTS docs" \
  -c "CREATE TABLE docs (id int PRIMARY KEY, body text NOT NULL)" \
  -c "INSERT INTO docs SELECT g, 'document ' || g || ' ' || md5(g::text) || md5((g * 7)::text) FROM generate_series(1, 5000) g" \
  -c "CREATE INDEX docs_body_idx ON docs (body)" \
  -c "ANALYZE docs"
