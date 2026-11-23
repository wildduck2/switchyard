---
id: inline-asm
title: Inline assembly
summary: "Drop a line of assembly into a C function with GCC's extended asm, binding its operands to C variables through input, output and clobber lists, and run the result."
minutes: 18
objectives:
  - Write an extended asm statement with output, input and clobber lists
  - Tie an operand to a specific register or to another operand
  - Explain what the clobber list and the cc flag mean
sources:
  - title: "GCC: extended asm"
    url: https://gcc.gnu.org/onlinedocs/gcc/Extended-Asm.html
  - title: "GCC: x86 operand modifiers and constraints"
    url: https://gcc.gnu.org/onlinedocs/gcc/Machine-Constraints.html
  - title: "Effective C, 2nd edition: beyond portable C"
    url: https://nostarch.com/effective-c-2nd-edition
resources:
  - title: "Clang: inline assembly"
    url: https://clang.llvm.org/docs/LanguageExtensions.html
    kind: docs
    note: Clang accepts GCC's extended asm syntax, and this page notes the corners where they differ.
---

Reading assembly is the main skill of this module, but now and then you need to write
one instruction the compiler will not emit on its own, such as a special register, a
carry flag, or an atomic the language has no operator for. *Inline assembly* places that
instruction inside a C function and hands it your variables. GCC's and Clang's *extended
asm* is the form worth learning, because it binds the assembly to C values through
explicit lists instead of guessing, so the optimizer can still schedule around it.

One surprise first. Inline asm is written in *AT&T syntax* by default, source before
destination and `%` on registers, the opposite of the Intel syntax `cy-asm` prints for
reading. That is a historical quirk of the GNU toolchain. Keep the two notations
straight. You read Intel, and you write AT&T.

The instructions in this lesson are x86-64 instructions, so they only run on an x86-64
CPU. Build with `x86_64-linux-gnu-gcc`, as in the first lesson, and run the program with
`cy-x86`, a course helper that runs it directly on an x86-64 host and through QEMU's
x86-64 emulator on an Arm host. On an x86-64 machine the two commands are the ordinary
`gcc` and a plain run.

## The shape of an extended asm statement

An extended asm statement has up to four parts, separated by colons:

```text
__asm__ ( "instructions"
          : outputs        // operands the asm writes
          : inputs         // operands the asm reads
          : clobbers );    // registers/flags the asm destroys that are not listed above
```

Each operand is a *constraint* string plus a C expression. `"=r"(x)` means "an output,
the `=`, in some general register, the `r`, bound to `x`". `"r"(y)` means "an input in
some register, the value of `y`". Inside the template, `%0` is the first operand, `%1` the
second, and so on, counting outputs then inputs. The *clobber list* names anything the
instruction changes that you did not declare, so the compiler does not assume it
survived. `"cc"` means the instruction changes the condition flags.

## An add you can run

Here is addition done by an explicit instruction, with the result returned to C:

```c
long add_asm(long a, long b) {
    long r;
    __asm__ ("addq %2, %1"
             : "=r"(r)          // %0: output r, any register
             : "0"(a),          // %1: input a, in the SAME register as operand 0
               "r"(b)           // %2: input b, any register
             : "cc");           // addq sets the flags
    return r;
}
```

Read the template `addq %2, %1`. In AT&T, `addq src, dst` does `dst += src`, so this is
`r += b`. The constraint `"0"(a)` ties operand 1 to operand 0, which means `r` starts out
holding `a`, and then adding `b` leaves `a + b` in `r`. The `"cc"` clobber is there
because `addq` updates the carry and zero flags, and the compiler must know not to trust
the old flags afterward. On x86-64, GCC and Clang already assume that every asm statement
changes the flags, so here the clobber states what the compiler assumes anyway. On Arm
they assume nothing, and leaving `"cc"` out of a flag-setting instruction there is a real
bug, so list it whenever the instruction touches the flags.

## Pinning an operand to a named register

Some instructions demand a particular register. `mulq` multiplies `rax` by its operand
and writes the 128-bit product to the pair `rdx:rax`, the high half in `rdx` and the low
half in `rax`. You cannot ask for "any register" here. You must name `rax` and `rdx`,
which is what the single-letter constraints `a` and `d` do:

```c
unsigned long high_product(unsigned long a, unsigned long b) {
    unsigned long hi, lo;
    __asm__ ("mulq %3"
             : "=d"(hi),        // %0: high half, must be rdx
               "=a"(lo)         // %1: low half,  must be rax
             : "a"(a),          // %2: a goes in rax (mulq's implicit operand)
               "r"(b)           // %3: b in any register
             : "cc");
    (void)lo;                   // we only want the high 64 bits
    return hi;
}
```

