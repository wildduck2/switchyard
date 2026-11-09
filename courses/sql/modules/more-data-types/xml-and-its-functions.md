---
id: xml-and-its-functions
title: XML
summary: "A text type that refuses a document that is not well formed, the setting that decides whether a fragment counts, a type with no equals sign, functions that build XML from rows and escape it on the way, XPath that answers in XML, and xmltable, which turns a document into the rows a query wants."
minutes: 35
objectives:
  - Store XML in the xml type, and read the error for input that is not well formed
  - Tell a document from content, and say which one a cast accepts
  - Explain why xml values cannot be compared, grouped or indexed directly
  - Build XML from rows with xmlelement, xmlattributes, xmlforest and xmlagg
  - Query a document with xpath, xpath_exists and xmlexists, including namespaces
  - Turn a document into rows with xmltable, and know why its text comes back unescaped
  - Index a value inside a document, and say what MySQL and SQLite offer instead
sources:
  - title: "PostgreSQL XML type"
    url: https://www.postgresql.org/docs/18/datatype-xml.html
  - title: "PostgreSQL XML functions"
    url: https://www.postgresql.org/docs/18/functions-xml.html
resources:
  - title: "XML Path Language (XPath) Version 1.0"
    url: https://www.w3.org/TR/1999/REC-xpath-19991116/
    kind: reference
    note: "The path language PostgreSQL implements, through libxml2; later XPath versions and XQuery are not supported."
  - title: "MySQL XML functions"
    url: https://dev.mysql.com/doc/refman/8.4/en/xml-functions.html
    kind: reference
    note: "ExtractValue and UpdateXML, which work on text and return a warning and NULL for XML that does not parse."
---

## A text type that checks its input

```console runnable
$ psql -tAc "SELECT '<a>1</a>'::xml, pg_typeof('<a>1</a>'::xml), 'plain text'::xml, '<a/><b/>'::xml"
<a>1</a>|xml|plain text|<a/><b/>
```

The `xml` type holds XML as text, and what it adds over `text` is a check on the way in. All four values pass it: an element, plain text, which is valid XML content with no markup in it, and two elements side by side.

```console runnable
$ psql -tAc "SELECT '<a>1'::xml"
ERROR:  invalid XML content
LINE 1: SELECT '<a>1'::xml
               ^
DETAIL:  line 1: Premature end of data in tag a line 1
<a>1
    ^

$ psql -tAc "SELECT '<a>1</b>'::xml"
ERROR:  invalid XML content
LINE 1: SELECT '<a>1</b>'::xml
               ^
DETAIL:  line 1: Opening and ending tag mismatch: a line 1 and b
<a>1</b>
        ^
```

An unclosed element and a closing tag that does not match are refused. The DETAIL comes from libxml2, the XML library PostgreSQL uses, and it ends with the offending line and a caret under the point where parsing gave up, which for a long document is the part of the message that finds the problem.

```console runnable
$ psql -tAc "SELECT pg_column_size('<order id=\"1\"><customer>ana</customer></order>'::xml), octet_length('<order id=\"1\"><customer>ana</customer></order>')"
50|46
```

The stored value is the text and a four-byte header, nothing more. There is no parsed form kept on disk, so every function that looks inside a document parses it again, on every row, every time.

## Documents and content

```console runnable
$ psql -tAc "SHOW xmloption"
content

$ psql -tAc "SELECT XMLPARSE (DOCUMENT '<a>1</a>'), XMLPARSE (CONTENT 'x<b/>y')"
<a>1</a>|x<b/>y

$ psql -tAc "SELECT XMLPARSE (DOCUMENT 'x<b/>y')"
ERROR:  invalid XML document
DETAIL:  line 1: Start tag expected, '<' not found
x<b/>y
^
```

XML distinguishes a document, which has exactly one root element, from content, which is anything that could appear inside an element: text, several elements, a mix. `XMLPARSE` says which one it expects, and text with an element in the middle is fine as content and refused as a document. A plain cast to `xml` follows the `xmloption` setting, and its default, `content`, is why the two side-by-side elements earlier were accepted.

