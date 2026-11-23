---
id: text-and-locales
title: Characters, locales and UTF-8
summary: "Classify bytes with <ctype.h>, see how the locale decides what counts as a character, and decode UTF-8 into code points with <uchar.h>, where one character is often several bytes."
minutes: 18
objectives:
  - Classify characters with <ctype.h>, casting the argument to unsigned char
  - Explain the reach of the locale, and why a UTF-8 string is bytes, not characters
  - Decode and encode UTF-8 code points with mbrtoc32 and c32rtomb from <uchar.h>
sources:
  - title: "cppreference: Null-terminated multibyte strings"
    url: https://en.cppreference.com/w/c/string/multibyte
  - title: "cppreference: <ctype.h> character classification"
    url: https://en.cppreference.com/w/c/string/byte
  - title: "N3220 (C23 working draft): 7.30 Unicode utilities <uchar.h>"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
resources:
  - title: "cppreference: mbrtoc32"
    url: https://en.cppreference.com/w/c/string/multibyte/mbrtoc32
    kind: reference
    note: The UTF-8-to-char32_t decoder, with its mbstate_t and the (size_t)-1/-2/-3 error returns.
  - title: "man7: setlocale(3)"
    url: https://man7.org/linux/man-pages/man3/setlocale.3.html
    kind: reference
    note: How a program selects a locale, and what each category (LC_CTYPE, LC_COLLATE) governs.
---

A C string is an array of bytes. In English that is nearly the same as an array of
characters, so the distinction is easy to miss, and then a program counts `"café"` as five
bytes and calls it five characters, truncates a name in the middle of a letter, or rejects a
valid input. The standard library draws the line in three places. `<ctype.h>` classifies one
byte at a time, the *locale* decides what the bytes mean, and `<uchar.h>` turns a run of
bytes into Unicode *code points*. This lesson keeps bytes and characters apart.

## Classifying bytes, with the cast that matters

`<ctype.h>` answers yes-or-no questions about a single character, such as whether it is a
letter with `isalpha`, a digit with `isdigit` or whitespace with `isspace`, plus `toupper`
and `tolower` to convert case. One rule is easy to get wrong and important to get right.
These functions take an `int` whose value must be representable as an `unsigned char`, or be
`EOF`. A plain `char` is signed on x86-64 Linux, so there a byte over 127 sign-extends to a
negative `int`, which is neither a valid `unsigned char` value nor `EOF`, and the call is
undefined. On Arm64 Linux a plain `char` is unsigned, so the same code happens to work,
which is how the bug survives until the program moves to x86-64. Always cast through
`unsigned char`, as `ctype.c` does:

```c
#include <stdio.h>
#include <ctype.h>

int main(void) {
    const char *tok = "GET2/index";
    int letters = 0, digits = 0;
    for (const char *p = tok; *p; p++) {
        if (isalpha((unsigned char)*p)) letters++;    /* cast: isalpha takes an unsigned char value */
        if (isdigit((unsigned char)*p)) digits++;
    }
    printf("\"%s\": %d letters, %d digits\n", tok, letters, digits);

    char up[16];
    size_t i = 0;
    for (const char *p = "Accept"; *p; p++) up[i++] = (char)toupper((unsigned char)*p);
    up[i] = '\0';
    printf("upper: %s\n", up);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra ctype.c -o ctype
$ ./ctype
"GET2/index": 8 letters, 1 digits
upper: ACCEPT
```

Eight of the ten characters in `"GET2/index"` are letters, one is a digit, and the slash is
neither. The program prints the count with a plain `%d`, hence "1 digits". These functions
work one byte at a time, which is exactly right for ASCII and exactly wrong for anything
else, because a letter like `é` is not one byte.

## The locale, and why it is "C" by default

Every program starts in the minimal `"C"` locale, which in glibc knows only ASCII. The
locale is what `<ctype.h>`, number formatting and the multibyte functions consult to decide
what the bytes mean, and you change it with `setlocale`. The decoding functions below need a
UTF-8 locale to treat the bytes as UTF-8. In the default `"C"` locale, a byte over 127 is not
part of any valid character. `loc.c` runs the same decode in two locales to show the
reach:

