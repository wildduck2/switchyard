# The ten visits this module queries, in the learner's own database. Two rows have no minutes,
# which is what the lessons on NULL need. Dropped and rebuilt, so a task can be redone.
set -eu
mkdir -p /home/learner/lab/getting-started/your-first-queries
psql -q -c "DROP TABLE IF EXISTS visits" -c "CREATE TABLE visits (id integer PRIMARY KEY, city text NOT NULL, country text NOT NULL, day date NOT NULL, minutes integer)" -c "INSERT INTO visits VALUES (1, 'Cairo', 'EG', '2026-03-01', 34), (2, 'Lagos', 'NG', '2026-03-01', 12), (3, 'Cairo', 'EG', '2026-03-02', 51), (4, 'Nairobi', 'KE', '2026-03-02', 7), (5, 'Lagos', 'NG', '2026-03-03', 23), (6, 'Tunis', 'TN', '2026-03-03', 44), (7, 'Cairo', 'EG', '2026-03-04', 8), (8, 'Accra', 'GH', '2026-03-04', NULL), (9, 'Nairobi', 'KE', '2026-03-05', 19), (10, 'Lagos', 'NG', '2026-03-05', NULL)"