```console runnable
$ psql -tAc "SET xmloption = document; SELECT 'x<b/>y'::xml"
SET
ERROR:  invalid XML document
LINE 1: SET xmloption = document; SELECT 'x<b/>y'::xml
                                         ^
DETAIL:  line 1: Start tag expected, '<' not found
x<b/>y
^
```

With the setting changed for the session, the same cast is refused. A column that must hold whole documents is better served by a check than by relying on every session's setting.

```console runnable
$ psql -tAc "SELECT '<a/>'::xml IS DOCUMENT, '<a/><b/>'::xml IS DOCUMENT, 'text'::xml IS DOCUMENT"
t|f|f

$ psql -tAc "SELECT xml_is_well_formed('<a>1</a>'), xml_is_well_formed('<a>1'), xml_is_well_formed_document('<a/><b/>'), xml_is_well_formed_content('<a/><b/>')"
t|f|f|t
```

`IS DOCUMENT` asks whether a value has a single root, and it is the check to put on such a column: `CHECK (doc IS DOCUMENT)`. The `xml_is_well_formed` functions test text without raising an error, which is how to find the bad rows in a text column before converting it. The plain form follows `xmloption`, and the other two say which kind they test.

## No equals sign

```console runnable
$ psql -tAc "SELECT '<a/>'::xml = '<a/>'::xml"
ERROR:  operator does not exist: xml = xml
LINE 1: SELECT '<a/>'::xml = '<a/>'::xml
                           ^
HINT:  No operator matches the given name and argument types. You might need to add explicit type casts.

$ psql -tAc "SELECT '<a/>'::xml::text = '<a/>'::xml::text, '<a />'::xml::text, '<a></a>'::xml::text"
t|<a />|<a></a>
```

There is no comparison operator for `xml` at all. Two documents can mean the same thing and be written differently, with attributes in another order, a space before a slash, an empty element written in two ways, and deciding whether they are equal would need a canonical form that the type does not compute. The value keeps exactly the text it was given, which the second query shows: `<a />`, `<a/>` and `<a></a>` are three spellings of one element, and as text they are three different strings. Comparing the text compares spelling, not meaning. Without an equality operator, an `xml` column cannot be grouped, deduplicated, joined on or indexed as it stands.

## Building XML from rows

```console runnable
$ psql -tAc "SELECT xmlelement(name item, xmlattributes(1 AS id, 'A1' AS sku), 'Widget')"
<item id="1" sku="A1">Widget</item>

$ psql -tAc "SELECT xmlelement(name note, 'a < b & c'), xmlforest(1 AS qty, 9.5 AS price), xmlconcat('<a/>'::xml, '<b/>'::xml), xmlcomment('hi')"
<note>a &lt; b &amp; c</note>|<qty>1</qty><price>9.5</price>|<a/><b/>|<!--hi-->
```

The constructor functions build XML from values and take care of the escaping. `xmlelement` makes one element, with `name` giving its tag, `xmlattributes` its attributes, and the remaining arguments its content. Text content is escaped, so `<` and `&` become `&lt;` and `&amp;`, and the result is always well formed whatever the data held. `xmlforest` makes one element per argument, named by the alias. `xmlconcat` joins values, and `xmlcomment` writes a comment.

```console runnable
$ psql -tAc "SELECT xmlelement(name items, xmlagg(xmlelement(name i, g) ORDER BY g DESC)) FROM generate_series(1,3) g"
<items><i>3</i><i>2</i><i>1</i></items>

$ psql -tAc "SELECT xmlelement(name customers, xmlagg(xmlelement(name c, xmlattributes(id AS id), name) ORDER BY id)) FROM (VALUES (1,'ana'),(2,'ben')) v(id, name)"
<customers><c id="1">ana</c><c id="2">ben</c></customers>
```

