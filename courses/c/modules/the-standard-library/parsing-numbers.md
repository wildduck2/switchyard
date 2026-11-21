---
id: parsing-numbers
title: Parsing numbers safely
summary: "Turn text into numbers with the strtol family, which reports every failure a program must handle: no digits, trailing junk and out-of-range values, none of which atoi can tell you."
minutes: 18
objectives:
  - Convert text to an integer with strtol and read the endptr it sets
  - "Detect the three failure modes: no digits, trailing characters and a value out of range"
  - Explain why atoi and scanf are unsafe for untrusted input, and parse a float with strtod
sources:
  - title: "cppreference: strtol, strtoll"
    url: https://en.cppreference.com/w/c/string/byte/strtol
  - title: "Effective C, 2nd edition: Strings and the standard library"
    url: https://nostarch.com/effective-c-2nd-edition
  - title: "man7: strtol(3)"
    url: https://man7.org/linux/man-pages/man3/strtol.3.html
resources:
  - title: "cppreference: strtod"
    url: https://en.cppreference.com/w/c/string/byte/strtof
    kind: reference
    note: The floating-point members of the same family, with the same endptr and ERANGE contract.
  - title: "SEI CERT C: ERR34-C, detect errors when converting a string to a number"
    url: https://wiki.sei.cmu.edu/confluence/display/c/ERR34-C.+Detect+errors+when+converting+a+string+to+a+number
    kind: article
    note: The rule that spells out why strtol and not atoi, with compliant and noncompliant examples.
---

A port number arrives as the text `"8080"`, a config file holds `"timeout = 30"`, and a
header says `"Content-Length: 4096"`. Each must become an integer, and each can be wrong,
because it is empty, misspelled or larger than any `int` can hold. The function most people
reach for, `atoi`, cannot tell you any of that happened. The standard library has a function
that can, `strtol`, string to long, from `<stdlib.h>`, and learning to read what it reports
is the difference between a parser and a security hole.

## strtol reports where it stopped

`strtol` takes the string, the address of a `char *` and a base. It converts as many leading
characters as form a number, and through that second argument it tells you exactly where it
stopped reading. That pointer is called the *end pointer*, and it is the key to every check.
`parse.c` runs four inputs through the checks:

```c
#include <stdio.h>
#include <stdlib.h>
#include <errno.h>
#include <limits.h>

static void try_parse(const char *s) {
    errno = 0;
    char *end;
    long v = strtol(s, &end, 10);
    printf("%-12s -> ", s);
    if (end == s)                       printf("no digits\n");
    else if (errno == ERANGE)           printf("range error (%ld), stopped at \"%s\"\n", v, end);
    else if (*end != '\0')              printf("value %ld, trailing \"%s\"\n", v, end);
    else                                printf("value %ld, clean\n", v);
}

int main(void) {
    try_parse("42");
    try_parse("  -17kg");
    try_parse("ten");
    try_parse("99999999999999999999");
    printf("LONG_MAX = %ld\n", LONG_MAX);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra parse.c -o parse
$ ./parse
42           -> value 42, clean
  -17kg      -> value -17, trailing "kg"
ten          -> no digits
99999999999999999999 -> range error (9223372036854775807), stopped at ""
LONG_MAX = 9223372036854775807
```

Read the four cases against the checks in order, because that order is the contract.

- No digits. For `"ten"`, `strtol` converted nothing and set `end` equal to the start, `s`.
  That is the test for "this was not a number at all", `end == s`.
- Trailing characters. For `"  -17kg"`, `strtol` skipped the leading whitespace, read `-17`,
  and left `end` pointing at `"kg"`. If `*end` is not `'\0'`, there was junk after the
  number. Whether that is an error is your call. A bare integer field should reject it, and
  a `"30s"` duration field should read the unit.
- Out of range. For the twenty-digit number, the value does not fit in a `long`, so `strtol`
  returned `LONG_MAX` and set `errno` to `ERANGE`. This is the only way to know the
  saturation happened, which is why `errno = 0` is set before the call and checked after.
- Clean. For `"42"`, there were digits, no range error, and `end` points at the terminating
  `'\0'`, so the whole string was one valid number.

## Why atoi cannot be used

`atoi` is `strtol` with every one of those signals thrown away. It returns an `int`, has no
end pointer and sets no `errno`. In `atoi.c`, garbage and a real zero collapse into the same
answer, and trailing junk disappears:

```c
#include <stdio.h>
#include <stdlib.h>

int main(void) {
    printf("atoi(\"ten\")   = %d\n", atoi("ten"));        /* 0, indistinguishable from "0" */
    printf("atoi(\"0\")     = %d\n", atoi("0"));
    printf("atoi(\"5bad\")  = %d\n", atoi("5bad"));       /* 5, trailing junk ignored */

    char *end;
    double d = strtod("3.14xyz", &end);
    printf("strtod -> %g, stopped at \"%s\"\n", d, end);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra atoi.c -o atoi
$ ./atoi
atoi("ten")   = 0
atoi("0")     = 0
atoi("5bad")  = 5
strtod -> 3.14, stopped at "xyz"
```

`atoi("ten")` and `atoi("0")` both give `0`, so a failed parse and a real zero are the same
value, and a program cannot tell a user who typed garbage from one who typed zero.
`atoi("5bad")` gives `5` with no sign that anything followed. And `atoi` on an out-of-range
number is undefined behaviour, where `strtol` would saturate and report it. The last line
shows the floating-point member, `strtod`, which follows the same pattern. It set `end` to
`"xyz"` after reading `3.14`, and it would set `ERANGE` for a value too large. Everything you
learn about `strtol` carries over to `strtod`, `strtoul` and the rest of the family.

## Check yourself

