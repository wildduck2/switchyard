---
id: strict-aliasing
title: Strict aliasing and provenance
summary: "The type you read memory through is a promise. The optimizer trusts that two pointers of incompatible types never touch the same bytes, reorders on that promise, and hands you a stale value at -O2 when you break it."
minutes: 17
objectives:
  - State the strict-aliasing rule and why the optimizer depends on it
  - Read a program that returns a stale value at -O2 and the right one at -O0
  - Reinterpret bytes correctly with memcpy, and opt out with -fno-strict-aliasing
sources:
  - title: "N3220: lvalue access and effective type (6.5)"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
  - title: "GCC: optimize options (-fstrict-aliasing)"
    url: https://gcc.gnu.org/onlinedocs/gcc/Optimize-Options.html
  - title: "cppreference: objects and alignment"
    url: https://en.cppreference.com/w/c/language/object
resources:
  - title: "cppreference: memcpy"
    url: https://en.cppreference.com/w/c/string/byte/memcpy
    kind: reference
    note: The portable, zero-cost way to reinterpret bytes without breaking aliasing.
---

Pointers in C carry more than an address. The type of the pointer is a promise to the
compiler about what kind of object lives at that address, and the optimizer takes the
promise literally. The *strict-aliasing rule* says that two pointers of incompatible
types are assumed never to refer to the same bytes, so the compiler may reorder a read of
one past a write of the other, or keep a value in a register across a store it believes
cannot touch it. When your code breaks that assumption, the optimizer does not detect a
contradiction. It trusts the promise and computes with a value that is no longer there.
The result is a bug that appears only at `-O2`, which is the worst kind.

## The rule

N3220 lists which types may alias an object. The short version is that you may access an
object through a pointer to its own type, a compatible type, or a signed or unsigned
version of it, or through a character type, the universal exception that may alias
anything. You may not read or write an `int` object through a `float *`, or a `uint64_t`
through a `uint32_t *`, and expect the compiler to notice they overlap. The type the
object really has, its declared type, or for `malloc`'d memory the type last stored into
it, is its *effective type*, and every access must use a type the rule allows for it.

Why would a compiler want this? Because without it, every store through any pointer could
in principle change every other object, and the optimizer could never keep a value in a
register across a store. Strict aliasing is what allows it to hoist loads out of loops and
reorder independent memory operations. It buys real speed, and it costs you a rule.

## A register that forgets its own write

`reg.c` models a 64-bit machine register with a 32-bit low view, the way `eax` lives
inside `rax`. The function writes the low half, then the whole register, then reads the
low half back:

```c
#include <stdio.h>
#include <stdint.h>

uint32_t low_after_write(uint64_t *reg64, uint32_t *low) {
    *low = 0xffffffffu;            // junk in the low half
    *reg64 = 0xdeadbeefu;          // write the whole 64-bit register
    return *low;                   // the low half should now read 0xdeadbeef
}

int main(void) {
    uint64_t reg = 0;
    uint32_t *low = (uint32_t *)&reg;   // alias the same storage as a 32-bit view
    printf("%u\n", low_after_write(&reg, low));
    return 0;
}
```

Read it as a human. `*low` and `*reg64` name the same bytes, so after
`*reg64 = 0xdeadbeef` the low half holds `0xdeadbeef`, which is `3735928559`. At `-O0`
that is exactly what you get:

```console
$ gcc -std=c23 -O0 reg.c -o reg && ./reg
3735928559
```

Now turn on the optimizer:

```console
$ gcc -std=c23 -O2 reg.c -o reg && ./reg
4294967295
```

`4294967295` is `0xffffffff`, the stale junk from the first line. The strict-aliasing
rule told the optimizer that a write through `uint64_t *` cannot change anything read
through `uint32_t *`, so it returned the `0xffffffff` it had just stored and skipped the
reload. It is not confused. It is doing exactly what the rule permits. Clang does the
same:

```console
$ clang -std=c23 -O2 reg.c -o reg && ./reg
4294967295
```

Same source, two different answers depending on the optimization level. That is the
signature of undefined behavior, and here the specific UB is the aliasing violation.