`xmlagg` is an aggregate that concatenates one value per row, with an `ORDER BY` inside its parentheses for the order of the elements. Wrapping it in an outer `xmlelement` gives the root, and together they turn a query into a document.

```console runnable
$ psql -tAc "SELECT query_to_xml('SELECT 1 AS a, ''x'' AS b', false, false, '')"
<table xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">

<row>
  <a>1</a>
  <b>x</b>
</row>

</table>
```

`query_to_xml` does the same for a whole query in a fixed layout, a `row` element for each row and an element for each column, and `table_to_xml` does it for a table. The arguments after the query say whether nulls are written out, whether to return a fragment per row instead of one document, and which XML namespace to use.

## Reading it with XPath

```console runnable
$ psql -q -c "CREATE TABLE orders (id int, doc xml)" -c "INSERT INTO orders VALUES (1, '<order id=\"1\"><customer>ana</customer><item sku=\"A1\"><qty>2</qty><price>9.50</price></item><item sku=\"B2\"><qty>1</qty><price>20.00</price></item></order>'), (2, '<order id=\"2\"><customer>ben</customer><item sku=\"A1\"><qty>5</qty><price>9.50</price></item></order>')"

$ psql -tAc "SELECT id, xpath('/order/customer/text()', doc) FROM orders ORDER BY id"
1|{ana}
2|{ben}

$ psql -tAc "SELECT id, xpath('/order/item/@sku', doc), pg_typeof(xpath('/order/item/@sku', doc)) FROM orders ORDER BY id"
1|{A1,B2}|xml[]
2|{A1}|xml[]
```

Two orders, each a document with a customer and one or more items. `xpath` takes an XPath 1.0 expression and a document and returns every node the expression matches, as an array of `xml`: one customer name each, two item codes in the first order and one in the second. `text()` selects the text inside an element and `@sku` an attribute.

```console runnable
$ psql -tAc "SELECT id, (xpath('/order/customer/text()', doc))[1]::text, (xpath('count(/order/item)', doc))[1]::text::int FROM orders ORDER BY id"
1|ana|2
2|ben|1
```

To use a result as an ordinary value, take an element of the array and cast it: first to `text`, and from text to a number when it is one. An XPath expression can compute as well as select, and `count` returns the number of items, still wrapped in an array of `xml`.

```console runnable
$ psql -tAc "SELECT id FROM orders WHERE xpath_exists('/order/item[@sku=\"B2\"]', doc)"
1

$ psql -tAc "SELECT id FROM orders WHERE xmlexists('//item[qty > 3]' PASSING BY VALUE doc)"
2
```

`xpath_exists` asks whether an expression matches anything, which is the form for a `WHERE` clause: only the first order has an item `B2`. `xmlexists` is the SQL standard spelling of the same question, with the document given after `PASSING`. The square brackets in an expression are a condition on the nodes, so `//item[qty > 3]` is any item, at any depth, whose quantity is more than three.

```console runnable
$ psql -tAc "SELECT xpath('/order/item[1]', doc) FROM orders WHERE id = 1"
{"<item sku=\"A1\"><qty>2</qty><price>9.50</price></item>"}

$ psql -tAc "SELECT xpath('/order/nothing', doc) FROM orders WHERE id = 1"
{}

$ psql -tAc "SELECT xpath('sum(/order/item/qty)', doc), xpath('string(/order/@id)', doc), xpath('/order/@id = \"1\"', doc) FROM orders WHERE id = 1"
{3}|{1}|{true}
```

Selecting an element returns the element with everything inside it, a piece of XML, and the array output quotes it. A path that matches nothing gives an empty array rather than null. Expressions that compute return a one-element array whatever their type: a number, a string, or a boolean.

```console runnable
$ psql -tAc "SELECT xpath('/a/text()', '<a>x &amp; y</a>'::xml), (xpath('/a/text()', '<a>x &amp; y</a>'::xml))[1]::text, (xpath('string(/a)', '<a>x &amp; y</a>'::xml))[1]::text"
{"x &amp; y"}|x &amp; y|x &amp; y
```