```c
#include <stdio.h>
#include <locale.h>
#include <uchar.h>
#include <string.h>

static void count_in(const char *loc) {
    setlocale(LC_ALL, loc);
    const char *s = "café €";
    size_t bytes = strlen(s), off = 0, cps = 0;
    mbstate_t st = {0};
    char32_t cp;
    int bad = 0;
    while (off < bytes) {
        size_t n = mbrtoc32(&cp, s + off, bytes - off, &st);
        if (n == (size_t)-1) { bad = 1; break; }   /* not a valid character in this locale */
        if (n == 0) n = 1;
        off += n; cps++;
    }
    printf("locale %-9s: %s\n", loc, bad ? "invalid byte sequence" : "decoded ok");
    printf("  -> code points so far: %zu\n", cps);
}

int main(void) {
    count_in("C");          /* the default locale: ASCII only */
    count_in("C.UTF-8");    /* a UTF-8 locale */
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra loc.c -o loc
$ ./loc
locale C        : invalid byte sequence
  -> code points so far: 3
locale C.UTF-8  : decoded ok
  -> code points so far: 6
```

In the `"C"` locale the decoder read `c`, `a` and `f`, then hit the first byte of `é`, the
byte `0xC3`, which is not a character on its own in that locale, and stopped. In the UTF-8
locale it read all six code points. The bytes never changed, only what the locale says they
mean.

## Decoding UTF-8 into code points

`<uchar.h>` provides `char32_t`, a type wide enough for any Unicode code point, and
`mbrtoc32`, "multibyte to char32", which decodes the next code point from a byte string and
tells you how many bytes it consumed. Its partner `c32rtomb` encodes a code point back into
bytes. The `mbstate_t` argument carries conversion state between calls, so zero-initialise it
before the first. `utf8.c` does both:

```c
#include <stdio.h>
#include <string.h>
#include <uchar.h>
#include <locale.h>
#include <limits.h>

int main(void) {
    setlocale(LC_ALL, "C.UTF-8");               /* a UTF-8 locale, so mbrtoc32 decodes UTF-8 */
    const char *s = "café €";         /* 'café €': ASCII plus two multibyte code points */
    printf("bytes (strlen)   = %zu\n", strlen(s));

    size_t bytes = strlen(s), off = 0, cps = 0;
    mbstate_t st = {0};
    char32_t cp;
    while (off < bytes) {
        size_t n = mbrtoc32(&cp, s + off, bytes - off, &st);
        if (n == 0) n = 1;                      /* an embedded NUL counts as one */
        if (n > bytes) break;                   /* (size_t)-1/-2/-3 are the error returns */
        off += n;
        cps++;
    }
    printf("code points      = %zu\n", cps);

    char out[MB_LEN_MAX];
    mbstate_t st2 = {0};
    size_t n = c32rtomb(out, U'€', &st2);  /* encode U+20AC (euro) to UTF-8 */
    printf("U+20AC is %zu UTF-8 bytes:", n);
    for (size_t i = 0; i < n; i++) printf(" %02x", (unsigned char)out[i]);
    printf("\n");
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra utf8.c -o utf8
$ ./utf8
bytes (strlen)   = 9
code points      = 6
U+20AC is 3 UTF-8 bytes: e2 82 ac
```

`"café €"` is nine bytes but six code points. `c`, `a` and `f` are one byte each, the space
is one, `é` is two bytes and `€` is three. `strlen` counts bytes, so it is the wrong tool for
"how many characters", and `mbrtoc32` in a loop is the right one. The encode half confirms
it, since `U+20AC`, the euro sign, is the three UTF-8 bytes `e2 82 ac`. The error returns are
worth remembering. `(size_t)-1` is an invalid sequence and `(size_t)-2` an incomplete one at
the end of the buffer. `(size_t)-3` means a code point left over from an earlier call was
stored without reading any bytes, which never happens when decoding UTF-8 into `char32_t`.
This loop treats any return larger than the buffer as a stop.

## Check yourself

```quiz
id: ctype-cast
question: Why must you write `isalpha((unsigned char)*p)` rather than `isalpha(*p)`?
options:
  - text: A plain char can be negative here, and a negative value other than EOF is undefined for isalpha.
    correct: true
    why: char is signed on x86-64 Linux, so a byte over 127 sign-extends to a negative int, which isalpha does not accept.
  - text: isalpha returns a char, and the cast fixes the return type.
    why: isalpha returns an int, and the cast is about the argument's value.
  - text: The cast makes isalpha locale-independent.
    why: The cast is about avoiding a negative argument, and it does not change locale behaviour.
  - text: Without the cast the code does not compile.
    why: It compiles. The bug is undefined behaviour at run time for bytes over 127.
explain: "The ctype functions want a value that fits an unsigned char, or EOF. Cast through unsigned char so that a high byte is not a negative int."
```

