---
id: mini-printf
title: A mini printf
summary: "Format integers and strings into a buffer with a variadic function built on stdarg, turn a number into digits by hand, and send the finished line to the kernel with one write."
minutes: 22
objectives:
  - Walk a format string with a variadic function using va_list and va_arg
  - Convert an integer to decimal or hexadecimal digits without a library
  - Follow snprintf's contract for truncation, the terminator and the return value
sources:
  - title: "cppreference: Variadic arguments"
    url: https://en.cppreference.com/w/c/variadic
  - title: "cppreference: snprintf"
    url: https://en.cppreference.com/w/c/io/fprintf
  - title: write(2)
    url: https://man7.org/linux/man-pages/man2/write.2.html
resources:
  - title: "Effective C, 2nd edition: Input and output"
    url: https://nostarch.com/effective-c-2nd-edition
    kind: book
    note: Formatted output in the standard library, the version this lesson shrinks.
---

`printf("%d items", n)` is the first function most programmers learn and the one they
understand least. There is no magic in it. It is a loop over the format string that
copies characters until it finds a `%`, then looks at the next character to decide how
to turn the next argument into text. Here is a smaller version, `mini_printf`, running
in a program with no C library:

```c
mini_printf("hello, %s: %d items, 0x%x, %c, 100%%\n", "world", -42, 255, 'z');
mini_printf("%u\n", 4294967295u);
```

```console
$ gcc -std=c23 -Wall -Wextra -ffreestanding -fno-stack-protector -nostdlib -static demo/hello.c fmt.c out.c ms.c -o hello && ./hello
hello, world: -42 items, 0xff, z, 100%
4294967295
$ clang -std=c23 -Wall -Wextra -ffreestanding -fno-stack-protector -nostdlib -static demo/hello.c fmt.c out.c ms.c -o hello2 && ./hello2
hello, world: -42 items, 0xff, z, 100%
4294967295
```

The program is 10520 bytes and links nothing but the four files named on the command
line. The rest of the lesson builds those files.

## Variadic functions and stdarg

A function declared with `...` takes any number of extra arguments, and the compiler
gives it no types for them. The header `<stdarg.h>`, one of the headers a freestanding
program may use, provides the tools to read them back, and you must say the type.

```c
#include <stdarg.h>

int mini_vsnprintf(char *buf, size_t cap, const char *fmt, va_list ap);
```

`va_list` is the cursor. `va_start(ap, last)` points it at the first extra argument
after the named parameter `last`, `va_arg(ap, T)` returns the next one as type `T` and
advances, and `va_end(ap)` cleans up. Two rules cause most of the bugs. The type you
ask for must match the type the caller passed, because the cursor only knows
the size you tell it. And small types are widened when they pass through `...`: a
`char` or `short` arrives as an `int`, so you read an `int` and cast. A `%c` conversion
therefore reads `int`.

The core function takes a `va_list` rather than `...` so that wrappers can forward
their own arguments to it. The `v` in `vsnprintf` means that, in the real library too.

## One output rule: write into a bounded buffer

The real `snprintf` has a contract worth copying exactly, because every caller
relies on it. It writes at most `cap` bytes, including a terminating `'\0'`. If the
output does not fit, it truncates, still terminates, and *returns the length the full
output would have had*. A caller can pass `nullptr` and `0` to measure the length
first, then allocate and call again. To get this right without sprinkling checks
everywhere, all output goes through one function that counts every character and stores
only the ones that fit:

```c
struct sink {
    char *buf;
    size_t cap;
    size_t len;
};

static void put(struct sink *s, char c) {
    if (s->cap > 0 && s->len < s->cap - 1)
        s->buf[s->len] = c;
    s->len++;
}
```

`len` always counts, so it becomes the return value. A byte is stored only while there
is room for it plus the terminator. When `cap` is 0 nothing is stored and `buf` is
never touched, which is why a `nullptr` is safe.

## Digits by hand