Because `xpath` returns `xml`, text that contains an escaped character stays escaped, even after the cast to `text` and even through the XPath `string` function. The ampersand comes back as `&amp;`, which is correct XML and the wrong value. The next section has the function that gives it back as `&`.

```console runnable
$ psql -tAc "SELECT xpath('/x:root/x:v/text()', '<root xmlns=\"urn:demo\"><v>7</v></root>'::xml, ARRAY[ARRAY['x','urn:demo']])"
{7}

$ psql -tAc "SELECT xpath('/root/v/text()', '<root xmlns=\"urn:demo\"><v>7</v></root>'::xml)"
{}
```

A document with a namespace needs the namespace in the query. The third argument of `xpath` maps a prefix to the namespace, and the expression uses the prefix on every step. Without it, `/root/v` looks for elements in no namespace, finds none, and returns an empty array with no error, which is the usual way a namespaced document seems to contain nothing.

## Turning a document into rows

```console runnable
$ psql -tAc "SELECT o.id, x.* FROM orders o, xmltable('/order/item' PASSING o.doc COLUMNS n FOR ORDINALITY, sku text PATH '@sku', qty int PATH 'qty', price numeric PATH 'price', note text PATH 'note' DEFAULT 'none') x ORDER BY o.id, x.n"
1|1|A1|2|9.50|none
1|2|B2|1|20.00|none
2|1|A1|5|9.50|none
```

`xmltable` turns a document into a table. The first expression picks the nodes that become rows, here every item of every order. Each column then says where its value comes from, relative to that node, and what type it should be: `@sku` is the item's attribute, `qty` and `price` are child elements, cast to `int` and `numeric` on the way out. `FOR ORDINALITY` numbers the rows of each document from one, and `DEFAULT` gives the value when the path finds nothing, since no item has a note. With the table of orders on the left, the function runs once for each order, which is the lateral join pattern that set-returning functions use.

```console runnable
$ psql -tAc "SELECT x.sku, sum(x.qty * x.price) FROM orders o, xmltable('/order/item' PASSING o.doc COLUMNS sku text PATH '@sku', qty int PATH 'qty', price numeric PATH 'price') x GROUP BY x.sku ORDER BY x.sku"
A1|66.50
B2|20.00
```

Once the items are rows they are ordinary data, and the rest of SQL applies: the revenue per product across all the orders is a `GROUP BY` and a `sum`. This is the way to work with XML that arrives from elsewhere: shred it into rows with `xmltable`, and query the rows.

```console runnable
$ psql -tAc "SELECT x.* FROM xmltable('/order/item' PASSING ('<order id=\"7\"><item sku=\"A1\"/><item sku=\"B2\"/></order>'::xml) COLUMNS order_id int PATH '../@id', sku text PATH '@sku') x"
7|A1
7|B2

$ psql -tAc "SELECT v FROM xmltable('/a' PASSING ('<a>x &amp; y</a>'::xml) COLUMNS v text PATH 'text()') t"
x & y
```

A column path can climb: `../@id` is the `id` attribute of the item's parent, so every item row carries its order's number. The second query is the answer to the escaping problem: a column of type `text` gets the value of the node, unescaped, so the ampersand comes back as itself.

The parentheses around the document are needed when it is an expression such as a cast. `PASSING` accepts a column, as in the queries above, a parenthesised expression, or a typed literal such as `xml '<a/>'`, and a bare cast after it is a syntax error.

```console runnable
$ psql -tAc "SELECT q, q IS NULL FROM xmltable('/r/i' PASSING ('<r><i><q>1</q></i><i/></r>'::xml) COLUMNS q int PATH 'q') x"
1|f
|t

$ psql -tAc "SELECT x.* FROM xmltable('/r/i' PASSING ('<r><i><q>1</q></i><i/></r>'::xml) COLUMNS q int PATH 'q' NOT NULL) x"
ERROR:  null is not allowed in column "q"

$ psql -tAc "SELECT x.* FROM xmltable('/r/i' PASSING ('<r><i><q>abc</q></i></r>'::xml) COLUMNS q int PATH 'q') x"
ERROR:  invalid input syntax for type integer: "abc"
```

