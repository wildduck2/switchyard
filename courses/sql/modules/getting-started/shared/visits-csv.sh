# Five records in a comma-separated file, the shape of a day's exported log. The learner turns them
# into a table; the file itself is never edited, so a task can be redone from a clean start.
set -eu
d=/home/learner/lab/getting-started/what-a-relational-database-is
mkdir -p "$d"
cat > "$d/visits.csv" <<'EOF'
id,city,day,minutes
1,Cairo,2026-03-01,34
2,Lagos,2026-03-01,12
3,Cairo,2026-03-02,51
4,Nairobi,2026-03-02,7
5,Lagos,2026-03-03,23
EOF
rm -f "$d/visits.db"
