---
id: integer-overflow
title: "Overflow in size computations"
summary: "A multiplication that sizes an allocation wraps silently when an attacker picks the count, so malloc returns a small block that the loop then overflows; check the product with ckd_mul or let calloc and reallocarray do it."
minutes: 20
objectives:
  - "Show how malloc(count * size) wraps and turns into a heap overflow"
  - "Compute an allocation size safely with ckd_mul, calloc or reallocarray"
  - "Catch the wrap with ASan, and with Clang's unsigned-overflow check"
sources:
  - title: "N3220 (C23 working draft): Checked integer arithmetic"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
  - title: "cppreference: stdckdint.h"
    url: https://en.cppreference.com/w/c/numeric/stdckdint
  - title: "malloc(3), calloc and reallocarray"
    url: https://man7.org/linux/man-pages/man3/malloc.3.html
  - title: "Clang: UndefinedBehaviorSanitizer"
    url: https://clang.llvm.org/docs/UndefinedBehaviorSanitizer.html
resources:
  - title: "SEI CERT C: MEM35-C, allocate sufficient memory for an object"
    url: https://wiki.sei.cmu.edu/confluence/display/c/MEM35-C.+Allocate+sufficient+memory+for+an+object
    kind: reference
    note: The rule behind this lesson, with the sizing patterns it accepts.
  - title: "SEI CERT C: INT30-C, ensure that unsigned integer operations do not wrap"
    url: https://wiki.sei.cmu.edu/confluence/display/c/INT30-C.+Ensure+that+unsigned+integer+operations+do+not+wrap
    kind: reference
    note: The arithmetic rule that MEM35-C leans on.
---

A binary protocol often starts a message with a count: "the next 1000 records follow".
Your parser reads the count, allocates room for that many records, and fills them in.
The count came from the network, so the sender chose it. If the arithmetic that turns a
count into a byte size can wrap, the sender picks a count whose wrapped size is tiny,
`malloc` hands back a small block, and your loop writes the real number of records into
it. The allocator did nothing wrong. The size you asked for was a lie.

You met the arithmetic in [[types-and-arithmetic]]: unsigned multiplication is defined
to wrap modulo 2^64 for a 64-bit `size_t`. That is exactly what makes it dangerous as
an input to `malloc`: the wrap is legal, silent, and the program carries on with the
wrong number.

## How a product wraps

Each record is 16 bytes. A hostile count of `0x1000000000000001` is a valid `size_t`.
Multiplied by 16, the true result needs 65 bits, and the top one is dropped:

```text
count          = 0x1000000000000001      (1152921504606846977 records)
sizeof(entry)  = 16
true product   = 0x10000000000000010     (65 bits)
                   ^ bit 64: lost
stored product = 0x00000000000000010     = 16 bytes
```

The request is for 16 bytes, one record's worth, while the loop that follows thinks it
has room for 1152921504606846977 of them. Here is the whole bug in a small program:

```c
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

struct entry {
    uint64_t key;
    uint64_t value;
};

/* count comes from a packet header, so the sender chose it */
static struct entry *table_new(size_t count) {
    struct entry *t = malloc(count * sizeof(struct entry));
    if (!t) return nullptr;
    for (size_t i = 0; i < 2; i++) {
        t[i].key = i;
        t[i].value = i * 100;
    }
    return t;
}

int main(void) {
    size_t count = 0x1000000000000001;
    printf("count * sizeof(struct entry) = %zu\n", count * sizeof(struct entry));
    struct entry *t = table_new(count);
    printf("allocated\n");
    free(t);
    return 0;
}
```

The loop writes only two records so the program is small, but two records is already one
too many for a 16-byte block. Built plainly, the compiler says nothing, and the run
does not even print:

```console
$ gcc -std=c23 -Wall -Wextra main.c -o plain; ./plain; echo "exit=$?"
Fatal glibc error: malloc.c:2371 (sysmalloc): assertion failed: (old_top == initial_top (av) && old_size == 0) || ((unsigned long) (old_size) >= MINSIZE && prev_inuse (old_top) && ((unsigned long) old_end & (pagesize - 1)) == 0)
Aborted (core dumped)
exit=134
```

The write past the block landed on the allocator's own bookkeeping, and the next
allocation, inside `printf`, tripped over it. The crash is far from the bug, and the
line that printed the wrapped product never reached the screen, because the output was
still buffered when the process died. A crash like this is the kind you get when you are
lucky. Under AddressSanitizer the bug is named at the line that wrote:

```console
$ gcc -std=c23 -Wall -Wextra -g -fsanitize=address main.c -o prog && ./prog 2>&1 | head -12
=================================================================
==79018==ERROR: AddressSanitizer: heap-buffer-overflow on address 0x7b56d51e0020 at pc 0x556f84e992ba bp 0x7ffc044e6120 sp 0x7ffc044e6110
WRITE of size 8 at 0x7b56d51e0020 thread T0
    #0 0x556f84e992b9 in table_new /home/learner/cap/ovf/main.c:15
    #1 0x556f84e9935e in main /home/learner/cap/ovf/main.c:24
    #2 0x7f36d5f22600 in __libc_start_call_main ../sysdeps/nptl/libc_start_call_main.h:59
    #3 0x7f36d5f22717 in __libc_start_main_impl ../csu/libc-start.c:360
    #4 0x556f84e99184 in _start (/home/learner/cap/ovf/prog+0x1184) (BuildId: aad48a51e54219d6253140afc57b6bd35f535ce6)

0x7b56d51e0020 is located 0 bytes after 16-byte region [0x7b56d51e0010,0x7b56d51e0020)
allocated by thread T0 here:
    #0 0x7f36d624460f in malloc ../../../../src/libsanitizer/asan/asan_malloc_linux.cpp:67
```

The report says "0 bytes after 16-byte region": the 16 bytes are the wrapped product,
and the write at `t[1]` is the second record. ASan tells you where the damage is, but it
does not tell you that the multiplication wrapped. Clang can, with a check that GCC does
not have, `-fsanitize=unsigned-integer-overflow`. It is not part of
`-fsanitize=undefined` because unsigned wrap is defined behavior, so you ask for it by
name:

```console
$ clang -std=c23 -Wall -fsanitize=unsigned-integer-overflow -g main.c -o p2 && ./p2 2>&1 | head -3
main.c:23:58: runtime error: unsigned integer overflow: 1152921504606846977 * 16 cannot be represented in type 'unsigned long'
SUMMARY: UndefinedBehaviorSanitizer: undefined-behavior main.c:23:58
main.c:12:36: runtime error: unsigned integer overflow: 1152921504606846977 * 16 cannot be represented in type 'unsigned long'
```

That is the cause, named with both operands. Use it in test builds; it is too noisy for
code that wraps on purpose, such as hash functions.

## The fix: check the product before you use it

C23's `<stdckdint.h>` gives `ckd_mul`, which you used for arithmetic in an earlier
lesson. For sizing it does the one thing the plain `*` cannot: it tells you the true
product did not fit, so you refuse before calling `malloc`. The standard library has
two functions that do the same check inside, and both appear below:

```c
#define _GNU_SOURCE
#include <stdckdint.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

struct entry {
    uint64_t key;
    uint64_t value;
};

static struct entry *table_new(size_t count) {
    size_t bytes;
    if (ckd_mul(&bytes, count, sizeof(struct entry))) return nullptr;
    struct entry *t = malloc(bytes);
    if (!t) return nullptr;
    for (size_t i = 0; i < count && i < 2; i++) {
        t[i].key = i;
        t[i].value = i * 100;
    }
    return t;
}

int main(void) {
    volatile size_t hostile = 0x1000000000000001; /* what the packet header said */

    struct entry *t = table_new(hostile);
    printf("hostile count: %s\n", t ? "allocated" : "refused");
    free(t);

    t = table_new(1000);
    printf("honest count: %s\n", t ? "allocated" : "refused");
    free(t);

    /* the library functions do the same check themselves */
    void *a = calloc(hostile, sizeof(struct entry));
    void *b = reallocarray(nullptr, hostile, sizeof(struct entry));
    printf("calloc: %s, reallocarray: %s\n", a ? "allocated" : "refused", b ? "allocated" : "refused");
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog && ./prog; echo "exit=$?"
hostile count: refused
honest count: allocated
calloc: refused, reallocarray: refused
exit=0
```

```console
$ clang -std=c23 -Wall -Wextra main.c -o c && ./c
hostile count: refused
honest count: allocated
calloc: refused, reallocarray: refused
```

`ckd_mul(&bytes, count, sizeof(struct entry))` stores the product in `bytes` and
returns `true` when it did not fit, so the early `return nullptr` is the refusal. The
caller gets NULL, the same answer as running out of memory, and has to handle it. This
is the shape to remember: **check, then allocate, then use**. Three notes on the rest:

- **`calloc(n, size)`** takes the two factors separately precisely so the library can
  multiply them safely, and it returns NULL when the product overflows. It also zeroes
  the block, which costs time you may not need.
- **`reallocarray(ptr, n, size)`** is `realloc` with the same check. It is POSIX and
  needs `_GNU_SOURCE` (or `_DEFAULT_SOURCE`) before the includes under `-std=c23`, as
  the first line shows. With a null first argument it is a safe `malloc(n * size)`.
- `volatile` on `hostile` only keeps the compiler from folding the constant and
  warning at compile time; it is not part of the pattern.

Plain `malloc(n * size)` is correct only when you can prove the product cannot wrap,
which means a range check on `n` you can point to. Anywhere the count is read from
input, use one of the three forms above.

