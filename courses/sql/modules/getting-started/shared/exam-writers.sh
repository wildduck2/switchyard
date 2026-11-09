# Both halves of the two-writers task: a SQLite database whose counter starts at 1 with a script
# that holds its write lock for four seconds, and a PostgreSQL table of two rows at zero with a
# file that holds a transaction on the first of them for six seconds. Rebuilt on every setup.
set -eu
d=/home/learner/lab/exam-writers
mkdir -p "$d"
cd "$d"
rm -f locked.db busy.txt busy-status.txt
sqlite3 locked.db "CREATE TABLE counter (id INTEGER PRIMARY KEY, n INTEGER NOT NULL) STRICT; INSERT INTO counter VALUES (1, 1)"
cat > hold.sh <<'EOF'
# holds a write transaction on locked.db open for four seconds, and changes nothing
cd "$(dirname "$0")"
python3 -c "import sqlite3, time; c = sqlite3.connect('locked.db', isolation_level=None); c.execute('BEGIN IMMEDIATE'); time.sleep(4); c.execute('COMMIT')"
EOF
printf 'BEGIN;\nUPDATE pairs SET n = n + 1 WHERE id = 1;\nSELECT pg_sleep(6);\nCOMMIT;\n' > hold.sql
psql -q -c "DROP TABLE IF EXISTS pairs" \
  -c "CREATE TABLE pairs (id int PRIMARY KEY, n int NOT NULL)" \
  -c "INSERT INTO pairs VALUES (1, 0), (2, 0)"
