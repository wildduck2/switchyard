---
id: mini-string
title: A mini string library
summary: "Write strlen, strcmp, strcpy, strchr and the four mem functions from scratch, and see why the compiler's own calls to memset and memcpy make some of them mandatory."
minutes: 20
objectives:
  - Implement the string and memory functions a freestanding program needs, with their exact edge-case behavior
  - Explain why memmove must choose a copy direction and memcpy need not
  - Show with nm that a freestanding build has no undefined symbols
sources:
  - title: "cppreference: Null-terminated byte strings"
    url: https://en.cppreference.com/w/c/string/byte
  - title: "cppreference: Freestanding and hosted implementations"
    url: https://en.cppreference.com/w/c/language/conformance
  - title: "GCC: options controlling C dialect (-ffreestanding)"
    url: https://gcc.gnu.org/onlinedocs/gcc/C-Dialect-Options.html
resources:
  - title: "N3220, the C23 working draft: library"
    url: https://open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
    kind: spec
    note: The wording for the string and memory functions, including the exact return values.
---

You wrote `strlen` in a hosted program by calling it. In a freestanding program there
is nothing to call, and a quarter of the lines you wrote in earlier courses were
secretly `strlen`, `strcpy` or `memcpy` calls. This lesson writes the small set a
program needs. They are short, and each hides one decision that is easy to get wrong:
which byte you stop on, which way you copy, and what type you compare.

## The set, and why these names

The library has eight functions. Each is a loop over bytes. The names carry an `ms_`
prefix so they never collide with the C library when you test them in an ordinary
program, which the task does.

```c
size_t ms_strlen(const char *s);
int ms_strcmp(const char *a, const char *b);
char *ms_strcpy(char *dst, const char *src);
char *ms_strchr(const char *s, int c);
void *ms_memset(void *dst, int c, size_t n);
void *ms_memcpy(void *dst, const void *src, size_t n);
void *ms_memmove(void *dst, const void *src, size_t n);
int ms_memcmp(const void *a, const void *b, size_t n);
```

`size_t` and `nullptr` are available without a library: `size_t` comes from
`<stddef.h>`, which a freestanding implementation must provide, and `nullptr` is a C23
keyword.

## The string functions

```c
size_t ms_strlen(const char *s) {
    size_t n = 0;
    while (s[n] != '\0')
        n++;
    return n;
}

int ms_strcmp(const char *a, const char *b) {
    while (*a != '\0' && *a == *b) {
        a++;
        b++;
    }
    return (unsigned char)*a - (unsigned char)*b;
}

char *ms_strcpy(char *dst, const char *src) {
    char *start = dst;
    while ((*dst++ = *src++) != '\0')
        ;
    return start;
}

char *ms_strchr(const char *s, int c) {
    for (;; s++) {
        if (*s == (char)c)
            return (char *)s;
        if (*s == '\0')
            return nullptr;
    }
}
```

Three details are the whole difficulty.

*`strcmp` compares as `unsigned char`.* The standard says so, and a plain `char` may be
signed. With a signed `char`, the byte `0xFF` is `-1` and would sort before `'a'`, so
`strcmp("\xff", "a")` would be negative. Casting each byte to `unsigned char` makes it
255, so it sorts after. Only the sign of the result matters, not its size.