The constraints `"=d"` and `"=a"` force the outputs into `rdx` and `rax`, and `"a"(a)`
puts `a` where `mulq` expects it. This is the pattern whenever an instruction has fixed
register operands. Name them with the constraint letters instead of hoping the compiler
picks right.

## Run them

`asmdemo.c` holds both functions, without the comments, and a `main` that calls them:

```c
#include <stdio.h>

long add_asm(long a, long b) {
    long r;
    __asm__ ("addq %2, %1"
             : "=r"(r)
             : "0"(a), "r"(b)
             : "cc");
    return r;
}

unsigned long high_product(unsigned long a, unsigned long b) {
    unsigned long hi, lo;
    __asm__ ("mulq %3"
             : "=d"(hi), "=a"(lo)
             : "a"(a), "r"(b)
             : "cc");
    (void)lo;
    return hi;
}

int main(void) {
    printf("add_asm(40, 2) = %ld\n", add_asm(40, 2));
    printf("high_product(2^40, 2^40) = %lu\n", high_product(1UL << 40, 1UL << 40));
}
```

```console
$ x86_64-linux-gnu-gcc -std=c23 -Wall -Wextra asmdemo.c -o asmdemo
$ cy-x86 ./asmdemo
add_asm(40, 2) = 42
high_product(2^40, 2^40) = 65536
```

`high_product(2^40, 2^40)` is the top 64 bits of `2^80`, which is `2^16 = 65536`. That
output is real. The functions ran, and inline asm is not a comment or a hint, those bytes
executed. On an Arm host, a plain `gcc` cannot build this file at all, because Arm has no
`rax` or `rdx` for the `a` and `d` constraints to name:

```console
$ gcc -std=c23 -Wall -Wextra asmdemo.c -o asmdemo
asmdemo.c: In function 'high_product':
asmdemo.c:14:5: error: impossible constraint in 'asm'
   14 |     __asm__ ("mulq %3"
      |     ^~~~~~~
```

On an x86-64 host that command is the same as the first one and builds the program. Inline
assembly is tied to one instruction set, which is the price of reaching below C.