To print `1234` in base 10, take it modulo 10 to get the last digit `4`, divide by 10
to drop it, and repeat. The digits arrive last first, so collect them in a small buffer
and write them out backward. The same loop with base 16 prints hex, and a lookup string
turns a number below 16 into its character:

```c
static void put_unsigned(struct sink *s, unsigned long value, unsigned base) {
    char digits[24];
    int n = 0;
    do {
        digits[n++] = "0123456789abcdef"[value % base];
        value /= base;
    } while (value != 0);
    while (n > 0)
        put(s, digits[--n]);
}
```

It is a `do ... while` so that `0` prints as `0`: a plain `while (value != 0)` would
print nothing. A 64-bit number has at most 20 decimal digits, so 24 bytes is enough.

Signed numbers add one wrinkle. `%d` prints a minus sign and then the magnitude, and
the obvious `v = -v` is undefined behavior for the most negative `int`, whose negation
does not fit. Widening to `long` first, which holds `2147483648`, makes the negation
safe:

```c
case 'd': {
    long v = va_arg(ap, int);
    if (v < 0) {
        put(&s, '-');
        v = -v;
    }
    put_unsigned(&s, (unsigned long)v, 10);
    break;
}
```

## The whole function

```c
int mini_vsnprintf(char *buf, size_t cap, const char *fmt, va_list ap) {
    struct sink s = { buf, cap, 0 };
    for (; *fmt != '\0'; fmt++) {
        if (*fmt != '%') {
            put(&s, *fmt);
            continue;
        }
        if (*++fmt == '\0') {
            put(&s, '%');
            break;
        }
        switch (*fmt) {
        case 'd': {
            long v = va_arg(ap, int);
            if (v < 0) {
                put(&s, '-');
                v = -v;
            }
            put_unsigned(&s, (unsigned long)v, 10);
            break;
        }
        case 'u':
            put_unsigned(&s, va_arg(ap, unsigned), 10);
            break;
        case 'x':
            put_unsigned(&s, va_arg(ap, unsigned), 16);
            break;
        case 'c':
            put(&s, (char)va_arg(ap, int));
            break;
        case 's': {
            const char *str = va_arg(ap, const char *);
            if (str == nullptr)
                str = "(null)";
            while (*str != '\0')
                put(&s, *str++);
            break;
        }
        case '%':
            put(&s, '%');
            break;
        default:
            put(&s, '%');
            put(&s, *fmt);
            break;
        }
    }
    if (cap > 0)
        buf[s.len < cap ? s.len : cap - 1] = '\0';
    return (int)s.len;
}
```

A conversion this function does not know is printed as written rather than skipped,
and a `%` at the very end is printed as a `%`. Printing `(null)` for a null string is a
courtesy the standard does not guarantee, and costs one line.

## What is left out

A real `printf` has much more: field widths (`%5d`), zero padding (`%05d`),
precision (`%.3s`), the length modifiers (`%ld`, `%zu`, `%lld`), `%p` for pointers,
`%o`, and the floating-point conversions. Most of those are the same shape as what you
have, a few more cases in the same switch. Floating point is the exception. Printing a
`double` correctly, so that reading the text back gives the same number, is a research
problem with published algorithms, and it is the main reason a tiny `printf` for a
kernel or a microcontroller usually leaves `%f` out. Adding `%ld` and `%zu` to this
version means reading a `long` or a `size_t` with `va_arg` instead of an `int`, and is a
good exercise once the lesson's tests pass.

## From a buffer to the screen

Two thin wrappers finish the job. `mini_snprintf` forwards its `...` to the core
function with `va_start`. `mini_printf` formats into a line buffer on the stack and
sends it to descriptor 1 with a single `write` from the last lesson:

```c
int mini_printf(const char *fmt, ...) {
    char line[256];
    va_list ap;
    va_start(ap, fmt);
    int n = mini_vsnprintf(line, sizeof line, fmt, ap);
    va_end(ap);
    size_t len = (size_t)n < sizeof line ? (size_t)n : sizeof line - 1;
    sys_write(1, line, len);
    return n;
}
```