A path that finds nothing gives a null, as for the second item, which has no `q`. Marking the column `NOT NULL` turns that into an error, the way to insist that every row has the value. A value that does not fit the column's type is an error too, the same one a cast from text would raise.

## Pretty printing

```console runnable
$ psql -tAc "SELECT xmlserialize(DOCUMENT '<a><b>1</b></a>'::xml AS text INDENT)"
<a>
  <b>1</b>
</a>

$ psql -tAc "SELECT pg_typeof(xmlserialize(CONTENT '<a/>'::xml AS text))"
text
```

`xmlserialize` converts an `xml` value to text, and with `INDENT` it lays the elements out one per line, indented by depth. Without `INDENT` it is the same as a cast to text.

## Indexing a value inside

```console runnable
$ psql -c "CREATE INDEX orders_customer ON orders (((xpath('/order/customer/text()', doc))[1]::text))"
CREATE INDEX

$ psql -c "CREATE INDEX orders_doc ON orders (doc)"
ERROR:  data type xml has no default operator class for access method "btree"
HINT:  You must specify an operator class for the index or define a default operator class for the data type.
```

A whole `xml` column cannot be indexed, having no comparison to sort by, but a value extracted from it can. The expression index stores each order's customer as text, and a query whose `WHERE` clause repeats that expression exactly can use it, saving the parse of every document. Nothing updates a document in place either: changing a value inside means building the document again and storing all of it. When the data is queried and changed more than it is exchanged, it belongs in columns, or in `jsonb`, which has indexes and operators of its own.

## The other two engines

```console runnable
$ sqlite3 ":memory:" "SELECT typeof('<a>1</a>'), instr('<a>1</a>', '1');"
text|4
```

SQLite has no XML type and no XML functions. A document is text, and finding anything inside it is string searching.

```console runnable
$ mysql learner -N -B -e "SELECT ExtractValue('<a><b>1</b><b>2</b></a>', '/a/b'), ExtractValue('<a><b>1</b><b>2</b></a>', 'count(/a/b)'), ExtractValue('<a><b x=\"7\">1</b></a>', '/a/b/@x')"
1 2	2	7

$ mysql learner -N -B -e "SELECT UpdateXML('<a><b>1</b></a>', '/a/b', '<b>9</b>')"
<a><b>9</b></a>

$ mysql learner -N -B -e "SELECT ExtractValue('<a><b>1</a>', '/a/b'); SHOW WARNINGS"
NULL
Warning	1525	Incorrect XML value: 'parse error at line 1 pos 12: unexpected END-OF-INPUT'
```

MySQL has no XML type either, but it has two functions that apply XPath to text. `ExtractValue` returns the text of what matches, joining several matches with spaces, so the two `b` elements come back as `1 2`, a string that can no longer be told apart from one element containing a space. `UpdateXML` replaces the matched element and returns the new document, which is the in-place change PostgreSQL does not have. XML that does not parse is not an error: the result is `NULL` and a warning, which `SHOW WARNINGS` displays.

```quiz
id: xml-no-equality
question: Why can an xml column not be used in GROUP BY or a B-tree index?
options:
  - text: The type has no comparison operators, since two spellings of one document would need a canonical form to compare
    correct: true
  - Because xml values are stored parsed, and the parsed form cannot be sorted
  - Because GROUP BY needs a document, and the column may hold content
  - Because an xml value is too large for an index entry
explain: The value is the text as given, so comparing it as text compares spelling. An expression index on a value extracted with xpath and cast to text is the way to index part of a document.
```

```quiz
id: xml-escaped-text
question: A document holds <a>x &amp; y</a>. Which call returns the text x & y with a plain ampersand?
options:
  - text: xmltable with a text column whose path is text()
    correct: true
  - xpath of /a/text(), first element cast to text
  - xpath of string(/a), first element cast to text
  - XMLPARSE (CONTENT ...) of the document
explain: xpath always returns xml, so escaped characters stay escaped even after a cast. An xmltable column of type text receives the value of the node, unescaped.
```

