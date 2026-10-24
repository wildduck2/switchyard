# The seven loans the tasks on DISTINCT ask questions of. Two members, three books and three
# shelves, with every column repeating and two rows whose member is missing, so that a count of
# the rows, a count of the values and a count of the distinct values are three different numbers.
# The caller sets $d to the task's folder before including this.
set -eu
mkdir -p "$d"
rm -f "$d"/*.txt "$d"/*.sql
psql -q -c "DROP TABLE IF EXISTS loans" \
  -c "CREATE TABLE loans (id int PRIMARY KEY, book_id int NOT NULL, member text, shelf text)" \
  -c "INSERT INTO loans VALUES (1,1,'ana','A'),(2,1,'ben','A'),(3,2,'ana','B'),(4,3,NULL,'B'),(5,2,'ana',NULL),(6,3,NULL,'A'),(7,1,'ben','A')"