One `write` per call is the other half of why a real `printf` buffers: each system call
costs a trip into the kernel, and the output of the earlier `strace` shows what two per
line looks like. A line longer than 255 bytes is truncated here; a real implementation
would loop or flush.

```quiz
id: va-promotion
question: "A caller passes `'z'` to `mini_printf(\"%c\", 'z')`. How must `mini_vsnprintf` read it?"
options:
  - text: "With `va_arg(ap, int)`, then cast to `char`, because a `char` is promoted to `int` through `...`."
    correct: true
    why: Default argument promotions widen char and short to int in variable arguments, so int is the type that was passed.
  - text: "With `va_arg(ap, char)`, the type that was passed."
    why: The promoted type was passed. Asking for char is undefined behavior, and both compilers warn.
  - text: "With `va_arg(ap, long)`, to be safe."
    why: The size must match exactly. Reading long when int was passed reads the wrong bytes on some targets.
  - text: It needs no `va_arg`, and the value is in the format string.
    why: The format string has only the `%c`. The character itself is an argument.
explain: "Arguments passed through `...` undergo the default promotions: `char` and `short` become `int`. `va_arg` must name the promoted type, so `%c` reads an `int` and casts."
```

```quiz
id: trace-truncate
question: "`int n = mini_snprintf(buf, 6, \"hello %s\", \"world\");` What are `buf` and `n`?"
options:
  - text: "`buf` is `\"hello\"` and `n` is 11."
    correct: true
    why: Five characters fit with the terminator in 6 bytes. The return value is the full length, 11, so the caller knows output was cut.
  - text: "`buf` is `\"hello \"` and `n` is 6."
    why: Six bytes hold five characters and the terminator, and the return value counts the whole output, not what was stored.
  - text: "`buf` is `\"hello world\"` and `n` is 11."
    why: That would write past the 6-byte limit. The function must stop storing at cap - 1.
  - text: "`buf` is unchanged and `n` is -1."
    why: snprintf truncates and reports the length it wanted. It does not fail.
explain: "Output is cut to `cap - 1` characters and terminated, and the return value is the length the whole output would have had, 11, which is how callers detect truncation."
```

## Write the formatter

```task
id: write-format
title: Write the formatter
goal: |
  In `~/lab/freestanding-c/mini-printf`, `fmt.c` holds `mini_vsnprintf`, stubbed to
  return `0`. The wrappers `mini_snprintf` and `mini_printf` in `out.c`, the system call
  header and the string library are finished, and `demo/hello.c` is a freestanding
  program that calls `mini_printf`.

  Implement `mini_vsnprintf` for `%d`, `%u`, `%x`, `%c`, `%s` (printing `(null)` for a
  null pointer) and `%%`, with `snprintf`'s truncation rules and return value.
  Everything else is copied as written.
hints:
  - "Count every character in one `put` helper, and store a byte only while `len < cap - 1`."
  - "Read `%d` as an `int` into a `long` before negating, so the smallest `int` works."
  - "End with a terminator at index `min(len, cap - 1)` when `cap > 0`, and return `len`."
folder: /home/learner/lab/freestanding-c/mini-printf
setup: |
  @include shared/lib.sh
  @include shared/sys.sh
  @include shared/ms.sh
  mkdir -p /home/learner/lab/freestanding-c/mini-printf/demo
  cd /home/learner/lab/freestanding-c/mini-printf
  sys_full
  ms_ref
  force fmt.h <<'X'
  #ifndef FMT_H
  #define FMT_H
  #include <stdarg.h>
  #include <stddef.h>

  int mini_vsnprintf(char *buf, size_t cap, const char *fmt, va_list ap);
  int mini_snprintf(char *buf, size_t cap, const char *fmt, ...);
  int mini_printf(const char *fmt, ...);
  #endif
  X
  force out.c <<'X'
  #include "fmt.h"
  #include "sys.h"

  int mini_snprintf(char *buf, size_t cap, const char *fmt, ...) {
      va_list ap;
      va_start(ap, fmt);
      int n = mini_vsnprintf(buf, cap, fmt, ap);
      va_end(ap);
      return n;
  }

  int mini_printf(const char *fmt, ...) {
      char line[256];
      va_list ap;
      va_start(ap, fmt);
      int n = mini_vsnprintf(line, sizeof line, fmt, ap);
      va_end(ap);
      size_t len = (size_t)n < sizeof line ? (size_t)n : sizeof line - 1;
      sys_write(1, line, len);
      return n;
  }
  X
  force demo/hello.c <<'X'
  #include "../fmt.h"
  #include "../sys.h"

  [[noreturn]] __attribute__((force_align_arg_pointer)) void _start(void) {
      mini_printf("hello, %s: %d items, 0x%x, %c, 100%%\n", "world", -42, 255, 'z');
      mini_printf("%u\n", 4294967295u);
      sys_exit(0);
  }
  X
  keep fmt.c <<'X'
  #include "fmt.h"

  int mini_vsnprintf(char *buf, size_t cap, const char *fmt, va_list ap) {
      (void)buf;
      (void)cap;
      (void)fmt;
      (void)ap;
      return 0;
  }
  X
checks:
  - name: integers in decimal and hex
    run: |
      cy-test /home/learner/lab/freestanding-c/mini-printf <<'C'
      #include <cy/assert.h>
      #include "fmt.h"
      CY_TEST(ints) {
          char b[64];
          CY_ASSERT_EQ(mini_snprintf(b, sizeof b, "%d", 0), 1);
          CY_ASSERT_STR(b, "0");
          mini_snprintf(b, sizeof b, "%d|%d", 42, -7);
          CY_ASSERT_STR(b, "42|-7");
          mini_snprintf(b, sizeof b, "%d", -2147483647 - 1);
          CY_ASSERT_STR(b, "-2147483648");
          mini_snprintf(b, sizeof b, "%u", 4294967295u);
          CY_ASSERT_STR(b, "4294967295");
          mini_snprintf(b, sizeof b, "%x|%x", 255u, 0u);
          CY_ASSERT_STR(b, "ff|0");
      }
      C
    expect: ok
  - name: strings, characters and percent signs
    run: |
      cy-test /home/learner/lab/freestanding-c/mini-printf <<'C'
      #include <cy/assert.h>
      #include "fmt.h"
      CY_TEST(text) {
          char b[64];
          mini_snprintf(b, sizeof b, "<%s|%c|%%>", "hi", 'Q');
          CY_ASSERT_STR(b, "<hi|Q|%>");
          mini_snprintf(b, sizeof b, "%s", (const char *)nullptr);
          CY_ASSERT_STR(b, "(null)");
          mini_snprintf(b, sizeof b, "no conversions");
          CY_ASSERT_STR(b, "no conversions");
      }
      C
    expect: ok
  - name: truncation and the return value
    run: |
      cy-test /home/learner/lab/freestanding-c/mini-printf <<'C'
      #include <cy/assert.h>
      #include "fmt.h"
      CY_TEST(trunc) {
          char b[6];
          int n = mini_snprintf(b, sizeof b, "hello %s", "world");
          CY_ASSERT_STR(b, "hello");
          CY_ASSERT_EQ(n, 11);
          CY_ASSERT_EQ(mini_snprintf(nullptr, 0, "%d", 12345), 5);
          char one[1] = {'x'};
          CY_ASSERT_EQ(mini_snprintf(one, 1, "abc"), 3);
          CY_ASSERT_EQ(one[0], 0);
      }
      C
    expect: ok
  - name: The freestanding demo prints its two lines
    run: |
      cd /home/learner/lab/freestanding-c/mini-printf
      gcc -std=c23 -ffreestanding -fno-stack-protector -nostdlib -static demo/hello.c fmt.c out.c ms.c -o /tmp/mini-printf-demo 2>&1 | head -3
      /tmp/mini-printf-demo
    expect: |
      hello, world: -42 items, 0xff, z, 100%
      4294967295
solution: |
  cd /home/learner/lab/freestanding-c/mini-printf
  cat > fmt.c <<'C'
  #include "fmt.h"

  struct sink {
      char *buf;
      size_t cap;
      size_t len;
  };

  static void put(struct sink *s, char c) {
      if (s->cap > 0 && s->len < s->cap - 1)
          s->buf[s->len] = c;
      s->len++;
  }

  static void put_unsigned(struct sink *s, unsigned long value, unsigned base) {
      char digits[24];
      int n = 0;
      do {
          digits[n++] = "0123456789abcdef"[value % base];
          value /= base;
      } while (value != 0);
      while (n > 0)
          put(s, digits[--n]);
  }

  int mini_vsnprintf(char *buf, size_t cap, const char *fmt, va_list ap) {
      struct sink s = { buf, cap, 0 };
      for (; *fmt != '\0'; fmt++) {
          if (*fmt != '%') {
              put(&s, *fmt);
              continue;
          }
          if (*++fmt == '\0') {
              put(&s, '%');
              break;
          }
          switch (*fmt) {
          case 'd': {
              long v = va_arg(ap, int);
              if (v < 0) {
                  put(&s, '-');
                  v = -v;
              }
              put_unsigned(&s, (unsigned long)v, 10);
              break;
          }
          case 'u':
              put_unsigned(&s, va_arg(ap, unsigned), 10);
              break;
          case 'x':
              put_unsigned(&s, va_arg(ap, unsigned), 16);
              break;
          case 'c':
              put(&s, (char)va_arg(ap, int));
              break;
          case 's': {
              const char *str = va_arg(ap, const char *);
              if (str == nullptr)
                  str = "(null)";
              while (*str != '\0')
                  put(&s, *str++);
              break;
          }
          case '%':
              put(&s, '%');
              break;
          default:
              put(&s, '%');
              put(&s, *fmt);
              break;
          }
      }
      if (cap > 0)
          buf[s.len < cap ? s.len : cap - 1] = '\0';
      return (int)s.len;
  }
  C
  gcc -std=c23 -Wall -Wextra -ffreestanding -fno-stack-protector -nostdlib -static demo/hello.c fmt.c out.c ms.c -o hello && ./hello
```

````mistakes
Reading a promoted type by its original name is the variadic mistake to know, because
it compiles. Both compilers warn, in different words, and both say the same thing: the
type you named is never the type that arrives.

```c
#include <stdarg.h>

int first_char(int n, ...) {
    va_list ap;
    va_start(ap, n);
    char c = (char)va_arg(ap, char);
    va_end(ap);
    return c;
}
```

```console
$ gcc -std=c23 -Wall -Wextra -c vabad.c -o /dev/null
vabad.c: In function 'first_char':
vabad.c:3:20: warning: unused parameter 'n' [-Wunused-parameter]
    3 | int first_char(int n, ...) {
      |                ~~~~^
vabad.c:6:14: warning: 'char' is promoted to 'int' when passed through '...'
    6 |     char c = (char)va_arg(ap, char);
      |              ^
vabad.c:6:14: note: (so you should pass 'int' not 'char' to 'va_arg')
vabad.c:6:14: note: if this code is reached, the program will abort
$ clang -std=c23 -Wall -Wextra -c vabad.c -o /dev/null
vabad.c:6:31: warning: second argument to 'va_arg' is of promotable type 'char'; this va_arg has undefined behavior because arguments will be promoted to 'int' [-Wvarargs]
    6 |     char c = (char)va_arg(ap, char);
      |                               ^~~~
1 warning generated.
```

GCC's `-Wunused-parameter` also fires because it does not count `va_start` as a use of
`n`, and its second note says that reaching the code aborts the program. Clang names the
flag `-Wvarargs` and says "undefined behavior". Neither promotes the warning to an error, so a build that does
not read warnings ships the bug.

Two other mistakes belong to the formatter itself. Testing `while (value != 0)` instead
of using `do ... while` prints nothing for `0`. Writing `v = -v` on an `int` for `%d`
is undefined behavior for `INT_MIN`, which is why the code widens first and why the
checks include `-2147483648`.
````