## The same trap in a sum

A product is not the only place. Adding two lengths into a field narrower than the
sum is the same bug, and `ckd_add` checks it the same way:

```c
#include <stdckdint.h>
#include <stdint.h>
#include <stdio.h>

int main(void) {
    uint16_t header = 65000, payload = 1000, total;

    total = header + payload;
    printf("plain add: total = %u\n", total);

    if (ckd_add(&total, header, payload))
        printf("checked add: %u + %u does not fit in 16 bits\n", header, payload);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog && ./prog
plain add: total = 464
checked add: 65000 + 1000 does not fit in 16 bits
```

`65000 + 1000` is `66000`, which does not fit in a `uint16_t`; the plain version stores
`66000 - 65536 = 464` and carries on, and a frame claiming to be 464 bytes long is read
as 464 bytes. `ckd_add` writes the result type's own wrapped value into `total` and
returns `true`, so you test its return and never use `total` in that case.

## Check yourself

```quiz
id: wrapped-product
question: "On a 64-bit machine, `size_t count = 0x2000000000000000;` and `malloc(count * 8)`. How many bytes does `malloc` receive?"
options:
  - text: "0, because 2^61 times 8 is 2^64, which wraps to zero."
    correct: true
    why: "The true product is 2^64, one more than SIZE_MAX, so the 64-bit result is 0."
  - text: "2^64, a request too large to satisfy, so malloc returns NULL."
    why: "size_t cannot hold 2^64; the multiplication wrapped before malloc was called."
  - text: "The call is undefined behavior, so nothing is guaranteed."
    why: "Unsigned multiplication is defined to wrap; the result is exactly 0."
  - text: "8, since the high bits are ignored."
    why: "The factor of 8 is multiplied in; the wrap leaves 0, not 8."
explain: "`2^61 * 8 = 2^64`, which is 0 modulo 2^64. `malloc(0)` returns a tiny or NULL block, and the loop then writes `count` records into it."
```

```quiz
id: which-detects
question: "A parser multiplies a count read from the network by a record size and passes the result to malloc. Which choice stops the overflow?"
options:
  - text: "`if (ckd_mul(&bytes, count, sizeof(struct entry))) return nullptr;` before `malloc(bytes)`."
    correct: true
    why: "ckd_mul reports that the true product did not fit, so the allocation is refused before it is made."
  - text: "`if (count * sizeof(struct entry) < count) return nullptr;`"
    why: "A check done on the wrapped product is not reliable; for some values the wrap lands above count and passes."
  - text: "Compile with -fsanitize=address and keep the same code."
    why: "ASan finds the overflow in a test run; it does not make the shipped program refuse a hostile count."
  - text: "Declare the count as `volatile`."
    why: "volatile only forbids optimizations on the variable; the multiplication still wraps."
explain: "The check has to happen on the arithmetic, before the allocation. `ckd_mul`, `calloc` and `reallocarray` all do it correctly; a hand-written `a * b < a` test does not."
```

```quiz
id: ckd-add-trace
question: "`uint8_t r; bool o = ckd_add(&r, (uint8_t)200, (uint8_t)100);` What are `o` and `r`?"
options:
  - text: "`o` is true and `r` is 44."
    correct: true
    why: "200 + 100 is 300, which does not fit in 8 bits; ckd_add reports true and stores 300 mod 256, which is 44."
  - text: "`o` is false and `r` is 44."
    why: "The sum does not fit in a uint8_t, so the return value is true."
  - text: "`o` is true and `r` is 300."
    why: "A uint8_t cannot hold 300; r gets the wrapped value 44."
  - text: "It is undefined behavior."
    why: "The ckd macros define their behavior: they store the wrapped result and report the overflow."
explain: "`ckd_add` returns `true` when the mathematical sum did not fit in the result type, and stores it wrapped (here 44). Never use `r` when it returned `true`."
```

## Size a table safely