```quiz
id: xml-content-or-document
question: With the default settings, why does the cast '<a/><b/>'::xml succeed?
options:
  - text: The cast parses its input as content, which may have several top-level elements, because xmloption defaults to content
    correct: true
  - Because the xml type does not check its input
  - Because the two elements are merged under one root
  - Because empty elements are not checked
explain: As a document it would be refused, having two roots. XMLPARSE (DOCUMENT ...) or a CHECK (doc IS DOCUMENT) insists on a single root whatever the session's setting.
```

```quiz
id: xml-namespace
question: A document's root declares xmlns="urn:demo". Why does xpath('/root/v', doc) return an empty array?
options:
  - text: The elements are in the namespace, and an unprefixed path looks for elements in no namespace
    correct: true
  - Because xpath cannot read documents with namespaces
  - Because the path needs // instead of /
  - Because the empty array means the document failed to parse
explain: Map a prefix to the namespace in the third argument of xpath, and use the prefix on every step of the path.
```

```mistakes
- **Comparing or grouping xml values.** There is no operator; cast to text compares spelling only, so extract the values you compare.
- **Trusting the default to keep out fragments.** A cast accepts content; check IS DOCUMENT on a column of whole documents.
- **Reading text values with xpath.** Escaped characters stay escaped; xmltable with a text column gives the real value.
- **Forgetting the array.** xpath returns xml[]; take an element and cast it before comparing.
- **Querying a namespaced document without the namespace.** The result is an empty array, not an error.
- **Writing PASSING with a bare cast.** Parenthesise the expression, or use a typed literal.
- **Parsing the same documents in every query.** Each call parses again; shred the documents into rows or index the extracted value.
- **Keeping data you query and update as XML.** Nothing changes a document in place; columns or jsonb fit that work.
- **Treating MySQL ExtractValue results as values.** Several matches are joined with spaces, and bad XML gives NULL with a warning.
```

## Practice

```task
id: xml-the-type-that-checks
title: The type that checks
goal: |
  The button below empties the working folder.

  Write four files, as bare lines with no headers:

  - `accepted.txt`: one line, pipe separated, `<a>1</a>` as xml, its type, `plain text` as xml, and `<a/><b/>` as xml.
  - `refused.txt`: one line, the count of lines saying the XML content is invalid, from casting `<a>1` to xml.
  - `documents.txt`: one line, pipe separated, whether `<a/>`, `<a/><b/>` and `text` are each a document.
  - `wellformed.txt`: one line, pipe separated, `xml_is_well_formed` of `<a>1</a>` and of `<a>1`, then `<a/><b/>` tested as a document and as content.
folder: /home/learner/lab/more-data-types/xml-check
setup: |
  mkdir -p /home/learner/lab/more-data-types/xml-check
  rm -f /home/learner/lab/more-data-types/xml-check/*.txt
hints:
  - 'A cast to xml accepts content, which may have no root or several.'
  - 'Send the standard error of psql into the pipeline with 2>&1 before counting what it printed.'
  - 'The two specific tests are xml_is_well_formed_document and xml_is_well_formed_content.'
checks:
  - name: Four values the type accepted
    run: cd /home/learner/lab/more-data-types/xml-check && test -s accepted.txt && cat accepted.txt
    expect: "<a>1</a>|xml|plain text|<a/><b/>"
  - name: The unclosed element was refused
    run: cd /home/learner/lab/more-data-types/xml-check && test -s refused.txt && cat refused.txt
    expect: "1"
  - name: One of the three has a single root
    run: cd /home/learner/lab/more-data-types/xml-check && test -s documents.txt && cat documents.txt
    expect: "t|f|f"
  - name: Two roots are content, not a document
    run: cd /home/learner/lab/more-data-types/xml-check && test -s wellformed.txt && cat wellformed.txt
    expect: "t|f|f|t"
solution: |
  cd ~/lab/more-data-types/xml-check
  psql -tAc "SELECT '<a>1</a>'::xml, pg_typeof('<a>1</a>'::xml), 'plain text'::xml, '<a/><b/>'::xml" > accepted.txt
  psql -tAc "SELECT '<a>1'::xml" 2>&1 | grep -c 'invalid XML content' > refused.txt
  psql -tAc "SELECT '<a/>'::xml IS DOCUMENT, '<a/><b/>'::xml IS DOCUMENT, 'text'::xml IS DOCUMENT" > documents.txt
  psql -tAc "SELECT xml_is_well_formed('<a>1</a>'), xml_is_well_formed('<a>1'), xml_is_well_formed_document('<a/><b/>'), xml_is_well_formed_content('<a/><b/>')" > wellformed.txt
  cat accepted.txt refused.txt documents.txt wellformed.txt
```

