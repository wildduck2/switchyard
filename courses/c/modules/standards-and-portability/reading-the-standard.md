---
id: reading-the-standard
title: "Reading N3220"
summary: "Find a clause of the C standard, read its syntax, constraints and semantics, and learn which words in it bind you and which bind the compiler."
minutes: 17
objectives:
  - Find a language rule or a library function in N3220 by its clause number
  - Read a clause as Syntax, Constraints, Semantics and Forward references
  - Tell what "shall", a constraint and a note each oblige, and who is obliged
sources:
  - title: "N3220: the C23 working draft"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
  - title: "cppreference: C language reference"
    url: https://en.cppreference.com/w/c
resources:
  - title: "WG14 document log"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/documents.html
    kind: reference
    note: Every N-numbered paper, including newer drafts than N3220 for C2y.
---

When two people argue about what a C program means, the argument ends in the
standard. It is a dense document written for compiler authors, not a tutorial, and it
looks unreadable until you know its shape. Then it is the fastest way to answer "is this
allowed, or just something my compiler does?", which is the question this whole module
turns on. The document used in this course is **N3220**, the free working draft whose
title page reads ISO/IEC 9899:2024: the C23 text. ISO sells the final edition; the draft
is what you cite and search.

## The shape of the document

Everything is numbered, and the numbers are stable enough that you can say "6.5.8" to
another C programmer and be understood.

```text
1   Scope
2   Normative references
3   Terms, definitions, and symbols      3.5.1 implementation-defined, 3.5.3 undefined
4   Conformance                          what "shall" means, strictly conforming programs
5   Environment                          5.1 translation and execution, 5.2.5 limits
6   Language                             6.4 lexical, 6.5 expressions, 6.7 declarations,
                                         6.8 statements, 6.10 the preprocessor
7   Library                              one subclause per header: 7.23 <stdio.h>,
                                         7.24 <stdlib.h>, 7.26 <string.h>
Annex A  syntax summary          Annex B  library summary
Annex F  floating point          Annex J  portability issues
Annex K  bounds-checking         Annex M  change history
```

Clause 6 is the language and clause 7 is the library, one header per subclause. Annex J
is the one this module returns to: J.1 lists unspecified behavior, J.2 undefined
behavior, J.3 implementation-defined behavior, J.4 locale-specific behavior and J.5 the
extensions compilers commonly add. The annexes marked informative summarize; only the
numbered clauses and the normative annexes bind anyone.

## Reading one clause

Clauses in clause 6 share a layout. Take 6.5.8, the shift operators, and look for these
headings:

- **Syntax**: the grammar, in the notation of Annex A.
- **Constraints**: rules a program must follow. A violation requires the compiler to
  print a diagnostic (5.1.1.3).
- **Semantics**: what the operation does at run time.
- **Recommended practice** (where present) and **Forward references**: advice, and
  pointers to the clauses that say more.

Paragraphs inside a clause are numbered on the left, so a precise citation is clause and
paragraph, like 6.5.8p5. Footnotes, `NOTE` and `EXAMPLE` paragraphs are not normative:
they explain but do not add rules.

Here are the three paragraphs of 6.5.8 that matter, in the standard's own words,
shortened. Paragraph 3: "If the value of the right operand is negative or is greater
than or equal to the width of the promoted left operand, the behavior is undefined."
Paragraph 5: "If E1 has a signed type and a negative value, the resulting value is
implementation-defined." Paragraph 4 says the same of a left shift whose result does not
fit. Three outcomes of one operator: some shifts have a value, some are implementation-
defined, some are undefined, and each paragraph says which.

You can check what your compiler chose for the paragraph 5 case, and read other values
the standard tells the implementation to supply. Each line below names the clause that
governs it:

```c
#include <limits.h>
#include <stdio.h>

int main(void) {
    printf("6.10.10.2  __STDC_VERSION__ = %ldL\n", __STDC_VERSION__);
    printf("6.10.10.2  __STDC_HOSTED__  = %d\n", __STDC_HOSTED__);
    printf("5.2.5.3.2  CHAR_BIT         = %d\n", CHAR_BIT);
    printf("5.2.5.3.2  CHAR_MIN         = %d\n", CHAR_MIN);
    printf("6.5.8p5    -8 >> 1          = %d\n", -8 >> 1);
    printf("6.5.8p5     8 >> 1          = %d\n", 8 >> 1);
    return 0;
}
```