```task
id: safe-sizes
title: Refuse a size that does not fit
goal: |
  In `~/lab/secure-coding/sizes`, `table_alloc()` and `frame_size()` in `table.c` both do
  their arithmetic without checking. Fix them with the `<stdckdint.h>` macros:

  - `table_alloc(count)` returns a block for `count` entries, or `nullptr` when
    `count * sizeof(struct entry)` does not fit in a `size_t`.
  - `frame_size(header, payload, &total)` stores `header + payload` in `total` and
    returns `true`, or returns `false` when the sum does not fit in a `uint16_t`.
hints:
  - "`size_t bytes; if (ckd_mul(&bytes, count, sizeof(struct entry))) return nullptr;` then `malloc(bytes)`."
  - "`ckd_add` returns `true` on overflow, so `frame_size` returns `!ckd_add(total, header, payload)`."
  - "Include `<stdckdint.h>`; the result argument is the address of the variable, `total` is already one."
folder: /home/learner/lab/secure-coding/sizes
setup: |
  mkdir -p /home/learner/lab/secure-coding/sizes
  cd /home/learner/lab/secure-coding/sizes
  [ -f table.h ] || cat > table.h <<'H'
  #include <stddef.h>
  #include <stdint.h>

  struct entry {
      uint64_t key;
      uint64_t value;
  };

  struct entry *table_alloc(size_t count);
  bool frame_size(uint16_t header, uint16_t payload, uint16_t *total);
  H
  [ -f table.c ] || cat > table.c <<'C'
  #include <stdlib.h>
  #include "table.h"

  struct entry *table_alloc(size_t count) {
      return malloc(count * sizeof(struct entry));   /* TODO: refuse a wrapped size */
  }

  bool frame_size(uint16_t header, uint16_t payload, uint16_t *total) {
      *total = header + payload;                      /* TODO: report overflow */
      return true;
  }
  C
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include <stdlib.h>
  #include "table.h"

  int main(void) {
      struct entry *t = table_alloc(1000);
      uint16_t total;
      bool ok = frame_size(65000, 1000, &total);
      printf("table: %s, frame: %s\n", t ? "ok" : "refused", ok ? "ok" : "too big");
      free(t);
      return 0;
  }
  M
checks:
  - name: an honest count is allocated, a wrapped one is refused
    run: |
      cy-test /home/learner/lab/secure-coding/sizes <<'T'
      #include <cy/assert.h>
      #include <stdint.h>
      #include <stdlib.h>
      #include "table.h"
      CY_TEST(honest) {
          struct entry *t = table_alloc(1000);
          CY_ASSERT(t != nullptr);
          t[999].key = 7;
          free(t);
      }
      CY_TEST(wrapped_to_sixteen) {
          CY_ASSERT(table_alloc(0x1000000000000001) == nullptr);
      }
      CY_TEST(wrapped_to_zero) {
          CY_ASSERT(table_alloc(SIZE_MAX / sizeof(struct entry) + 1) == nullptr);
      }
      T
    expect: ok
  - name: frame_size reports a 16-bit overflow and keeps the exact sum otherwise
    run: |
      cy-test /home/learner/lab/secure-coding/sizes <<'T'
      #include <cy/assert.h>
      #include "table.h"
      CY_TEST(fits) {
          uint16_t t = 0;
          CY_ASSERT(frame_size(100, 200, &t));
          CY_ASSERT_EQ(t, 300);
          CY_ASSERT(frame_size(65535, 0, &t));
          CY_ASSERT_EQ(t, 65535);
      }
      CY_TEST(overflows) {
          uint16_t t = 0;
          CY_ASSERT(!frame_size(65000, 1000, &t));
          CY_ASSERT(!frame_size(65535, 1, &t));
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/secure-coding/sizes
  cat > table.c <<'C'
  #include <stdckdint.h>
  #include <stdlib.h>
  #include "table.h"

  struct entry *table_alloc(size_t count) {
      size_t bytes;
      if (ckd_mul(&bytes, count, sizeof(struct entry))) return nullptr;
      return malloc(bytes);
  }

  bool frame_size(uint16_t header, uint16_t payload, uint16_t *total) {
      return !ckd_add(total, header, payload);
  }
  C
  cy-run .
```

````mistakes
Passing the result variable by value instead of its address. The macro writes through
its first argument, so it has to be a pointer. GCC reports it against the builtin
the macro expands to, with the argument numbered from the other end:

```console
$ gcc -std=c23 -Wall -Wextra -c main.c -o /dev/null
main.c: In function 'sized':
main.c:6:9: error: argument 3 in call to function '__builtin_mul_overflow' does not have pointer to integral type
    6 |     if (ckd_mul(bytes, count, 16)) return -1;
      |         ^~~~~~~
```

Clang states the rule outright:

```console
$ clang -std=c23 -Wall -Wextra -c main.c -o /dev/null
main.c:6:9: error: result argument to checked integer operation must be a pointer to a non-const integer type other than plain 'char', 'bool', bit-precise, or an enumeration ('size_t' (aka 'unsigned long') invalid)
    6 |     if (ckd_mul(bytes, count, 16)) return -1;
      |         ^~~~~~~~~~~~~~~~~~~~~~~~~
/usr/lib/llvm-21/lib/clang/21/include/stdckdint.h:39:59: note: expanded from macro 'ckd_mul'
   39 | #define ckd_mul(R, A, B) __builtin_mul_overflow((A), (B), (R))
      |                                                           ^~~
1 error generated.
```

Both are the missing `&`: write `ckd_mul(&bytes, count, 16)`. The same message appears if
the result type is `bool`, `char` or an enum, because those have no clear overflow.
````