```task
id: xml-the-orders-as-rows
title: The orders, as rows
goal: |
  The button below empties the working folder, drops the table if it is there, and creates `orders (id int, doc xml)` with two orders. Order 1 is for `ana`, with item `A1` at quantity 2 and price 9.50 and item `B2` at quantity 1 and price 20.00. Order 2 is for `ben`, with item `A1` at quantity 5 and price 9.50.

  Write four files, as bare lines with no headers:

  - `customers.txt`: one line per order in id order, pipe separated, the id, the customer as text and the number of items as an integer, all from `xpath`.
  - `big.txt`: the ids of the orders that have an item with a quantity over 3, one per line, using `xmlexists`.
  - `items.txt`: one line per item, ordered by order and then position, pipe separated, the order id, the position of the item in its order, its sku, its quantity, its price, and its note or `none` when it has none, from `xmltable`.
  - `totals.txt`: one line per sku in order, pipe separated, the sku and the sum of quantity times price across all orders.
folder: /home/learner/lab/more-data-types/xml-orders
setup: |
  mkdir -p /home/learner/lab/more-data-types/xml-orders
  rm -f /home/learner/lab/more-data-types/xml-orders/*.txt
  psql -q -c "DROP TABLE IF EXISTS orders CASCADE" \
    -c "CREATE TABLE orders (id int, doc xml)" \
    -c "INSERT INTO orders VALUES (1, '<order id=\"1\"><customer>ana</customer><item sku=\"A1\"><qty>2</qty><price>9.50</price></item><item sku=\"B2\"><qty>1</qty><price>20.00</price></item></order>'), (2, '<order id=\"2\"><customer>ben</customer><item sku=\"A1\"><qty>5</qty><price>9.50</price></item></order>')"
hints:
  - 'xpath returns an array of xml; take element [1] and cast it to text, and from text to int.'
  - 'count(/order/item) is an XPath expression that returns a number.'
  - 'In xmltable, FOR ORDINALITY numbers the rows and DEFAULT fills a path that finds nothing.'
checks:
  - name: Each customer, and how many items
    run: cd /home/learner/lab/more-data-types/xml-orders && test -s customers.txt && cat customers.txt
    expect: |
      1|ana|2
      2|ben|1
  - name: The order with a large quantity
    run: cd /home/learner/lab/more-data-types/xml-orders && test -s big.txt && cat big.txt
    expect: "2"
  - name: Three items, as rows
    run: cd /home/learner/lab/more-data-types/xml-orders && test -s items.txt && cat items.txt
    expect: |
      1|1|A1|2|9.50|none
      1|2|B2|1|20.00|none
      2|1|A1|5|9.50|none
  - name: Revenue per product
    run: cd /home/learner/lab/more-data-types/xml-orders && test -s totals.txt && cat totals.txt
    expect: |
      A1|66.50
      B2|20.00
solution: |
  cd ~/lab/more-data-types/xml-orders
  psql -tAc "SELECT id, (xpath('/order/customer/text()', doc))[1]::text, (xpath('count(/order/item)', doc))[1]::text::int FROM orders ORDER BY id" > customers.txt
  psql -tAc "SELECT id FROM orders WHERE xmlexists('//item[qty > 3]' PASSING BY VALUE doc) ORDER BY id" > big.txt
  psql -tAc "SELECT o.id, x.* FROM orders o, xmltable('/order/item' PASSING o.doc COLUMNS n FOR ORDINALITY, sku text PATH '@sku', qty int PATH 'qty', price numeric PATH 'price', note text PATH 'note' DEFAULT 'none') x ORDER BY o.id, x.n" > items.txt
  psql -tAc "SELECT x.sku, sum(x.qty * x.price) FROM orders o, xmltable('/order/item' PASSING o.doc COLUMNS sku text PATH '@sku', qty int PATH 'qty', price numeric PATH 'price') x GROUP BY x.sku ORDER BY x.sku" > totals.txt
  cat customers.txt big.txt items.txt totals.txt
```

