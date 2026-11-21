---
id: string-traps
title: String traps and overflows
summary: strcpy and its kin write until a NUL with no regard for the destination's size, so they overflow. Use snprintf to copy with a bound and detect truncation, and memccpy to copy up to a delimiter.
minutes: 18
objectives:
  - Explain how strcpy overflows a buffer, and read the compiler and runtime signs
  - Copy with a bound using snprintf, and detect truncation from its return value
  - Copy up to a delimiter safely with memccpy
sources:
  - title: "cppreference: strcpy"
    url: https://en.cppreference.com/w/c/string/byte/strcpy
  - title: "cppreference: snprintf"
    url: https://en.cppreference.com/w/c/io/fprintf
  - title: "cppreference: memccpy"
    url: https://en.cppreference.com/w/c/string/byte/memccpy
resources:
  - title: "SEI CERT C: STR31-C, Guarantee storage for strings has room for the null terminator"
    url: https://wiki.sei.cmu.edu/confluence/display/c/STR31-C.+Guarantee+that+storage+for+strings+has+sufficient+space+for+the+character+data+and+the+null+terminator
    kind: reference
    note: The rule behind this lesson, and the exploits that follow from breaking it.
---

The last lesson's convention has a sharp edge. Because a C string carries no length,
the copy function `strcpy` cannot know how big the destination is. It copies bytes from
the source until it reaches the source's NUL, and writes every one of them into the
destination, however small. If the destination is too small, `strcpy` writes past its
end and corrupts whatever follows. This is the *buffer overflow*, one of the most
exploited kinds of bug in C's history. This lesson shows the overflow for real, then
two tools that make string copying safe, a bounded copy and a copy that stops at a
delimiter.

## The overflow, with the real signs

Here a thirteen-character name is copied into an eight-byte buffer. The destination
has room for seven characters and a terminator, and the source needs fourteen bytes:

```c
#include <stdio.h>
#include <string.h>

int main(void) {
    char name[8];                        /* room for 7 characters and a NUL */
    const char *input = "administrator"; /* 13 characters: too long */

    strcpy(name, input);                 /* writes 14 bytes into 8: overflow */
    printf("name = %s\n", name);
    return 0;
}
```

GCC can see both sizes here, and it names the exact overflow before the program
runs:

```console
$ gcc -std=c23 -Wall -Wextra copy.c -o copy
copy.c: In function 'main':
copy.c:8:5: warning: 'strcpy' writing 14 bytes into a region of size 8 overflows the destination [-Wstringop-overflow=]
    8 |     strcpy(name, input);                 /* writes 14 bytes into 8: overflow */
      |     ^~~~~~~~~~~~~~~~~~~
copy.c:5:10: note: destination object 'name' of size 8
    5 |     char name[8];                        /* room for 7 characters and a NUL */
      |          ^~~~
```

Run it anyway, and the write past the array corrupts the stack. Ubuntu's GCC builds
every program with a guard, the stack protector, which notices the damage when the
function returns, and the program aborts instead of continuing with corrupted memory:

```console
$ ./copy
*** stack smashing detected ***: terminated
Aborted
```

That guard is a safety net, not a fix. It catches the damage after it has happened and
kills the process. Worse, Clang does not warn here at all, so the same dangerous code
compiles cleanly with one of the two compilers:

```console
$ clang -std=c23 -Wall -Wextra copy.c -o copy
$ echo "built with no warning"
built with no warning
```

A warning you might not get and a crash at run time are no way to handle untrusted
input. So do not use `strcpy`, or `strcat`, which has the same flaw, on data whose
length you have not already checked against the destination.

## snprintf: copy with a bound, detect truncation

The fix is a copy that takes the destination's size and never exceeds it. `snprintf`
writes formatted text into a buffer, writes at most the size you give, and always
terminates with a NUL. Its return value is the length it would have written if the
buffer had no limit, so comparing that with the size tells you whether anything was
cut:

```c
#include <stdio.h>
#include <string.h>

/* input arrives through a parameter, so its length is a run-time fact */
void store_name(char *dst, size_t cap, const char *input) {
    /* snprintf never writes more than cap bytes, and always ends with a NUL.
       It returns the length it WOULD have written, so truncation is detectable. */
    int wanted = snprintf(dst, cap, "%s", input);
    printf("name = \"%s\"\n", dst);
    printf("kept %zu chars; the full value needed %d\n", strlen(dst), wanted);
    if (wanted >= (int)cap)
        printf("truncated: %d chars did not fit\n", wanted - (int)cap + 1);
}

int main(void) {
    char name[8];                 /* 7 characters and a NUL */
    store_name(name, sizeof name, "administrator");
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra store.c -o store
$ ./store
name = "adminis"
kept 7 chars; the full value needed 13
truncated: 6 chars did not fit
```

