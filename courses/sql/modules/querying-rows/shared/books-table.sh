# The five books the tasks in this module ask questions of, rebuilt from scratch with the nulls
# where the lessons expect them. One book has no author and no page count, so that an expression
# over it and a filter on it both have something to say. The caller sets $d to the task's folder.
set -eu
mkdir -p "$d"
rm -f "$d"/*.txt "$d"/*.sql
psql -q -c "DROP VIEW IF EXISTS everything" \
  -c "DROP TABLE IF EXISTS books_copy" \
  -c "DROP TABLE IF EXISTS books CASCADE" \
  -c "CREATE TABLE books (id int PRIMARY KEY, title text NOT NULL, author text, year int, pages int, price numeric(6,2))" \
  -c "INSERT INTO books VALUES (1,'Dune','Herbert',1965,412,14.99),(2,'Solaris','Lem',1961,204,9.50),(3,'The Left Hand of Darkness','Le Guin',1969,304,12.00),(4,'Anthology',NULL,1970,NULL,7.25),(5,'Roadside Picnic','Strugatsky',1972,224,11.75)"