```console
$ gcc -std=c23 clauses.c -o clauses && ./clauses
6.10.10.2  __STDC_VERSION__ = 202311L
6.10.10.2  __STDC_HOSTED__  = 1
5.2.5.3.2  CHAR_BIT         = 8
5.2.5.3.2  CHAR_MIN         = -128
6.5.8p5    -8 >> 1          = -4
6.5.8p5     8 >> 1          = 4
$ clang -std=c23 clauses.c -o clauses && ./clauses
6.10.10.2  __STDC_VERSION__ = 202311L
6.10.10.2  __STDC_HOSTED__  = 1
5.2.5.3.2  CHAR_BIT         = 8
5.2.5.3.2  CHAR_MIN         = -128
6.5.8p5    -8 >> 1          = -4
6.5.8p5     8 >> 1          = 4
```

The two compilers agree on every line, and the standard is why each line exists.
6.10.10.2 says the implementation shall define `__STDC_VERSION__` as `202311L`.
5.2.5.3.2 says `CHAR_BIT` must be at least 8 and `CHAR_MIN` is either `0` or `SCHAR_MIN`,
which is the plain `char` signedness that Annex J.3.5 lists as implementation-defined. And
`-8 >> 1` is the paragraph 5 case: this build shifts the sign in and answers `-4`. A
build that answered something else would still conform.

## Shall, constraints and diagnostics

Clause 4 tells you how to read the verbs. "Shall" is a requirement on the program or on
the implementation, depending on the sentence. If a "shall" outside a constraint is
violated, the behavior is undefined (4p2). A *constraint* is different: a violation must
be diagnosed, and the standard gives a two-line example in 5.1.1.3:

```c
char i;
int i;
```

```console
$ gcc -std=c23 twice.c -o twice
twice.c:2:5: error: conflicting types for 'i'; have 'int'
    2 | int i;
      |     ^
twice.c:1:6: note: previous declaration of 'i' with type 'char'
    1 | char i;
      |      ^
$ clang -std=c23 twice.c -o twice
twice.c:2:5: error: redefinition of 'i' with a different type: 'int' vs 'char'
    2 | int i;
      |     ^
twice.c:1:6: note: previous definition is here
    1 | char i;
      |      ^
1 error generated.
```

Both compilers diagnose it, in different words, because 5.1.1.3 requires at least one
message. The same clause says compilers may also warn about things that are not
violations at all, and that a diagnostic does not have to stop the build. That is why a
program can compile with warnings and still be wrong.

Clause 4 also defines the two words the rest of the module relies on. A **strictly
conforming** program uses only the features the standard specifies and does not let its
output depend on unspecified, undefined or implementation-defined behavior (4p5). A
**conforming** program is simply one that some conforming implementation accepts, so it
may use extensions (4p9). Almost no real program is strictly conforming, and that is
fine: the goal is to know exactly where yours stops being so.

## Finding things

Where you start depends on what you are looking for:

```text
a keyword or operator        6.4.1 keywords, 6.5.x operators (6.5.8 shifts)
a type or a conversion       6.2.5 types, 6.3 conversions
a statement                  6.8
a function                   7.x for its header: strdup is 7.26.2.6, malloc 7.24.3.6
a predefined macro           6.10.10
how a feature changed        Annex M (the change history for C23)
what is allowed to vary      Annex J, then the clause each item points to
```

Annex J is a map, not a source of rules. Each of its items ends with the clauses that
create the freedom, such as "(5) Which of signed char or unsigned char has the same
range, representation, and behavior as plain char (6.2.5, 6.3.1.1)", so you read the J
line to learn that something varies and the cited clause to learn the exact rule.

A last caution about the text you will find online: a draft changes. N3220 is close to
C23, and the committee has published newer drafts since for C2y. When a clause number or a
sentence you remember differs from the PDF in front of you, check the document's date.

```quiz
id: read-which-clause
question: "You want to know whether `-8 >> 1` has a fixed result in C. Which clause answers it?"
options:
  - text: "6.5.8, the bitwise shift operators, paragraph 5."
    correct: true
    why: "It says the result of shifting a negative signed value right is implementation-defined."
  - text: "7.24, the <stdlib.h> general utilities."
    why: "That clause is about library functions such as malloc, not operators."
  - text: "6.8, statements and blocks."
    why: "Statements describe control flow; operators are in 6.5."
  - text: "5.1.1.3, diagnostics."
    why: "That clause is about messages the compiler must print, not what a shift evaluates to."
explain: "Operators live in 6.5, and 6.5.8p5 says a right shift of a negative signed value gives an implementation-defined result."
```