## The fix: copy the bytes

The honest way to move one type's bytes in or out of another object is `memcpy`. It is
defined for any bytes, the compiler knows exactly what it does, and at `-O2` it compiles
down to a plain load or store with no function call. Both accesses through `low` have to
go, the write of the junk as well as the read, because the rule covers every access, not
only reads. `regfix.c` writes the junk with `memcpy` and reads the low half back the same
way:

```c
#include <stdio.h>
#include <stdint.h>
#include <string.h>

uint32_t low_after_write(uint64_t *reg64, uint32_t *low) {
    (void)low;                            // the aliasing view is no longer used
    uint32_t junk = 0xffffffffu;
    memcpy(reg64, &junk, sizeof junk);    // junk in the low half, written as bytes
    *reg64 = 0xdeadbeefu;                 // write the whole 64-bit register
    uint32_t v;
    memcpy(&v, reg64, sizeof v);          // read the low half back as bytes
    return v;
}

int main(void) {
    uint64_t reg = 0;
    uint32_t *low = (uint32_t *)&reg;
    printf("%u\n", low_after_write(&reg, low));
    return 0;
}
```

`(void)low;` marks the parameter as deliberately unused. The low half is the first 4
bytes because both x86-64 and Arm store integers little-endian. Now every access to the
register's bytes goes through its real type or through the byte copy, so there is no
incompatible-type promise to break:

```console
$ gcc -std=c23 -O2 regfix.c -o regfix && ./regfix
3735928559
```

The same value at `-O0` and `-O2`, which is what "correct" means in this module, and
Clang agrees. The other way out is the blunt instrument `-fno-strict-aliasing`, a compiler
flag that tells GCC and Clang to stop assuming incompatible types never alias. It makes
the original, buggy code print `3735928559` again, at the cost of the optimizations strict
aliasing enables across the whole program. It is how the Linux kernel is built. Prefer
`memcpy` in your own code and keep the flag for code you cannot change.

```quiz
id: why-stale
question: "The register example returns `3735928559` at -O0 and `4294967295` at -O2. Why does -O2 see the stale value?"
options:
  - text: "Strict aliasing allows the optimizer to assume a uint64_t write cannot change a uint32_t read, so it skipped the reload of `*low`."
    correct: true
    why: The incompatible-type assumption permits keeping the earlier value across the `*reg64` store.
  - text: "The -O2 build has a bug in the compiler's register allocator."
    why: It is not a compiler bug. The code violates strict aliasing, and -O2 is permitted to rely on the rule.
  - text: "Writing 0xdeadbeef overflowed the uint32_t, which is undefined."
    why: "0xdeadbeef fits in a uint32_t and unsigned arithmetic does not overflow, so the bug is the aliasing, not overflow."
  - text: "-O0 initializes memory to zero and -O2 does not."
    why: Neither level zeroes this storage. The difference is the reload the optimizer dropped under strict aliasing.
explain: The write goes through uint64_t* and the read through uint32_t*. Strict aliasing says those cannot overlap, so the optimizer kept the stale value in a register instead of reloading it.
```

```quiz
id: trace-aliasing-fix
question: Which change makes the program print the same value at -O0 and -O2 without a compiler flag?
options:
  - text: "Move the bytes with `memcpy` to and from the object's real type instead of through a type-punned pointer."
    correct: true
    why: memcpy is defined for any bytes and respects the rule, so no incompatible-type promise is broken.
  - text: "Cast the pointer to `volatile` before reading it."
    why: volatile forces the access to happen but does not make an incompatible-type access defined, so the aliasing UB remains.
  - text: "Add `const` to the uint32_t pointer parameter."
    why: const changes nothing about aliasing, and the read is still through an incompatible type.
  - text: "Move the `*low` write after the `*reg64` write."
    why: Reordering the source does not remove the aliasing violation, and the optimizer still assumes the types cannot overlap.
explain: memcpy moves bytes without claiming an incompatible effective type, so the optimizer must honor every write. At -O2 it still compiles to plain loads and stores.
```

## Fix it yourself