The thirteen-character name became the seven characters that fit, `adminis`, with a
NUL in the eighth byte, and nothing was written out of bounds. The return value, 13, is
the length the full string needed, so `wanted >= (int)cap` detects the truncation. You
decide what to do about it, whether to reject the input, allocate more room or accept
the shortened value. The copy itself is always safe.

```warning
`snprintf` returns a negative value on an encoding error, and the count it returns on
success excludes the terminator. Treat any return `>= cap` as truncated, and store the
return in a signed `int` so that a negative error is not read as a huge unsigned
number.
```

## memccpy: copy up to a delimiter

Sometimes you want to copy only up to a separator, such as the first segment of a
path, and still respect the buffer's size. `memccpy`, which C23 adds to the standard,
copies bytes until it either copies a given stop byte or reaches the size limit. It
returns a pointer to the byte just past the copied delimiter, or a null pointer if the
limit was reached first:

```c
#include <stdio.h>
#include <string.h>

int main(void) {
    const char *path = "/usr/local/bin/clang";
    char first[8];

    /* copy up to and including the next '/', but never past the buffer.
       memccpy returns the byte after the copied '/', or NULL if it was not
       found within the limit. */
    void *end = memccpy(first, path + 1, '/', sizeof first);
    if (end) {
        *((char *)end - 1) = '\0';     /* overwrite the copied '/' with a NUL */
        printf("first segment: %s\n", first);
    } else {
        printf("segment did not fit in %zu bytes\n", sizeof first);
    }
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra seg.c -o seg
$ ./seg
first segment: usr
```

Starting just past the leading slash, `memccpy` copies `u`, `s`, `r` and the next `/`,
then stops and returns the address right after that `/`. Writing a NUL one byte before
that address turns the copied run into the string `usr`. Because `memccpy` took the
size, a segment longer than the buffer returns the null pointer instead of overflowing,
and the `else` branch handles it. One function gives you both the split and the
bound.

## Check yourself

