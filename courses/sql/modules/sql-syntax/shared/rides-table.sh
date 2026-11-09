# The six rides the tasks on evaluation order and on comments ask questions of. Three cities, one
# with three rides and one ride under ten minutes, so that filtering before the grouping and after
# it give different numbers. The caller sets $d to the task's folder before including this.
set -eu
mkdir -p "$d"
rm -f "$d"/*.txt "$d"/*.sql
psql -q -c "DROP TABLE IF EXISTS rides CASCADE" \
  -c "CREATE TABLE rides (id int PRIMARY KEY, city text NOT NULL, minutes int, fare numeric(6,2))" \
  -c "INSERT INTO rides VALUES (1,'Rabat',12,30.50),(2,'Rabat',40,95.00),(3,'Fes',8,18.25),(4,'Fes',55,120.00),(5,'Fes',22,52.75),(6,'Tanger',31,70.00)"
