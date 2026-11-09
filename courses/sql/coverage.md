# What of the PostgreSQL manual this course covers

The course is written against the PostgreSQL 18 manual, every part of it. This file maps the
manual's own table of contents onto the modules in `course.yaml`, so a gap is visible before the
lessons are written rather than after. Module ids are listed; a chapter covered by several modules
names each of them.

## Preface

| Manual | Modules |
| --- | --- |
| 1-4. What is PostgreSQL, history, conventions, further information | getting-started |
| 5. Bug reporting guidelines | building-and-contributing |

## I. Tutorial

| Manual | Modules |
| --- | --- |
| 1. Getting started | getting-started |
| 2. The SQL language | querying-rows, joins, grouping-and-aggregates |
| 3. Advanced features | views, transactions, window-functions, databases-and-tablespaces |

## II. The SQL language

| Manual | Modules |
| --- | --- |
| 4. SQL syntax | sql-syntax |
| 5. Data definition | creating-tables, constraints, changing-a-live-schema, views, databases-and-tablespaces, large-tables, roles-and-security |
| 6. Data manipulation | writing-data |
| 7. Queries | querying-rows, filtering-in-depth, joins, grouping-and-aggregates, subqueries-ctes-and-sets, window-functions |
| 8. Data types | data-types, more-data-types, json-and-documents, text-search |
| 9. Functions and operators | functions-and-operators, filtering-in-depth, grouping-and-aggregates, window-functions, more-data-types, json-and-documents, text-search, the-catalogs |
| 10. Type conversion | type-conversion |
| 11. Indexes | indexes, the-other-index-types |
| 12. Full text search | text-search |
| 13. Concurrency control | transactions, isolation-levels, mvcc-and-vacuum, locking, transaction-internals |
| 14. Performance tips | explain-and-the-planner, query-tuning, loading-and-unloading-data, durability-and-recovery |
| 15. Parallel query | parallel-query-and-jit |

## III. Server administration

| Manual | Modules |
| --- | --- |
| 16. Installation from binaries | installing-and-starting |
| 17. Installation from source | installing-and-starting, building-and-contributing |
| 18. Server setup and operation | installing-and-starting, the-server, client-authentication |
| 19. Server configuration | configuration |
| 20. Client authentication | client-authentication |
| 21. Database roles | roles-and-security |
| 22. Managing databases | databases-and-tablespaces |
| 23. Localization | localization |
| 24. Routine maintenance | mvcc-and-vacuum, configuration, the-command-line-programs |
| 25. Backup and restore | backup-and-restore, durability-and-recovery, the-command-line-programs |
| 26. High availability and replication | replication, the-command-line-programs |
| 27. Monitoring activity | monitoring, the-catalogs |
| 28. Reliability and the WAL | durability-and-recovery, physical-storage |
| 29. Logical replication | replication, logical-decoding |
| 30. Just-in-time compilation | parallel-query-and-jit |
| 31. Regression tests | building-and-contributing |

## IV. Client interfaces

| Manual | Modules |
| --- | --- |
| 32. libpq | the-wire-protocol, from-application-code |
| 33. Large objects | more-data-types |
| 34. ECPG | the-wire-protocol |
| 35. The information schema | the-catalogs |

## V. Server programming

| Manual | Modules |
| --- | --- |
| 36. Extending SQL | extending-sql |
| 37. Triggers | triggers |
| 38. Event triggers | event-triggers-and-rules |
| 39. The rule system | event-triggers-and-rules |
| 40. Procedural languages | other-procedural-languages |
| 41. PL/pgSQL | functions-and-procedures |
| 42-44. PL/Tcl, PL/Perl, PL/Python | other-procedural-languages |
| 45. Server programming interface | server-programming-in-c |
| 46. Background worker processes | server-programming-in-c |
| 47. Logical decoding | logical-decoding |
| 48. Replication progress tracking | logical-decoding |
| 49. Archive modules | server-programming-in-c |
| 50. OAuth validator modules | server-programming-in-c, client-authentication |

## VI. Reference

| Manual | Modules |
| --- | --- |
| I. SQL commands | every language and schema module; the-standard-and-the-versions teaches the reference itself |
| II. Client applications | psql-in-depth, the-command-line-programs, backup-and-restore, loading-and-unloading-data |
| III. Server applications | installing-and-starting, the-command-line-programs, the-server |

## VII. Internals

| Manual | Modules |
| --- | --- |
| 51. Overview of the internals | the-planner-inside |
| 52. System catalogs | the-catalogs |
| 53. System views | the-catalogs, monitoring |
| 54. Frontend/backend protocol | the-wire-protocol |
| 55. Coding conventions | building-and-contributing |
| 56. Native language support | localization, building-and-contributing |
| 57. Writing a procedural language handler | server-programming-in-c |
| 58. Writing a foreign data wrapper | access-method-interfaces |
| 59. Writing a table sampling method | access-method-interfaces |
| 60. Writing a custom scan provider | the-planner-inside |
| 61. Genetic query optimizer | the-planner-inside |
| 62. Table access method interface | access-method-interfaces |
| 63. Index access method interface | access-method-interfaces |
| 64. Generic WAL for extensions | access-method-interfaces |
| 65. Built-in index access methods | access-method-interfaces, the-other-index-types |
| 66. Database physical storage | physical-storage |
| 67. Transaction processing | transaction-internals |
| 68. System catalog declarations | the-catalogs |
| 69. How the planner uses statistics | the-planner-inside, explain-and-the-planner |
| 70. Backup manifest format | the-command-line-programs |

## VIII. Appendixes

| Manual | Modules |
| --- | --- |
| A. Error codes | the-standard-and-the-versions, from-application-code |
| B. Date/time support | data-types, functions-and-operators |
| C. SQL key words | the-standard-and-the-versions, querying-rows |
| D. SQL conformance | the-standard-and-the-versions, other-engines |
| E. Release notes | building-and-contributing, the-standard-and-the-versions |
| F. Additional supplied modules and extensions | the-supplied-modules, extensions |
| G. Additional supplied programs | the-supplied-modules |
| H. External projects | the-wire-protocol, extensions, from-application-code |
| I. Source code repository | building-and-contributing |
| J. Documentation | building-and-contributing |
| K. PostgreSQL limits | the-standard-and-the-versions, physical-storage |
| L. Acronyms, M. Glossary | the-standard-and-the-versions, getting-started |
| N. Color support | psql-in-depth |
| O. Obsolete or renamed features | the-standard-and-the-versions |

## Beyond the manual

SQLite and MySQL are not in the PostgreSQL manual. They are covered from their own documentation,
in `getting-started`, `other-engines`, and wherever a lesson compares the three engines on the same
question. Relational modelling is older than any of the engines and is taught from the normal forms
outward, in `modelling`. The application-side material, migrations and pipelines comes from the
drivers' and the tools' own documentation, in `from-application-code`, `migrations` and
`testing-and-ci`.