```quiz
id: strcpy-overflow
question: "`char buf[4]; strcpy(buf, \"HTTP\");` How many bytes does strcpy write, and is `buf` big enough?"
options:
  - text: 5 bytes, four letters and a NUL, one past the 4-byte buffer.
    correct: true
    why: strcpy copies the source's bytes plus its terminator, 5 in all, overflowing a 4-byte destination.
  - text: 4 bytes, exactly filling `buf`.
    why: strcpy also writes the terminator, so it is 5 bytes, not 4, and the fifth is out of bounds.
  - text: 4 bytes, and it truncates to fit.
    why: strcpy never truncates. It writes the whole source and its NUL whatever the destination's size.
  - text: It refuses to copy, since the destination is too small.
    why: strcpy performs no size check, and it writes past the end without complaint.
explain: "`strcpy` writes every source byte plus the terminator, here 5 bytes, into a 4-byte buffer. That one extra byte is the overflow."
```

```quiz
id: snprintf-return
question: "`char d[4]; int r = snprintf(d, sizeof d, \"%s\", \"length\");`. What is `d`, and what is `r`?"
options:
  - text: "`d` is \"len\" and `r` is 6."
    correct: true
    why: snprintf writes 3 chars plus a NUL into the 4-byte buffer, and returns 6, the length the full string needed.
  - text: "`d` is \"leng\" and `r` is 4."
    why: With size 4, only 3 characters fit before the NUL, and the return is the would-be length, 6.
  - text: "`d` is \"length\" and `r` is 6."
    why: Only 4 bytes may be written, so the stored string is truncated to \"len\", because it cannot hold all six characters.
  - text: "`d` is \"len\" and `r` is 3."
    why: The return is the length snprintf would have written in full, 6, not the number of characters it stored.
explain: "`snprintf` wrote \"len\\0\", the most that fits in 4 bytes, and returned 6, the full length wanted. `r >= 4` signals truncation."
```

```quiz
id: safe-choice
question: You must copy a header value of unknown length into a fixed 32-byte buffer. Which is safe?
options:
  - text: "`snprintf(buf, sizeof buf, \"%s\", value)`, then check the return for truncation."
    correct: true
    why: snprintf bounds the write to the buffer size, and its return value tells you whether the value was cut.
  - text: "`strcpy(buf, value)`"
    why: strcpy ignores the buffer size and overflows when the value is longer than 31 characters.
  - text: "`strcat(buf, value)`"
    why: strcat has the same flaw as strcpy and also requires buf to already hold a valid string.
  - text: "`memcpy(buf, value, strlen(value))`"
    why: That copies strlen(value) bytes regardless of buf's size, overflowing for a long value, and writes no terminator.
explain: "Only `snprintf` here respects the destination size and reports truncation. Bounded copies are the rule for untrusted input."
```

## Build it yourself

```task
id: safe-label
title: Copy a label without overflowing
goal: |
  In `~/lab/arrays-and-strings/label`, finish `safe_label()` in `label.c`. It copies
  `src` into the `cap`-byte buffer `dst`, never writing past `dst`, always leaving a
  valid NUL-terminated string, and returns 1 if the value was truncated or 0 if it
  fit. The starter uses `strcpy`, which overflows. Use `snprintf`.
hints:
  - "`int n = snprintf(dst, cap, \"%s\", src);` does the bounded copy and terminates dst."
  - "Truncation happened when `n >= (int)cap`, so return 1 then, and 0 otherwise."
  - "Assume `cap >= 1` so there is room for at least the terminator."
folder: /home/learner/lab/arrays-and-strings/label
setup: |
  mkdir -p /home/learner/lab/arrays-and-strings/label
  cd /home/learner/lab/arrays-and-strings/label
  [ -f label.h ] || cat > label.h <<'H'
  #include <stddef.h>
  int safe_label(char *dst, size_t cap, const char *src);
  H
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "label.h"
  int main(void) {
      char buf[8];
      int cut = safe_label(buf, sizeof buf, "administrator");
      printf("%s (truncated=%d)\n", buf, cut);
      return 0;
  }
  M
  [ -f label.c ] || cat > label.c <<'C'
  #include <string.h>
  #include "label.h"

  int safe_label(char *dst, size_t cap, const char *src) {
      (void)cap;
      strcpy(dst, src);   /* TODO: bounded copy that cannot overflow dst */
      return 0;
  }
  C
checks:
  - name: copies safely and reports truncation, with no overflow under the sanitizers
    run: |
      cy-test /home/learner/lab/arrays-and-strings/label <<'T'
      #include <cy/assert.h>
      #include <string.h>
      #include "label.h"
      CY_TEST(fits) {
          char buf[8];
          CY_ASSERT_EQ(safe_label(buf, sizeof buf, "GET"), 0);
          CY_ASSERT_STR(buf, "GET");
      }
      CY_TEST(truncates) {
          char buf[8];
          CY_ASSERT_EQ(safe_label(buf, sizeof buf, "administrator"), 1);
          CY_ASSERT_STR(buf, "adminis");
          CY_ASSERT_EQ(strlen(buf), 7);
      }
      CY_TEST(exact) {
          char buf[4];
          CY_ASSERT_EQ(safe_label(buf, sizeof buf, "abc"), 0);
          CY_ASSERT_STR(buf, "abc");
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/arrays-and-strings/label
  cat > label.c <<'C'
  #include <stdio.h>
  #include "label.h"

  int safe_label(char *dst, size_t cap, const char *src) {
      int wanted = snprintf(dst, cap, "%s", src);
      return wanted >= (int)cap;
  }
  C
  cy-build .
```

````mistakes
It is tempting to use `strncpy` as the bounded answer, but it has a trap of its own.
When the source fills the whole buffer, it writes no terminator, which leaves a `char`
array that is not a valid string. GCC warns about that:

```console
$ gcc -std=c23 -Wall -Wextra ncpy.c -o ncpy
ncpy.c: In function 'main':
ncpy.c:6:5: warning: 'strncpy' output truncated before terminating nul copying 4 bytes from a string of the same length [-Wstringop-truncation]
    6 |     strncpy(dst, "HTTP", sizeof dst);   /* fills all 4 bytes, no room for NUL */
      |     ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
```

`strncpy(dst, "HTTP", 4)` copies four characters into four bytes and stops, with no
room left for the `'\0'`. Any later `strlen` or `%s` then reads off the end of `dst`.
`snprintf` never does this, because it always reserves one byte for the terminator, so
the result is always a real string.
````