```quiz
id: constraint-meaning
question: "In `__asm__ (\"addq %2, %1\" : \"=r\"(r) : \"0\"(a), \"r\"(b) : \"cc\")`, what does the `\"0\"(a)` constraint do?"
options:
  - text: It makes input a share the same register as output operand 0, r, so r starts holding a.
    correct: true
    why: A digit constraint ties an operand to an earlier one, forcing them into the same register.
  - text: It passes the literal value 0 instead of a.
    why: The 0 names operand 0, not the number zero, and a is still the value supplied.
  - text: It marks a as the zeroth clobbered register.
    why: Clobbers go in the fourth section, and "0" in the input list is a matching constraint to operand 0.
  - text: It is a syntax error.
    why: A digit matching constraint is valid and common, and it ties two operands to one register.
explain: "A digit constraint such as `\"0\"` ties that operand to the operand with that number. Here input `a` is forced into the same register as output `r`, so `r` begins equal to `a` before `addq` adds `b`."
```

```quiz
id: trace-clobber
question: On x86-64, GCC and Clang assume every asm statement changes the flags. Why list `"cc"` anyway when the instruction touches them?
options:
  - text: The statement then says what it does, and on targets such as Arm the compiler assumes nothing, so a missing "cc" there lets it reuse a stale comparison.
    correct: true
    why: Clang adds the flags to every x86 asm statement and adds nothing on Arm, so the same habit is a real fix on one target and documentation on the other.
  - text: Without it the program fails to compile.
    why: It compiles on every target. The danger of a missing cc is a silent wrong result where the compiler does trust the flags.
  - text: addq produces the wrong sum without it.
    why: The sum in the register is right either way. The clobber is about what the compiler believes about the flags afterward.
  - text: It makes the asm statement run faster.
    why: A clobber only takes away assumptions the compiler might make, so it never makes the code faster.
explain: On x86-64 the compiler already treats the flags as clobbered, so `"cc"` changes nothing there. On Arm and other targets it treats them as preserved unless told otherwise, and a missing `"cc"` lets it act on a stale comparison. Listing it keeps the statement correct everywhere.
```

## Write one that runs

```task
id: write-add-asm
title: Add with one instruction
goal: |
  In `~/lab/c-and-assembly/asmops`, `asmops.c` stubs two functions to return
  `0`. Implement them with extended asm:

  - `add_asm(a, b)` returns `a + b` using a single `addq`.
  - `high_product(a, b)` returns the high 64 bits of the 128-bit product `a * b`
    using `mulq`, whose result high half is in `rdx`.

  Both checks build the functions with `x86_64-linux-gnu-gcc` and run them with `cy-x86`,
  so correct constraints are the whole task. Try it yourself the same way, with a small
  `main` like the lesson's.
hints:
  - "For the add, tie the input to the output with a `\"0\"` matching constraint, and clobber `\"cc\"`."
  - "For the multiply, name the registers: `\"=d\"` and `\"=a\"` for the outputs, `\"a\"` for the input in rax."
  - "Inline asm is AT&T syntax, so `addq src, dst` means `dst += src`."
folder: /home/learner/lab/c-and-assembly/asmops
setup: |
  mkdir -p /home/learner/lab/c-and-assembly/asmops
  cd /home/learner/lab/c-and-assembly/asmops
  [ -f asmops.h ] || cat > asmops.h <<'C'
  long add_asm(long a, long b);
  unsigned long high_product(unsigned long a, unsigned long b);
  C
  [ -f main.c ] || printf '#include "asmops.h"\nint main(void){return 0;}\n' > main.c
  [ -f asmops.c ] || cat > asmops.c <<'C'
  #include "asmops.h"
  long add_asm(long a, long b){ (void)a; (void)b; return 0; }
  unsigned long high_product(unsigned long a, unsigned long b){ (void)a; (void)b; return 0; }
  C
checks:
  - name: add_asm adds its arguments
    run: |
      cd /home/learner/lab/c-and-assembly/asmops
      t=$(mktemp -d)
      cat > "$t/t.c" <<'C'
      #include <stdio.h>
      #include "asmops.h"
      int main(void) { printf("%ld %ld\n", add_asm(40, 2), add_asm(-5, 5)); }
      C
      x86_64-linux-gnu-gcc -std=c23 -Wall -Wextra -I. "$t/t.c" asmops.c -o "$t/t" 2>&1 && cy-x86 "$t/t"
      rm -rf "$t"
    expect: 42 0
  - name: high_product returns the top 64 bits
    run: |
      cd /home/learner/lab/c-and-assembly/asmops
      t=$(mktemp -d)
      cat > "$t/t.c" <<'C'
      #include <stdio.h>
      #include "asmops.h"
      int main(void) { printf("%lu %lu\n", high_product(1UL << 40, 1UL << 40), high_product(0, 123)); }
      C
      x86_64-linux-gnu-gcc -std=c23 -Wall -Wextra -I. "$t/t.c" asmops.c -o "$t/t" 2>&1 && cy-x86 "$t/t"
      rm -rf "$t"
    expect: 65536 0
solution: |
  cd /home/learner/lab/c-and-assembly/asmops
  cat > asmops.c <<'C'
  #include "asmops.h"

  long add_asm(long a, long b) {
      long r;
      __asm__ ("addq %2, %1"
               : "=r"(r)
               : "0"(a), "r"(b)
               : "cc");
      return r;
  }

  unsigned long high_product(unsigned long a, unsigned long b) {
      unsigned long hi, lo;
      __asm__ ("mulq %3"
               : "=d"(hi), "=a"(lo)
               : "a"(a), "r"(b)
               : "cc");
      (void)lo;
      return hi;
  }
  C
  x86_64-linux-gnu-gcc -std=c23 -Wall -Wextra main.c asmops.c -o prog && cy-x86 ./prog
```

````mistakes
The clobber list is checked, and a name that is not a real register is a hard error.
`badasm.c` lists `rax`, which is real, and `nonsense`, which is not:

```c
long f(long a){ long r; __asm__("movq %1, %0":"=r"(r):"r"(a):"rax","nonsense"); return r; }
```

```console
$ x86_64-linux-gnu-gcc -std=c23 -c badasm.c -o /dev/null
badasm.c: In function 'f':
badasm.c:1:25: error: unknown register name 'nonsense' in 'asm'
    1 | long f(long a){ long r; __asm__("movq %1, %0":"=r"(r):"r"(a):"rax","nonsense"); return r; }
      |                         ^~~~~~~
```

A plain `gcc` on an Arm host prints this error and one more, `unknown register name 'rax'`,
because to an Arm compiler `rax` is nonsense too.

The subtler mistake is the opposite, a clobber you leave out. If your instruction writes
a register the compiler was using, say you hard-code `rcx` in the template but do not
list it as clobbered, nothing fails at compile time. The program computes the wrong
answer when the compiler reuses the value it thought was safe. When you name a
register in the template, declare it, in the output list if it carries a result, in the
clobber list otherwise. Prefer letting the compiler choose registers with `"r"`, so there
is nothing to forget.
````