*`strcpy` copies the terminator.* The loop assigns first and tests the value
assigned, so the `'\0'` is copied and then ends the loop. The empty body is a lone
`;` on its own line, which stops a reader (and a compiler's `-Wempty-body` warning)
from thinking you forgot something.

*`strchr` can find the terminator.* `strchr(s, '\0')` is defined to return a pointer
to the `'\0'`, so the loop checks for a match before it checks for the end. Test the
other way round and that case returns `nullptr`.

## The memory functions

The `mem` functions take a count instead of stopping at `'\0'`, so they work on any
bytes. Use `unsigned char` pointers: that is the type C lets you use to look at any
object's bytes.

```c
void *ms_memset(void *dst, int c, size_t n) {
    unsigned char *p = dst;
    for (size_t i = 0; i < n; i++)
        p[i] = (unsigned char)c;
    return dst;
}

void *ms_memcpy(void *dst, const void *src, size_t n) {
    unsigned char *d = dst;
    const unsigned char *s = src;
    for (size_t i = 0; i < n; i++)
        d[i] = s[i];
    return dst;
}

void *ms_memmove(void *dst, const void *src, size_t n) {
    unsigned char *d = dst;
    const unsigned char *s = src;
    if (d < s) {
        for (size_t i = 0; i < n; i++)
            d[i] = s[i];
    } else {
        for (size_t i = n; i > 0; i--)
            d[i - 1] = s[i - 1];
    }
    return dst;
}

int ms_memcmp(const void *a, const void *b, size_t n) {
    const unsigned char *p = a;
    const unsigned char *q = b;
    for (size_t i = 0; i < n; i++)
        if (p[i] != q[i])
            return p[i] - q[i];
    return 0;
}
```

These are the slow versions on purpose. A byte at a time is what the C standard
describes, and it is correct, which is the part you can test. The real `memcpy` in a C
library moves a machine word or a whole vector register per step and has special cases
for alignment and size, and it is one of the most tuned functions on the machine. When
you later link a real library, you get that speed for free; here the goal is to see that
nothing more than these loops sits behind the names.

`memcpy` and `memmove` differ only in what they promise. `memcpy` promises its two
ranges do not overlap and may copy in any order. `memmove` promises the right answer
when they do, which means choosing the direction: if the destination is before the
source, copying forward never overwrites a source byte you still need; if it is after,
you must copy backward. The backward loop counts from `n` down and indexes `i - 1`, so
that the unsigned index never goes negative.

```quiz
id: trace-overlap
question: "`char buf[] = \"abcde\";` then `ms_memcpy(buf + 1, buf, 4);` with the forward byte loop above. What is `buf`?"
options:
  - text: "`aaaaa`: each byte copied is one the loop already overwrote."
    correct: true
    why: "Step by step the loop does buf[1]=buf[0], buf[2]=buf[1], and so on, and each source byte was just overwritten with 'a'. The overlap is why this needs memmove."
  - text: "`aabcd`, the right shift by one."
    why: That is what ms_memmove produces, by copying backward. The forward loop destroys its own input.
  - text: "`abcde`, unchanged, because the ranges overlap and memcpy refuses."
    why: memcpy does not check. Overlapping ranges are undefined behavior, and this loop just writes.
  - text: "`bcdee`, a left shift."
    why: The destination is after the source, so the data moves right, not left.
explain: "With the destination after the source, a forward copy overwrites bytes it has yet to read. `ms_memmove` copies backward in that case and gives `aabcd`."
```

```quiz
id: strcmp-unsigned
question: "What does `ms_strcmp(\"\\xff\", \"a\")` return, and why does the cast to `unsigned char` matter?"
options:
  - text: "A positive number: the byte 0xFF is 255 as an `unsigned char`, which is greater than `'a'`, 97."
    correct: true
    why: The standard compares bytes as unsigned char. If char is signed, 0xFF would be -1 and wrongly sort first.
  - text: "A negative number, because 0xFF is -1."
    why: That is the bug the cast prevents. The standard defines the comparison on unsigned char.
  - text: Zero, because both strings have length 1.
    why: Length is not compared, and the first differing byte decides.
  - text: It is undefined behavior because 0xFF is not ASCII.
    why: Any byte value is a valid element of a string. Nothing about it is undefined.
explain: "`strcmp` orders strings by their bytes read as `unsigned char`, so `0xFF` is greater than `'a'`. Reading it as a signed `char` would reverse the answer."
```

## The compiler calls these for you

You may never write `memcpy`, and the compiler still emits calls to it. A large
struct copy or initialization can become a `memcpy` or `memset` call, as the first lesson
showed with Clang. So any freestanding program has to define the four real
names (`memset`, `memcpy`, `memmove`, `memcmp`) even if no line of its own source
calls them. Under `-ffreestanding` the compiler will not turn your own loops into
those calls, which is why defining the real names as thin wrappers is safe:

```c
#include "ms.h"

void *memset(void *dst, int c, size_t n) { return ms_memset(dst, c, n); }
void *memcpy(void *dst, const void *src, size_t n) { return ms_memcpy(dst, src, n); }
void *memmove(void *dst, const void *src, size_t n) { return ms_memmove(dst, src, n); }
int memcmp(const void *a, const void *b, size_t n) { return ms_memcmp(a, b, n); }
```

The same compiler would otherwise do the opposite. Look at what `-O2` does to `ms.c`
with and without `-ffreestanding`. `nm -u` lists undefined symbols, the functions the
object file needs from somewhere else:

```console
$ gcc -std=c23 -O2 -c ms.c -o ms.o && nm -u ms.o
                 U memset
                 U strlen
$ gcc -std=c23 -O2 -ffreestanding -c ms.c -o ms.o && nm -u ms.o
$ clang -std=c23 -O2 -c ms.c -o ms.o && nm -u ms.o
                 U memset
                 U strlen
$ clang -std=c23 -O2 -ffreestanding -c ms.c -o ms.o && nm -u ms.o
```

Both compilers recognize the idiom: a loop that fills bytes is `memset`, and a loop that
counts to a `'\0'` is `strlen`. Hosted, the optimizer replaces the loop with a call to
the library function, which is a good optimization unless the loop is the library
function. Had `ms_memset` been named `memset`, it would call itself forever. With
`-ffreestanding` neither compiler makes the replacement. Put in the shim and the
program from the first lesson that Clang could not link now builds with either:

```console
$ clang -std=c23 -ffreestanding -fno-stack-protector -nostdlib -static -o implicit implicit.c ms.c compat.c && ./implicit; echo "exit=$?"
exit=7
$ gcc -std=c23 -ffreestanding -fno-stack-protector -nostdlib -static -o implicit implicit.c ms.c compat.c && ./implicit; echo "exit=$?"
exit=7
$ nm implicit | grep " T "
0000000000400120 T _start
000000000040030c T memcmp
0000000000401373 T memcpy
00000000004013a4 T memmove
0000000000401345 T memset
00000000004012b9 T ms_memcmp
00000000004011b8 T ms_memcpy
0000000000401216 T ms_memmove
000000000040116e T ms_memset
0000000000401130 T ms_strchr
000000000040109a T ms_strcmp
00000000004010ed T ms_strcpy
0000000000401067 T ms_strlen
```

Every function in the program is listed, and every one is yours.

```quiz
id: nm-undefined
question: "`gcc -O2 -c ms.c` (hosted) and then `nm -u ms.o` lists `memset` and `strlen`. What does that tell you?"
options:
  - text: "The optimizer turned loops into calls to library functions, so linking with `-nostdlib` would fail with undefined references."
    correct: true
    why: nm -u shows symbols the object needs from elsewhere. -ffreestanding removes them.
  - text: Your code calls `memset` and `strlen` by name somewhere.
    why: It does not. The compiler inserted the calls after recognizing the loops.
  - text: The two functions are defined in `ms.o`.
    why: Defined symbols are listed without U. U means undefined, needed from another file.
  - text: The build is broken, and the object file cannot be used.
    why: In a hosted program the library supplies them at link time and it works fine.
explain: "`U` marks a symbol the file needs from elsewhere. The hosted optimizer replaced your loops with `memset` and `strlen`, so a freestanding link would fail. `-ffreestanding` keeps the loops."
```

## Write the library

```task
id: write-ms
title: Write the string library
goal: |
  In `~/lab/freestanding-c/mini-string`, `ms.h` declares the eight functions and
  `ms.c` stubs them, returning `0` or `nullptr`. Implement them in `ms.c`.

  The checks test each against the C library's behavior in an ordinary build with the
  sanitizers on, then link your `ms.c` into a freestanding program with no C
  library, which fails if any function calls out to one.
hints:
  - "`ms_strcmp` returns the difference of the first differing bytes, read as `unsigned char`."
  - "`ms_memmove` copies forward when `dst < src` and backward otherwise."
  - "`ms_strchr` must return a pointer to the terminator when asked for `'\\0'`."
folder: /home/learner/lab/freestanding-c/mini-string
setup: |
  @include shared/lib.sh
  mkdir -p /home/learner/lab/freestanding-c/mini-string
  cd /home/learner/lab/freestanding-c/mini-string
  force ms.h <<'X'
  #ifndef MS_H
  #define MS_H
  #include <stddef.h>

  size_t ms_strlen(const char *s);
  int ms_strcmp(const char *a, const char *b);
  char *ms_strcpy(char *dst, const char *src);
  char *ms_strchr(const char *s, int c);
  void *ms_memset(void *dst, int c, size_t n);
  void *ms_memcpy(void *dst, const void *src, size_t n);
  void *ms_memmove(void *dst, const void *src, size_t n);
  int ms_memcmp(const void *a, const void *b, size_t n);
  #endif
  X
  keep ms.c <<'X'
  #include "ms.h"

  size_t ms_strlen(const char *s) {
      (void)s;
      return 0;
  }

  int ms_strcmp(const char *a, const char *b) {
      (void)a;
      (void)b;
      return 0;
  }

  char *ms_strcpy(char *dst, const char *src) {
      (void)dst;
      (void)src;
      return nullptr;
  }

  char *ms_strchr(const char *s, int c) {
      (void)s;
      (void)c;
      return nullptr;
  }

  void *ms_memset(void *dst, int c, size_t n) {
      (void)dst;
      (void)c;
      (void)n;
      return nullptr;
  }

  void *ms_memcpy(void *dst, const void *src, size_t n) {
      (void)dst;
      (void)src;
      (void)n;
      return nullptr;
  }

  void *ms_memmove(void *dst, const void *src, size_t n) {
      (void)dst;
      (void)src;
      (void)n;
      return nullptr;
  }

  int ms_memcmp(const void *a, const void *b, size_t n) {
      (void)a;
      (void)b;
      (void)n;
      return 0;
  }
  X
checks:
  - name: strlen and strcmp
    run: |
      cy-test /home/learner/lab/freestanding-c/mini-string <<'C'
      #include <cy/assert.h>
      #include "ms.h"
      CY_TEST(len) {
          CY_ASSERT_EQ(ms_strlen(""), 0);
          CY_ASSERT_EQ(ms_strlen("hello"), 5);
      }
      CY_TEST(cmp) {
          CY_ASSERT_EQ(ms_strcmp("abc", "abc"), 0);
          CY_ASSERT(ms_strcmp("abc", "abd") < 0);
          CY_ASSERT(ms_strcmp("b", "a") > 0);
          CY_ASSERT(ms_strcmp("a", "ab") < 0);
          CY_ASSERT(ms_strcmp("\xff", "a") > 0);
      }
      C
    expect: ok
  - name: strcpy and strchr
    run: |
      cy-test /home/learner/lab/freestanding-c/mini-string <<'C'
      #include <cy/assert.h>
      #include <stdlib.h>
      #include "ms.h"
      CY_TEST(copy) {
          char *d = malloc(6);
          CY_ASSERT(ms_strcpy(d, "hello") == d);
          CY_ASSERT_STR(d, "hello");
          free(d);
      }
      CY_TEST(chr) {
          const char *s = "hello";
          CY_ASSERT(ms_strchr(s, 'l') == s + 2);
          CY_ASSERT(ms_strchr(s, 'z') == nullptr);
          CY_ASSERT(ms_strchr(s, '\0') == s + 5);
      }
      C
    expect: ok
  - name: memset, memcpy, memmove and memcmp
    run: |
      cy-test /home/learner/lab/freestanding-c/mini-string <<'C'
      #include <cy/assert.h>
      #include "ms.h"
      CY_TEST(set) {
          char b[8] = "abcdefg";
          CY_ASSERT(ms_memset(b, 'z', 3) == b);
          CY_ASSERT(b[2] == 'z' && b[3] == 'd');
      }
      CY_TEST(copy) {
          char s[4] = "xyz", d[4] = "...";
          CY_ASSERT(ms_memcpy(d, s, 4) == d);
          CY_ASSERT_STR(d, "xyz");
      }
      CY_TEST(move) {
          char a[] = "abcde";
          ms_memmove(a + 1, a, 4);
          CY_ASSERT_STR(a, "aabcd");
          char b[] = "abcde";
          ms_memmove(b, b + 1, 4);
          CY_ASSERT_STR(b, "bcdee");
      }
      CY_TEST(cmp) {
          CY_ASSERT_EQ(ms_memcmp("abc", "abc", 3), 0);
          CY_ASSERT(ms_memcmp("abc", "abd", 3) < 0);
          CY_ASSERT(ms_memcmp("\xff", "\x01", 1) > 0);
          CY_ASSERT_EQ(ms_memcmp("abc", "abd", 2), 0);
      }
      C
    expect: ok
  - name: The library links into a program with no C library
    run: |
      cd /home/learner/lab/freestanding-c/mini-string
      d=$(mktemp -d)
      cat > $d/main.c <<'C'
      #include "ms.h"

      [[noreturn]] void _start(void) {
          char buf[16];
          long bad = 0;
          bad += ms_strlen("hello") != 5;
          ms_strcpy(buf, "abc");
          bad += ms_strcmp(buf, "abc") != 0;
          ms_memset(buf, 'z', 4);
          bad += buf[3] != 'z';
          bad += ms_strchr("hello", 'l') == nullptr;
          register long x8 __asm__("x8") = 94;
          register long x0 __asm__("x0") = bad;
          __asm__ volatile ("svc #0" : : "r"(x8), "r"(x0) : "memory");
          __builtin_unreachable();
      }
      C
      gcc -std=c23 -O2 -ffreestanding -fno-stack-protector -nostdlib -static -I. $d/main.c ms.c -o $d/prog 2>&1 | head -3
      $d/prog
      echo "exit=$?"
    expect: exit=0
solution: |
  cd /home/learner/lab/freestanding-c/mini-string
  cat > ms.c <<'C'
  #include "ms.h"

  size_t ms_strlen(const char *s) {
      size_t n = 0;
      while (s[n] != '\0')
          n++;
      return n;
  }

  int ms_strcmp(const char *a, const char *b) {
      while (*a != '\0' && *a == *b) {
          a++;
          b++;
      }
      return (unsigned char)*a - (unsigned char)*b;
  }

  char *ms_strcpy(char *dst, const char *src) {
      char *start = dst;
      while ((*dst++ = *src++) != '\0')
          ;
      return start;
  }

  char *ms_strchr(const char *s, int c) {
      for (;; s++) {
          if (*s == (char)c)
              return (char *)s;
          if (*s == '\0')
              return nullptr;
      }
  }

  void *ms_memset(void *dst, int c, size_t n) {
      unsigned char *p = dst;
      for (size_t i = 0; i < n; i++)
          p[i] = (unsigned char)c;
      return dst;
  }

  void *ms_memcpy(void *dst, const void *src, size_t n) {
      unsigned char *d = dst;
      const unsigned char *s = src;
      for (size_t i = 0; i < n; i++)
          d[i] = s[i];
      return dst;
  }

  void *ms_memmove(void *dst, const void *src, size_t n) {
      unsigned char *d = dst;
      const unsigned char *s = src;
      if (d < s) {
          for (size_t i = 0; i < n; i++)
              d[i] = s[i];
      } else {
          for (size_t i = n; i > 0; i--)
              d[i - 1] = s[i - 1];
      }
      return dst;
  }

  int ms_memcmp(const void *a, const void *b, size_t n) {
      const unsigned char *p = a;
      const unsigned char *q = b;
      for (size_t i = 0; i < n; i++)
          if (p[i] != q[i])
              return p[i] - q[i];
      return 0;
  }
  C
  gcc -std=c23 -Wall -Wextra -O2 -ffreestanding -c ms.c -o /dev/null && echo compiled
```

````mistakes
The failure that is specific to this lesson is a freestanding link that needs a
library function you did not provide. The cause is usually a loop the optimizer
recognized, or a call to a function you forgot was in the C library:

```c
#include <string.h>
#include "ms.h"

size_t ms_strlen(const char *s) {
    return strlen(s);
}
```

Linked with `-nostdlib` and no C library, the program fails the way every missing
function does, naming the caller and the callee. GCC and Clang print the same linker
line and differ only in the last one:

```console
$ gcc -std=c23 -ffreestanding -fno-stack-protector -nostdlib -static -o prog main.c ms.c
/usr/bin/aarch64-linux-gnu-ld.bfd: /tmp/ccqtuGLk.o: in function `ms_strlen':
ms.c:(.text+0x10): undefined reference to `strlen'
collect2: error: ld returned 1 exit status
$ clang -std=c23 -ffreestanding -fno-stack-protector -nostdlib -static -o prog main.c ms.c
/usr/bin/aarch64-linux-gnu-ld.bfd: /tmp/ms-e33b7d.o: in function `ms_strlen':
ms.c:(.text+0x11): undefined reference to `strlen'
clang: error: linker command failed with exit code 1 (use -v to see invocation)
```

Check a library like this before linking, with `nm -u ms.o`: a clean freestanding object
prints nothing. The same list from a hosted `-O2` build, shown above, is the other way
this appears: loops that become `memset` and `strlen` calls you did not write. The
fix is `-ffreestanding`, and for the four the compiler may still call on its own,
defining them under their real names.

Two quiet mistakes pass most tests and fail on edge cases. Comparing `char` instead of
`unsigned char` in `strcmp` and `memcmp` gets the order wrong for bytes above 127.
Copying forward in `memmove` when the ranges overlap and the destination is later
silently smears the data. Both are why the task tests those cases.
````