```quiz
id: trace-utf8-len
question: "`strlen(\"caf\\u00e9\")` where the string is 'café' encoded as UTF-8. What does it return, and how many code points is that?"
options:
  - text: "5 bytes, 4 code points."
    correct: true
    why: "c, a, f are one byte each and é is two UTF-8 bytes, so strlen is 5 while the string is 4 code points."
  - text: "4 bytes, 4 code points."
    why: "strlen counts bytes, and é is two bytes, so the byte count is 5, not 4."
  - text: "4 bytes, 5 code points."
    why: There are 4 code points, and the byte count is the larger number, 5.
  - text: "5 bytes, 5 code points."
    why: There are only 4 characters, and é is one code point stored in two bytes.
explain: "strlen is a byte count. 'café' is 5 bytes but 4 code points, because é takes two bytes in UTF-8."
```

## Build it yourself

```task
id: count-code-points
title: Count characters, not bytes
goal: |
  In `~/lab/the-standard-library/utf8len`, finish `cp_count()` in `cp_count.c` so it
  returns the number of UTF-8 code points in a string, not the number of bytes. A code
  point's first byte is any byte that is not a continuation byte, and a continuation byte
  has its top two bits set to `10`, which is `(b & 0xC0) == 0x80`. Count the bytes that
  are not continuations. The starter returns `strlen`, the byte count.
hints:
  - "Walk every byte, and count it only when `((unsigned char)*p & 0xC0) != 0x80`."
  - "ASCII bytes, under 0x80, and multibyte lead bytes both count. Only 0x80 to 0xBF do not."
  - "You do not need a locale or <uchar.h> for this, because it is pure byte inspection."
folder: /home/learner/lab/the-standard-library/utf8len
setup: |
  mkdir -p /home/learner/lab/the-standard-library/utf8len
  cd /home/learner/lab/the-standard-library/utf8len
  [ -f cp.h ] || cat > cp.h <<'H'
  unsigned long cp_count(const char *s);
  H
  [ -f cp_count.c ] || cat > cp_count.c <<'C'
  #include <string.h>
  #include "cp.h"

  /* BUG: strlen is a byte count, not a code-point count. */
  unsigned long cp_count(const char *s) {
      return strlen(s);
  }
  C
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "cp.h"
  int main(void) {
      printf("%lu\n", cp_count("café €"));
      return 0;
  }
  M
checks:
  - name: code points are counted, not bytes
    run: |
      cy-test /home/learner/lab/the-standard-library/utf8len <<'T'
      #include <cy/assert.h>
      #include "cp.h"
      CY_TEST(counts_code_points) {
          CY_ASSERT_EQ(cp_count(""), 0UL);
          CY_ASSERT_EQ(cp_count("GET"), 3UL);
          CY_ASSERT_EQ(cp_count("café"), 4UL);          /* 5 bytes, 4 code points */
          CY_ASSERT_EQ(cp_count("café €"), 6UL);   /* 9 bytes, 6 code points */
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/the-standard-library/utf8len
  cat > cp_count.c <<'C'
  #include "cp.h"

  unsigned long cp_count(const char *s) {
      unsigned long n = 0;
      for (const unsigned char *p = (const unsigned char *)s; *p; p++)
          if ((*p & 0xC0) != 0x80) n++;   /* count every non-continuation byte */
      return n;
  }
  C
  cy-build .
```

````mistakes
The subtle version of this bug uses `mbrtoc32` but forgets to set the locale, so it runs in
the default `"C"` locale, where no multibyte character is valid. `noloc.c` has no
`setlocale` call:

```c
#include <stdio.h>
#include <uchar.h>
#include <string.h>

int main(void) {
    const char *s = "café €";           /* no setlocale call, so this runs in "C" */
    size_t bytes = strlen(s), off = 0, cps = 0;
    mbstate_t st = {0};
    char32_t cp;
    while (off < bytes) {
        size_t n = mbrtoc32(&cp, s + off, bytes - off, &st);
        if (n == (size_t)-1) {
            printf("invalid byte sequence at byte %zu\n", off);
            break;
        }
        if (n == 0) n = 1;
        off += n;
        cps++;
    }
    printf("code points so far: %zu\n", cps);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra noloc.c -o noloc
$ ./noloc
invalid byte sequence at byte 3
code points so far: 3
```

The decoder stops at the first non-ASCII byte and reports far too few characters, with no
crash to warn you. A program that decodes UTF-8 must call `setlocale(LC_ALL, "C.UTF-8")`, or
select another UTF-8 locale, first, or do the byte inspection the task uses, which does not
depend on the locale at all.
````