```quiz
id: read-constraint
question: "A program breaks a **constraint** in a clause (like declaring `char i;` then `int i;`). What must a conforming compiler do?"
options:
  - text: "Produce at least one diagnostic message."
    correct: true
    why: "5.1.1.3 requires a diagnostic for any violation of a syntax rule or constraint."
  - text: "Refuse to produce any output file."
    why: "It may still translate the program after diagnosing it; the standard requires the message, not the refusal."
  - text: "Define the behavior as implementation-defined and say nothing."
    why: "A constraint violation must be diagnosed; staying silent is not allowed."
  - text: "Treat the program as strictly conforming."
    why: "A constraint violation is the opposite of conforming to the rules."
explain: "5.1.1.3 obliges the implementation to emit at least one diagnostic for any syntax or constraint violation, even when the behavior is also undefined."
```

```quiz
id: read-annex-j
question: "You think your code depends on something the compiler chose, such as the signedness of `char`. Where does the standard list such choices?"
options:
  - text: "Annex J.3, implementation-defined behavior, with the governing clause cited on each item."
    correct: true
    why: "J.3.5 item 5 names which of signed char or unsigned char plain char matches."
  - text: "Annex J.2, undefined behavior."
    why: "Undefined behavior has no documented choice; implementation-defined behavior does."
  - text: "Annex K, the bounds-checking interfaces."
    why: "Annex K is an optional library, not the portability catalog."
  - text: "Clause 3, in the definition of strictly conforming."
    why: "Clause 3 defines terms; the list of varying behavior is Annex J.3."
explain: "Annex J is the portability catalog: J.2 undefined, J.3 implementation-defined, J.4 locale-specific, J.5 common extensions."
```

```quiz
id: read-strict
question: "Which statement about a program that prints `sizeof(long)` is right?"
options:
  - text: "It is not strictly conforming, because its output depends on an implementation-defined value, but it can still be a conforming program."
    correct: true
    why: "4p5 forbids strict programs from depending on implementation-defined behavior; 4p9 lets a program that an implementation accepts be conforming."
  - text: "It is strictly conforming, because `sizeof` is a standard operator."
    why: "Using a standard feature is not enough; the output must not depend on implementation-defined values."
  - text: "It is undefined behavior, because the size is not fixed."
    why: "The size is fixed and documented per implementation, which is the definition of implementation-defined."
  - text: "It is rejected by every conforming compiler."
    why: "Every conforming hosted compiler accepts it."
explain: "The size of long is chosen and documented by each implementation, so output that depends on it is not strictly conforming, though the program is still correct and conforming."
```

```checklist
id: read-the-pdf
title: Find five things in N3220
intro: |
  Open [N3220](https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf) in a PDF
  reader on your own machine and use its search box. Tick each one when you have read the
  paragraph, not just found the number.
items:
  - id: def-impl
    text: "Clause 3.5.1: read the definition of implementation-defined behavior and its example, the high-order bit propagation when a signed integer is shifted right."
  - id: shift
    text: "Clause 6.5.8: find paragraph 5 and match it to the `-8 >> 1` line of the program above."
  - id: j35
    text: "Annex J.3.5: find item 5 about plain `char` and follow its citation to 6.2.5."
  - id: strdup
    text: "Clause 7.26.2.6: read `strdup`, then find it again in Annex M.2 among the functions harmonized with POSIX."
  - id: macros
    text: "Clause 6.10.10.2: find `__STDC_VERSION__` and the value the standard gives for it."
```

````mistakes
Quoting a clause number from memory or from an older draft. Clause numbers shift between
editions and drafts, so a number that was right for C99 may name something else in C23.
Cite the document and the number together, as in "N3220 6.5.8p5", so the reader finds the
same text you did.

Reading a footnote or a `NOTE` as a rule. Footnotes, `NOTE` and `EXAMPLE` paragraphs
explain but do not bind. Only the numbered paragraphs of a clause, and the constraints
among them, are requirements.

Treating "the compiler accepted it" as "the standard allows it". A compiler may accept an
invalid program silently (5.1.1.3p3 says so outright) or with a warning. The standard
decides what is valid; the compiler's silence does not.
````
