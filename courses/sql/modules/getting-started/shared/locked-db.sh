# A one-row SQLite database and a script that holds its write lock for four seconds, so the
# learner can meet SQLITE_BUSY and then wait it out. Rebuilt each time, so the counter starts at 1.
set -eu
d=/home/learner/lab/getting-started/client-or-server
mkdir -p "$d"
cd "$d"
rm -f locked.db busy.txt
sqlite3 locked.db "CREATE TABLE counter (id INTEGER PRIMARY KEY, n INTEGER NOT NULL) STRICT; INSERT INTO counter VALUES (1, 1)"
cat > hold.sh <<'EOF'
# holds a write transaction on locked.db open for four seconds, and changes nothing
cd "$(dirname "$0")"
python3 -c "import sqlite3, time; c = sqlite3.connect('locked.db', isolation_level=None); c.execute('BEGIN IMMEDIATE'); time.sleep(4); c.execute('COMMIT')"
EOF