```task
id: fix-aliasing
title: Reinterpret with memcpy so -O2 agrees with -O0
goal: |
  In `~/lab/undefined-behavior-and-the-optimizer/reg`, `reg.c` writes and reads a 64-bit
  register's low half through a `uint32_t *` that aliases it, which is a
  strict-aliasing violation. The project's `cflags` file builds at `-O2`, so `cy-run`
  prints the stale value `4294967295`. Rewrite `low_after_write` to write the junk and
  read the low half with `memcpy` to and from the `uint64_t` object, so the program
  prints:

  ```
  3735928559
  ```
hints:
  - "With `<string.h>` included, copy a `uint32_t` of junk into `reg64` with `memcpy`, store `0xdeadbeefu` through `reg64`, then copy `sizeof v` bytes back into a `uint32_t v` and return it."
  - "`memcpy` respects the aliasing rule and compiles to plain loads and stores at -O2, and the result is 0xdeadbeef, which is 3735928559."
folder: /home/learner/lab/undefined-behavior-and-the-optimizer/reg
setup: |
  dir=/home/learner/lab/undefined-behavior-and-the-optimizer/reg
  mkdir -p "$dir"
  printf -- '-O2\n' > "$dir/cflags"
  [ -f "$dir/reg.h" ] || printf '#include <stdint.h>\nuint32_t low_after_write(uint64_t *reg64, uint32_t *low);\n' > "$dir/reg.h"
  [ -f "$dir/main.c" ] || cat > "$dir/main.c" <<'C'
  #include <stdio.h>
  #include "reg.h"

  int main(void) {
      uint64_t reg = 0;
      uint32_t *low = (uint32_t *)&reg;
      printf("%u\n", low_after_write(&reg, low));
      return 0;
  }
  C
  [ -f "$dir/reg.c" ] || cat > "$dir/reg.c" <<'C'
  #include "reg.h"

  uint32_t low_after_write(uint64_t *reg64, uint32_t *low) {
      *low = 0xffffffffu;
      *reg64 = 0xdeadbeefu;
      return *low;                 /* strict-aliasing violation: stale at -O2 */
  }
  C
checks:
  - name: the low half is read correctly at -O2
    run: cy-run /home/learner/lab/undefined-behavior-and-the-optimizer/reg
    expect: "3735928559"
solution: |
  cd /home/learner/lab/undefined-behavior-and-the-optimizer/reg
  cat > reg.c <<'C'
  #include "reg.h"
  #include <string.h>

  uint32_t low_after_write(uint64_t *reg64, uint32_t *low) {
      (void)low;
      uint32_t junk = 0xffffffffu;
      memcpy(reg64, &junk, sizeof junk);   /* junk in the low half, written as bytes */
      *reg64 = 0xdeadbeefu;
      uint32_t v;
      memcpy(&v, reg64, sizeof v);         /* read the low half of the uint64 object */
      return v;
  }
  C
  cy-run .
```

````mistakes
The reinterpret-through-a-cast idiom is so common that GCC warns about it directly. The
usual shape is reading a float's bit pattern through an `unsigned *`, as `wal.c` does:

```c
unsigned float_bits(float f) {
    return *(unsigned *)&f;    // type-punned pointer dereference
}
```

```console
$ gcc -std=c23 -O2 -Wall -Wstrict-aliasing=2 -c wal.c -o /dev/null
wal.c: In function 'float_bits':
wal.c:2:25: warning: dereferencing type-punned pointer will break strict-aliasing rules [-Wstrict-aliasing]
    2 |     return *(unsigned *)&f;    // type-punned pointer dereference
      |                         ^~
```

`-c` compiles without linking, because the file has no `main`. `-Wall` alone turns on the
level 3 form of this warning, and `=2` asks for level 2, which flags more cases at the
risk of more false alarms. Both fire only when strict aliasing is in force, so the same
command at `-O0` prints nothing. Neither level catches every case, so do not rely on the
warning to find these. Treat any cast of the form `*(T2 *)&x` where `x` is not a `T2` as a red flag,
and reach for `memcpy` instead. It says exactly what you mean, reinterpret these bytes, and
the optimizer cannot be surprised by it.
````