```task
id: xml-building-and-escaping
title: Building, and escaping
goal: |
  The button below empties the working folder.

  Write four files, as bare lines with no headers:

  - `element.txt`: one line, an element `item` with the attributes `id` set to 1 and `sku` set to `A1`, holding the text `Widget`.
  - `escaped.txt`: one line, an element `note` holding the text `a < b & c`.
  - `customers.txt`: one line, a `customers` element holding one `c` element per row of the values `(1,'ana')` and `(2,'ben')`, each with an `id` attribute and the name as its text, in id order.
  - `unescaped.txt`: two lines, from the content `<a>x &amp; y</a>`: first the text of `a` from `xpath`, cast to text, then the same text from `xmltable`.
folder: /home/learner/lab/more-data-types/xml-build
setup: |
  mkdir -p /home/learner/lab/more-data-types/xml-build
  rm -f /home/learner/lab/more-data-types/xml-build/*.txt
hints:
  - 'xmlelement takes name, then optionally xmlattributes, then the content.'
  - 'xmlagg collects one element per row and takes an ORDER BY inside its parentheses.'
  - 'In xmltable, put the document in parentheses after PASSING when it is a cast.'
checks:
  - name: An element with two attributes
    run: cd /home/learner/lab/more-data-types/xml-build && test -s element.txt && cat element.txt
    expect: '<item id="1" sku="A1">Widget</item>'
  - name: The text was escaped on the way in
    run: cd /home/learner/lab/more-data-types/xml-build && test -s escaped.txt && cat escaped.txt
    expect: "<note>a &lt; b &amp; c</note>"
  - name: One document from two rows
    run: cd /home/learner/lab/more-data-types/xml-build && test -s customers.txt && cat customers.txt
    expect: '<customers><c id="1">ana</c><c id="2">ben</c></customers>'
  - name: Still escaped from xpath, plain from xmltable
    run: cd /home/learner/lab/more-data-types/xml-build && test -s unescaped.txt && cat unescaped.txt
    expect: |
      x &amp; y
      x & y
solution: |
  cd ~/lab/more-data-types/xml-build
  psql -tAc "SELECT xmlelement(name item, xmlattributes(1 AS id, 'A1' AS sku), 'Widget')" > element.txt
  psql -tAc "SELECT xmlelement(name note, 'a < b & c')" > escaped.txt
  psql -tAc "SELECT xmlelement(name customers, xmlagg(xmlelement(name c, xmlattributes(id AS id), name) ORDER BY id)) FROM (VALUES (1,'ana'),(2,'ben')) v(id, name)" > customers.txt
  psql -tAc "SELECT (xpath('/a/text()', '<a>x &amp; y</a>'::xml))[1]::text" > unescaped.txt
  psql -tAc "SELECT v FROM xmltable('/a' PASSING ('<a>x &amp; y</a>'::xml) COLUMNS v text PATH 'text()') t" >> unescaped.txt
  cat element.txt escaped.txt customers.txt unescaped.txt
```