```quiz
id: endptr-no-digits
question: After `long v = strtol(s, &end, 10);`, how do you know the string had no number at all?
options:
  - text: "`end == s`, because strtol converted nothing and left the end pointer at the start."
    correct: true
    why: When no conversion happens, the standard says the end pointer is set to the original string.
  - text: "`v == 0`."
    why: A real "0" also gives v == 0, so the value cannot distinguish a failed parse from a zero.
  - text: "`errno != 0`."
    why: No digits does not set errno. Only an out-of-range value sets ERANGE.
  - text: "`end == nullptr`."
    why: The end pointer is set into the string, never to null, and it equals s when nothing converted.
explain: "A failed conversion leaves the end pointer at the start, so `end == s` is the no-digits test, independent of the value."
```

```quiz
id: trace-strtol-range
question: "`errno = 0; long v = strtol(\"99999999999999999999\", &end, 10);` on a 64-bit long. What are `v` and `errno`?"
options:
  - text: "v is LONG_MAX and errno is ERANGE."
    correct: true
    why: The value exceeds LONG_MAX, so strtol saturates to LONG_MAX and sets errno to ERANGE.
  - text: "v is the number read modulo 2^64, errno is 0."
    why: strtol does not wrap. It clamps to LONG_MAX or LONG_MIN and reports ERANGE.
  - text: "v is 0 and errno is EINVAL."
    why: There are digits, so this is a range error, not an invalid one, and v saturates instead of becoming zero.
  - text: "It is undefined behaviour."
    why: strtol is defined for this. It returns the limit and sets ERANGE. atoi would be undefined here.
explain: "On overflow strtol returns LONG_MAX, or LONG_MIN for a negative value, and sets ERANGE. Set errno to 0 first, because strtol does not clear it on success."
```

## Build it yourself

```task
id: parse-port
title: Parse a port, rejecting everything wrong
goal: |
  In `~/lab/the-standard-library/port`, finish `parse_port()` in `port.c`. It takes a
  string and an `int *out`, and returns 0 only when the whole string is a valid integer
  in the range 1 to 65535, writing it through `out`. For anything else, no digits,
  trailing characters or a value out of that range, it returns -1 and does not touch
  `*out`. The starter uses `atoi` and cannot reject bad input.
hints:
  - "Set `errno = 0`, call `strtol(s, &end, 10)`, then check `end == s`, `*end`, `errno == ERANGE`."
  - "After a clean parse, still reject values below 1 or above 65535 before writing `*out`."
  - "`<errno.h>` declares `errno` and `ERANGE`."
folder: /home/learner/lab/the-standard-library/port
setup: |
  mkdir -p /home/learner/lab/the-standard-library/port
  cd /home/learner/lab/the-standard-library/port
  [ -f port.h ] || cat > port.h <<'H'
  int parse_port(const char *s, int *out);
  H
  [ -f port.c ] || cat > port.c <<'C'
  #include <stdlib.h>
  #include "port.h"

  /* BUG: atoi cannot report no digits, trailing junk or overflow. */
  int parse_port(const char *s, int *out) {
      *out = atoi(s);
      return 0;
  }
  C
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "port.h"
  int main(void) {
      int p;
      printf("%d %d\n", parse_port("8080", &p), p);
      return 0;
  }
  M
checks:
  - name: valid ports pass and every bad form is rejected
    run: |
      cy-test /home/learner/lab/the-standard-library/port <<'T'
      #include <cy/assert.h>
      #include "port.h"
      CY_TEST(accepts_valid) {
          int p = -1;
          CY_ASSERT_EQ(parse_port("8080", &p), 0);
          CY_ASSERT_EQ(p, 8080);
          CY_ASSERT_EQ(parse_port("1", &p), 0);
          CY_ASSERT_EQ(p, 1);
          CY_ASSERT_EQ(parse_port("65535", &p), 0);
          CY_ASSERT_EQ(p, 65535);
      }
      CY_TEST(rejects_bad) {
          int p = 777;
          CY_ASSERT_EQ(parse_port("ten", &p), -1);
          CY_ASSERT_EQ(parse_port("80x", &p), -1);
          CY_ASSERT_EQ(parse_port("0", &p), -1);
          CY_ASSERT_EQ(parse_port("70000", &p), -1);
          CY_ASSERT_EQ(parse_port("99999999999999999999", &p), -1);
          CY_ASSERT_EQ(p, 777);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/the-standard-library/port
  cat > port.c <<'C'
  #include <stdlib.h>
  #include <errno.h>
  #include "port.h"

  int parse_port(const char *s, int *out) {
      errno = 0;
      char *end;
      long v = strtol(s, &end, 10);
      if (end == s || *end != '\0') return -1;   /* no digits or trailing junk */
      if (errno == ERANGE) return -1;            /* out of long's range */
      if (v < 1 || v > 65535) return -1;         /* out of a port's range */
      *out = (int)v;
      return 0;
  }
  C
  cy-build .
```

````mistakes
It is tempting to check the value and forget the end pointer, like this:

```c
long v = strtol(s, nullptr, 10);
if (v < 1 || v > 65535) return -1;   /* accepts "80x" as port 80 */
return (*out = (int)v, 0);
```

Passing `nullptr` as the second argument is legal, but it throws away the one piece of
information that catches `"80x"`, which parses as `80` with `"x"` left over. `"ten"` is
rejected here only by luck, because it parses as `0` and the range check refuses 0. In a field
where 0 is a legal value, `"ten"` would pass as a real zero. Always keep the end pointer, and
treat a non-empty `*end` as a failure unless the field is meant to carry a unit after the
number. The same discipline applies to `scanf("%d", ...)`, which also cannot tell a
trailing-junk parse from a clean one. For untrusted input, read a line and run `strtol` over
it.
````
