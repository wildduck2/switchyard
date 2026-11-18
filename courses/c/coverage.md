# C course coverage

What the course teaches, mapped to its sources, so nothing important is missed. The plan is not
done while a clause or a source has no owner. The tool keeps it honest:

```sh
bun tools/coverage.ts clauses tools/n3220-index.json   # rewrite the clause table, report unowned
bun tools/coverage.ts sources                          # course resources no lesson cites
bun tools/coverage.ts check <module>                   # clauses a module owns but no lesson mentions
bun tools/coverage.ts lint <module>                    # unsafe solutions and sleeping checks
```

Owners are `module/lesson` or the module id. A clause the course does not teach carries an
`out of scope: <reason>` in its Lesson cell instead of an owner. The table is at section
granularity of N3220 (ISO/IEC 9899:2024): each numbered section of clauses 6 (language) and 7
(library) maps to the module that teaches it. A lesson reaches the specific sub-clauses.

## Clauses (N3220)

| Clause | Title | Lesson |
| --- | --- | --- |
| `5.1.2` | Execution environments | `undefined-behavior-and-the-optimizer` |
| `5.2.4` | Environmental limits | `types-and-arithmetic` |
| `6.2.1` | Scopes of identifiers | `program-structure-and-linkage` |
| `6.2.2` | Linkages of identifiers | `program-structure-and-linkage` |
| `6.2.3` | Name spaces of identifiers | `program-structure-and-linkage` |
| `6.2.4` | Storage durations of objects | `memory-and-lifetimes` |
| `6.2.5` | Types | `types-and-arithmetic` |
| `6.2.6` | Representations of types | `undefined-behavior-and-the-optimizer` |
| `6.2.7` | Compatible and composite type | `program-structure-and-linkage` |
| `6.2.8` | Alignment of objects | `structs-unions-and-enums` |
| `6.3` | Conversions | `types-and-arithmetic` |
| `6.4` | Lexical elements | `getting-started` |
| `6.5` | Expressions | `expressions-control-and-functions` |
| `6.5.2.1` | Array subscripting | `arrays-and-strings` |
| `6.5.2.3` | Structure and union members | `structs-unions-and-enums` |
| `6.5.3` | Unary operators | `pointers` |
| `6.5.16` | Assignment operators | `expressions-control-and-functions` |
| `6.6` | Constant expressions | `types-and-arithmetic` |
| `6.7` | Declarations | `expressions-control-and-functions` |
| `6.7.2.1` | Structure and union specifiers | `structs-unions-and-enums` |
| `6.7.2.2` | Enumeration specifiers | `structs-unions-and-enums` |
| `6.7.3` | Type qualifiers | `undefined-behavior-and-the-optimizer` |
| `6.7.6` | Declarators | `pointers` |
| `6.7.11` | Initialization | `arrays-and-strings` |
| `6.7.12` | Attributes | `expressions-control-and-functions` |
| `6.8` | Statements and blocks | `expressions-control-and-functions` |
| `6.9` | External definitions | `program-structure-and-linkage` |
| `6.10` | Preprocessing directives | `the-preprocessor` |
| `6.11` | Future language directions | `standards-and-portability` |
| `7.1` | Library introduction | `the-standard-library` |
| `7.2` | Diagnostics <assert.h> | `testing-and-quality` |
| `7.3` | Complex arithmetic <complex.h> | `out of scope: not used by the course's programs` |
| `7.4` | Character handling <ctype.h> | `the-standard-library` |
| `7.5` | Errors <errno.h> | `io-and-errors` |
| `7.6` | Floating-point environment <fenv.h> | `the-standard-library` |
| `7.7` | Characteristics of floating types <float.h> | `types-and-arithmetic` |
| `7.8` | Format conversion of integer types <inttypes.h> | `types-and-arithmetic` |
| `7.10` | Sizes of integer types <limits.h> | `types-and-arithmetic` |
| `7.11` | Localization <locale.h> | `the-standard-library` |
| `7.12` | Mathematics <math.h> | `the-standard-library` |
| `7.13` | Nonlocal jumps <setjmp.h> | `the-standard-library` |
| `7.14` | Signal handling <signal.h> | `signals` |
| `7.15` | Alignment <stdalign.h> | `structs-unions-and-enums` |
| `7.16` | Variable arguments <stdarg.h> | `expressions-control-and-functions` |
| `7.18` | Boolean type <stdbool.h> | `types-and-arithmetic` |
| `7.19` | Checked integer arithmetic <stdckdint.h> | `types-and-arithmetic` |
| `7.20` | Common definitions <stddef.h> | `pointers` |
| `7.21` | Integer types <stdint.h> | `types-and-arithmetic` |
| `7.22` | Input/output <stdio.h> | `io-and-errors` |
| `7.23` | General utilities <stdlib.h> | `the-standard-library` |
| `7.24` | String handling <string.h> | `arrays-and-strings` |
| `7.26` | Threads <threads.h> | `the-standard-library` |
| `7.27` | Date and time <time.h> | `the-standard-library` |
| `7.28` | Unicode utilities <uchar.h> | `the-standard-library` |
| `7.29` | Extended multibyte/wide character <wchar.h> | `out of scope: UTF-8 is taught with uchar.h` |
| `7.31` | Atomics <stdatomic.h> | `atomics-and-lock-free` |
| `annex-J` | Portability issues | `undefined-behavior-and-the-optimizer` |
| `annex-K` | Bounds-checking interfaces | `out of scope: optional, unsupported on glibc, taught as a warning` |

## Sources

Every resource in `course.yaml` is cited by at least one lesson. The system-programming sources
(The Linux Programming Interface, Beej's network guide) are cited by Part 2; the machine sources
(CS:APP, the psABI) by Part 3; OSTEP and the xv6 material by the allocator, threads and kernel
modules; Modern C and Effective C throughout. `bun tools/coverage.ts sources` checks it.
